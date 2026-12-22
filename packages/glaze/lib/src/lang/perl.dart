/// Perl language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Perl (`.pl`, `.pm`, `.t`, `.pod`, `.psgi`): keywords, built-ins, `Pkg::sub`
/// namespaces, `$x`/`@a`/`%h`/`${x}` sigil variables, POD `=head1`..`=cut`
/// doc comments, `#` comments, strings, regex literals, `q`/`qq`/`qw`/`qr`/
/// `qx` quotes, and `<<EOF` heredocs.
const perlLanguage = Language(
  name: 'perl',
  aliases: ['pl', 'pm', 'raku'],
  extensions: ['pl', 'pm', 't', 'pod', 'psgi'],
  interpreters: ['perl'],
  lexer: _PerlLexer(),
);

const _pod = 0;
const _heredoc = 1; // text holds terminator label
const _string = 2; // flags: quote unit

const _kwBit = 1;
const _quoteOpBit = 2;

final _words = WordTable.combine([
  (
    'BEGIN CHECK END INIT UNITCHECK cmp continue default do else elsif eq for '
            'foreach ge given goto gt if last le local lt my ne next no our '
            'package redo require return state sub unless until use when while '
            'and not or xor print say die warn chomp chop push pop shift '
            'unshift splice join split map grep sort defined undef'
        .split(' '),
    _kwBit,
  ),
  (const ['q', 'qq', 'qw', 'qr', 'qx'], _quoteOpBit),
]);

final _podHeads = WordSet.split(
  'pod head1 head2 head3 head4 over item back begin end for encoding',
);

final class _PerlLexer extends Lexer {
  const _PerlLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        (s.atEnd || s.current != 0x3D) &&
        s.scanUntil4(_doubleQuote, _quote, _backtick, _less) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    if (frame == null && s.pos == 0 && _startsPod(s)) {
      s.emitRest(TokenKind.docComment);
      return s.states.idOf(s.states.node(_pod));
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _pod => _podLine(s, frame!),
        _heredoc => _heredocLine(s, frame!),
        _string => _stringBody(s, frame!),
        _ => _code(s),
      };
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _podLine(TokenScanner s, LexStateNode frame) {
    final isCut =
        s.pos == 0 &&
        s.startsWith('=cut') &&
        (s.length == 4 || isBlankUnit(s.unitAt(4)));
    s.emitRest(TokenKind.docComment);
    return isCut ? frame.parent : frame;
  }

  LexStateNode? _heredocLine(TokenScanner s, LexStateNode frame) {
    final tag = frame.text;
    if (s.pos == 0 &&
        s.startsWithAt(tag, 0) &&
        s.skipBlanks(tag.length) == s.length) {
      s.emitRest(TokenKind.string);
      return frame.parent;
    }
    s.emitRest(TokenKind.string);
    return frame;
  }

