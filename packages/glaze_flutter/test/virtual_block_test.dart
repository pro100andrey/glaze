import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

String _generateLines(int count) =>
    List.generate(count, (i) => 'final v$i = $i;').join('\n');

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 500,
        height: 600,
        child: Align(alignment: Alignment.topLeft, child: child),
      ),
    ),
  ),
);

Future<String> _copySelection(
  WidgetTester tester,
  List<String> clipboard,
) async {
  clipboard.clear();
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
  return clipboard.isEmpty ? '' : clipboard.single;
}

void main() {
  testWidgets('virtualizes a 5,000-line bounded code block and copies all', (
    tester,
  ) async {
    final clipboard = mockClipboard(tester);
    final code = _generateLines(5000);

    await tester.pumpWidget(
      _host(
        GlazeCodeBlock(
          code: code,
          language: dartLanguage,
          maxHeight: 240,
          showLineNumbers: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(GlazeCodeBlock)).height, 240.0);
    expect(find.byType(ListView), findsOneWidget);
    expect(find.byType(RichText).evaluate().length, lessThan(60));

    final list = tester.widget<ListView>(find.byType(ListView));
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    scrollable.position.jumpTo(4000 * list.itemExtent!);
    await tester.pumpAndSettle();

    expect(
      find.textContaining('final v4000 = 4000;', findRichText: true),
      findsOneWidget,
    );

    await tester.tap(find.bySemanticsLabel('Copy code'));
    await tester.pump();
    expect(clipboard.single, code);
  });

  testWidgets('select-all copies unmounted lines inside SelectionArea', (
    tester,
  ) async {
    final clipboard = mockClipboard(tester);
    final code = _generateLines(500);

    await tester.pumpWidget(
      _host(
        SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('before'),
              GlazeCodeBlock(
                code: code,
                language: dartLanguage,
                maxHeight: 180,
              ),
              const Text('behind'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ListView), findsOneWidget);
    expect(find.byType(RichText).evaluate().length, lessThan(60));

    await tester.tapAt(
      tester.getCenter(find.text('before')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(await _copySelection(tester, clipboard), 'before\n$code\nbehind');
  });

  testWidgets('streaming switches seamlessly into virtualized mode', (
    tester,
  ) async {
    final controller = GlazeStreamController(
      language: dartLanguage,
      initialText: _generateLines(10),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _host(
        GlazeCodeBlock(
          streamController: controller,
          maxHeight: 240,
          showLineNumbers: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ListView), findsNothing);
    expect(tester.getSize(find.byType(GlazeCodeBlock)).height, lessThan(240));

    controller.append('\n${_generateLines(200)}');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(ListView), findsOneWidget);
    expect(tester.getSize(find.byType(GlazeCodeBlock)).height, 240.0);
    expect(find.byType(RichText).evaluate().length, lessThan(60));
  });

  testWidgets('preserves vertical scroll offset across virtualizeThreshold', (
    tester,
  ) async {
    final controller = GlazeStreamController(
      language: dartLanguage,
      initialText: _generateLines(55),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _host(
        GlazeCodeBlock(
          streamController: controller,
          maxHeight: 200,
          showLineNumbers: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ListView), findsNothing);
    final eagerScroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(GlazeCodeBlock),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Scrollable &&
              axisDirectionToAxis(w.axisDirection) == Axis.vertical,
        ),
      ),
    );
    eagerScroll.position.jumpTo(400);
    await tester.pumpAndSettle();
    expect(eagerScroll.position.pixels, 400.0);

    controller.append('\n${_generateLines(20)}');
    await tester.pumpAndSettle();

    expect(find.byType(ListView), findsOneWidget);
    final virtualScroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    expect(virtualScroll.position.pixels, 400.0);
  });

  testWidgets('virtualized block works inside AlertDialog', (tester) async {
    final code = _generateLines(200);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text('Snippet'),
                  content: GlazeCodeBlock(
                    code: code,
                    language: dartLanguage,
                    maxHeight: 220,
                  ),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(ListView), findsOneWidget);
    expect(
      tester.getSize(find.byType(GlazeCodeBlock)).height,
      lessThanOrEqualTo(220.0),
    );
  });

  testWidgets('touch drag pans virtualized block and code view sideways', (
    tester,
  ) async {
    final wide = List.generate(
      100,
      (i) => 'final longIdentifier$i = "${'x' * 80}";',
    ).join('\n');

    await tester.pumpWidget(
      _host(
        GlazeCodeBlock(code: wide, language: dartLanguage, maxHeight: 220),
      ),
    );
    await tester.pumpAndSettle();

    final blockH = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(GlazeCodeBlock),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Scrollable &&
              axisDirectionToAxis(w.axisDirection) == Axis.horizontal,
        ),
      ),
    );
    expect(blockH.position.pixels, 0.0);
    await tester.drag(
      find.byType(ListView),
      const Offset(-120, 0),
    );
    await tester.pumpAndSettle();
    expect(blockH.position.pixels, greaterThan(50.0));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 300,
            child: GlazeCodeView(code: wide, language: dartLanguage),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final viewH = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(GlazeCodeView),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Scrollable &&
              axisDirectionToAxis(w.axisDirection) == Axis.horizontal,
        ),
      ),
    );
    expect(viewH.position.pixels, 0.0);
    await tester.drag(
      find.byType(GlazeCodeView),
      const Offset(-120, 0),
    );
    await tester.pumpAndSettle();
    expect(viewH.position.pixels, greaterThan(50.0));
  });

  testWidgets('keeps touch drag alive when stream crosses line 64', (
    tester,
  ) async {
    final controller = GlazeStreamController(
      language: dartLanguage,
      initialText: _generateLines(55),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _host(
        GlazeCodeBlock(
          streamController: controller,
          maxHeight: 200,
          showLineNumbers: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(GlazeCodeBlock)),
    );
    await gesture.moveBy(const Offset(0, -120));
    await tester.pump();

    ScrollableState verticalScroll() => tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(GlazeCodeBlock),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Scrollable &&
              axisDirectionToAxis(w.axisDirection) == Axis.vertical,
        ),
      ),
    );
    final beforeCross = verticalScroll().position.pixels;
    expect(beforeCross, greaterThan(50.0));

    // Cross line 64 while finger is still down: drag must keep scrolling.
    controller.append('\n${_generateLines(25)}');
    await tester.pump();
    await gesture.moveBy(const Offset(0, -120));
    await tester.pump();

    final afterCross = verticalScroll().position.pixels;
    expect(afterCross, greaterThan(beforeCross + 50.0));

    // Once released, the block transitions into ListView preserving offset.
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(ListView), findsOneWidget);
    expect(verticalScroll().position.pixels, greaterThan(beforeCross + 50.0));
  });

  testWidgets('does not overflow when maxHeight is smaller than header', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        GlazeCodeBlock(
          code: _generateLines(100),
          language: dartLanguage,
          maxHeight: 12,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(GlazeCodeBlock)).height, 12.0);

    await tester.pumpWidget(
      _host(
        const GlazeCodeBlock(
          code: 'final a = 1;',
          language: dartLanguage,
          maxHeight: 12,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(GlazeCodeBlock)).height, 12.0);
  });

  testWidgets('does not overflow in a body of any height', (tester) async {
    for (final showHeader in [true, false]) {
      for (var height = 1.0; height <= 60; height += 3) {
        await tester.pumpWidget(
          _host(
            GlazeCodeBlock(
              code: _generateLines(100),
              language: dartLanguage,
              maxHeight: height,
              showHeader: showHeader,
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$showHeader $height');
        expect(tester.getSize(find.byType(GlazeCodeBlock)).height, height);
      }
    }
  });

  testWidgets('has room for the scroll strip only under wide lines', (
    tester,
  ) async {
    Future<double> heightOf(int lines, {String end = ''}) async {
      await tester.pumpWidget(
        _host(
          GlazeCodeBlock(
            key: UniqueKey(),
            code: List.filled(lines, 'final a = 1;$end').join('\n'),
            language: dartLanguage,
            maxHeight: 2000,
            virtualizeThreshold: 10,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(ListView),
        lines < 10 ? findsNothing : findsOneWidget,
      );
      return tester.getSize(find.byType(GlazeCodeBlock)).height;
    }

    final row = await heightOf(9) - await heightOf(8);
    expect(await heightOf(10) - await heightOf(9), moreOrLessEquals(row));
    expect(
      await heightOf(10, end: ' // ${'wide ' * 100}') - await heightOf(10),
      10,
    );
  });
}
