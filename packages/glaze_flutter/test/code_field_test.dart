import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:glaze_flutter/src/rendering/glaze_code_field_frame.dart';
import 'package:glaze_flutter/src/widgets/glaze_code_field.dart';
import 'package:material_ui/material_ui.dart';

/// Long enough for the history of a field to take a value.
const _pause = Duration(milliseconds: 600);

Widget _app(
  Widget field, {
  Size size = const Size(600, 300),
  double textScale = 1,
  TextDirection direction = TextDirection.ltr,
  Widget? after,
}) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(
          textDirection: direction,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            textDirection: TextDirection.ltr,
            children: [
              SizedBox(width: size.width, height: size.height, child: field),
              ?after,
            ],
          ),
        ),
      ),
    ),
  ),
);

String _dart(int lines) => [
  for (var i = 0; i < lines; i++) "final value$i = call($i, 'x'); // n",
].join('\n');

extension on WidgetTester {
  EditableTextState get editable => state<EditableTextState>(
    find.descendant(
      of: find.byType(GlazeCodeField),
      matching: find.byType(EditableText),
    ),
  );

  GlazeEditingController get code =>
      editable.widget.controller as GlazeEditingController;

  RenderGlazeCodeFieldFrame get frame =>
      renderObject<RenderGlazeCodeFieldFrame>(
        find.byType(GlazeCodeFieldFrame),
      );

  /// Types [typed] over the selection, unit by unit, as a keyboard does.
  Future<void> type(String typed) async {
    for (var i = 0; i < typed.length; i++) {
      final value = code.value;
      final s = value.selection;
      testTextInput.updateEditingValue(
        TextEditingValue(
          text: value.text.replaceRange(s.start, s.end, typed[i]),
          selection: TextSelection.collapsed(offset: s.start + 1),
        ),
      );
      await pump();
    }
  }

  Future<void> caret(int base, [int? extent]) async {
    code.selection = TextSelection(
      baseOffset: base,
      extentOffset: extent ?? base,
    );
    await pumpAndSettle();
  }

  Future<void> hit(
    LogicalKeyboardKey key, {
    LogicalKeyboardKey? modifier,
    String? character,
  }) async {
    if (modifier != null) {
      await sendKeyDownEvent(modifier);
    }
    await sendKeyEvent(key, character: character);
    if (modifier != null) {
      await sendKeyUpEvent(modifier);
    }
    await pumpAndSettle();
  }

  /// The lines of the text that can be seen, from the render tree.
  (int, int) get visibleLines {
    final render = editable.renderEditable;
    final box = render.localToGlobal(Offset.zero) & render.size;
    int at(double y) => code.document.lineAt(
      render.getPositionForPoint(Offset(box.left + 1, y)).offset,
    );
    return (at(box.top + 1), at(box.bottom - 1));
  }

  /// Whether the spans of [line] in the laid out text have colors of their own.
  bool isColored(int line) {
    final start = code.document.lineStart(line);
    final end = start + code.document.lineLength(line);
    var at = 0;
    final colors = <Color?>{};
    editable.renderEditable.text!.visitChildren((child) {
      final text = (child as TextSpan).text;
      if (text != null) {
        if (at >= start && at < end) {
          colors.add(child.style?.color);
        }
        at += text.length;
      }
      return at < end;
    });
    return colors.length > 1;
  }

  int get spanCount {
    var count = 0;
    editable.renderEditable.text!.visitChildren((_) {
      count++;
      return true;
    });
    return count;
  }

  void expectVisibleColored() {
    final (first, last) = visibleLines;
    for (var line = first; line <= last; line++) {
      if (code.document.lineLength(line) > 0) {
        expect(isColored(line), isTrue, reason: 'line $line of $first..$last');
      }
    }
  }
}

