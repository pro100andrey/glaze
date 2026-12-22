/// Dart language definition and lexer.
library;

import 'dart:typed_data';

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Dart: reserved and contextual keywords, built-in and capitalized types,
/// calls, annotations, symbols, numbers with digit separators, nested block
/// comments, `///` and `/** */` documentation comments, raw and triple-quoted
/// strings, and balanced `${...}` / `$ident` interpolation.
const dartLanguage = Language(
  name: 'dart',
  extensions: ['dart'],
  lexer: _DartLexer(),
);

// Frame modes.
const _comment = 0; // flags: (depth << 1) | doc
const _string = 1; // flags: _double | _triple | _raw
const _interpolation = 2; // embedded Dart; flags: open brace balance

const _double = 1;
const _triple = 2;
const _raw = 4;

const _reservedBit = 1;
const _contextualBit = 2;
const _constantBit = 4;
const _typeBit = 8;

final _words = WordTable.combine([
  (
    'assert break case catch class const continue default do else enum '
            'extends final finally for if in is new rethrow return super '
            'switch this throw try var while with'
        .split(' '),
    _reservedBit,
  ),
  (
    'abstract as async await base covariant deferred export extension '
            'external factory get hide implements import interface late '
            'library mixin on operator part required sealed set show static '
            'sync typedef when yield'
        .split(' '),
    _contextualBit,
  ),
  (const ['true', 'false', 'null'], _constantBit),
  (const ['bool', 'double', 'dynamic', 'int', 'num', 'void'], _typeBit),
]);

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);

final Uint8List _dartSkipStop = _buildDartSkipStop();

Uint8List _buildDartSkipStop() {
  final table = Uint8List(128);
  for (final c in const [
    _quote,
    _doubleQuote,
    _slash,
    _hash,
    _at,
    0x7B,
    0x7D,
  ]) {
    table[c] = 1;
  }
  for (var c = 0; c < 128; c++) {
    if ((asciiFlags[c] & charDollarIdentPart) != 0) {
      table[c] = 1;
    }
  }
  return table;
}

