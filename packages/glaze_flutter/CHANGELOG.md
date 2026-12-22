# Changelog

## 0.1.0

- Initial release of `glaze_flutter` companion package on top of `glaze`:
  - **Themes (`theme_extensions_builder`)**: `GlazeThemeData` (`ThemeExtension`),
    `GlazeTokenStyles` (31 `TokenKind`s with `Expando`-cached `toTable()`),
    `GlazeGutterTheme`, `GlazeOverlayTheme`, `GlazeBlockTheme`,
    `GlazeBracketPalette`, `GlazeTheme` (with `MediaQuery.maybePlatformBrightnessOf`
    fallback without `MaterialApp`), and `const` presets (`dark`, `light`,
    `oneDark`, `githubDark`, `githubLight`, `vsCodeDark`, `vsCodeLight`).
  - **Span builder & overlays**: `GlazeSpanBuilder` with zero-closure static
    `LineRunVisitor`, run coalescing, foreground-only ASCII space bridging,
    cached rainbow-bracket `TextStyle` table, zero-`String`
    `advanceHighlightedBracketDepth` / `advanceHighlighterBracketDepth`,
    horizontal clipping, and priority `GlazeLineOverlay` merging.
  - **Controllers**: `GlazeIsolate` (`highlight`, `highlightUtf8`,
    `highlightAuto`, `highlightUtf8Auto`, `searchHighlighted`),
    `GlazeStreamController`, `GlazeEditingController` (minimal UTF-16 diff,
    per-line and O(1) root `TextSpan` memoization, `searchController` and
    `overlaysForLine` integration, transient IME composing underline), and
    zero-`RegExp` `GlazeSearchController` (zero-`String` ASCII scanning and
    `setQueryAsync` isolate offload).
  - **Widgets & rendering**: `GlazeText`, `GlazeCodeBlock` (header with vector
    Copy icon and incremental O(1)-per-append stream caching), `GlazeCodeView` /
    `SliverGlazeCode` (virtualized 100,000+ line rendering, `.highlighted` /
    `.highlighter` / `.stream` / `.utf8` named constructors with mutual-exclusion
    assertions, `GlazeLineDecoration` diff fills/dual line numbers/marks,
    `RawScrollbar`, and adaptive `SelectionArea` / `SelectableRegion` / plain
    fallback), `GlazeCodeViewController` (`firstVisibleLine`, `lastVisibleLine`,
    `animateToLine`, `scrollToMatch`), `GlazeLine`, `GlazeGutter` /
    `GlazeGutterGlyphs`, `GlazeHorizontalShift`, and `GlazeVirtualSelectable` /
    `GlazeSelectionController`.
  - **Split entrypoints**: consumer API in `package:glaze_flutter/glaze_flutter.dart`
    and low-level `RenderGlaze*` classes in
    `package:glaze_flutter/rendering.dart`.
  - **Verification**: 37 unit/widget tests (including zero-`RegExp` and
    `< 32`-bit shift checks) plus `benchmark/flutter_benchmark.dart` integrated
    into `dart run tool/xtask.dart bench`.
