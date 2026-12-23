/// Structured and plain log file language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Log files (`.log`): stateless zero-`RegExp` highlighting for ISO-8601
/// timestamps, severity levels (`ERROR`/`WARN`/`INFO`/`DEBUG`/`OK`),
/// `key=value` logfmt keys, URLs, quoted strings, `[component]` tags, and
/// numbers.
const logLanguage = Language(
  name: 'log',
  aliases: ['logs'],
  extensions: ['log'],
  editing: EditingData(
    quotes: '"\'',
  ),
  lexer: _LogLexer(),
);

const _errorBit = 1;
const _warnBit = 2;
const _infoBit = 4;
const _debugBit = 8;
const _okBit = 16;

final _levels = WordTable.combine([
  (
    'fatal critical panic error err fail failed exception'.split(' '),
    _errorBit,
  ),
  (const ['warn', 'warning', 'deprecated'], _warnBit),
  (const ['info', 'notice'], _infoBit),
  (const ['debug', 'trace', 'verbose'], _debugBit),
  (const ['ok', 'pass', 'passed', 'success'], _okBit),
], caseless: true);

final class _LogLexer extends Lexer {
  const _LogLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) => StateId.root;

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final len = s.length;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (isDigitUnit(c)) {
        final tsEnd = _timestampEnd(s, s.pos);
        if (tsEnd > s.pos) {
          s.emit(TokenKind.constant, tsEnd);
        } else {
          s.emit(TokenKind.number, s.numberEnd());
        }
      } else if (c == chDoubleQuote ||
          c == chQuote && !isIdentPartUnit(s.peek(-1))) {
        _string(s, c);
      } else if (c == chOpenBracket) {
        final close = _tagClose(s);
        if (close > s.pos + 1) {
          final inner = s.pos + 1;
          final innerEnd = s.scanIdentifier(inner);
          final tag = innerEnd == close
              ? s.lookupRange(_levels, inner, close)
              : 0;
          s.emit(_levelKind(tag) ?? TokenKind.type, close + 1);
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        if (end < len &&
            s.unitAt(end) == chColon &&
            s.unitAt(end + 1) == chSlash &&
            s.unitAt(end + 2) == chSlash &&
            _isUrlScheme(s, start, end)) {
          var urlEnd = end + 3;
          while (urlEnd < len && !_isUrlStop(s.unitAt(urlEnd))) {
            urlEnd++;
          }
          s.emit(TokenKind.string, urlEnd);
        } else if (end < len && s.unitAt(end) == chEquals) {
          s.emit(TokenKind.key, end);
        } else {
          final tag = s.lookupLastWord(_levels, start, end);
          s.emit(_levelKind(tag) ?? TokenKind.plain, end);
        }
      } else if (c == chMinus && isDigitUnit(s.peek(1))) {
        s
          ..emitLength(TokenKind.number, 1)
          ..emit(TokenKind.number, s.numberEnd());
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == chOpenBrace ||
          c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return StateId.root;
  }
}

/// Offset of the `]` ending a short `[tag]`, or `-1`. The bounded look-ahead
/// keeps a run of `[` linear.
int _tagClose(TokenScanner s) {
  for (var i = s.pos + 1; i <= s.pos + 40 && i < s.length; i++) {
    if (s.unitAt(i) == chCloseBracket) {
      return i;
    }
  }
  return -1;
}

TokenKind? _levelKind(int tag) {
  if ((tag & _errorBit) != 0) {
    return TokenKind.deleted;
  }
  if ((tag & _warnBit) != 0) {
    return TokenKind.annotation;
  }
  if ((tag & _infoBit) != 0) {
    return TokenKind.keyword;
  }
  if ((tag & _debugBit) != 0) {
    return TokenKind.comment;
  }
  if ((tag & _okBit) != 0) {
    return TokenKind.inserted;
  }
  return null;
}

bool _isUrlScheme(TokenScanner s, int from, int to) {
  final n = to - from;
  return (n == 4 && s.hasLowerAt('http', from)) ||
      (n == 5 && s.hasLowerAt('https', from)) ||
      (n == 2 && s.hasLowerAt('ws', from)) ||
      (n == 3 && s.hasLowerAt('wss', from));
}

bool _isUrlStop(int u) =>
    isBlankUnit(u) ||
    u == chDoubleQuote ||
    u == chQuote ||
    u == chCloseBracket ||
    u == 0x29 ||
    u == 0x3E;

int _timestampEnd(TokenScanner s, int from) {
  final len = s.length;
  // ISO-8601 date: YYYY-MM-DD
  if (from + 10 > len) {
    return from;
  }
  if (!_digits(s, from, 4) ||
      s.unitAt(from + 4) != chMinus ||
      !_digits(s, from + 5, 2) ||
      s.unitAt(from + 7) != chMinus ||
      !_digits(s, from + 8, 2)) {
    return from;
  }
  var i = from + 10;
  final sep = s.unitAt(i);
  if (sep == 0x54 || sep == 0x74 || sep == 0x20) {
    final t = _timeEnd(s, i + 1);
    if (t > i + 1) {
      i = t;
    }
  }
  return i;
}

int _timeEnd(TokenScanner s, int from) {
  final len = s.length;
  if (from + 8 > len) {
    return from;
  }
  if (!_digits(s, from, 2) ||
      s.unitAt(from + 2) != chColon ||
      !_digits(s, from + 3, 2) ||
      s.unitAt(from + 5) != chColon ||
      !_digits(s, from + 6, 2)) {
    return from;
  }
  var i = from + 8;
  if (i < len && (s.unitAt(i) == chDot || s.unitAt(i) == 0x2C)) {
    var j = i + 1;
    while (j < len && isDigitUnit(s.unitAt(j))) {
      j++;
    }
    if (j > i + 1) {
      i = j;
    }
  }
  final tz = s.unitAt(i);
  if (tz == 0x5A || tz == 0x7A) {
    return i + 1;
  }
  if ((tz == 0x2B || tz == chMinus) &&
      i + 6 <= len &&
      _digits(s, i + 1, 2) &&
      s.unitAt(i + 3) == chColon &&
      _digits(s, i + 4, 2)) {
    return i + 6;
  }
  return i;
}

bool _digits(TokenScanner s, int from, int count) {
  for (var i = 0; i < count; i++) {
    if (!isDigitUnit(s.unitAt(from + i))) {
      return false;
    }
  }
  return true;
}

void _string(TokenScanner s, int quote) {
  final len = s.length;
  s.emitLength(TokenKind.string, 1);
  while (!s.atEnd) {
    s.emit(TokenKind.string, s.scanUntil2(quote, chBackslash));
    if (s.atEnd) {
      return;
    }
    if (s.current == quote) {
      s.emitLength(TokenKind.string, 1);
      return;
    }
    final next = s.pos + 1;
    s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
  }
}
