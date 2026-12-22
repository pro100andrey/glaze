import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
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
}
