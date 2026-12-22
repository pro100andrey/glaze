import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('GlazeIsolate handles sync and isolate String/UTF-8 paths', () async {
    const sample = 'final answer = 42;\n';
    final syncSnap = await GlazeIsolate.highlight(dartLanguage, sample);
    expect(syncSnap.lineCount, 2);

    final isoSnap = await GlazeIsolate.highlight(
      dartLanguage,
      sample,
      syncThreshold: 0,
    );
    expect(isoSnap.runCount, syncSnap.runCount);

    final bytes = utf8.encode(sample);
    final syncUtf8 = await GlazeIsolate.highlightUtf8(dartLanguage, bytes);
    expect(syncUtf8.isAsciiBytesBacked, isTrue);

    final isoUtf8 = await GlazeIsolate.highlightUtf8(
      dartLanguage,
      bytes,
      syncThreshold: 0,
    );
    expect(isoUtf8.isAsciiBytesBacked, isTrue);
    expect(isoUtf8.runCount, syncUtf8.runCount);
  });

  test('GlazeStreamController appends chunks and uses prefix fast path', () {
    final controller = GlazeStreamController(fence: 'dart');
    addTearDown(controller.dispose);

    var notifications = 0;
    controller
      ..addListener(() => notifications++)
      ..setText('final x = ')
      ..setText('final x = 1;\n');
    expect(controller.lineCount, 2);
    controller.append('final y = 2;');
    expect(controller.text, 'final x = 1;\nfinal y = 2;');
    expect(notifications, 3);

    controller.setLanguage(language: pythonLanguage);
    expect(controller.language, pythonLanguage);
    controller.clear();
    expect(controller.text, '');
  });

  test('GlazeSearchController indexes, wraps, and serves overlays', () {
    final search = GlazeSearchController();
    addTearDown(search.dispose);

    final snap = dartLanguage.highlight(
      'final Alpha = 1;\nfinal beta = 2;\nfinal ALPHA = 3;',
    );
    search
      ..attachHighlighted(snap)
      ..setQuery('alpha');
    expect(search.matches.length, 2);
    expect(search.activeIndex, 0);
    expect(search.activeMatch?.line, 0);

    final overlays = GlazeThemes.dark.overlays;
    expect(search.overlaysForLine(1, overlays), isEmpty);
    expect(
      search.overlaysForLine(0, overlays).single.priority,
      GlazeOverlayPriority.activeSearchMatch,
    );
    expect(
      search.overlaysForLine(2, overlays).single.priority,
      GlazeOverlayPriority.searchMatch,
    );

    search.next();
    expect(search.activeMatch?.line, 2);
    search.next();
    expect(search.activeMatch?.line, 0);
    search.previous();
    expect(search.activeMatch?.line, 2);

    search.setQuery('ALPHA', caseSensitive: true);
    expect(search.matches.length, 1);
    expect(search.activeMatch?.line, 2);
  });

  testWidgets(
    'GlazeEditingController reuses cached spans, handles /* and composing',
    (tester) async {
      final controller = GlazeEditingController(
        text: 'final a = 1;\nfinal b = 2;\nfinal c = 3;',
        language: dartLanguage,
        theme: GlazeThemes.oneDark,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TextField(controller: controller, maxLines: null),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final line0Before = controller.cachedLineSpan(0)!;
      final line2Before = controller.cachedLineSpan(2)!;

      // Single-line state-preserving edit on line 1.
      controller.value = const TextEditingValue(
        text: 'final a = 1;\nfinal z = 2;\nfinal c = 3;',
        selection: TextSelection.collapsed(offset: 20),
      );
      await tester.pump();
      expect(identical(controller.cachedLineSpan(0), line0Before), isTrue);
      expect(identical(controller.cachedLineSpan(2), line2Before), isTrue);

      // Opening a multi-line block comment invalidates downstream lines.
      controller.value = const TextEditingValue(
        text: '/* final a = 1;\nfinal z = 2;\nfinal c = 3;',
        selection: TextSelection.collapsed(offset: 2),
      );
      await tester.pump();
      await tester.pump();
      expect(
        controller.cachedLineSpan(2)?.style?.color,
        GlazeThemes.oneDark.tokens.comment?.color,
      );

      // IME composing underline renders without corrupting cached spans.
      final cleanLine0 = controller.cachedLineSpan(0);
      controller.value = const TextEditingValue(
        text: '/* final a = 1;\nfinal z = 2;\nfinal c = 3;',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 3, end: 8),
      );
      await tester.pump();
      expect(identical(controller.cachedLineSpan(0), cleanLine0), isTrue);
    },
  );
}
