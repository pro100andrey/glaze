# glaze_flutter

Code blocks, a virtualized code viewer, a highlighting `TextField` controller,
search, and themes for Flutter, built on [`glaze`][glaze]: 59 languages, pure
Dart, no regular expressions.

![Code viewer with search and bracket colors](doc/images/code_view.png)

- **Large files.** `GlazeCodeView` builds and highlights visible lines only, so
  100,000 lines scroll like 100.
- **Live text.** Typing and streamed answers re-highlight only what changed.
- **Search.** Matches in the text, next and previous, scroll to match.
- **Diffs.** Line colors, two columns of line numbers, and `+` / `−` marks.
- **Themes.** Seven presets, or yours as a `ThemeExtension`.
- **All platforms.** Android, iOS, web, Windows, macOS, and Linux.

## Getting started

```console
flutter pub add glaze_flutter
```

```dart
import 'package:glaze_flutter/glaze_flutter.dart';

const block = GlazeCodeBlock(
  code: 'fn main() {\n    println!("hi");\n}',
  fence: 'rust',
);
```

![Code blocks in four languages and themes](doc/images/code_blocks.png)

| To show | Use |
| --- | --- |
| a short snippet in text | `GlazeText` |
| a framed block with a copy button | `GlazeCodeBlock` |
| a whole file | `GlazeCodeView`, or `SliverGlazeCode` in your scroll view |
| a text field with highlighting | `GlazeEditingController` |
| text that arrives in chunks | `GlazeStreamController` |

Give a widget that takes text a `language`, a file `path`, or a Markdown `fence`
name. A snapshot, a `Highlighter`, and a stream know their language.

## View a file

```dart
import 'package:flutter/widgets.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

Widget viewer(String source) =>
    GlazeCodeView(code: source, path: 'lib/main.dart', softWrap: true);
```

To keep highlighting of a large file off the UI thread, make the snapshot with
`GlazeIsolate` and pass it to `GlazeCodeView.highlighted`:

```dart
import 'package:glaze_flutter/glaze_flutter.dart';

Future<Highlighted> load(String source) =>
    GlazeIsolate.highlight(dartLanguage, source);
```

## Search

Attach the search controller to what the view shows, then set a query:

```dart
import 'package:flutter/widgets.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

final code = dartLanguage.highlight('final a = 1;\nfinal b = a;');
final search = GlazeSearchController()..attachHighlighted(code);

Widget searchable() =>
    GlazeCodeView.highlighted(code, searchController: search);

void find() => search
  ..setQuery('a')
  ..next(); // Scrolls to the match.
```

## Edit

`GlazeEditingController` is a `TextEditingController`, so any `TextField` works:

```dart
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

final controller = GlazeEditingController(
  text: 'final greeting = "hi";',
  language: dartLanguage,
);

Widget editor() => TextField(controller: controller, maxLines: null);
```

## Stream

For text that grows, such as the answer of a language model:

```dart
import 'package:flutter/widgets.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

final stream = GlazeStreamController(fence: 'python');

Widget answer() => GlazeCodeBlock(streamController: stream);

void onChunk(String chunk) => stream.append(chunk);
```

## Show a diff

![A diff with two columns of line numbers](doc/images/diff.png)

```dart
import 'package:flutter/widgets.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

Widget diff(Highlighted code) => GlazeCodeView.highlighted(
  code,
  dualLineNumbers: true,
  showDiffMarks: true,
  lineDecorationOf: (line) => switch (line) {
    0 => const GlazeLineDecoration(
      backgroundColor: Color(0x33F85149),
      secondaryLineNumber: 1, // In the old file only.
      mark: '−',
    ),
    1 => const GlazeLineDecoration(
      backgroundColor: Color(0x3346954A),
      lineNumber: 1, // In the new file only.
      mark: '+',
    ),
    _ => GlazeLineDecoration(secondaryLineNumber: line, lineNumber: line),
  },
);
```

## Themes

Without any setup the colors are light or dark like your `ThemeData`, or like
the platform if there is none. To choose a theme, add it to your `ThemeData`:

```dart
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

final theme = ThemeData(extensions: const [GlazeThemes.githubLight]);
```

Here `ThemeData` is that of [`material_ui`][material_ui], which your app needs as
a dependency. An app on `package:flutter/material.dart` or without Material uses
`GlazeTheme`, which also sets a theme for a part of the tree:

```dart
import 'package:flutter/widgets.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

Widget themed(Widget child) =>
    GlazeTheme(data: GlazeThemes.githubLight, child: child);
```

Presets: `dark`, `light`, `oneDark`, `githubDark`, `githubLight`, `vsCodeDark`,
and `vsCodeLight`. Every widget has a `theme` parameter, too. The
[guide](doc/guide.md#your-own-theme) shows how to build your own.

## More

- [Guide](doc/guide.md): themes, selection, controllers, and behavior to know.
- [Example](example/main.dart): an app with all of the above.
- [Issues](https://github.com/pro100andrey/glaze/issues): bugs and requests.

[glaze]: https://pub.dev/packages/glaze
[material_ui]: https://pub.dev/packages/material_ui
