/// Typst document and markup language definition and lexer.
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Typst (`.typ`): headings (`= ...`), `*strong*`, `_emphasis_`, `<labels>`,
/// `@citations`, `$...$` inline and block math, `#` code expressions, nested
/// `/* ... */` comments, `//` line comments, multi-line strings, and fenced
/// raw blocks embedding registered guest languages.
const typstLanguage = Language(
  name: 'typst',
  aliases: ['typ'],
  extensions: ['typ'],
  editing: EditingData(
    lineComment: '//',
    blockComment: (open: '/*', close: '*/'),
    quotes: '"',
  ),
  lexer: _TypstLexer(),
);

const _comment = 1; // flags: nesting depth 1..StateTable.maxDepth
const _string = 2;
const _raw = 3; // flags: backtick fence length; lang: guest id + 1
const _math = 4;
const _code = 5; // flags: (depth << 2) | (isParen ? 2 : 0) | (inStmt ? 1 : 0)
const _content = 6; // flags: (depth << 1) | (inStmt ? 1 : 0)

const _maxCodeDepth = 255;

const _kwBit = 1;
const _constBit = 2;

final _words = WordTable.combine([
  (
    const [
      'let',
      'set',
      'show',
      'import',
      'include',
      'if',
      'else',
      'for',
      'in',
      'while',
      'break',
      'continue',
      'return',
      'context',
      'as',
      'and',
      'or',
      'not',
    ],
    _kwBit,
  ),
  (const ['auto', 'none', 'true', 'false'], _constBit),
]);

final Uint8List _markupSpecial = _buildMarkupSpecial();

Uint8List _buildMarkupSpecial() {
  final table = Uint8List(128);
  for (final c in const [
    chSlash,
    chBackslash,
    chBacktick,
    chDollar,
    chHash,
    chStar,
    chUnderscore,
    chLess,
    chAt,
    chOpenBracket,
    chCloseBracket,
  ]) {
    table[c] = 1;
  }
  return table;
}

const RawEmbedExit _rawExit = _RawExit();

final class _RawExit extends RawEmbedExit {
  const _RawExit();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    final len = hostFrame.flags;
    for (var i = from; i < limit; i++) {
      if (s.unitAt(i) == chBacktick) {
        final end = s.scanRunOf(chBacktick, i);
        if (end - i >= len) {
          return i;
        }
        i = end - 1;
      }
    }
    return limit;
  }
}

