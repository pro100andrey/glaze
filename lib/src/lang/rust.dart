/// Rust language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Rust: keywords, primitive and capitalized types, functions, macros (`foo!`),
/// attributes (`#[...]` / `#![...]`), lifetimes (`'a`), macro variables
/// (`$x`), `///`/`//!`/`/**`/`/*!` documentation comments, nested block
/// comments, byte/C strings, and raw `r#"..."#` strings.
const rustLanguage = Language(
  name: 'rust',
  aliases: ['rs'],
  extensions: ['rs'],
  lexer: _RustLexer(),
);

// Frame modes.
const _comment = 0; // flags: (depth << 1) | doc
const _string = 1;
const _raw = 2; // flags: hash count

const _kwBit = 1;
const _declaresTypeBit = 2;
const _typeBit = 4;
const _constBit = 8;

final _words = WordTable.combine([
  (
    'as async await break const continue crate dyn else enum extern fn for '
            'if impl in let loop match mod move mut pub ref return self static '
            'struct super trait type unsafe use where while abstract become '
            'box do final gen macro override priv try typeof unsized virtual '
            'yield'
        .split(' '),
    _kwBit,
  ),
  (const ['enum', 'struct', 'trait', 'type', 'union'], _declaresTypeBit),
  (
    'bool char str i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 '
            'f64'
        .split(' '),
    _typeBit,
  ),
  (const ['true', 'false'], _constBit),
]);

final class _RustLexer extends Lexer {
  const _RustLexer();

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
    if (frame == null && s.startsWith('#!') && !s.startsWith('#![')) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    TokenKind? declared;
    while (!s.atEnd) {
      if (frame != null) {
        frame = switch (frame.mode) {
          _comment => _blockComment(s, frame),
          _string => _stringBody(s, frame),
          _ => _rawBody(s, frame),
        };
        continue;
      }
      final c = s.current;
      final next = s.peek(1);
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      final declares = declared;
      declared = null;
      if (c == _slash && next == _slash) {
        final third = s.peek(2);
        final doc = (third == _slash && s.peek(3) != _slash) || third == _bang;
        s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
      } else if (c == _slash && next == _star) {
        final third = s.peek(2);
        final doc = (third == _star && s.peek(3) != _slash) || third == _bang;
        s.emitLength(doc ? TokenKind.docComment : TokenKind.comment, 2);
        frame = s.states.node(_comment, flags: 2 | (doc ? 1 : 0));
      } else if (c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        frame = s.states.node(_string);
      } else if (c == _quote) {
        _character(s, 0);
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final res = _name(s, declares, skip: skip);
        frame = res.$1;
        declared = res.$2;
      } else if (c == _hash &&
          (next == _openBracket ||
              next == _bang && s.peek(2) == _openBracket)) {
        s.emit(
          TokenKind.annotation,
          _scanAttrPath(s, s.pos + (next == _bang ? 3 : 2)),
        );
      } else if (c == _dollar && isIdentStartUnit(next)) {
        s.emit(TokenKind.variable, s.scanIdentifier(s.pos + 1));
      } else if (c < 128 && ((asciiFlags[c] & charCOp) != 0 || c == _at)) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 &&
          ((asciiFlags[c] & charCPunct) != 0 ||
              c == _openBrace ||
              c == _closeBrace)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return frame;
  }

  (LexStateNode?, TokenKind?) _name(
    TokenScanner s,
    TokenKind? declares, {
    required bool skip,
  }) {
    final start = s.pos;
    final end = skip ? s.scanIdentifier() : s.scanWord();
    final after = end < s.length ? s.unitAt(end) : -1;
    final len = end - start;
    if (len <= 2 &&
        (s.isWord(start, end, 'r') ||
            s.isWord(start, end, 'br') ||
            s.isWord(start, end, 'cr'))) {
      final hashes = s.scanRunOf(_hash, end) - end;
      if (s.peek(len + hashes) == _doubleQuote) {
        s.emitLength(TokenKind.string, len + hashes + 1);
        return (s.states.node(_raw, flags: hashes), null);
      }
      if (len == 1 &&
          s.unitAt(start) == 0x72 &&
          hashes == 1 &&
          isIdentStartUnit(s.peek(2))) {
        s.emit(TokenKind.plain, s.scanIdentifier(end + 1));
        return (null, null);
      }
    }
    if (len == 1 &&
        (s.unitAt(start) == 0x62 || s.unitAt(start) == 0x63) &&
        after == _doubleQuote) {
      s.emitLength(TokenKind.string, 2);
      return (s.states.node(_string), null);
    }
    if (len == 1 && s.unitAt(start) == 0x62 && after == _quote) {
      _character(s, 1);
      return (null, null);
    }
    if (skip) {
      s.emit(TokenKind.plain, end);
      return (null, null);
    }
    if (after == _bang && s.peek(len + 1) != _equals) {
      s.emit(TokenKind.function, end + 1);
      return (null, null);
    }
    final member = s.peek(-1) == _dot && s.peek(-2) != _dot;
    final call = after == _openParen || _hasTurbofishCall(s, end);
    final tag = s.lookupLastWord(_words, start, end);
    final typeOrPlain = (s.wordFlags & wordStartsUpper) != 0
        ? TokenKind.type
        : TokenKind.plain;
    final TokenKind kind;
    if (member) {
      kind = call ? TokenKind.function : typeOrPlain;
    } else if ((tag & _kwBit) != 0) {
      kind = TokenKind.keyword;
    } else if (declares != null) {
      kind = declares;
    } else if ((tag & _constBit) != 0) {
      kind = TokenKind.constant;
    } else if ((tag & _typeBit) != 0) {
      kind = TokenKind.type;
    } else if (call && (s.wordFlags & wordStartsUpper) == 0) {
      kind = TokenKind.function;
    } else {
      kind = typeOrPlain;
    }
    s.emit(kind, end);
    TokenKind? nextDeclared;
    if (!member) {
      if (s.isWord(start, end, 'fn')) {
        nextDeclared = TokenKind.function;
      } else if ((tag & _declaresTypeBit) != 0) {
        nextDeclared = TokenKind.type;
      }
    }
    return (null, nextDeclared);
  }

