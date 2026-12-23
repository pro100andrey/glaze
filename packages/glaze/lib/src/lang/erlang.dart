/// Erlang language definition and lexer.
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/lexer_common.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Erlang (`.erl`, `.hrl`, `.escript`): keywords, atoms, variables, `-module`
/// and other attributes, `%` comments and EDoc, `$a` characters, `?MACRO`,
/// `#record{}`, `16#FF`, and `"""` strings.
const erlangLanguage = Language(
  name: 'erlang',
  aliases: ['erl'],
  extensions: ['erl', 'hrl', 'escript'],
  interpreters: ['escript'],
  editing: EditingData(lineComment: '%', quotes: '"\''),
  lexer: _ErlangLexer(),
);

const _string = 0; // flags: documentation bit
const _tripleString = 1; // flags: (quotes << 1) | documentation bit
const _edoc = 2;

/// The units that can change the state of a line of code.
final Uint8List _skipStop = () {
  final table = Uint8List(128);
  for (final unit in const [chDoubleQuote, chQuote, chPercent, chDollar]) {
    table[unit] = 1;
  }
  return table;
}();

final _keywords = WordSet.split(
  'after and andalso band begin bnot bor bsl bsr bxor case catch cond div '
  'else end fun if let maybe not of or orelse receive rem try when xor',
);

final class _ErlangLexer extends Lexer {
  const _ErlangLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => _lex(s, state, false);

  @override
  StateId skipLine(TokenScanner s, StateId state) => _lex(s, state, true);

  StateId _lex(TokenScanner s, StateId state, bool skip) {
    var frame = s.states[state];
    if (frame == null &&
        s.isFirstLine &&
        s.pos == 0 &&
        s.current == chHash &&
        s.peek(1) == chBang) {
      s.emitRest(TokenKind.comment);
    }
    // An EDoc block lasts as long as the lines are `%%` comments.
    final edoc = frame?.mode == _edoc;
    if (edoc) {
      frame = null;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _string => _stringBody(s, frame!),
        _tripleString => _tripleBody(s, frame!),
        _ => _code(s, skip, edoc),
      };
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final kind = frame.flags == 1 ? TokenKind.docComment : TokenKind.string;
    final len = s.length;
    while (!s.atEnd) {
      s.emit(kind, s.scanUntil3(chDoubleQuote, chBackslash, chTilde));
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == chDoubleQuote) {
        s.emitLength(kind, 1);
        return frame.parent;
      }
      if (c == chBackslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else {
        final end = _controlEnd(s);
        s.emit(end > s.pos + 1 ? TokenKind.escape : kind, end);
      }
    }
    return frame;
  }

  /// A `"""` string ends at a line that starts with as many quotes.
  LexStateNode? _tripleBody(TokenScanner s, LexStateNode frame) {
    final quotes = frame.flags >> 1;
    final kind = frame.flags & 1 == 1 ? TokenKind.docComment : TokenKind.string;
    final lead = s.skipBlanks();
    if (s.scanRunOf(chDoubleQuote, lead) - lead >= quotes) {
      s.emit(kind, lead + quotes);
      return frame.parent;
    }
    s.emitRest(kind);
    return frame;
  }