final class _TypstLexer extends Lexer {
  const _TypstLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.indexOfChar(chHash) < 0 &&
        s.scanUntil4(chSlash, chDoubleQuote, chBacktick, chDollar) >=
            s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    if (s.atEnd && frame?.mode == _raw) {
      frame = _rawBody(s, frame!);
    }
    final firstNonBlank = s.skipBlanks(0);
    if ((frame == null || frame.mode == _content) &&
        firstNonBlank < s.length &&
        s.unitAt(firstNonBlank) == chEquals) {
      final eqEnd = s.scanRunOf(chEquals, firstNonBlank);
      if (eqEnd == s.length || isBlankUnit(s.unitAt(eqEnd))) {
        s.emit(TokenKind.plain, firstNonBlank);
        var stop = _commentStartOnLine(s, eqEnd);
        if (frame?.mode == _content) {
          final close = s.indexOfChar(chCloseBracket, eqEnd);
          if (close >= 0 && (stop < 0 || close < stop)) {
            stop = close;
          }
        }
        if (stop < 0) {
          s.emitRest(TokenKind.markupHeading);
          return s.states.idOf(frame);
        }
        s.emit(TokenKind.markupHeading, stop);
      }
    }
    while (!s.atEnd) {
      if (frame != null) {
        switch (frame.mode) {
          case _comment:
            frame = _commentBody(s, frame);
            continue;
          case _string:
            frame = _stringBody(s, frame);
            continue;
          case _raw:
            frame = _rawBody(s, frame);
            continue;
          case _math:
            frame = _mathBody(s, frame);
            continue;
          case _code:
            frame = _codeBody(s, frame);
            continue;
          case _content:
            break;
        }
      }
      frame = _markup(s, frame);
    }
    return s.states.idOf(frame);
  }

  static int _commentStartOnLine(TokenScanner s, int from) {
    final slash = s.indexOfChar(chSlash, from);
    if (slash < 0) {
      return -1;
    }
    final len = s.length;
    for (var i = slash; i + 1 < len; i++) {
      if (s.unitAt(i) == chSlash) {
        final next = s.unitAt(i + 1);
        if (next == chSlash) {
          if (i > 0 &&
              s.unitAt(i - 1) == chColon &&
              _hasAsciiSchemeBefore(s, i - 1)) {
            i++;
            continue;
          }
          return i;
        }
        if (next == chStar) {
          return i;
        }
      }
    }
    return -1;
  }

  static bool _hasAsciiSchemeBefore(TokenScanner s, int colonPos) {
    if (colonPos <= 0) {
      return false;
    }
    var i = colonPos - 1;
    while (i >= 0) {
      final u = s.unitAt(i);
      if (isAlphaUnit(u) ||
          isDigitUnit(u) ||
          u == chPlus ||
          u == chMinus ||
          u == chDot) {
        i--;
      } else {
        break;
      }
    }
    final start = i + 1;
    return start < colonPos && isAlphaUnit(s.unitAt(start));
  }

  static int _urlSchemeStart(TokenScanner s, int colonPos) {
    if (colonPos >= 5 &&
        s.startsWithAt('https', colonPos - 5) &&
        (colonPos - 5 == 0 || !isIdentPartUnit(s.unitAt(colonPos - 6)))) {
      return colonPos - 5;
    }
    if (colonPos >= 4 &&
        s.startsWithAt('http', colonPos - 4) &&
        (colonPos - 4 == 0 || !isIdentPartUnit(s.unitAt(colonPos - 5)))) {
      return colonPos - 4;
    }
    return -1;
  }

  static int _scanTypstUrlEnd(TokenScanner s, int afterSlashes) {
    final len = s.length;
    var i = afterSlashes;
    var parenDepth = 0;
    while (i < len) {
      final u = s.unitAt(i);
      if (isBlankUnit(u) ||
          u >= 0x7F ||
          u == chOpenBracket ||
          u == chCloseBracket ||
          u == chLess ||
          u == chGreater ||
          u == chDoubleQuote ||
          u == chBacktick) {
        break;
      }
      if (u == chOpenParen) {
        parenDepth++;
      } else if (u == chCloseParen) {
        if (parenDepth == 0) {
          break;
        }
        parenDepth--;
      }
      i++;
    }
    while (i > afterSlashes) {
      final last = s.unitAt(i - 1);
      if (last == chDot ||
          last == chComma ||
          last == chSemicolon ||
          last == chColon ||
          last == chBang ||
          last == chQuestion ||
          last == chQuote) {
        i--;
      } else {
        break;
      }
    }
    return i;
  }

  static LexStateNode? _markup(TokenScanner s, LexStateNode? frame) {
    final c = s.current;
    if (frame?.mode == _content) {
      if (c == chOpenBracket) {
        final depth = frame!.flags >> 1;
        final inStmt = frame.flags & 1;
        final nextDepth = depth < _maxCodeDepth ? depth + 1 : _maxCodeDepth;
        s.emitLength(TokenKind.punctuation, 1);
        return frame.withFlags((nextDepth << 1) | inStmt);
      }
      if (c == chCloseBracket) {
        final depth = frame!.flags >> 1;
        final inStmt = (frame.flags & 1) != 0;
        s.emitLength(TokenKind.punctuation, 1);
        if (depth <= 1) {
          final parent = frame.parent;
          if (inStmt && _startsWithElse(s, s.skipBlanks(s.pos))) {
            return _stmtTail(s, parent);
          }
          return parent;
        }
        return frame.withFlags(((depth - 1) << 1) | (frame.flags & 1));
      }
    }
    if (c == chSlash && s.peek(1) == chSlash) {
      if (!(s.pos > 0 &&
          s.unitAt(s.pos - 1) == chColon &&
          _hasAsciiSchemeBefore(s, s.pos - 1))) {
        s.emitRest(TokenKind.comment);
        return frame;
      }
      s.emitLength(TokenKind.plain, 2);
      return frame;
    }
    if (c == chSlash && s.peek(1) == chStar) {
      s.emitLength(TokenKind.comment, 2);
      return s.states.node(_comment, flags: 1, parent: frame);
    }
    if (c == chBackslash) {
      final next = s.pos + 1;
      s.emit(
        TokenKind.escape,
        next < s.length ? s.characterEnd(next) : s.length,
      );
      return frame;
    }
    if (c == chBacktick) {
      return _openRaw(s, frame);
    }
    if (c == chDollar) {
      s.emitLength(TokenKind.interpolation, 1);
      return s.states.node(_math, parent: frame);
    }
    if (c == chHash) {
      return _hashExpr(s, frame);
    }
    if (c == chLess && isIdentStartUnit(s.peek(1))) {
      final close = s.indexOfChar(chGreater, s.pos + 1);
      if (close > s.pos + 1) {
        s.emit(TokenKind.annotation, close + 1);
        return frame;
      }
      s.emitLength(TokenKind.plain, 1);
      return frame;
    }
    if (c == chAt && isIdentStartUnit(s.peek(1))) {
      s.emit(TokenKind.markupLink, s.scanIdentifier(s.pos + 1));
      return frame;
    }
    if (c == chStar || c == chUnderscore) {
      final kind = c == chStar ? TokenKind.markupBold : TokenKind.markupItalic;
      final close = _isInsideWord(s, s.pos) ? -1 : _markClose(s, c);
      if (close > s.pos + 1 && !isBlankUnit(s.peek(1))) {
        s.emit(kind, close + 1);
        return frame;
      }
      s.emitLength(TokenKind.plain, 1);
      return frame;
    }
    if (c == chOpenBracket || c == chCloseBracket) {
      s.emitLength(TokenKind.punctuation, 1);
      return frame;
    }
    final next = s.scanOutsideTable(_markupSpecial, s.pos + 1);
    if (next + 1 < s.length &&
        s.unitAt(next) == chSlash &&
        s.unitAt(next + 1) == chSlash &&
        next > s.pos &&
        s.unitAt(next - 1) == chColon) {
      final schemeStart = _urlSchemeStart(s, next - 1);
      if (schemeStart >= s.pos) {
        if (schemeStart > s.pos) {
          s.emit(TokenKind.plain, schemeStart);
        }
        s.emit(TokenKind.markupLink, _scanTypstUrlEnd(s, next + 2));
        return frame;
      }
    }
    s.emit(TokenKind.plain, next <= s.pos ? s.characterEnd(s.pos) : next);
    return frame;
  }

  /// The next [mark] that closes the one at the current position, or -1.
  static int _markClose(TokenScanner s, int mark) {
    var at = s.indexOfChar(mark, s.pos + 1);
    while (at >= 0 &&
        (s.unitAt(at - 1) == chBackslash || _isInsideWord(s, at))) {
      at = s.indexOfChar(mark, at + 1);
    }
    return at;
  }

  /// Whether the `*` or `_` at [at] has a letter or a digit on both sides, as
  /// in `file_name`, where Typst takes it for text.
  static bool _isInsideWord(TokenScanner s, int at) =>
      at > 0 &&
      at + 1 < s.length &&
      _isWordUnit(s.unitAt(at - 1)) &&
      _isWordUnit(s.unitAt(at + 1));

  /// Letters above ASCII are taken by range: up to the general punctuation, so
  /// not the scripts that write no spaces, which Typst excludes as well.
  static bool _isWordUnit(int unit) =>
      isAlphaUnit(unit) || isDigitUnit(unit) || unit >= 0xC0 && unit < 0x2000;

  static LexStateNode? _hashExpr(TokenScanner s, LexStateNode? frame) {
    final len = s.length;
    s.emitLength(TokenKind.punctuation, 1);
    if (s.atEnd) {
      return frame;
    }
    final c = s.current;
    if (c == chDoubleQuote) {
      s.emitLength(TokenKind.string, 1);
      return s.states.node(_string, parent: frame);
    }
    if (isDigitUnit(c)) {
      s.emit(TokenKind.number, _scanTypstNumber(s));
      return frame;
    }
    if (isIdentStartUnit(c)) {
      final start = s.pos;
      final end = _scanTypstIdent(s, start);
      final tag = s.lookupRange(_words, start, end);
      if ((tag & _kwBit) != 0) {
        s.emit(TokenKind.keyword, end);
        return _stmtTail(s, frame);
      }
      if ((tag & _constBit) != 0) {
        s.emit(TokenKind.constant, end);
        return frame;
      }
      final nextUnit = end < len ? s.unitAt(end) : -1;
      s.emit(
        nextUnit == chOpenParen || nextUnit == chOpenBracket
            ? TokenKind.function
            : TokenKind.variable,
        end,
      );
      while (!s.atEnd && s.current == chDot && isIdentStartUnit(s.peek(1))) {
        s.emitLength(TokenKind.punctuation, 1);
        final segEnd = _scanTypstIdent(s, s.pos);
        final segUnit = segEnd < len ? s.unitAt(segEnd) : -1;
        s.emit(
          segUnit == chOpenParen || segUnit == chOpenBracket
              ? TokenKind.function
              : TokenKind.property,
          segEnd,
        );
      }
      if (!s.atEnd && s.current == chOpenParen) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_code, flags: (1 << 2) | 2, parent: frame);
      }
      if (!s.atEnd && s.current == chOpenBracket) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_content, flags: 1 << 1, parent: frame);
      }
      return frame;
    }
    if (c == chOpenBrace || c == chOpenParen) {
      s.emitLength(TokenKind.punctuation, 1);
      return s.states.node(
        _code,
        flags: (1 << 2) | (c == chOpenParen ? 2 : 0),
        parent: frame,
      );
    }
    if (c == chOpenBracket) {
      s.emitLength(TokenKind.punctuation, 1);
      return s.states.node(_content, flags: 1 << 1, parent: frame);
    }
    return frame;
  }

  static int _scanTypstNumber(TokenScanner s) {
    var end = s.numberEnd();
    if (end < s.length && s.unitAt(end) == chPercent) {
      return end + 1;
    }
    if (end < s.length && isAlphaUnit(s.unitAt(end))) {
      end = s.scanIdentifier(end);
    }
    return end;
  }

  static bool _startsWithElse(TokenScanner s, int at) {
    if (!s.startsWithAt('else', at)) {
      return false;
    }
    final after = at + 4;
    return after >= s.length || !isIdentPartUnit(s.unitAt(after));
  }

  static LexStateNode? _stmtTail(TokenScanner s, LexStateNode? frame) {
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chSlash && s.peek(1) == chSlash) {
        s.emitRest(TokenKind.comment);
        return frame;
      } else if (c == chSlash && s.peek(1) == chStar) {
        s.emitLength(TokenKind.comment, 2);
        final open = _commentBody(s, s.states.node(_comment, flags: 1));
        if (open != null) {
          return s.states.node(_comment, flags: open.flags, parent: frame);
        }
      } else if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        final open = _stringBody(s, s.states.node(_string));
        if (open != null) {
          return s.states.node(_string, parent: frame);
        }
      } else if (c == chDollar) {
        s.emitLength(TokenKind.interpolation, 1);
        LexStateNode? open = s.states.node(_math, parent: frame);
        while (open != null && !identical(open, frame) && !s.atEnd) {
          open = switch (open.mode) {
            _comment => _commentBody(s, open),
            _string => _stringBody(s, open),
            _ => _mathBody(s, open),
          };
        }
        if (!identical(open, frame)) {
          return open;
        }
      } else if (c == chBacktick) {
        return _openRaw(s, frame);
      } else if (c == chOpenBrace || c == chOpenParen) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(
          _code,
          flags: (1 << 2) | (c == chOpenParen ? 2 : 0) | 1,
          parent: frame,
        );
      } else if (c == chOpenBracket) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(_content, flags: (1 << 1) | 1, parent: frame);
      } else if (c == chCloseBracket && frame?.mode == _content) {
        return frame;
      } else if (c == chSemicolon) {
        s.emitLength(TokenKind.punctuation, 1);
        return frame;
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, _scanTypstNumber(s));
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = _scanTypstIdent(s, start);
        final tag = s.lookupRange(_words, start, end);
        final after = s.skipBlanks(end);
        final next = after < s.length ? s.unitAt(after) : -1;
        if ((tag & _kwBit) != 0) {
          s.emit(TokenKind.keyword, end);
        } else if ((tag & _constBit) != 0) {
          s.emit(TokenKind.constant, end);
        } else if (s.unitAt(end) == chOpenParen ||
            s.unitAt(end) == chOpenBracket) {
          // Behind a blank it is an argument or a body: `#for x in items [..]`
          s.emit(TokenKind.function, end);
        } else if (next == chColon) {
          s.emit(TokenKind.key, end);
        } else {
          s.emit(TokenKind.variable, end);
        }
      } else if (c == chComma || c == chColon || c == chDot) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    return frame;
  }

  static LexStateNode? _codeBody(TokenScanner s, LexStateNode frame) {
    var depth = frame.flags >> 2;
    final isParen = (frame.flags & 2) != 0;
    final inStmt = (frame.flags & 1) != 0;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chSlash && s.peek(1) == chSlash) {
        s.emitRest(TokenKind.comment);
        return frame.withFlags((depth << 2) | (frame.flags & 3));
      } else if (c == chSlash && s.peek(1) == chStar) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(
          _comment,
          flags: 1,
          parent: frame.withFlags((depth << 2) | (frame.flags & 3)),
        );
      } else if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(
          _string,
          parent: frame.withFlags((depth << 2) | (frame.flags & 3)),
        );
      } else if (c == chDollar) {
        s.emitLength(TokenKind.interpolation, 1);
        return s.states.node(
          _math,
          parent: frame.withFlags((depth << 2) | (frame.flags & 3)),
        );
      } else if (c == chBacktick) {
        return _openRaw(
          s,
          frame.withFlags((depth << 2) | (frame.flags & 3)),
        );
      } else if (c == chOpenBracket) {
        s.emitLength(TokenKind.punctuation, 1);
        return s.states.node(
          _content,
          flags: 1 << 1,
          parent: frame.withFlags((depth << 2) | (frame.flags & 3)),
        );
      } else if (c == chOpenParen || c == chOpenBrace) {
        if (depth < _maxCodeDepth) {
          depth++;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chCloseParen || c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        depth--;
        if (depth <= 0) {
          final parent = frame.parent;
          if (inStmt && (isParen || _startsWithElse(s, s.skipBlanks(s.pos)))) {
            return _stmtTail(s, parent);
          }
          return parent;
        }
      } else if (c == chCloseBracket) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, _scanTypstNumber(s));
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = _scanTypstIdent(s, start);
        final tag = s.lookupRange(_words, start, end);
        final after = s.skipBlanks(end);
        final next = after < s.length ? s.unitAt(after) : -1;
        if ((tag & _kwBit) != 0) {
          s.emit(TokenKind.keyword, end);
        } else if ((tag & _constBit) != 0) {
          s.emit(TokenKind.constant, end);
        } else if (s.unitAt(end) == chOpenParen ||
            s.unitAt(end) == chOpenBracket) {
          // Behind a blank it is an argument or a body: `#for x in items [..]`
          s.emit(TokenKind.function, end);
        } else if (next == chColon) {
          s.emit(TokenKind.key, end);
        } else {
          s.emit(TokenKind.variable, end);
        }
      } else if (c == chComma ||
          c == chColon ||
          c == chSemicolon ||
          c == chDot) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    return frame.withFlags((depth << 2) | (frame.flags & 3));
  }

  static int _scanTypstIdent(TokenScanner s, int start) {
    final len = s.length;
    var i = s.scanIdentifier(start);
    while (i + 1 < len &&
        s.unitAt(i) == chMinus &&
        isIdentStartUnit(s.unitAt(i + 1))) {
      i = s.scanIdentifier(i + 1);
    }
    return i;
  }

  static LexStateNode? _openRaw(TokenScanner s, LexStateNode? frame) {
    final end = s.scanRunOf(chBacktick);
    final ticks = end - s.pos;
    if (ticks < 3) {
      s.emitLength(TokenKind.markupCode, ticks);
      if (ticks == 2) {
        // Empty raw text, not an opening fence.
        return frame;
      }
      return _rawBody(s, s.states.node(_raw, flags: ticks, parent: frame));
    }
    final nameStart = s.skipBlanks(end);
    var nameEnd = nameStart;
    while (nameEnd < s.length &&
        (isIdentPartUnit(s.unitAt(nameEnd)) ||
            s.unitAt(nameEnd) == chMinus ||
            s.unitAt(nameEnd) == chPlus)) {
      nameEnd++;
    }
    var lang = 0;
    if (nameEnd > nameStart) {
      final language = s.registry.byScannerRange(s, nameStart, nameEnd);
      if (language != null && language != Language.plain) {
        lang = s.registry.idOf(language) + 1;
      }
    }
    s.emit(TokenKind.markupCode, nameEnd);
    return s.states.node(
      _raw,
      flags: ticks > 0xFFFF ? 0xFFFF : ticks,
      lang: lang,
      parent: frame,
    );
  }

  static LexStateNode? _rawBody(TokenScanner s, LexStateNode frame) {
    final ticks = frame.flags;
    if (frame.lang == 0) {
      var i = s.pos;
      while (i < s.length) {
        final at = s.indexOfChar(chBacktick, i);
        if (at < 0) {
          s.emitRest(TokenKind.markupCode);
          return frame;
        }
        final end = s.scanRunOf(chBacktick, at);
        if (end - at >= ticks) {
          s.emit(TokenKind.markupCode, end);
          return frame.parent;
        }
        i = end;
      }
      s.emitRest(TokenKind.markupCode);
      return frame;
    }
    final guest = s.registry.at(frame.lang - 1).lexer;
    final next = s.embed(guest, frame, _rawExit);
    if (identical(next, frame.parent)) {
      final end = s.scanRunOf(chBacktick);
      s.emit(TokenKind.markupCode, end);
    }
    return next;
  }

  static LexStateNode? _commentBody(TokenScanner s, LexStateNode frame) {
    var depth = frame.flags;
    var i = s.pos;
    while (i < s.length) {
      final at = s.scanUntil2(chStar, chSlash, i);
      if (at >= s.length) {
        break;
      }
      final c = s.unitAt(at);
      if (c == chStar && s.unitAt(at + 1) == chSlash) {
        depth--;
        i = at + 2;
        if (depth <= 0) {
          s.emit(TokenKind.comment, i);
          return frame.parent;
        }
      } else if (c == chSlash && s.unitAt(at + 1) == chStar) {
        if (depth < StateTable.maxDepth) {
          depth++;
        }
        i = at + 2;
      } else {
        i = at + 1;
      }
    }
    s.emitRest(TokenKind.comment);
    return frame.withFlags(depth);
  }

  static LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final len = s.length;
    while (!s.atEnd) {
      final at = s.scanUntil2(chDoubleQuote, chBackslash);
      s.emit(TokenKind.string, at);
      if (s.atEnd) {
        return frame;
      }
      if (s.current == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
    return frame;
  }

  static LexStateNode? _mathBody(TokenScanner s, LexStateNode frame) {
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chDollar) {
        s.emitLength(TokenKind.interpolation, 1);
        return frame.parent;
      } else if (c == chSlash && s.peek(1) == chSlash) {
        s.emitRest(TokenKind.comment);
        return frame;
      } else if (c == chSlash && s.peek(1) == chStar) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment, flags: 1, parent: frame);
      } else if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(_string, parent: frame);
      } else if (c == chBackslash) {
        final next = s.pos + 1;
        s.emit(
          TokenKind.escape,
          next < s.length ? s.characterEnd(next) : s.length,
        );
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final end = s.scanWord();
        s.emit(
          s.unitAt(s.skipBlanks(end)) == chOpenParen
              ? TokenKind.function
              : TokenKind.variable,
          end,
        );
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chOpenParen ||
          c == chCloseParen ||
          c == chComma ||
          c == chSemicolon) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    return frame;
  }
}
