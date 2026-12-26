import 'package:glaze/glaze.dart';
import 'package:test/test.dart';

void main() {
  final registry = LanguageRegistry.standard;

  void expectFiles(Map<String, String> files) {
    for (final MapEntry(key: path, value: name) in files.entries) {
      expect(registry.byFile(path)?.name, name, reason: path);
    }
  }

  test('a known extension beats a prefix in lower case', () {
    expectFiles({
      'x/dockerfile.dart': 'dart',
      'containerfile.md': 'markdown',
      '.env.json': 'json',
      'a/.env.d.ts': 'typescript',
    });
  });

  test('a capitalized prefix beats a known extension', () {
    expectFiles({
      'Dockerfile.go': 'dockerfile',
      r'a\Containerfile.md': 'dockerfile',
      'DOCKERFILE.json': 'dockerfile',
    });
  });

  test('a prefix takes what no extension knows', () {
    expectFiles({
      'Dockerfile.dev': 'dockerfile',
      'dockerfile.prod': 'dockerfile',
      'containerfile.ci': 'dockerfile',
      '.env.local': 'dotenv',
      '.ENV.local': 'dotenv',
    });
  });

  test('an exact name beats a prefix and an extension', () {
    final own = Language(
      name: 'own',
      lexer: Language.plain.lexer,
      fileNames: const ['dockerfile.json', 'Own.dart'],
    );
    final fork = registry.fork()..register(own);
    expect(fork.byFile('dockerfile.json'), same(own));
    expect(fork.byFile('Dockerfile.json'), same(own));
    expect(fork.byFile('own.dart'), same(own));
  });

  test('lock files and dot files are known by name', () {
    expectFiles({
      'deno.lock': 'json',
      'bun.lock': 'json',
      'Pipfile.lock': 'json',
      'Pipfile': 'toml',
      '.npmrc': 'ini',
      'home/.gitconfig': 'ini',
    });
  });

  test('a shebang names the language', () {
    for (final MapEntry(key: line, value: name) in {
      '#!/usr/bin/env dart': 'dart',
      '#!/usr/bin/env -S dart run': 'dart',
      '#!/usr/bin/env swift': 'swift',
      '#!/usr/bin/make -f': 'makefile',
      '#!/usr/bin/env -S gmake -f': 'makefile',
      '#! /usr/local/bin/python3.12 -u': 'python',
      '#!/usr/bin/env php': 'php',
      '#!/usr/bin/php8.3': 'php',
      '#!/usr/bin/env pypy': 'python',
      '#!/usr/bin/env pypy3': 'python',
    }.entries) {
      expect(registry.byShebang(line)?.name, name, reason: line);
    }
  });

  test('a fence name names the language', () {
    for (final MapEntry(key: fence, value: name) in {
      'node': 'javascript',
      'rake': 'ruby',
      'gemspec': 'ruby',
      'podspec': 'ruby',
      'mermaid': 'mermaid',
      'mmd': 'mermaid',
      'dot': 'dot',
      'graphviz': 'dot',
      'puml': 'plantuml',
      'typ': 'typst',
      'csv': 'csv',
      'tsv': 'tsv',
      'prisma': 'prisma',
      'kdl': 'kdl',
      'bzl': 'starlark',
      'msl': 'metal',
      'j2': 'jinja',
      'hbs': 'handlebars',
    }.entries) {
      expect(registry.byName(fence)?.name, name, reason: fence);
    }
  });

  test('new language extensions and file names resolve', () {
    expectFiles({
      'docs/flow.mmd': 'mermaid',
      'docs/flow.mermaid': 'mermaid',
      'graph.gv': 'dot',
      'seq.puml': 'plantuml',
      'paper.typ': 'typst',
      'data.csv': 'csv',
      'data.tsv': 'tsv',
      'schema.prisma': 'prisma',
      'config.kdl': 'kdl',
      'BUILD.bazel': 'starlark',
      'MODULE.bazel': 'starlark',
      'shader.metal': 'metal',
      'page.html.j2': 'jinja',
      'card.hbs': 'handlebars',
    });
  });

  test('markdown embeds mermaid fenced code blocks', () {
    final snap = markdownLanguage.highlight(
      '```mermaid\nsequenceDiagram\n  Alice->>Bob: hi\n```\n',
    );
    expect(snap.runsOf(1).first.kind, TokenKind.keyword);
    expect(
      snap.runsOf(2).any((r) => r.kind == TokenKind.operator),
      isTrue,
    );
  });
}
