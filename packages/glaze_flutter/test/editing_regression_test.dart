import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// `(text, color, background)` of every run.
List<(String, Color?, Color?)> runs(TextSpan span) {
  final out = <(String, Color?, Color?)>[];
  span.visitChildren((child) {
    if (child is TextSpan && (child.text?.isNotEmpty ?? false)) {
      out.add((child.text!, child.style?.color, child.style?.backgroundColor));
    }
    return true;
  });
  return out;
}

void main() {
  testWidgets(
    'text set while building reports search matches after the frame',
    (
      tester,
    ) async {
      final search = GlazeSearchController();
      final controller = GlazeEditingController(
        text: 'a',
        language: Language.plain,
        searchController: search,
      );
      addTearDown(controller.dispose);
      addTearDown(search.dispose);
      search
        ..attachHighlighter(controller.highlighter)
        ..setQuery('a');
      final text = ValueNotifier('a');
      addTearDown(text.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              ListenableBuilder(
                listenable: search,
                builder: (_, _) => Text('${search.matches.length} found'),
              ),
              ValueListenableBuilder(
                valueListenable: text,
                builder: (_, value, _) {
                  if (controller.text != value) {
                    controller.text = value;
                  }
                  return const SizedBox();
                },
              ),
            ],
          ),
        ),
      );
      text.value = 'a a a';
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(search.matches, hasLength(3));
      await tester.pump();
      expect(find.text('3 found'), findsOneWidget);
    },
  );

  Future<List<(String, Color?, Color?)> Function()> builder(
    WidgetTester tester,
    GlazeEditingController controller,
  ) async {
    await tester.pumpWidget(app(const SizedBox()));
    final context = tester.element(find.byType(SizedBox).last);
    return () => runs(
      controller.buildTextSpan(context: context, withComposing: true),
    );
  }

  /// What a controller that never saw an edit renders for [text].
  Future<List<(String, Color?, Color?)>> fresh(
    WidgetTester tester,
    String text,
  ) async {
    final controller = GlazeEditingController(
      text: text,
      language: dartLanguage,
    );
    addTearDown(controller.dispose);
    return (await builder(tester, controller))();
  }

  testWidgets('opening a comment restyles lines below an unchanged one', (
    tester,
  ) async {
    final controller = GlazeEditingController(
      text: 'a\n// x\nfinal y = 1;',
      language: dartLanguage,
    );
    addTearDown(controller.dispose);
    final build = await builder(tester, controller);
    build();
    controller.text = '/*\n// x\nfinal y = 1;';
    final edited = build();
    expect(edited, await fresh(tester, controller.text));
  });

  testWidgets('a line styled from a guess is restyled when an edit drops it', (
    tester,
  ) async {
    final search = GlazeSearchController();
    final lines = List.filled(4000, 'final y = 1;')
      ..[1] = '/*'
      ..[3500] = 'final needle = 1;';
    final controller = GlazeEditingController(
      text: lines.join('\n'),
      language: dartLanguage,
      searchController: search,
    );
    addTearDown(controller.dispose);
    addTearDown(search.dispose);
    search.attachHighlighter(controller.highlighter);
    final build = await builder(tester, controller);
    build();
    controller.text = 'a${controller.text}';
    build();
    // Only the far line is built, long before catch-up gets there.
    search.setQuery('needle');
    build();
    controller.text = 'a${controller.text}';
    expect(controller.highlighter.corrections, greaterThan(0));
    search.setQuery('');
    final edited = build();
    expect(edited, await fresh(tester, controller.text));
  });

  testWidgets('an edit after a language change is caught up', (tester) async {
    final controller = GlazeEditingController(
      text: List.filled(4000, 'final y = 1;').join('\n'),
      language: Language.plain,
    );
    addTearDown(controller.dispose);
    final build = await builder(tester, controller);
    controller.setLanguage(language: dartLanguage);
    build();
    await tester.pumpAndSettle();
    expect(controller.highlighter.isCaughtUp, isTrue);

    controller.text = '/*${controller.text}';
    expect(controller.highlighter.isCaughtUp, isFalse);
    await tester.pumpAndSettle();
    expect(controller.highlighter.isCaughtUp, isTrue);
  });

  testWidgets('two edits before one build both restyle', (tester) async {
    final controller = GlazeEditingController(
      text: 'a\nfinal q = 2;\nfinal y = 1;\nz',
      language: dartLanguage,
    );
    addTearDown(controller.dispose);
    final build = await builder(tester, controller);
    build();
    controller
      ..text = '/*\nfinal q = 2;\nfinal y = 1;\nz'
      ..text = '/*\nfinal q = 2;\nfinal y = 1;\nzz';
    final edited = build();
    expect(edited, await fresh(tester, controller.text));
  });

  testWidgets('CRLF text renders every code unit of the value', (tester) async {
    final controller = GlazeEditingController(
      text: 'ab\r\ncd\r\nef\r',
      language: dartLanguage,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      app(TextField(controller: controller, maxLines: 9, autofocus: true)),
    );
    final editable = tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable;
    expect(editable.text!.toPlainText(), controller.text);
  });

  testWidgets('search highlight follows its line across an insertion', (
    tester,
  ) async {
    final search = GlazeSearchController();
    final controller = GlazeEditingController(
      text: 'foo\nbar\nbaz',
      language: Language.plain,
      searchController: search,
    );
    addTearDown(controller.dispose);
    addTearDown(search.dispose);
    search
      ..attachHighlighter(controller.highlighter)
      ..setQuery('baz');
    final build = await builder(tester, controller);
    build();
    controller.text = 'new\nfoo\nbar\nbaz';
    expect(search.activeMatch?.line, 3);
    expect(build().where((r) => r.$3 != null).map((r) => r.$1), ['baz']);
  });

  testWidgets('an edit during a search notifies once', (tester) async {
    final search = GlazeSearchController();
    final controller = GlazeEditingController(
      text: 'foo bar',
      language: Language.plain,
      searchController: search,
    );
    addTearDown(controller.dispose);
    addTearDown(search.dispose);
    search
      ..attachHighlighter(controller.highlighter)
      ..setQuery('foo');
    final seen = <int>[];
    controller
      ..addListener(() => seen.add(search.matches.length))
      ..text = 'foo bar foo';
    expect(seen, [2]);
    search.setQuery('bar');
    expect(seen, [2, 1]);
  });

  testWidgets('line overlays stay keyed by line number', (tester) async {
    const mark = Color(0xFF000001);
    final controller = GlazeEditingController(
      text: 'a\nb\nc\nd\ne',
      language: Language.plain,
      overlaysForLine: (line) => line == 3
          ? const [
              GlazeLineOverlay(
                start: 0,
                end: 1,
                style: TextStyle(backgroundColor: mark),
              ),
            ]
          : null,
    );
    addTearDown(controller.dispose);
    final build = await builder(tester, controller);
    build();
    controller.text = 'x\na\nb\nc\nd\ne';
    expect(build().where((r) => r.$3 == mark).map((r) => r.$1), ['c']);
  });

  testWidgets('overlays and clips never split a surrogate pair', (
    tester,
  ) async {
    final spans = GlazeSpanBuilder(GlazeThemes.dark);
    final snapshot = Language.plain.highlight('a😀b');
    for (final span in [
      spans.buildHighlightedLine(
        snapshot,
        0,
        overlays: const [
          GlazeLineOverlay(
            start: 2,
            end: 3,
            style: TextStyle(backgroundColor: Color(0xFF000001)),
          ),
        ],
      ),
      spans.buildHighlightedLine(snapshot, 0, startCol: 2),
      spans.buildHighlightedLine(snapshot, 0, endCol: 2),
    ]) {
      await tester.pumpWidget(app(Text.rich(span)));
      expect(tester.takeException(), isNull);
    }
  });
}
