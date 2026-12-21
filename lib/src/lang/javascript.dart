/// JavaScript and TypeScript language definitions and lexers (including JSX
/// and TSX).
library;

import 'dart:typed_data';

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// JavaScript: keywords, capitalized types, calls, decorators, numbers,
/// constants, `/** */` JSDoc comments, regex literals vs division, template
/// literals with balanced `${...}` interpolation, and JSX.
const javascriptLanguage = Language(
  name: 'javascript',
  aliases: ['js', 'jsx', 'mjs', 'cjs'],
  extensions: ['js', 'jsx', 'mjs', 'cjs'],
  interpreters: ['node', 'nodejs', 'deno', 'bun'],
  lexer: _ScriptLexer(typescript: false),
);

/// TypeScript: extends JavaScript with TypeScript keywords, built-in types,
/// and TSX generic disambiguation.
const typescriptLanguage = Language(
  name: 'typescript',
  aliases: ['ts', 'tsx', 'mts', 'cts'],
  extensions: ['ts', 'tsx', 'mts', 'cts', 'd.ts'],
  interpreters: ['ts-node', 'tsx'],
  lexer: _ScriptLexer(typescript: true),
);

// Frame modes.
const _comment = 0; // flags: 1 for doc comment
const _string = 1; // flags: quote code unit
const _template = 2;
const _interpolation = 3;
const _jsxTag = 4; // flags: _closing | _named
const _jsxChildren = 5;
const _jsxExpression = 6;
const _jsxString = 7; // flags: quote code unit

const _closing = 1;
const _named = 2;

const _reservedBit = 1;
const _contextualBit = 2;
const _tsContextualBit = 4;
const _tsTypeBit = 8;
const _constantBit = 16;

final _words = WordTable.combine([
  (
    'break case catch class const continue debugger default delete do else '
            'enum export extends finally for function if import in instanceof '
            'new return super switch this throw try typeof var void while with'
        .split(' '),
    _reservedBit,
  ),
  (
    'as async await from get let of set static yield'.split(' '),
    _contextualBit,
  ),
  (
    'abstract accessor asserts declare implements infer interface is keyof '
            'module namespace out override private protected public readonly '
            'satisfies type unique'
        .split(' '),
    _tsContextualBit,
  ),
  (
    'any bigint boolean never number object string symbol unknown void'.split(
      ' ',
    ),
    _tsTypeBit,
  ),
  (
    'true false null undefined NaN Infinity'.split(' '),
    _constantBit,
  ),
]);

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);

final class _ScriptLexer extends Lexer {
  const _ScriptLexer({required this.typescript});

  final bool typescript;

  @override
  StateId lexLine(TokenScanner s, StateId state) => _run(s, state, skip: false);

  @override
  StateId skipLine(TokenScanner s, StateId state) => _run(s, state, skip: true);

  StateId _run(TokenScanner s, StateId state, {required bool skip}) {
    final outer = s.scratch;
    final line = outer is _Line && identical(outer.lexer, this)
        ? outer
        : _Line(s, this);
    final savedSkip = line.skip;
    line.skip = skip;
    s.scratch = line;
    final end = _lex(s, line, s.states[state]);
    line.skip = savedSkip;
    s.scratch = outer;
    return s.states.idOf(end);
  }

  LexStateNode? _lex(TokenScanner s, _Line line, LexStateNode? start) {
    var frame = start;
    if (frame == null && s.pos == 0 && s.startsWith('#!')) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => line.blockComment(frame!),
        _string => line.string(frame!),
        _template => line.template(frame!),
        _interpolation => line.interpolation(frame!),
        _jsxTag => line.jsxTag(frame!),
        _jsxChildren => line.jsxChildren(frame!),
        _jsxExpression => line.jsxExpression(frame!),
        _jsxString => line.jsxString(frame!),
        _ => line.code(),
      };
    }
    if (frame?.mode == _string && !_continues(s)) {
      return frame!.parent;
    }
    return frame;
  }
}

bool _continues(TokenScanner s) {
  var i = s.length;
  while (i > 0 && s.unitAt(i - 1) == _backslash) {
    i--;
  }
  return (s.length - i).isOdd;
}

