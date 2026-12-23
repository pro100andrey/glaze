import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

void main() {
  testWidgets('a removed line has a number in the old column only', (
    tester,
  ) async {
    for (final (dual, number) in [(true, null), (false, 1)]) {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: GlazeCodeView(
            key: ValueKey(dual),
            code: 'a',
            language: Language.plain,
            dualLineNumbers: dual,
            selectable: false,
            lineDecorationOf: (_) =>
                const GlazeLineDecoration(secondaryLineNumber: 7),
          ),
        ),
      );
      final gutter = tester.widget<GlazeGutter>(find.byType(GlazeGutter));
      expect(gutter.secondaryLineNumber, 7);
      expect(gutter.lineNumber, number);
    }
  });

  // A font whose dashes are wider than its digits.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final root = Platform.environment['FLUTTER_ROOT']!;
    final bytes = File(
      '$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
    ).readAsBytesSync();
    await (FontLoader(
      'WideDash',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });

  final comment = GlazeThemes.light.tokens.comment!.color;
  final longComment =
      '/*\n${List.generate(3000, (i) => 'final v$i = $i;').join('\n')}\n*/';

  for (final kind in ['code', 'highlighter', 'stream']) {
    testWidgets('a wrong guess is repainted and frames stop ($kind)', (
      tester,
    ) async {
      final controller = GlazeCodeViewController();
      addTearDown(controller.dispose);
      final highlighter = Highlighter.fromString(dartLanguage, longComment);
      final stream = GlazeStreamController(
        language: dartLanguage,
        initialText: longComment,
      );
      addTearDown(stream.dispose);
      await tester.pumpWidget(
        app(switch (kind) {
          'code' => GlazeCodeView(
            code: longComment,
            language: dartLanguage,
            controller: controller,
          ),
          'stream' => GlazeCodeView.stream(stream, controller: controller),
          _ => GlazeCodeView.highlighter(highlighter, controller: controller),
        }),
      );
      controller.scrollToLine(2000, alignment: 0);
      await tester.pumpAndSettle();

      expect(colorOf(tester, 'final v2004 = 2004;'), comment);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  }

  testWidgets('a shorter source brings the text back into view', (
    tester,
  ) async {
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      app(GlazeCodeView(code: 'a' * 300, controller: controller)),
    );
    controller.horizontalController.jumpTo(2000);
    await tester.pump();
    await tester.pumpWidget(
      app(GlazeCodeView(code: 'short', controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(
      controller.horizontalOffset.value,
      controller.horizontalController.offset,
    );
  });

  testWidgets('glyphs wider than a digit can be scrolled to', (tester) async {
    final theme = GlazeThemes.dark.copyWith(
      textStyle: const TextStyle(fontFamily: 'WideDash', fontSize: 13),
    );
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      app(
        GlazeCodeView(
          code: '—' * 200,
          theme: theme as GlazeThemeData,
          controller: controller,
          showLineNumbers: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final position = controller.horizontalController.position;

    expect(
      position.maxScrollExtent + position.viewportDimension,
      greaterThanOrEqualTo(paragraph(tester, '—' * 200).size.width + 8),
    );
  });

  testWidgets('the scroll range follows an edited caller highlighter', (
    tester,
  ) async {
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    final highlighter = Highlighter.fromString(Language.plain, 'short');
    Widget view(int line) => app(
      GlazeCodeView.highlighter(
        highlighter,
        controller: controller,
        activeLine: line,
      ),
    );
    await tester.pumpWidget(view(-1));
    highlighter.update('x' * 500);
    await tester.pumpWidget(view(0));
    await tester.pumpAndSettle();

    expect(
      controller.horizontalController.position.maxScrollExtent,
      greaterThan(1000),
    );
  });

  testWidgets('the scroll range grows and shrinks with a stream', (
    tester,
  ) async {
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    final stream = GlazeStreamController(initialText: 'ab');
    addTearDown(stream.dispose);
    await tester.pumpWidget(
      app(GlazeCodeView.stream(stream, controller: controller)),
    );
    double extent() => controller.horizontalController.position.maxScrollExtent;
    final short = extent();
    stream.append('\n${'x' * 500}');
    await tester.pumpAndSettle();
    expect(extent(), greaterThan(short + 1000));
    stream.append('\ny');
    await tester.pumpAndSettle();
    expect(extent(), greaterThan(short + 1000));
    stream.setText('ab');
    await tester.pumpAndSettle();
    expect(extent(), short);
  });

  testWidgets('the scroll range follows an edited document of a caller', (
    tester,
  ) async {
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    final document = EditableSourceDocument('ab\ncd');
    final highlighter = Highlighter(Language.plain, document);
    addTearDown(highlighter.dispose);
    var builds = 0;
    Future<double> extent() async {
      await tester.pumpWidget(
        app(
          GlazeCodeView.highlighter(
            highlighter,
            controller: controller,
            activeLine: builds++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return controller.horizontalController.position.maxScrollExtent;
    }

    final short = await extent();
    document.replaceRange(3, 3, 'x' * 500);
    expect(await extent(), greaterThan(short + 1000));
    document.replaceRange(0, 0, 'y\n');
    expect(await extent(), greaterThan(short + 1000));
    document.replaceRange(5, 505, '');
    expect(await extent(), short);
    // Another document takes over, and edits of the old one no longer count.
    final other = EditableSourceDocument('z' * 500);
    highlighter.updateSource(other);
    expect(await extent(), greaterThan(short + 1000));
    document.replaceRange(0, 0, 'w' * 5000);
    expect(await extent(), lessThan(short + 10000));
    other.replaceRange(0, 499, '');
    expect(await extent(), short);
  });

  final rainbow = GlazeThemes.dark.withRainbowBrackets(
    GlazeBracketPalette.dark,
  );
  final bracketCode = '# (((\n${List.filled(200, 'x').join('\n')}\n()';

  testWidgets('bracket depth follows a stream language change', (tester) async {
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    final stream = GlazeStreamController(
      language: Language.plain,
      initialText: bracketCode,
    );
    addTearDown(stream.dispose);
    await tester.pumpWidget(
      app(
        GlazeCodeView.stream(stream, theme: rainbow, controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    controller.scrollToLine(201);
    await tester.pumpAndSettle();
    stream.setLanguage(language: pythonLanguage);
    await tester.pumpAndSettle();

    expect(colorOf(tester, '()', '('), GlazeBracketPalette.dark.colors.first);
  });

  for (final caughtUp in [false, true]) {
    testWidgets('bracket depth follows an edited caller highlighter, '
        'caught up: $caughtUp', (tester) async {
      final controller = GlazeCodeViewController();
      addTearDown(controller.dispose);
      final highlighter = Highlighter.fromString(Language.plain, bracketCode);
      Widget view(int line) => app(
        GlazeCodeView.highlighter(
          highlighter,
          theme: rainbow,
          controller: controller,
          activeLine: line,
        ),
      );
      await tester.pumpWidget(view(-1));
      await tester.pumpAndSettle();
      controller.scrollToLine(201);
      await tester.pumpAndSettle();
      highlighter.update(bracketCode.replaceFirst('(((', ''));
      if (caughtUp) {
        highlighter.catchUp(1 << 30);
      }
      await tester.pumpWidget(view(0));
      await tester.pumpAndSettle();

      expect(colorOf(tester, '()', '('), GlazeBracketPalette.dark.colors.first);
    });
  }

  testWidgets('bracket depth follows an edit a search repaints first', (
    tester,
  ) async {
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    final search = GlazeSearchController();
    addTearDown(search.dispose);
    final highlighter = Highlighter.fromString(Language.plain, bracketCode);
    Widget view(int line) => app(
      GlazeCodeView.highlighter(
        highlighter,
        theme: rainbow,
        controller: controller,
        searchController: search,
        activeLine: line,
      ),
    );
    await tester.pumpWidget(view(-1));
    await tester.pumpAndSettle();
    controller.scrollToLine(201);
    await tester.pumpAndSettle();
    highlighter.update(bracketCode.replaceFirst('(((', ''));
    search.setQuery('no such text');
    await tester.pumpAndSettle();
    await tester.pumpWidget(view(0));
    await tester.pumpAndSettle();

    expect(colorOf(tester, '()', '('), GlazeBracketPalette.dark.colors.first);
  });

  testWidgets('bracket depths outlive rebuilds during catch-up', (
    tester,
  ) async {
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    final highlighter = Highlighter.fromString(
      Language.plain,
      '((\n${List.filled(40000, 'x').join('\n')}\n()',
    );
    Widget view(int line) => app(
      GlazeCodeView.highlighter(
        highlighter,
        theme: rainbow,
        controller: controller,
        activeLine: line,
        checkpointsPerFrame: 1,
      ),
    );
    await tester.pumpWidget(view(-1));
    controller.scrollToLine(40001);
    await tester.pumpWidget(view(0));
    final deep = GlazeBracketPalette.dark.colors[2];
    var frames = 0;
    while (colorOf(tester, '()', '(') != deep && frames < 100) {
      await tester.pumpWidget(view(++frames));
    }
    expect(highlighter.isCaughtUp, isFalse);
    expect(colorOf(tester, '()', '('), deep);
    await tester.pumpWidget(view(++frames));
    expect(colorOf(tester, '()', '('), deep);
  });

  final wrapped = List.generate(
    100,
    (i) => i == 80 ? 'needle' : 'word ' * 60,
  ).join('\n');

  testWidgets('soft-wrapped search reveals the match', (tester) async {
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    final snapshot = Language.plain.highlight(wrapped);
    final search = GlazeSearchController()..attachHighlighted(snapshot);
    addTearDown(search.dispose);
    // A widget may ask for the visible lines while it is being built.
    int? duringBuild;
    Widget tree({required bool ask}) => app(
      Column(
        children: [
          Expanded(
            child: GlazeCodeView.highlighted(
              snapshot,
              softWrap: true,
              controller: controller,
              searchController: search,
            ),
          ),
          Builder(
            builder: (_) {
              if (ask) {
                duringBuild = controller.firstVisibleLine;
              }
              return const SizedBox();
            },
          ),
        ],
      ),
    );
    await tester.pumpWidget(tree(ask: false));
    search.setQuery('needle');
    await tester.pumpAndSettle();
    await tester.pumpWidget(tree(ask: true));
    expect(tester.takeException(), isNull);
    expect(duringBuild, isNotNull);
    controller.scrollToLine(80);
    await tester.pumpAndSettle();

    final view = tester.getRect(find.byType(GlazeCodeView));
    expect(
      view.contains(
        paragraph(tester, 'needle').localToGlobal(const Offset(1, 1)),
      ),
      isTrue,
    );
    expect(controller.firstVisibleLine, lessThanOrEqualTo(80));
    expect(controller.lastVisibleLine, greaterThanOrEqualTo(80));
    expect(
      controller.lastVisibleLine - controller.firstVisibleLine,
      lessThan(10),
    );

    final done = controller.animateToLine(3);
    await tester.pumpAndSettle();
    await done;
    expect(controller.firstVisibleLine, lessThanOrEqualTo(3));
    expect(controller.lastVisibleLine, greaterThanOrEqualTo(3));
  });

  testWidgets('a wrapped sliver out of view can be scrolled to', (
    tester,
  ) async {
    for (final animate in [false, true]) {
      final controller = GlazeCodeViewController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        app(
          CustomScrollView(
            key: UniqueKey(),
            controller: controller.verticalController,
            slivers: [
              const SliverToBoxAdapter(child: SizedBox(height: 900)),
              SliverGlazeCode.highlighted(
                Language.plain.highlight(wrapped),
                softWrap: true,
                metricsController: controller,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (animate) {
        final done = controller.animateToLine(80);
        await tester.pumpAndSettle();
        await done;
      } else {
        controller.scrollToLine(80);
        await tester.pumpAndSettle();
      }
      expect(controller.firstVisibleLine, lessThanOrEqualTo(80));
      expect(controller.lastVisibleLine, greaterThanOrEqualTo(80));
      expect(find.byType(GlazeCodeView), findsNothing);
      expect(paragraph(tester, 'needle').attached, isTrue);
    }
  });

  testWidgets('past wrapped code the last line is the visible one', (
    tester,
  ) async {
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      app(
        CustomScrollView(
          controller: controller.verticalController,
          slivers: [
            SliverGlazeCode.highlighted(
              Language.plain.highlight(List.filled(100, 'x').join('\n')),
              softWrap: true,
              metricsController: controller,
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 3000)),
          ],
        ),
      ),
    );
    final position = controller.verticalController.position;
    // The footer grows into place once every row has been measured.
    position.jumpTo(position.maxScrollExtent - 3000 + 600 + 20);
    await tester.pumpAndSettle();
    expect(controller.lastVisibleLine, 99);
    expect(controller.firstVisibleLine, 99);
  });

  testWidgets('a wrapped seek yields to the user', (tester) async {
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      app(
        GlazeCodeView.highlighted(
          Language.plain.highlight(wrapped),
          softWrap: true,
          controller: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = controller.verticalController;

    // A touch that stops the animation keeps the view where it is.
    var done = false;
    unawaited(controller.animateToLine(80).then((_) => done = true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(GlazeCodeView)),
    );
    await tester.pump();
    final held = scroll.offset;
    expect(held, greaterThan(0));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(done, isTrue);
    expect(scroll.offset, held);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(scroll.offset, held);

    // So does a scroll between the corrections after a jump.
    controller.scrollToLine(60);
    scroll.jumpTo(10);
    await tester.pumpAndSettle();
    expect(scroll.offset, 10);
  });

  testWidgets('a match is revealed on mount and again on next', (tester) async {
    final controller = GlazeCodeViewController();
    addTearDown(controller.dispose);
    final snapshot = Language.plain.highlight(wrapped);
    final search = GlazeSearchController()
      ..attachHighlighted(snapshot)
      ..setQuery('needle');
    addTearDown(search.dispose);
    await tester.pumpWidget(
      app(
        GlazeCodeView.highlighted(
          snapshot,
          controller: controller,
          searchController: search,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.verticalController.offset, greaterThan(1000));

    for (final reveal in [search.next, () => search.selectMatch(0)]) {
      controller.verticalController.jumpTo(0);
      reveal();
      await tester.pumpAndSettle();
      expect(controller.verticalController.offset, greaterThan(1000));
    }
  });

  testWidgets('rows are as tall as the text they paint', (tester) async {
    final theme = GlazeThemes.light.copyWith(
      textStyle: const TextStyle(fontSize: 14),
    ) as GlazeThemeData;
    const code = 'one\ntwo\nthree';
    final views = <String, Widget>{
      'view': GlazeCodeView(code: code, language: dartLanguage, theme: theme),
      'block': GlazeCodeBlock(code: code, language: dartLanguage, theme: theme),
      'sliver': CustomScrollView(
        slivers: [
          SliverGlazeCode(
            highlighted: dartLanguage.highlight(code),
            theme: theme,
          ),
        ],
      ),
    };
    for (final MapEntry(key: name, value: view) in views.entries) {
      for (final ambient in [true, false]) {
        await tester.pumpWidget(
          app(
            ambient
                ? DefaultTextStyle.merge(
                    style: const TextStyle(height: 3),
                    child: view,
                  )
                : MediaQuery(
                    data: const MediaQueryData(
                      size: Size(800, 600),
                      lineHeightScaleFactorOverride: 3,
                    ),
                    child: view,
                  ),
          ),
        );
        double top(String text) =>
            tester.getTopLeft(find.text(text, findRichText: true)).dy;
        final reason = '$name, ${ambient ? 'ambient style' : 'platform'}';
        expect(top('two') - top('one'), 42, reason: reason);
        expect(top('three') - top('two'), 42, reason: reason);
      }
    }
  });

  testWidgets('code stays left to right under right-to-left', (tester) async {
    const code = 'foo(a);';
    for (final child in const [
      GlazeCodeView(code: code),
      GlazeCodeBlock(code: code, showLineNumbers: true),
      GlazeText(code),
    ]) {
      await tester.pumpWidget(app(child, direction: TextDirection.rtl));
      final text = paragraph(tester, code);
      expect(text.textDirection, TextDirection.ltr);
      if (find.byType(GlazeGutter).evaluate().isNotEmpty) {
        expect(
          tester.getTopLeft(find.byType(GlazeGutter)).dx,
          lessThan(text.localToGlobal(Offset.zero).dx),
        );
      }
    }
  });

  testWidgets('the copy button works from the keyboard', (tester) async {
    final copied = mockClipboard(tester);
    await tester.pumpWidget(app(const GlazeCodeBlock(code: 'x = 1')));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(copied, ['x = 1']);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a very narrow viewport clips instead of overflowing', (
    tester,
  ) async {
    Widget narrow(Widget child) => MaterialApp(
      home: Center(child: SizedBox(width: 30, height: 100, child: child)),
    );
    await tester.pumpWidget(narrow(const GlazeCodeView(code: 'abc')));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      narrow(const GlazeCodeBlock(code: 'abc', showLineNumbers: true)),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a changed registry re-highlights cached widgets', (
    tester,
  ) async {
    const source = '```dart\n# c\n```';
    final hashComments = LanguageRegistry.standard.fork()
      ..register(Language(name: 'dart', lexer: pythonLanguage.lexer));
    for (final build in [
      (LanguageRegistry? registry) =>
          GlazeText(source, fence: 'markdown', registry: registry),
      (LanguageRegistry? registry) => GlazeCodeBlock(
        code: source,
        fence: 'markdown',
        registry: registry,
        showHeader: false,
      ),
    ]) {
      final line = build(null) is GlazeText ? source : '# c';
      await tester.pumpWidget(app(build(null)));
      expect(colorOf(tester, line, '# c'), isNot(comment));
      await tester.pumpWidget(app(build(hashComments)));
      expect(colorOf(tester, line, '# c'), comment);
    }
  });
}
