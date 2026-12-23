import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

void main() {
  testWidgets('a new tap callback keeps the rows and is the one called', (
    tester,
  ) async {
    final stream = GlazeStreamController(initialText: 'a\nb');
    addTearDown(stream.dispose);
    final taps = <String>[];
    Future<void> build(String name) => tester.pumpWidget(
      app(
        GlazeCodeBlock(
          streamController: stream,
          showLineNumbers: true,
          onLineTap: (line) => taps.add('$name$line'),
        ),
      ),
    );
    Widget firstRow() => tester.widget(find.byType(GlazeGutter).first);
    await build('old');
    final row = firstRow();
    await build('new');
    expect(firstRow(), same(row));
    await tester.tap(find.byType(GlazeGutter).last);
    expect(taps, ['new1']);
  });

  testWidgets('a streamed chunk repaints only the rows around it', (
    tester,
  ) async {
    final stream = GlazeStreamController(
      fence: 'dart',
      initialText: List.generate(200, (i) => 'final v$i = $i;').join('\n'),
    );
    addTearDown(stream.dispose);
    await tester.pumpWidget(
      app(
        SingleChildScrollView(
          child: GlazeCodeBlock(streamController: stream),
        ),
      ),
    );
    // The repaint boundary inside the block that holds the first row.
    RenderRepaintBoundary group() => tester.renderObject(
      find.ancestor(
        of: find.text('final v0 = 0;', findRichText: true),
        matching: find.descendant(
          of: find.byType(GlazeCodeBlock),
          matching: find.byType(RepaintBoundary),
        ),
      ),
    );
    final paints = group().debugSymmetricPaintCount;
    stream.append('\nlast');
    await tester.pump();

    expect(find.text('last', findRichText: true), findsOneWidget);
    expect(group().debugSymmetricPaintCount, paints);
  });

  testWidgets('an equal text scale of another kind keeps the line numbers', (
    tester,
  ) async {
    final stream = GlazeStreamController(initialText: 'a\nb');
    addTearDown(stream.dispose);
    Future<void> build(TextScaler scaler) => tester.pumpWidget(
      app(
        MediaQuery(
          data: MediaQueryData(textScaler: scaler),
          child: GlazeCodeBlock(
            streamController: stream,
            showLineNumbers: true,
            onLineTap: (_) {},
          ),
        ),
      ),
    );
    await build(TextScaler.noScaling);
    await build(const _Unscaled());
    // The old glyphs are disposed, so painting them again would throw.
    stream.append('\nc');
    await tester.pump();
    for (final row in tester.renderObjectList(find.byType(GlazeGutter))) {
      row.markNeedsPaint();
    }
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(GlazeGutter), findsNWidgets(3));
  });

  testWidgets('a shortened and regrown stream keeps every row', (tester) async {
    String lines(int n) => List.generate(n, (i) => 'r$i').join('\n');
    final stream = GlazeStreamController(initialText: lines(70));
    addTearDown(stream.dispose);
    await tester.pumpWidget(
      app(
        SingleChildScrollView(
          child: GlazeCodeBlock(
            streamController: stream,
            showLineNumbers: true,
          ),
        ),
      ),
    );
    for (final count in [40, 64, 100, 1, 33]) {
      stream.setText(lines(count));
      await tester.pump();
      expect(find.byType(GlazeGutter), findsNWidgets(count));
      expect(find.text('r${count - 1}', findRichText: true), findsOneWidget);
      expect(find.text('r$count', findRichText: true), findsNothing);
    }
  });
}

/// Equal to no other scaler, but with the sizes of [TextScaler.noScaling].
class _Unscaled extends TextScaler {
  const _Unscaled();

  @override
  double scale(double fontSize) => fontSize;

  @override
  double get textScaleFactor => 1;
}
