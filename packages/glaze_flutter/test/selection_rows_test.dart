import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:glaze_flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

// The head of a part, two lines of code and the empty half of a row.
const _lines = ['@@ head @@', 'one two', '', 'three', '@@ tail @@'];

bool _isText(int line) => line == 1 || line == 3;

GlazeSelectionController _controller({
  List<String> lines = _lines,
  bool Function(int line)? hasTextOf = _isText,
}) {
  final controller = GlazeSelectionController(
    lineCount: lines.length,
    lineTextOf: (line) => lines[line],
    hasTextOf: hasTextOf,
  );
  addTearDown(controller.dispose);
  return controller;
}

Offset _at(WidgetTester tester, String line, int column) {
  final target = paragraph(tester, line);
  return target.localToGlobal(
    Offset(
      target.getOffsetForCaret(TextPosition(offset: column), Rect.zero).dx + 1,
      target.size.height / 2,
    ),
  );
}

Future<void> _drag(WidgetTester tester, Offset from, Offset to) async {
  final gesture = await tester.startGesture(
    from,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveTo(Offset.lerp(from, to, 0.5)!);
  await tester.pump();
  await gesture.moveTo(to);
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _control(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

Widget _view(
  GlazeSelectionController selection, {
  bool Function(int line)? hasTextOf = _isText,
}) => app(
  GlazeCodeView(
    code: _lines.join('\n'),
    selectionController: selection,
    hasTextOf: hasTextOf,
  ),
);

final _linux = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  test('rows without text are left out with their line breaks', () {
    final selection = _controller()..selectAll();

    expect(selection.selectedText, 'one two\nthree\n');
    expect(selection.contentLength, 'one two\nthree\n'.length);
    expect(selection.selectedContentRange!.startOffset, 0);
    expect(
      selection.selectedContentRange!.endOffset,
      'one two\nthree\n'.length,
    );
    expect(selection.rangeForLine(0, 10), isNull);
    expect(selection.rangeForLine(2, 0), isNull);
  });

  test('an edge in a row without text adds nothing', () {
    final selection = _controller()
      ..setSelection((line: 0, column: 4), (line: 4, column: 4));
    expect(selection.selectedText, 'one two\nthree\n');
    expect(selection.selectedContentRange!.startOffset, 0);
    expect(selection.selectedContentRange!.endOffset, 14);

    selection.setSelection((line: 2, column: 0), (line: 3, column: 2));
    expect(selection.selectedText, 'th');
    expect(selection.selectedContentRange!.startOffset, 8);
    expect(selection.selectedContentRange!.endOffset, 10);
  });

  test('a document of rows without text only', () {
    final selection = _controller(hasTextOf: (_) => false);

    expect(selection.contentLength, 0);
    selection.selectAll();
    expect(selection.selectedText, '');
    expect(selection.selectedContentRange!.endOffset, 0);
    selection.takeSelection((line: 1, column: 2), TextGranularity.word);
    expect(selection.hasSelection, isFalse);
    expect(
      selection.movePosition(
        (line: 1, column: 0),
        forward: true,
        by: TextGranularity.character,
      ),
      (line: 2, column: 0),
    );
  });

  test('keys move over rows without text', () {
    final selection = _controller();
    GlazeTextPosition move(int line, int column, {required bool forward}) =>
        selection.movePosition(
          (line: line, column: column),
          forward: forward,
          by: TextGranularity.word,
        );

    expect(move(0, 0, forward: true), (line: 1, column: 0));
    expect(move(3, 0, forward: false), (line: 2, column: 0));
  });

  test('a new source replaces which rows have text', () {
    final selection = _controller()
      ..updateSource(
        lineCount: _lines.length,
        lineTextOf: (line) => _lines[line],
      )
      ..selectAll();

    expect(selection.selectedText, _lines.join('\n'));
  });

  testWidgets('select all and copy leave the rows out', (tester) async {
    final copied = mockClipboard(tester);
    final selection = _controller();
    await tester.pumpWidget(_view(selection));
    await tester.pumpAndSettle();

    await _drag(
      tester,
      _at(tester, 'one two', 0),
      _at(tester, 'one two', 3),
    );
    await _control(tester, LogicalKeyboardKey.keyA);
    await _control(tester, LogicalKeyboardKey.keyC);

    expect(copied, ['one two\nthree\n']);
  }, variant: _linux);

  testWidgets('a drag from a head over an empty half copies the code', (
    tester,
  ) async {
    final copied = mockClipboard(tester);
    final selection = _controller();
    await tester.pumpWidget(_view(selection));
    await tester.pumpAndSettle();

    await _drag(
      tester,
      _at(tester, '@@ head @@', 3),
      _at(tester, 'three', 2),
    );
    await _control(tester, LogicalKeyboardKey.keyC);
    expect(selection.selectionRange!.$1, (line: 0, column: 0));

    // Upwards, ending on the head.
    await _drag(
      tester,
      _at(tester, 'three', 5),
      _at(tester, '@@ head @@', 6),
    );
    await _control(tester, LogicalKeyboardKey.keyC);

    expect(copied, ['one two\nth', 'one two\nthree']);
  }, variant: _linux);

  testWidgets('a drag within rows without text copies nothing', (
    tester,
  ) async {
    final copied = mockClipboard(tester);
    await tester.pumpWidget(_view(_controller(), hasTextOf: (_) => false));
    await tester.pumpAndSettle();

    await _drag(
      tester,
      _at(tester, '@@ head @@', 1),
      _at(tester, '@@ tail @@', 4),
    );
    await _control(tester, LogicalKeyboardKey.keyC);
    await _control(tester, LogicalKeyboardKey.keyA);
    await _control(tester, LogicalKeyboardKey.keyC);

    expect(copied, isEmpty);
  }, variant: _linux);

  testWidgets('a double click on a row without text selects nothing', (
    tester,
  ) async {
    final selection = _controller();
    await tester.pumpWidget(_view(selection));
    await tester.pumpAndSettle();
    selection.setSelection((line: 1, column: 0), (line: 1, column: 3));

    final point = _at(tester, '@@ tail @@', 4);
    await tester.tapAt(point, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(point, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(selection.hasSelection, isFalse);
  }, variant: _linux);

  testWidgets('rows are repainted when those with text change', (
    tester,
  ) async {
    final selection = _controller(hasTextOf: null);
    await tester.pumpWidget(_view(selection, hasTextOf: null));
    await tester.pumpAndSettle();
    selection.selectAll();
    await tester.pump();
    final head = tester.renderObject<RenderGlazeSelectableLine>(
      find.byType(GlazeSelectableLine).first,
    );
    expect(head, paints..rect());

    selection.updateSource(
      lineCount: _lines.length,
      lineTextOf: (line) => _lines[line],
      hasTextOf: _isText,
    );

    expect(head.debugNeedsPaint, isTrue);
    expect(head, isNot(paints..rect()));
  });

  testWidgets('a long press on a row without text is harmless', (
    tester,
  ) async {
    final selection = _controller();
    await tester.pumpWidget(_view(selection));
    await tester.pumpAndSettle();

    await tester.longPressAt(_at(tester, '@@ head @@', 3));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(selection.selectedText, '');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
