/// Python language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/lexer_common.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Python: reserved and statement-leading soft keywords (`match`, `case`,
/// `type`), built-in and capitalized types, decorators, numbers, comments,
/// raw/byte/format/template string prefixes (parsed without allocating
/// substrings), triple quotes, and f-/t-string balanced interpolation fields.
const pythonLanguage = Language(
  name: 'python',
  aliases: ['py', 'py3', 'python3'],
  extensions: ['py', 'pyi', 'pyw'],
  interpreters: ['python', 'python2', 'python3', 'pypy', 'pypy3'],
  editing: EditingData.hashStyle,
  lexer: _PythonLexer(),
);

// Frame modes.
const _string = 0; // flags: _double | _triple | _raw | _format
const _field = 1; // flags: open bracket depth
const _spec = 2;

const _double = 1;
const _triple = 2;
const _raw = 4;
const _format = 8;

const _reservedBit = 1;
const _softBit = 2;
const _notAfterSoftBit = 4;
const _constantBit = 8;
const _typeBit = 16;

final _words = WordTable.combine([
  (
    'and as assert async await break class continue def del elif else except '
            'finally for from global if import in is lambda nonlocal not or '
            'pass raise return try while with yield'
        .split(' '),
    _reservedBit,
  ),
  (const ['match', 'case', 'type'], _softBit),
  (const ['and', 'else', 'if', 'in', 'is', 'or'], _notAfterSoftBit),
  (const ['True', 'False', 'None'], _constantBit),
  (
    'bool bytearray bytes complex dict float frozenset int list memoryview '
            'object range set slice str tuple type'
        .split(' '),
    _typeBit,
  ),
]);

final class _PythonLexer extends Lexer {
  const _PythonLexer();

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
    if (skip &&
        frame == null &&
        !s.isBalancedGuest &&
        s.scanUntil2(chQuote, chDoubleQuote, 0) == s.length) {
      return null;
    }
    final pooled = s.lexerScratch;
    final _Line line;
    if (pooled is _Line) {
      s.lexerScratch = null;
      line = pooled..reset(s, skip: skip);
    } else {
      line = _Line(s, skip: skip)..reset(s, skip: skip);
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _string => line.string(frame!),
        _spec => line.spec(frame!),
        _ => line.code(frame),
      };
    }
    var carried = frame;
    for (var f = frame; f != null; f = f.parent) {
      if (f.mode == _string &&
          f.flags & _triple == 0 &&
          !(identical(f, frame) && _continues(s))) {
        carried = f.parent;
      }
    }
    s.lexerScratch = line;
    return carried;
  }
}

bool _continues(TokenScanner s) {
  var i = s.length;
  while (i > 0 && s.unitAt(i - 1) == chBackslash) {
    i--;
  }
  return (s.length - i).isOdd;
}

/// Zero-allocation string prefix lookup over 1–2 ASCII characters; returns
/// `-1` when `[start, end)` is not a valid Python string prefix.
int _prefixFlags(TokenScanner s, int start, int end) {
  final len = end - start;
  if (len == 1) {
    return switch (foldAscii(s.unitAt(start))) {
      0x72 => _raw, // r
      0x75 || 0x62 => 0, // u, b
      0x66 || 0x74 => _format, // f, t
      _ => -1,
    };
  }
  if (len == 2) {
    final a = foldAscii(s.unitAt(start));
    final b = foldAscii(s.unitAt(start + 1));
    if (a == 0x62 && b == 0x72 || a == 0x72 && b == 0x62) {
      return _raw;
    }
    if ((a == 0x66 || a == 0x74) && b == 0x72 ||
        a == 0x72 && (b == 0x66 || b == 0x74)) {
      return _raw | _format;
    }
  }
  return -1;
}

final class _Line {
  _Line(this.s, {required this.skip});

  TokenScanner s;
  bool skip;
  TokenKind? declared;
  var _indent = 0;

