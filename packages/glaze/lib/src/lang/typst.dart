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
    if (frame == null &&
        firstNonBlank < s.length &&
        s.unitAt(firstNonBlank) == chEquals) {
      final eqEnd = s.scanRunOf(chEquals, firstNonBlank);
      if (eqEnd == s.length || isBlankUnit(s.unitAt(eqEnd))) {
        s.emit(TokenKind.plain, firstNonBlank);
        final comment = _commentStartOnLine(s, eqEnd);
        if (comment < 0) {
          s.emitRest(TokenKind.markupHeading);
          return StateId.root;
        }
        s.emit(TokenKind.markupHeading, comment);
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
      if (s.unitAt(i) == chSlash &&
          (s.unitAt(i + 1) == chSlash || s.unitAt(i + 1) == chStar)) {
        return i;
      }
    }
    return -1;
  }

  static LexStateNode? _markup(TokenScanner s, LexStateNode? frame) {
    final c = s.current;
    if (c == chSlash && s.peek(1) == chSlash) {
      s.emitRest(TokenKind.comment);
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
      final close = s.indexOfChar(c, s.pos + 1);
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
    s.emit(TokenKind.plain, next <= s.pos ? s.characterEnd(s.pos) : next);
    return frame;
  }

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
      s.emit(TokenKind.number, s.numberEnd());
      return frame;
    }
    if (isIdentStartUnit(c)) {
      final start = s.pos;
      final end = _scanTypstIdent(s, start);
      final tag = s.lookupRange(_words, start, end);
      if ((tag & _kwBit) != 0) {
        s.emit(TokenKind.keyword, end);
        return _codeTail(s, frame);
      }
      if ((tag & _constBit) != 0) {
        s.emit(TokenKind.constant, end);
        return frame;
      }
      final after = s.skipBlanks(end);
      s.emit(
        after < len && s.unitAt(after) == chOpenParen
            ? TokenKind.function
            : TokenKind.variable,
        end,
      );
      if (after < len && s.unitAt(after) == chOpenParen) {
        return _codeTail(s, frame);
      }
      return frame;
    }
    if (c == chOpenBrace || c == chOpenParen) {
      return _codeTail(s, frame);
    }
    return frame;
  }

  static LexStateNode? _codeTail(TokenScanner s, LexStateNode? frame) {
    var depth = 0;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chSlash && s.peek(1) == chSlash) {
        s.emitRest(TokenKind.comment);
        return frame;
      } else if (c == chSlash && s.peek(1) == chStar) {
        s.emitLength(TokenKind.comment, 2);
        return s.states.node(_comment, flags: 1, parent: frame);
      } else if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(_string, parent: frame);
      } else if (c == chDollar) {
        s.emitLength(TokenKind.interpolation, 1);
        return s.states.node(_math, parent: frame);
      } else if (c == chOpenParen || c == chOpenBrace || c == chOpenBracket) {
        depth++;
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chCloseParen ||
          c == chCloseBrace ||
          c == chCloseBracket) {
        s.emitLength(TokenKind.punctuation, 1);
        if (depth > 0) {
          depth--;
        }
        if (depth == 0) {
          return frame;
        }
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = _scanTypstIdent(s, start);
        final tag = s.lookupRange(_words, start, end);
        if ((tag & _kwBit) != 0) {
          s.emit(TokenKind.keyword, end);
        } else if ((tag & _constBit) != 0) {
          s.emit(TokenKind.constant, end);
        } else if (s.unitAt(s.skipBlanks(end)) == chOpenParen) {
          s.emit(TokenKind.function, end);
        } else if (s.unitAt(s.skipBlanks(end)) == chColon) {
          s.emit(TokenKind.key, end);
        } else {
          s.emit(TokenKind.plain, end);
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
    return frame;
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
