/// CSS, SCSS, and Less language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';

/// CSS (plus SCSS and Less extensions): selectors, at-rules, properties,
/// numbers with units, hex colors, strings, `url(...)`, functions,
/// `!important`, custom properties (`--x`), and multiline `/* */` comments.
const cssLanguage = Language(
  name: 'css',
  aliases: ['scss', 'less'],
  extensions: ['css', 'scss', 'less'],
  lexer: CssLexer(),
);

/// Stateless lexer for CSS stylesheets and inline `style="..."` declaration
/// lists (when [declarations] is `true`).
final class CssLexer extends Lexer {
  /// Creates a CSS lexer; set [declarations] for inline style attributes.
  const CssLexer({this.declarations = false});

  /// Whether input begins inside a declaration block.
  final bool declarations;

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil4(0x2F, 0x7B, 0x7D, 0x3A) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    final base = declarations ? 1 : 0;
    final pooled = s.lexerScratch;
    final _Line line;
    if (pooled is _Line) {
      s.lexerScratch = null;
      line = pooled..reset(s, base);
    } else {
      line = _Line(s, base);
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => line.comment(frame!),
        _value => line.value(frame!),
        _ => line.statement(frame),
      };
    }
    s.lexerScratch = line;
    return s.states.idOf(frame);
  }
}

const _comment = 0;
const _block = 1; // flags: nesting depth
const _value = 2;

final class _Line {
  _Line(this.s, this.base);

  TokenScanner s;
  int base;
  var _stopFrom = -1;
  var _stop = -1;

  void reset(TokenScanner scanner, int nextBase) {
    s = scanner;
    base = nextBase;
    _stopFrom = -1;
    _stop = -1;
  }

  LexStateNode? comment(LexStateNode frame) {
    final close = s.indexOf('*/');
    s.emit(TokenKind.comment, close < 0 ? s.length : close + 2);
    return close < 0 ? frame : frame.parent;
  }

  int _depth(LexStateNode? frame) => frame?.flags ?? base;

  LexStateNode? _blockAt(int depth) =>
      depth <= base ? null : s.states.node(_block, flags: depth);

  int _nextStop(int from) {
    if (_stopFrom >= 0 && from >= _stopFrom && (_stop < 0 || from <= _stop)) {
      return _stop;
    }
    final len = s.length;
    var i = from;
    while (i < len) {
      final c = s.unitAt(i);
      if (c == _openBrace || c == _semicolon || c == _closeBrace) {
        break;
      }
      i++;
    }
    _stopFrom = from;
    return _stop = i < len ? i : -1;
  }

