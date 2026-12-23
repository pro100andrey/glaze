# Changelog

## Unreleased

### Fixed

- `GlazeEditingController`: highlighting stays correct after successive edits
  and edits that change the lexer state of later lines; CRLF text keeps its
  length; search highlights and `overlaysForLine` overlays follow edits and
  shifted lines; catch-up finishes without user input; an edit during a search
  notifies listeners once.
- `GlazeSearchController`: matches follow edits made through the editing
  controller, and so does the active one; a repeated `setQueryAsync` returns the
  pending search; another edit listener may clear or dispose the search.
- Web: the package no longer imports `dart:isolate` there, so pub.dev lists it as
  a web package. `GlazeIsolate` and `setQueryAsync` do their work at once.
- `GlazeLineDecoration`: with `dualLineNumbers`, a line that has only a
  `secondaryLineNumber` (a removed one) shows no new number.
- Spans and overlays never split a surrogate pair.
- Views: code stays left to right under RTL; wide (East Asian) and styled lines
  are fully scrollable; horizontal offset follows shrinking content; the active
  match is revealed on mount and on repeated navigation; soft-wrapped rows are
  scrolled to by their measured height, and yield to the user's own scrolling;
  bracket colors and caches follow source, highlighter, and `registry` changes;
  narrow layouts clip instead of overflowing; rows are as tall as text in the
  ambient `DefaultTextStyle` and with the platform's text spacing.
- Selection: `SelectionArea` works when content appears after mount or the
  selection controller is swapped; selection handles are anchored.
- `GlazeCodeBlock`: the copy button works from the keyboard; streaming rebuilds
  and repaints only the rows around the change.

### Added

- `GlazeSearchController.revealGeneration`.

### Performance

- Search and bracket depths of a 100,000-line file take about half the time.
- `GlazeSearchController.refresh` searches only the edited lines of an
  `EditableSourceDocument`, so typing during a search no longer scans the file.
- A view over a caller's `Highlighter` measures line widths again only when the
  highlighter was edited, and only of the edited lines when it reads an
  `EditableSourceDocument`.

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
  - **Verification**: unit/widget tests (including zero-`RegExp` and
    `< 32`-bit shift checks) plus `benchmark/flutter_benchmark.dart` integrated
    into `dart run tool/xtask.dart bench`.
