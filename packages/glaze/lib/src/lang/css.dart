/// CSS, SCSS, and Less language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';

/// CSS: selectors, at-rules, properties, numbers with units, hex colors,
/// strings, `url(...)`, functions, `!important`, custom properties (`--x`), and
/// multiline `/* */` comments.
///
/// `//` is no comment here; see [scssLanguage].
const cssLanguage = Language(
  name: 'css',
  extensions: ['css'],
  editing: EditingData(
    blockComment: (open: '/*', close: '*/'),
    quotes: '"\'',
  ),
  lexer: CssLexer(),
);

/// SCSS and Less: [cssLanguage] with `//` line comments.
const scssLanguage = Language(
  name: 'scss',
  aliases: ['less'],
  extensions: ['scss', 'less'],
  editing: EditingData.cStyle,
  lexer: CssLexer(lineComments: true),
);

/// Stateless lexer for CSS stylesheets and inline `style="..."` declaration
/// lists (when [declarations] is `true`).
final class CssLexer extends Lexer {
  /// Creates a CSS lexer; set [declarations] for inline style attributes and
  /// [lineComments] for SCSS and Less.
  const CssLexer({this.declarations = false, this.lineComments = false});

  /// Whether input begins inside a declaration block.
  final bool declarations;

  /// Whether `//` starts a comment.
  final bool lineComments;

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
      line = pooled..reset(s, base, lineComments: lineComments);
    } else {
      line = _Line(s, base, lineComments: lineComments);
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
  _Line(this.s, this.base, {required this.lineComments});

  TokenScanner s;
  int base;
  bool lineComments;
  var _stopFrom = -1;
  var _stop = -1;
  // Quotes, one bit each, that no string on the rest of the line closes.
  var _unclosed = 0;

  void reset(
    TokenScanner scanner,
    int nextBase, {
    required bool lineComments,
  }) {
    s = scanner;
    base = nextBase;
    this.lineComments = lineComments;
    _stopFrom = -1;
    _stop = -1;
    _unclosed = 0;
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
    // Quote of the string at [i], and the first stop inside it: that one counts
    // when the quote turns out to be a lone apostrophe.
    var quote = 0;
    var inside = len;
    while (i < len) {
      final c = s.unitAt(i);
      final stops = c == chOpenBrace || c == chSemicolon || c == chCloseBrace;
      if (quote != 0) {
        if (c == quote) {
          quote = 0;
          inside = len;
        } else if (c == chBackslash) {
          i++;
        } else if (stops && inside == len) {
          inside = i;
          if (_unclosed & _quoteBit(quote) != 0) {
            break;
          }
        }
        i++;
        continue;
      }
      if (stops) {
        break;
      }
      if (c == chQuote || c == chDoubleQuote) {
        quote = c;
      }
      if (c == chSlash && s.unitAt(i + 1) == chStar) {
        final close = s.indexFrom('*/', i + 2);
        i = close < 0 ? len : close + 2;
        continue;
      }
      // A spaced `//` comment ends the declaration text.
      if (lineComments &&
          c == chSlash &&
          i + 1 < len &&
          s.unitAt(i + 1) == chSlash &&
          isBlankUnit(s.unitAt(i - 1))) {
        i = len;
        break;
      }
      i++;
    }
    if (quote != 0) {
      _unclosed |= _quoteBit(quote);
      i = inside;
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
      } else if (c == chSlash && next == chStar) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment, parent: current);
      } else if (c == chSlash && next == chSlash && _startsLineComment()) {
        s.emitRest(TokenKind.comment);
      } else if (c == chOpenBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        current = _blockAt(depth + 1);
      } else if (c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        if (depth > base) {
          current = _blockAt(depth - 1);
        }
      } else if (c == chSemicolon || c == chComma) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chAt) {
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

  /// SCSS and Less line comments; `://` and `(//` are unquoted URLs.
  bool _startsLineComment() {
    final before = s.peek(-1);
    return lineComments && before != chColon && before != chOpenParen;
  }

  int _property() {
    final start = s.pos;
    final nameEnd = _scanNamePart(s, start);
    if (nameEnd == start) {
      return 0;
    }
    final i = s.skipBlanks(nameEnd);
    if (i >= s.length || s.unitAt(i) != chColon) {
      return 0;
    }
    final after = i + 1 < s.length ? s.unitAt(i + 1) : -1;
    if (after == chColon) {
      return 0;
    }
    final stop = _nextStop(i + 1);
    if (stop >= 0) {
      return s.unitAt(stop) == chOpenBrace ? 0 : nameEnd;
    }
    final custom = s.startsWithAt('--', start);
    return custom || after == -1 || isBlankUnit(after) ? nameEnd : 0;
  }

  void _selector() {
    final c = s.current;
    if (c == chQuote || c == chDoubleQuote) {
      _string();
    } else if (c == chOpenBracket) {
      s.emitLength(TokenKind.punctuation, 1);
      s.emit(TokenKind.attribute, _scanNamePart(s, s.pos));
      s.emit(
        TokenKind.operator,
        s.scanUntil3(chCloseBracket, chQuote, chDoubleQuote),
      );
      if (!s.atEnd && s.current != chCloseBracket) {
        _string();
      }
    } else if (c == chCloseBracket || c == chOpenParen || c == chCloseParen) {
      s.emitLength(TokenKind.punctuation, 1);
    } else if (c == chGreater || c == chPlus || c == chTilde) {
      s.emitLength(TokenKind.operator, 1);
    } else {
      var end = _scanSelectorPart(s, s.pos);
      if (end == s.pos) {
        end = s.pos + 1;
      }
      s.emit(TokenKind.selector, end);
    }
  }

  static int _quoteBit(int quote) => quote == chQuote ? 1 : 2;

  /// Emits the string at [TokenScanner.pos]. One that does not close on the
  /// line leaves the end of its declaration alone, like [_nextStop].
  void _string() {
    final quote = s.current;
    final bit = _quoteBit(quote);
    final len = s.length;
    var stop = len;
    var i = s.pos + 1;
    while (i < len) {
      final c = s.unitAt(i);
      if (c == chBackslash) {
        i = s.characterEnd(i + 1);
      } else if (c == quote) {
        s.emit(TokenKind.string, i + 1);
        return;
      } else {
        if (stop == len &&
            (c == chOpenBrace || c == chSemicolon || c == chCloseBrace)) {
          stop = i;
          if (_unclosed & bit != 0) {
            break;
          }
        }
        i++;
      }
    }
    _unclosed |= bit;
    s.emit(TokenKind.string, stop);
  }

  LexStateNode? value(LexStateNode frame) {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chSlash && next == chStar) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment, parent: frame);
      } else if (c == chSlash && next == chSlash && _startsLineComment()) {
        s.emitRest(TokenKind.comment);
      } else if (c == chSemicolon) {
        s.emitLength(TokenKind.punctuation, 1);
        return frame.parent;
      } else if (c == chCloseBrace || c == chOpenBrace) {
        return frame.parent;
      } else if (c == chQuote || c == chDoubleQuote) {
        _string();
      } else if (c == chHash && isHexUnit(next)) {
        s.emit(TokenKind.constant, _scanNamePart(s, s.pos + 1));
      } else if (isDigitUnit(c) ||
          (c == chDot || c == chMinus || c == chPlus) &&
              (isDigitUnit(next) || next == chDot && isDigitUnit(s.peek(2)))) {
        _number();
      } else if (c == chBang) {
        s.emit(TokenKind.keyword, _scanNamePart(s, s.pos + 1));
      } else if (isIdentStartUnit(c) || c == chMinus) {
        _name();
      } else if (c == chSlash ||
          c == chComma ||
          c == chStar ||
          c == chPlus ||
          c == chMinus) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chOpenParen ||
          c == chCloseParen ||
          c == chColon ||
          c == chOpenBracket ||
          c == chCloseBracket) {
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
    if (s.unitAt(i) == chPlus || s.unitAt(i) == chMinus) {
      i++;
    }
    while (i < len && (isDigitUnit(s.unitAt(i)) || s.unitAt(i) == chDot)) {
      i++;
    }
    if (i < len &&
        foldAscii(s.unitAt(i)) == 0x65 &&
        i + 1 < len &&
        (isDigitUnit(s.unitAt(i + 1)) ||
            (s.unitAt(i + 1) == chMinus || s.unitAt(i + 1) == chPlus) &&
                i + 2 < len &&
                isDigitUnit(s.unitAt(i + 2)))) {
      i = s.scanFlags(charDigit, i + 2);
    }
    i = s.scanIdentifier(i);
    if (i < len && s.unitAt(i) == chPercent) {
      i++;
    }
    s.emit(TokenKind.number, i);
  }

  void _name() {
    final start = s.pos;
    final end = _scanNamePart(s, start);
    final isCall = end < s.length && s.unitAt(end) == chOpenParen;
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
    if (c == chQuote || c == chDoubleQuote) {
      return;
    }
    final len = s.length;
    while (i < len &&
        s.unitAt(i) != chCloseParen &&
        !isBlankUnit(s.unitAt(i))) {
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
    if (!isIdentPartUnit(u) && u != chMinus) {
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
        u != chMinus &&
        u != chDot &&
        u != chHash &&
        u != chColon &&
        u != chStar &&
        u != chPercent &&
        u != chBackslash &&
        u != chAmp) {
      break;
    }
    i++;
  }
  return i;
}
