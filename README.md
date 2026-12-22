# glaze monorepo

Pub workspace hosting two packages:

- [`packages/glaze`](packages/glaze/README.md) — pure Dart, zero-runtime-dependency
  syntax highlighting engine (55 built-in languages, packed 32-bit token tape,
  hash-consed state DAG, lazy incremental `Highlighter`, flat `Highlighted`
  snapshots, zero-closure `visitLineRuns<S>`). Lexer authoring helpers live in
  `package:glaze/lexer.dart`.
- [`packages/glaze_flutter`](packages/glaze_flutter/README.md) — Flutter
  companion package (`ThemeExtension` themes generated with
  `theme_extensions_builder`, coalescing `GlazeSpanBuilder`, adaptive
  isolate/streaming/editing/search controllers, `GlazeText`, `GlazeCodeBlock`,
  virtualized `GlazeCodeView` / `SliverGlazeCode` with named constructors and
  `GlazeLineDecoration` diff support, and composable primitives
  (`GlazeGutter`, `GlazeHorizontalShift`, `GlazeVirtualSelectable`). Low-level
  `RenderGlaze*` render objects are exported separately from
  `package:glaze_flutter/rendering.dart`).

## Quick Examples

```dart
// Pure Dart (packages/glaze)
final snap = dartLanguage.highlight('final count = 42;\n');

// Flutter (packages/glaze_flutter)
const block = GlazeCodeBlock(
  code: 'final count = 42;',
  fence: 'dart',
  showLineNumbers: true,
);
```

## Verification

Run from the repository root:

- `flutter pub get` — resolve both packages in one shared lockfile.
- `dart run tool/xtask.dart check` — validate `xtask.yaml`, format check,
  `dart analyze --fatal-infos`, `glaze` tests, and `glaze_flutter` tests.
- `dart run tool/xtask.dart bench` — compiles and runs the 15-row AOT
  throughput benchmark and 13-class VM Service steady-state allocation check
  for `packages/glaze`, plus the `packages/glaze_flutter` benchmark.
- `dart run tool/xtask.dart codegen` — regenerates `theme_extensions_builder`
  outputs for `packages/glaze_flutter`.

## Hard Rules

- `packages/glaze` has **zero runtime dependencies** (no `dependencies:`
  section in `packages/glaze/pubspec.yaml`) and no Flutter imports.
- Zero `RegExp` usage in `packages/*/lib/`.
- Portable 30-bit bitwise math (zero shifts of 32 or more bits).
- `public_member_api_docs: true` across the workspace.
