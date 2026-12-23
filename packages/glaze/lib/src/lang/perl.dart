/// Perl language definition and lexer.
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/regex_closer.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Perl (`.pl`, `.pm`, `.t`, `.pod`, `.psgi`): keywords, built-ins, `Pkg::sub`
/// namespaces, `$x`/`@a`/`%h`/`${x}` and punctuation variables, POD
/// `=head1`..`=cut` doc comments, `#` comments, strings, regex literals,
/// multi-line `m`/`q`/`qq`/`qw`/`qr`/`qx`/`s`/`tr`/`y` quotes with any
/// delimiter, and queued `<<EOF`/`<<~EOF`/`<< "EOF"` heredocs.
const perlLanguage = Language(
  name: 'perl',
  aliases: ['pl', 'pm', 'raku'],
  extensions: ['pl', 'pm', 't', 'pod', 'psgi'],
  interpreters: ['perl'],
  editing: backtickHashEditing,
  lexer: _PerlLexer(),
);

const _pod = 0;
const _heredoc = 1; // text: terminator label; flags: _indented
const _string = 2; // flags: close unit | _paired .. | depth
const _data = 3; // after `__END__` or `__DATA__`

const _indented = 1;

// Quote state layout: the low byte is the closing delimiter.
const _closeMask = 0xFF;
const int _paired = 1 << 8;
const int _interpolates = 1 << 9;
const int _regex = 1 << 10;
const int _twoParts = 1 << 11; // `s`, `tr`, `y`: a second part follows
const int _awaiting = 1 << 12; // between `{...}` and the second opener
const int _modifiers = 1 << 13;
const _depthShift = 14;
const _maxDepth = 0x3FFF;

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
  (const ['m', 'q', 'qq', 'qw', 'qr', 'qx', 's', 'tr', 'y'], _quoteOpBit),
]);

/// `/` and the first letters of the quote operators: `m`, `q`, `s`, `t`, `y`.
final Uint8List _quoteStarts = () {
  final table = Uint8List(128);
  for (final unit in const [chSlash, 0x6D, 0x71, 0x73, 0x74, 0x79]) {
    table[unit] = 1;
  }
  return table;
}();

final _podHeads = WordSet.split(
  'pod head1 head2 head3 head4 over item back begin end for encoding',
);

final class _Heredocs {
  final labels = <(String, int)>[];
}

