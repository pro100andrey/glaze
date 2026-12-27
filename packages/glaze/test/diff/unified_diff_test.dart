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

  test('oldPath and newPath are the two paths of the first file', () {
    const added = '--- /dev/null\n+++ b/new.dart\n@@ -0,0 +1 @@\n+a\n';
    const removed = '--- a/gone.dart\n+++ /dev/null\n@@ -1 +0,0 @@\n-a\n';
    const edited = '--- a/old.py\n+++ b/old.py\n@@ -1 +1 @@\n-a\n+b\n';
    var diff = UnifiedDiff.parse('$added$edited');
    expect((diff.oldPath, diff.newPath), (null, 'new.dart'));
    diff = UnifiedDiff.parse('$removed$edited');
    expect((diff.oldPath, diff.newPath), ('gone.dart', null));
    expect(diff.maxLineNumber, 1);
  });

  test('paths stay null for a first file without --- and +++ lines', () {
    const text =
        'diff --git a/a.dart b/a.dart\nindex 1..2 100644\n'
        '--- a/a.dart\n+++ b/a.dart\n@@ -1 +1 @@\n-a\n+b\n';
    const binary =
        'diff --git a/i.png b/i.png\nindex 1..2 100644\n'
        'Binary files a/i.png and b/i.png differ\n';
    const renamed =
        'diff --git a/x b/y\nsimilarity index 100%\n'
        'rename from x\nrename to y\n';
    (String?, String?) paths(String patch) {
      final diff = UnifiedDiff.parse(patch);
      return (diff.oldPath, diff.newPath);
    }

    expect(paths('$binary$text'), (null, null));
    expect(paths('$renamed$text'), (null, null));
    expect(paths('$text$binary'), ('a.dart', 'a.dart'));
    // A mail before the patch is no file, and Subversion names a file twice.
    expect(paths('Subject: x\n\nBinary files matter\n---\n$text'), (
      'a.dart',
      'a.dart',
    ));
    expect(paths('Index: a.dart\n=====\n$text'), ('a.dart', 'a.dart'));
    // The color of the text file does not depend on them.
    expect(UnifiedDiff.parse('$binary$text').language, same(dartLanguage));
  });

  test('maxLineNumber is the largest number of either file', () {
    const far = '@@ -98,2 +7,2 @@\n-a\n+b\n c\n';
    const near = '@@ -5 +5 @@\n-a\n+b\n';
    expect(UnifiedDiff.parse('--- a/a\n+++ b/a\n$far$near').maxLineNumber, 99);
    expect(UnifiedDiff.parse('no patch').maxLineNumber, 0);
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

  test('resets block-comment state at hunk boundaries', () {
    const patch = '''
--- a/app.dart
+++ b/app.dart
@@ -1,2 +1,2 @@
-/* unclosed comment in hunk 1
+final a = 1;
 /* still unclosed
@@ -10,2 +10,2 @@
-final b = 2;
+final b = 3;
 return b;
''';
    final diff = UnifiedDiff.parse(patch);
    expect(diff.kindOf(6), DiffLineKind.hunk);
    expect(diff.highlighted.runsOf(7).first.kind, TokenKind.keyword);
    expect(diff.highlighted.runsOf(8).first.kind, TokenKind.keyword);
    expect(diff.highlighted.runsOf(9).first.kind, TokenKind.keyword);
  });

  test('isolates languages in multi-file diff without diff --git', () {
    const patch = '''
--- a/script.py
+++ b/script.py
@@ -1,2 +1,2 @@
-def greet():
+def hello():
     return 1
--- a/schema.sql
+++ b/schema.sql
@@ -1,1 +1,1 @@
-SELECT 1;
+SELECT 2;
''';
    final diff = UnifiedDiff.parse(patch);
    expect(diff.language, same(pythonLanguage));
    expect(diff.highlighted.runsOf(3).first.kind, TokenKind.keyword);
    expect(diff.highlighted.runsOf(4).first.kind, TokenKind.keyword);
    // `return` stays a Python keyword and is not re-tagged as SQL.
    expect(diff.highlighted.runsOf(5).first.kind, TokenKind.keyword);
    // SQL lines highlight as SQL.
    expect(diff.highlighted.runsOf(9).first.kind, TokenKind.keyword);
    expect(diff.highlighted.runsOf(10).first.kind, TokenKind.keyword);
  });

  test('unquotes C-quoted git diff paths including spaces and UTF-8', () {
    const patch = r'''
diff --git "a/dir/my file \303\251.dart" "b/dir/my file \303\251.dart"
--- "a/dir/my file \303\251.dart"
+++ "b/dir/my file \303\251.dart"
@@ -1,1 +1,1 @@
-final x = 1;
+final x = 2;
''';
    final diff = UnifiedDiff.parse(patch);
    expect(diff.oldPath, 'dir/my file é.dart');
    expect(diff.newPath, 'dir/my file é.dart');
    expect(diff.language, same(dartLanguage));
    expect(diff.highlighted.runsOf(4).first.kind, TokenKind.keyword);
  });

  test('pairs intraline diff spans across No newline meta line', () {
    const patch = r'''
--- a/a.dart
+++ b/a.dart
@@ -1,1 +1,1 @@
-final count = 10;
\ No newline at end of file
+final count = 42;
''';
    final diff = UnifiedDiff.parse(patch);
    expect(diff.kindOf(4), DiffLineKind.meta);
    expect(diff.changeSpanOf(3), (start: 14, end: 16));
    expect(diff.changeSpanOf(5), (start: 14, end: 16));
  });
}