  LexStateNode? statement(LexStateNode? frame) {
    var current = frame;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      final depth = _depth(current);
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _slash && next == _star) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment, parent: current);
      } else if (c == _openBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        current = _blockAt(depth + 1);
      } else if (c == _closeBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        if (depth > base) {
          current = _blockAt(depth - 1);
        }
      } else if (c == _semicolon || c == _comma) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == _at) {
        s.emit(TokenKind.keyword, _scanNamePart(s, s.pos + 1));
      } else if (depth > 0) {
        final property = _property();
        if (property > 0) {
          s
            ..emit(TokenKind.property, property)
            ..emit(TokenKind.plain, s.skipBlanks())
            ..emitLength(TokenKind.punctuation, 1);
          return s.states.node(_value, parent: current);
        }
        _selector();
      } else {
        _selector();
      }
    }
    return current;
  }

  int _property() {
    final start = s.pos;
    final nameEnd = _scanNamePart(s, start);
    if (nameEnd == start) {
      return 0;
    }
    final i = s.skipBlanks(nameEnd);
    if (i >= s.length || s.unitAt(i) != _colon) {
      return 0;
    }
    final after = i + 1 < s.length ? s.unitAt(i + 1) : -1;
    if (after == _colon) {
      return 0;
    }
    final stop = _nextStop(i + 1);
    if (stop >= 0) {
      return s.unitAt(stop) == _openBrace ? 0 : nameEnd;
    }
    final custom = s.startsWithAt('--', start);
    return custom || after == -1 || isBlankUnit(after) ? nameEnd : 0;
  }

  void _selector() {
    final c = s.current;
    if (c == _quote || c == _doubleQuote) {
      _string();
    } else if (c == _openBracket) {
      s.emitLength(TokenKind.punctuation, 1);
      s.emit(TokenKind.attribute, _scanNamePart(s, s.pos));
      s.emit(TokenKind.operator, s.scanUntil2(_closeBracket, _quote));
      if (!s.atEnd && s.current != _closeBracket) {
        _string();
      }
    } else if (c == _closeBracket || c == _openParen || c == _closeParen) {
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == _gt || c == _plus || c == _tilde) {
      s.emitLength(TokenKind.operator, 1);
    } else {
      var end = _scanSelectorPart(s, s.pos);
      if (end == s.pos) {
        end = s.pos + 1;
      }
      s.emit(TokenKind.selector, end);
    }
  }

  void _string() {
    final quote = s.current;
    final len = s.length;
    var i = s.pos + 1;
    while (i < len) {
      final c = s.unitAt(i);
      if (c == _backslash) {
        i = s.characterEnd(i + 1);
      } else if (c == quote) {
        i++;
        break;
      } else {
        i++;
      }
    }
    s.emit(TokenKind.string, i > len ? len : i);
  }

  LexStateNode? value(LexStateNode frame) {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _slash && next == _star) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment, parent: frame);
      } else if (c == _semicolon) {
        s.emitLength(TokenKind.punctuation, 1);
        return frame.parent;
      } else if (c == _closeBrace || c == _openBrace) {
        return frame.parent;
      } else if (c == _quote || c == _doubleQuote) {
        _string();
      } else if (c == _hash && isHexUnit(next)) {
        s.emit(TokenKind.constant, _scanNamePart(s, s.pos + 1));
      } else if (isDigitUnit(c) ||
          (c == _dot || c == _minus || c == _plus) &&
              (isDigitUnit(next) || next == _dot && isDigitUnit(s.peek(2)))) {
        _number();
      } else if (c == _bang) {
        s.emit(TokenKind.keyword, _scanNamePart(s, s.pos + 1));
      } else if (isIdentStartUnit(c) || c == _minus) {
        _name();
      } else if (c == _slash ||
          c == _comma ||
          c == _star ||
          c == _plus ||
          c == _minus) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == _openParen ||
          c == _closeParen ||
          c == _colon ||
          c == _openBracket ||
          c == _closeBracket) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return frame;
  }

  void _number() {
    final len = s.length;
    var i = s.pos;
    if (s.unitAt(i) == _plus || s.unitAt(i) == _minus) {
      i++;
    }
    while (i < len && (isDigitUnit(s.unitAt(i)) || s.unitAt(i) == _dot)) {
      i++;
    }
    if (i < len &&
        foldAscii(s.unitAt(i)) == 0x65 &&
        i + 1 < len &&
        (isDigitUnit(s.unitAt(i + 1)) ||
            (s.unitAt(i + 1) == _minus || s.unitAt(i + 1) == _plus) &&
                i + 2 < len &&
                isDigitUnit(s.unitAt(i + 2)))) {
      i = s.scanFlags(charDigit, i + 2);
    }
    i = s.scanIdentifier(i);
    if (i < len && s.unitAt(i) == _percent) {
      i++;
    }
    s.emit(TokenKind.number, i);
  }

  void _name() {
    final start = s.pos;
    final end = _scanNamePart(s, start);
    final isCall = end < s.length && s.unitAt(end) == _openParen;
    if (isCall && s.isWord(start, end, 'url')) {
      _url(end);
    } else if (isCall) {
      s.emit(TokenKind.function, end);
    } else if (end - start > 2 && s.startsWithAt('--', start)) {
      s.emit(TokenKind.variable, end);
    } else {
      s.emit(TokenKind.plain, end);
    }
  }

  void _url(int nameEnd) {
    s
      ..emit(TokenKind.function, nameEnd)
      ..emitLength(TokenKind.punctuation, 1);
    var i = s.skipBlanks();
    s.emit(TokenKind.plain, i);
    if (i >= s.length) {
      return;
    }
    final c = s.unitAt(i);
    if (c == _quote || c == _doubleQuote) {
      return;
    }
    final len = s.length;
    while (i < len && s.unitAt(i) != _closeParen && !isBlankUnit(s.unitAt(i))) {
      i++;
    }
    s.emit(TokenKind.string, i);
  }
}

int _scanNamePart(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final u = s.unitAt(i);
    if (!isIdentPartUnit(u) && u != _minus) {
      break;
    }
    i++;
  }
  return i;
}

int _scanSelectorPart(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final u = s.unitAt(i);
    if (!isIdentPartUnit(u) &&
        u != _minus &&
        u != _dot &&
        u != _hash &&
        u != _colon &&
        u != _star &&
        u != _percent &&
        u != _backslash &&
        u != _amp) {
      break;
    }
    i++;
  }
  return i;
}

const _slash = 0x2F;
const _star = 0x2A;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _dot = 0x2E;
const _at = 0x40;
const _hash = 0x23;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _semicolon = 0x3B;
const _colon = 0x3A;
const _comma = 0x2C;
const _minus = 0x2D;
const _plus = 0x2B;
const _gt = 0x3E;
const _tilde = 0x7E;
const _bang = 0x21;
const _percent = 0x25;
const _amp = 0x26;
