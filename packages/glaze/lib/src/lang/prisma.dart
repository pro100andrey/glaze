/// Prisma schema language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Prisma schema (`.prisma`): `///` doc comments, `//` and `/* */` comments,
/// `datasource`/`generator`/`model`/`enum`/`type`/`view`, built-in scalar and
/// model types, `@` and `@@` attributes, constants, function calls, and field
/// keys.
const prismaLanguage = Language(
  name: 'prisma',
  extensions: ['prisma'],
  editing: EditingData(
    lineComment: '//',
    blockComment: (open: '/*', close: '*/'),
    quotes: '"',
  ),
  lexer: _PrismaLexer(),
);

const _comment = 1;
const _kwBit = 1;
const _typeBit = 2;
const _constBit = 4;

final _words = WordTable.combine([
  (
    const ['datasource', 'generator', 'model', 'enum', 'type', 'view'],
    _kwBit,
  ),
  (
    const [
      'String',
      'Boolean',
      'Int',
      'BigInt',
      'Float',
      'Decimal',
      'DateTime',
      'Json',
      'Bytes',
      'Unsupported',
    ],
    _typeBit,
  ),
  (const ['true', 'false', 'null'], _constBit),
]);

final class _PrismaLexer extends Lexer {
  const _PrismaLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && !s.isBalancedGuest && s.indexOf('/*') < 0) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var inComment = !state.isRoot;
    while (!s.atEnd) {
      if (inComment) {
        final close = s.indexOf('*/');
        if (close < 0) {
          s.emitRest(TokenKind.comment);
          return s.states.state(_comment);
        }
        s.emit(TokenKind.comment, close + 2);
        inComment = false;
        continue;
      }
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chSlash && s.peek(1) == chSlash) {
        s.emitRest(
          s.peek(2) == chSlash ? TokenKind.docComment : TokenKind.comment,
        );
      } else if (c == chSlash && s.peek(1) == chStar) {
        s.emitLength(TokenKind.comment, 2);
        inComment = true;
      } else if (c == chDoubleQuote) {
        _string(s);
      } else if (c == chAt) {
        final start = s.pos + (s.peek(1) == chAt ? 2 : 1);
        final end = s.scanIdentifier(start);
        s.emit(TokenKind.annotation, end);
      } else if (isDigitUnit(c) || (c == chMinus && isDigitUnit(s.peek(1)))) {
        if (c == chMinus) {
          s.emitLength(TokenKind.number, 1);
        }
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final tag = s.lookupLastWord(_words, start, end);
        final after = s.skipBlanks(end);
        if ((tag & _kwBit) != 0) {
          s.emit(TokenKind.keyword, end);
        } else if ((tag & _constBit) != 0) {
          s.emit(TokenKind.constant, end);
        } else if ((tag & _typeBit) != 0 ||
            (s.wordFlags & wordStartsUpper) != 0) {
          s.emit(TokenKind.type, end);
        } else if (s.unitAt(after) == chOpenParen) {
          s.emit(TokenKind.function, end);
        } else if (s.unitAt(after) == chEquals || s.unitAt(after) == chColon) {
          s.emit(TokenKind.key, end);
        } else {
          s.emit(TokenKind.plain, end);
        }
      } else if (c == chEquals || c == chQuestion || c == chBang) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == chOpenBrace ||
          c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    return inComment ? s.states.state(_comment) : StateId.root;
  }

  static void _string(TokenScanner s) {
    final len = s.length;
    s.emitLength(TokenKind.string, 1);
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(chDoubleQuote, chBackslash));
      if (s.atEnd) {
        return;
      }
      if (s.current == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
  }
}