  LexStateNode? _code(TokenScanner s) {
    final len = s.length;
    var regexOk = true;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      var value = false;
      if (c == _hash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _doubleQuote || c == _quote || c == _backtick) {
        s.emitLength(TokenKind.string, 1);
        final next = _stringBody(s, s.states.node(_string, flags: c));
        if (next != null) {
          return next;
        }
        value = true;
      } else if (c == _slash && regexOk) {
        final close = _scanRegexClose(s, s.pos + 1);
        if (close >= 0) {
          s.emit(TokenKind.regex, s.scanFlags(charLower, close + 1));
          value = true;
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (c == _less && s.peek(1) == _less) {
        final res = _openHeredoc(s);
        if (res != null) {
          return res;
        }
        s.emitLength(TokenKind.operator, 2);
      } else if (c == _dollar || c == _at || c == _percent) {
        final end = _scanVar(s);
        if (end > s.pos + 1) {
          s.emit(TokenKind.variable, end);
          value = true;
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final tag = s.lookupLastWord(_words, start, end);
        if ((tag & _quoteOpBit) != 0 &&
            end < len &&
            _pairClose(s.unitAt(end)) >= 0) {
          final close = _pairClose(s.unitAt(end));
          final stop = _scanDelimited(s, end + 1, close);
          final kind = s.isWord(start, end, 'qr')
              ? TokenKind.regex
              : TokenKind.string;
          s.emit(kind, stop);
          value = true;
        } else if (end + 1 < len &&
            s.unitAt(end) == _colon &&
            s.unitAt(end + 1) == _colon) {
          s.emit(TokenKind.namespace, end);
        } else if ((tag & _kwBit) != 0) {
          s.emit(TokenKind.keyword, end);
          value = false;
        } else if (end < len && s.unitAt(end) == _openParen) {
          s.emit(TokenKind.function, end);
          value = true;
        } else {
          s.emit(TokenKind.plain, end);
          value = true;
        }
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
        value = true;
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == _openBrace ||
          c == _closeBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        value = c == _closeParen || c == _closeBracket || c == _closeBrace;
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
      regexOk = !value;
    }
    return null;
  }

  LexStateNode? _openHeredoc(TokenScanner s) {
    final len = s.length;
    final i = s.pos + 2;
    if (i < len && (s.unitAt(i) == _quote || s.unitAt(i) == _doubleQuote)) {
      final q = s.unitAt(i);
      final close = s.indexOfChar(q, i + 1);
      if (close > i + 1) {
        final delim = s.substring(i + 1, close);
        s.emitRest(TokenKind.string);
        return s.states.node(_heredoc, text: delim);
      }
      return null;
    }
    final end = s.scanFlags(charIdentPart, i);
    if (end > i) {
      final delim = s.substring(i, end);
      s.emitRest(TokenKind.string);
      return s.states.node(_heredoc, text: delim);
    }
    return null;
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final quote = frame.flags;
    final interp = quote != _quote;
    final len = s.length;
    while (!s.atEnd) {
      final stop = interp
          ? s.scanUntil3(quote, _backslash, _dollar)
          : s.scanUntil2(quote, _backslash);
      s.emit(TokenKind.string, stop);
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == quote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      }
      if (c == _backslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else if (interp && c == _dollar) {
        final end = _scanVar(s);
        if (end > s.pos + 1) {
          s.emit(TokenKind.variable, end);
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      } else {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame;
  }

  static bool _startsPod(TokenScanner s) {
    if (s.length < 2 || s.current != _equals) {
      return false;
    }
    final end = s.scanFlags(charIdentPart, 1);
    return end > 1 && s.hasWord(_podHeads, 1, end);
  }

  static int _scanVar(TokenScanner s) {
    final len = s.length;
    var i = s.pos + 1;
    if (i < len && s.unitAt(i) == _hash) {
      i++;
    }
    if (i < len && s.unitAt(i) == _openBrace) {
      final close = s.indexOfChar(_closeBrace, i + 1);
      return close >= 0 ? close + 1 : len;
    }
    if (i < len && isIdentStartUnit(s.unitAt(i))) {
      return s.scanIdentifier(i + 1);
    }
    return s.pos + 1;
  }

  static int _scanRegexClose(TokenScanner s, int from) {
    final len = s.length;
    var inClass = false;
    for (var i = from; i < len; i++) {
      final u = s.unitAt(i);
      if (u == _backslash) {
        i++;
      } else if (u == _openBracket) {
        inClass = true;
      } else if (u == _closeBracket) {
        inClass = false;
      } else if (u == _slash && !inClass) {
        return i;
      }
    }
    return -1;
  }

  static int _pairClose(int open) => switch (open) {
    0x28 => 0x29,
    0x5B => 0x5D,
    0x7B => 0x7D,
    0x3C => 0x3E,
    0x2F || 0x7C || 0x21 || 0x23 => open,
    _ => -1,
  };

  static int _scanDelimited(TokenScanner s, int from, int close) {
    final len = s.length;
    for (var i = from; i < len; i++) {
      final u = s.unitAt(i);
      if (u == _backslash) {
        i++;
      } else if (u == close) {
        return i + 1;
      }
    }
    return len;
  }
}

const _hash = 0x23;
const _slash = 0x2F;
const _less = 0x3C;
const _equals = 0x3D;
const _colon = 0x3A;
const _dollar = 0x24;
const _at = 0x40;
const _percent = 0x25;
const _doubleQuote = 0x22;
const _quote = 0x27;
const _backtick = 0x60;
const _backslash = 0x5C;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