void main() {
  group('editing', () {
    testWidgets('types, completes pairs, indents, undoes and redoes', (
      tester,
    ) async {
      final history = UndoHistoryController();
      addTearDown(history.dispose);
      final changes = <String>[];
      await tester.pumpWidget(
        _app(
          GlazeCodeField(
            language: dartLanguage,
            autofocus: true,
            undoController: history,
            onChanged: changes.add,
          ),
        ),
      );
      await tester.pump(_pause);
      await tester.type('void f() {');
      expect(tester.code.text, 'void f() {}');
      await tester.pump(_pause);
      await tester.type('\n');
      expect(tester.code.text, 'void f() {\n  \n}');
      expect(tester.code.selection.extentOffset, 13);
      expect(changes.last, tester.code.text);
      await tester.pump(_pause);

      history.undo();
      await tester.pump(_pause);
      expect(tester.code.text, 'void f() {}');
      history.redo();
      await tester.pump(_pause);
      expect(tester.code.text, 'void f() {\n  \n}');
    });

    testWidgets('gives the field the text settings of code', (tester) async {
      await tester.pumpWidget(
        _app(const GlazeCodeField(), direction: TextDirection.rtl),
      );
      final text = tester.editable.widget;
      expect(text.autocorrect, isFalse);
      expect(text.enableSuggestions, isFalse);
      expect(text.smartDashesType, SmartDashesType.disabled);
      expect(text.smartQuotesType, SmartQuotesType.disabled);
      expect(text.textCapitalization, TextCapitalization.none);
      expect(text.keyboardType, TextInputType.multiline);
      expect(text.textDirection, TextDirection.ltr);
      expect(text.spellCheckConfiguration?.spellCheckEnabled, isFalse);
      expect(text.strutStyle.forceStrutHeight, isTrue);
      expect(
        tester.editable.renderEditable.localToGlobal(Offset.zero).dx,
        tester.frame.gutterWidth + 8,
      );
    });

    testWidgets('runs formatters of the caller before the typing formatter', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          GlazeCodeField(
            language: dartLanguage,
            autofocus: true,
            inputFormatters: [
              TextInputFormatter.withFunction(
                (old, next) => next.copyWith(
                  text: next.text.replaceAll('<', '('),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      await tester.type('<');
      expect(tester.code.text, '()');
    });

    testWidgets('selects with the mouse', (tester) async {
      await tester.pumpWidget(
        _app(const GlazeCodeField(initialText: 'alpha beta\ngamma delta')),
      );
      await tester.pumpAndSettle();
      final render = tester.editable.renderEditable;
      Offset at(int offset) => render.localToGlobal(
        render.getLocalRectForCaret(TextPosition(offset: offset)).center,
      );
      final mouse = await tester.startGesture(
        at(6),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(at(16));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      expect(
        tester.code.selection,
        const TextSelection(baseOffset: 6, extentOffset: 16),
      );
    });
  });

  group('keys', () {
    Future<void> pumpField(
      WidgetTester tester,
      String text, {
      Language? language,
      bool readOnly = false,
      Map<ShortcutActivator, Intent>? shortcuts,
    }) async {
      await tester.pumpWidget(
        _app(
          GlazeCodeField(
            initialText: text,
            language: language ?? dartLanguage,
            readOnly: readOnly,
            autofocus: true,
            shortcuts: shortcuts,
          ),
          size: const Size(600, 200),
          after: const SizedBox(width: 200, child: TextField(key: Key('next'))),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(_pause);
    }

    bool nextHasFocus(WidgetTester tester) => tester
        .state<EditableTextState>(
          find.descendant(
            of: find.byKey(const Key('next')),
            matching: find.byType(EditableText),
          ),
        )
        .widget
        .focusNode
        .hasFocus;

    testWidgets('Tab inserts up to the next stop', (tester) async {
      await pumpField(tester, 'a');
      await tester.caret(1);
      await tester.hit(LogicalKeyboardKey.tab);
      expect(tester.code.text, 'a ');
      await tester.hit(LogicalKeyboardKey.tab);
      expect(tester.code.text, 'a   ');
      expect(nextHasFocus(tester), isFalse);
    });

    testWidgets('Tab and Shift+Tab move the selected lines, each in one step '
        'of undo', (tester) async {
      await pumpField(tester, 'a\n\nb');
      await tester.caret(0, 4);
      await tester.hit(LogicalKeyboardKey.tab);
      expect(tester.code.text, '  a\n\n  b');
      await tester.pump(_pause);
      await tester.hit(
        LogicalKeyboardKey.tab,
        modifier: LogicalKeyboardKey.shiftLeft,
      );
      expect(tester.code.text, 'a\n\nb');
      expect(
        tester.code.selection,
        const TextSelection(baseOffset: 0, extentOffset: 4),
      );
      await tester.pump(_pause);
      await tester.hit(
        LogicalKeyboardKey.keyZ,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(tester.code.text, '  a\n\n  b');
    });

    testWidgets('a command is taken back alone', (tester) async {
      final history = UndoHistoryController();
      addTearDown(history.dispose);
      await tester.pumpWidget(
        _app(GlazeCodeField(autofocus: true, undoController: history)),
      );
      await tester.pump(_pause);
      await tester.type('ab');
      await tester.pump(_pause);
      await tester.hit(LogicalKeyboardKey.tab);
      await tester.pump(_pause);
      history.undo();
      await tester.pump(_pause);
      expect(tester.code.text, 'ab');
    });

    testWidgets('a command tells onChanged and passes the formatters of the '
        'caller', (tester) async {
      final changes = <String>[];
      await tester.pumpWidget(
        _app(
          GlazeCodeField(
            initialText: 'ab',
            autofocus: true,
            onChanged: changes.add,
            inputFormatters: [LengthLimitingTextInputFormatter(3)],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.caret(2);
      await tester.hit(LogicalKeyboardKey.tab);
      expect(tester.code.text, 'ab ');
      expect(changes, ['ab ']);
    });

    for (final (name, key) in [
      ('slash', LogicalKeyboardKey.slash),
      ('the keypad', LogicalKeyboardKey.numpadDivide),
      ('Shift+7 of a German layout', LogicalKeyboardKey.digit7),
    ]) {
      testWidgets('Ctrl with $name comments and restores', (tester) async {
        await pumpField(tester, 'a();\nb();');
        await tester.caret(0, 9);
        Future<void> toggle() => tester.hit(
          key,
          modifier: LogicalKeyboardKey.controlLeft,
          character: '/',
        );
        await toggle();
        expect(tester.code.text, '// a();\n// b();');
        await toggle();
        expect(tester.code.text, 'a();\nb();');
      });
    }

    testWidgets('AltGr and / is left alone', (tester) async {
      await pumpField(tester, 'a');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.slash, character: '/');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(tester.code.text, 'a');
    });

    testWidgets(
      'Cmd+/ comments on Apple platforms, and Ctrl+/ does not',
      (tester) async {
        await pumpField(tester, 'a');
        await tester.hit(
          LogicalKeyboardKey.slash,
          modifier: LogicalKeyboardKey.controlLeft,
        );
        expect(tester.code.text, 'a');
        await tester.hit(
          LogicalKeyboardKey.slash,
          modifier: LogicalKeyboardKey.metaLeft,
        );
        expect(tester.code.text, '// a');
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      }),
    );

    testWidgets('CSS is commented as a block', (tester) async {
      await pumpField(tester, 'a {}', language: cssLanguage);
      await tester.hit(
        LogicalKeyboardKey.slash,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(tester.code.text, '/* a {} */');
    });

    testWidgets('a command does not go through the typing formatter', (
      tester,
    ) async {
      // One removed space before the caret looks like a Backspace in the pair
      // that was completed there.
      await pumpField(tester, ' ');
      await tester.caret(1);
      await tester.type('((');
      expect(tester.code.text, ' (())');
      await tester.hit(
        LogicalKeyboardKey.tab,
        modifier: LogicalKeyboardKey.shiftLeft,
      );
      expect(tester.code.text, '(())');
    });

    testWidgets('no command touches text that is being composed', (
      tester,
    ) async {
      await pumpField(tester, '');
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'ni',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        ),
      );
      await tester.pump();
      await tester.hit(LogicalKeyboardKey.tab);
      expect(tester.code.text, 'ni');
    });

    testWidgets('Escape and then Tab leave the field', (tester) async {
      await pumpField(tester, 'a');
      await tester.hit(LogicalKeyboardKey.escape);
      await tester.hit(LogicalKeyboardKey.tab);
      expect(tester.code.text, 'a');
      expect(nextHasFocus(tester), isTrue);
    });

    testWidgets('Escape and then Shift+Tab leave the field backwards', (
      tester,
    ) async {
      await pumpField(tester, 'a');
      await tester.hit(LogicalKeyboardKey.escape);
      await tester.hit(
        LogicalKeyboardKey.tab,
        modifier: LogicalKeyboardKey.shiftLeft,
      );
      expect(tester.code.text, 'a');
      expect(tester.editable.widget.focusNode.hasFocus, isFalse);
    });

    testWidgets('new colors do not take Escape back', (tester) async {
      await pumpField(tester, 'a');
      await tester.hit(LogicalKeyboardKey.escape);
      tester.code.invalidateOverlays();
      await tester.pumpAndSettle();
      await tester.hit(LogicalKeyboardKey.tab);
      expect(tester.code.text, 'a');
    });

    testWidgets('another key takes Escape back', (tester) async {
      await pumpField(tester, 'a');
      await tester.caret(0);
      await tester.hit(LogicalKeyboardKey.escape);
      await tester.hit(LogicalKeyboardKey.arrowRight);
      await tester.hit(LogicalKeyboardKey.tab);
      expect(tester.code.text, 'a ');
    });

    testWidgets('Escape goes on to what is around the field', (tester) async {
      var dismissed = 0;
      await tester.pumpWidget(
        _app(
          Actions(
            actions: {
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) => dismissed++,
              ),
            },
            child: const GlazeCodeField(autofocus: true),
          ),
        ),
      );
      await tester.pump();
      await tester.hit(LogicalKeyboardKey.escape);
      expect(dismissed, 1);
    });

    testWidgets('a read-only field takes no key, and Tab moves on', (
      tester,
    ) async {
      await pumpField(tester, 'a', readOnly: true);
      await tester.caret(0);
      await tester.hit(
        LogicalKeyboardKey.slash,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      await tester.hit(LogicalKeyboardKey.enter);
      await tester.hit(LogicalKeyboardKey.tab);
      expect(tester.code.text, 'a');
      expect(nextHasFocus(tester), isTrue);
    });

    testWidgets('keys can be removed, so that Tab moves on', (tester) async {
      await pumpField(tester, 'a', shortcuts: const {});
      await tester.hit(LogicalKeyboardKey.tab);
      expect(tester.code.text, 'a');
      expect(nextHasFocus(tester), isTrue);
    });

    testWidgets('what a key does can be replaced from above', (tester) async {
      var asked = 0;
      await tester.pumpWidget(
        _app(
          Actions(
            actions: {
              GlazeIndentIntent: CallbackAction<GlazeIndentIntent>(
                onInvoke: (_) => asked++,
              ),
            },
            child: const GlazeCodeField(initialText: 'a', autofocus: true),
          ),
        ),
      );
      await tester.pump();
      await tester.hit(LogicalKeyboardKey.tab);
      expect(asked, 1);
      expect(tester.code.text, 'a');
    });

    testWidgets('a tab as indent is inserted whole', (tester) async {
      await tester.pumpWidget(
        _app(const GlazeCodeField(autofocus: true, indent: '\t')),
      );
      await tester.pump();
      await tester.hit(LogicalKeyboardKey.tab);
      expect(tester.code.text, '\t');
    });
  });

  group('lines', () {
    testWidgets('numbers are beside the first row of a wrapped line', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          GlazeCodeField(initialText: 'a\n${'word ' * 30}\nc \u{1F600} 中\nd'),
          size: const Size(200, 400),
        ),
      );
      await tester.pumpAndSettle();
      final render = tester.editable.renderEditable;
      final row = render.preferredLineHeight;
      final top =
          render.localToGlobal(Offset.zero).dy -
          tester.frame.localToGlobal(Offset.zero).dy;
      final numbers = tester.frame.paintedNumbers;
      expect([for (final n in numbers) n.number], [1, 2, 3, 4]);
      expect(numbers[0].middle, closeTo(top + row / 2, 1.5));
      expect(numbers[1].middle - numbers[0].middle, closeTo(row, 0.5));
      final rows = (numbers[2].middle - numbers[1].middle) / row;
      expect(rows, greaterThanOrEqualTo(3));
      expect(rows, closeTo(rows.roundToDouble(), 0.05));
      // The line of the emoji is as high as the others.
      expect(numbers[3].middle - numbers[2].middle, closeTo(row, 0.5));
    });

    testWidgets('only visible numbers are painted, and scrolling builds '
        'no field', (tester) async {
      await tester.pumpWidget(
        _app(GlazeCodeField(initialText: _dart(500))),
      );
      await tester.pumpAndSettle();
      expect(tester.frame.paintedNumbers.length, lessThan(30));
      final built = tester.widget(find.byType(TextField));
      var told = 0;
      tester.code.addListener(() => told++);
      tester.editable.widget.scrollController!.jumpTo(2000);
      await tester.pumpAndSettle();
      expect(tester.frame.paintedNumbers.first.number, greaterThan(50));
      expect(tester.widget(find.byType(TextField)), same(built));
      expect(told, 0);
    });

    testWidgets('the gutter grows with the number of digits and the text '
        'scale', (tester) async {
      Future<double> width(int lines, double scale) async {
        await tester.pumpWidget(
          _app(
            GlazeCodeField(key: UniqueKey(), initialText: '\n' * (lines - 1)),
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();
        return tester.frame.gutterWidth;
      }

      final two = await width(10, 1);
      final five = await width(10000, 1);
      expect(five, greaterThan(two));
      expect(await width(10000, 2), greaterThan(five));

      final before = await width(99999, 1);
      tester.code.text = '\n' * 100000;
      await tester.pumpAndSettle();
      expect(tester.frame.gutterWidth, greaterThan(before));
    });

    testWidgets('the current line is filled while the field has the focus', (
      tester,
    ) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        _app(
          GlazeCodeField(
            initialText: 'a\nbb\nc',
            focusNode: focus,
            autofocus: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.caret(0);
      final row = tester.editable.renderEditable.preferredLineHeight;
      final first = tester.frame.paintedActiveLine!;
      expect(first.height, closeTo(row, 0.5));
      expect(first.left, 0);
      await tester.hit(LogicalKeyboardKey.arrowDown);
      expect(
        tester.frame.paintedActiveLine!.top,
        closeTo(first.top + row, 0.5),
      );
      focus.unfocus();
      await tester.pumpAndSettle();
      expect(tester.frame.paintedActiveLine, isNull);
    });

    testWidgets('brackets are marked while the field has the focus', (
      tester,
    ) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        _app(
          GlazeCodeField(
            initialText: 'f(x)',
            language: dartLanguage,
            focusNode: focus,
          ),
        ),
      );
      expect(tester.code.matchBrackets, isFalse);
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(tester.code.matchBrackets, isTrue);
      focus.unfocus();
      await tester.pumpAndSettle();
      expect(tester.code.matchBrackets, isFalse);
    });
  });

  group('long texts', () {
    Future<ScrollController> pumpLong(
      WidgetTester tester, {
      int lines = 10000,
      int margin = 50,
    }) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        _app(
          GlazeCodeField(
            initialText: _dart(lines),
            language: dartLanguage,
            scrollController: scroll,
            autofocus: true,
            coloredLinesLimit: 200,
            coloredLinesMargin: margin,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return scroll;
    }

    testWidgets('colors what is seen in the middle, with a bounded number of '
        'spans', (tester) async {
      final scroll = await pumpLong(tester);
      await tester.caret(0);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      tester.expectVisibleColored();
      final atTop = tester.spanCount;
      scroll.jumpTo(scroll.position.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      expect(tester.visibleLines.$1, greaterThan(4000));
      tester.expectVisibleColored();
      expect(tester.isColored(0), isFalse);
      expect(tester.spanCount, lessThan(atTop * 2));
      expect(tester.spanCount, lessThan(3000));
      final range = tester.code.coloredLines!;
      expect(range.last - range.first, lessThan(200));
    });

    testWidgets('moves the range only near its edge', (tester) async {
      final scroll = await pumpLong(tester);
      await tester.caret(0);
      final row = tester.editable.renderEditable.preferredLineHeight;
      scroll.jumpTo(2000 * row);
      await tester.pumpAndSettle();
      var moves = 0;
      var last = tester.code.coloredLines!;
      for (var i = 0; i < 100; i++) {
        scroll.jumpTo((2000 + i) * row);
        await tester.pump();
        await tester.pump();
        tester.expectVisibleColored();
        if (tester.code.coloredLines != last) {
          moves++;
          last = tester.code.coloredLines!;
        }
      }
      expect(moves, inInclusiveRange(1, 6));
    });

    testWidgets('a move costs one more frame', (tester) async {
      final scroll = await pumpLong(tester);
      await tester.caret(0);
      scroll.jumpTo(100000);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump();
      tester.expectVisibleColored();
      final range = tester.code.coloredLines;
      await tester.pumpAndSettle();
      expect(tester.code.coloredLines, range);
    });

    testWidgets('colors after jumps, typing at the edge, Ctrl+End, a paste '
        'and its undo', (tester) async {
      final scroll = await pumpLong(tester, margin: 10);
      await tester.caret(0);
      await tester.pump(_pause);
      tester.expectVisibleColored();

      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.visibleLines.$2, 9999);
      tester.expectVisibleColored();

      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.hit(
        LogicalKeyboardKey.end,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(tester.visibleLines.$2, 9999);
      tester.expectVisibleColored();

      // Past the margin below the last line.
      for (var i = 0; i < 16; i++) {
        await tester.type('\n');
      }
      await tester.pumpAndSettle();
      await tester.type('var z = 1;');
      await tester.pumpAndSettle();
      expect(tester.visibleLines.$2, 10015);
      tester.expectVisibleColored();

      await tester.pump(_pause);
      final before = tester.code.value;
      final paste = _dart(5000);
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: '${before.text}$paste',
          selection: TextSelection.collapsed(
            offset: before.text.length + paste.length,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.visibleLines.$2, greaterThan(14000));
      tester.expectVisibleColored();

      await tester.pump(_pause);
      await tester.hit(
        LogicalKeyboardKey.keyZ,
        modifier: LogicalKeyboardKey.controlLeft,
      );
      expect(tester.code.text, before.text);
      tester.expectVisibleColored();
    });

    testWidgets('a text that becomes short is colored whole', (tester) async {
      await pumpLong(tester);
      expect(tester.code.coloredLines, isNotNull);
      tester.code.text = 'final a = 1;';
      await tester.pumpAndSettle();
      expect(tester.code.coloredLines, isNull);
      tester.code.text = _dart(1000);
      await tester.pumpAndSettle();
      expect(tester.code.coloredLines, isNotNull);
      tester.expectVisibleColored();
    });

    testWidgets('a field grown inside a scroll view colors what the view '
        'shows', (tester) async {
      final outer = ScrollController();
      addTearDown(outer.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: outer,
              child: GlazeCodeField(
                initialText: _dart(2000),
                language: dartLanguage,
                coloredLinesLimit: 200,
                coloredLinesMargin: 50,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.code.coloredLines!.last, lessThan(200));
      outer.jumpTo(outer.position.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      final range = tester.code.coloredLines!;
      final numbers = tester.frame.paintedNumbers;
      expect(numbers.length, lessThan(60));
      expect(numbers.first.number, greaterThan(800));
      expect(range.first, lessThan(numbers.first.number - 1));
      expect(range.last, greaterThan(numbers.last.number - 1));
      expect(range.last - range.first, lessThan(250));
      expect(tester.isColored(numbers.first.number), isTrue);
    });
  });

  group('without soft wrap', () {
    testWidgets('long lines scroll sideways and the caret stays in sight', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const GlazeCodeField(
            initialText: 'a\nb',
            softWrap: false,
            autofocus: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.caret(1);
      final row = tester.editable.renderEditable.preferredLineHeight;
      final gutter = tester.frame.gutterWidth;

      void expectCaretInSight() {
        final render = tester.editable.renderEditable;
        final caret = render.getLocalRectForCaret(
          tester.code.selection.extent,
        );
        final x = render.localToGlobal(caret.center).dx;
        expect(x, greaterThan(gutter));
        expect(x, lessThan(600));
      }

      for (var i = 0; i < 150; i++) {
        await tester.type('x');
        // Not for one frame does the line wrap.
        final rows = tester.frame.paintedNumbers;
        expect(rows[1].middle - rows[0].middle, closeTo(row, 0.5));
        await tester.pumpAndSettle();
        expectCaretInSight();
      }
      await tester.pumpAndSettle();
      expectCaretInSight();
      // The line did not wrap, and the gutter stayed.
      final numbers = tester.frame.paintedNumbers;
      expect(numbers[1].middle - numbers[0].middle, closeTo(row, 0.5));
      expect(tester.frame.localToGlobal(Offset.zero).dx, 0);

      await tester.hit(LogicalKeyboardKey.home);
      expectCaretInSight();
      await tester.hit(LogicalKeyboardKey.end);
      expectCaretInSight();
    });

    testWidgets('a finger pans sideways, and a mouse selects past the edge', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          GlazeCodeField(initialText: 'word ' * 100, softWrap: false),
          size: const Size(400, 200),
        ),
      );
      await tester.pumpAndSettle();
      final position = tester
          .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
          .controller!
          .position;
      final row = tester.editable.renderEditable.localToGlobal(
        const Offset(100, 6),
      );
      await tester.dragFrom(row + const Offset(200, 0), const Offset(-150, 0));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(100));

      position.jumpTo(0);
      await tester.pumpAndSettle();
      final mouse = await tester.startGesture(
        row,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      for (var x = 0.0; x <= 400; x += 50) {
        await mouse.moveTo(row + Offset(x, 0));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await mouse.up();
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      expect(tester.code.selection.isCollapsed, isFalse);
    });

    testWidgets('a line that turns out wider than estimated widens the field', (
      tester,
    ) async {
      final controller = GlazeEditingController(
        text: '${'x' * 100}\nb',
        overlaysForLine: (line) => line == 0
            ? [
                const GlazeLineOverlay(
                  start: 0,
                  end: 100,
                  style: TextStyle(letterSpacing: 9),
                ),
              ]
            : null,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(GlazeCodeField(controller: controller, softWrap: false)),
      );
      await tester.pumpAndSettle();
      final numbers = tester.frame.paintedNumbers;
      final row = tester.editable.renderEditable.preferredLineHeight;
      expect(numbers[1].middle - numbers[0].middle, closeTo(row, 0.5));
    });

    testWidgets('a line of wide characters does not wrap', (tester) async {
      await tester.pumpWidget(
        _app(
          GlazeCodeField(
            initialText: '${'中\t\u{1F600}' * 60}\nb',
            softWrap: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final numbers = tester.frame.paintedNumbers;
      final row = tester.editable.renderEditable.preferredLineHeight;
      expect(numbers[1].middle - numbers[0].middle, closeTo(row, 0.5));
    });

    testWidgets('soft wrap switches on a live field', (tester) async {
      Widget build({required bool wrap}) => _app(
        GlazeCodeField(initialText: '${'word ' * 60}\nb', softWrap: wrap),
      );
      double second() => tester.frame.paintedNumbers[1].middle;
      await tester.pumpWidget(build(wrap: true));
      await tester.pumpAndSettle();
      final wrapped = second();
      await tester.pumpWidget(build(wrap: false));
      await tester.pumpAndSettle();
      expect(second(), lessThan(wrapped));
      await tester.pumpWidget(build(wrap: true));
      await tester.pumpAndSettle();
      expect(second(), wrapped);
    });
  });

  group('parameters', () {
    testWidgets('switches keep the text field and its history', (
      tester,
    ) async {
      final history = UndoHistoryController();
      addTearDown(history.dispose);
      Widget build({required bool on}) => _app(
        GlazeCodeField(
          autofocus: true,
          undoController: history,
          softWrap: on,
          expands: !on,
          semanticLabel: on ? null : 'Code',
        ),
      );
      await tester.pumpWidget(build(on: true));
      await tester.pump(_pause);
      await tester.type('ab');
      await tester.pump(_pause);
      final state = tester.editable;
      for (final on in [false, true, false]) {
        await tester.pumpWidget(build(on: on));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tester.editable, same(state));
      }
      expect(history.value.canUndo, isTrue);
      history.undo();
      await tester.pump(_pause);
      expect(tester.code.text, '');
    });

    testWidgets('controllers are switched, and only its own are disposed', (
      tester,
    ) async {
      final a = GlazeEditingController(text: 'aaa', language: dartLanguage);
      final b = GlazeEditingController(text: _dart(2000));
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      Widget build(GlazeEditingController? c) => _app(
        GlazeCodeField(controller: c, autofocus: true, coloredLinesLimit: 100),
      );
      await tester.pumpWidget(build(a));
      await tester.pumpAndSettle();
      await tester.pumpWidget(build(b));
      await tester.pumpAndSettle();
      expect(tester.code, same(b));
      expect(a.coloredLines, isNull);
      expect(a.matchBrackets, isFalse);
      expect(b.coloredLines, isNotNull);
      expect(b.matchBrackets, isTrue);

      await tester.pumpWidget(build(null));
      await tester.pumpAndSettle();
      final own = tester.code;
      expect(own, isNot(same(b)));
      expect(own.text, b.text);
      expect(b.coloredLines, isNull);
      expect(b.matchBrackets, isFalse);

      await tester.pumpWidget(build(a));
      await tester.pumpAndSettle();
      expect(tester.code, same(a));
      expect(() => own.addListener(() {}), throwsFlutterError);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      // Still usable: not disposed by the field.
      a.addListener(() {});
      b.addListener(() {});
    });

    testWidgets('focus nodes and scroll controllers are switched', (
      tester,
    ) async {
      final focus = FocusNode();
      final scroll = ScrollController();
      addTearDown(focus.dispose);
      addTearDown(scroll.dispose);
      Widget build({required bool given}) => _app(
        GlazeCodeField(
          initialText: _dart(100),
          focusNode: given ? focus : null,
          scrollController: given ? scroll : null,
          autofocus: true,
        ),
      );
      for (final given in [false, true, false, true]) {
        await tester.pumpWidget(build(given: given));
        await tester.pumpAndSettle();
        expect(identical(tester.editable.widget.focusNode, focus), given);
        expect(
          identical(tester.editable.widget.scrollController, scroll),
          given,
        );
      }
      scroll.jumpTo(300);
      await tester.pumpAndSettle();
      expect(tester.frame.paintedNumbers.first.number, greaterThan(10));
      await tester.pumpWidget(const SizedBox());
      scroll.addListener(() {});
      focus.addListener(() {});
    });

    testWidgets('language, path and theme are switched', (tester) async {
      Widget build({Language? language, String? path, GlazeThemeData? theme}) =>
          _app(
            GlazeCodeField(
              initialText: '# x',
              language: language,
              path: path,
              theme: theme,
            ),
          );
      await tester.pumpWidget(build(language: dartLanguage));
      expect(tester.code.language, dartLanguage);
      await tester.pumpWidget(build(path: 'a.py'));
      expect(tester.code.language, pythonLanguage);
      await tester.pumpWidget(build());
      expect(tester.code.language, Language.plain);

      for (final theme in [GlazeThemes.githubLight, GlazeThemes.sepia]) {
        await tester.pumpWidget(build(theme: theme));
        await tester.pumpAndSettle();
        expect(tester.editable.widget.cursorColor, theme.textStyle.color);
        expect(
          tester.editable.renderEditable.text!.style!.color,
          theme.textStyle.color,
        );
      }
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      expect(tester.code.theme, isNull);
    });

    testWidgets('a theme given from the start is taken back', (tester) async {
      Widget build(GlazeThemeData? theme) =>
          _app(GlazeCodeField(initialText: 'x', theme: theme));
      await tester.pumpWidget(build(GlazeThemes.sepia));
      await tester.pumpWidget(build(null));
      await tester.pumpAndSettle();
      expect(tester.code.theme, isNull);
      expect(
        tester.editable.widget.cursorColor,
        GlazeThemes.light.textStyle.color,
      );
    });

    testWidgets('a theme set on the controller stays and is shown', (
      tester,
    ) async {
      final controller = GlazeEditingController(text: '(x)');
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        _app(GlazeCodeField(controller: controller, focusNode: focus)),
      );
      controller.theme = GlazeThemes.sepia;
      await tester.pumpAndSettle();
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(controller.theme, GlazeThemes.sepia);
      expect(
        tester.editable.widget.cursorColor,
        GlazeThemes.sepia.textStyle.color,
      );
      await tester.pumpWidget(const SizedBox());
      expect(controller.theme, GlazeThemes.sepia);
    });

    testWidgets('a field fits where intrinsic sizes are asked for', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const IntrinsicHeight(
            child: IntrinsicWidth(
              child: GlazeCodeField(initialText: 'a\nbb'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.frame.paintedNumbers, hasLength(2));
    });

    testWidgets('a theme around the field changes its colors', (tester) async {
      Widget build(GlazeThemeData theme) => _app(
        GlazeTheme(
          data: theme,
          child: const GlazeCodeField(initialText: 'x', autofocus: true),
        ),
      );
      await tester.pumpWidget(build(GlazeThemes.sepia));
      await tester.pumpAndSettle();
      await tester.pumpWidget(build(GlazeThemes.githubLight));
      await tester.pumpAndSettle();
      expect(
        tester.editable.renderEditable.text!.style!.color,
        GlazeThemes.githubLight.textStyle.color,
      );
      expect(
        tester.editable.renderEditable.selectionColor,
        GlazeThemes.githubLight.overlays.selectionColor,
      );
    });

    testWidgets('a controller keeps its language and theme without '
        'parameters', (tester) async {
      final controller = GlazeEditingController(
        language: pythonLanguage,
        theme: GlazeThemes.sepia,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(_app(GlazeCodeField(controller: controller)));
      expect(controller.language, pythonLanguage);
      expect(controller.theme, GlazeThemes.sepia);
      expect(
        tester.editable.widget.cursorColor,
        GlazeThemes.sepia.textStyle.color,
      );
    });

    testWidgets('line numbers, current line and marks are switched', (
      tester,
    ) async {
      Widget build({required bool on}) => _app(
        GlazeCodeField(
          initialText: '()',
          autofocus: true,
          showLineNumbers: on,
          highlightActiveLine: on,
          matchBrackets: on,
        ),
      );
      for (final on in [true, false, true]) {
        await tester.pumpWidget(build(on: on));
        await tester.pumpAndSettle();
        expect(tester.frame.gutterWidth > 0, on);
        expect(tester.frame.paintedNumbers.isNotEmpty, on);
        expect(tester.frame.paintedActiveLine != null, on);
        expect(tester.code.matchBrackets, on);
      }
    });

    testWidgets('a disabled field takes no focus', (tester) async {
      await tester.pumpWidget(
        _app(const GlazeCodeField(enabled: false, autofocus: true)),
      );
      await tester.pumpAndSettle();
      expect(tester.editable.widget.focusNode.hasFocus, isFalse);
      expect(tester.editable.widget.readOnly, isTrue);
    });

    testWidgets('grows between minLines and maxLines, or fills', (
      tester,
    ) async {
      Future<double> height(Widget field) async {
        await tester.pumpWidget(_app(Align(child: field)));
        await tester.pumpAndSettle();
        return tester.editable.renderEditable.size.height;
      }

      final row = await height(GlazeCodeField(key: UniqueKey()));
      expect(
        await height(GlazeCodeField(key: UniqueKey(), minLines: 3)),
        row * 3,
      );
      expect(
        await height(
          GlazeCodeField(
            key: UniqueKey(),
            maxLines: 2,
            initialText: 'a\nb\nc\nd',
          ),
        ),
        row * 2,
      );
      expect(
        await height(GlazeCodeField(key: UniqueKey(), expands: true)),
        300 - 16,
      );
      // Alike where long lines do not wrap.
      for (final wrap in [true, false]) {
        await tester.pumpWidget(
          _app(GlazeCodeField(key: UniqueKey(), softWrap: wrap)),
        );
        await tester.pumpAndSettle();
        expect(tester.editable.renderEditable.size.height, 300 - 16);
      }
    });

    testWidgets('wrong parameters are asserts', (tester) async {
      final controller = GlazeEditingController();
      addTearDown(controller.dispose);
      for (final build in <Widget Function()>[
        () => GlazeCodeField(controller: controller, initialText: 'a'),
        () => GlazeCodeField(
          controller: controller,
          registry: LanguageRegistry.standard,
        ),
        () => GlazeCodeField(indent: ''),
        () => GlazeCodeField(maxLines: 1),
        () => GlazeCodeField(minLines: 0),
        () => GlazeCodeField(minLines: 3, maxLines: 2),
        () => GlazeCodeField(expands: true, maxLines: 2),
        () => GlazeCodeField(coloredLinesLimit: -1),
        () => GlazeCodeField(coloredLinesMargin: 0),
      ]) {
        expect(build, throwsAssertionError);
      }
    });

    testWidgets('an unbounded width is a clear error', (tester) async {
      final errors = <String>[];
      final report = FlutterError.onError;
      FlutterError.onError = (details) =>
          errors.add(details.exceptionAsString());
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Row(children: [GlazeCodeField()])),
        ),
      );
      FlutterError.onError = report;
      expect(errors.first, contains('unbounded width'));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('two fields share a controller', (tester) async {
      final controller = GlazeEditingController(
        text: _dart(3000),
        language: dartLanguage,
      );
      addTearDown(controller.dispose);
      final a = ScrollController();
      final b = ScrollController();
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                for (final scroll in [a, b])
                  SizedBox(
                    height: 200,
                    child: GlazeCodeField(
                      controller: controller,
                      scrollController: scroll,
                      coloredLinesLimit: 100,
                      coloredLinesMargin: 20,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      b.jumpTo(3000);
      await tester.pumpAndSettle();
      final range = controller.coloredLines!;
      expect(range.first, 0);
      expect(range.last, greaterThan(150));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(controller.coloredLines, isNull);
    });

    testWidgets('one of two fields of a controller takes a theme and a '
        'language while it is built', (tester) async {
      final controller = GlazeEditingController(text: '# x');
      addTearDown(controller.dispose);
      var language = dartLanguage;
      var theme = GlazeThemes.sepia;
      late StateSetter change;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  height: 100,
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      change = setState;
                      return GlazeCodeField(
                        controller: controller,
                        language: language,
                        theme: theme,
                      );
                    },
                  ),
                ),
                SizedBox(
                  height: 100,
                  child: GlazeCodeField(controller: controller),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      change(() {
        language = pythonLanguage;
        theme = GlazeThemes.githubLight;
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(controller.language, pythonLanguage);
      expect(controller.theme, GlazeThemes.githubLight);
    });

    testWidgets('a field is a text field with its value, without its numbers', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _app(const GlazeCodeField(initialText: 'a\nb', semanticLabel: 'Code')),
      );
      await tester.pumpAndSettle();
      final node = tester.getSemantics(
        find.descendant(
          of: find.byType(GlazeCodeField),
          matching: find.byType(EditableText),
        ),
      );
      final data = node.getSemanticsData();
      expect(data.label, 'Code');
      expect(data.value, 'a\nb');
      expect(data.flagsCollection.isTextField, isTrue);
      expect(find.semantics.byLabel('1'), findsNothing);
      handle.dispose();
    });
  });
}
