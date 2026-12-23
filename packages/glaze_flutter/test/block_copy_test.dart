import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

const _code = 'alpha\n\nbravo\ncharlie';

/// [children] one under another in a selection area.
Widget _area(List<Widget> children) => app(
  SelectionArea(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  ),
);

/// The point before the code unit [column] of the paragraph [line].
Offset _at(WidgetTester tester, String line, int column) {
  final render = paragraph(tester, line);
  final caret = render.getOffsetForCaret(
    TextPosition(offset: column),
    Rect.zero,
  );
  return render.localToGlobal(caret + Offset(0.5, render.size.height / 2));
}

/// The point before the code unit [column] of the blank row above [line].
Offset _blank(WidgetTester tester, String line, int column) {
  final render = paragraph(tester, line);
  return render.localToGlobal(
    Offset(column * 100.0 + 0.5, -render.size.height / 2),
  );
}

Future<String> _copy(WidgetTester tester, List<String> clipboard) async {
  clipboard.clear();
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
  // Nothing is written where there is nothing to copy.
  return clipboard.isEmpty ? '' : clipboard.single;
}

Future<void> _drag(WidgetTester tester, Offset from, Offset to) async {
  // A second press near the last one is a double click.
  await tester.pump(const Duration(seconds: 1));
  final gesture = await tester.startGesture(
    from,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump();
  await gesture.moveTo(Offset.lerp(from, to, 0.5)!);
  await tester.pump();
  await gesture.moveTo(to);
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

/// `Ctrl+A`, after a click that gives the area the focus.
Future<void> _selectAll(WidgetTester tester, [Finder? area]) async {
  await tester.pump(const Duration(seconds: 1));
  await tester.tapAt(
    tester.getCenter(area ?? find.byType(SelectionArea)),
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump();
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

/// Drags both ways and expects [expected] from each.
Future<void> _expectDrag(
  WidgetTester tester,
  List<String> clipboard,
  Offset from,
  Offset to,
  String expected,
) async {
  await _drag(tester, from, to);
  expect(await _copy(tester, clipboard), expected, reason: 'forward');
  await tester.tapAt(const Offset(1, 1), kind: PointerDeviceKind.mouse);
  await tester.pump();
  await _drag(tester, to, from);
  expect(await _copy(tester, clipboard), expected, reason: 'backward');
}

void main() {
  testWidgets('copies the lines of a selection with their breaks', (
    tester,
  ) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(
      _area([const GlazeCodeBlock(code: _code, language: dartLanguage)]),
    );

    await _expectDrag(
      tester,
      clipboard,
      _at(tester, 'alpha', 2),
      _at(tester, 'charlie', 3),
      'pha\n\nbravo\ncha',
    );
    await _expectDrag(
      tester,
      clipboard,
      _at(tester, 'alpha', 4),
      _at(tester, 'bravo', 2),
      'a\n\nbr',
    );
    // From the end of a line, and to the start of one.
    await _expectDrag(
      tester,
      clipboard,
      _at(tester, 'alpha', 5),
      _at(tester, 'bravo', 2),
      '\n\nbr',
    );
    await _expectDrag(
      tester,
      clipboard,
      _at(tester, 'bravo', 3),
      _at(tester, 'charlie', 0),
      'vo\n',
    );
    // From and to the blank line.
    await _expectDrag(
      tester,
      clipboard,
      _blank(tester, 'bravo', 1),
      _at(tester, 'bravo', 2),
      '\nbr',
    );
    await _expectDrag(
      tester,
      clipboard,
      _at(tester, 'alpha', 3),
      _blank(tester, 'bravo', 1),
      'ha\n',
    );
    // Within one line.
    await _expectDrag(
      tester,
      clipboard,
      _at(tester, 'bravo', 1),
      _at(tester, 'bravo', 4),
      'rav',
    );
  });

  testWidgets('selects everything, the text around the block included', (
    tester,
  ) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(
      _area(const [
        Text('before'),
        GlazeCodeBlock(
          code: _code,
          language: dartLanguage,
          showLineNumbers: true,
        ),
        Text('behind'),
      ]),
    );
    expect(find.text('Copy code'), findsNothing);
    expect(find.text(dartLanguage.name), findsOneWidget);

    await _selectAll(tester);
    expect(await _copy(tester, clipboard), 'before\n$_code\nbehind');
  });

  testWidgets('passes a selection through the block', (tester) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(
      _area(const [
        Text('before'),
        GlazeCodeBlock(code: _code, language: dartLanguage),
        Text('behind'),
      ]),
    );

    await _expectDrag(
      tester,
      clipboard,
      _at(tester, 'before', 3),
      _at(tester, 'behind', 4),
      'ore\n$_code\nbehi',
    );
    await _expectDrag(
      tester,
      clipboard,
      _at(tester, 'before', 3),
      _at(tester, 'bravo', 2),
      'ore\nalpha\n\nbr',
    );
    await _expectDrag(
      tester,
      clipboard,
      _at(tester, 'bravo', 2),
      _at(tester, 'behind', 4),
      'avo\ncharlie\nbehi',
    );
  });

  testWidgets('keeps the blank lines at the ends of the code', (tester) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(
      _area(const [GlazeCodeBlock(code: '\r\nfoo\r\n\r\n')]),
    );

    await _selectAll(tester);
    expect(await _copy(tester, clipboard), '\nfoo\n\n');
  });

  testWidgets('puts one line break between two blocks', (tester) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(
      _area(const [
        GlazeCodeBlock(code: 'one', showHeader: false),
        GlazeCodeBlock(code: 'two'),
        Text('behind'),
      ]),
    );

    await _selectAll(tester);
    expect(await _copy(tester, clipboard), 'one\ntwo\nbehind');
  });

  testWidgets('keeps an empty block on a line of its own', (tester) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(
      _area(const [Text('before'), GlazeCodeBlock(), Text('behind')]),
    );

    await _selectAll(tester);
    expect(await _copy(tester, clipboard), 'before\nbehind');
  });

  testWidgets('copies the tabs of the source', (tester) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(
      _area(const [
        GlazeCodeBlock(code: '\tone\n\n a\tb 😀c', tabSize: 4),
      ]),
    );
    const first = '    one';
    const second = ' a  b 😀c';

    await _selectAll(tester);
    expect(await _copy(tester, clipboard), '\tone\n\n a\tb 😀c');

    await _expectDrag(
      tester,
      clipboard,
      _at(tester, first, 2),
      _at(tester, second, 3),
      '\tone\n\n a\t',
    );
    await _expectDrag(
      tester,
      clipboard,
      _at(tester, first, 4),
      _at(tester, second, 8),
      'one\n\n a\tb 😀',
    );
  });

  testWidgets('follows the keys after a drag', (tester) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(
      _area(const [GlazeCodeBlock(code: 'alpha\nbravo\ncharlie')]),
    );

    await _drag(tester, _at(tester, 'alpha', 2), _at(tester, 'charlie', 3));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(await _copy(tester, clipboard), 'alpha\nbravo\ncha');

    // Back over the last line, where the pointer left an edge. The keys move
    // the edge the drag started with.
    await tester.tapAt(const Offset(1, 1), kind: PointerDeviceKind.mouse);
    await _drag(tester, _at(tester, 'charlie', 1), _at(tester, 'alpha', 2));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(await _copy(tester, clipboard), 'pha\nbra');
  });

  testWidgets('copies nothing after a click', (tester) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(_area(const [GlazeCodeBlock(code: _code)]));

    for (final point in [
      // Left of the line, where its row has nothing to select.
      _at(tester, 'bravo', 0) - const Offset(4, 0),
      _at(tester, 'bravo', 0),
      _at(tester, 'bravo', 5),
      _blank(tester, 'bravo', 0),
    ]) {
      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(point, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(await _copy(tester, clipboard), '');
    }
  });

  testWidgets('is ready for a press once the screen is idle', (
    tester,
  ) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(_area(const [GlazeCodeBlock(code: _code)]));
    await tester.pumpAndSettle();

    // No frame between, which would take in what still waits.
    final gesture = await tester.startGesture(
      _at(tester, 'alpha', 2),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(_at(tester, 'bravo', 3));
    await gesture.up();
    expect(await _copy(tester, clipboard), 'pha\n\nbra');
  });

  testWidgets('selects a word on a double click', (tester) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(_area(const [GlazeCodeBlock(code: _code)]));
    await tester.pumpAndSettle();

    final point = _at(tester, 'bravo', 2);
    for (var i = 0; i < 2; i++) {
      await tester.tapAt(point, kind: PointerDeviceKind.mouse);
      await tester.pump(kDoubleTapMinTime);
    }
    expect(await _copy(tester, clipboard), 'bravo');
  });

  testWidgets('copies the rows shown', (tester) async {
    final clipboard = mockClipboard(tester);
    Widget page(int maxLines) => _area([
      const Text('before'),
      GlazeCodeBlock(code: _code, maxLines: maxLines),
      const Text('behind'),
    ]);

    await tester.pumpWidget(page(2));
    await _selectAll(tester, find.text('before'));
    expect(await _copy(tester, clipboard), 'before\nalpha\n\nbehind');

    await tester.pumpWidget(page(0));
    await tester.pumpAndSettle();
    await _selectAll(tester, find.text('before'));
    expect(await _copy(tester, clipboard), 'beforebehind');
  });

  testWidgets('copies what a shortened stream still has', (tester) async {
    final clipboard = mockClipboard(tester);
    final controller = GlazeStreamController(initialText: _code);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _area([GlazeCodeBlock(streamController: controller)]),
    );
    await tester.pumpAndSettle();
    await _selectAll(tester);

    // Before the rows are rebuilt.
    controller.setText('al');
    expect(await _copy(tester, clipboard), 'al');
    await tester.pumpWidget(_area(const []));
    expect(tester.takeException(), isNull);
  });

  testWidgets('puts the line breaks around a block in a list', (tester) async {
    final clipboard = mockClipboard(tester);
    for (final keepAlives in [true, false]) {
      await tester.pumpWidget(
        app(
          SelectionArea(
            child: ListView(
              key: ValueKey(keepAlives),
              addAutomaticKeepAlives: keepAlives,
              children: const [
                Text('before'),
                GlazeCodeBlock(code: _code),
                Text('behind'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await _expectDrag(
        tester,
        clipboard,
        _at(tester, 'before', 3),
        _at(tester, 'behind', 4),
        'ore\n$_code\nbehi',
      );
      await _selectAll(tester, find.text('before'));
      expect(await _copy(tester, clipboard), 'before\n$_code\nbehind');
    }
  });

  testWidgets('starts at the end of a line with tabs', (tester) async {
    final clipboard = mockClipboard(tester);
    const code = 'a {\n\tb;\n\n\t\tc; // d\n}';
    await tester.pumpWidget(
      _area(const [GlazeCodeBlock(code: code, tabSize: 4)]),
    );

    await _expectDrag(
      tester,
      clipboard,
      _at(tester, 'a {', 3),
      _at(tester, '    b;', 0),
      '\n',
    );
    await _expectDrag(
      tester,
      clipboard,
      _at(tester, '    b;', 6),
      _blank(tester, '        c; // d', 0),
      '\n',
    );
    await _expectDrag(
      tester,
      clipboard,
      _at(tester, '        c; // d', 15),
      _at(tester, '}', 0),
      '\n',
    );
  });

  for (final tabSize in [0, 4]) {
    testWidgets('copies what lies between any two points, tabs: $tabSize', (
      tester,
    ) async {
      final clipboard = mockClipboard(tester);
      const code = 'void main() {\n\tprint("a");\n\n\t\tfinal x = 1;\t// c\n}';
      await tester.pumpWidget(
        _area([GlazeCodeBlock(code: code, tabSize: tabSize)]),
      );
      await tester.pumpAndSettle();
      final lines = code.split('\n');
      final stops = GlazeTabStops(tabSize);
      int offset((int, int) p) =>
          lines.take(p.$1).fold(p.$2, (sum, line) => sum + line.length + 1);
      // A blank row is reached from the row under it.
      Offset point((int, int) p) => lines[p.$1].isEmpty
          ? _blank(tester, stops.drawnText(lines[p.$1 + 1]), 0)
          : _at(
              tester,
              stops.drawnText(lines[p.$1]),
              stops.drawnColumn(lines[p.$1], p.$2),
            );

      final random = math.Random(tabSize);
      (int, int) pick() {
        final line = random.nextInt(lines.length);
        return (line, random.nextInt(lines[line].length + 1));
      }

      for (var i = 0; i < 80; i++) {
        var from = pick();
        // Ends of lines are where the columns go wrong.
        if (i.isEven) {
          from = (from.$1, lines[from.$1].length);
        }
        final to = pick();
        await tester.tapAt(const Offset(1, 1), kind: PointerDeviceKind.mouse);
        await _drag(tester, point(from), point(to));
        final a = offset(from);
        final b = offset(to);
        expect(
          await _copy(tester, clipboard),
          code.substring(math.min(a, b), math.max(a, b)),
          reason: '$from to $to',
        );
      }
    });
  }

  testWidgets('selects one line on a triple click', (tester) async {
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(
      _area(const [
        Text('before'),
        GlazeCodeBlock(code: _code),
        Text('behind'),
      ]),
    );

    final point = _at(tester, 'bravo', 2);
    for (var i = 0; i < 3; i++) {
      await tester.tapAt(point, kind: PointerDeviceKind.mouse);
      await tester.pump(kDoubleTapMinTime);
    }
    expect(await _copy(tester, clipboard), 'bravo');
  });

  testWidgets('copies from a line scrolled sideways', (tester) async {
    final clipboard = mockClipboard(tester);
    final long = 'x' * 80;
    await tester.pumpWidget(_area([GlazeCodeBlock(code: 'short\n$long\nend')]));
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(GlazeCodeBlock),
        matching: find.byType(Scrollable),
      ),
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await tester.pump();

    await _selectAll(tester);
    expect(await _copy(tester, clipboard), 'short\n$long\nend');
  });

  testWidgets('reports the range in the source', (tester) async {
    final notifier = SelectionListenerNotifier();
    addTearDown(notifier.dispose);
    final clipboard = mockClipboard(tester);
    await tester.pumpWidget(
      app(
        SelectionArea(
          child: SelectionListener(
            selectionNotifier: notifier,
            child: const GlazeCodeBlock(code: '\tab\n\ncd', tabSize: 4),
          ),
        ),
      ),
    );

    await _drag(tester, _at(tester, '    ab', 5), _at(tester, 'cd', 1));
    expect(await _copy(tester, clipboard), 'b\n\nc');
    expect(notifier.selection.range!.startOffset, 2);
    expect(notifier.selection.range!.endOffset, 6);

    await tester.tapAt(const Offset(1, 1), kind: PointerDeviceKind.mouse);
    await _drag(tester, _at(tester, 'cd', 1), _at(tester, '    ab', 5));
    expect(notifier.selection.range!.startOffset, 6);
    expect(notifier.selection.range!.endOffset, 2);
  });

  testWidgets('counts the line breaks of the block in its length', (
    tester,
  ) async {
    final notifier = SelectionListenerNotifier();
    addTearDown(notifier.dispose);
    await tester.pumpWidget(
      app(
        SelectionArea(
          child: SelectionListener(
            selectionNotifier: notifier,
            child: const Column(
              children: [
                GlazeCodeBlock(code: 'ab\n\ncd'),
                Text('behind'),
              ],
            ),
          ),
        ),
      ),
    );

    await _selectAll(tester);
    expect(notifier.selection.range!.startOffset, 0);
    expect(notifier.selection.range!.endOffset, 'ab\n\ncdbehind'.length);

    // The block stands before the selection, so its length is all that counts.
    await tester.tapAt(const Offset(1, 1), kind: PointerDeviceKind.mouse);
    await _drag(tester, _at(tester, 'behind', 1), _at(tester, 'behind', 4));
    expect(notifier.selection.range!.startOffset, 'ab\n\ncdb'.length);
    expect(notifier.selection.range!.endOffset, 'ab\n\ncdbehi'.length);
  });

  testWidgets('moves to another selection area', (tester) async {
    final clipboard = mockClipboard(tester);
    final key = GlobalKey();
    final block = GlazeCodeBlock(key: key, code: 'one\ntwo');
    Widget page({required bool first}) => app(
      Column(
        children: [
          SelectionArea(
            key: const ValueKey(1),
            child: Column(children: [const Text('a'), if (first) block]),
          ),
          SelectionArea(
            key: const ValueKey(2),
            child: Column(children: [const Text('b'), if (!first) block]),
          ),
        ],
      ),
    );

    await tester.pumpWidget(page(first: true));
    await tester.pumpAndSettle();
    await tester.pumpWidget(page(first: false));
    await tester.pumpAndSettle();
    await _selectAll(tester, find.text('b'));
    expect(await _copy(tester, clipboard), 'b\none\ntwo');
  });

  testWidgets('keeps a selection while a stream goes on', (tester) async {
    final clipboard = mockClipboard(tester);
    final controller = GlazeStreamController(language: dartLanguage);
    final scroll = ScrollController();
    addTearDown(controller.dispose);
    addTearDown(scroll.dispose);
    controller.append('alpha\n\nbravo\ncharlie');
    await tester.pumpWidget(
      app(
        SelectionArea(
          child: SingleChildScrollView(
            controller: scroll,
            child: Column(
              children: [
                const SizedBox(height: 200),
                GlazeCodeBlock(streamController: controller),
                const SizedBox(height: 400),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await _drag(
      tester,
      _at(tester, 'alpha', 2),
      _at(tester, 'bravo', 3),
    );
    expect(await _copy(tester, clipboard), 'pha\n\nbra');

    // A chat that follows its stream scrolls as lines come.
    scroll.jumpTo(60);
    await tester.pump();
    // The last line grows, and then more come.
    controller.append(' chaplin');
    await tester.pumpAndSettle();
    expect(await _copy(tester, clipboard), 'pha\n\nbra');
    controller.append('\ndelta\necho\nfoxtrot\ngolf');
    await tester.pumpAndSettle();
    expect(await _copy(tester, clipboard), 'pha\n\nbra');

    await _selectAll(tester);
    expect(
      await _copy(tester, clipboard),
      'alpha\n\nbravo\ncharlie chaplin\ndelta\necho\nfoxtrot\ngolf',
    );
  });

  testWidgets('follows a selection area that comes later', (tester) async {
    final clipboard = mockClipboard(tester);
    final controller = GlazeStreamController();
    addTearDown(controller.dispose);
    controller.append('one\n\ntwo\n');
    final key = GlobalKey();
    Widget block() => GlazeCodeBlock(key: key, streamController: controller);

    await tester.pumpWidget(app(block()));
    await tester.pump();
    final block0 = find.byType(GlazeCodeBlock);
    final containers = find.descendant(
      of: block0,
      matching: find.byType(SelectionContainer),
    );
    expect(containers, findsNothing);
    expect(
      tester
          .renderObjectList<RenderParagraph>(find.byType(RichText))
          .where((p) => p.text.toPlainText() == ' '),
      isEmpty,
    );

    await tester.pumpWidget(app(SelectionArea(child: block())));
    await tester.pumpAndSettle();
    await _selectAll(tester);
    expect(await _copy(tester, clipboard), 'one\n\ntwo\n');
  });
}