  void reset(TokenScanner scanner, {required bool skip}) {
    s = scanner;
    this.skip = skip;
    declared = null;
    _indent = scanner.skipBlanks(0);
  }

  LexStateNode? code(LexStateNode? frame) {
    var field = frame;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      final declares = declared;
      declared = null;
      if (c == chHash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chQuote || c == chDoubleQuote) {
        return _openString(0, 0, field);
      } else if (isDigitUnit(c) || c == chDot && isDigitUnit(next)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final opened = _name(field, declares);
        if (opened != null) {
          return opened;
        }
      } else if (c == chAt &&
          field == null &&
          _indent == s.pos &&
          isIdentStartUnit(next)) {
        s.emit(TokenKind.annotation, _dottedNameEnd(s.pos + 1));
      } else if (c == chColon && next == chEquals) {
        s.emitLength(TokenKind.operator, 2);
      } else if (c == chColon && field != null && field.flags == 0) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_spec, parent: field.parent);
      } else if (c == chOpenParen || c == chOpenBracket || c == chOpenBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        field = field?.withFlags(field.flags + 1);
      } else if (c == chCloseParen ||
          c == chCloseBracket ||
          c == chCloseBrace) {
        if (field != null && field.flags == 0 && c == chCloseBrace) {
          s.emitLength(TokenKind.interpolation, 1);
          return field.parent;
        }
        s.emitLength(TokenKind.punctuation, 1);
        if (field != null) {
          field = field.withFlags(field.flags > 0 ? field.flags - 1 : 0);
        }
      } else if (c < 128 && ((asciiFlags[c] & charCOp) != 0 || c == chAt)) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chComma ||
          c == chDot ||
          c == chColon ||
          c == chSemicolon) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return field;
  }

  LexStateNode? _name(LexStateNode? field, TokenKind? declares) {
    final start = s.pos;
    final end = skip ? s.scanIdentifier() : s.scanWord();
    final after = end < s.length ? s.unitAt(end) : -1;
    if ((after == chQuote || after == chDoubleQuote) && end - start <= 2) {
      final flags = _prefixFlags(s, start, end);
      if (flags >= 0) {
        return _openString(end - start, flags, field);
      }
    }
    if (skip) {
      s.emit(TokenKind.plain, end);
      return null;
    }
    final member = s.peek(-1) == chDot;
    final call = after == chOpenParen;
    final tag = s.lookupLastWord(_words, start, end);
    final typeOrPlain = (s.wordFlags & wordStartsUpper) != 0
        ? TokenKind.type
        : TokenKind.plain;
    final TokenKind kind;
    if (member) {
      kind = call ? TokenKind.function : typeOrPlain;
    } else if ((tag & _reservedBit) != 0) {
      kind = TokenKind.keyword;
    } else if (declares != null) {
      kind = declares;
    } else if ((tag & _constantBit) != 0) {
      kind = TokenKind.constant;
    } else if ((tag & _softBit) != 0 && _startsStatement(field, start, end)) {
      kind = TokenKind.keyword;
    } else if ((tag & _typeBit) != 0) {
      kind = TokenKind.type;
    } else if (call && (s.wordFlags & wordStartsUpper) == 0) {
      kind = TokenKind.function;
    } else {
      kind = typeOrPlain;
    }
    s.emit(kind, end);
    if (!member) {
      if (s.isWord(start, end, 'def')) {
        declared = TokenKind.function;
      } else if (s.isWord(start, end, 'class')) {
        declared = TokenKind.type;
      }
    }
    return null;
  }

  bool _startsStatement(LexStateNode? field, int start, int end) {
    if (field != null || _indent != start) {
      return false;
    }
    final operand = s.skipBlanks(end);
    if (operand == end || operand >= s.length) {
      return false;
    }
    final c = s.unitAt(operand);
    if (isIdentStartUnit(c)) {
      final tag = s.lookupRange(_words, operand, s.scanIdentifier(operand));
      return (tag & _notAfterSoftBit) == 0;
    }
    return isDigitUnit(c) ||
        c == chQuote ||
        c == chDoubleQuote ||
        c == chOpenParen ||
        c == chOpenBracket ||
        c == chOpenBrace ||
        c == chMinus;
  }

  LexStateNode _openString(int prefix, int flags, LexStateNode? outer) {
    final quote = s.peek(prefix);
    final triple = s.peek(prefix + 1) == quote && s.peek(prefix + 2) == quote;
    s.emitLength(TokenKind.string, prefix + (triple ? 3 : 1));
    return s.states.node(
      _string,
      flags:
          flags |
          (quote == chDoubleQuote ? _double : 0) |
          (triple ? _triple : 0),
      parent: outer,
    );
  }

  LexStateNode? string(LexStateNode frame) {
    final quote = frame.flags & _double != 0 ? chDoubleQuote : chQuote;
    final triple = frame.flags & _triple != 0;
    final raw = frame.flags & _raw != 0;
    final format = frame.flags & _format != 0;
    while (!s.atEnd) {
      final end = format
          ? s.scanUntil4(quote, chBackslash, chOpenBrace, chCloseBrace)
          : s.scanUntil2(quote, chBackslash);
      s.emit(TokenKind.string, end);
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      final next = s.peek(1);
      if (c == quote) {
        if (!triple) {
          s.emitLength(TokenKind.string, 1);
          return frame.parent;
        }
        if (next == quote && s.peek(2) == quote) {
          // Counted only up to 6, so a long quote run stays linear.
          var run = 3;
          while (run < 6 && s.peek(run) == quote) {
            run++;
          }
          s.emitLength(TokenKind.string, run < 6 ? run : 3);
          return frame.parent;
        }
        s.emitLength(TokenKind.string, 1);
      } else if (c == chBackslash) {
        if (format && (next == chOpenBrace || next == chCloseBrace)) {
          s.emitLength(TokenKind.string, 1); // `\` escapes no brace
        } else if (raw) {
          s.emit(TokenKind.string, s.characterEnd(s.pos + 1));
        } else {
          s.emit(TokenKind.escape, _escapeEnd());
        }
      } else if (c == chOpenBrace && next == chOpenBrace ||
          c == chCloseBrace && next == chCloseBrace) {
        s.emitLength(TokenKind.escape, 2);
      } else if (c == chOpenBrace) {
        s.emitLength(TokenKind.interpolation, 1);
        return s.states.node(_field, parent: frame);
      } else if (c == chCloseBrace) {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame;
  }

  LexStateNode? spec(LexStateNode frame) {
    s.emit(TokenKind.string, s.scanUntil2(chOpenBrace, chCloseBrace));
    if (s.atEnd) {
      return frame;
    }
    final isOpen = s.current == chOpenBrace;
    s.emitLength(isOpen ? TokenKind.interpolation : TokenKind.interpolation, 1);
    return isOpen ? s.states.node(_field, parent: frame) : frame.parent;
  }

  int _escapeEnd() {
    final start = s.pos + 1;
    switch (s.peek(1)) {
      case -1:
        return start;
      case 0x78: // x
        return _digitsUpTo(start + 1, 2, charHex);
      case 0x75: // u
        return _digitsUpTo(start + 1, 4, charHex);
      case 0x55: // U
        return _digitsUpTo(start + 1, 8, charHex);
      case 0x4E when s.peek(2) == chOpenBrace: // N{
        final close = s.indexOfChar(chCloseBrace, start);
        return close < 0 ? s.length : close + 1;
      case >= 0x30 && <= 0x37:
        return _digitsUpTo(start, 3, charOctal);
    }
    return s.characterEnd(start);
  }

  int _digitsUpTo(int from, int count, int mask) {
    final end = s.scanFlags(mask, from);
    return end - from > count ? from + count : end;
  }

  int _dottedNameEnd(int from) => scanDottedIdent(s, from);
}
