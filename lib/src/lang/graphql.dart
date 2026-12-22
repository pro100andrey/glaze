/// GraphQL query and SDL language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// GraphQL (queries, mutations, subscriptions, and SDL schemas): keywords,
/// scalar and capitalized types, `@directive` annotations, `$variable` sigils,
/// `#` comments, `"..."` strings, and `"""..."""` block strings.
const graphqlLanguage = Language(
  name: 'graphql',
  aliases: ['gql'],
  extensions: ['graphql', 'gql', 'graphqls'],
  lexer: _GraphqlLexer(),
);

const _blockString = 1;

const _kwBit = 1;
const _typeBit = 2;
const _constBit = 4;

final _words = WordTable.combine([
  (
    'query mutation subscription fragment on schema type interface union enum '
            'input scalar directive extend implements repeatable'
        .split(' '),
    _kwBit,
  ),
  (const ['Int', 'Float', 'String', 'Boolean', 'ID'], _typeBit),
  (const ['true', 'false', 'null'], _constBit),
]);

final class _GraphqlLexer extends Lexer {
  const _GraphqlLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && !s.isBalancedGuest && s.indexOf('"""') < 0) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var inBlock = !state.isRoot;
    final len = s.length;
    while (!s.atEnd) {
      if (inBlock) {
        final close = s.indexOf('"""');
        if (close < 0) {
          s.emitRest(TokenKind.string);
          return s.states.state(_blockString);
        }
        if (close > s.pos && s.unitAt(close - 1) == _backslash) {
          s.emit(TokenKind.string, close + 1);
          continue;
        }
        s.emit(TokenKind.string, close + 3);
        inBlock = false;
        continue;
      }
      final c = s.current;
      if (isBlankUnit(c) || c == _comma) {
        s.emit(TokenKind.plain, s.pos + 1);
      } else if (c == _hash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _doubleQuote) {
        if (s.peek(1) == _doubleQuote && s.peek(2) == _doubleQuote) {
          s.emitLength(TokenKind.string, 3);
          inBlock = true;
        } else {
          _string(s);
        }
      } else if (c == _at && isIdentStartUnit(s.peek(1))) {
        s.emit(TokenKind.annotation, s.scanIdentifier(s.pos + 1));
      } else if (c == _dollar && isIdentStartUnit(s.peek(1))) {
        s.emit(TokenKind.variable, s.scanIdentifier(s.pos + 1));
      } else if (c == _dot && s.peek(1) == _dot && s.peek(2) == _dot) {
        s.emitLength(TokenKind.operator, 3);
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final tag = s.lookupLastWord(_words, start, end);
        final after = s.skipBlanks(end);
        final TokenKind kind;
        if ((tag & _kwBit) != 0) {
          kind = TokenKind.keyword;
        } else if ((tag & _constBit) != 0) {
          kind = TokenKind.constant;
        } else if ((tag & _typeBit) != 0 ||
            (s.wordFlags & wordStartsUpper) != 0) {
          kind = TokenKind.type;
        } else if (after < len && s.unitAt(after) == _colon) {
          kind = TokenKind.key;
        } else {
          kind = TokenKind.plain;
        }
        s.emit(kind, end);
      } else if (c == _minus && isDigitUnit(s.peek(1))) {
        s
          ..emitLength(TokenKind.number, 1)
          ..emit(TokenKind.number, s.numberEnd());
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c == _equals || c == _pipe || c == _amp || c == _bang) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == _openBrace ||
          c == _closeBrace) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return inBlock ? s.states.state(_blockString) : StateId.root;
  }

  static void _string(TokenScanner s) {
    final len = s.length;
    s.emitLength(TokenKind.string, 1);
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(_doubleQuote, _backslash));
      if (s.atEnd) {
        return;
      }
      if (s.current == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
  }
}

const _hash = 0x23;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _at = 0x40;
const _dollar = 0x24;
const _dot = 0x2E;
const _comma = 0x2C;
const _colon = 0x3A;
const _minus = 0x2D;
const _equals = 0x3D;
const _pipe = 0x7C;
const _amp = 0x26;
const _bang = 0x21;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
