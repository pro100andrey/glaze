/// Comprehensive invariants, fuzzing, static audits, and cross-mode
/// equivalence tests covering all 79 built-in languages.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _samples = <String, String>{
  'c': '#include <stdio.h>\n/* comment */\nint main(void) { return 0; }\n',
  'cpp':
      'export module demo;\n[[nodiscard]] auto s = R"x(\nraw\n)x";\n'
      'int f() { return std::min(1, 2); }\n',
  'csharp':
      '/// <summary>Doc</summary>\n'
      'public record Item(string Name);\n'
      'var s = \$"hello {1 + 2}";\n',
  'java':
      '/** Javadoc */\npublic class A {\n'
      '  String s = """\nhello\n""";\n}\n',
  'kotlin':
      '/* outer /* inner */\nend */\n'
      'fun main() { val s = "\${1 + 2} \$x" }\n',
  'groovy':
      '#!/usr/bin/env groovy\ndef m = [a: 1]\n'
      'def s = """\n\$a.b \${m}\n"""\n',
  'swift':
      '/* a /* b */\nc */\n@MainActor struct App {\n'
      '  let s = #"hi \\#(1)"#\n}\n',
  'dart':
      '/// Doc\n/* a /* b */ c */\n'
      'final s = r"raw";\nfinal t = "\${1 + 2} \$s";\n',
  'javascript':
      '/** JSDoc */\nconst r = /a[/*]b/g;\n'
      'const el = <div className="x">{`v=\${1}`}</div>;\n',
  'typescript':
      'type Id = string | number;\n'
      'const x = <string>"hi";\n'
      'export const App = () => <span>{x}</span>;\n',
  'tsx':
      'const f = <T,>(x: T) => x as string;\n'
      'export const App = () => (\n  <Text>5 items\n  </Text>\n);\n',
  'rust':
      "/// doc\n//! inner\nfn f<'a>(s: &'a str) {\n"
      '  println!(r#"hi "# there"#);\n}\n',
  'go':
      '//go:build linux\npackage main\n'
      'func main() { s := `\nraw\n`; _ = s }\n',
  'gomod':
      'module example.com/app\ngo 1.24\nrequire (\n'
      '  example.com/lib v1.2.3 // indirect\n)\n',
  'python':
      '@dec\ndef f(x: int) -> str:\n'
      '    return rf"hi {x!r:>4}"\n'
      'match x:\n    case 1: pass\n',
  'json':
      '/* jsonc */\n{"a": -1.5e+2, "b": 0xFF, "c": [true, null, "hi\\n"]}\n',
  'yaml':
      '---\nname: glaze\ncount: 1_000\ninf: .Inf\n'
      'body: |\n  line 1\n  line 2\n',
  'toml':
      '[package]\nname = "glaze"\nnum = 0x10_20\n'
      'ts = 2026-01-02T03:04:05Z\nmulti = """\nhi\n"""\n',
  'ini':
      '[section]\n# comment\nexport FOO = "bar" # tail\n'
      'url = http://a/#b\n',
  'dotenv': 'API_KEY=secret\nMULTI="line 1\nline 2"\nPORT=8080\n',
  'sql':
      '/* a /* b */\nc */\nCREATE TABLE t (id INT PRIMARY KEY, key TEXT);\n'
      "SELECT \$\$hello\nworld\$\$, E'a\\'b';\n",
  'bash':
      '#!/usr/bin/env bash\ncat <<\'JSON\'\n{"a": 1}\nJSON\n'
      'echo "\$(expr 1 + 2)" \$HOME\n',
  'ruby':
      '=begin\ndoc\n=end\nclass A\n  def f(k: :sym)\n'
      '    "hi #{k} #{@x}"\n  end\nend\n',
  'lua':
      '--[=[\ncomment ]]\n]=]\nlocal s = [==[\nstr\n]==]\n'
      'local n = 0x1.fp+2\n',
  'assembly':
      '.text\n.globl main\nmain:\n  /* c */\n'
      '  mov rax, xmm7\n  add r8d, #42\n',
  'ld':
      '/* ld */\nENTRY(_start)\nMEMORY { RAM (rwx) : org = 0x1000, len = 64K }\n'
      'SECTIONS { .text : { *(.text) } /DISCARD/ : { *(.note) } }\n',
  'diff':
      'diff --git a/a b/a\nindex 1..2 100644\n'
      '@@ -1,2 +1,2 @@ fn()\n--- old\n+++ new\n-gone\n',
  'css': '/* css */\n.card > a:hover {\n  --c: #09f;\n  width: 100px;\n}\n',
  'scss': '// scss\n@mixin m(\$a) {\n  &:hover { width: \$a; } // end\n}\n',
  'html':
      '<!DOCTYPE html>\n<div style="color: red">\n'
      '<script type="importmap">{"a": 1}</script>\n'
      '<script>const x = 1;</script>\n'
      '<style>.a { margin: 2px; }</style>\n</div>\n',
  'php':
      '<div class="<?php echo \$c; ?>">\n<?php\n/** doc */\n'
      '\$s = "hi {\$a}";\n?>\n<span>ok</span></div>\n',
  'cmake':
      '#[[ bracket\ncomment ]]\ncmake_minimum_required(VERSION 3.20)\n'
      'set(VAR [==[hello]==] "\${OTHER}")\n',
  'dockerfile':
      '# syntax=docker/dockerfile:1\nFROM alpine AS base\n'
      'ENV A=1 B="two"\nRUN echo \$A\n',
  'makefile': '.PHONY: all\nCC := gcc\nall: main.c\n\t@echo \$(CC) \$@\n',
  'markdown':
      '---\ntitle: demo\n---\n# Title\n**bold** *it* `code` '
      '<https://example.com>\n```dart\nfinal x = 1;\n```\n',
  'zig':
      '/// Doc\nconst n: u32 = 42;\nconst @"raw" = @import("std");\n'
      'const m = \\\\multiline\n;\n',
  'objc':
      '#import <Foundation/Foundation.h>\n@interface Foo : NSObject\n'
      '- (BOOL)ok { return [@"hi" length] > 0 ? YES : NO; }\n@end\n',
  'scala':
      '/* a /* b */\nc */\n@main def run(): Unit =\n'
      '  val s = s"hi \${1 + 2}"\n',
  'glsl':
      '#version 450\nlayout(location = 0) in vec3 pos;\n'
      'void main() { gl_Position = vec4(pos, 1.0); }\n',
  'wgsl':
      '/* a /* b */\nc */\n@vertex fn main() -> @builtin(position) vec4f {\n'
      '  return vec4f(0.0, 0.0, 0.0, 1.0);\n}\n',
  'protobuf':
      'syntax = "proto3";\n// note\nmessage User {\n  string id = 1;\n}\n',
  'graphql':
      '# query\nquery GetUser(\$id: ID!) @cached {\n'
      '  user(id: \$id) { id name }\n}\n',
  'hcl':
      '# terraform\nresource "aws_s3_bucket" "b" {\n'
      '  bucket = "app-\${var.env}"\n  tag = <<-EOF\n    hi\n  EOF\n}\n',
  'nix':
      '# flake\n{ pkgs ? import <nixpkgs> {} }:\n'
      "let msg = ''\n  hi \${pkgs.name}\n''; in { inherit msg; }\n",
  'just':
      'set shell := ["bash", "-cu"]\n\nbuild target="all":\n'
      '  @echo "building {{target}}"\n',
  'elixir':
      'defmodule Demo do\n  @doc """\n  Greets.\n  """\n'
      '  def hi(name: :world), do: "hi #{name}"\nend\n',
  'haskell':
      '-- | Module doc\nmodule Demo where\n{- nested {- comment -} -}\n'
      "id' :: a -> a\nid' x = x\n",
  'ocaml': "(** Doc *)\nlet f (x : 'a) = {raw|hello|raw}\nlet p = a // b\n",
  'fsharp':
      '/// Doc\n[<Literal>]\nlet p = @"c:\\" // F# comment\n'
      'let q = """a\n"b" """ + f (*) 1\n',
  'reason':
      "/** Doc */\nlet f = (x: list('a)) => /* a /* b */ */\n"
      '  switch (x) { | [] => {js|raw|js} };\n',
  'powershell':
      '<# block #>\n\$x = "hi \$(1 + 2)"\n'
      'if (\$x -eq \$null) { Write-Host ok }\n',
  'perl': '=head1 NAME\nDemo\n=cut\nmy \$x = "hi \$y";\nFoo::bar(/abc/i);\n',
  'r':
      "#' Doc comment\nx <- r\"(raw\nline)\"\n"
      'y <- data.frame(a = 1L) |> head()\n',
  'vue':
      '<template><MyCard @click="go">{{ msg }}</MyCard></template>\n'
      '<script lang="ts">const msg: string = "hi";</script>\n'
      '<style>.card { color: red; }</style>\n',
  'svelte':
      '---\nconst title: string = "Hi";\n---\n'
      '{#if ok}<p>{title}</p>{/if}\n'
      '<script>let ok = true;</script>\n',
  'meson':
      "project('demo', 'c')\n"
      "msg = f'hi @name@'\n"
      "executable('app', 'main.c', install: true)\n",
  'http':
      '### Create user\n@host = https://example.com\n'
      'POST {{host}}/users HTTP/1.1\n'
      'Content-Type: application/json\n\n'
      '{"name": "Ada"}\n',
  'log':
      '2026-12-22T01:02:03.456Z ERROR [auth] '
      'url=https://example.com code=500 msg="denied"\n',
  'gitignore':
      '# Build output\nbuild/\n!keep.log\n**/*.dart\n[a-z]*.tmp\n'
      '*.sh text eol=lf\n*.dart @org/team\n',
  'solidity':
      '// SPDX\npragma solidity ^0.8.24;\n/** Docs\n * more\n */\n'
      '/// @title T\ncontract A {\n  /* block\n  */\n'
      '  bytes b = hex"dead";\n  string s = unicode\'é\';\n'
      '  uint256 x = 1 ether;\n}\n',
  'julia':
      '#= a #= b =#\nc =#\n"""\nDoc \$x\n"""\n'
      'f(a) = "v=\$(g(a,\n  "in \$(h(\'(\')) #= )\n =# end"))\n'
      'tail"\nc = `ls\n\$d`\nr"raw\n\$"; s = """\n\\\$(1)\n"""\n'
      "x = a' * :sym + @time [1:end] ≤ 2im\n",
  'clojure':
      '#!/usr/bin/env bb\n(ns a.b)\n(defn f\n  "Doc\n  more \\" "\n'
      '  [x] #"re\ngex" \\( \\newline)\n#_(a {:b "c\n)"} ; )\n  [d])\n'
      '#_\n"gone\ntoo"\n#_\n\nkept ::k/v \'x `(~y ~@z) @w ##Inf\n',
  'erlang':
      '#!/usr/bin/env escript\n%% @doc Doc\n%% more\n-module(m).\n'
      '-doc """\nText "q"\n""".\nf(\$a, \$\\n, \'Q a\') -> "two\n'
      'lines ~p", <<"b">>, 16#FF, ?M, #r{};\n'
      's() -> """\n  x\n  """.\n',
  'latex':
      '\\documentclass[11pt]{article}\n% c\n\\section[s]{A {b}\n \\textbf{c} \$x\$}\n'
      '\$a_1 +\n b\$ \\% \\[ \\frac{1}{2} \\] \$\$\nx\n\n'
      '\\begin{align*}\n a &= 1 \\\\\n\\end{align*}\n'
      '\\begin{minted}[x={]}]{py}\n\$ % \\x\n\\end{minted}\n'
      '\\verb|%\$| \\url{a%b} \\(y\\) ~ #1\n',
  'nginx':
      '# c\nhttp {\n  server {\n    listen 80;\n    server_name ~^w\\.(.+)\$;\n'
      '    location ~* \\.(png)\$ { expires 1h30m; }\n'
      '    if (\$a ~ "x{2}") { return 301 \$scheme://\${host}/; }\n'
      '    add_header X "two\n lines\\" \$v";\n'
      '    content_by_lua_block {\n      local t = { a = "}" } -- }\n'
      '      s = [[\n } ]]\n    }\n  }\n}\n',
  'batch':
      '@echo off\r\nsetlocal\n:: c\nREM c ^\n:top\nset "A=%~dp0" & set /a n+=1\n'
      'if not exist "%A%" (echo no %1 !n! 100%%) else goto :eof\n'
      'for /f "tokens=1,2" %%a in (\'dir /b\') do echo %%~nxa >nul 2>&1\n'
      'echo a ^\n  rem not ^\n  b\ncall :top ^^\n',
  'generic':
      '// c\r\n# c\n-- c\n;; c\n/* c\n*/ <!-- c\n--> x\n'
      'if (f(a, "s\\n", \'c\')) { x = 0xFF + .5 } // https://a.b\n'
      'don\'t stop; i--; #fff #12\n"""\ndoc\n""" """"); 🚀 если\n',
  'mermaid':
      '---\ntitle: demo\n---\n%%{init: {"theme": "dark"}}%%\n'
      'sequenceDiagram\n  actor User\n  participant API\n'
      "  User->>+API: Don't wait!<br/>#35;1\n  API-->>-User: ok\n",
  'dot':
      '# note\ndigraph G {\n  rankdir=LR;\n  a -> b [label="x"];\n'
      '  c [label=<<table>hi</table>>];\n}\n',
  'plantuml':
      "@startuml\n!include t.puml\n' c\n/' block '/\n"
      "actor U\nU -> API : Don't fail\n@enduml\n",
  'typst':
      '= Heading\n/* a /* b */ c */\n#let x = "hi"\n#set text(size: 12pt)\n'
      '\$a + b\$ *bold* _it_ <lbl> @ref\n```dart\nfinal n = 1;\n```\n',
  'csv': 'id,name,note\n1,"Ada ""L""",ok\n2,"a\nb",3\n',
  'tsv': 'id\tname\tnote\n1\t"Ada"\tok\n2\t"a\nb"\t3\n',
  'prisma':
      '/// doc\nmodel User {\n  id Int @id @default(autoincrement())\n'
      '  email String @unique\n}\n',
  'kdl':
      '// c\n/- skip\nnode key="val" (u32)1 {\n  raw #"a "b""#\n'
      '  flag #true\n}\n',
  'starlark':
      '# build\nload("@rules//defs.bzl", "lib")\n'
      'bazel_dep(name = "rules", version = "1.0")\n'
      'def f(x):\n    return glob(["*.c"])\n',
  'metal':
      '#include <metal_stdlib>\nusing namespace metal;\n'
      'kernel void add(device const float4* a [[buffer(0)]]) {\n'
      '  half4 v = half4(a[0]);\n}\n',
  'jinja':
      '{# comment #}\n<div class="x">\n{% if ok %}\n'
      '  <p>{{ name | upper }}</p>\n{% endif %}\n</div>\n',
  'handlebars':
      '{{!-- comment --}}\n\\{{ lit }}\n<ul>\n'
      '  {{#each items}}<li>{{@index}} {{this}}</li>{{/each}}\n</ul>\n',
};

