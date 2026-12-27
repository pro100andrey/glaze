/// KDL document language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// KDL v1 and v2 (`.kdl`): `//` comments, nested `/* ... */` comments, `/-`
/// slashdash nodes, `(type)` annotations, node names vs `prop=val` attributes,
/// regular/multi-line/`#"..."#` raw strings, `#true`/`#false`/`#null`/`#inf`/
/// `#-inf`/`#nan` constants, and numeric literals.
const kdlLanguage = Language(
  name: 'kdl',
  extensions: ['kdl'],
  editing: EditingData(
    lineComment: '//',
    blockComment: (open: '/*', close: '*/'),
    quotes: '"',
  ),
  lexer: _KdlLexer(),
);

const _comment = 1; // flags: nesting depth
const _string = 2; // flags: 1 for triple-quoted `"""..."""`
const _rawString = 3; // flags: hash count (0..65535) << 1 | 1 for `#"""`
const _continued = 4; // after a `\` at the end of a line with a node name

final _hashConstants = WordSet.split('true false null inf -inf nan');
final _bareConstants = WordSet.split('true false null');

final class _KdlLexer extends Lexer {
  const _KdlLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil4(chSlash, chDoubleQuote, chHash, chBackslash) >= s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    // What follows a string or a `\` of the line before is no node name.
    var expectNode = frame == null || frame.mode == _comment;
    var continued = false;
    if (frame?.mode == _continued) {
      frame = null;
    }
    while (!s.atEnd) {
      if (frame != null) {
        frame = switch (frame.mode) {
          _comment => _commentBody(s, frame),
          _rawString => _rawStringBody(s, frame),
          _ => _stringBody(s, frame),
        };
        continue;
      }
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chSlash && s.peek(1) == chSlash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chSlash && s.peek(1) == chStar) {
        s.emitLength(TokenKind.comment, 2);
        frame = _commentBody(s, s.states.node(_comment, flags: 1));
      } else if (c == chSlash && s.peek(1) == chMinus) {
        s.emitLength(TokenKind.comment, 2);
      } else if (c == chHash) {
        final hashes = s.scanRunOf(chHash) - s.pos;
        if (s.peek(hashes) == chDoubleQuote) {
          final triple = s.startsWithAt('"""', s.pos + hashes);
          s.emitLength(TokenKind.string, hashes + (triple ? 3 : 1));
          frame = _rawStringBody(s, _rawFrame(s, hashes, triple: triple));
          expectNode = false;
        } else if (hashes == 1) {
          final end = _scanKdlWord(s, s.pos + 1);
          if (end > s.pos + 1 && s.hasWord(_hashConstants, s.pos + 1, end)) {
            s.emit(TokenKind.constant, end);
          } else {
            s.emitLength(TokenKind.punctuation, 1);
          }
          expectNode = false;
        } else {
          s.emitLength(TokenKind.punctuation, hashes);
        }
      } else if (c == 0x72 &&
          (s.peek(1) == chHash || s.peek(1) == chDoubleQuote)) {
        // KDL v1 raw string: `r"..."` or `r#"..."#`.
        final hashes = s.scanRunOf(chHash, s.pos + 1) - (s.pos + 1);
        if (s.unitAt(s.pos + 1 + hashes) == chDoubleQuote) {
          s.emitLength(TokenKind.string, 2 + hashes);
          frame = _rawStringBody(s, _rawFrame(s, hashes, triple: false));
          expectNode = false;
        } else {
          final end = _scanKdlWord(s, s.pos);
          s.emit(expectNode ? TokenKind.tag : TokenKind.plain, end);
          expectNode = false;
        }
      } else if (c == chDoubleQuote) {
        final triple = s.startsWith('"""');
        s.emitLength(TokenKind.string, triple ? 3 : 1);
        frame = _stringBody(s, s.states.node(_string, flags: triple ? 1 : 0));
        expectNode = false;
      } else if (c == chOpenParen) {
        final close = s.indexOfChar(chCloseParen, s.pos + 1);
        if (close > s.pos) {
          s
            ..emitLength(TokenKind.punctuation, 1)
            ..emit(TokenKind.type, close)
            ..emitLength(TokenKind.punctuation, 1);
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if (c == chOpenBrace || c == chCloseBrace || c == chSemicolon) {
        s.emitLength(TokenKind.punctuation, 1);
        expectNode = true;
      } else if (c == chEquals) {
        s.emitLength(TokenKind.operator, 1);
        expectNode = false;
      } else if (c == chBackslash) {
        s.emitLength(TokenKind.escape, 1);
        final after = s.skipBlanks();
        continued =
            after >= s.length ||
            s.unitAt(after) == chSlash && s.unitAt(after + 1) == chSlash;
      } else if (isDigitUnit(c) ||
          ((c == chMinus || c == chPlus) && isDigitUnit(s.peek(1)))) {
        if (c == chMinus || c == chPlus) {
          s.emitLength(TokenKind.number, 1);
        }
        s.emit(TokenKind.number, s.numberEnd());
        expectNode = false;
      } else if (_isKdlIdentUnit(c)) {
        final start = s.pos;
        final end = _scanKdlWord(s, start);
        if (s.unitAt(end) == chEquals) {
          s.emit(TokenKind.attribute, end);
          expectNode = false;
        } else if (expectNode) {
          s.emit(TokenKind.tag, end);
          expectNode = false;
        } else if (s.hasWord(_bareConstants, start, end)) {
          s.emit(TokenKind.constant, end);
        } else {
          s.emit(TokenKind.plain, end);
        }
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    if (frame == null && continued && !expectNode) {
      return s.states.state(_continued);
    }
    return s.states.idOf(frame);
  }

  static bool _isKdlIdentUnit(int c) =>
      isIdentStartUnit(c) || c == chMinus || c == chDot || c == chUnderscore;

  static int _scanKdlWord(TokenScanner s, int start) {
    final len = s.length;
    var i = start;
    while (i < len) {
      final c = s.unitAt(i);
      if (isBlankUnit(c) ||
          c == chEquals ||
          c == chOpenBrace ||
          c == chCloseBrace ||
          c == chOpenParen ||
          c == chCloseParen ||
          c == chSemicolon ||
          c == chDoubleQuote ||
          c == chSlash ||
          c == chBackslash ||
          c == chHash) {
        break;
      }
      i++;
    }
    return i;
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
          return null;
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
    final triple = (frame.flags & 1) != 0;
    final len = s.length;
    while (!s.atEnd) {
      final at = s.scanUntil2(chDoubleQuote, chBackslash);
      s.emit(TokenKind.string, at);
      if (s.atEnd) {
        return frame;
      }
      if (s.current == chBackslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else if (triple) {
        if (s.startsWith('"""')) {
          s.emitLength(TokenKind.string, 3);
          return null;
        }
        s.emitLength(TokenKind.string, 1);
      } else {
        s.emitLength(TokenKind.string, 1);
        return null;
      }
    }
    return frame;
  }

  static LexStateNode _rawFrame(
    TokenScanner s,
    int hashes, {
    required bool triple,
  }) => s.states.node(
    _rawString,
    flags: (hashes > 0xFFFF ? 0xFFFF : hashes) << 1 | (triple ? 1 : 0),
  );

  static LexStateNode? _rawStringBody(TokenScanner s, LexStateNode frame) {
    final quotes = (frame.flags & 1) != 0 ? 3 : 1;
    final hashes = frame.flags >> 1;
    var from = s.pos;
    while (from < s.length) {
      final at = s.indexOfChar(chDoubleQuote, from);
      if (at < 0) {
        break;
      }
      if (hashes == 0) {
        s.emit(TokenKind.string, at + 1);
        return null;
      }
      final quotesEnd = s.scanRunOf(chDoubleQuote, at);
      if (quotesEnd - at >= quotes &&
          s.scanRunOf(chHash, quotesEnd) - quotesEnd >= hashes) {
        s.emit(TokenKind.string, quotesEnd + hashes);
        return null;
      }
      from = quotesEnd;
    }
    s.emitRest(TokenKind.string);
    return frame;
  }
}