final class _DartLexer extends Lexer {
  const _DartLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state], skip: false));

  @override
  StateId skipLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state], skip: true));

  LexStateNode? _lex(
    TokenScanner s,
    LexStateNode? start, {
    required bool skip,
  }) {
    var frame = start;
    if (frame == null &&
        s.pos == 0 &&
        s.current == _hash &&
        s.peek(1) == 0x21) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame!, skip: skip),
        _interpolation => _interpolate(s, frame!, skip: skip),
        _ => _code(s, skip: skip),
      };
    }
    var carried = frame;
    while (carried != null &&
        carried.mode == _string &&
        carried.flags & _triple == 0) {
      carried = carried.parent;
    }
    return carried;
  }

  LexStateNode? _interpolate(
    TokenScanner s,
    LexStateNode frame, {
    required bool skip,
  }) {
    final ended = s.embedBalanced(
      this,
      _braces,
      balance: frame.flags,
      inner: s.states.idOf(frame.inner),
      skip: skip,
    );
    if (ended) {
      s.emitLength(TokenKind.interpolation, 1);
      return frame.parent;
    }
    return s.states.node(
      _interpolation,
      flags: s.embedBalance,
      parent: frame.parent,
      inner: s.states[s.embedGuest],
    );
  }

  LexStateNode? _code(TokenScanner s, {required bool skip}) {
    while (!s.atEnd) {
      if (skip) {
        final next = s.scanOutsideTable(_dartSkipStop, null, true);
        if (next > s.pos) {
          s.advance(next - s.pos);
          continue;
        }
      }
      final c = s.current;
      if (c == 0x20 || c == 0x09) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (_isNameStart(c)) {
        if (c == _r) {
          final next = s.peek(1);
          if (next == _quote || next == _doubleQuote) {
            if (s.peek(2) != next || s.peek(3) != next) {
              final close = s.indexOfChar(next, s.pos + 2);
              if (close >= 0) {
                s.emit(TokenKind.string, close + 1);
                continue;
              }
            }
            return _openString(s, 1);
          }
        }
        if (skip) {
          s.emit(TokenKind.plain, s.scanDollarIdentifier());
        } else {
          _name(s);
        }
      } else if (c == _openBrace || c == _closeBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 && c != _dot) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == _quote || c == _doubleQuote) {
        final second = s.peek(1);
        if (second == c && s.peek(2) != c) {
          s.emitLength(TokenKind.string, 2);
          continue;
        }
        if (second != c || s.peek(2) != c) {
          final stop = s.scanUntil3(c, _backslash, _dollar, s.pos + 1);
          if (stop < s.length && s.unitAt(stop) == c) {
            s.emit(TokenKind.string, stop + 1);
            continue;
          }
        }
        return _openString(s, 0);
      } else if (c == _slash) {
        final next = s.peek(1);
        if (next == _slash) {
          final doc = s.peek(2) == _slash && s.peek(3) != _slash;
          s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
        } else if (next == _star) {
          final doc = s.peek(2) == _star && s.peek(3) != _slash;
          final kind = doc ? TokenKind.docComment : TokenKind.comment;
          final close = s.indexFrom('*/', s.pos + 2);
          if (close >= 0) {
            final nested = s.indexFrom('/*', s.pos + 2);
            if (nested < 0 || nested > close) {
              s.emit(kind, close + 2);
              continue;
            }
          }
          s.emitLength(kind, 2);
          return s.states.node(_comment, flags: 2 | (doc ? 1 : 0));
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (isDigitUnit(c) || c == _dot && isDigitUnit(s.peek(1))) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c == _at) {
        s.emit(
          skip ? TokenKind.plain : TokenKind.annotation,
          _dottedNameEnd(s, s.pos + 1),
        );
      } else if (c == _hash) {
        final end = _isNameStart(s.peek(1))
            ? _dottedNameEnd(s, s.pos + 1)
            : s.scanFlags(charCOp, s.pos + 1);
        s.emit(skip ? TokenKind.plain : TokenKind.constant, end);
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == _dot) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return null;
  }

  void _name(TokenScanner s) {
    final start = s.pos;
    final end = s.scanWord(allowDollar: true);
    final member = s.peek(-1) == _dot && s.peek(-2) != _dot;
    final after = end < s.length ? s.unitAt(end) : -1;
    final call =
        after == _openParen || after == _less && _hasGenericCall(s, end);
    final wf = s.wordFlags;
    final startsUpper = (wf & wordStartsUpper) != 0;
    final typeOrPlain = startsUpper ? TokenKind.type : TokenKind.plain;
    final TokenKind kind;
    if (member) {
      kind = call ? TokenKind.function : typeOrPlain;
    } else if (startsUpper) {
      kind = TokenKind.type;
    } else {
      final tag = s.lookupLastWord(_words, start, end);
      if ((tag & _reservedBit) != 0) {
        kind = TokenKind.keyword;
      } else if ((tag & _constantBit) != 0) {
        kind = TokenKind.constant;
      } else if ((tag & _typeBit) != 0) {
        kind = TokenKind.type;
      } else if (!call && (tag & _contextualBit) != 0) {
        kind = TokenKind.keyword;
      } else if (call) {
        kind = TokenKind.function;
      } else {
        kind = TokenKind.plain;
      }
    }
    s.emit(kind, end);
  }

  LexStateNode _openString(TokenScanner s, int prefix) {
    final quote = s.peek(prefix);
    final triple = s.peek(prefix + 1) == quote && s.peek(prefix + 2) == quote;
    s.emitLength(TokenKind.string, prefix + (triple ? 3 : 1));
    return s.states.node(
      _string,
      flags:
          (quote == _doubleQuote ? _double : 0) |
          (triple ? _triple : 0) |
          (prefix > 0 ? _raw : 0),
    );
  }

  LexStateNode? _stringBody(
    TokenScanner s,
    LexStateNode frame, {
    required bool skip,
  }) {
    final quote = frame.flags & _double != 0 ? _doubleQuote : _quote;
    final triple = frame.flags & _triple != 0;
    final raw = frame.flags & _raw != 0;
    final len = s.length;
    while (!s.atEnd) {
      final end = raw
          ? s.indexOfChar(quote)
          : s.scanUntil3(quote, _backslash, _dollar);
      s.emit(TokenKind.string, end < 0 ? len : end);
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == quote) {
        if (!triple) {
          s.emitLength(TokenKind.string, 1);
          return frame.parent;
        }
        if (s.peek(1) == quote && s.peek(2) == quote) {
          final run = s.scanRunOf(quote) - s.pos;
          s.emitLength(TokenKind.string, run > 3 && run < 6 ? run : 3);
          return frame.parent;
        }
        s.emitLength(TokenKind.string, 1);
      } else if (c == _backslash) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      } else if (c == _dollar) {
        final next = s.peek(1);
        if (next == _openBrace) {
          s.emitLength(TokenKind.interpolation, 2);
          if (s.embedBalanced(this, _braces, skip: skip)) {
            s.emitLength(TokenKind.interpolation, 1);
            continue;
          }
          return s.states.node(
            _interpolation,
            flags: s.embedBalance,
            parent: frame,
            inner: s.states[s.embedGuest],
          );
        }
        if (isAsciiIdentStartUnit(next)) {
          s.emit(
            TokenKind.variable,
            s.scanFlags(charAsciiIdentPart, s.pos + 1),
          );
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      }
    }
    return frame;
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final doc = frame.flags & 1;
    final kind = doc == 1 ? TokenKind.docComment : TokenKind.comment;
    var depth = frame.flags >> 1;
    final len = s.length;
    var i = s.pos;
    while (i < len) {
      final at = s.scanUntil2(_slash, _star, i);
      if (at >= len) {
        i = len;
        break;
      }
      final c = s.unitAt(at);
      if (c == _slash && s.unitAt(at + 1) == _star) {
        depth++;
        i = at + 2;
      } else if (c == _star && s.unitAt(at + 1) == _slash) {
        depth--;
        i = at + 2;
        if (depth == 0) {
          s.emit(kind, i);
          return frame.parent;
        }
      } else {
        i = at + 1;
      }
    }
    s.emit(kind, i);
    final clamped = depth > StateTable.maxDepth ? StateTable.maxDepth : depth;
    return frame.withFlags((clamped << 1) | doc);
  }
}

