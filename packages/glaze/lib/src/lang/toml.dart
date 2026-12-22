/// TOML language definition and lexer.
library;

import '../kernel/char_table.dart';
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
        final quote = host.mode == _basicBlock ? _doubleQuote : _quote;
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
        s.scanUntil4(_doubleQuote, _quote, _openBracket, _openBrace) ==
            s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }
}

bool _block(TokenScanner s, int quote) {
  final closeMark = quote == _quote ? "'''" : '"""';
  final len = s.length;
  var i = s.pos;
  while (i < len) {
    final c = s.unitAt(i);
    if (c == _backslash && quote == _doubleQuote) {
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
      } else if (c == _hash) {
        s.emitRest(TokenKind.comment);
      } else if (wantKey && stack == 1 && c == _openBracket) {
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
    final double = s.peek(1) == _openBracket;
    final len = s.length;
    var i = s.pos + (double ? 2 : 1);
    while (i < len) {
      final c = s.unitAt(i);
      if (c == _hash) {
        break;
      }
      if (c == _doubleQuote || c == _quote) {
        i = _quotedEnd(i);
      } else if (c == _closeBracket) {
        i += double && s.unitAt(i + 1) == _closeBracket ? 2 : 1;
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
      if (quote == _doubleQuote && c == _backslash) {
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
      final end = c == _doubleQuote || c == _quote
          ? _quotedEnd(start)
          : _scanBareKey(start);
      if (end == start) {
        break;
      }
      s.emit(TokenKind.key, end);
      read = true;
      final blanks = s.skipBlanks();
      if (s.unitAt(blanks) != _dot) {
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
    if (s.current == _equals) {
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
      if (!isIdentPartUnit(c) && c != _minus) {
        break;
      }
      i++;
    }
    return i;
  }

  LexStateNode? _value(int c) {
    if (c == _doubleQuote || c == _quote) {
      final triple = s.startsWith(c == _quote ? "'''" : '"""');
      if (triple) {
        s.emitLength(TokenKind.string, 3);
        if (!_block(s, c)) {
          final below = _stackFrame(s.states);
          return s.states.node(
            c == _quote ? _literalBlock : _basicBlock,
            parent: below,
          );
        }
      } else if (c == _quote) {
        final close = s.indexOfChar(_quote, s.pos + 1);
        s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
      } else {
        _basic();
      }
    } else if (c == _openBracket || c == _openBrace) {
      if (stack < _stackLimit) {
        stack = (stack << 1) | (c == _openBrace ? 1 : 0);
      }
      wantKey = c == _openBrace;
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == _closeBracket || c == _closeBrace) {
      if (stack > 1) {
        stack >>= 1;
      }
      wantKey = false;
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == _comma) {
      wantKey = stack & 1 == 1 && stack > 1;
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == _equals) {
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
      if (c == _backslash) {
        s.emit(TokenKind.string, i);
        i = _escapeEnd(s, i);
        s.emit(TokenKind.escape, i);
      } else if (c == _doubleQuote) {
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
        s.unitAt(end) == _space &&
        isDigitUnit(s.unitAt(end + 1)) &&
        isDigitUnit(s.unitAt(end + 2)) &&
        s.unitAt(end + 3) == _colon) {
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
          c == _comma ||
          c == _openBracket ||
          c == _closeBracket ||
          c == _openBrace ||
          c == _closeBrace ||
          c == _hash ||
          c == _equals ||
          c == _doubleQuote ||
          c == _quote) {
        break;
      }
      i++;
    }
    return i;
  }

  static bool _isDate(TokenScanner s, int i) {
    for (var k = 0; k < 10; k++) {
      final c = s.unitAt(i + k);
      if (k == 4 || k == 7 ? c != _minus : !isDigitUnit(c)) {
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
        s.unitAt(from + 2) == _colon;
    if (!(time || (to - from >= 10 && _isDate(s, from)))) {
      return false;
    }
    for (var i = from; i < to; i++) {
      final c = s.unitAt(i);
      if (!(isDigitUnit(c) ||
          c == _minus ||
          c == _colon ||
          c == _dot ||
          c == _plus ||
          c == _space ||
          (c | 0x20) == 0x74 ||
          (c | 0x20) == 0x7A)) {
        return false;
      }
    }
    return true;
  }

  static bool _isNumber(TokenScanner s, int from, int to) {
    var i = from;
    if (i < to && (s.unitAt(i) == _plus || s.unitAt(i) == _minus)) {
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
          if (!_isRadixDigit(base, c) && c != _underscore) {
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
      } else if (c == _underscore && digits > 0) {
        continue;
      } else if (c == _dot && !dot && !exponent && digits > 0) {
        dot = true;
      } else if ((c | 0x20) == 0x65 && digits > 0 && !exponent) {
        exponent = true;
        final sign = s.unitAt(k + 1);
        if (k + 1 < to && (sign == _plus || sign == _minus)) {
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

const _hash = 0x23;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _comma = 0x2C;
const _dot = 0x2E;
const _equals = 0x3D;
const _minus = 0x2D;
const _plus = 0x2B;
const _colon = 0x3A;
const _space = 0x20;
const _underscore = 0x5F;
