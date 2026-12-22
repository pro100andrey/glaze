/// JavaScript and TypeScript language definitions and lexers (including JSX
/// and TSX).
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/lexer_common.dart';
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

const _conditionLookbehind = 256;
const _closeLookahead = 1024;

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

final _tsTypes = WordSet.split(
  'any bigint boolean never number object string symbol unknown void',
);

const _braces = BalancedEmbedExit(
  openChar: chOpenBrace,
  closeChar: chCloseBrace,
);

final _jsRootUnsafe = Uint8List(128)
  ..[chQuote] = 1
  ..[chDoubleQuote] = 1
  ..[chBacktick] = 1
  ..[chSlash] = 1
  ..[chLess] = 1;

final _jsQuoteBacktickStop = Uint8List(128)
  ..[chQuote] = 1
  ..[chDoubleQuote] = 1
  ..[chBacktick] = 1;

final class _ScriptLexer extends Lexer {
  const _ScriptLexer({required this.typescript});

  final bool typescript;

  @override
  StateId lexLine(TokenScanner s, StateId state) => _run(s, state, skip: false);

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanOutsideTable(_jsRootUnsafe, 0) == s.length) {
      return StateId.root;
    }
    return _run(s, state, skip: true);
  }

  StateId _run(TokenScanner s, StateId state, {required bool skip}) {
    final outer = s.scratch;
    if (outer is _Line && identical(outer.lexer, this)) {
      final savedSkip = outer.skip;
      outer.skip = skip;
      final end = _lex(s, outer, s.states[state]);
      outer.skip = savedSkip;
      return s.states.idOf(end);
    }
    final pooled = s.lexerScratch;
    final _Line line;
    if (pooled is _Line) {
      s.lexerScratch = null;
      line = pooled..reset(s, this, skip: skip);
    } else {
      line = _Line(s, this)..skip = skip;
    }
    s.scratch = line;
    final end = _lex(s, line, s.states[state]);
    s
      ..scratch = outer
      ..lexerScratch = line;
    return s.states.idOf(end);
  }

  LexStateNode? _lex(TokenScanner s, _Line line, LexStateNode? start) {
    var frame = start;
    if (frame == null &&
        s.pos == 0 &&
        s.current == chHash &&
        s.peek(1) == 0x21) {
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
  while (i > 0 && s.unitAt(i - 1) == chBackslash) {
    i--;
  }
  return (s.length - i).isOdd;
}

final class _Line {
  _Line(this.s, this.lexer);

  TokenScanner s;
  _ScriptLexer lexer;
  bool get typescript => lexer.typescript;

  var skip = false;
  var regex = true;
  var _lastClose = -2;
  var _tagEnd = 0;
  var _tagDotted = false;
  var _hasRegexEnds = false;
  Int32List? _regexOut;
  Int32List? _regexInside;

  void reset(
    TokenScanner scanner,
    _ScriptLexer nextLexer, {
    required bool skip,
  }) {
    s = scanner;
    lexer = nextLexer;
    this.skip = skip;
    regex = true;
    _lastClose = -2;
    _tagEnd = 0;
    _tagDotted = false;
    _hasRegexEnds = false;
  }

  LexStateNode? interpolation(LexStateNode frame) {
    final ended = s.embedBalanced(
      lexer,
      _braces,
      balance: frame.flags,
      inner: s.states.idOf(frame.inner),
      skip: skip,
    );
    if (ended) {
      s.emitLength(TokenKind.interpolation, 1);
      regex = false;
      return frame.parent;
    }
    return s.states.node(
      _interpolation,
      flags: s.embedBalance,
      parent: frame.parent,
      inner: s.states[s.embedGuest],
    );
  }

  LexStateNode? code() {
    if (skip &&
        !s.isBalancedGuest &&
        s.indexOfChar(chSlash, s.pos) < 0 &&
        s.indexOfChar(chLess, s.pos) < 0) {
      while (!s.atEnd) {
        s.emit(TokenKind.plain, s.scanOutsideTable(_jsQuoteBacktickStop));
        if (s.atEnd) {
          return null;
        }
        final c = s.current;
        if (c == chQuote || c == chDoubleQuote) {
          final stop = s.scanUntil2(c, chBackslash, s.pos + 1);
          if (stop < s.length && s.unitAt(stop) == c) {
            s.emit(TokenKind.string, stop + 1);
          } else {
            s.emit(TokenKind.string, stop);
            regex = false;
            return s.states.node(_string, flags: c);
          }
        } else {
          s.emitLength(TokenKind.string, 1);
          final next = _templateBody(null);
          if (next != null) {
            return next;
          }
        }
      }
      return null;
    }
    while (!s.atEnd) {
      final c = s.current;
      if (c == 0x20 || c == 0x09) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      var value = false;
      var regexEnd = -1;
      if (_isNameStart(c)) {
        value = _name();
      } else if (c == chOpenBrace || c == chCloseBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
        value = c == chCloseBrace;
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 && c != chDot) {
        s.emitLength(TokenKind.punctuation, 1);
        value = c == chCloseParen || c == chCloseBracket;
      } else if (c == chQuote || c == chDoubleQuote) {
        final stop = s.scanUntil2(c, chBackslash, s.pos + 1);
        if (stop < s.length && s.unitAt(stop) == c) {
          s.emit(TokenKind.string, stop + 1);
          value = true;
        } else {
          s.emit(TokenKind.string, stop);
          regex = false;
          return s.states.node(_string, flags: c);
        }
      } else if (c == chBacktick) {
        s.emitLength(TokenKind.string, 1);
        final next = _templateBody(null);
        if (next != null) {
          return next;
        }
        continue;
      } else if (c == chSlash) {
        final next = s.peek(1);
        if (next == chSlash) {
          s.emitRest(TokenKind.comment);
          return null;
        } else if (next == chStar) {
          final doc = s.peek(2) == chStar && s.peek(3) != chSlash;
          final kind = doc ? TokenKind.docComment : TokenKind.comment;
          final close = s.indexFrom('*/', s.pos + 2);
          if (close >= 0) {
            s.emit(kind, close + 2);
            continue;
          }
          s.emitRest(kind);
          return s.states.node(_comment, flags: doc ? 1 : 0);
        } else if ((regex || _afterCondition()) &&
            (regexEnd = _regexEnd()) > 0) {
          s.emit(TokenKind.regex, regexEnd);
          value = true;
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (c == chEquals || c == chGreater) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chLess && regex && _startsTag()) {
        final first = s.peek(1);
        if (first == chGreater) {
          s.emitLength(TokenKind.punctuation, 2);
          return _jsxChildrenInline(null);
        }
        s.emitLength(TokenKind.punctuation, 1);
        s.emit(
          isLowerUnit(first) && !_tagDotted ? TokenKind.tag : TokenKind.type,
          _tagEnd,
        );
        return _jsxTagInline(null, _named);
      } else if (isDigitUnit(c) || c == chDot && isDigitUnit(s.peek(1))) {
        s.emit(TokenKind.number, s.numberEnd());
        value = true;
      } else if (c == chDot) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chHash && _isNameStart(s.peek(1))) {
        s.emit(TokenKind.plain, s.scanDollarIdentifier(s.pos + 1));
        value = true;
      } else if (c == chAt && _isNameStart(s.peek(1))) {
        s.emit(
          TokenKind.annotation,
          scanDottedIdent(s, s.pos + 1, allowDollar: true),
        );
      } else if (typescript &&
          c == chBang &&
          !regex &&
          s.peek(1) != chEquals &&
          !isBlankUnit(s.peek(-1))) {
        // Postfix non-null assertion: a `/` after it still divides.
        s.emitLength(TokenKind.operator, 1);
        value = true;
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        if ((c == chPlus || c == chMinus) && s.peek(1) == c) {
          s.emitLength(TokenKind.operator, 2);
          value = !regex;
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
      regex = !value;
    }
    return null;
  }

  /// Whether the `/` at [TokenScanner.pos] follows the `)` closing an `if`,
  /// `while`, `for`, or `with` head on this line, where a regex may start.
  bool _afterCondition() {
    var i = s.pos - 1;
    while (i >= 0 && isBlankUnit(s.unitAt(i))) {
      i--;
    }
    if (i < 0 || s.unitAt(i) != chCloseParen) {
      return false;
    }
    final limit = i > _conditionLookbehind ? i - _conditionLookbehind : 0;
    var depth = 0;
    for (; i >= limit; i--) {
      final u = s.unitAt(i);
      if (u == chCloseParen) {
        depth++;
      } else if (u == chOpenParen && --depth == 0) {
        break;
      }
    }
    if (depth != 0) {
      return false;
    }
    var end = i;
    while (end > 0 && isBlankUnit(s.unitAt(end - 1))) {
      end--;
    }
    var start = end;
    while (start > 0 && isAlphaUnit(s.unitAt(start - 1))) {
      start--;
    }
    return s.unitAt(start - 1) != chDot &&
        (s.isWord(start, end, 'if') ||
            s.isWord(start, end, 'while') ||
            s.isWord(start, end, 'for') ||
            s.isWord(start, end, 'with'));
  }

  bool _startsTag() {
    final next = s.peek(1);
    if (next == chGreater) {
      return true;
    }
    if (!_isNameStart(next)) {
      return false;
    }
    final from = s.pos + 1;
    final end = _scanTagName(from);
    final dotted = _tagDotted;
    final after = end < s.length ? s.unitAt(end) : -1;
    if (after != -1 &&
        after != chGreater &&
        after != chSlash &&
        !isBlankUnit(after)) {
      return false;
    }
    if (typescript) {
      if (s.hasWord(_tsTypes, from, end) ||
          end - from == 1 &&
              isUpperUnit(s.unitAt(from)) &&
              (after == chGreater || after == chComma) &&
              !_hasClosingTag(from, end, end)) {
        return false;
      }
      return !_isTypeSyntax(from, end, dotted);
    }
    return true;
  }

  /// Whether the `<name` at [from] is a TypeScript generic or cast, judged
  /// from the rest of the line.
  bool _isTypeSyntax(int from, int end, bool dotted) {
    final len = s.length;
    if (end >= len) {
      return false;
    }
    var i = s.skipBlanks(end);
    final next = s.unitAt(i);
    if (i > end) {
      // `<T extends U>`, `<T = string>`, `<A | B>x`, `<const T>`.
      if (next == chEquals ||
          next == chComma ||
          next == chBar ||
          next == chAmp ||
          s.isWord(i, s.scanIdentifier(i), 'extends') &&
              s.unitAt(i + 7) != chEquals) {
        return true;
      }
      return (s.isWord(from, end, 'const') ||
              s.isWord(from, end, 'in') ||
              s.isWord(from, end, 'out')) &&
          _isNameStart(next);
    }
    if (next != chGreater) {
      return false;
    }
    final isConst = s.isWord(from, end, 'const');
    if (!isConst && !dotted && !isUpperUnit(s.unitAt(from))) {
      return false;
    }
    i = end + 1;
    final operand = i < len ? s.unitAt(i) : -1;
    final follows =
        operand == chOpenParen ||
        operand == chOpenBracket ||
        operand == chQuote ||
        operand == chDoubleQuote ||
        operand == chBacktick ||
        operand == chOpenBrace && s.unitAt(i + 1) == chCloseBrace ||
        isDigitUnit(operand) ||
        _isNameStart(operand) && !_startsProse(from - 1, i);
    return follows && !_hasClosingTag(from, end, i);
  }

  /// Whether the word at [from] after the tag at [tag] starts JSX text rather
  /// than a cast operand.
  bool _startsProse(int tag, int from) {
    final len = s.length;
    final end = s.scanDollarIdentifier(from);
    final next = s.skipBlanks(end);
    if (next >= len) {
      // `(<Text>hello` and `<Text>Hello`, but not `= <Foo>bar` or `<Foo>BAR`.
      return s.unitAt(tag - 1) == chOpenParen || _isCapitalized(from, end);
    }
    final unit = s.unitAt(next);
    if (next == end) {
      if (unit == chQuote || unit == chDoubleQuote || unit == chOpenBrace) {
        return true;
      }
      if (s.skipBlanks(next + 1) < len) {
        // `Name: {value}`, `Hello, world`.
        return _isCapitalized(from, end) &&
            (unit == chColon || unit == chComma && _isPlainText(next + 1));
      }
      return unit == chColon ||
          unit == chDot ||
          unit == chQuestion ||
          unit == chBang && _isCapitalized(from, end);
    }
    if (unit == chQuote ||
        unit == chDoubleQuote ||
        unit == chOpenBrace ||
        unit == chOpenParen ||
        isDigitUnit(unit)) {
      return true;
    }
    if (unit == chLess) {
      return s.unitAt(next + 1) == chSlash || _isNameStart(s.unitAt(next + 1));
    }
    if (!_isNameStart(unit)) {
      return false;
    }
    final word = s.scanDollarIdentifier(next);
    return !s.isWord(next, word, 'as') &&
        !s.isWord(next, word, 'satisfies') &&
        !s.isWord(next, word, 'in') &&
        !s.isWord(next, word, 'instanceof');
  }

  /// Whether `[from, to)` is written like the first word of a sentence.
  bool _isCapitalized(int from, int to) =>
      isUpperUnit(s.unitAt(from)) &&
      (to == from + 1 || !isUpperUnit(s.unitAt(from + 1)));

  /// Whether the line has only words and sentence punctuation from [from] on.
  bool _isPlainText(int from) {
    final len = s.length;
    for (var i = from; i < len; i++) {
      final unit = s.unitAt(i);
      if (!isIdentPartUnit(unit) &&
          !isBlankUnit(unit) &&
          unit != chDot &&
          unit != chBang &&
          unit != chQuestion &&
          unit != chQuote) {
        return false;
      }
    }
    return true;
  }

  /// Whether `</name` for the name in `[from, end)` occurs after [at].
  bool _hasClosingTag(int from, int end, int at) {
    final len = s.length;
    var last = _lastClose;
    if (last == -2) {
      last = len - 2;
      while (last >= 0 &&
          (s.unitAt(last) != chLess || s.unitAt(last + 1) != chSlash)) {
        last--;
      }
      _lastClose = last;
    }
    if (last < at) {
      return false;
    }
    final size = end - from;
    final limit = at + _closeLookahead < last ? at + _closeLookahead : last;
    for (var i = at; i <= limit; i++) {
      if (s.unitAt(i) != chLess || s.unitAt(i + 1) != chSlash) {
        continue;
      }
      var k = 0;
      while (k < size && s.unitAt(i + 2 + k) == s.unitAt(from + k)) {
        k++;
      }
      if (k == size) {
        return true;
      }
    }
    // Too far to verify: keep reading it as an element.
    return limit < last;
  }

  int _scanTagName(int from) {
    var dotted = false;
    var i = s.scanDollarIdentifier(from);
    final len = s.length;
    while (i < len) {
      final u = s.unitAt(i);
      if (u == chMinus || u == chColon) {
        i = s.scanDollarIdentifier(i + 1);
      } else if (u == chDot) {
        dotted = true;
        i = s.scanDollarIdentifier(i + 1);
      } else {
        break;
      }
    }
    _tagDotted = dotted;
    return _tagEnd = i;
  }

  LexStateNode? _endElement(LexStateNode? frame) {
    if (frame == null) {
      regex = false;
    }
    return frame;
  }

  LexStateNode? jsxTag(LexStateNode frame) =>
      _jsxTagInline(frame.parent, frame.flags, frame);

  LexStateNode? _jsxTagInline(
    LexStateNode? parent,
    int initialFlags, [
    LexStateNode? existingFrame,
  ]) {
    var flags = initialFlags;
    final closing = (flags & _closing) != 0;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chSlash && s.peek(1) == chSlash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chSlash && s.peek(1) == chStar) {
        final doc = s.peek(2) == chStar && s.peek(3) != chSlash;
        final kind = doc ? TokenKind.docComment : TokenKind.comment;
        final close = s.indexFrom('*/', s.pos + 2);
        if (close >= 0) {
          s.emit(kind, close + 2);
        } else {
          final cur = existingFrame != null && existingFrame.flags == flags
              ? existingFrame
              : s.states.node(_jsxTag, flags: flags, parent: parent);
          s.emitRest(kind);
          return s.states.node(_comment, flags: doc ? 1 : 0, parent: cur);
        }
      } else if (c == chSlash && s.peek(1) == chGreater) {
        s.emitLength(TokenKind.punctuation, 2);
        return _endElement(parent);
      } else if (c == chGreater) {
        s.emitLength(TokenKind.punctuation, 1);
        if (closing) {
          return _endElement(parent?.parent);
        }
        return _jsxChildrenInline(parent);
      } else if (c == chOpenBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        if (s.embedBalanced(lexer, _braces, skip: skip)) {
          s.emitLength(TokenKind.punctuation, 1);
        } else {
          final cur = existingFrame != null && existingFrame.flags == flags
              ? existingFrame
              : s.states.node(_jsxTag, flags: flags, parent: parent);
          return s.states.node(
            _jsxExpression,
            flags: s.embedBalance,
            parent: cur,
            inner: s.states[s.embedGuest],
          );
        }
      } else if (c == chQuote || c == chDoubleQuote) {
        final close = s.indexOfChar(c, s.pos + 1);
        if (close >= 0) {
          s.emit(TokenKind.string, close + 1);
        } else {
          final cur = existingFrame != null && existingFrame.flags == flags
              ? existingFrame
              : s.states.node(_jsxTag, flags: flags, parent: parent);
          s.emitRest(TokenKind.string);
          return s.states.node(_jsxString, flags: c, parent: cur);
        }
      } else if (_isNameStart(c)) {
        final end = _scanTagName(s.pos);
        if ((flags & _named) == 0) {
          final lower = isLowerUnit(c);
          s.emit(lower && !_tagDotted ? TokenKind.tag : TokenKind.type, end);
          flags |= _named;
        } else {
          s.emit(TokenKind.attribute, end);
        }
      } else if (c == chEquals) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emitLength(TokenKind.punctuation, 1);
      }
    }
    return existingFrame != null && existingFrame.flags == flags
        ? existingFrame
        : s.states.node(_jsxTag, flags: flags, parent: parent);
  }

  LexStateNode? jsxChildren(LexStateNode frame) =>
      _jsxChildrenInline(frame.parent, frame);

  LexStateNode? _jsxChildrenInline(
    LexStateNode? parent, [
    LexStateNode? existingFrame,
  ]) {
    while (!s.atEnd) {
      s.emit(TokenKind.plain, s.scanUntil2(chLess, chOpenBrace));
      if (s.atEnd) {
        break;
      }
      final next = s.peek(1);
      if (s.current == chOpenBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        if (s.embedBalanced(lexer, _braces, skip: skip)) {
          s.emitLength(TokenKind.punctuation, 1);
          continue;
        }
        final frame =
            existingFrame ?? s.states.node(_jsxChildren, parent: parent);
        return s.states.node(
          _jsxExpression,
          flags: s.embedBalance,
          parent: frame,
          inner: s.states[s.embedGuest],
        );
      }
      if (next == chSlash) {
        final third = s.peek(2);
        if (third == chGreater) {
          s.emitLength(TokenKind.punctuation, 3);
          return _endElement(parent);
        }
        if (_isNameStart(third)) {
          final nameEnd = _scanTagName(s.pos + 2);
          if (nameEnd < s.length && s.unitAt(nameEnd) == chGreater) {
            s.emitLength(TokenKind.punctuation, 2);
            s.emit(
              isLowerUnit(third) && !_tagDotted
                  ? TokenKind.tag
                  : TokenKind.type,
              nameEnd,
            );
            s.emitLength(TokenKind.punctuation, 1);
            return _endElement(parent);
          }
        }
        final frame =
            existingFrame ?? s.states.node(_jsxChildren, parent: parent);
        s.emitLength(TokenKind.punctuation, 2);
        return s.states.node(_jsxTag, flags: _closing, parent: frame);
      }
      if (next == chGreater || _isNameStart(next)) {
        final frame =
            existingFrame ?? s.states.node(_jsxChildren, parent: parent);
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_jsxTag, parent: frame);
      }
      s.emitLength(TokenKind.plain, 1);
    }
    return existingFrame ?? s.states.node(_jsxChildren, parent: parent);
  }

  LexStateNode? jsxExpression(LexStateNode frame) {
    final ended = s.embedBalanced(
      lexer,
      _braces,
      balance: frame.flags,
      inner: s.states.idOf(frame.inner),
      skip: skip,
    );
    if (ended) {
      s.emitLength(TokenKind.punctuation, 1);
      return frame.parent;
    }
    return s.states.node(
      _jsxExpression,
      flags: s.embedBalance,
      parent: frame.parent,
      inner: s.states[s.embedGuest],
    );
  }

  LexStateNode? jsxString(LexStateNode frame) {
    final close = s.indexOfChar(frame.flags);
    s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
    return close < 0 ? frame : frame.parent;
  }

  bool _name() {
    final start = s.pos;
    final end = s.scanWord(allowDollar: true);
    final member = s.peek(-1) == chDot && s.peek(-2) != chDot;
    if (skip) {
      s.emit(TokenKind.plain, end);
      if (member) {
        return true;
      }
      final tag = s.lookupLastWord(_words, start, end);
      final contextual =
          (tag & _contextualBit) != 0 ||
          (typescript && (tag & _tsContextualBit) != 0);
      if ((tag & _reservedBit) == 0 && (!contextual || _isCall(end))) {
        return true;
      }
      return s.isWord(start, end, 'this') || s.isWord(start, end, 'super');
    }
    final call = _isCall(end);
    final typeOrPlain = (s.wordFlags & wordStartsUpper) != 0
        ? TokenKind.type
        : TokenKind.plain;
    if (member) {
      s.emit(call ? TokenKind.function : typeOrPlain, end);
      return true;
    }
    final tag = s.lookupLastWord(_words, start, end);
    final TokenKind kind;
    if (typescript && (tag & _tsTypeBit) != 0) {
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

  bool _isCall(int end) {
    final after = end < s.length ? s.unitAt(end) : -1;
    return after == chOpenParen ||
        after == chLess && hasGenericAngleCall(s, end);
  }

  int _regexEnd() {
    if (!_hasRegexEnds) {
      final close = _scanRegex(s, s.pos + 1);
      if (close >= 0) {
        return s.scanIdentifier(close + 1);
      }
      _buildRegexTable();
      _hasRegexEnds = true;
      return -1;
    }
    final close = _regexOut![s.pos + 1];
    return close < 0 ? -1 : s.scanIdentifier(close + 1);
  }

  static int _scanRegex(TokenScanner s, int from) {
    var inClass = false;
    final len = s.length;
    for (var i = from; i < len; i++) {
      switch (s.unitAt(i)) {
        case chBackslash:
          i++;
        case chOpenBracket:
          inClass = true;
        case chCloseBracket:
          inClass = false;
        case chSlash when !inClass:
          return i;
      }
    }
    return -1;
  }

  void _buildRegexTable() {
    final n = s.length;
    final needed = n + 2;
    var out = _regexOut;
    var inside = _regexInside;
    if (out == null || out.length < needed) {
      out = Int32List(needed);
      inside = Int32List(needed);
      _regexOut = out;
      _regexInside = inside;
    }
    out.fillRange(0, needed, -1);
    inside!.fillRange(0, needed, -1);
    for (var i = n - 1; i >= 0; i--) {
      switch (s.unitAt(i)) {
        case chBackslash:
          out[i] = out[i + 2];
          inside[i] = inside[i + 2];
        case chOpenBracket:
          out[i] = inside[i + 1];
          inside[i] = inside[i + 1];
        case chCloseBracket:
          out[i] = out[i + 1];
          inside[i] = out[i + 1];
        case chSlash:
          out[i] = i;
          inside[i] = inside[i + 1];
        default:
          out[i] = out[i + 1];
          inside[i] = inside[i + 1];
      }
    }
  }

  LexStateNode? string(LexStateNode frame) {
    final quote = frame.flags;
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(quote, chBackslash));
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

  LexStateNode? template(LexStateNode frame) => _templateBody(frame);

  LexStateNode? _templateBody(LexStateNode? frame) {
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil3(chBacktick, chBackslash, chDollar));
      final c = s.current;
      if (c == chBacktick) {
        s.emitLength(TokenKind.string, 1);
        regex = false;
        return frame?.parent;
      } else if (c == chBackslash) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      } else if (c == chDollar && s.peek(1) == chOpenBrace) {
        s.emitLength(TokenKind.interpolation, 2);
        regex = true;
        if (s.embedBalanced(lexer, _braces, skip: skip)) {
          s.emitLength(TokenKind.interpolation, 1);
          regex = false;
        } else {
          return s.states.node(
            _interpolation,
            flags: s.embedBalance,
            parent: frame ?? s.states.node(_template),
            inner: s.states[s.embedGuest],
          );
        }
      } else if (c == chDollar) {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame ?? s.states.node(_template);
  }

  LexStateNode? blockComment(LexStateNode frame) {
    final kind = frame.flags == 1 ? TokenKind.docComment : TokenKind.comment;
    final close = s.indexOf('*/');
    s.emit(kind, close < 0 ? s.length : close + 2);
    return close < 0 ? frame : frame.parent;
  }
}

int _escapeEnd(TokenScanner s) {
  final start = s.pos + 1;
  switch (s.peek(1)) {
    case -1:
      return start;
    case _x:
      return scanHexUpTo(s, start + 1, 2);
    case _u when s.peek(2) == chOpenBrace:
      final digits = s.scanFlags(charHex, start + 2);
      final count = digits - (start + 2);
      if (count >= 1 &&
          count <= 6 &&
          digits < s.length &&
          s.unitAt(digits) == chCloseBrace) {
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

@pragma('vm:prefer-inline')
bool _isNameStart(int unit) => unit >= 0 && unit < 128
    ? (asciiFlags[unit] & charDollarIdentStart) != 0
    : unit >= 0x80;

const _u = 0x75;
const _x = 0x78;