  void _character(TokenScanner s, int prefix) {
    final open = s.pos + prefix;
    if (s.peek(prefix + 1) == _backslash) {
      s.emitLength(TokenKind.string, prefix + 1);
      final end = _escapeEnd(s);
      if (end < s.length && s.unitAt(end) == _quote) {
        s
          ..emit(TokenKind.escape, end)
          ..emitLength(TokenKind.string, 1);
      }
      return;
    }
    final length = _characterLength(s, open + 1);
    final close = open + 1 + length;
    if (length > 0 && close < s.length && s.unitAt(close) == _quote) {
      s.emit(TokenKind.string, close + 1);
    } else if (prefix == 0 && isIdentStartUnit(s.peek(1))) {
      s.emit(TokenKind.type, s.scanIdentifier(open + 1));
    } else {
      s.emitLength(TokenKind.plain, prefix + 1);
    }
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(_doubleQuote, _backslash));
      if (s.current == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return null;
      }
      if (!s.atEnd) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      }
    }
    return frame;
  }

  LexStateNode? _rawBody(TokenScanner s, LexStateNode frame) {
    final hashes = frame.flags;
    for (
      var i = s.indexOfChar(_doubleQuote);
      i >= 0;
      i = s.indexOfChar(_doubleQuote, i + 1)
    ) {
      final end = i + 1 + hashes;
      if (s.scanRunOf(_hash, i + 1) >= end) {
        s.emit(TokenKind.string, end);
        return null;
      }
    }
    s.emitRest(TokenKind.string);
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
          return null;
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

int _scanAttrPath(TokenScanner s, int from) {
  var i = from;
  final len = s.length;
  while (i < len) {
    final u = s.unitAt(i);
    if (!isIdentPartUnit(u) && u != _colon) {
      break;
    }
    i++;
  }
  return i;
}

int _characterLength(TokenScanner s, int i) {
  if (i >= s.length || s.unitAt(i) == _quote) {
    return 0;
  }
  final unit = s.unitAt(i);
  return unit >= 0xD800 && unit < 0xDC00 && i + 1 < s.length ? 2 : 1;
}

int _escapeEnd(TokenScanner s) {
  final start = s.pos + 1;
  switch (s.peek(1)) {
    case -1:
      return start;
    case 0x78: // x
      final end = s.scanFlags(charHex, start + 1);
      return end - start - 1 > 2 ? start + 3 : end;
    case 0x75 when s.peek(2) == _openBrace: // u{
      var count = 0;
      var value = 0;
      var i = start + 2;
      final len = s.length;
      while (i < len) {
        final u = s.unitAt(i);
        if (u == 0x5F) {
          i++;
        } else if (isHexUnit(u)) {
          count++;
          if (count > 6) {
            break;
          }
          final d = u <= 0x39 ? u - 0x30 : (u & 0xDF) - 0x37;
          value = (value << 4) | d;
          i++;
        } else {
          break;
        }
      }
      if (count >= 1 &&
          count <= 6 &&
          value <= 0x10FFFF &&
          i < len &&
          s.unitAt(i) == _closeBrace) {
        return i + 1;
      }
      return start + 1;
  }
  return s.characterEnd(start);
}

bool _hasTurbofishCall(TokenScanner s, int end) {
  if (!s.startsWithAt('::<', end)) {
    return false;
  }
  var depth = 0;
  final len = s.length;
  final limit = end + _lookahead < len ? end + _lookahead : len;
  for (var i = end + 2; i < limit; i++) {
    final u = s.unitAt(i);
    if (u == _less) {
      depth++;
    } else if (u == _greater) {
      if (--depth == 0) {
        final j = s.skipBlanks(i + 1);
        return j < len && s.unitAt(j) == _openParen;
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

const _slash = 0x2F;
const _star = 0x2A;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _dollar = 0x24;
const _dot = 0x2E;
const _at = 0x40;
const _hash = 0x23;
const _bang = 0x21;
const _colon = 0x3A;
const _equals = 0x3D;
const _less = 0x3C;
const _greater = 0x3E;
const _openParen = 0x28;
const _openBracket = 0x5B;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _lookahead = 128;
