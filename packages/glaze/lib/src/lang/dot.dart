/// Graphviz DOT language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Graphviz DOT (`.dot`, `.gv`): `strict`/`graph`/`digraph`/`subgraph`/`node`/
/// `edge`, `->` and `--` edges, `[key=value]` attributes, compass ports,
/// `//`/`#`/`/* */` comments, multi-line strings, and balanced HTML-like
/// `<...>` labels.
const dotLanguage = Language(
  name: 'dot',
  aliases: ['graphviz', 'gv'],
  extensions: ['dot', 'gv'],
  editing: EditingData(
    lineComment: '//',
    blockComment: (open: '/*', close: '*/'),
    quotes: '"',
  ),
  lexer: _DotLexer(),
);

const _comment = 1;
const _string = 2;
const _html = 3; // flags: balanced `<` depth (1..StateTable.maxDepth)

final _keywords = WordSet.split(
  'strict graph digraph subgraph node edge',
  caseless: true,
);

final _ports = WordSet.split('n ne e se s sw w nw c _');

final class _DotLexer extends Lexer {
  const _DotLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil3(chSlash, chDoubleQuote, chLess) >= s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    var inAttr = false;
    while (!s.atEnd) {
      if (frame != null) {
        switch (frame.mode) {
          case _comment:
            frame = _commentBody(s, frame);
            continue;
          case _string:
            frame = _stringBody(s, frame);
            continue;
          case _html:
            frame = _htmlBody(s, frame);
            continue;
        }
      }
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chSlash && s.peek(1) == chSlash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chSlash && s.peek(1) == chStar) {
        s.emitLength(TokenKind.comment, 2);
        frame = _commentBody(s, s.states.node(_comment));
      } else if (c == chHash) {
        final first = s.skipBlanks(0);
        if (s.pos == first) {
          s.emitRest(TokenKind.comment);
        } else {
          final hexEnd = s.scanFlags(charHex, s.pos + 1);
          s.emit(
            hexEnd > s.pos + 1 ? TokenKind.constant : TokenKind.punctuation,
            hexEnd > s.pos + 1 ? hexEnd : s.pos + 1,
          );
        }
      } else if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        frame = _stringBody(s, s.states.node(_string));
      } else if (c == chLess) {
        s.emitLength(TokenKind.punctuation, 1);
        frame = _htmlBody(s, s.states.node(_html, flags: 1));
      } else if (c == chMinus &&
          (s.peek(1) == chGreater || s.peek(1) == chMinus)) {
        s.emitLength(TokenKind.operator, 2);
      } else if (c == chEquals) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chOpenBracket) {
        s.emitLength(TokenKind.punctuation, 1);
        inAttr = true;
      } else if (c == chCloseBracket) {
        s.emitLength(TokenKind.punctuation, 1);
        inAttr = false;
      } else if (c == chColon && isIdentPartUnit(s.peek(1))) {
        s.emitLength(TokenKind.punctuation, 1);
        final start = s.pos;
        final end = s.scanWord();
        s.emit(
          s.lookupLastWord(_ports.table, start, end) != 0
              ? TokenKind.constant
              : TokenKind.property,
          end,
        );
      } else if (isDigitUnit(c) ||
          (c == chMinus && isDigitUnit(s.peek(1))) ||
          (c == chDot && isDigitUnit(s.peek(1)))) {
        if (c == chMinus) {
          s.emitLength(TokenKind.number, 1);
        }
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final after = s.skipBlanks(end);
        if (s.lookupLastWord(_keywords.table, start, end) != 0 &&
            !(inAttr && s.unitAt(after) == chEquals)) {
          s.emit(TokenKind.keyword, end);
        } else if (s.unitAt(after) == chEquals) {
          s.emit(TokenKind.attribute, end);
        } else {
          s.emit(TokenKind.plain, end);
        }
      } else if (c == chOpenBrace ||
          c == chCloseBrace ||
          c == chComma ||
          c == chSemicolon ||
          c == chColon) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    return s.states.idOf(frame);
  }

  static LexStateNode? _commentBody(TokenScanner s, LexStateNode frame) {
    final close = s.indexOf('*/');
    if (close < 0) {
      s.emitRest(TokenKind.comment);
      return frame;
    }
    s.emit(TokenKind.comment, close + 2);
    return null;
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
        return null;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
    return frame;
  }

  static LexStateNode? _htmlBody(TokenScanner s, LexStateNode frame) {
    var depth = frame.flags;
    while (!s.atEnd) {
      final c = s.current;
      if (c == chLess) {
        if (depth < StateTable.maxDepth) {
          depth++;
        }
        final next = s.peek(1);
        if (isAlphaUnit(next) || next == chSlash || next == chBang) {
          var i = s.pos + 2;
          while (i < s.length &&
              (isIdentPartUnit(s.unitAt(i)) || s.unitAt(i) == chMinus)) {
            i++;
          }
          s.emit(TokenKind.tag, i);
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      } else if (c == chGreater) {
        depth--;
        if (depth <= 0) {
          s.emitLength(TokenKind.punctuation, 1);
          return null;
        }
        s.emitLength(TokenKind.tag, 1);
      } else {
        final at = s.scanUntil2(chLess, chGreater);
        s.emit(TokenKind.string, at <= s.pos ? s.characterEnd(s.pos) : at);
      }
    }
    return s.states.node(_html, flags: depth);
  }
}
