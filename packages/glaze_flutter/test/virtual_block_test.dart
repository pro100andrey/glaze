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
}
