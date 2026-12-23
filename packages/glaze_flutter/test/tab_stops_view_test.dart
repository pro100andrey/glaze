import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:glaze_flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// A point on the row of the paragraph whose text is [drawn], [columns] drawn
/// columns from its start.
Offset at(WidgetTester tester, String drawn, double columns) {
  final target = paragraph(tester, drawn);
  Offset caret(int column) => target.getOffsetForCaret(
    TextPosition(offset: column),
    Rect.zero,
  );
  final advance = caret(1).dx - caret(0).dx;
  final whole = columns.floor();
  return target.localToGlobal(
    Offset(
      caret(whole).dx + (columns - whole) * advance,
      target.size.height / 2,
    ),
  );
}

Future<void> drag(WidgetTester tester, Offset from, Offset to) async {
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
  // So that the next press does not count as a second tap.
  await tester.pump(const Duration(seconds: 1));
}

Future<void> control(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

GlazeSelectionController newSelection() {
  final selection = GlazeSelectionController(
    lineCount: 0,
    lineTextOf: (_) => '',
  );
  addTearDown(selection.dispose);
  return selection;
}

final linux = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  // `a`, a tab to column 4, `foo`.
  const code = 'a\tfoo\n\t\tbar';
  const first = 'a   foo';
  const second = '        bar';

  testWidgets('without a tab size the tabs reach the paragraph', (
    tester,
  ) async {
    await tester.pumpWidget(app(const GlazeCodeView(code: code)));
    await tester.pumpAndSettle();

    expect(paragraph(tester, 'a\tfoo'), isNotNull);
    expect(paragraph(tester, '\t\tbar'), isNotNull);
  });

  testWidgets('a drag takes the nearer side of a tab', (tester) async {
    final selection = newSelection();
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: code,
          tabSize: 4,
          selectionController: selection,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The tab of the first line is drawn from column 1 to column 4.
    await drag(tester, at(tester, first, 2.2), at(tester, second, 9));
    expect(selection.selectionRange, (
      (line: 0, column: 1),
      (line: 1, column: 3),
    ));
    await drag(tester, at(tester, first, 2.8), at(tester, second, 9));
    expect(selection.selectionRange, (
      (line: 0, column: 2),
      (line: 1, column: 3),
    ));
    // The second tab of the second line is drawn from column 4 to column 8.
    await drag(tester, at(tester, first, 0), at(tester, second, 5.6));
    expect(selection.selectionRange!.$2, (line: 1, column: 1));
    await drag(tester, at(tester, first, 0), at(tester, second, 6.4));
    expect(selection.selectionRange!.$2, (line: 1, column: 2));
  }, variant: linux);

  testWidgets('what is copied has its tabs', (tester) async {
    final copied = mockClipboard(tester);
    await tester.pumpWidget(app(const GlazeCodeView(code: code, tabSize: 4)));
    await tester.pumpAndSettle();

    await drag(tester, at(tester, first, 0), at(tester, second, 11));
    await control(tester, LogicalKeyboardKey.keyC);

    expect(copied, [code]);
  }, variant: linux);

  testWidgets('select all ends at the source length of a last line with tabs', (
    tester,
  ) async {
    final copied = mockClipboard(tester);
    final selection = newSelection();
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: code,
          tabSize: 4,
          selectionController: selection,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await drag(tester, at(tester, first, 0), at(tester, first, 1));
    await control(tester, LogicalKeyboardKey.keyA);
    await control(tester, LogicalKeyboardKey.keyC);

    expect(selection.selectionRange!.$2, (line: 1, column: 5));
    expect(copied, [code]);
    final range = selection.selectedContentRange!;
    expect(range.endOffset - range.startOffset, code.length);
  }, variant: linux);

  testWidgets('a double click inside a tab selects the blank it is', (
    tester,
  ) async {
    final selection = newSelection();
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: code,
          tabSize: 4,
          selectionController: selection,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Right of the middle of the tab, nearer to the word after it.
    final point = at(tester, first, 3.4);
    await tester.tapAt(point, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(point, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();

    expect(selection.selectedText, '\t');
  }, variant: linux);

  testWidgets('the selection is painted over the drawn columns', (
    tester,
  ) async {
    final selection = newSelection();
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: code,
          tabSize: 4,
          selectionController: selection,
        ),
      ),
    );
    await tester.pumpAndSettle();
    selection.setSelection((line: 0, column: 2), (line: 1, column: 1));
    await tester.pump();

    final text = paragraph(tester, first);
    final row = tester.renderObject<RenderGlazeSelectableLine>(
      find.byType(GlazeSelectableLine).first,
    );
    double x(int drawn) =>
        text.getOffsetForCaret(TextPosition(offset: drawn), Rect.zero).dx;
    final box = text
        .getBoxesForSelection(
          const TextSelection(baseOffset: 4, extentOffset: 7),
        )
        .single
        .toRect();
    expect(
      row,
      paints
        ..rect(rect: box)
        // The mark of the selected line break.
        ..rect(rect: Rect.fromLTWH(x(7), 0, 6, row.size.height)),
    );
    final second_ = tester.renderObject<RenderGlazeSelectableLine>(
      find.byType(GlazeSelectableLine).at(1),
    );
    expect(
      second_,
      paints..rect(
        rect: paragraph(tester, second)
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 4),
            )
            .single
            .toRect(),
      ),
    );
  });

  testWidgets('a tapped token is in columns of the source', (tester) async {
    final taps = <GlazeToken>[];
    const source = "\t\tfoo(1); 'x\ty';";
    const drawn = "        foo(1); 'x  y';";
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: source,
          language: dartLanguage,
          tabSize: 4,
          onTokenTap: taps.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tap(double column) async {
      await tester.tapAt(at(tester, drawn, column));
      await tester.pump(const Duration(seconds: 1));
    }

    await tap(8.5);
    await tap(12.5);
    // The indent is no token; a tab inside a string is part of it.
    await tap(5.5);
    await tap(19.5);

    expect(
      [for (final token in taps) (token.text, token.start, token.end)],
      [('foo', 2, 5), ('1', 6, 7), ("'x\ty'", 10, 15)],
    );
  });

  testWidgets('a mouse may move over one tab and still tap', (tester) async {
    final taps = <GlazeToken>[];
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: "'\tx'",
          language: dartLanguage,
          tabSize: 4,
          onTokenTap: taps.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(
      at(tester, "'   x'", 1.5),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(at(tester, "'   x'", 3.5));
    await gesture.up();

    expect(taps, hasLength(1));
  });

  testWidgets('a surrogate pair next to tabs keeps its columns', (
    tester,
  ) async {
    final selection = newSelection();
    final taps = <GlazeToken>[];
    const source = '\t😀\tfoo';
    const drawn = '    😀  foo';
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: source,
          tabSize: 4,
          selectionController: selection,
          onTokenTap: taps.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final text = paragraph(tester, drawn);
    Offset inside(int from, int to, double across) {
      final box = text
          .getBoxesForSelection(
            TextSelection(baseOffset: from, extentOffset: to),
          )
          .first
          .toRect();
      return text.localToGlobal(
        Offset(box.left + box.width * across, box.center.dy),
      );
    }

    await tester.tapAt(inside(4, 6, 0.5));
    await tester.pump(const Duration(seconds: 1));
    await tester.tapAt(inside(8, 9, 0.5));
    await tester.pump(const Duration(seconds: 1));
    expect(
      [for (final token in taps) (token.text, token.start)],
      [('😀', 1), ('foo', 4)],
    );

    await drag(tester, inside(4, 6, 0.1), inside(10, 11, 0.9));
    expect(selection.selectedText, '😀\tfoo');
  }, variant: linux);

  testWidgets('a CRLF source selects and copies with tabs', (tester) async {
    final copied = mockClipboard(tester);
    await tester.pumpWidget(
      app(const GlazeCodeView(code: 'a\tb\r\nc\td', tabSize: 4)),
    );
    await tester.pumpAndSettle();

    await drag(tester, at(tester, 'a   b', 0), at(tester, 'c   d', 5));
    await control(tester, LogicalKeyboardKey.keyC);

    expect(copied, ['a\tb\nc\td']);
  }, variant: linux);

  testWidgets('a long line with tabs can be scrolled to and used', (
    tester,
  ) async {
    final selection = newSelection();
    final taps = <GlazeToken>[];
    final view = GlazeCodeViewController();
    addTearDown(view.dispose);
    final source = '${'\t' * 30}needle';
    final drawn = '${' ' * 240}needle';
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: source,
          tabSize: 8,
          controller: view,
          selectionController: selection,
          onTokenTap: taps.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final position = view.horizontalController.position;
    expect(
      position.maxScrollExtent + position.viewportDimension,
      greaterThan(paragraph(tester, drawn).size.width),
    );
    view.horizontalController.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();

    await tester.tapAt(at(tester, drawn, 241.5));
    await tester.pump(const Duration(seconds: 1));
    expect((taps.single.text, taps.single.start), ('needle', 30));

    await drag(tester, at(tester, drawn, 232), at(tester, drawn, 246));
    expect(selection.selectionRange, (
      (line: 0, column: 29),
      (line: 0, column: 36),
    ));
    expect(selection.selectedText, '\tneedle');
  }, variant: linux);

  testWidgets('a search match after tabs is coloured and revealed', (
    tester,
  ) async {
    final search = GlazeSearchController();
    addTearDown(search.dispose);
    final view = GlazeCodeViewController();
    addTearDown(view.dispose);
    final source = '${'\t' * 30}needle';
    final drawn = '${' ' * 240}needle';
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: source,
          tabSize: 8,
          controller: view,
          searchController: search,
        ),
      ),
    );
    await tester.pumpAndSettle();

    search
      ..attachSource(SourceDocument.fromString(source))
      ..setQuery('needle');
    await tester.pumpAndSettle();

    expect(search.activeMatch!.start, 30);
    final box = tester.getRect(find.byType(GlazeCodeView));
    expect(box.contains(at(tester, drawn, 240)), isTrue);
    expect(box.contains(at(tester, drawn, 245.9)), isTrue);
    Color? background;
    paragraph(tester, drawn).text.visitChildren((span) {
      if (span is TextSpan && span.text == 'needle') {
        background = span.style?.backgroundColor;
      }
      return true;
    });
    expect(background, isNotNull);
  });

  testWidgets('brackets after a tab keep their colours', (tester) async {
    await tester.pumpWidget(
      app(
        const GlazeCodeView(
          code: '\tf(a[0]);',
          language: dartLanguage,
          tabSize: 4,
          rainbowBrackets: true,
          theme: GlazeThemes.dark,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final palette = GlazeThemes.dark.rainbowBrackets!.colors;

    expect(colorOf(tester, '    f(a[0]);', '('), palette[0]);
    expect(colorOf(tester, '    f(a[0]);', '['), palette[1]);
  });

  testWidgets('a new tab size redraws and measures again', (tester) async {
    final view = GlazeCodeViewController();
    addTearDown(view.dispose);
    final source = '${'\t' * 40}x';
    Future<double> pump(int tabSize) async {
      await tester.pumpWidget(
        app(
          GlazeCodeView(code: source, tabSize: tabSize, controller: view),
        ),
      );
      await tester.pumpAndSettle();
      return view.horizontalController.position.maxScrollExtent;
    }

    final two = await pump(2);
    final eight = await pump(8);

    expect(paragraph(tester, '${' ' * 320}x'), isNotNull);
    expect(eight, greaterThan(two * 2));
  });

  testWidgets('a long non-ASCII line with tabs is measured as drawn', (
    tester,
  ) async {
    final view = GlazeCodeViewController();
    addTearDown(view.dispose);
    final source = '${'\t' * 30}é';
    await tester.pumpWidget(
      app(GlazeCodeView(code: source, tabSize: 8, controller: view)),
    );
    await tester.pumpAndSettle();

    final position = view.horizontalController.position;
    expect(
      position.maxScrollExtent + position.viewportDimension,
      greaterThan(paragraph(tester, '${' ' * 240}é').size.width),
    );
  });

  testWidgets('an edited line with tabs widens the view', (tester) async {
    final view = GlazeCodeViewController();
    addTearDown(view.dispose);
    final document = EditableSourceDocument('x\ny');
    final highlighter = Highlighter(dartLanguage, document);
    addTearDown(highlighter.dispose);
    Widget build() => app(
      GlazeCodeView.highlighter(highlighter, tabSize: 8, controller: view),
    );
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();

    document.replaceRange(2, 2, '\t' * 30);
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();

    final position = view.horizontalController.position;
    expect(
      position.maxScrollExtent + position.viewportDimension,
      greaterThan(paragraph(tester, '${' ' * 240}y').size.width),
    );
  });

  for (final (name, lines, widest) in [
    ('an ASCII line', ['é' * 90, 'x' * 90, '\t' * 20], ' ' * 160),
    ('a non-ASCII line', ['é' * 90, '${'\t' * 20}é'], '${' ' * 160}é'),
  ]) {
    testWidgets('$name widest only by its tabs sets the range', (tester) async {
      final view = GlazeCodeViewController();
      addTearDown(view.dispose);
      await tester.pumpWidget(
        app(
          GlazeCodeView(
            code: lines.join('\n'),
            tabSize: 8,
            controller: view,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final position = view.horizontalController.position;
      expect(
        position.maxScrollExtent + position.viewportDimension,
        greaterThan(paragraph(tester, widest).size.width),
      );
    });
  }

  testWidgets('a wrapped line with tabs selects on its second line', (
    tester,
  ) async {
    final selection = newSelection();
    final source = '${'word ' * 8}a\tfoo';
    final drawn = '${'word ' * 8}a   foo';
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: source,
          tabSize: 4,
          softWrap: true,
          selectionController: selection,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final text = paragraph(tester, drawn);
    Offset caret(int column) {
      final offset = text.getOffsetForCaret(
        TextPosition(offset: column),
        Rect.zero,
      );
      return text.localToGlobal(offset + const Offset(1, 6));
    }

    expect(caret(44).dy, greaterThan(caret(0).dy));
    await drag(tester, caret(41), caret(47));

    expect(selection.selectedText, '\tfoo');
  }, variant: linux);

  testWidgets('a code block draws and taps tabs, and copies the source', (
    tester,
  ) async {
    final copied = mockClipboard(tester);
    final taps = <GlazeToken>[];
    await tester.pumpWidget(
      app(
        GlazeCodeBlock(
          code: '\tfoo',
          language: dartLanguage,
          tabSize: 4,
          onTokenTap: taps.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tapAt(at(tester, '    foo', 4.5));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.bySemanticsLabel('Copy code'));
    await tester.pump(const Duration(seconds: 2));

    expect((taps.single.text, taps.single.start), ('foo', 1));
    expect(copied, ['\tfoo']);
  });

  testWidgets('a streaming block follows its tab size', (tester) async {
    final stream = GlazeStreamController(language: dartLanguage);
    addTearDown(stream.dispose);
    stream.append('\tfoo');
    final taps = <GlazeToken>[];
    Widget build(int tabSize) => app(
      GlazeCodeBlock(
        streamController: stream,
        tabSize: tabSize,
        onTokenTap: taps.add,
      ),
    );
    await tester.pumpWidget(build(0));
    await tester.pumpAndSettle();
    expect(paragraph(tester, '\tfoo'), isNotNull);

    await tester.pumpWidget(build(4));
    await tester.pumpAndSettle();
    await tester.tapAt(at(tester, '    foo', 4.5));
    await tester.pump(const Duration(seconds: 1));

    expect((taps.single.text, taps.single.start), ('foo', 1));
  });

  testWidgets('a text widget follows its tab size', (tester) async {
    Widget build(int tabSize) => app(GlazeText('a\n\tb', tabSize: tabSize));
    await tester.pumpWidget(build(2));
    expect(paragraph(tester, 'a\n  b'), isNotNull);
    await tester.pumpWidget(build(4));
    expect(paragraph(tester, 'a\n    b'), isNotNull);
  });
}
