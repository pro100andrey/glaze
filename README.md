# glaze

Fast syntax highlighting for Dart and Flutter: 79 languages, incremental,
without regular expressions.

![Code viewer with search and bracket colors](packages/glaze_flutter/doc/images/code_view.png)

| Package | What it is |
| --- | --- |
| [`glaze`](packages/glaze/README.md) | The engine in pure Dart, with no dependencies: tokens for a string, for a large file, or for text that is being edited |
| [`glaze_flutter`](packages/glaze_flutter/README.md) | Flutter widgets on top of it: code blocks, a viewer for large files, search, diffs, and themes, without a design library |
| [`glaze_material`](packages/glaze_material/README.md) | A code editor and Material theming, built on `material_ui` |

Pure Dart:

```dart
import 'package:glaze/glaze.dart';

final code = dartLanguage.highlight('final count = 42;');
```

Flutter:

```dart
import 'package:glaze_flutter/glaze_flutter.dart';

const block = GlazeCodeBlock(code: 'final count = 42;', fence: 'dart');
```

## Development

This is a pub workspace. Run from the repository root:

| Command | What it does |
| --- | --- |
| `flutter pub get` | resolves all packages |
| `dart run tool/xtask.dart check` | checks formatting, analyzes, and runs all tests |
| `dart run tool/xtask.dart bench` | measures throughput and allocations |
| `dart run tool/xtask.dart codegen` | regenerates the theme extensions |

Rules of the code base:

- `packages/glaze` has no runtime dependencies and does not import Flutter.
- `packages/glaze_flutter/lib` imports no design library.
- No `RegExp` in `packages/*/lib/`.
- No shifts by 32 or more bits: the code also runs as JavaScript.
- Every public member has a doc comment.

[Architecture](packages/glaze/doc/architecture.md) explains how it works.
