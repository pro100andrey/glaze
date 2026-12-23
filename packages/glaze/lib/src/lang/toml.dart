/// TOML language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// TOML (including `cargo.lock`, `poetry.lock`, `uv.lock`, and `pipfile`):
/// `[table]`/`[[array]]` headings, bare and quoted dotted keys, multiline
/// basic and literal strings, RFC 3339 date-times, radix numbers without
/// closures or `RegExp`, arrays, inline tables, and comments.
const tomlLanguage = Language(
  name: 'toml',
  extensions: ['toml'],
  fileNames: ['cargo.lock', 'poetry.lock', 'uv.lock', 'pipfile'],
  editing: EditingData.hashStyle,
  lexer: _TomlLexer(),
);

const _open = 0; // flags: bit stack of open arrays (0) and inline tables (1)
const _basicBlock = 1;
const _literalBlock = 2;
const int _stackLimit = 1 << 29; // JS-safe 30-bit limit

final _constants = WordSet.split('true false');

final class _TomlLexer extends Lexer {
  const _TomlLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    var stack = 1;
    switch (frame?.mode) {
      case _basicBlock || _literalBlock:
        final host = frame!;
        final quote = host.mode == _basicBlock ? chDoubleQuote : chQuote;
        frame = host.parent;
        stack = frame?.flags ?? 1;
        if (!_block(s, quote)) {
          return state;
        }
      case _open:
        stack = frame!.flags;
    }
    final pooled = s.lexerScratch;
    final _Line line;
    if (pooled is _Line) {
      s.lexerScratch = null;
      line = pooled..reset(s, stack);
    } else {
      line = _Line(s, stack);
    }
    final out = line.run(s.states);
    s.lexerScratch = line;
    return out;
  }

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil4(chDoubleQuote, chQuote, chOpenBracket, chOpenBrace) ==
            s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }
}

bool _block(TokenScanner s, int quote) {
  final closeMark = quote == chQuote ? "'''" : '"""';
  final len = s.length;
  var i = s.pos;
  while (i < len) {
    final c = s.unitAt(i);
    if (c == chBackslash && quote == chDoubleQuote) {
      s.emit(TokenKind.string, i);
      i = _escapeEnd(s, i);
      s.emit(TokenKind.escape, i);
    } else if (c == quote && s.startsWithAt(closeMark, i)) {
      var end = i + 3;
      for (var extra = 0; extra < 2 && s.unitAt(end) == quote; extra++) {
        end++;
      }
      s.emit(TokenKind.string, end);
      return true;
    } else {
      i++;
    }
  }
  s.emit(TokenKind.string, len);
  return false;
}

int _escapeEnd(TokenScanner s, int i) {
  final len = s.length;
  final next = s.unitAt(i + 1);
  if (next == -1 || isBlankUnit(next)) {
    return i + 1;
  }
  if (next == 0x75 || next == 0x55) {
    final last = i + 2 + (next == 0x75 ? 4 : 8);
    var k = i + 2;
    while (k < last && k < len && isHexUnit(s.unitAt(k))) {
      k++;
    }
    return k;
  }
  return s.characterEnd(i + 1);
}

final class _Line {
  _Line(this.s, this.stack) : wantKey = stack & 1 == 1;

  TokenScanner s;
  int stack;
  bool wantKey;

  void reset(TokenScanner scanner, int nextStack) {
    s = scanner;
    stack = nextStack;
    wantKey = nextStack & 1 == 1;
  }

