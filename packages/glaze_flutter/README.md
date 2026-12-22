# glaze_flutter

High-performance Flutter widgets, `TextSpan` builders, editing and streaming
controllers, virtualized code views, and `ThemeExtension` themes built on top
of [`glaze`](../glaze/README.md).

## Architecture (4 Layers)

1. **Themes (`theme_extensions_builder`)** — `GlazeThemeData`
   (`ThemeExtension`), `GlazeTokenStyles` (all 31 `TokenKind`s -> `Expando`-cached
   O(1) `TokenTable<TextStyle?>`), `GlazeGutterTheme`, `GlazeOverlayTheme`,
   `GlazeBlockTheme`, `GlazeBracketPalette`, `GlazeTheme` (honors
   `MediaQuery.maybePlatformBrightnessOf` without requiring `MaterialApp`), and
   synchronous `const` presets (`GlazeThemes.dark`, `light`, `oneDark`,
   `githubDark`, `githubLight`, `vsCodeDark`, `vsCodeLight`).
2. **Span builder & overlays** — `GlazeSpanBuilder` with zero-closure static
   `LineRunVisitor`, plain-line fast path, adjacent coalescing, foreground-only
   ASCII space bridging, cached rainbow-bracket `TextStyle` table with
   zero-`String` `advanceHighlightedBracketDepth` /
   `advanceHighlighterBracketDepth`, horizontal `[startCol, endCol)` clipping,
   and single-pass priority `GlazeLineOverlay` merging.
3. **Controllers** — `GlazeIsolate` (adaptive sync/`Isolate.run` for `String`,
   `Uint8List`, `highlightAuto`, `highlightUtf8Auto`, and `searchHighlighted`),
   `GlazeStreamController` (prefix fast-path chunk streaming),
   `GlazeEditingController` (minimal UTF-16 diff over `EditableSourceDocument`,
   per-line and O(1) root `TextSpan` memoization across caret moves,
   `searchController` / `overlaysForLine` integration, frame-budgeted
   `catchUp`, non-polluting IME composing underline), and zero-`RegExp`
   `GlazeSearchController` (zero-`String` ASCII scanning plus `setQueryAsync`
   isolate offload).
4. **Widgets & render primitives** — `GlazeText`, `GlazeCodeBlock` (isolated
   horizontal scroll, O(1)-per-append incremental stream caching, header with
   vector Copy icon, optional line numbers), `GlazeCodeView` / `SliverGlazeCode`
   (virtualized 100,000+ line rendering with `.highlighted`, `.highlighter`,
   `.stream`, and `.utf8` named constructors, `GlazeLineDecoration` diff
   fills/dual line numbers/marks, `RawScrollbar`, and adaptive
   `SelectionArea` / `SelectableRegion` / plain fallback without `MaterialApp`
   or `Overlay`), `GlazeCodeViewController`, `GlazeLine`, `GlazeGutter` /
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
    GlazeCodeView.highlighted(snapshot, searchController: search);

// 4. Drop-in syntax-highlighted TextField controller.
final controller = GlazeEditingController(
  text: 'final greeting = "hi";',
  language: dartLanguage,
);
```

## Behaviour Notes

- Code surfaces are always laid out left to right, also under an RTL
  `Directionality`. Header labels follow the ambient direction.
- On the web there are no isolates: `GlazeIsolate` and
  `GlazeSearchController.setQueryAsync` run synchronously there.
- `GlazeCodeView` scrolls to the active search match when it mounts, and again
  on every `next`, `previous`, or `selectMatch`, even if the match is the same
  (`GlazeSearchController.revealGeneration`).
- `GlazeEditingController` re-runs a non-empty search query after each text
  change.
- With `softWrap`, `GlazeCodeViewController` uses the measured row heights.
  `scrollToLine` to an unbuilt line may take a few frames to settle.
- Background work (checkpoint and bracket catch-up) schedules its own frames,
  stays within a per-frame budget, and stops when done.

## Diff & Line Decorations

```dart
Widget diffViewer(
  Highlighted snapshot,
  GlazeCodeViewController controller,
) => GlazeCodeView.highlighted(
  snapshot,
  controller: controller,
  dualLineNumbers: true,
  showDiffMarks: true,
  lineDecorationOf: (line) => line == 1
      ? const GlazeLineDecoration(
          backgroundColor: Color(0x2200FF00),
          secondaryLineNumber: 1,
          lineNumber: 2,
          mark: '+',
        )
      : null,
);
```

## Benchmarks

Run `flutter test benchmark/flutter_benchmark.dart` (also executed by
`dart run tool/xtask.dart bench` from the workspace root) to verify zero-`String`
ASCII search and bracket scanning, rainbow-bracket `TextStyle` reuse,
`Expando`-cached `TokenTable` identity, O(1) `GlazeEditingController` root
`TextSpan` memoization, and incremental `GlazeCodeBlock` streaming.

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