const _unicodeChunks = <String>[
  'п',
  'λ',
  'Д',
  '🚀',
  'a',
  'Z',
  '_',
  '0',
  ' ',
  '\t',
  '\n',
  '\r\n',
  '"',
  "'",
  '`',
  r'\',
  r'$',
  '{',
  '}',
  '(',
  ')',
  '#',
  '/',
  '*',
  '<',
  '>',
  '-',
  ':',
  '|',
  '"""',
  "'''",
  '/*',
  '*/',
  r'${',
  '---',
];

const _alphabet =
    'aZ_09 \t\n\r\n\'"`\$\\{}[]()#:-*/<>|&;=@!?.,~%^+rfbu#!---``` '
    '<<EOF\n\${"""\'\'\'/*//**/<!--';

String? _checkInvariants(
  Language lang,
  String source, {
  bool checkEdits = true,
  bool checkAsciiUtf8 = true,
}) {
  final doc = SourceDocument.fromString(source);
  final batch = lang.highlight(source);
  final inc = Highlighter(lang, doc);
  final states = StateTable();
  final sFull = TokenScanner('', states);
  final sSkip = TokenScanner('', states)..skipTokens = true;
  final sAgain = TokenScanner('', states);
  var state = StateId.root;
  final startStates = <StateId>[];
  final endStates = <StateId>[];

  for (var i = 0; i < doc.lineCount; i++) {
    startStates.add(state);
    final lineText = doc.line(i);
    doc
      ..feedScanner(sFull, i, first: i == 0)
      ..feedScanner(sSkip, i, first: i == 0);
    final nextFull = lang.lexer.lexLine(sFull, state);
    final nextSkip = lang.lexer.skipLine(sSkip, state);
    if (nextSkip != nextFull) {
      return 'line $i: skipLine state $nextSkip != lexLine state $nextFull';
    }
    final packed = sFull.packed;
    var pos = 0;
    var lastKind = -1;
    for (var t = 0; t < packed.count; t++) {
      final end = packed.tokenEnd(t);
      final kind = packed.tokenKindIndex(t);
      if (end <= pos) {
        return 'line $i: non-increasing token end $end after $pos';
      }
      if (end > sFull.length) {
        return 'line $i: token end $end > line length ${sFull.length}';
      }
      if (kind == lastKind) {
        return 'line $i: adjacent duplicate TokenKind index $kind at $pos';
      }
      pos = end;
      lastKind = kind;
    }
    // Determinism check.
    doc.feedScanner(sAgain, i, first: i == 0);
    final againState = lang.lexer.lexLine(sAgain, state);
    if (againState != nextFull || sAgain.packedCount != packed.count) {
      return 'line $i: non-deterministic lexing';
    }
    for (var t = 0; t < packed.count; t++) {
      if (sAgain.packed.arena[t] != packed.arena[t]) {
        return 'line $i: non-deterministic packed word $t';
      }
    }
    // Highlighted vs Highlighter parity.
    final bTok = batch.lineTokens(i);
    final hTok = inc.lineTokens(i);
    if (bTok.count != hTok.count) {
      return 'line $i: Highlighted count ${bTok.count} != Highlighter '
          '${hTok.count}';
    }
    for (var t = 0; t < bTok.count; t++) {
      if (bTok.arena[bTok.offset + t] != hTok.arena[hTok.offset + t]) {
        return 'line $i: Highlighted/Highlighter mismatch at token $t '
            '($lineText)';
      }
    }
    endStates.add(nextFull);
    state = nextFull;
  }

  // Mid-file resumption check.
  if (doc.lineCount >= 2) {
    final from = doc.lineCount ~/ 2;
    var resumed = startStates[from];
    for (var i = from; i < doc.lineCount; i++) {
      doc.feedScanner(sFull, i, first: i == 0);
      resumed = lang.lexer.lexLine(sFull, resumed);
      if (resumed != endStates[i]) {
        return 'resumed at line $from: line $i state mismatch';
      }
    }
  }

  // Pure-ASCII UTF-8 zero-string check.
  if (checkAsciiUtf8 && doc.isAscii) {
    final bytes = utf8.encode(source);
    final utf8Batch = lang.highlightUtf8(bytes);
    if (utf8Batch.runCount != batch.runCount) {
      return 'UTF-8 batch runCount mismatch';
    }
    final utf8Doc = SourceDocument.fromUtf8(bytes);
    final utf8H = Highlighter(lang, utf8Doc)..catchUp(1000);
    for (var i = 0; i < utf8Doc.lineCount; i++) {
      final ut = utf8H.lineTokens(i);
      final bt = batch.lineTokens(i);
      if (ut.count != bt.count) {
        return 'line $i: UTF-8 Highlighter token count mismatch';
      }
      for (var t = 0; t < ut.count; t++) {
        if (ut.arena[ut.offset + t] != bt.arena[bt.offset + t]) {
          return 'line $i: UTF-8 Highlighter token word mismatch at $t';
        }
      }
    }
    if (utf8Doc.linesMade != 0) {
      return 'ASCII UTF-8 materialized ${utf8Doc.linesMade} line strings';
    }
    if (utf8H.linesSliced != 0) {
      return 'ASCII UTF-8 scanner sliced ${utf8H.linesSliced} strings';
    }
  }

  // Incremental edit convergence check.
  if (checkEdits && doc.lineCount >= 3) {
    final editable = EditableSourceDocument(source);
    final h = Highlighter(lang, editable);
    final start = doc.lineCount ~/ 3;
    final removeEnd = editable.lineStart(start + 1);
    final removeStart = editable.lineStart(start);
    editable.replaceRange(removeStart, removeEnd, '/* edited */\n');
    final expected = lang.highlight(editable.text);
    for (var i = 0; i < expected.lineCount; i++) {
      final got = h.lineTokens(i);
      final want = expected.lineTokens(i);
      if (got.count != want.count) {
        return 'edit line $i: token count mismatch';
      }
      for (var t = 0; t < got.count; t++) {
        if (got.arena[got.offset + t] != want.arena[want.offset + t]) {
          return 'edit line $i: token word mismatch at $t';
        }
      }
    }
    h.dispose();
  }
  return null;
}