  StateId run(StateTable table) {
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chHash) {
        s.emitRest(TokenKind.comment);
      } else if (wantKey && stack == 1 && c == chOpenBracket) {
        _header();
      } else if (wantKey && _key()) {
        // Key and `=` already emitted.
      } else {
        final frame = _value(c);
        if (frame != null) {
          return table.idOf(frame);
        }
      }
    }
    return table.idOf(_stackFrame(table));
  }

  LexStateNode? _stackFrame(StateTable table) =>
      stack == 1 ? null : table.node(_open, flags: stack);

  void _header() {
    final double = s.peek(1) == chOpenBracket;
    final len = s.length;
    var i = s.pos + (double ? 2 : 1);
    while (i < len) {
      final c = s.unitAt(i);
      if (c == chHash) {
        break;
      }
      if (c == chDoubleQuote || c == chQuote) {
        i = _quotedEnd(i);
      } else if (c == chCloseBracket) {
        i += double && s.unitAt(i + 1) == chCloseBracket ? 2 : 1;
        break;
      } else {
        i++;
      }
    }
    s.emit(TokenKind.heading, i);
    wantKey = false;
  }

  int _quotedEnd(int from) {
    final quote = s.unitAt(from);
    final len = s.length;
    var i = from + 1;
    while (i < len) {
      final c = s.unitAt(i);
      if (quote == chDoubleQuote && c == chBackslash) {
        i = s.characterEnd(i + 1);
      } else if (c == quote) {
        return i + 1;
      } else {
        i++;
      }
    }
    return len;
  }

  bool _key() {
    var read = false;
    while (!s.atEnd) {
      final c = s.current;
      final start = s.pos;
      final end = c == chDoubleQuote || c == chQuote
          ? _quotedEnd(start)
          : _scanBareKey(start);
      if (end == start) {
        break;
      }
      s.emit(TokenKind.key, end);
      read = true;
      final blanks = s.skipBlanks();
      if (s.unitAt(blanks) != chDot) {
        break;
      }
      s
        ..emit(TokenKind.plain, blanks)
        ..emitLength(TokenKind.punctuation, 1)
        ..emit(TokenKind.plain, s.skipBlanks());
    }
    if (!read) {
      return false;
    }
    s.emit(TokenKind.plain, s.skipBlanks());
    if (s.current == chEquals) {
      s.emitLength(TokenKind.punctuation, 1);
    }
    wantKey = false;
    return true;
  }

  int _scanBareKey(int from) {
    var i = from;
    final len = s.length;
    while (i < len) {
      final c = s.unitAt(i);
      if (!isIdentPartUnit(c) && c != chMinus) {
        break;
      }
      i++;
    }
    return i;
  }

  LexStateNode? _value(int c) {
    if (c == chDoubleQuote || c == chQuote) {
      final triple = s.startsWith(c == chQuote ? "'''" : '"""');
      if (triple) {
        s.emitLength(TokenKind.string, 3);
        if (!_block(s, c)) {
          final below = _stackFrame(s.states);
          return s.states.node(
            c == chQuote ? _literalBlock : _basicBlock,
            parent: below,
          );
        }
      } else if (c == chQuote) {
        final close = s.indexOfChar(chQuote, s.pos + 1);
        s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
      } else {
        _basic();
      }
    } else if (c == chOpenBracket || c == chOpenBrace) {
      if (stack < _stackLimit) {
        stack = (stack << 1) | (c == chOpenBrace ? 1 : 0);
      }
      wantKey = c == chOpenBrace;
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == chCloseBracket || c == chCloseBrace) {
      if (stack > 1) {
        stack >>= 1;
      }
      wantKey = false;
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == chComma) {
      wantKey = stack & 1 == 1 && stack > 1;
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == chEquals) {
      wantKey = false;
      s.emitLength(TokenKind.punctuation, 1);
    } else {
      _word();
    }
    return null;
  }

  void _basic() {
    s.emitLength(TokenKind.string, 1);
    final len = s.length;
    var i = s.pos;
    while (i < len) {
      final c = s.unitAt(i);
      if (c == chBackslash) {
        s.emit(TokenKind.string, i);
        i = _escapeEnd(s, i);
        s.emit(TokenKind.escape, i);
      } else if (c == chDoubleQuote) {
        s.emit(TokenKind.string, i + 1);
        return;
      } else {
        i++;
      }
    }
    s.emit(TokenKind.string, len);
  }

  void _word() {
    final start = s.pos;
    var end = _scanWord(start);
    if (end - start == 10 &&
        _isDate(s, start) &&
        s.unitAt(end) == chSpace &&
        isDigitUnit(s.unitAt(end + 1)) &&
        isDigitUnit(s.unitAt(end + 2)) &&
        s.unitAt(end + 3) == chColon) {
      end = _scanWord(end + 1);
    }
    final kind = s.hasWord(_constants, start, end)
        ? TokenKind.constant
        : (_isNumber(s, start, end) || _isDateTime(s, start, end))
        ? TokenKind.number
        : TokenKind.plain;
    s.emit(kind, end);
  }

  int _scanWord(int from) {
    var i = from;
    final len = s.length;
    while (i < len) {
      final c = s.unitAt(i);
      if (isBlankUnit(c) ||
          c == chComma ||
          c == chOpenBracket ||
          c == chCloseBracket ||
          c == chOpenBrace ||
          c == chCloseBrace ||
          c == chHash ||
          c == chEquals ||
          c == chDoubleQuote ||
          c == chQuote) {
        break;
      }
      i++;
    }
    return i;
  }

  static bool _isDate(TokenScanner s, int i) {
    for (var k = 0; k < 10; k++) {
      final c = s.unitAt(i + k);
      if (k == 4 || k == 7 ? c != chMinus : !isDigitUnit(c)) {
        return false;
      }
    }
    return true;
  }

  static bool _isDateTime(TokenScanner s, int from, int to) {
    final time =
        to - from >= 5 &&
        isDigitUnit(s.unitAt(from)) &&
        isDigitUnit(s.unitAt(from + 1)) &&
        s.unitAt(from + 2) == chColon;
    if (!(time || (to - from >= 10 && _isDate(s, from)))) {
      return false;
    }
    for (var i = from; i < to; i++) {
      final c = s.unitAt(i);
      if (!(isDigitUnit(c) ||
          c == chMinus ||
          c == chColon ||
          c == chDot ||
          c == chPlus ||
          c == chSpace ||
          (c | 0x20) == 0x74 ||
          (c | 0x20) == 0x7A)) {
        return false;
      }
    }
    return true;
  }

  static bool _isNumber(TokenScanner s, int from, int to) {
    var i = from;
    if (i < to && (s.unitAt(i) == chPlus || s.unitAt(i) == chMinus)) {
      i++;
    }
    if (i == to) {
      return false;
    }
    if (to - i == 3 && (s.startsWithAt('inf', i) || s.startsWithAt('nan', i))) {
      return true;
    }
    if (s.unitAt(i) == 0x30 && to - i > 2) {
      final base = s.unitAt(i + 1);
      if (base == 0x78 || base == 0x6F || base == 0x62) {
        for (var k = i + 2; k < to; k++) {
          final c = s.unitAt(k);
          if (!_isRadixDigit(base, c) && c != chUnderscore) {
            return false;
          }
        }
        return true;
      }
    }
    var digits = 0;
    var dot = false;
    var exponent = false;
    for (var k = i; k < to; k++) {
      final c = s.unitAt(k);
      if (isDigitUnit(c)) {
        digits++;
      } else if (c == chUnderscore && digits > 0) {
        continue;
      } else if (c == chDot && !dot && !exponent && digits > 0) {
        dot = true;
      } else if ((c | 0x20) == 0x65 && digits > 0 && !exponent) {
        exponent = true;
        final sign = s.unitAt(k + 1);
        if (k + 1 < to && (sign == chPlus || sign == chMinus)) {
          k++;
        }
      } else {
        return false;
      }
    }
    return digits > 0;
  }
}

@pragma('vm:prefer-inline')
bool _isRadixDigit(int base, int c) => switch (base) {
  0x78 => isHexUnit(c),
  0x6F => isOctalUnit(c),
  _ => c == 0x30 || c == 0x31,
};
