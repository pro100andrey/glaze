import 'dart:convert';

import 'package:glaze/glaze.dart';
import 'package:test/test.dart';

final class _DemoBlockLexer extends Lexer {
  const _DemoBlockLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var inComment = !state.isRoot;
    while (!s.atEnd) {
      if (inComment) {
        final close = s.indexOf('*/');
        if (close < 0) {
          s.emitRest(TokenKind.comment);
        } else {
          s.emit(TokenKind.comment, close + 2);
          inComment = false;
        }
      } else if (s.startsWith('/*')) {
        s.emitLength(TokenKind.comment, 2);
        inComment = true;
      } else if (isBlankUnit(s.current)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (isIdentStartUnit(s.current)) {
        final start = s.pos;
        final end = s.scanWord();
        final kind = s.isWord(start, end, 'let')
            ? TokenKind.keyword
            : TokenKind.plain;
        s.emit(kind, end);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return inComment ? s.states.state(1) : StateId.root;
  }

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    var inComment = !state.isRoot;
    var i = 0;
    while (i < s.length) {
      if (inComment) {
        final close = s.indexFrom('*/', i);
        if (close < 0) {
          return state;
        }
        inComment = false;
        i = close + 2;
      } else {
        final open = s.indexFrom('/*', i);
        if (open < 0) {
          return StateId.root;
        }
        inComment = true;
        i = open + 2;
      }
    }
    return inComment ? s.states.state(1) : StateId.root;
  }
}

void main() {
  group('TokenKind and PackedToken', () {
    test('plain is index 0 and enum stays within 32 values', () {
      expect(TokenKind.plain.index, 0);
      expect(TokenKind.values.length, lessThanOrEqualTo(32));
    });

    test('PackedToken round-trips end and kind', () {
      final token = PackedToken(1234, TokenKind.docComment);
      expect(token.end, 1234);
      expect(token.kind, TokenKind.docComment);
      expect(token.kindIndex, TokenKind.docComment.index);
      expect(PackedToken.fromWord(token.raw).end, 1234);
    });

    test('LineTokens supports binary search, forEachRun, and toTokens', () {
      final s = TokenScanner('if (x) rest')
        ..emit(TokenKind.keyword, 2)
        ..emit(TokenKind.plain, 3)
        ..emit(TokenKind.punctuation, 4)
        ..emit(TokenKind.plain, 5)
        ..emit(TokenKind.punctuation, 6)
        ..emitRest(TokenKind.plain);
      final packed = s.packed;
      expect(packed.count, 5);
      expect(packed.lastEnd, 6);
      expect(packed.tokenAt(0), 0);
      expect(packed.tokenAt(3), 2);
      expect(packed.tokenAt(8), 5);
      final nonPlain = <TokenRun>[];
      packed.forEachRun(11, (start, end, kind) {
        nonPlain.add((start: start, end: end, kind: kind));
      });
      expect(nonPlain, [
        (start: 0, end: 2, kind: TokenKind.keyword),
        (start: 3, end: 4, kind: TokenKind.punctuation),
        (start: 5, end: 6, kind: TokenKind.punctuation),
      ]);
      expect(packed.toTokens('if (x) rest'), [
        const Token(TokenKind.keyword, 'if'),
        const Token(TokenKind.plain, ' '),
        const Token(TokenKind.punctuation, '('),
        const Token(TokenKind.plain, 'x'),
        const Token(TokenKind.punctuation, ')'),
        const Token(TokenKind.plain, ' rest'),
      ]);
    });
  });

  group('CharTable', () {
    test('classifies ASCII units and folds case', () {
      expect(asciiFlags.lengthInBytes, 256);
      expect(isBlankUnit(0x20), isTrue);
      expect(isBlankUnit(0x09), isTrue);
      expect(isBlankUnit(0x61), isFalse);
      expect(isDigitUnit(0x35), isTrue);
      expect(isHexUnit(0x46), isTrue);
      expect(isHexUnit(0x67), isFalse);
      expect(isOctalUnit(0x37), isTrue);
      expect(isOctalUnit(0x38), isFalse);
      expect(foldAscii(0x41), 0x61);
      expect(foldAscii(0x7A), 0x7A);
      expect(startsWithCapital(r'_$Foo', 0, 5), isTrue);
      expect(startsWithCapital('_bar', 0, 4), isFalse);
    });
  });

  group('WordTable and WordSet', () {
    test('combines role bitmasks and supports length-masked lookup', () {
      final table = WordTable.combine([
        (['if', 'else', 'class'], 1),
        (['class', 'int'], 2),
        (['very_long_keyword_exceeding_thirty_chars_ok'], 4),
      ]);
      expect(table.lookup('if'), 1);
      expect(table.lookup('class'), 3);
      expect(table.lookup('int'), 2);
      expect(table.lookup('missing'), 0);
      expect(table.lookup('very_long_keyword_exceeding_thirty_chars_ok'), 4);

      final bytes = ascii.encode('  class  ');
      expect(table.lookupAscii(bytes, 2, 7), 3);

      final caseless = WordSet.split('SELECT primary_key', caseless: true);
      expect(caseless.contains('select'), isTrue);
      expect(caseless.contains('Select'), isTrue);
      expect(caseless.contains('PRIMARY_KEY'), isTrue);
      expect(caseless.contains('update'), isFalse);
    });
  });

  group('StateTable', () {
    test('uses fast table and interns nested frames with collect', () {
      final table = StateTable();
      final fastA = table.node(1, flags: 3);
      final fastB = table.node(1, flags: 3);
      expect(fastA, same(fastB));
      expect(table.idOf(fastA), table.idOf(fastB));

      final nestedA = table.node(2, flags: 1, text: 'EOF', parent: fastA);
      final nestedB = table.node(2, flags: 1, text: 'EOF', parent: fastA);
      final dead = table.node(5, text: 'DEAD', parent: fastA);
      expect(nestedA, same(nestedB));
      expect(nestedA, isNot(same(dead)));

      final roots = [table.idOf(nestedA).id, -1];
      table.collect(roots);
      expect(roots[1], -1);
      expect(table[StateId(roots[0])], same(nestedA));
      expect(table.idOf(fastA).id, greaterThan(0));
      expect(table.node(1, flags: 3), same(fastA));
    });
  });

  group('TokenScanner', () {
    test('produces identical results for String and ASCII Uint8List', () {
      const sample = '  let Foo = 0xFF; /* open\n';
      final bytes = ascii.encode(sample);
      const lexer = _DemoBlockLexer();

      final sStr = TokenScanner(sample)..resetRange(sample, 0, sample.length);
      final endStr = lexer.lexLine(sStr, StateId.root);

      final sBytes = TokenScanner('')..resetAsciiBytes(bytes, 0, bytes.length);
      final endBytes = lexer.lexLine(sBytes, StateId.root);

      expect(endBytes, endStr);
      expect(sBytes.linesSliced, 0);
      expect(sStr.linesSliced, 0);
      expect(sBytes.packed.toTokens(sample), sStr.packed.toTokens(sample));
    });

    test('scanWord computes exact/folded hashes and case flags', () {
      final table = WordTable.combine([
        (['select'], 1),
      ], caseless: true);
      final s = TokenScanner('Select _Bar');
      final e1 = s.scanWord();
      expect(e1, 6);
      expect(s.wordFlags & wordAllLower, 0);
      expect(s.wordFlags & wordStartsUpper, wordStartsUpper);
      expect(s.wordFlags & wordHasLower, wordHasLower);
      expect(s.lookupLastWord(table, 0, e1), 1);

      s.advance(7);
      final e2 = s.scanWord();
      expect(e2, 11);
      expect(s.wordFlags & wordStartsUpper, wordStartsUpper);
      expect(s.wordFlags & wordHasLower, wordHasLower);
    });

    test('long bracket matcher avoids string allocation', () {
      final s = TokenScanner('abc ]==] def');
      expect(s.indexOfClosingBracket(0, 2), 4);
      expect(s.indexOfClosingBracket(0, 1), -1);
      expect(s.hasClosingBracketRun(4, 2), isTrue);
      expect(s.hasClosingBracketRun(4, 3), isFalse);
    });

    test('skipTokens advances pos without writing words', () {
      final s = TokenScanner('let x /* c */')..skipTokens = true;
      final end = const _DemoBlockLexer().skipLine(s, StateId.root);
      expect(end.isRoot, isTrue);
      expect(s.packedCount, 0);
    });
  });

  group('LanguageRegistry', () {
    test('supports fork, prefix, extension, scanner range, and shebang', () {
      const custom = Language(
        name: 'demo',
        aliases: ['dm'],
        extensions: ['d.demo', 'demo'],
        fileNames: ['demofile'],
        filePrefixes: ['demo.'],
        interpreters: ['demo'],
        lexer: _DemoBlockLexer(),
      );
      final reg = LanguageRegistry.standard.fork()..register(custom);
      expect(reg.byName('DM'), same(custom));
      expect(reg.byNameRange('```Demo```', 3, 7), same(custom));
      final s = TokenScanner('```DM')
        ..resetAsciiBytes(ascii.encode('```DM'), 0, 5);
      expect(reg.byScannerRange(s, 3, 5), same(custom));
      expect(reg.byFile('/tmp/Demofile'), same(custom));
      expect(reg.byFile('/tmp/demo.dev'), same(custom));
      expect(reg.byFile('/tmp/a.d.demo'), same(custom));
      expect(reg.byShebang('#!/usr/bin/env -S demo3.11 -u'), same(custom));
      expect(reg.forFile('noext', firstLine: '#!/bin/demo2'), same(custom));
    });
  });
}
