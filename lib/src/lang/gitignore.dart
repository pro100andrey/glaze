/// Gitignore, ignore-list, gitattributes, and CODEOWNERS language definition
/// and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';

/// Ignore lists, `.gitattributes`, and `CODEOWNERS`: stateless highlighting of
/// `#` comments, `!` negation, `\x` escapes, `**`/`*`/`?` wildcards, `[...]`
/// glob classes, `@owner` mentions, and attribute assignments.
const gitignoreLanguage = Language(
  name: 'gitignore',
  aliases: ['ignore', 'dockerignore', 'gitattributes', 'codeowners'],
  extensions: [
    'gitignore',
    'ignore',
    'dockerignore',
    'npmignore',
    'prettierignore',
    'eslintignore',
    'gitattributes',
  ],
  fileNames: [
    '.gitignore',
    '.dockerignore',
    '.ignore',
    '.npmignore',
    '.hgignore',
    '.pubignore',
    '.prettierignore',
    '.eslintignore',
    '.gitattributes',
    'codeowners',
  ],
  lexer: _GitignoreLexer(),
);

final class _GitignoreLexer extends Lexer {
  const _GitignoreLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) => StateId.root;

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final len = s.length;
    final first = s.skipBlanks(0);
    if (first == len) {
      s.emitRest(TokenKind.plain);
      return StateId.root;
    }
    if (s.unitAt(first) == _hash) {
      s.emitRest(TokenKind.comment);
      return StateId.root;
    }
    s.emit(TokenKind.plain, first);
    if (s.current == _bang) {
      s.emitLength(TokenKind.operator, 1);
    }
    var seenSpace = false;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        seenSpace = true;
      } else if (seenSpace && c == _at) {
        s.emit(TokenKind.annotation, _scanOwner(s, s.pos + 1));
      } else if (seenSpace) {
        _attribute(s);
      } else if (c == _backslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else if (c == _star) {
        s.emitLength(TokenKind.operator, s.peek(1) == _star ? 2 : 1);
      } else if (c == _question) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == _openBracket) {
        final close = s.indexOfChar(_closeBracket, s.pos + 1);
        if (close > s.pos + 1) {
          s.emit(TokenKind.regex, close + 1);
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if (c == _slash) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emit(TokenKind.string, _scanLiteral(s, s.pos + 1));
      }
    }
    return StateId.root;
  }

  static void _attribute(TokenScanner s) {
    final c = s.current;
    if (c == _minus || c == _bang) {
      s.emitLength(TokenKind.operator, 1);
      final end = _scanAttrWord(s, s.pos);
      if (end > s.pos) {
        s.emit(TokenKind.attribute, end);
      }
      return;
    }
    final start = s.pos;
    final end = _scanAttrWord(s, start);
    if (end == start) {
      s.emitLength(TokenKind.plain, 1);
      return;
    }
    if (s.unitAt(end) == _eq) {
      s
        ..emit(TokenKind.key, end)
        ..emitLength(TokenKind.punctuation, 1);
      final valEnd = _scanAttrWord(s, s.pos);
      if (valEnd > s.pos) {
        s.emit(TokenKind.constant, valEnd);
      }
    } else {
      s.emit(TokenKind.attribute, end);
    }
  }
}

int _scanLiteral(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final u = s.unitAt(i);
    if (isBlankUnit(u) ||
        u == _backslash ||
        u == _star ||
        u == _question ||
        u == _openBracket ||
        u == _slash) {
      break;
    }
    i++;
  }
  return i;
}

int _scanOwner(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len && !isBlankUnit(s.unitAt(i))) {
    i++;
  }
  return i;
}

int _scanAttrWord(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len && !isBlankUnit(s.unitAt(i)) && s.unitAt(i) != _eq) {
    i++;
  }
  return i;
}

const _hash = 0x23;
const _bang = 0x21;
const _minus = 0x2D;
const _eq = 0x3D;
const _at = 0x40;
const _star = 0x2A;
const _question = 0x3F;
const _slash = 0x2F;
const _backslash = 0x5C;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
