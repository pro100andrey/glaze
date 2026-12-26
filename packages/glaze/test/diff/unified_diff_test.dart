import 'package:glaze/diff.dart';
import 'package:glaze/glaze.dart';
import 'package:test/test.dart';

void main() {
  test('parses git diff with dual numbers, Dart syntax, and intraline', () {
    const patch = '''
diff --git a/lib/app.dart b/lib/app.dart
index 1111111..2222222 100644
--- a/lib/app.dart
+++ b/lib/app.dart
@@ -1,3 +1,3 @@ void main()
 final a = 1;
-final count = 10;
+final count = 42;
 return count;
''';
    final diff = UnifiedDiff.parse(patch);
    expect(diff.language, same(dartLanguage));
    expect(diff.oldPath, 'lib/app.dart');
    expect(diff.newPath, 'lib/app.dart');
    expect(diff.lineCount, 10);
    expect(diff.kindOf(0), DiffLineKind.header);
    expect(diff.kindOf(4), DiffLineKind.hunk);
    expect(diff.kindOf(5), DiffLineKind.context);
    expect(diff.oldLineNumber(5), 1);
    expect(diff.newLineNumber(5), 1);
    expect(diff.kindOf(6), DiffLineKind.removed);
    expect(diff.oldLineNumber(6), 2);
    expect(diff.newLineNumber(6), isNull);
    expect(diff.kindOf(7), DiffLineKind.added);
    expect(diff.oldLineNumber(7), isNull);
    expect(diff.newLineNumber(7), 2);
    // Dart syntax inside stripped diff lines.
    expect(diff.highlighted.lineText(6), 'final count = 10;');
    expect(diff.highlighted.runsOf(6).first.kind, TokenKind.keyword);
    expect(diff.highlighted.runsOf(7).first.kind, TokenKind.keyword);
    // Intraline change span covers `10` vs `42`.
    expect(diff.changeSpanOf(6), (start: 14, end: 16));
    expect(diff.changeSpanOf(7), (start: 14, end: 16));
  });

  test('treats deleted --- lines inside active hunks as removed code', () {
    const patch = '''
--- a/doc.yaml
+++ b/doc.yaml
@@ -1,2 +1,1 @@
----
 key: value
''';
    final diff = UnifiedDiff.parse(patch);
    expect(diff.language, same(yamlLanguage));
    expect(diff.kindOf(3), DiffLineKind.removed);
    expect(diff.highlighted.lineText(3), '---');
    expect(diff.kindOf(4), DiffLineKind.context);
    expect(diff.oldLineNumber(4), 2);
    expect(diff.newLineNumber(4), 1);
  });

  test('keeps old/new block-comment states separate across edits', () {
    const patch = '''
--- a/a.dart
+++ b/a.dart
@@ -1,3 +1,3 @@
-/* open comment
+final x = 1;
 final y = 2;
-*/
+final z = 3;
''';
    final diff = UnifiedDiff.parse(patch);
    // Added/context line `final y = 2;` stays code in the new stream.
    expect(diff.highlighted.runsOf(5).first.kind, TokenKind.keyword);
    // Removed `*/` closes the old stream's comment.
    expect(diff.highlighted.runsOf(6).first.kind, TokenKind.comment);
    // Next added line is still Dart keyword.
    expect(diff.highlighted.runsOf(7).first.kind, TokenKind.keyword);
  });

  test('handles omitted hunk counts, CRLF, and surrogate-safe intraline', () {
    const patch =
        '--- a/a.txt\r\n+++ b/a.txt\r\n@@ -5 +5 @@\r\n'
        '-hi 😀!\r\n+hi 🚀!\r\n\\ No newline at end of file\r\n';
    final diff = UnifiedDiff.parse(patch);
    expect(diff.kindOf(3), DiffLineKind.removed);
    expect(diff.oldLineNumber(3), 5);
    expect(diff.kindOf(4), DiffLineKind.added);
    expect(diff.newLineNumber(4), 5);
    expect(diff.kindOf(5), DiffLineKind.meta);
    final spanOld = diff.changeSpanOf(3)!;
    expect(
      diff.highlighted.lineText(3).substring(spanOld.start, spanOld.end),
      '😀',
    );
    final spanNew = diff.changeSpanOf(4)!;
    expect(
      diff.highlighted.lineText(4).substring(spanNew.start, spanNew.end),
      '🚀',
    );
  });
}
