/// Regression tests for scanner bounds, state collection, and registry
/// ownership.
library;

import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:test/test.dart';

final class _MarkLexer extends Lexer {
  const _MarkLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => StateId.root;
}

Language _language(
  String name, {
  List<String> aliases = const [],
  List<String> extensions = const [],
}) => Language(
  name: name,
  lexer: const _MarkLexer(),
  aliases: aliases,
  extensions: extensions,
);

void main() {
  group('TokenScanner', () {
    test('indexFrom finds nothing past the end of the line', () {
      const source = 'ab /* cd\nef */ gh --> i';
      final s = TokenScanner('')..resetRange(source, 0, 8);
      expect(s.indexFrom('/*', 0), 3);
      expect(s.indexFrom('/*', 4), -1);
      expect(s.indexFrom('*/', 0), -1);
      expect(s.indexFrom('-->', 0), -1);
      s.resetRange(source, 9, source.length);
      expect(s.indexFrom('*/', 0), 3);
      expect(s.indexFrom('-->', 0), 9);
      expect(s.indexFrom('--> i', 0), 9);
      expect(s.indexFrom('--> ij', 0), -1);
      expect(s.indexFrom('i', 0), 13);
    });

    test('a search that misses costs the line, not the source', () {
      // Quadratic scanning took 5 to 20 seconds for each of these sources.
      for (final language in languages) {
        for (final opener in ['', '/*', '<!--', '"""']) {
          final source = '$opener\n${'foo bar 12\n' * 8000}';
          final watch = Stopwatch()..start();
          language.highlight(source);
          Highlighter.fromString(language, source).catchUp(1 << 30);
          expect(
            watch.elapsed,
            lessThan(const Duration(seconds: 4)),
            reason: '${language.name} after "$opener"',
          );
        }
      }
    });

    test('trim releases an oversized token buffer', () {
      final s = TokenScanner('')..reset('ab' * 6000);
      for (var i = 0; i < 12000; i++) {
        s.emitLength(i.isEven ? TokenKind.keyword : TokenKind.string, 1);
      }
      expect(s.packed.arena.length, greaterThan(4096));
      s.trim();
      expect(s.isInBoundArena, isFalse);
      expect(s.packed.arena.length, lessThan(4096));
    });

    test('characterEnd pairs a high surrogate only with a low one', () {
      expect(TokenScanner('🚀x').characterEnd(0), 2);
      expect(TokenScanner('\uD83D"x"').characterEnd(0), 1);
      expect(TokenScanner('\uD83D').characterEnd(0), 1);
    });
  });

  test('StateTable waits for growth after a collection that kept much', () {
    final states = StateTable();
    final roots = [
      for (var i = 0; i <= StateTable.collectAt; i++)
        states.state(1, text: '$i').id,
    ];
    expect(states.wantsCollect, isTrue);
    states.collect(roots);
    expect(states.wantsCollect, isFalse);
    expect(states[StateId(roots.last)]!.text, '${StateTable.collectAt}');
  });

  group('LanguageRegistry', () {
    test('registering an alias of a built-in keeps the built-in', () {
      for (final builtIn in languages) {
        for (final alias in builtIn.aliases) {
          final mine = _language(alias);
          final registry = LanguageRegistry.standard.fork()..register(mine);
          expect(registry.byName(alias), same(mine));
          expect(registry.byName(builtIn.name), same(builtIn));
          expect(registry.at(registry.idOf(builtIn)), same(builtIn));
          expect(registry.all, hasLength(languages.length + 2));
        }
      }
    });

    test('registering a built-in name again replaces it in place', () {
      final mine = _language('json', extensions: ['json']);
      final registry = LanguageRegistry.standard.fork();
      final id = registry.idOf(jsonLanguage);
      registry.register(mine);
      expect(registry.idOf(mine), id);
      expect(registry.idOf(jsonLanguage), -1);
      expect(registry.byFile('a.json'), same(mine));
      expect(registry.byName('jsonc'), isNull);
    });

    test('names differing only in letter case have one owner', () {
      final mine = _language('Mine', aliases: ['JSON'], extensions: ['YAML']);
      final registry = LanguageRegistry.standard.fork()..register(mine);
      expect(registry.byName('json'), same(mine));
      expect(registry.byName('MINE'), same(mine));
      expect(registry.byFile('a.yaml'), same(mine));
      expect(registry.byFile('a.json'), same(jsonLanguage));
      for (final builtIn in languages) {
        final loud = _language('loud', aliases: [builtIn.name.toUpperCase()]);
        final registry = LanguageRegistry.standard.fork()..register(loud);
        expect(registry.byName(builtIn.name), same(loud));
      }
    });

    test('fork keeps the owner of every key', () {
      final mine = _language('c', extensions: ['c', 'json']);
      final registry = LanguageRegistry.standard.fork()..register(mine);
      expect(registry.byFile('a.json'), same(mine));
      expect(registry.fork().byFile('a.json'), same(mine));
      expect(registry.fork().byName('json'), same(jsonLanguage));
    });
  });
}
