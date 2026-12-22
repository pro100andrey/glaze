import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

void main() {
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
