import 'package:flutter_test/flutter_test.dart';
import 'package:glaze/diff.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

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
}
