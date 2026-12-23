/// Gitignore, ignore-list, gitattributes, and CODEOWNERS language definition
/// and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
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
  editing: EditingData(
    lineComment: '#',
  ),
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
    if (s.unitAt(first) == chHash) {
      s.emitRest(TokenKind.comment);
      return StateId.root;
    }
    s.emit(TokenKind.plain, first);
    if (s.current == chBang) {
      s.emitLength(TokenKind.operator, 1);
    }
    var seenSpace = false;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        seenSpace = true;
      } else if (seenSpace && c == chAt) {
        s.emit(TokenKind.annotation, _scanOwner(s, s.pos + 1));
      } else if (seenSpace) {
        _attribute(s);
      } else if (c == chBackslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else if (c == chStar) {
        s.emitLength(TokenKind.operator, s.peek(1) == chStar ? 2 : 1);
      } else if (c == chQuestion) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chOpenBracket) {
        final close = _classClose(s);
        if (close > s.pos + 1) {
          s.emit(TokenKind.regex, close + 1);
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if (c == chSlash) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emit(TokenKind.string, _scanLiteral(s, s.pos + 1));
      }
    }
    return StateId.root;
  }

  static void _attribute(TokenScanner s) {
    final c = s.current;
    if (c == chMinus || c == chBang) {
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
    if (s.unitAt(end) == chEquals) {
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

/// Offset of the `]` ending a glob class, or `-1`. The bounded look-ahead
/// keeps a run of `[` linear.
int _classClose(TokenScanner s) {
  for (var i = s.pos + 1; i <= s.pos + 256 && i < s.length; i++) {
    if (s.unitAt(i) == chCloseBracket) {
      return i;
    }
  }
  return -1;
}

int _scanLiteral(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final u = s.unitAt(i);
    if (isBlankUnit(u) ||
        u == chBackslash ||
        u == chStar ||
        u == chQuestion ||
        u == chOpenBracket ||
        u == chSlash) {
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
  while (i < len && !isBlankUnit(s.unitAt(i)) && s.unitAt(i) != chEquals) {
    i++;
  }
  return i;
}
