import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// A point inside the glyph of the code unit at [column] of [line], [across]
/// of its width from its left edge.
Offset at(
  WidgetTester tester,
  String line,
  int column, {
  double across = 0.5,
  int units = 1,
}) {
  final target = paragraph(tester, line);
  final box = target
      .getBoxesForSelection(
        TextSelection(baseOffset: column, extentOffset: column + units),
      )
      .first
      .toRect();
  return target.localToGlobal(
    Offset(box.left + box.width * across, box.center.dy),
  );
}

GlazeToken token(int line, int start, TokenKind kind, String text) =>
    GlazeToken(
      line: line,
      start: start,
      end: start + text.length,
      kind: kind,
      text: text,
    );

void main() {
  const code = "final total = sum('abc');\n\nvar other = 1;";
  const first = "final total = sum('abc');";

  testWidgets('a selectable view reports the token and its columns', (
    tester,
  ) async {
    final taps = <GlazeToken>[];
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: code,
          language: dartLanguage,
          onTokenTap: taps.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(at(tester, first, 15));
    await tester.pump(const Duration(seconds: 1));
    await tester.tapAt(at(tester, first, 8));
    await tester.pump(const Duration(seconds: 1));
    await tester.tapAt(at(tester, 'var other = 1;', 12));

    expect(taps, [
      token(0, 14, TokenKind.function, 'sum'),
      token(0, 6, TokenKind.plain, 'total'),
      token(2, 12, TokenKind.number, '1'),
    ]);
  });

  testWidgets('both halves of the outer glyphs belong to their token', (
    tester,
  ) async {
    final taps = <GlazeToken>[];
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: code,
          language: dartLanguage,
          selectable: false,
          onTokenTap: taps.add,
        ),
      ),
    );

    for (final (column, across) in [(0, 0.1), (4, 0.9), (14, 0.1), (16, 0.9)]) {
      await tester.tapAt(at(tester, first, column, across: across));
    }

    expect(taps.map((t) => t.text), ['final', 'final', 'sum', 'sum']);
  });

  testWidgets('nothing beside the text is reported', (tester) async {
    final taps = <GlazeToken>[];
    final lines = <int>[];
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: code,
          language: dartLanguage,
          onTokenTap: taps.add,
          onLineTap: lines.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final view = tester.getRect(find.byType(GlazeCodeView));
    final y = at(tester, first, 0).dy;
    final height = paragraph(tester, first).size.height;
    final end = at(tester, first, first.length - 1, across: 1);

    for (final point in [
      end + const Offset(2, 0),
      Offset(view.right - 3, y),
      // The empty line, and below the last one.
      Offset(view.left + 80, y + height),
      Offset(view.left + 80, view.bottom - 20),
      // Between two tokens.
      at(tester, first, 5),
    ]) {
      await tester.tapAt(point);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(taps, isEmpty);
    expect(lines, isEmpty);

    await tester.tapAt(Offset(view.left + 10, y));
    expect(taps, isEmpty);
    expect(lines, [0]);
  });

  testWidgets('a wrapped line', (tester) async {
    final line = '${'aaaa ' * 20}return';
    final taps = <GlazeToken>[];
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: line,
          language: dartLanguage,
          softWrap: true,
          onTokenTap: taps.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(at(tester, line, 100).dy, greaterThan(at(tester, line, 0).dy));

    await tester.tapAt(at(tester, line, 101));

    expect(taps, [token(0, 100, TokenKind.keyword, 'return')]);

    // To the right of where the first visual line breaks.
    var wrap = 0;
    while (at(tester, line, wrap).dy == at(tester, line, 0).dy) {
      wrap += 5;
    }
    taps.clear();
    await tester.pump(const Duration(seconds: 1));
    final rowEnd = at(tester, line, wrap - 2, across: 1);
    await tester.tapAt(
      Offset(tester.getRect(find.byType(GlazeCodeView)).right - 1, rowEnd.dy),
    );
    expect(taps, isEmpty);
  });

  testWidgets('a view scrolled sideways', (tester) async {
    final line = '${'a + ' * 40}sum(1);';
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    final taps = <GlazeToken>[];
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: line,
          language: dartLanguage,
          controller: controller,
          onTokenTap: taps.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller.horizontalController.jumpTo(
      controller.horizontalController.position.maxScrollExtent,
    );
    await tester.pumpAndSettle();

    await tester.tapAt(at(tester, line, 161));

    expect(taps, [token(0, 160, TokenKind.function, 'sum')]);
  });

  testWidgets('tabs and surrogate pairs', (tester) async {
    const line = "\t\tx = '😀' + y;";
    final taps = <GlazeToken>[];
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: line,
          language: dartLanguage,
          selectable: false,
          onTokenTap: taps.add,
        ),
      ),
    );

    await tester.tapAt(at(tester, line, 2));
    for (final across in [0.1, 0.9]) {
      await tester.tapAt(
        at(tester, line, line.indexOf('😀'), units: 2, across: across),
      );
    }
    await tester.tapAt(at(tester, line, line.indexOf('y')));
    await tester.tapAt(at(tester, line, 0));

    expect(taps.map((t) => t.text), ['x', "'😀'", "'😀'", 'y']);
    expect(taps[1].end - taps[1].start, 4);
  });

  testWidgets('a highlighted snapshot, a highlighter, and a sliver', (
    tester,
  ) async {
    final highlighter = Highlighter(
      dartLanguage,
      SourceDocument.fromString(code),
    );
    addTearDown(highlighter.dispose);
    final taps = <GlazeToken>[];
    for (final view in [
      GlazeCodeView.highlighted(
        dartLanguage.highlight(code),
        onTokenTap: taps.add,
      ),
      GlazeCodeView.highlighter(highlighter, onTokenTap: taps.add),
      CustomScrollView(
        slivers: [
          SliverGlazeCode(
            code: code,
            language: dartLanguage,
            onTokenTap: taps.add,
          ),
        ],
      ),
    ]) {
      await tester.pumpWidget(app(view));
      await tester.pumpAndSettle();
      await tester.tapAt(at(tester, first, 19));
      await tester.pump(const Duration(seconds: 1));
    }

    expect(taps, List.filled(3, token(0, 18, TokenKind.string, "'abc'")));
  });

  testWidgets('a streaming view', (tester) async {
    final stream = GlazeStreamController(language: dartLanguage);
    addTearDown(stream.dispose);
    final taps = <GlazeToken>[];
    await tester.pumpWidget(
      app(GlazeCodeView.stream(stream, onTokenTap: taps.add)),
    );
    stream.append('var a = 1;\nreturn');
    await tester.pumpAndSettle();

    await tester.tapAt(at(tester, 'return', 2));

    expect(taps, [token(1, 0, TokenKind.keyword, 'return')]);
  });

  testWidgets('a code block', (tester) async {
    final taps = <GlazeToken>[];
    final lines = <int>[];
    await tester.pumpWidget(
      app(
        GlazeCodeBlock(
          code: code,
          language: dartLanguage,
          showLineNumbers: true,
          onTokenTap: taps.add,
          onLineTap: lines.add,
        ),
      ),
    );

    await tester.tapAt(at(tester, first, 19));
    await tester.tapAt(
      at(tester, first, first.length - 1, across: 1) + const Offset(2, 0),
    );
    expect(taps, [token(0, 18, TokenKind.string, "'abc'")]);
    expect(lines, isEmpty);

    final gutter = tester.getRect(find.byType(GlazeGutter).first);
    await tester.tapAt(gutter.center);
    expect(lines, [0]);
    expect(taps, hasLength(1));
  });

  testWidgets('a code block scrolled sideways', (tester) async {
    final line = '${'a + ' * 40}sum(1);';
    final taps = <GlazeToken>[];
    await tester.pumpWidget(
      app(
        GlazeCodeBlock(
          code: line,
          language: dartLanguage,
          onTokenTap: taps.add,
        ),
      ),
    );
    await tester.dragFrom(at(tester, line, 10), const Offset(-5000, 0));
    await tester.pumpAndSettle();
    expect(taps, isEmpty);

    await tester.tapAt(at(tester, line, 161));

    expect(taps, [token(0, 160, TokenKind.function, 'sum')]);
  });

  testWidgets('a streaming block follows its callback and its text', (
    tester,
  ) async {
    final stream = GlazeStreamController(language: dartLanguage);
    addTearDown(stream.dispose);
    final old = <GlazeToken>[];
    final taps = <GlazeToken>[];
    Future<void> pump(ValueChanged<GlazeToken>? onTokenTap) =>
        tester.pumpWidget(
          app(
            GlazeCodeBlock(streamController: stream, onTokenTap: onTokenTap),
          ),
        );
    Text row() => tester.widget<Text>(find.byType(Text).at(1));

    await pump(null);
    stream.append('var a = 1;\n');
    await tester.pump();
    final plain = row();

    // The callback arrives after the rows were cached.
    await pump(old.add);
    await tester.tapAt(at(tester, 'var a = 1;', 1));
    expect(old.single.text, 'var');
    final cached = row();
    expect(cached, isNot(same(plain)));

    // Another closure keeps the rows and is the one called.
    await pump(taps.add);
    expect(row(), same(cached));
    stream.append('return');
    await tester.pump();
    await tester.tapAt(at(tester, 'return', 2));
    await tester.tapAt(at(tester, 'var a = 1;', 8));
    expect(taps.map((t) => (t.line, t.text)), [(1, 'return'), (0, '1')]);
    expect(old, hasLength(1));

    await pump(null);
    await tester.tapAt(at(tester, 'return', 2));
    expect(taps, hasLength(2));
  });

  testWidgets(
    'a drag selects and calls nothing, and a tap clears the selection',
    (tester) async {
      final selection = GlazeSelectionController(
        lineCount: 0,
        lineTextOf: (_) => '',
      );
      addTearDown(selection.dispose);
      final taps = <GlazeToken>[];
      await tester.pumpWidget(
        app(
          GlazeCodeView(
            code: code,
            language: dartLanguage,
            selectionController: selection,
            onTokenTap: taps.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(
        at(tester, first, 0, across: 0.1),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveTo(at(tester, first, 8));
      await tester.pump();
      await gesture.moveTo(at(tester, first, 15, across: 0.9));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(selection.selectedText, 'final total = su');
      expect(taps, isEmpty);

      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(
        at(tester, first, 15),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(selection.selectedText, isEmpty);
      expect(taps.single.text, 'sum');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('a mouse may move on the character it pressed', (tester) async {
    const line = "sum('😀');";
    final taps = <GlazeToken>[];
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: line,
          language: dartLanguage,
          selectable: false,
          onTokenTap: taps.add,
        ),
      ),
    );
    Future<void> press(List<Offset> path) async {
      final gesture = await tester.startGesture(
        path.first,
        kind: PointerDeviceKind.mouse,
      );
      for (final point in path.skip(1)) {
        await gesture.moveTo(point);
      }
      await gesture.up();
    }

    final inside = at(tester, line, 0, across: 0.3);
    await press([inside, inside + const Offset(3, 0)]);
    expect(taps.map((t) => t.text), ['sum']);

    // Across the middle of a pair, where the caret changes sides.
    await press([
      at(tester, line, 5, units: 2, across: 0.4),
      at(tester, line, 5, units: 2, across: 0.6),
    ]);
    expect(taps.map((t) => t.text), ['sum', "'😀'"]);

    taps.clear();
    final next = at(tester, line, 1);
    await press([inside, next]);
    await press([inside, next, inside]);
    expect(taps, isEmpty);
  });

  testWidgets(
    'a double click selects the word',
    (tester) async {
      final selection = GlazeSelectionController(
        lineCount: 0,
        lineTextOf: (_) => '',
      );
      addTearDown(selection.dispose);
      final taps = <GlazeToken>[];
      await tester.pumpWidget(
        app(
          GlazeCodeView(
            code: code,
            language: dartLanguage,
            selectionController: selection,
            onTokenTap: taps.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final word = at(tester, first, 8);
      await tester.tapAt(word, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(word, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();

      expect(selection.selectedText, 'total');
      expect(taps.map((t) => t.text), ['total', 'total']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'a long press selects and calls nothing',
    (tester) async {
      final selection = GlazeSelectionController(
        lineCount: 0,
        lineTextOf: (_) => '',
      );
      addTearDown(selection.dispose);
      final taps = <GlazeToken>[];
      await tester.pumpWidget(
        app(
          GlazeCodeView(
            code: code,
            language: dartLanguage,
            selectionController: selection,
            onTokenTap: taps.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.longPressAt(at(tester, first, 8));
      await tester.pumpAndSettle();

      expect(selection.selectedText, 'total');
      expect(taps, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('outer detectors and scroll views keep working', (tester) async {
    final taps = <GlazeToken>[];
    var outer = 0;
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      app(
        ListView(
          controller: scroll,
          children: [
            GestureDetector(
              onTap: () => outer++,
              child: GlazeCodeBlock(code: code, onTokenTap: taps.add),
            ),
            const SizedBox(height: 600),
          ],
        ),
      ),
    );

    await tester.tapAt(at(tester, first, 0));
    expect((taps.length, outer), (1, 1));

    await tester.dragFrom(at(tester, first, 0), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect((taps.length, outer), (1, 1));
    expect(scroll.offset, greaterThan(0));
  });

  testWidgets('a small device touch slop ends the tap', (tester) async {
    final taps = <GlazeToken>[];
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            gestureSettings: DeviceGestureSettings(touchSlop: 4),
          ),
          child: Material(
            child: GlazeCodeBlock(code: code, onTokenTap: taps.add),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(at(tester, first, 1));
    await gesture.moveBy(const Offset(6, 0));
    await gesture.moveBy(const Offset(-6, 0));
    await gesture.up();

    expect(taps, isEmpty);
  });

  testWidgets('a callback adds no span and no recognizer', (tester) async {
    for (final view in [
      (ValueChanged<GlazeToken>? tap) => GlazeCodeView(
        code: code,
        language: dartLanguage,
        onTokenTap: tap,
      ),
      (ValueChanged<GlazeToken>? tap) => GlazeCodeBlock(
        code: code,
        language: dartLanguage,
        onTokenTap: tap,
      ),
    ]) {
      List<InlineSpan> spans() => [
        for (final text in tester.widgetList<RichText>(find.byType(RichText)))
          text.text,
      ];
      List<Type> types() => [
        for (final widget in tester.allWidgets) widget.runtimeType,
      ];

      await tester.pumpWidget(app(view(null)));
      await tester.pumpAndSettle();
      final without = spans();
      final widgets = types();
      expect(
        widgets.map((type) => '$type'),
        isNot(contains('GlazeTokenTapTarget')),
      );

      await tester.pumpWidget(app(view((_) {})));
      await tester.pumpAndSettle();
      expect(spans(), without);
      expect(types().length, greaterThan(widgets.length));
      for (final span in spans()) {
        span.visitChildren((child) {
          expect((child as TextSpan).recognizer, isNull);
          return true;
        });
      }
      await tester.pumpWidget(const SizedBox());
    }
  });
}
