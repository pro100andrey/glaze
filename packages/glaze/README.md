# glaze

Fast syntax highlighting in pure Dart: 79 languages, incremental, no
dependencies.

![Code blocks in four languages and themes][blocks]

- **Fast.** Highlights millions of lines per second on one core; see
  [Benchmarks](#benchmarks).
- **Incremental.** An edit re-lexes only the lines it affects. Highlighting a
  scroll or an edit in a file of 100,000 lines costs the same as in a short one.
- **Runs everywhere.** Dart VM, AOT, JavaScript, and WebAssembly. No runtime
  dependencies and no regular expressions.
- **Accurate.** Nested languages (Markdown fences, `<script>` and `<style>`,
  JSX, string interpolation, heredocs), multi-line strings and comments.
- **UI-agnostic.** You get token kinds and offsets, and decide how to draw them.
- **HTML, ANSI, diffs, and detection.** Extra libraries write HTML and ANSI
  text, parse unified diffs, and guess the language of a text.

For Flutter widgets, themes, a code editor, and search, use
[`glaze_flutter`][flutter], which is built on this package.

## Getting started

```console
dart pub add glaze
```

Or in `pubspec.yaml`:

```yaml
dependencies:
  glaze: ^0.3.0
```

Highlight a string and read the runs of each line:

```dart
import 'package:glaze/glaze.dart';

void main() {
  final code = dartLanguage.highlight('final count = 42; // answer');
  for (var line = 0; line < code.lineCount; line++) {
    final text = code.lineText(line);
    code.forEachRun(line, (start, end, kind) {
      print('${kind.name}: ${text.substring(start, end)}');
    });
  }
}
```

```text
keyword: final
operator: =
number: 42
punctuation: ;
comment: // answer
```

## Choosing a language

Use a constant such as `dartLanguage`, or look one up by a file name, a fence
name, or a shebang line:

```dart
import 'package:glaze/glaze.dart';

void main() {
  final languages = LanguageRegistry.standard;
  print(languages.forFile('lib/app.tsx').name); // tsx
  print(languages.forFile('run', firstLine: '#!/bin/bash').name); // bash
  print(languages.named('js').name); // javascript
  print(languages.named('unknown').name); // text
}
```

When neither the name nor the first line says it, `detectLanguage` judges the
text itself:

```dart
import 'package:glaze/detect.dart';

void main() {
  final found = detectLanguage('def greet(name):\n    print(f"hi {name}")\n');
  print(found?.language.name); // python
  print(found?.method.name); // content
}
```

It is a guess: it answers `null` when nothing fits or two languages fit about
as well. Pass `fileName` when you have one.

To keep web or AOT bundles smaller, build a registry with only the lexers your
application needs, or start from `LanguageRegistry.empty` (containing only
`Language.plain`):

```dart
final minimal = LanguageRegistry.of([dartLanguage, jsonLanguage]);
```

## Large files

`Highlighter` lexes only what you read. Give it UTF-8 bytes and it does not
decode them either:

```dart
import 'dart:convert';

import 'package:glaze/glaze.dart';

void main() {
  final bytes = utf8.encode('final x = 1;\n' * 100000);
  final highlighter = Highlighter.fromUtf8(dartLanguage, bytes);
  print(highlighter.tokens(50000).first.kind); // TokenKind.keyword
}
```

A line far ahead is lexed from a guess at first. Call `catchUp` when idle to
learn the real state, and pass `onCorrected` to hear which lines to redraw.

To highlight a whole file off the main isolate, return the snapshot from
`Isolate.run`; it is a few flat arrays and cheap to send:

```dart
import 'dart:isolate';

import 'package:glaze/glaze.dart';

Future<Highlighted> highlightInBackground(String source) =>
    Isolate.run(() => dartLanguage.highlight(source));
```

## Editing

`EditableSourceDocument` holds text that changes. A `Highlighter` over it
follows every edit:

```dart
import 'package:glaze/glaze.dart';

void main() {
  final document = EditableSourceDocument('final x = 1;\nfinal y = 2;\n');
  final highlighter = Highlighter(dartLanguage, document);

  document.replaceRange(10, 11, '"one"');
  print(document.line(0)); // final x = "one";
  print(highlighter.tokens(0).map((token) => token.kind.name));
  highlighter.dispose();
}
```

## Styling tokens

`TokenTable` maps every `TokenKind` to a value of yours, such as an ANSI code, a
CSS class, or a text style:

```dart
import 'package:glaze/glaze.dart';

final colors = TokenTable<String>('0', const {
  TokenKind.keyword: '35',
  TokenKind.string: '32',
  TokenKind.comment: '90',
});

void main() {
  final code = pythonLanguage.highlight('return "hi"  # greet');
  final text = code.lineText(0);
  final out = StringBuffer();
  code.forEachRun(0, (start, end, kind) {
    out.write('\x1B[${colors[kind]}m${text.substring(start, end)}\x1B[0m');
  }, includePlain: true);
  print(out);
}
```

In a hot loop use `visitLineRuns` instead of `forEachRun`: it takes a static
function and your own state, so it allocates no closure.

## HTML

```dart
import 'package:glaze/glaze.dart';
import 'package:glaze/html.dart';

void main() {
  final code = dartLanguage.highlight('final x = 1;');
  print('<pre class="glz">\n${renderHtml(code)}</pre>');
}
```

Each run is a `span` with a class such as `glz-keyword`, or with an inline
style if you pass `styles`. `writeHtml` writes a range of lines to a
`StringSink`. The `pre` element is yours, and there are no rainbow brackets.
[`glaze_flutter`][flutter] turns its themes into the stylesheet.

## Terminal (ANSI)

```dart
import 'package:glaze/ansi.dart';
import 'package:glaze/glaze.dart';

void main() {
  final code = dartLanguage.highlight('final x = 1;');
  print(renderAnsi(code)); // uses defaultAnsiDarkStyles
}
```

`writeAnsi` writes a range of lines to a `StringSink`. Pass
`defaultAnsiLightStyles` or a custom `TokenTable<String>` (validated with
`checkAnsiSgr`); `ansiRgb`, `ansi256`, and `ansiSgr` build SGR parameter
strings. Terminal control codes in the source text are replaced by default;
pass `escapeControls: false` to pass them through. [`glaze_flutter`][flutter]
exports its themes as TrueColor ANSI tables via `toAnsiStyles`.

## Unified diffs

```dart
import 'package:glaze/diff.dart';

void main() {
  final diff = UnifiedDiff.parse(patch);
  print('${diff.language.name}: ${diff.lineCount} lines');
}
```

`UnifiedDiff.parse` parses unified diffs without regular expressions, keeps
separate lexer states for old and new lines, exposes dual line numbers and
bounded intraline spans via `changeSpanOf`, and resolves the target language
from `path` or the `+++`/`---` headers.

## Languages

79 languages, and `Language.plain` for text without highlighting:

- **Systems & Core**: `c`, `cpp`, `csharp`, `java`, `kotlin`, `groovy`,
  `swift`, `dart`, `javascript`, `typescript`, `tsx`, `rust`, `go`, `gomod`,
  `python`, `zig`, `objc`, `scala`, `solidity`, `glsl`, `wgsl`, `metal`
- **Functional & Scripting**: `ruby`, `lua`, `bash`, `elixir`, `haskell`,
  `ocaml`, `fsharp`, `reason`, `powershell`, `perl`, `r`, `julia`, `clojure`,
  `erlang`, `batch`, `starlark`
- **Data, API & Infrastructure**: `json`, `yaml`, `toml`, `ini`, `dotenv`,
  `sql`, `protobuf`, `graphql`, `hcl`, `nix`, `just`, `nginx`, `csv`, `tsv`,
  `prisma`, `kdl`
- **Low-level & Diff**: `assembly`, `ld`, `diff`
- **Web, Markup, Build & Diagnostics**: `css`, `scss` (with Less), `html`,
  `php`, `vue`, `svelte` (with Astro), `jinja` (with Twig, Nunjucks, Django,
  Liquid), `handlebars` (with Mustache), `cmake`, `dockerfile`, `makefile`,
  `meson`, `markdown`, `latex`, `typst`, `mermaid`, `dot`, `plantuml`, `http`,
  `log`, `gitignore` (with `.gitattributes` & `CODEOWNERS`)
- **Any other code**: `generic` colors comments, strings, numbers, and common
  keywords

Each one also says its comment markers, brackets, and quotes in
`Language.editing`. Something missing? Describe a language by data with
`DataLexer`, or write a lexer; see
[Custom languages](doc/custom_languages.md).

## Benchmarks

Dart AOT, 12,000 lines, one core, median of 17 benchmark runs:

| Workload | Throughput | Bandwidth |
| --- | ---: | ---: |
| `dart batch highlight (String)` | 3,689 lines/ms | 90.2 MB/s |
| `dart batch highlightUtf8 (ASCII)` | 4,633 lines/ms | 113.3 MB/s |
| `ts/jsx batch highlight` | 2,520 lines/ms | 73.8 MB/s |
| `json batch highlight` | 3,636 lines/ms | 97.1 MB/s |
| `html batch highlight` | 2,641 lines/ms | 106.3 MB/s |
| `markdown+fences batch highlight` | 4,225 lines/ms | 70.1 MB/s |
| `dart catchUp skipLine (ASCII UTF-8)` | 17,167 lines/ms | 419.7 MB/s |
| `ts/jsx catchUp skipLine (ASCII UTF-8)` | 6,410 lines/ms | 187.7 MB/s |
| `python catchUp skipLine (ASCII UTF-8)` | 9,828 lines/ms | 242.0 MB/s |
| `rust catchUp skipLine (ASCII UTF-8)` | 27,027 lines/ms | 713.3 MB/s |
| `json catchUp skipLine (ASCII UTF-8)` | 24,341 lines/ms | 650.0 MB/s |
| `html catchUp skipLine (ASCII UTF-8)` | 5,300 lines/ms | 213.3 MB/s |
| `dart Highlighter scroll (60-line window)` | 86,957 lines/ms | 2,125.7 MB/s |
| `dart visitLineRuns [20..100) horiz clip` | 22,684 lines/ms | 554.5 MB/s |
| `dart Editable edit + 60-line viewport` | 20,000 lines/ms | 488.9 MB/s |

Scrolling, catching up, and editing allocate nothing once warm. Run
`dart run tool/xtask.dart bench` in the repository to measure your machine.

## More

- [Custom languages](doc/custom_languages.md): write and register a lexer.
- [Architecture](doc/architecture.md): how tokens, states, and edits work.
- [Example](example/main.dart): snapshots, clipping, and live editing.
- [Issues](https://github.com/pro100andrey/glaze/issues): bugs and requests.

[blocks]: https://raw.githubusercontent.com/pro100andrey/glaze/main/packages/glaze_flutter/doc/images/code_blocks.png
[flutter]: https://pub.dev/packages/glaze_flutter