  LexStateNode? _code(TokenScanner s, bool skip, bool edoc) {
    final len = s.length;
    while (!s.atEnd) {
      if (skip) {
        // A comment matters only at the start of a line, and there the whole
        // lead is looked at.
        s.advance(s.scanOutsideTable(_skipStop) - s.pos);
        if (s.atEnd) {
          break;
        }
      }
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chPercent) {
        if (_isDoc(s, edoc)) {
          s.emitRest(TokenKind.docComment);
          return s.states.node(_edoc);
        }
        s.emitRest(TokenKind.comment);
      } else if (c == chDoubleQuote) {
        final doc = s.startsWithAt('-doc', 0) || s.startsWithAt('-moduledoc', 0)
            ? 1
            : 0;
        final kind = doc == 1 ? TokenKind.docComment : TokenKind.string;
        final run = s.scanRunOf(chDoubleQuote) - s.pos;
        if (run >= 3 && s.skipBlanks(s.pos + run) == len) {
          s.emitRest(kind);
          return s.states.node(
            _tripleString,
            flags: ((run > 16 ? 16 : run) << 1) | doc,
          );
        }
        s.emitLength(kind, 1);
        final next = _stringBody(s, s.states.node(_string, flags: doc));
        if (next != null) {
          return next;
        }
      } else if (c == chQuote) {
        _quotedAtom(s);
      } else if (c == chDollar) {
        _char(s);
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, _numberEnd(s));
      } else if (isIdentStartUnit(c)) {
        _name(s);
      } else if (c == chQuestion) {
        var from = s.pos + 1;
        if (s.unitAt(from) == chQuestion) {
          from++;
        }
        if (isIdentStartUnit(s.unitAt(from))) {
          s.emit(TokenKind.macro, _nameEnd(s, from));
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (c == chHash) {
        s.emitLength(TokenKind.punctuation, 1);
        if (isLowerUnit(s.current)) {
          s.emit(TokenKind.type, _nameEnd(s, s.pos));
        }
      } else if (c == chMinus && s.pos == 0 && isLowerUnit(s.peek(1))) {
        s.emit(TokenKind.annotation, _nameEnd(s, 1));
      } else if (c == chTilde) {
        final end = s.scanFlags(charAsciiIdentStart, s.pos + 1);
        final next = s.unitAt(end);
        s.emit(
          next == chDoubleQuote ? TokenKind.string : TokenKind.operator,
          next == chDoubleQuote ? end : s.pos + 1,
        );
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == chOpenBrace ||
          c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return null;
  }

  /// Whether the comment at the cursor is EDoc: a `%%` line with an `@tag`, or
  /// one that follows such a line.
  static bool _isDoc(TokenScanner s, bool edoc) {
    if (s.skipBlanks(0) != s.pos || s.peek(1) != chPercent) {
      return false;
    }
    if (edoc) {
      return true;
    }
    final tag = s.skipBlanks(s.scanRunOf(chPercent));
    return s.unitAt(tag) == chAt && isAlphaUnit(s.unitAt(tag + 1));
  }

  static void _quotedAtom(TokenScanner s) {
    final len = s.length;
    var i = s.pos + 1;
    while (i < len) {
      final at = s.scanUntil2(chQuote, chBackslash, i);
      if (at >= len) {
        break;
      }
      if (s.unitAt(at) == chQuote) {
        final end = at + 1;
        s.emit(
          s.unitAt(end) == chOpenParen
              ? TokenKind.function
              : TokenKind.constant,
          end,
        );
        return;
      }
      i = at + 2;
    }
    s.emitRest(TokenKind.constant);
  }

  /// `$a`, `$\n`, `$\x41`, `$\x{41}`, `$\101`, and `$\^A`.
  static void _char(TokenScanner s) {
    final len = s.length;
    final from = s.pos + 1;
    if (from >= len) {
      s.emitLength(TokenKind.string, 1);
      return;
    }
    if (s.unitAt(from) != chBackslash) {
      s.emit(TokenKind.string, s.characterEnd(from));
      return;
    }
    s.emitLength(TokenKind.string, 1);
    var end = from + 1;
    final unit = s.unitAt(end);
    if (unit == 0x78 && s.unitAt(end + 1) == chOpenBrace) {
      final digits = s.scanFlags(charHex, end + 2);
      end = s.unitAt(digits) == chCloseBrace ? digits + 1 : end + 1;
    } else if (unit == 0x78) {
      end = scanHexUpTo(s, end + 1, 2);
    } else if (isOctalUnit(unit)) {
      end = scanOctalUpTo(s, end, 3);
    } else if (unit == chCaret && end + 1 < len) {
      end += 2;
    } else if (end < len) {
      end = s.characterEnd(end);
    }
    s.emit(TokenKind.escape, end > len ? len : end);
  }

  static void _name(TokenScanner s) {
    final start = s.pos;
    final end = _nameEnd(s, start);
    final first = s.current;
    final next = s.unitAt(end);
    final TokenKind kind;
    if (first == chUnderscore || isUpperUnit(first)) {
      kind = end == start + 1 && first == chUnderscore
          ? TokenKind.plain
          : TokenKind.variable;
    } else if (s.hasWord(_keywords, start, end)) {
      kind = TokenKind.keyword;
    } else if (next == chOpenParen) {
      kind = TokenKind.function;
    } else if (next == chSlash && isDigitUnit(s.unitAt(end + 1))) {
      kind = TokenKind.function;
    } else if (next == chColon &&
        (isAlphaUnit(s.unitAt(end + 1)) || s.unitAt(end + 1) == chQuote)) {
      kind = TokenKind.namespace;
    } else {
      kind = TokenKind.constant;
    }
    s.emit(kind, end);
  }
}

int _nameEnd(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final c = s.unitAt(i);
    if (!isIdentPartUnit(c) && c != chAt) {
      break;
    }
    i++;
  }
  return i;
}

/// End of the format control sequence at the cursor, such as `~p` or
/// `~-10.2f`, or one unit past a `~` that starts none.
int _controlEnd(TokenScanner s) {
  var i = s.pos + 1;
  while (true) {
    final c = s.unitAt(i);
    if (!isDigitUnit(c) && c != chMinus && c != chDot && c != chStar) {
      break;
    }
    i++;
  }
  final c = s.unitAt(i);
  if (c == 0x74 || c == 0x6C) {
    i++; // the `t` and `l` modifiers
  }
  final kind = s.unitAt(i);
  if (isAlphaUnit(kind) ||
      kind == chTilde ||
      kind == chHash ||
      kind == chPlus ||
      kind == chCaret) {
    return i + 1;
  }
  return s.pos + 1;
}

/// End of `1_000`, `1.5e-3`, or `16#FF`.
int _numberEnd(TokenScanner s) {
  var i = s.scanFlags(charDigitSep);
  if (s.unitAt(i) == chHash && isAsciiIdentPartUnit(s.unitAt(i + 1))) {
    return s.scanFlags(charAsciiIdentPart, i + 1);
  }
  if (s.unitAt(i) == chDot && isDigitUnit(s.unitAt(i + 1))) {
    i = s.scanFlags(charDigitSep, i + 1);
    if ((s.unitAt(i) | 0x20) == 0x65) {
      var j = i + 1;
      if (s.unitAt(j) == chPlus || s.unitAt(j) == chMinus) {
        j++;
      }
      if (isDigitUnit(s.unitAt(j))) {
        i = s.scanFlags(charDigit, j);
      }
    }
  }
  return i;
}
