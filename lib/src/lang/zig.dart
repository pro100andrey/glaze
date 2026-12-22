/// Zig and ZON language definition and stateless lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Zig (and `.zon` manifests): keywords, built-in and arbitrary-width integer
/// types (`i1`–`i65535`, `u1`–`u65535`), `@builtin` annotations, `@"..."`
/// escaped identifiers, `\\` multiline string lines, `///`/`//!` doc comments,
/// numbers, and operators.
const zigLanguage = Language(
  name: 'zig',
  aliases: ['zon'],
  extensions: ['zig', 'zon'],
  lexer: _ZigLexer(),
);

const _kwBit = 1;
const _typeBit = 2;
const _constBit = 4;

final _words = WordTable.combine([
  (
    'addrspace align allowzero and anyframe anytype asm async await break '
            'callconv catch comptime const continue defer else enum errdefer '
            'error export extern fn for if inline linksection noalias noinline '
            'nosuspend opaque or orelse packed pub resume return struct '
            'suspend switch test threadlocal try union unreachable '
            'usingnamespace var volatile while'
        .split(' '),
    _kwBit,
  ),
  (
    'bool c_char c_int c_long c_longdouble c_longlong c_short c_uint c_ulong '
            'c_ulonglong c_ushort comptime_float comptime_int f16 f32 f64 f80 '
            'f128 isize noreturn type usize void'
        .split(' '),
    _typeBit,
  ),
  (const ['true', 'false', 'null', 'undefined'], _constBit),
]);

final class _ZigLexer extends Lexer {
  const _ZigLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) => StateId.root;

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final len = s.length;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _slash && s.peek(1) == _slash) {
        final third = s.peek(2);
        final doc = (third == _slash && s.peek(3) != _slash) || third == _bang;
        s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
      } else if (c == _backslash && s.peek(1) == _backslash) {
        s.emitRest(TokenKind.string);
      } else if (c == _doubleQuote || c == _quote) {
        _string(s, c);
      } else if (c == _at) {
        if (s.peek(1) == _doubleQuote) {
          var i = s.pos + 2;
          while (i < len && s.unitAt(i) != _doubleQuote) {
            i += s.unitAt(i) == _backslash ? 2 : 1;
          }
          s.emit(TokenKind.plain, i < len ? i + 1 : len);
        } else if (isIdentStartUnit(s.peek(1))) {
          s.emit(TokenKind.annotation, s.scanIdentifier(s.pos + 1));
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final after = end < len ? s.unitAt(end) : -1;
        final member = s.peek(-1) == _dot && s.peek(-2) != _dot;
        final tag = member ? 0 : s.lookupLastWord(_words, start, end);
        final TokenKind kind;
        if ((tag & _kwBit) != 0) {
          kind = TokenKind.keyword;
        } else if ((tag & _constBit) != 0) {
          kind = TokenKind.constant;
        } else if ((tag & _typeBit) != 0 ||
            (!member && _isZigIntType(s, start, end))) {
          kind = TokenKind.type;
        } else if (after == _openParen) {
          kind = TokenKind.function;
        } else if ((s.wordFlags & wordStartsUpper) != 0) {
          kind = TokenKind.type;
        } else {
          kind = TokenKind.plain;
        }
        s.emit(kind, end);
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == _openBrace ||
          c == _closeBrace) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return StateId.root;
  }

  static void _string(TokenScanner s, int quote) {
    final len = s.length;
    s.emitLength(TokenKind.string, 1);
    while (!s.atEnd) {
      final stop = s.scanUntil2(quote, _backslash);
      s.emit(TokenKind.string, stop);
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
}

bool _isZigIntType(TokenScanner s, int from, int to) {
  final len = to - from;
  if (len < 2 || len > 6) {
    return false;
  }
  final first = s.unitAt(from);
  if (first != 0x69 && first != 0x75) {
    return false;
  }
  var value = 0;
  for (var i = from + 1; i < to; i++) {
    final u = s.unitAt(i);
    if (!isDigitUnit(u)) {
      return false;
    }
    value = value * 10 + (u - 0x30);
  }
  return value >= 1 && value <= 65535;
}

const _slash = 0x2F;
const _bang = 0x21;
const _backslash = 0x5C;
const _doubleQuote = 0x22;
const _quote = 0x27;
const _at = 0x40;
const _dot = 0x2E;
const _openParen = 0x28;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