int _escapeEnd(TokenScanner s) {
  final start = s.pos + 1;
  switch (s.peek(1)) {
    case -1:
      return start;
    case _x:
      return _hexEnd(s, start + 1, 2);
    case _u when s.peek(2) == _openBrace:
      return _bracedUnicodeEnd(s, start);
    case _u:
      final digits = s.scanFlags(charHex, start + 1);
      return digits - (start + 1) >= 4 ? start + 5 : start + 1;
  }
  return s.characterEnd(start);
}

int _bracedUnicodeEnd(TokenScanner s, int start) {
  final digits = s.scanFlags(charHex, start + 2);
  final count = digits - (start + 2);
  if (count >= 1 && count <= 6 && s.unitAt(digits) == _closeBrace) {
    var value = 0;
    for (var i = start + 2; i < digits; i++) {
      final u = s.unitAt(i);
      value = value * 16 + (u <= 0x39 ? u - 0x30 : (u | 0x20) - 0x61 + 10);
    }
    if (value <= 0x10FFFF) {
      return digits + 1;
    }
  }
  return start + 1;
}

bool _hasGenericCall(TokenScanner s, int open) {
  var depth = 0;
  final len = s.length;
  final limit = open + _lookahead < len ? open + _lookahead : len;
  for (var i = open; i < limit; i++) {
    final u = s.unitAt(i);
    if (u == _less) {
      depth++;
    } else if (u == _greater) {
      if (--depth == 0) {
        final j = s.skipBlanks(i + 1);
        return s.unitAt(j) == _openParen;
      }
    } else if (u == 0x3B ||
        u == _openBrace ||
        u == _closeBrace ||
        u == _doubleQuote ||
        u == _quote) {
      return false;
    }
  }
  return false;
}

int _hexEnd(TokenScanner s, int from, int count) {
  final end = s.scanFlags(charHex, from);
  return end - from > count ? from + count : end;
}

int _dottedNameEnd(TokenScanner s, int from) {
  var end = s.scanDollarIdentifier(from);
  while (end > from &&
      s.unitAt(end) == _dot &&
      _isNameStart(s.unitAt(end + 1))) {
    end = s.scanDollarIdentifier(end + 1);
  }
  return end;
}

@pragma('vm:prefer-inline')
bool _isNameStart(int unit) => unit >= 0 && unit < 128
    ? (asciiFlags[unit] & charDollarIdentStart) != 0
    : unit >= 0x80;

const _slash = 0x2F;
const _star = 0x2A;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _dollar = 0x24;
const _dot = 0x2E;
const _at = 0x40;
const _hash = 0x23;
const _less = 0x3C;
const _greater = 0x3E;
const _openParen = 0x28;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _r = 0x72;
const _u = 0x75;
const _x = 0x78;
const _lookahead = 128;
