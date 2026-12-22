/// Haskell language definition and lexer.
library;

import '../kernel/char_table.dart';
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
        s.scanUntil2(_openBrace, _doubleQuote) == s.length) {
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
      final at = s.scanUntil2(_openBrace, _minus, i);
      if (at >= len) {
        i = len;
        break;
      }
      final c = s.unitAt(at);
      if (c == _openBrace && s.unitAt(at + 1) == _minus) {
        depth++;
        i = at + 2;
      } else if (c == _minus && s.unitAt(at + 1) == _closeBrace) {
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
      } else if (c == _minus && s.peek(1) == _minus) {
        final end = s.scanRunOf(_minus);
        if (end == len || !_isSymbol(s.unitAt(end))) {
          final after = s.skipBlanks(end);
          final doc = after < len && s.unitAt(after) == _pipe;
          s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
        } else {
          final symEnd = _scanSymbol(s, end);
          s.emit(TokenKind.operator, symEnd);
        }
      } else if (c == _openBrace && s.peek(1) == _minus) {
        final third = s.peek(2);
        final int style;
        if (third == _hash) {
          style = 2;
        } else if (third == _pipe ||
            (isBlankUnit(third) && s.peek(3) == _pipe)) {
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
      } else if (c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        final next = _stringBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (c == _quote) {
        _char(s);
      } else if (c == _backtick) {
        final close = s.indexOfChar(_backtick, s.pos + 1);
        s.emit(TokenKind.operator, close < 0 ? len : close + 1);
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        var end = s.scanWord();
        while (end < len && s.unitAt(end) == _quote) {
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
          c == _openBrace ||
          c == _closeBrace) {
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
      s.emit(TokenKind.string, s.scanUntil2(_doubleQuote, _backslash));
      if (s.atEnd) {
        break;
      }
      if (s.current == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return frame?.parent;
      }
      final next = s.pos + 1;
      if (next >= len) {
        s.emitLength(TokenKind.escape, 1);
        return frame ?? s.states.node(_string);
      }
      s.emit(TokenKind.escape, s.characterEnd(next));
    }
    return frame;
  }

  static void _char(TokenScanner s) {
    final len = s.length;
    s.emitLength(TokenKind.string, 1);
    if (s.atEnd) {
      return;
    }
    if (s.current == _backslash) {
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    } else if (s.current != _quote) {
      s.emit(TokenKind.string, s.characterEnd(s.pos));
    }
    if (s.current == _quote) {
      s.emitLength(TokenKind.string, 1);
    }
  }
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

const _minus = 0x2D;
const _hash = 0x23;
const _pipe = 0x7C;
const _doubleQuote = 0x22;
const _quote = 0x27;
const _backtick = 0x60;
const _backslash = 0x5C;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
