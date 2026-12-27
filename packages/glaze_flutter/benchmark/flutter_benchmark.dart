import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('glaze_flutter zero-alloc search, bracket scan, span & cache bench', () {
    final buf100k = StringBuffer();
    for (var i = 0; i < 100000; i++) {
      buf100k.writeln('final row$i = $i; // item ($i)');
    }
    final bytes100k = utf8.encode(buf100k.toString());

    // 1. 100,000-line ASCII UTF-8 search (zero String allocations).
    final snapSearch = dartLanguage.highlightUtf8(bytes100k);
    final search = GlazeSearchController()..attachHighlighted(snapSearch);
    final swSearch = Stopwatch()..start();
    search.setQuery('row85000');
    swSearch.stop();
    expect(snapSearch.isAsciiBytesBacked, isTrue);
    expect(search.matches.length, 1);
    search.dispose();

    // 2. 100,000-line ASCII UTF-8 bracket checkpoint scan (zero Strings).
    final snapBrackets = dartLanguage.highlightUtf8(bytes100k);
    final spanBuilder = GlazeSpanBuilder(GlazeThemes.oneDark);
    var depth = 0;
    final swBrackets = Stopwatch()..start();
    for (var i = 0; i < snapBrackets.lineCount; i++) {
      depth = spanBuilder.advanceHighlightedBracketDepth(
        snapBrackets,
        i,
        depth,
      );
    }
    swBrackets.stop();
    expect(snapBrackets.isAsciiBytesBacked, isTrue);

    // 3. 12,000-line GlazeSpanBuilder with rainbow bracket TextStyle reuse.
    final buf12k = StringBuffer();
    for (var i = 0; i < 12000; i++) {
      buf12k.writeln('final v$i = foo(bar(a[$i]), {$i: "ok"});');
    }
    final snap12k = dartLanguage.highlight(buf12k.toString());
    final bracketStyleIds = <int>{};
    final swSpan = Stopwatch()..start();
    depth = 0;
    for (var i = 0; i < 12000; i++) {
      final res = spanBuilder.buildHighlightedLineWithBrackets(
        snap12k,
        i,
        initialBracketDepth: depth,
      );
      depth = res.endBracketDepth;
      final children = res.span.children;
      if (children != null) {
        for (final c in children) {
          if (c is TextSpan &&
              (c.text == '(' ||
                  c.text == ')' ||
                  c.text == '[' ||
                  c.text == ']' ||
                  c.text == '{' ||
                  c.text == '}')) {
            final st = c.style;
            if (st != null) {
              bracketStyleIds.add(identityHashCode(st));
            }
          }
        }
      }
    }
    swSpan.stop();
    expect(bracketStyleIds.length, lessThanOrEqualTo(10));

    // 4. TokenTable Expando identity cache.
    final t1 = GlazeThemes.oneDark.tokens.toTable();
    final t2 = GlazeThemes.oneDark.tokens.toTable();
    expect(identical(t1, t2), isTrue);

    final searchMs = swSearch.elapsedMicroseconds / 1000.0;
    final bracketMs = swBrackets.elapsedMicroseconds / 1000.0;
    final spanMs = swSpan.elapsedMicroseconds / 1000.0;
    stdout.writeln(
      'glaze_flutter benchmark:\n'
      '  search 100k ASCII UTF-8:   ${searchMs.toStringAsFixed(2)} ms '
      '(asciiBacked=${snapSearch.isAsciiBytesBacked})\n'
      '  brackets 100k ASCII UTF-8: ${bracketMs.toStringAsFixed(2)} ms '
      '(asciiBacked=${snapBrackets.isAsciiBytesBacked})\n'
      '  span 12k w/ rainbow:       ${spanMs.toStringAsFixed(2)} ms '
      '(${(12000 / spanMs).toStringAsFixed(0)} l/ms, '
      'distinctStyles=${bracketStyleIds.length})\n'
      '  TokenTable cached:         ${identical(t1, t2)}',
    );
  });

  testWidgets('GlazeEditingController caret move & GlazeCodeBlock stream', (
    tester,
  ) async {
    final buf2k = StringBuffer();
    for (var i = 0; i < 2000; i++) {
      buf2k.writeln('final line$i = $i;');
    }
    final editing = GlazeEditingController(
      text: buf2k.toString(),
      language: dartLanguage,
      theme: GlazeThemes.oneDark,
    );
    addTearDown(editing.dispose);

    await tester.pumpWidget(
      const MaterialApp(home: SizedBox.shrink()),
    );
    final captured = tester.element(find.byType(SizedBox).first);
    final firstSpan = editing.buildTextSpan(
      context: captured,
      withComposing: true,
      style: const TextStyle(fontSize: 13),
    );
    var identicalCount = 0;
    final swEdit = Stopwatch()..start();
    for (var i = 0; i < 500; i++) {
      editing.selection = TextSelection.collapsed(offset: i % 100);
      final next = editing.buildTextSpan(
        context: captured,
        withComposing: true,
        style: const TextStyle(fontSize: 13),
      );
      if (identical(next, firstSpan)) {
        identicalCount++;
      }
    }
    swEdit.stop();
    expect(identicalCount, 500);

    final stream = GlazeStreamController(
      fence: 'dart',
      initialText: 'void f() {\n',
    );
    addTearDown(stream.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GlazeCodeBlock(streamController: stream),
          ),
        ),
      ),
    );
    final swStream = Stopwatch()..start();
    for (var i = 0; i < 300; i++) {
      stream.append('  final x$i = $i;\n');
      await tester.pump();
    }
    swStream.stop();
    final editUs = swEdit.elapsedMicroseconds / 500.0;
    final streamMs = swStream.elapsedMicroseconds / 1000.0;
    stdout.writeln(
      '  edit 500 caret moves:      ${editUs.toStringAsFixed(2)} us/call '
      '(rootIdentical=$identicalCount/500)\n'
      '  code block 300 chunks:     ${streamMs.toStringAsFixed(2)} ms',
    );
  });

  testWidgets('GlazeEditingController layout with a range of colors', (
    tester,
  ) async {
    final buf = StringBuffer();
    for (var i = 0; i < 10000; i++) {
      buf.writeln('final row$i = foo($i, "item"); // note ($i)');
    }
    final controller = GlazeEditingController(
      text: buf.toString(),
      language: dartLanguage,
      theme: GlazeThemes.oneDark,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    final context = tester.element(find.byType(SizedBox).first);
    const style = TextStyle(fontSize: 13);
    controller.coloredLines = (first: 5000, last: 5119);
    TextSpan build() => controller.buildTextSpan(
      context: context,
      withComposing: true,
      style: style,
    );
    build();
    await tester.pumpAndSettle();

    int layout(TextSpan span) {
      final painter = TextPainter(text: span, textDirection: TextDirection.ltr);
      final watch = Stopwatch()..start();
      painter.layout(maxWidth: 800);
      watch.stop();
      painter.dispose();
      return watch.elapsedMicroseconds;
    }

    final colored = <int>[];
    final plain = <int>[];
    var runs = 0;
    for (var i = 0; i < 7; i++) {
      final at = controller.document.lineStart(5060);
      controller.value = TextEditingValue(
        text: controller.text.replaceRange(at, at, 'x'),
        selection: TextSelection.collapsed(offset: at + 1),
      );
      final ranged = build();
      runs = 0;
      ranged.visitChildren((_) {
        runs++;
        return true;
      });
      final bare = TextSpan(text: controller.text, style: style);
      // In turn, so that neither is always the one laid out first.
      if (i.isEven) {
        colored.add(layout(ranged));
        plain.add(layout(bare));
      } else {
        plain.add(layout(bare));
        colored.add(layout(ranged));
      }
    }
    colored.sort();
    plain.sort();
    final ratio = colored[colored.length >> 1] / plain[plain.length >> 1];
    stdout.writeln(
      '  layout 10k lines, 120 colored: '
      '${(colored[colored.length >> 1] / 1000).toStringAsFixed(2)} ms, '
      'without colors: '
      '${(plain[plain.length >> 1] / 1000).toStringAsFixed(2)} ms '
      '(ratio=${ratio.toStringAsFixed(2)}, spans=$runs)',
    );
    // More than one span a line, or the range was not colored.
    expect(runs, greaterThan(500));
    expect(ratio, lessThanOrEqualTo(1.5));
  });
}