List<String> _libDartFiles() {
  final out = <String>[];
  final root = Directory('lib').existsSync()
      ? Directory('lib')
      : Directory('packages/glaze/lib');
  for (final entity in root.listSync(recursive: true)) {
    if (entity is File && entity.path.endsWith('.dart')) {
      out.add(entity.path);
    }
  }
  out.sort();
  return out;
}

void main() {
  test('registers all 79 built-in languages', () {
    expect(languages.length, 79);
    expect(LanguageRegistry.standard.all.length, 80);
    expect(
      {for (final l in languages) l.name},
      _samples.keys.toSet(),
    );
  });

  test('lib/ contains zero RegExp references and zero >= 32-bit shifts', () {
    final violations = <String>[];
    for (final path in _libDartFiles()) {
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
            violations.add('${p.relative(path)}:${line + 1}: RegExp usage');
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
              violations.add(
                '${p.relative(path)}:${line + 1}: shift by $amount',
              );
            }
          }
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('every language file defines skipLine or extends CFamilyLexer', () {
    final missing = <String>[];
    for (final path in _libDartFiles()) {
      if (!path.contains('${p.separator}lang${p.separator}')) {
        continue;
      }
      final text = File(path).readAsStringSync();
      if (!text.contains('skipLine(') &&
          !text.contains('extends CFamilyLexer')) {
        missing.add(p.relative(path));
      }
    }
    expect(missing, isEmpty, reason: missing.join('\n'));
  });

  for (final lang in languages) {
    final sample = _samples[lang.name]!;
    group(lang.name, () {
      test('fixture and truncations satisfy all invariants', () {
        expect(_checkInvariants(lang, sample), isNull);
        final rng = Random(lang.name.hashCode & 0xFFFF);
        for (var k = 0; k < 20; k++) {
          final cut = sample.substring(0, rng.nextInt(sample.length));
          final err = _checkInvariants(lang, cut, checkEdits: false);
          expect(err, isNull, reason: 'cut ${cut.length}: $err');
        }
      });

      test('1,500 random fuzz inputs satisfy all invariants', () {
        final rng = Random((lang.name.hashCode & 0xFFFF) + 77);
        for (var n = 0; n < 1500; n++) {
          final len = rng.nextInt(120);
          final source = String.fromCharCodes([
            for (var i = 0; i < len; i++)
              _alphabet.codeUnitAt(rng.nextInt(_alphabet.length)),
          ]);
          final err = _checkInvariants(lang, source);
          expect(err, isNull, reason: 'fuzz #$n: $err');
        }
      });

      test('200 mixed-Unicode fuzz inputs satisfy all invariants', () {
        final rng = Random((lang.name.hashCode & 0xFFFF) + 313);
        final buf = StringBuffer();
        for (var n = 0; n < 200; n++) {
          buf.clear();
          final parts = rng.nextInt(32);
          for (var i = 0; i < parts; i++) {
            buf.write(_unicodeChunks[rng.nextInt(_unicodeChunks.length)]);
          }
          final err = _checkInvariants(
            lang,
            buf.toString(),
            checkAsciiUtf8: false,
          );
          expect(err, isNull, reason: 'unicode fuzz #$n: $err');
        }
      });
    });
  }
}
