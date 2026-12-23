import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

void main() {
  test('refresh after edits finds what a new search would', () {
    for (var seed = 0; seed < 1500; seed++) {
      final random = Random(seed);
      const parts = ['ab', 'AB', 'a', 'b', '\n', '\n', 'é', 'x', ' '];
      String text(int size) => [
        for (var i = random.nextInt(size); i > 0; i--)
          parts[random.nextInt(parts.length)],
      ].join();
      final document = EditableSourceDocument(text(60));
      final query = ['ab', 'a', 'É'][random.nextInt(3)];
      final limit = [3, 8, 10000][random.nextInt(3)];
      final search = GlazeSearchController(maxMatches: limit);
      if (random.nextBool()) {
        search.attachSource(document);
      } else {
        search.attachHighlighter(Highlighter(dartLanguage, document));
      }
      search.setQuery(query);
      for (var step = 0; step < 6; step++) {
        for (var i = random.nextInt(4); i > 0; i--) {
          final start = random.nextInt(document.length + 1);
          final end = min(document.length, start + random.nextInt(9));
          document.replaceRange(start, end, text(9));
        }
        search.refresh();
        final fresh = GlazeSearchController(maxMatches: limit)
          ..attachSource(document)
          ..setQuery(query);
        expect(search.matches, fresh.matches, reason: 'seed $seed');
        expect(search.isTruncated, fresh.isTruncated, reason: 'seed $seed');
        fresh.dispose();
      }
      search.dispose();
    }
  });

  test('a listener that comes before the search may refresh it', () {
    final document = EditableSourceDocument('a\nfoo\nb');
    final search = GlazeSearchController();
    addTearDown(search.dispose);
    var nested = false;
    document.addEditListener((_) {
      if (nested) {
        nested = false;
        document.insert(0, 'foo\n');
      }
      search.refresh();
    });
    search
      ..attachSource(document)
      ..setQuery('foo');
    List<int> found() => [for (final match in search.matches) match.line];
    document.insert(0, 'new\n');
    expect(found(), [2]);
    document.insert(0, 'new\n');
    expect(found(), [3]);
    nested = true;
    document.insert(0, 'new\n');
    expect(found(), [0, 5]);
    document.insert(0, 'new\n');
    expect(found(), [1, 6]);
  });

  test('a listener that comes before the search may clear or drop it', () {
    for (final drop in [true, false]) {
      final document = EditableSourceDocument('foo');
      final search = GlazeSearchController();
      document.addEditListener((_) => drop ? search.dispose() : search.clear());
      search
        ..attachSource(document)
        ..setQuery('foo');
      document.insert(0, 'foo\n');
      expect(search.matches, drop ? hasLength(1) : isEmpty);
      if (!drop) {
        search
          ..setQuery('foo')
          ..dispose();
      }
    }
  });

  test('the active match keeps its line when lines come before it', () {
    for (final limit in [2, 10]) {
      final document = EditableSourceDocument('a\nfoo\nfoo\nfoo');
      final search = GlazeSearchController(maxMatches: limit)
        ..attachSource(document)
        ..setQuery('foo')
        ..next();
      addTearDown(search.dispose);
      expect(search.activeMatch?.line, 2);
      document.insert(0, 'new\n');
      search.refresh();
      expect(search.activeMatch?.line, 3);
    }
  });

  test('repeating a pending async search waits for its results', () async {
    final search = GlazeSearchController()
      ..attachHighlighted(dartLanguage.highlight('ab\nab'));
    addTearDown(search.dispose);
    final first = search.setQueryAsync('ab', isolateLineThreshold: 1);
    await search.setQueryAsync('ab', isolateLineThreshold: 1);
    expect(search.matches, hasLength(2));
    await first;
  });

  test('a synchronous query overtakes the same pending one', () async {
    final search = GlazeSearchController()
      ..attachHighlighted(dartLanguage.highlight('ab\nab'));
    addTearDown(search.dispose);
    final pending = search.setQueryAsync('ab', isolateLineThreshold: 1);
    search.setQuery('ab');
    expect(search.matches, hasLength(2));
    await pending;
  });

  test(
    'highlighting and search above the thresholds work everywhere',
    () async {
      final highlighted = await GlazeIsolate.highlight(
        dartLanguage,
        'final x = 1;',
        syncThreshold: 1,
      );
      final result = await GlazeIsolate.searchHighlighted(
        highlighted,
        'x',
        syncLineThreshold: 1,
      );
      expect(result.matches, hasLength(1));
      final search = GlazeSearchController()..attachHighlighted(highlighted);
      addTearDown(search.dispose);
      await search.setQueryAsync('x', isolateLineThreshold: 1);
      expect(search.matches, hasLength(1));
    },
  );
}