final class _PerlLexer extends Lexer {
  const _PerlLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        (s.atEnd || s.current != chEquals && s.current != chUnderscore) &&
        s.scanUntil4(chDoubleQuote, chQuote, chBacktick, chLess) == s.length &&
        !_mayQuote(s)) {
      return StateId.root;
    }
    if (!state.isRoot && s.pos == 0 && !s.isBalancedGuest) {
      final frame = s.states[state]!;
      final stays = switch (frame.mode) {
        // Only a line that starts with `=` leaves or enters documentation.
        _pod || _data => s.atEnd || s.current != chEquals,
        _heredoc => !_endsHeredoc(s, frame),
        _ => false,
      };
      if (stays) {
        return state;
      }
    }
    return lexLine(s, state);
  }

  /// Whether the line has a word that could be a quote operator, or a `/` that
  /// could open a regular expression.
  static bool _mayQuote(TokenScanner s) {
    final len = s.length;
    for (var i = s.pos; i < len; i++) {
      i = s.scanOutsideTable(_quoteStarts, i);
      if (i >= len) {
        return false;
      }
      final c = s.unitAt(i);
      if (c == chSlash) {
        return true;
      }
      // Not inside a word. `$1m|` and `$^Wm|` end a variable first.
      final before = s.unitAt(i - 1);
      if (isIdentStartUnit(before) && s.unitAt(i - 2) != chCaret) {
        continue;
      }
      var j = i + 1;
      final next = s.unitAt(j);
      if (c == 0x71 && (next == 0x71 || next == 0x77 || next == 0x72)) {
        j++;
      } else if (c == 0x71 && next == 0x78 || c == 0x74 && next == 0x72) {
        j++;
      }
      if (j < len && !isIdentPartUnit(s.unitAt(j))) {
        return true;
      }
    }
    return false;
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    if ((frame == null || frame.mode == _data) && s.pos == 0) {
      if (_startsPod(s)) {
        s.emitRest(TokenKind.docComment);
        return s.states.idOf(s.states.node(_pod, parent: frame));
      }
      if (frame != null) {
        s.emitRest(TokenKind.plain);
        return state;
      }
      if (_startsData(s)) {
        s.emitRest(TokenKind.comment);
        return s.states.idOf(s.states.node(_data));
      }
    }
    // A host such as Bash keeps its own line data in the slot.
    final host = s.scratch;
    s.scratch = null;
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _pod => _podLine(s, frame!),
        _heredoc => _heredocLine(s, frame!),
        _string => _quoteBody(s, frame!.flags),
        _ => _code(s),
      };
    }
    final opened = s.scratch;
    if (opened is _Heredocs) {
      for (var i = opened.labels.length - 1; i >= 0; i--) {
        final (label, flags) = opened.labels[i];
        frame = s.states.node(
          _heredoc,
          flags: flags,
          text: label,
          parent: frame,
        );
      }
    }
    s.scratch = host;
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
    final ends = s.pos == 0 && _endsHeredoc(s, frame);
    s.emitRest(TokenKind.string);
    return ends ? frame.parent : frame;
  }

  static bool _endsHeredoc(TokenScanner s, LexStateNode frame) {
    final tag = frame.text;
    final lead = frame.flags & _indented != 0 ? s.skipBlanks(0) : 0;
    return s.startsWithAt(tag, lead) &&
        s.skipBlanks(lead + tag.length) == s.length;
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
      if (c == chHash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chDoubleQuote || c == chQuote || c == chBacktick) {
        s.emitLength(TokenKind.string, 1);
        final next = _quoteBody(s, c == chQuote ? c : c | _interpolates);
        if (next != null) {
          return next;
        }
        value = true;
      } else if (c == chSlash && regexOk) {
        final close = _scanRegexClose(s, s.pos + 1);
        if (close >= 0) {
          s.emit(TokenKind.regex, s.scanFlags(charLower, close + 1));
          value = true;
        } else if (_opensRegex(s)) {
          s.emitLength(TokenKind.regex, 1);
          return _quoteBody(s, chSlash | _modifiers | _regex | _interpolates);
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (c == chLess && s.peek(1) == chLess) {
        if (_openHeredoc(s, termExpected: regexOk)) {
          value = true;
        } else {
          s.emitLength(TokenKind.operator, 2);
        }
      } else if (c == chDollar || c == chAt || c == chPercent) {
        final end = _scanVar(s);
        if (end > s.pos + 1) {
          s.emit(TokenKind.variable, end);
          value = true;
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (c == chStar && regexOk && _punctuationGlob(s)) {
        s.emitLength(TokenKind.variable, 2); // the glob `*"`
        value = true;
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final tag = s.lookupLastWord(_words, start, end);
        final delimiter = (tag & _quoteOpBit) != 0
            ? _delimiterAt(s, start, end)
            : -1;
        if (delimiter >= 0) {
          final next = _openQuote(s, start, end, delimiter);
          if (next != null) {
            return next;
          }
          value = true;
        } else if (end + 1 < len &&
            s.unitAt(end) == chColon &&
            s.unitAt(end + 1) == chColon) {
          s.emit(TokenKind.namespace, end);
        } else if ((tag & _kwBit) != 0) {
          s.emit(TokenKind.keyword, end);
        } else if (end < len && s.unitAt(end) == chOpenParen) {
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
          c == chOpenBrace ||
          c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        value = c == chCloseParen || c == chCloseBracket || c == chCloseBrace;
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
      regexOk = !value;
    }
    return null;
  }

  /// Offset of the delimiter when the word at `[start, end)` opens a quote,
  /// or `-1` when it is a hash key, method, sub name, or file test.
  static int _delimiterAt(TokenScanner s, int start, int end) {
    final before = s.unitAt(start - 1);
    final twoBefore = s.unitAt(start - 2);
    if (before == chGreater && twoBefore == chMinus ||
        before == chColon && twoBefore == chColon ||
        before == chAmp && twoBefore != chAmp ||
        before == chStar && !_endsOperand(twoBefore) ||
        before == chMinus && twoBefore != chMinus) {
      return -1;
    }
    var i = start;
    while (i > 0 && isBlankUnit(s.unitAt(i - 1))) {
      i--;
    }
    if (i < start && _namesFollow(s, i)) {
      return -1;
    }
    final at = s.skipBlanks(end);
    final c = s.unitAt(at);
    if (c < 0 ||
        c >= 128 ||
        isIdentPartUnit(c) ||
        c == chCloseParen ||
        c == chCloseBracket ||
        c == chCloseBrace ||
        c == chEquals && s.unitAt(at + 1) == chGreater) {
      return -1;
    }
    if (at > end && !_spacedDelimiter(c)) {
      return -1;
    }
    // `{ y; }`, `y: for`, and `(s, t)` end a bareword.
    if (c == chSemicolon || c == chComma || c == chColon || c == chDot) {
      final next = s.unitAt(at + 1);
      if (next < 0 || isBlankUnit(next)) {
        return -1;
      }
    }
    // `@h{q,w}` lists keys.
    if (c == chComma && i > 0 && s.unitAt(i - 1) == chOpenBrace) {
      return -1;
    }
    return at;
  }

  static bool _spacedDelimiter(int c) =>
      c == chOpenBrace ||
      c == chOpenParen ||
      c == chOpenBracket ||
      c == chLess ||
      c == chSlash ||
      c == chBar ||
      c == chBang ||
      c == chDoubleQuote ||
      c == chQuote;

  LexStateNode? _openQuote(TokenScanner s, int start, int end, int delimiter) {
    final first = s.unitAt(start);
    final length = end - start;
    final open = s.unitAt(delimiter);
    final close = _pairClose(open);
    final isTransliteration = first == 0x74 || first == 0x79; // `tr`, `y`
    final isRegex =
        first == 0x6D || // m
        first == 0x73 || // s
        length == 2 && s.unitAt(start + 1) == 0x72 && first == 0x71; // qr
    var flags = close | _modifiers;
    if (close != open) {
      flags |= _paired;
    }
    if (isRegex) {
      flags |= _regex;
    }
    if (first == 0x73 || isTransliteration) {
      flags |= _twoParts;
    }
    final literal =
        isTransliteration ||
        open == chQuote ||
        first == 0x71 && (length == 1 || s.unitAt(start + 1) == 0x77); // q, qw
    if (!literal) {
      flags |= _interpolates;
    }
    final kind = isRegex ? TokenKind.regex : TokenKind.string;
    s
      ..emit(kind, end)
      ..emit(TokenKind.plain, delimiter)
      ..emit(kind, delimiter + 1);
    return _quoteBody(s, flags);
  }

  /// Scans a quoted body from [TokenScanner.pos], returning the continuing
  /// state or `null` once every part and modifier is consumed.
  LexStateNode? _quoteBody(TokenScanner s, int flags) {
    var state = flags;
    final len = s.length;
    while (true) {
      final kind = state & _regex != 0 ? TokenKind.regex : TokenKind.string;
      if (state & _awaiting != 0) {
        s.emit(TokenKind.plain, s.skipBlanks());
        if (s.atEnd) {
          break;
        }
        final open = s.current;
        if (open == chHash) {
          s.emitRest(TokenKind.comment);
          break;
        }
        if (open >= 128 || isIdentPartUnit(open)) {
          return null;
        }
        final close = _pairClose(open);
        state &= ~(_closeMask | _paired | _awaiting);
        state |= close | (close != open ? _paired : 0);
        s.emitLength(kind, 1);
      }
      if (s.atEnd) {
        break;
      }
      final close = state & _closeMask;
      final open = state & _paired != 0 ? _pairOpen(close) : -1;
      final interpolates = state & _interpolates != 0;
      var i = s.pos;
      while (i < len) {
        final u = s.unitAt(i);
        if (u == close ||
            u == chBackslash ||
            u == open ||
            interpolates && u == chDollar) {
          break;
        }
        i++;
      }
      s.emit(kind, i);
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == close) {
        s.emitLength(kind, 1);
        if (state >> _depthShift > 0) {
          state -= 1 << _depthShift;
        } else if (state & _twoParts != 0) {
          state &= ~_twoParts;
          if (state & _paired != 0) {
            state |= _awaiting;
          }
        } else {
          if (state & _modifiers != 0) {
            s.emit(kind, s.scanFlags(charLower));
          }
          return null;
        }
      } else if (c == open) {
        if (state >> _depthShift < _maxDepth) {
          state += 1 << _depthShift;
        }
        s.emitLength(kind, 1);
      } else if (c == chBackslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else {
        final end = _stringVarEnd(s, close);
        if (end > s.pos + 1) {
          s.emit(TokenKind.variable, end);
        } else {
          s.emitLength(kind, 1);
        }
      }
    }
    return s.states.node(_string, flags: state);
  }

  /// Queues a heredoc opened by the `<<` at [TokenScanner.pos].
  static bool _openHeredoc(TokenScanner s, {required bool termExpected}) {
    var i = s.pos + 2;
    var flags = 0;
    if (s.unitAt(i) == chTilde) {
      flags = _indented;
      i++;
    }
    final at = s.skipBlanks(i);
    final quote = s.unitAt(at);
    final quoted =
        quote == chQuote || quote == chDoubleQuote || quote == chBacktick;
    var from = at + 1;
    final int to;
    final int end;
    if (quoted) {
      to = s.indexOfChar(quote, from);
      if (to <= from) {
        return false;
      }
      end = to + 1;
    } else {
      from = s.unitAt(i) == chBackslash ? i + 1 : i;
      if (!isIdentStartUnit(s.unitAt(from))) {
        return false;
      }
      to = end = s.scanIdentifier(from);
    }
    // After a value `<<` shifts, except in the `print $fh <<EOF` form.
    if (!termExpected &&
        !((_afterCall(s) || _afterPrint(s)) && (at == i || quoted)) &&
        !(isBlankUnit(s.peek(-1)) &&
            at == i &&
            (quoted || flags != 0 || isUpperUnit(s.unitAt(from))))) {
      return false;
    }
    final label = s.substring(from, to);
    s.emit(TokenKind.string, end);
    final kept = s.scratch;
    final opened = kept is _Heredocs ? kept : _Heredocs();
    s.scratch = opened;
    opened.labels.add((label, flags));
    return true;
  }

  /// Whether a name such as `croak` and blanks precede [TokenScanner.pos], so
  /// that an argument may follow. Constants in capitals take none.
  static bool _afterCall(TokenScanner s) {
    var i = s.pos;
    while (i > 0 && isBlankUnit(s.unitAt(i - 1))) {
      i--;
    }
    if (i == s.pos) {
      return false;
    }
    var lower = false;
    while (i > 0 && isIdentPartUnit(s.unitAt(i - 1))) {
      i--;
      lower |= isLowerUnit(s.unitAt(i));
    }
    return lower &&
        isIdentStartUnit(s.unitAt(i)) &&
        (i == 0 ||
            switch (s.unitAt(i - 1)) {
              chDollar || chAt || chPercent || chAmp || chGreater => false,
              chOpenBrace => i < 2 || !_isSigil(s.unitAt(i - 2)),
              _ => true,
            });
  }

  /// How far back [_afterPrint] looks for the start of a block, so a line of
  /// many blocks takes linear time.
  static const _handleReach = 256;

  /// Whether a file handle right after `print`, `printf` or `say` precedes
  /// [TokenScanner.pos]: `print FH<<EOF`, `print {$fh} <<EOF`.
  static bool _afterPrint(TokenScanner s) {
    var i = s.pos;
    if (s.unitAt(i - 1) == chCloseBrace) {
      final stop = i > _handleReach ? i - _handleReach : 0;
      var depth = 0;
      do {
        i--;
        final u = s.unitAt(i);
        if (u == chCloseBrace) {
          depth++;
        } else if (u == chOpenBrace) {
          depth--;
        }
      } while (depth > 0 && i > stop);
      if (depth > 0) {
        return false;
      }
    } else {
      while (i > 0 && isIdentPartUnit(s.unitAt(i - 1))) {
        i--;
      }
      if (s.unitAt(i - 1) == chDollar) {
        i--;
      }
    }
    var end = i;
    while (end > 0 && isBlankUnit(s.unitAt(end - 1))) {
      end--;
    }
    var from = end;
    while (from > 0 && isIdentPartUnit(s.unitAt(from - 1))) {
      from--;
    }
    return i < s.pos &&
        (s.isWord(from, end, 'print') ||
            s.isWord(from, end, 'printf') ||
            s.isWord(from, end, 'say'));
  }

  /// Whether the `*` at [TokenScanner.pos] starts the glob of a punctuation
  /// variable, and not `2**$n` or `*$handle`.
  static bool _punctuationGlob(TokenScanner s) {
    final name = s.peek(1);
    if (name == chStar ||
        !_isPunctuationVariable(name) ||
        s.peek(-1) == chStar) {
      return false;
    }
    final after = s.peek(2);
    return !_isSigil(name) ||
        !(isIdentPartUnit(after) || after == chOpenBrace || _isSigil(after));
  }

  /// Whether [u] makes a `*` right after it a product (or a power) and not
  /// the sigil of a glob.
  static bool _endsOperand(int u) =>
      u == chStar ||
      u == chCloseParen ||
      u == chCloseBracket ||
      u == chCloseBrace ||
      isIdentPartUnit(u);

  /// Whether the word that ends at [end] takes a name: `sub y`, `use s::X`.
  static bool _namesFollow(TokenScanner s, int end) {
    var from = end;
    while (from > 0 && isIdentPartUnit(s.unitAt(from - 1))) {
      from--;
    }
    return switch (end - from) {
      2 => s.isWord(from, end, 'no'),
      3 => s.isWord(from, end, 'sub') || s.isWord(from, end, 'use'),
      7 => s.isWord(from, end, 'package') || s.isWord(from, end, 'require'),
      _ => false,
    };
  }

  static bool _isSigil(int u) => u == chDollar || u == chAt || u == chPercent;

  static bool _startsData(TokenScanner s) {
    final end = s.startsWith('__END__') ? 7 : 8;
    return (end == 7 || s.startsWith('__DATA__')) &&
        s.skipBlanks(end) == s.length;
  }

  static bool _startsPod(TokenScanner s) {
    if (s.length < 2 || s.current != chEquals) {
      return false;
    }
    final end = s.scanFlags(charIdentPart, 1);
    return end > 1 && s.hasWord(_podHeads, 1, end);
  }

  /// End of the variable whose sigil is at [TokenScanner.pos] in code.
  static int _scanVar(TokenScanner s) {
    final sigil = s.current;
    var i = s.pos + 1;
    if (sigil == chDollar && s.unitAt(i) == chHash) {
      i++;
    }
    while (s.unitAt(i) == chDollar && _startsName(s.unitAt(i + 1))) {
      i++;
    }
    final u = s.unitAt(i);
    if (u == chOpenBrace) {
      // `${name}` and `${^NAME}`, but not the code of `@{"${pkg}::ISA"}`.
      final from = s.skipBlanks(i + 1);
      var end = s.scanIdentifier(s.unitAt(from) == chCaret ? from + 1 : from);
      while (s.unitAt(end) == chColon && s.unitAt(end + 1) == chColon) {
        end = s.scanIdentifier(end + 2);
      }
      final close = s.skipBlanks(end);
      return end > from && s.unitAt(close) == chCloseBrace ? close + 1 : i;
    }
    if (isIdentStartUnit(u)) {
      return s.scanIdentifier(i + 1);
    }
    if (u == chColon && s.unitAt(i + 1) == chColon) {
      return s.scanIdentifier(i + 2); // `$::name` of the main package
    }
    if (sigil == chDollar) {
      if (isDigitUnit(u)) {
        return s.scanFlags(charDigit, i);
      }
      if (u == chCaret && isUpperUnit(s.unitAt(i + 1))) {
        return i + 2;
      }
      if (i == s.pos + 1 &&
          _isPunctuationVariable(u) &&
          !(u == chSemicolon && _inPrototype(s.unitAt(i + 1)))) {
        return i + 1;
      }
    } else if (sigil == chAt && (u == chMinus || u == chPlus)) {
      return i + 1;
    }
    return i;
  }

  static bool _startsName(int u) =>
      u == chDollar || u == chOpenBrace || isIdentStartUnit(u);

  /// Whether [next] after `$;` makes it a prototype such as `($;$)`.
  static bool _inPrototype(int next) =>
      next == chDollar ||
      next == chAt ||
      next == chPercent ||
      next == chAmp ||
      next == chStar ||
      next == chPlus ||
      next == chBackslash;

  static bool _isPunctuationVariable(int u) => switch (u) {
    0x21 || 0x22 || 0x23 || 0x24 || 0x25 || 0x26 || 0x27 || 0x2A => true,
    0x2B || 0x2C || 0x2D || 0x2E || 0x2F || 0x3A || 0x3B || 0x3C => true,
    0x3D || 0x3E || 0x3F || 0x40 || 0x5C || 0x60 || 0x7C || 0x7E => true,
    _ => false,
  };

  /// End of a `$name` or `${name}` interpolation that stops short of [close].
  static int _stringVarEnd(TokenScanner s, int close) {
    var i = s.pos + 1;
    final braced = s.unitAt(i) == chOpenBrace && close != chOpenBrace;
    if (braced) {
      i++;
    }
    if (s.unitAt(i) == close || !isIdentStartUnit(s.unitAt(i))) {
      return s.pos + 1;
    }
    final end = s.scanIdentifier(i + 1);
    if (!braced) {
      return end;
    }
    return s.unitAt(end) == chCloseBrace && close != chCloseBrace
        ? end + 1
        : s.pos + 1;
  }

  /// Whether the `/` at [TokenScanner.pos], which does not close on the line,
  /// opens a regular expression of several lines rather than divides.
  static bool _opensRegex(TokenScanner s) {
    var i = s.pos - 1;
    while (i >= 0 && isBlankUnit(s.unitAt(i))) {
      i--;
    }
    if (i < 0) {
      // The line before is unknown, so only what no divisor starts with counts.
      final next = s.peek(1);
      return next == chCaret ||
          next == chBackslash ||
          next == chOpenBracket ||
          next == chOpenParen && s.peek(2) == chQuestion;
    }
    return switch (s.unitAt(i)) {
      chTilde || chOpenParen || chComma || chBang => true,
      chEquals || chAmp || chBar => true,
      _ => false,
    };
  }

  static int _scanRegexClose(TokenScanner s, int from) {
    var closer = s.lexerScratch;
    if (closer is! RegexCloser) {
      s.lexerScratch = closer = RegexCloser();
    }
    return closer.find(s, from);
  }

  static int _pairClose(int open) => switch (open) {
    0x28 => 0x29,
    0x5B => 0x5D,
    0x7B => 0x7D,
    0x3C => 0x3E,
    _ => open,
  };

  static int _pairOpen(int close) => switch (close) {
    0x29 => 0x28,
    0x5D => 0x5B,
    0x7D => 0x7B,
    _ => 0x3C,
  };
}