final class _Line {
  _Line(this.s, this.lexer);

  final TokenScanner s;
  final _ScriptLexer lexer;
  bool get typescript => lexer.typescript;

  var skip = false;
  var regex = true;
  Int32List? _regexEnds;

  LexStateNode? interpolation(LexStateNode frame) {
    final next = s.embed(lexer, frame, _braces);
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.interpolation, 1);
      regex = false;
    }
    return next;
  }

  LexStateNode? code() {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      var value = false;
      var regexEnd = -1;
      if (c == _slash && next == _slash) {
        s.emitRest(TokenKind.comment);
        return null;
      } else if (c == _slash && next == _star) {
        final doc = s.peek(2) == _star && s.peek(3) != _slash;
        s.emitLength(doc ? TokenKind.docComment : TokenKind.comment, 2);
        return s.states.node(_comment, flags: doc ? 1 : 0);
      } else if (c == _slash && regex && (regexEnd = _regexEnd()) > 0) {
        s.emit(TokenKind.regex, regexEnd);
        value = true;
      } else if (c == _quote || c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        regex = false;
        return s.states.node(_string, flags: c);
      } else if (c == _backtick) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(_template);
      } else if (isDigitUnit(c) || c == _dot && isDigitUnit(next)) {
        s.emit(TokenKind.number, s.numberEnd());
        value = true;
      } else if (_isNameStart(c)) {
        value = _name();
      } else if (c == _hash && _isNameStart(next)) {
        s.emit(TokenKind.plain, s.scanDollarIdentifier(s.pos + 1));
        value = true;
      } else if (c == _at && _isNameStart(next)) {
        s.emit(TokenKind.annotation, _dottedNameEnd(s.pos + 1));
      } else if (c == _openBrace || c == _closeBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
        value = c == _closeBrace;
      } else if ((c == _plus || c == _minus) && next == c) {
        s.emitLength(TokenKind.operator, 2);
        value = !regex;
      } else if (c == _less && regex && _startsTag()) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_jsxTag);
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0) {
        s.emitLength(TokenKind.punctuation, 1);
        value = c == _closeParen || c == _closeBracket;
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
      regex = !value;
    }
    return null;
  }

  bool _startsTag() {
    final next = s.peek(1);
    if (next == _greater) {
      return true;
    }
    if (!_isNameStart(next)) {
      return false;
    }
    final from = s.pos + 1;
    final end = _scanTagNamePart(from);
    final after = end < s.length ? s.unitAt(end) : -1;
    if (after != -1 &&
        after != _greater &&
        after != _slash &&
        !isBlankUnit(after)) {
      return false;
    }
    if (typescript) {
      final tag = s.lookupRange(_words, from, end);
      if ((tag & _tsTypeBit) != 0 ||
          end - from == 1 &&
              isUpperUnit(s.unitAt(from)) &&
              (after == _greater || after == _comma)) {
        return false;
      }
    }
    return true;
  }

  int _scanTagNamePart(int from) {
    var i = from;
    final len = s.length;
    while (i < len) {
      final u = s.unitAt(i);
      if (!_isTagNamePart(u)) {
        break;
      }
      i++;
    }
    return i;
  }

  LexStateNode? _endElement(LexStateNode? frame) {
    if (frame == null) {
      regex = false;
    }
    return frame;
  }

  LexStateNode? jsxTag(LexStateNode frame) {
    var current = frame;
    final closing = frame.flags & _closing != 0;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _slash && s.peek(1) == _greater) {
        s.emitLength(TokenKind.punctuation, 2);
        return _endElement(frame.parent);
      } else if (c == _greater) {
        s.emitLength(TokenKind.punctuation, 1);
        if (closing) {
          return _endElement(frame.parent?.parent);
        }
        return s.states.node(_jsxChildren, parent: frame.parent);
      } else if (c == _openBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_jsxExpression, parent: current);
      } else if (c == _quote || c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(_jsxString, flags: c, parent: current);
      } else if (_isNameStart(c)) {
        final end = _scanTagNamePart(s.pos);
        if (current.flags & _named == 0) {
          final lower = isLowerUnit(c);
          final dotted = _hasDot(s, s.pos, end);
          s.emit(lower && !dotted ? TokenKind.tag : TokenKind.type, end);
          current = current.withFlags(current.flags | _named);
        } else {
          s.emit(TokenKind.attribute, end);
        }
      } else if (c == _equals) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emitLength(TokenKind.punctuation, 1);
      }
    }
    return current;
  }

  LexStateNode? jsxChildren(LexStateNode frame) {
    while (!s.atEnd) {
      s.emit(TokenKind.plain, s.scanUntil2(_less, _openBrace));
      if (s.atEnd) {
        break;
      }
      final next = s.peek(1);
      if (s.current == _openBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_jsxExpression, parent: frame);
      }
      if (next == _slash) {
        s.emitLength(TokenKind.punctuation, 2);
        return s.states.node(_jsxTag, flags: _closing, parent: frame);
      }
      if (next == _greater || _isNameStart(next)) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_jsxTag, parent: frame);
      }
      s.emitLength(TokenKind.plain, 1);
    }
    return frame;
  }

  LexStateNode? jsxExpression(LexStateNode frame) {
    final next = s.embed(lexer, frame, _braces);
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.punctuation, 1);
    }
    return next;
  }

  LexStateNode? jsxString(LexStateNode frame) {
    final close = s.indexOfChar(frame.flags);
    s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
    return close < 0 ? frame : frame.parent;
  }

  bool _name() {
    final start = s.pos;
    final end = s.scanWord(allowDollar: true);
    final member = s.peek(-1) == _dot && s.peek(-2) != _dot;
    final tag = s.lookupLastWord(_words, start, end);
    if (skip) {
      s.emit(TokenKind.plain, end);
      if (member) {
        return true;
      }
      final isKw =
          (tag & _reservedBit) != 0 ||
          (tag & _contextualBit) != 0 ||
          (typescript && (tag & _tsContextualBit) != 0);
      return !isKw ||
          s.isWord(start, end, 'this') ||
          s.isWord(start, end, 'super');
    }
    final after = end < s.length ? s.unitAt(end) : -1;
    final call =
        after == _openParen || after == _less && _hasGenericCall(s, end);
    final typeOrPlain = (s.wordFlags & wordStartsUpper) != 0
        ? TokenKind.type
        : TokenKind.plain;
    final TokenKind kind;
    if (member) {
      kind = call ? TokenKind.function : typeOrPlain;
    } else if (typescript && (tag & _tsTypeBit) != 0) {
      kind = TokenKind.type;
    } else if ((tag & _reservedBit) != 0) {
      kind = TokenKind.keyword;
    } else if ((tag & _constantBit) != 0) {
      kind = TokenKind.constant;
    } else if (!call && (tag & _contextualBit) != 0) {
      kind = TokenKind.keyword;
    } else if (!call && typescript && (tag & _tsContextualBit) != 0) {
      kind = TokenKind.keyword;
    } else if (call && (s.wordFlags & wordStartsUpper) == 0) {
      kind = TokenKind.function;
    } else {
      kind = typeOrPlain;
    }
    s.emit(kind, end);
    return kind != TokenKind.keyword ||
        s.isWord(start, end, 'this') ||
        s.isWord(start, end, 'super');
  }

  int _regexEnd() {
    final ends = _regexEnds;
    if (ends == null) {
      final close = _scanRegex(s, s.pos + 1);
      if (close >= 0) {
        return s.scanIdentifier(close + 1);
      }
      _regexEnds = _regexTable(s);
      return -1;
    }
    final close = ends[s.pos + 1];
    return close < 0 ? -1 : s.scanIdentifier(close + 1);
  }

  static int _scanRegex(TokenScanner s, int from) {
    var inClass = false;
    final len = s.length;
    for (var i = from; i < len; i++) {
      switch (s.unitAt(i)) {
        case _backslash:
          i++;
        case _openBracket:
          inClass = true;
        case _closeBracket:
          inClass = false;
        case _slash when !inClass:
          return i;
      }
    }
    return -1;
  }

  static Int32List _regexTable(TokenScanner s) {
    final n = s.length;
    final out = Int32List(n + 2)..fillRange(0, n + 2, -1);
    final inside = Int32List(n + 2)..fillRange(0, n + 2, -1);
    for (var i = n - 1; i >= 0; i--) {
      switch (s.unitAt(i)) {
        case _backslash:
          out[i] = out[i + 2];
          inside[i] = inside[i + 2];
        case _openBracket:
          out[i] = inside[i + 1];
          inside[i] = inside[i + 1];
        case _closeBracket:
          out[i] = out[i + 1];
          inside[i] = out[i + 1];
        case _slash:
          out[i] = i;
          inside[i] = inside[i + 1];
        default:
          out[i] = out[i + 1];
          inside[i] = inside[i + 1];
      }
    }
    return out;
  }

  LexStateNode? string(LexStateNode frame) {
    final quote = frame.flags;
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(quote, _backslash));
      if (s.current == quote) {
        s.emitLength(TokenKind.string, 1);
        regex = false;
        return frame.parent;
      }
      if (!s.atEnd) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      }
    }
    return frame;
  }

  LexStateNode? template(LexStateNode frame) {
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil3(_backtick, _backslash, _dollar));
      final c = s.current;
      if (c == _backtick) {
        s.emitLength(TokenKind.string, 1);
        regex = false;
        return frame.parent;
      } else if (c == _backslash) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      } else if (c == _dollar && s.peek(1) == _openBrace) {
        s.emitLength(TokenKind.interpolation, 2);
        regex = true;
        return s.states.node(_interpolation, parent: frame);
      } else if (c == _dollar) {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame;
  }

  LexStateNode? blockComment(LexStateNode frame) {
    final kind = frame.flags == 1 ? TokenKind.docComment : TokenKind.comment;
    final close = s.indexOf('*/');
    s.emit(kind, close < 0 ? s.length : close + 2);
    return close < 0 ? frame : frame.parent;
  }

  int _dottedNameEnd(int from) {
    var end = s.scanDollarIdentifier(from);
    while (end + 1 < s.length &&
        s.unitAt(end) == _dot &&
        _isNameStart(s.unitAt(end + 1))) {
      end = s.scanDollarIdentifier(end + 1);
    }
    return end;
  }
}

