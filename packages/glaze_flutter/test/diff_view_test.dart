import 'package:flutter_test/flutter_test.dart';
import 'package:glaze/diff.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:glaze_flutter/src/internal/diff_bracket_depths.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

void main() {
  testWidgets('GlazeCodeView.diff renders dual numbers, marks, and syntax', (
    tester,
  ) async {
    const patch = '''
--- a/lib/main.dart
+++ b/lib/main.dart
@@ -1,2 +1,2 @@
-final value = 1;
+final value = 2;
 return value;
''';
    final diff = UnifiedDiff.parse(patch);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 600,
            height: 400,
            child: GlazeCodeView.diff(diff, theme: GlazeThemes.githubDark),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(GlazeCodeView), findsOneWidget);
    expect(find.textContaining('final value = 1;'), findsOneWidget);
    expect(find.textContaining('final value = 2;'), findsOneWidget);

    final adapter = GlazeDiffAdapter.forTheme(diff, GlazeThemes.githubDark);
    expect(adapter.decorationOf(3)?.mark, '−');
    expect(adapter.decorationOf(3)?.secondaryLineNumber, 1);
    expect(adapter.decorationOf(3)?.lineNumber, isNull);
    expect(adapter.decorationOf(4)?.mark, '+');
    expect(adapter.decorationOf(4)?.lineNumber, 1);
    expect(adapter.overlaysOf(3), hasLength(1));
    expect(adapter.overlaysOf(4), hasLength(1));
  });

  testWidgets('GlazeCodeView.diff derives colors from ambient GlazeTheme', (
    tester,
  ) async {
    const patch = '''
--- a/lib/main.dart
+++ b/lib/main.dart
@@ -1,1 +1,1 @@
-final value = 1;
+final value = 2;
''';
    const customInserted = Color(0xFF123456);
    const customDeleted = Color(0xFF654321);
    const base = GlazeThemes.githubDark;
    final custom = base.copyWith(
      tokens: base.tokens.copyWith(
        inserted: const TextStyle(color: customInserted),
        deleted: const TextStyle(color: customDeleted),
      ),
    );
    final diff = UnifiedDiff.parse(patch);
    await tester.pumpWidget(
      MaterialApp(
        home: GlazeTheme(
          data: custom,
          child: Scaffold(
            body: SizedBox(
              width: 600,
              height: 400,
              child: GlazeCodeView.diff(diff),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final colors = tester
        .widgetList<ColoredBox>(find.byType(ColoredBox))
        .map((box) => box.color)
        .toSet();
    expect(colors, contains(customDeleted.withAlpha(0x22)));
    expect(colors, contains(customInserted.withAlpha(0x22)));
  });

  for (final dual in [true, false]) {
    testWidgets('the gutter of a diff fits its numbers, dual: $dual', (
      tester,
    ) async {
      final diff = UnifiedDiff.parse(
        '--- a/a.dart\n+++ b/a.dart\n@@ -123456,2 +123456,2 @@\n'
        '-final a = 1;\n+final a = 2;\n return a;\n',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GlazeCodeView.diff(
              diff,
              theme: GlazeThemes.githubDark,
              dualLineNumbers: dual,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final rows = tester.widgetList<GlazeGutter>(find.byType(GlazeGutter));
      expect(
        [for (final row in rows) (row.secondaryLineNumber, row.lineNumber)],
        [
          // The headers and the row after the last line break show nothing.
          (null, null),
          (null, null),
          (null, null),
          (123456, null),
          (null, 123456),
          (123457, 123457),
          (null, null),
        ],
      );
      final row = rows.first;
      final numbers = (row.width - row.markWidth) / (dual ? 2 : 1);
      expect(
        numbers,
        greaterThanOrEqualTo(
          6 * row.glyphs.digitWidth + 2 * row.horizontalPadding,
        ),
      );
    });
  }

  testWidgets('a changed bracket counts once in the bracket colors', (
    tester,
  ) async {
    const brackets = GlazeBracketPalette.dark;
    final palette = brackets.colors;
    final theme = GlazeThemes.githubDark.copyWith(rainbowBrackets: brackets);
    final diff = UnifiedDiff.parse(
      '--- a/a.dart\n+++ b/a.dart\n@@ -1,3 +1,3 @@\n'
      '-void a() {\n+void b() {\n   f[0];\n }\n'
      '@@ -9,2 +9,2 @@\n   g[0];\n }\n',
    );
    await tester.pumpWidget(app(GlazeCodeView.diff(diff, theme: theme)));
    await tester.pumpAndSettle();
    expect(colorOf(tester, 'void a() {', '{'), palette[0]);
    expect(colorOf(tester, 'void b() {', '{'), palette[0]);
    expect(colorOf(tester, '  f[0];', '['), palette[1]);
    // The second hunk does not know what is open above it.
    expect(colorOf(tester, '  g[0];', '['), palette[0]);
    for (final row in tester.widgetList<GlazeLine>(find.byType(GlazeLine))) {
      if (row.span.toPlainText() == '}') {
        row.span.visitChildren((span) {
          expect(
            span.style?.color,
            isNot(brackets.unmatchedColor),
          );
          return true;
        });
      }
    }
  });

  test('bracket depths are counted for the asked lines only', () {
    final patch = StringBuffer('--- a/a.dart\n+++ b/a.dart\n');
    for (var hunk = 0; hunk < 50; hunk++) {
      patch
        ..write('@@ -${hunk * 10 + 1},4 +${hunk * 10 + 1},4 @@\n')
        ..write(' a(() {\n-if (x) {\n+if (y) {{\n   f();\n }\n');
    }
    final diff = UnifiedDiff.parse(patch.toString());
    final builder = GlazeSpanBuilder(GlazeThemes.githubDark);

    final some = DiffBracketDepths(diff);
    expect(some.before(builder, 2 + 40 * 6 + 5), 4);
    expect(some.counted, lessThanOrEqualTo(6));

    // Any order of asking gives the same depths.
    final up = DiffBracketDepths(diff);
    final down = DiffBracketDepths(diff);
    final last = diff.lineCount - 1;
    final fromEnd = [for (var i = last; i >= 0; i--) down.before(builder, i)];
    expect(
      [for (var i = 0; i <= last; i++) up.before(builder, i)],
      fromEnd.reversed,
    );
    expect(
      [for (var i = 2; i < 8; i++) up.before(builder, i)],
      [0, 0, 2, 2, 4, 4],
    );
    expect(up.counted, lessThanOrEqualTo(diff.lineCount));
  });
}
