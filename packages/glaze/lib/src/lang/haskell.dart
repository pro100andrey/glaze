/// Haskell language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Haskell (`.hs`, `.hs-boot`, `.hsc`): keywords, constructors/types,
/// `--` / `-- |` Haddock comments, nested `{- ... -}` / `{- | ... -}` /
/// `{-# PRAGMA #-}`, multiline gap strings, char literals vs primed
/// identifiers, and `` `infix` `` backtick calls.
const haskellLanguage = Language(
  name: 'haskell',
  aliases: ['hs', 'lhs'],
  extensions: ['hs', 'hs-boot', 'hsc'],
  interpreters: ['runhaskell', 'runghc'],
  editing: EditingData(
    lineComment: '--',
    blockComment: (open: '{-', close: '-}'),
    quotes: '"',
  ),
  lexer: _HaskellLexer(),
);

const _comment = 0; // flags: (depth << 2) | style (0=normal, 1=doc, 2=pragma)
const _string = 1;

final _keywords = WordSet.split(
  'case class data default deriving do else forall foreign hiding if import '
  'in infix infixl infixr instance let mdo module newtype of qualified then '
  'type where family role',
);

final class _HaskellLexer extends Lexer {
  const _HaskellLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil2(chOpenBrace, chDoubleQuote) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame),
        _ => _code(s),
      };
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    var depth = frame.flags >> 2;
    final style = frame.flags & 3;
    final kind = switch (style) {
      1 => TokenKind.docComment,
      2 => TokenKind.annotation,
      _ => TokenKind.comment,
    };
    final len = s.length;
    var i = s.pos;
    while (i < len) {
      final at = s.scanUntil2(chOpenBrace, chMinus, i);
      if (at >= len) {
        i = len;
        break;
      }
      final c = s.unitAt(at);
      if (c == chOpenBrace && s.unitAt(at + 1) == chMinus) {
        depth++;
        i = at + 2;
      } else if (c == chMinus && s.unitAt(at + 1) == chCloseBrace) {
        depth--;
        i = at + 2;
        if (depth == 0) {
          s.emit(kind, i);
          return frame.parent;
        }
      } else {
        i = at + 1;
      }
    }
    s.emit(kind, i);
    final clamped = depth > StateTable.maxDepth ? StateTable.maxDepth : depth;
    return frame.withFlags((clamped << 2) | style);
  }

  LexStateNode? _code(TokenScanner s) {
    final len = s.length;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chMinus && s.peek(1) == chMinus) {
        final end = s.scanRunOf(chMinus);
        if (end == len || !_isSymbol(s.unitAt(end))) {
          final after = s.skipBlanks(end);
          final doc = after < len && s.unitAt(after) == chBar;
          s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
        } else {
          final symEnd = _scanSymbol(s, end);
          s.emit(TokenKind.operator, symEnd);
        }
      } else if (c == chOpenBrace && s.peek(1) == chMinus) {
        final third = s.peek(2);
        final int style;
        if (third == chHash) {
          style = 2;
        } else if (third == chBar ||
            (isBlankUnit(third) && s.peek(3) == chBar)) {
          style = 1;
        } else {
          style = 0;
        }
        final kind = switch (style) {
          1 => TokenKind.docComment,
          2 => TokenKind.annotation,
          _ => TokenKind.comment,
        };
        s.emitLength(kind, 2);
        return s.states.node(_comment, flags: (1 << 2) | style);
      } else if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        final next = _stringBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (c == chQuote) {
        _char(s);
      } else if (c == chBacktick) {
        final close = s.indexOfChar(chBacktick, s.pos + 1);
        s.emit(TokenKind.operator, close < 0 ? len : close + 1);
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        var end = s.scanWord();
        while (end < len && s.unitAt(end) == chQuote) {
          end++;
        }
        final TokenKind kind;
        if (end == start + 1 && s.unitAt(start) == 0x5F) {
          kind = TokenKind.plain;
        } else if ((s.wordFlags & wordStartsUpper) != 0) {
          kind = TokenKind.type;
        } else if (s.hasWord(_keywords, start, end)) {
          kind = TokenKind.keyword;
        } else {
          kind = TokenKind.plain;
        }
        s.emit(kind, end);
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (_isSymbol(c)) {
        s.emit(TokenKind.operator, _scanSymbol(s, s.pos + 1));
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == chOpenBrace ||
          c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return null;
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode? frame) {
    final len = s.length;
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(chDoubleQuote, chBackslash));
      if (s.atEnd) {
        break;
      }
      if (s.current == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return frame?.parent;
      }
      final next = s.pos + 1;
      if (next >= len) {
        s.emitLength(TokenKind.escape, 1);
        return frame ?? s.states.node(_string);
      }
      s.emit(TokenKind.escape, _escapeEnd(s));
    }
    return frame;
  }

  static void _char(TokenScanner s) {
    s.emitLength(TokenKind.string, 1);
    if (s.atEnd) {
      return;
    }
    if (s.current == chBackslash) {
      s.emit(TokenKind.escape, _escapeEnd(s));
    } else if (s.current != chQuote) {
      s.emit(TokenKind.string, s.characterEnd(s.pos));
    }
    if (s.current == chQuote) {
      s.emitLength(TokenKind.string, 1);
    }
  }
}

/// End of the escape whose `\` is at [TokenScanner.pos]: `\65`, `\x41`,
/// `\o17`, `\^A`, `\NUL`, or a single character.
int _escapeEnd(TokenScanner s) {
  final from = s.pos + 1;
  if (from >= s.length) {
    return s.length;
  }
  final u = s.unitAt(from);
  if (isDigitUnit(u)) {
    return s.scanFlags(charDigit, from);
  }
  if (u == 0x78) {
    return s.scanFlags(charHex, from + 1); // \x
  }
  if (u == 0x6F) {
    return s.scanFlags(charOctal, from + 1); // \o
  }
  if (u == chCaret && isUpperUnit(s.unitAt(from + 1))) {
    return from + 2;
  }
  if (isUpperUnit(u)) {
    var end = from + 1;
    while (end < s.length &&
        (isUpperUnit(s.unitAt(end)) || isDigitUnit(s.unitAt(end)))) {
      end++;
    }
    return end;
  }
  return s.characterEnd(from);
}

bool _isSymbol(int c) => switch (c) {
  0x21 ||
  0x23 ||
  0x24 ||
  0x25 ||
  0x26 ||
  0x2A ||
  0x2B ||
  0x2D ||
  0x2E ||
  0x2F ||
  0x3A ||
  0x3C ||
  0x3D ||
  0x3E ||
  0x3F ||
  0x40 ||
  0x5C ||
  0x5E ||
  0x7C ||
  0x7E => true,
  _ => false,
};

int _scanSymbol(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len && _isSymbol(s.unitAt(i))) {
    i++;
  }
  return i;
}
