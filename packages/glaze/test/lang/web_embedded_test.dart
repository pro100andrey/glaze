import 'package:glaze/glaze.dart';
import 'package:test/test.dart';

void main() {
  test('registers all 33 built-in languages and web/build file patterns', () {
    expect(languages.length, greaterThanOrEqualTo(33));
    expect(LanguageRegistry.standard.all.length, languages.length + 1);
    expect(
      LanguageRegistry.standard.forFile('Scheme.xcscheme'),
      same(htmlLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('Dockerfile.prod'),
      same(dockerfileLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('Containerfile.dev'),
      same(dockerfileLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('BSDMakefile'),
      same(makefileLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('doc.mdx'),
      same(markdownLanguage),
    );
  });

  test('embeds JS, JSON, and CSS inside HTML documents', () {
    const html = '''
<div style="color: #ff0000"></div>
<script type="importmap">
{"imports": {"a": 1}}
</script>
<script>
const x = 42;
</script>
<style>
.box { width: 10px; }
</style>
''';
    final snap = htmlLanguage.highlight(html);
    expect(snap.runsOf(0).any((r) => r.kind == TokenKind.property), isTrue);
    expect(snap.runsOf(2).any((r) => r.kind == TokenKind.key), isTrue);
    expect(snap.runsOf(2).any((r) => r.kind == TokenKind.number), isTrue);
    expect(snap.runsOf(5).any((r) => r.kind == TokenKind.keyword), isTrue);
    expect(snap.runsOf(5).any((r) => r.kind == TokenKind.number), isTrue);
    expect(snap.runsOf(8).any((r) => r.kind == TokenKind.selector), isTrue);
    expect(snap.runsOf(8).any((r) => r.kind == TokenKind.number), isTrue);
  });

  test('resumes suspended HTML across PHP blocks', () {
    const php = '<div class="<?php echo \$cls; ?>">\n  <span>hi</span>\n</div>';
    final snap = phpLanguage.highlight(php);
    expect(snap.runsOf(0).any((r) => r.kind == TokenKind.macro), isTrue);
    expect(snap.runsOf(0).any((r) => r.kind == TokenKind.keyword), isTrue);
    expect(snap.runsOf(0).any((r) => r.kind == TokenKind.variable), isTrue);
    expect(snap.runsOf(1).any((r) => r.kind == TokenKind.tag), isTrue);
  });

  test(
    'highlights CMake brackets, Dockerfile directives, and Make recipes',
    () {
      const cmake = '#[[ bracket\ncomment ]]\nset(FOO [==[val]==])\n';
      final cSnap = cmakeLanguage.highlight(cmake);
      expect(cSnap.runsOf(1).single.kind, TokenKind.comment);
      expect(cSnap.runsOf(2).any((r) => r.kind == TokenKind.keyword), isTrue);
      expect(cSnap.runsOf(2).any((r) => r.kind == TokenKind.string), isTrue);

      const docker = '# escape=`\nFROM alpine AS base\nRUN echo ok\n';
      final dSnap = dockerfileLanguage.highlight(docker);
      expect(dSnap.runsOf(0).single.kind, TokenKind.annotation);
      expect(dSnap.runsOf(1).any((r) => r.kind == TokenKind.keyword), isTrue);
      expect(dSnap.runsOf(2).any((r) => r.kind == TokenKind.function), isTrue);

      const make = '.PHONY: all\nall: main.c\n\t@echo \$@\n';
      final mSnap = makefileLanguage.highlight(make);
      expect(mSnap.runsOf(0).any((r) => r.kind == TokenKind.keyword), isTrue);
      expect(mSnap.runsOf(1).any((r) => r.kind == TokenKind.key), isTrue);
      expect(mSnap.runsOf(2).any((r) => r.kind == TokenKind.variable), isTrue);
    },
  );

  test('embeds YAML front matter and fenced code blocks in Markdown', () {
    const md = '''
---
title: Demo
count: 3
---
# Heading
Visit <https://example.com> or <span>tag</span>.
```dart
final x = 1;
```
```unknownlang
plain code
```
''';
    final snap = markdownLanguage.highlight(md);
    expect(snap.runsOf(1).any((r) => r.kind == TokenKind.key), isTrue);
    expect(snap.runsOf(2).any((r) => r.kind == TokenKind.number), isTrue);
    expect(snap.runsOf(4).single.kind, TokenKind.markupHeading);
    expect(snap.runsOf(5).any((r) => r.kind == TokenKind.markupLink), isTrue);
    expect(snap.runsOf(5).any((r) => r.kind == TokenKind.tag), isTrue);
    expect(snap.runsOf(7).any((r) => r.kind == TokenKind.keyword), isTrue);
    expect(snap.runsOf(7).any((r) => r.kind == TokenKind.number), isTrue);
    expect(snap.runsOf(10).single.kind, TokenKind.markupCode);
  });
}
