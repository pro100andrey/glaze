# Changelog

## 0.3.0

- 79 languages: Mermaid, Graphviz DOT, PlantUML, Typst, CSV, TSV, Prisma,
  KDL, Starlark, Metal, Jinja, and Handlebars are new.
- `LanguageRegistry.of` and `LanguageRegistry.empty` build registries with
  only the lexers an application needs, so unused built-in lexers can be
  tree-shaken.
- `Highlighter` starts with a 16-slot line cache that grows with the source,
  and `SourceDocument.fromUtf8` allocates its line cache only when non-ASCII
  lines are decoded.
- `package:glaze/ansi.dart`: `renderAnsi`, `writeAnsi`,
  `defaultAnsiDarkStyles`, `defaultAnsiLightStyles`, `ansiSgr`, `ansi256`,
  `ansiRgb`, and `checkAnsiSgr`, replacing terminal control codes in the
  source text by default.
- `package:glaze/diff.dart`: `UnifiedDiff.parse` parses unified diffs
  without regular expressions, highlights old and new lines on separate
  lexer states per hunk, unquotes C-quoted paths, and computes dual line
  numbers and bounded intraline change spans.

## 0.2.1

- A `Highlighter` of a short source takes much less memory: its token buffers
  start at 1 KB and grow with the source, where they were 64 KB from the start.

## 0.2.0

- 67 languages: Solidity, Julia, Clojure, Erlang, LaTeX, nginx, Batch, and
  `genericLanguage` for code of an unknown one are new.
- `DataLexer` and `StringDelimiter` describe a language by data.
- `package:glaze/detect.dart`: `detectLanguage` names the language of a text
  by its file name, its `#!` line, or its content.
- `package:glaze/html.dart`: `renderHtml` and `writeHtml`.
- `Language.editing` holds the comment markers, brackets, and quotes.
- `CFamilyLexer` has the flags `firstLineShebang`, `slashyStrings`, and
  `modules`.
- More files and `#!` lines are known: `.ksh`, `.npmrc`, `.gitconfig`,
  `bun.lock`, `deno.lock`, and scripts for PHP, PyPy, Swift, Kotlin, Groovy, and
  `make`. An extension wins over a lower-case file name prefix: `dockerfile.md`
  is Markdown.
- Fixes for 0.1.0: patterns such as `@(a|b)` in a Bash `case`, slashy strings in
  Groovy, code spans inside emphasis, headings, and link texts in Markdown, a
  `#!` line in C# and Kotlin scripts, `module` and `import` in C++, and `---`
  doc comments in Lua.

## 0.1.0

First release.

- Syntax highlighting in pure Dart for 59 languages, with nested ones:
  Markdown fences, `<script>` and `<style>`, JSX, string interpolation, and
  heredocs.
- `Language.highlight` makes a compact snapshot of a whole source, ready to be
  sent between isolates.
- `Highlighter` lexes only the lines you read. Over an `EditableSourceDocument`
  it follows edits and lexes again only what they affect.
- UTF-8 bytes are highlighted without decoding them first.
- `LanguageRegistry` finds a language by file name, fence name, or shebang.
- `package:glaze/lexer.dart` has all you need to add a language of your own.
- No dependencies and no regular expressions. Runs on the VM, AOT, JavaScript,
  and WebAssembly.
