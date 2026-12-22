import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:glaze_flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

List<String> _flutterLibDartFiles() {
  final root = Directory('lib').existsSync()
      ? Directory('lib')
      : Directory('packages/glaze_flutter/lib');
  final out = <String>[];
  for (final entity in root.listSync(recursive: true)) {
    if (entity is File && entity.path.endsWith('.dart')) {
      out.add(entity.path);
    }
  }
  out.sort();
  return out;
}

void main() {
  test(
    'packages/glaze_flutter/lib contains zero RegExp and zero >=32-bit shifts',
    () {
      final violations = <String>[];
      for (final path in _flutterLibDartFiles()) {
        final text = File(path).readAsStringSync();
        final snap = dartLanguage.highlight(text);
        for (var line = 0; line < snap.lineCount; line++) {
          final lt = snap.lineText(line);
          final runs = snap.runsOf(line);
          for (var i = 0; i < runs.length; i++) {
            final r = runs[i];
            if (r.kind == TokenKind.comment ||
                r.kind == TokenKind.docComment ||
                r.kind == TokenKind.string) {
              continue;
            }
            final slice = lt.substring(r.start, r.end);
            if (slice == 'RegExp') {
              violations.add('$path:${line + 1}: RegExp usage');
            }
            if (r.kind == TokenKind.operator &&
                (slice == '<<' || slice == '>>' || slice == '>>>') &&
                i + 1 < runs.length &&
                runs[i + 1].kind == TokenKind.number) {
              final numText = lt
                  .substring(runs[i + 1].start, runs[i + 1].end)
                  .replaceAll('_', '');
              final amount = int.tryParse(numText);
              if (amount != null && amount >= 32) {
                violations.add('$path:${line + 1}: shift by $amount');
              }
            }
          }
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    },
  );

  testWidgets('GlazeText memoizes TextSpan across unchanged parent rebuilds', (
    tester,
  ) async {
    var tick = 0;
    late StateSetter rebuild;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return Column(
              children: [
                Text('$tick'),
                const GlazeText('final x = 42;', fence: 'dart'),
              ],
            );
          },
        ),
      ),
    );
    final before = tester.widget<RichText>(
      find.descendant(
        of: find.byType(GlazeText),
        matching: find.byType(RichText),
      ),
    );
    rebuild(() => tick++);
    await tester.pump();
    final after = tester.widget<RichText>(
      find.descendant(
        of: find.byType(GlazeText),
        matching: find.byType(RichText),
      ),
    );
    expect(identical(before.text, after.text), isTrue);
  });

  testWidgets(
    'GlazeCodeBlock shows header, copies code, and streams updates',
    (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<Object?, Object?>;
              copiedText = args['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final stream = GlazeStreamController(
        fence: 'dart',
        initialText: 'final a = 1;\n',
      );
      addTearDown(stream.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GlazeCodeBlock(
              streamController: stream,
              showLineNumbers: true,
            ),
          ),
        ),
      );
      expect(find.text('dart'), findsOneWidget);

      stream.append('final b = 2;');
      await tester.pump();

      await tester.tap(find.bySemanticsLabel('Copy code'));
      await tester.pump();
      expect(copiedText, 'final a = 1;\nfinal b = 2;');
      expect(find.text('Copied'), findsOneWidget);

      // Advance past copy feedback timer so no timer stays pending.
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Copied'), findsNothing);
    },
  );

  testWidgets(
    'GlazeCodeView virtualizes 20,000 lines, selects all without gutter, '
    'shifts without rebuilding, handles gutter tap and search jump',
    (tester) async {
      final buf = StringBuffer();
      for (var i = 0; i < 20000; i++) {
        buf.write('final row$i = $i; // item $i\n');
      }
      final snap = dartLanguage.highlight(buf.toString());
      final viewController = GlazeCodeViewController();
      final selection = GlazeSelectionController(
        lineCount: snap.lineCount,
        lineTextOf: snap.lineText,
      );
      final search = GlazeSearchController()..attachHighlighted(snap);
      addTearDown(() {
        viewController.dispose();
        selection.dispose();
        search.dispose();
      });

      int? tappedLine;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 300,
              child: GlazeCodeView(
                highlighted: snap,
                controller: viewController,
                selectionController: selection,
                searchController: search,
                onLineTap: (line) => tappedLine = line,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Virtualization: only visible window + cache extent are mounted.
      final mountedLines = find.byType(GlazeLine).evaluate().length;
      expect(mountedLines, greaterThan(0));
      expect(mountedLines, lessThan(80));

      // Gutter tap invokes callback with 0-based line index.
      final firstGutter = find.byType(GlazeGutter).first;
      await tester.tap(firstGutter);
      await tester.pump();
      expect(tappedLine, 0);

      // Virtual SelectAll covers all 20,000 lines without gutter digits.
      tester
          .renderObject<RenderGlazeVirtualSelectable>(
            find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == '_GlazeVirtualSelectableBox',
            ),
          )
          .dispatchSelectionEvent(const SelectAllSelectionEvent());
      await tester.pump();
      final selected = selection.selectedText;
      expect(selected, startsWith('final row0 = 0; // item 0\n'));
      expect(selected, contains('final row19999 = 19999; // item 19999'));

      // Horizontal shift updates offset without rebuilding GlazeLine widgets.
      final lineBefore = tester.widget<GlazeLine>(find.byType(GlazeLine).first);
      viewController.horizontalController.jumpTo(40);
      await tester.pump();
      final lineAfter = tester.widget<GlazeLine>(find.byType(GlazeLine).first);
      expect(identical(lineBefore, lineAfter), isTrue);
      expect(viewController.horizontalOffset.value, 40);

      // Search jump scrolls viewport to matching line.
      search.setQuery('row15000');
      await tester.pumpAndSettle();
      expect(search.activeMatch?.line, 15000);
      expect(viewController.verticalController.offset, greaterThan(10000));
    },
  );

  testWidgets(
    'GlazeCodeView colors multi-line closing brace under oneDark without false '
    'unmatched error',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 300,
              child: GlazeCodeView(
                code: 'void main() {\n  print(1);\n}',
                language: dartLanguage,
                theme: GlazeThemes.oneDark,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final lines = tester.widgetList<GlazeLine>(find.byType(GlazeLine));
      final closingLine = lines.elementAt(2);
      expect(
        closingLine.span.style?.color,
        GlazeBracketPalette.dark.colorAt(0),
      );
      expect(
        closingLine.span.style?.color,
        isNot(GlazeBracketPalette.dark.unmatchedColor),
      );
    },
  );

  testWidgets(
    'GlazeCodeView clears selection post-frame without crashing when stream '
    'shrinks',
    (tester) async {
      final stream = GlazeStreamController(
        fence: 'dart',
        initialText: 'final a = 1;\nfinal b = 2;\nfinal c = 3;',
      );
      final selection = GlazeSelectionController(
        lineCount: 0,
        lineTextOf: (_) => '',
      );
      addTearDown(() {
        stream.dispose();
        selection.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 300,
              child: GlazeCodeView(
                streamController: stream,
                selectionController: selection,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      tester
          .renderObject<RenderGlazeVirtualSelectable>(
            find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == '_GlazeVirtualSelectableBox',
            ),
          )
          .dispatchSelectionEvent(const SelectAllSelectionEvent());
      await tester.pump();
      expect(selection.hasSelection, isTrue);

      stream.clear();
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pump();
      expect(selection.hasSelection, isFalse);
    },
  );

  test(
    'GlazeSelectionController computes contentLength and selectedContentRange '
    'across 20,000 lines with zero lineTextOf calls when lineLengthOf is set',
    () {
      var textCalls = 0;
      var lengthCalls = 0;
      final selection = GlazeSelectionController(
        lineCount: 20000,
        lineTextOf: (i) {
          textCalls++;
          return 'line$i';
        },
        lineLengthOf: (i) {
          lengthCalls++;
          return 10;
        },
      );
      addTearDown(selection.dispose);

      expect(selection.contentLength, 20000 * 11);
      // Cached repeat read does not scan lines again.
      final callsAfterFirst = lengthCalls;
      expect(selection.contentLength, 20000 * 11);
      expect(lengthCalls, callsAfterFirst);

      selection.setSelection(
        (line: 100, column: 2),
        (line: 15000, column: 5),
      );
      final range = selection.selectedContentRange!;
      expect(range.startOffset, 100 * 11 + 2);
      expect(range.endOffset, 15000 * 11 + 5);
      expect(textCalls, 0);
    },
  );

  testWidgets('GlazeCodeBlock handles maxLines: 0 safely', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: GlazeCodeBlock(
            code: 'final a = 1;\nfinal b = 2;',
            fence: 'dart',
            maxLines: 0,
            showLineNumbers: true,
          ),
        ),
      ),
    );
    expect(find.byType(GlazeGutter), findsNothing);
    expect(find.text('final a = 1;', findRichText: true), findsNothing);
  });

  testWidgets(
    'GlazeCodeView computes full horizontal width for utf8Bytes past line 200 '
    'and exposes button semantics on clickable GlazeGutter',
    (tester) async {
      final buf = StringBuffer();
      for (var i = 0; i < 450; i++) {
        buf.writeln('final short$i = $i;');
      }
      buf.writeln('final longLine = "${'x' * 300}";');
      final bytes = Uint8List.fromList(utf8.encode(buf.toString()));
      final viewController = GlazeCodeViewController();
      addTearDown(viewController.dispose);

      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 300,
                height: 300,
                child: GlazeCodeView(
                  utf8Bytes: bytes,
                  language: dartLanguage,
                  controller: viewController,
                  onLineTap: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          viewController.horizontalController.position.maxScrollExtent,
          greaterThan(1500),
        );
        expect(find.bySemanticsLabel('Line 1'), findsOneWidget);
        final node = tester.getSemantics(find.bySemanticsLabel('Line 1'));
        expect(node.flagsCollection.isButton, isTrue);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'GlazeTheme.of follows MediaQuery platformBrightness without MaterialApp',
    (tester) async {
      late GlazeThemeData darkResolved;
      late GlazeThemeData lightResolved;

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(platformBrightness: Brightness.dark),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (context) {
                darkResolved = GlazeTheme.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(darkResolved, GlazeThemes.dark);

      await tester.pumpWidget(
        MediaQuery(
          // Default platformBrightness is Brightness.light.
          data: const MediaQueryData(),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (context) {
                lightResolved = GlazeTheme.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(lightResolved, GlazeThemes.light);
    },
  );

  testWidgets(
    'GlazeCodeView.highlighted supports diff decorations, dual line numbers, '
    'and controller viewport queries',
    (tester) async {
      final buf = StringBuffer();
      for (var i = 0; i < 200; i++) {
        buf.writeln('final v$i = $i;');
      }
      final snap = dartLanguage.highlight(buf.toString());
      final controller = GlazeCodeViewController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 400,
            height: 200,
            child: GlazeCodeView.highlighted(
              snap,
              controller: controller,
              dualLineNumbers: true,
              showDiffMarks: true,
              lineDecorationOf: (line) => line == 1
                  ? const GlazeLineDecoration(
                      backgroundColor: Color(0x2200FF00),
                      gutterBackgroundColor: Color(0x3300FF00),
                      secondaryLineNumber: 1,
                      lineNumber: 2,
                      mark: '+',
                    )
                  : null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.lineCount, snap.lineCount);
      expect(controller.firstVisibleLine, 0);
      expect(controller.lastVisibleLine, greaterThan(0));

      final anim = controller.animateToLine(
        50,
        duration: const Duration(milliseconds: 50),
      );
      await tester.pumpAndSettle();
      await anim;
      expect(controller.firstVisibleLine, greaterThan(20));

      // Verify GlazeGutter receives diff metadata on line 1.
      final gutter1 = tester.widget<GlazeGutter>(
        find.byType(GlazeGutter).at(0),
      );
      expect(gutter1.markWidth, greaterThan(0));
    },
  );

  testWidgets(
    'GlazeEditingController memoizes root TextSpan across caret moves and '
    'applies search/custom overlays',
    (tester) async {
      final search = GlazeSearchController();
      final controller = GlazeEditingController(
        text: 'final alpha = 1;\nfinal beta = 2;',
        language: dartLanguage,
        theme: GlazeThemes.oneDark,
        searchController: search,
        overlaysForLine: (line) => line == 1
            ? const [
                GlazeLineOverlay(
                  start: 0,
                  end: 5,
                  style: TextStyle(decoration: TextDecoration.underline),
                  priority: GlazeOverlayPriority.diagnostic,
                ),
              ]
            : null,
      );
      search
        ..attachHighlighter(controller.highlighter)
        ..setQuery('alpha');
      addTearDown(() {
        search.dispose();
        controller.dispose();
      });

      late BuildContext captured;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              captured = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      final root1 = controller.buildTextSpan(
        context: captured,
        withComposing: true,
        style: const TextStyle(fontSize: 13),
      );
      controller.selection = const TextSelection.collapsed(offset: 4);
      final root2 = controller.buildTextSpan(
        context: captured,
        withComposing: true,
        style: const TextStyle(fontSize: 13),
      );
      expect(identical(root1, root2), isTrue);

      // Search overlay updated line 0 with active match background.
      final line0 = controller.cachedLineSpan(0)!;
      final hasSearchBg =
          line0.children?.any(
            (c) =>
                c is TextSpan &&
                c.style?.backgroundColor ==
                    GlazeThemes
                        .oneDark
                        .overlays
                        .activeSearchMatchStyle
                        .backgroundColor,
          ) ??
          false;
      expect(hasSearchBg, isTrue);

      // Custom diagnostic overlay decorated line 1.
      final line1 = controller.cachedLineSpan(1)!;
      final hasUnderline =
          line1.children?.any(
            (c) =>
                c is TextSpan &&
                c.style?.decoration == TextDecoration.underline,
          ) ??
          false;
      expect(hasUnderline, isTrue);

      // Composing underline renders transiently without replacing cached line.
      final cachedBefore = controller.cachedLineSpan(0);
      controller.value = controller.value.copyWith(
        composing: const TextRange(start: 0, end: 5),
      );
      final composingRoot = controller.buildTextSpan(
        context: captured,
        withComposing: true,
        style: const TextStyle(fontSize: 13),
      );
      expect(identical(composingRoot, root1), isFalse);
      expect(identical(controller.cachedLineSpan(0), cachedBefore), isTrue);
    },
  );

  test(
    'GlazeTokenStyles.toTable caches via Expando, GlazeSpanBuilder reuses '
    'bracket TextStyle instances, and GlazeIsolate auto/async search work',
    () async {
      // TokenTable Expando identity.
      final t1 = GlazeThemes.oneDark.tokens.toTable();
      final t2 = GlazeThemes.oneDark.tokens.toTable();
      expect(identical(t1, t2), isTrue);

      // Rainbow bracket TextStyle reuse.
      final builder = GlazeSpanBuilder(GlazeThemes.oneDark);
      final snap = dartLanguage.highlight('final x = foo(bar(a[1]), {2: 3});');
      final built = builder.buildHighlightedLineWithBrackets(snap, 0);
      final styleIds = <int>{};
      for (final child in built.span.children!) {
        if (child is TextSpan &&
            (child.text == '(' ||
                child.text == ')' ||
                child.text == '[' ||
                child.text == ']' ||
                child.text == '{' ||
                child.text == '}')) {
          styleIds.add(identityHashCode(child.style));
        }
      }
      expect(styleIds.length, lessThanOrEqualTo(3));

      // GlazeIsolate.highlightAuto & highlightUtf8Auto.
      const shebangSrc = '#!/usr/bin/env python3\nprint(1)\n';
      final autoSnap = await GlazeIsolate.highlightAuto(shebangSrc);
      expect(autoSnap.runCount, greaterThan(0));
      final autoBytes = Uint8List.fromList(utf8.encode(shebangSrc));
      final autoUtf8Snap = await GlazeIsolate.highlightUtf8Auto(autoBytes);
      expect(autoUtf8Snap.isAsciiBytesBacked, isTrue);
      expect(autoUtf8Snap.runCount, autoSnap.runCount);

      // Zero-String ASCII search & setQueryAsync isolate branch.
      final buf = StringBuffer();
      for (var i = 0; i < 200; i++) {
        buf.writeln('final entry$i = $i; // target $i');
      }
      final searchBytes = Uint8List.fromList(utf8.encode(buf.toString()));
      final searchSnap = dartLanguage.highlightUtf8(searchBytes);
      final search = GlazeSearchController()..attachHighlighted(searchSnap);
      addTearDown(search.dispose);

      await search.setQueryAsync('entry150', isolateLineThreshold: 10);
      expect(search.matches.length, 1);
      expect(search.matches.single.line, 150);
      expect(searchSnap.isAsciiBytesBacked, isTrue);
      search.setQuery('ENTRY150', caseSensitive: true);
      expect(search.matches, isEmpty);
      expect(searchSnap.isAsciiBytesBacked, isTrue);
      search.setQuery('ENTRY150', caseSensitive: false);
      expect(search.matches.length, 1);
      expect(searchSnap.isAsciiBytesBacked, isTrue);
    },
  );
}
