# glaze_flutter

High-performance Flutter widgets, `TextSpan` builders, editing and streaming
controllers, virtualized code views, and `ThemeExtension` themes built on top
of [`glaze`](../glaze/README.md).

## Architecture (4 Layers)

1. **Themes (`theme_extensions_builder`)** — `GlazeThemeData`
   (`ThemeExtension`), `GlazeTokenStyles` (all 31 `TokenKind`s -> O(1)
   `TokenTable<TextStyle?>`), `GlazeGutterTheme`, `GlazeOverlayTheme`,
   `GlazeBlockTheme`, `GlazeBracketPalette`, `GlazeTheme`, and synchronous
   `const` presets (`GlazeThemes.dark`, `light`, `oneDark`, `githubDark`,
   `githubLight`, `vsCodeDark`, `vsCodeLight`).
2. **Span builder & overlays** — `GlazeSpanBuilder` with zero-closure static
   `LineRunVisitor`, plain-line fast path, adjacent coalescing, foreground-only
   ASCII space bridging, scoped rainbow brackets, horizontal `[startCol, endCol)`
   clipping, and single-pass priority `GlazeLineOverlay` merging.
3. **Controllers** — `GlazeIsolate` (adaptive sync/`Isolate.run` for `String`
   and `Uint8List`), `GlazeStreamController` (prefix fast-path chunk streaming),
   `GlazeEditingController` (minimal UTF-16 diff over `EditableSourceDocument`,
   per-line `TextSpan` memoization, frame-budgeted `catchUp`, non-polluting IME
   composing underline), and zero-`RegExp` `GlazeSearchController`.
4. **Widgets & render primitives** — `GlazeText`, `GlazeCodeBlock` (isolated
   horizontal scroll, incremental stream caching, header with vector Copy icon,
   optional line numbers), `GlazeCodeView` / `SliverGlazeCode` (virtualized
   100,000+ line rendering with `.highlighted`, `.highlighter`, `.stream`, and
   `.utf8` named constructors plus `GlazeLineDecoration` diff fills/dual line
   numbers/marks), `GlazeCodeViewController`, `GlazeLine`, `GlazeGutter` /
   `GlazeGutterGlyphs`, `GlazeHorizontalShift`, and `GlazeVirtualSelectable` /
   `GlazeSelectionController`. Low-level `RenderGlaze*` classes live in
   `package:glaze_flutter/rendering.dart`.

## Quick Start

```dart
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

// 1. Memoized inline snippet (works with or without MaterialApp theme setup).
const snippet = GlazeText('final x = 42;', fence: 'dart');

// 2. Framed Markdown code block with Copy button and optional line numbers.
const block = GlazeCodeBlock(
  code: 'fn main() {\n    println!("hi");\n}',
  fence: 'rust',
  showLineNumbers: true,
);

// 3. Virtualized code viewer for 100,000+ lines with search and selection.
Widget viewer(Highlighted snapshot, GlazeSearchController search) =>
    GlazeCodeView(highlighted: snapshot, searchController: search);

// 4. Drop-in syntax-highlighted TextField controller.
final controller = GlazeEditingController(
  text: 'final greeting = "hi";',
  language: dartLanguage,
);
```

## Theme Integration

Register `GlazeThemeData` on `ThemeData.extensions` (or wrap a subtree in
`GlazeTheme`), or omit both for automatic brightness fallback via
`context.glazeTheme`:

```dart
final custom = GlazeThemeData.fromPalette(
  brightness: Brightness.dark,
  background: const Color(0xFF101010),
  foreground: const Color(0xFFE6EDF3),
  muted: const Color(0xFF6E7681),
  border: const Color(0xFF30363D),
  accent: const Color(0xFF58A6FF),
  keyword: const Color(0xFFFF7B72),
  type: const Color(0xFFFFA657),
  function: const Color(0xFFD2A8FF),
  string: const Color(0xFFA5D6FF),
  number: const Color(0xFF79C0FF),
  comment: const Color(0xFF8B949E),
  operatorColor: const Color(0xFFFF7B72),
  property: const Color(0xFF79C0FF),
  annotation: const Color(0xFFFFA657),
  rainbowBrackets: GlazeBracketPalette.dark,
);
```
