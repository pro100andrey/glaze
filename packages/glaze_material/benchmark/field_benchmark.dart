import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_material/glaze_material.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('GlazeCodeField typing and scrolling', (tester) async {
    final buf = StringBuffer();
    for (var i = 0; i < 10000; i++) {
      buf.writeln('final row$i = foo($i, "item"); // note ($i)');
    }
    final text = buf.toString();
    const theme = GlazeThemes.oneDark;

    EditableTextState editable() =>
        tester.state<EditableTextState>(find.byType(EditableText));

    int layout(TextSpan span) {
      final painter = TextPainter(
        text: span,
        textDirection: TextDirection.ltr,
        strutStyle: editable().widget.strutStyle,
      );
      final watch = Stopwatch()..start();
      painter.layout(maxWidth: 700);
      watch.stop();
      painter.dispose();
      return watch.elapsedMicroseconds;
    }

    int median(List<int> times) => (times..sort())[times.length >> 1];
    String ms(List<int> times) => (median(times) / 1000).toStringAsFixed(2);

    var offset = 0;
    for (var line = 0; line < 5000; line++) {
      offset = text.indexOf('\n', offset) + 1;
    }

    // Shows [field] with the caret in the middle line.
    Future<void> open(Widget field) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 800, height: 500, child: field),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.showKeyboard(find.byType(EditableText));
      editable().widget.controller.selection = TextSelection.collapsed(
        offset: offset,
      );
      editable().bringIntoView(TextPosition(offset: offset));
      await tester.pumpAndSettle();
    }

    // The time of the frame of one typed character.
    Future<int> type() async {
      final value = editable().widget.controller.value;
      final watch = Stopwatch()..start();
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: value.text.replaceRange(offset, offset, 'x'),
          selection: TextSelection.collapsed(offset: offset + 1),
        ),
      );
      await tester.pump();
      final time = watch.elapsedMicroseconds;
      await tester.pumpAndSettle();
      return time;
    }

    // The time of a step of one line down.
    Future<int> step() async {
      final scroll = editable().widget.scrollController!;
      final row = editable().renderEditable.preferredLineHeight;
      final watch = Stopwatch()..start();
      scroll.jumpTo(scroll.offset + row);
      await tester.pump();
      return watch.elapsedMicroseconds;
    }

    final plainController = TextEditingController(text: text);
    final scroll = ScrollController();
    addTearDown(plainController.dispose);
    addTearDown(scroll.dispose);
    await open(
      TextField(
        controller: plainController,
        scrollController: scroll,
        maxLines: null,
        style: theme.textStyle,
        decoration: null,
      ),
    );
    final plainFrames = [for (var i = 0; i < 7; i++) await type()];
    final plainSteps = [for (var i = 0; i < 40; i++) await step()];

    await tester.pumpWidget(const SizedBox.shrink());
    await open(
      GlazeCodeField(initialText: text, language: dartLanguage, theme: theme),
    );
    final controller = editable().widget.controller as GlazeEditingController;
    final frames = <int>[];
    final layouts = <int>[];
    final bareLayouts = <int>[];
    for (var i = 0; i < 7; i++) {
      frames.add(await type());
      final shown = editable().renderEditable.text! as TextSpan;
      final bare = TextSpan(text: controller.text, style: shown.style);
      // In turn, so that neither is always the one laid out first.
      if (i.isEven) {
        layouts.add(layout(shown));
        bareLayouts.add(layout(bare));
      } else {
        bareLayouts.add(layout(bare));
        layouts.add(layout(shown));
      }
    }
    final ratio = median(layouts) / median(bareLayouts);

    // Some steps move the colored range, and most do not.
    final still = <int>[];
    final moving = <int>[];
    for (var i = 0; i < 400; i++) {
      final range = controller.coloredLines;
      final time = await step();
      if (controller.coloredLines == range) {
        still.add(time);
      } else {
        // The second frame lays the text out with the new range.
        final watch = Stopwatch()..start();
        await tester.pump();
        moving.add(time + watch.elapsedMicroseconds);
      }
    }

    stdout.writeln(
      '  GlazeCodeField, key in 10k lines: layout ${ms(layouts)} ms, '
      'without colors: ${ms(bareLayouts)} ms '
      '(ratio=${ratio.toStringAsFixed(2)}); frame ${ms(frames)} ms, '
      'plain TextField ${ms(plainFrames)} ms\n'
      '  GlazeCodeField, scroll step: ${ms(still)} ms, plain '
      '${ms(plainSteps)} ms; one that moves the colors: ${ms(moving)} ms '
      '(${moving.length} of 400)',
    );
    expect(moving, isNotEmpty);
    expect(ratio, lessThanOrEqualTo(1.5));
  });
}