bool _hasDot(TokenScanner s, int from, int to) {
  for (var i = from; i < to; i++) {
    if (s.unitAt(i) == _dot) {
      return true;
    }
  }
  return false;
}

int _escapeEnd(TokenScanner s) {
  final start = s.pos + 1;
  switch (s.peek(1)) {
    case -1:
      return start;
    case _x:
      return _hexEnd(s, start + 1, 2);
    case _u when s.peek(2) == _openBrace:
      final digits = s.scanFlags(charHex, start + 2);
      final count = digits - (start + 2);
      if (count >= 1 &&
          count <= 6 &&
          digits < s.length &&
          s.unitAt(digits) == _closeBrace) {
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
    case _u:
      final digits = s.scanFlags(charHex, start + 1);
      return digits - (start + 1) >= 4 ? start + 5 : start + 1;
  }
  return s.characterEnd(start);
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

int _hexEnd(TokenScanner s, int from, int count) {
  final end = s.scanFlags(charHex, from);
  return end - from > count ? from + count : end;
}

@pragma('vm:prefer-inline')
bool _isNameStart(int unit) => unit >= 0 && unit < 128
    ? (asciiFlags[unit] & charDollarIdentStart) != 0
    : unit >= 0x80;

@pragma('vm:prefer-inline')
bool _isTagNamePart(int unit) =>
    (unit >= 0 && unit < 128
        ? (asciiFlags[unit] & charDollarIdentPart) != 0
        : unit >= 0x80) ||
    unit == _dot ||
    unit == _minus ||
    unit == _colon;

const _slash = 0x2F;
const _plus = 0x2B;
const _minus = 0x2D;
const _star = 0x2A;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backtick = 0x60;
const _backslash = 0x5C;
const _dollar = 0x24;
const _dot = 0x2E;
const _at = 0x40;
const _hash = 0x23;
const _colon = 0x3A;
const _equals = 0x3D;
const _less = 0x3C;
const _greater = 0x3E;
const _comma = 0x2C;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _u = 0x75;
const _x = 0x78;
const _lookahead = 128;
