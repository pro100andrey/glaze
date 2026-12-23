# Changelog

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
