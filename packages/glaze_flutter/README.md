# glaze_flutter

Code blocks, a virtualized code viewer, a code editor, search, and themes for
Flutter, built on [`glaze`][glaze]: 79 languages, pure Dart, no regular
expressions.

![Code viewer with search and bracket colors](https://raw.githubusercontent.com/pro100andrey/glaze/main/packages/glaze_flutter/doc/images/code_view.png)

- **Large files.** `GlazeCodeView` builds and highlights visible lines only, so
  100,000 lines scroll like 100.
- **Editor.** `GlazeCodeField` has line numbers, bracket completion and
  matching, and keys for indent and comments.
- **Live text.** Typing and streamed answers re-highlight only what changed.
- **Search.** Matches in the text, next and previous, scroll to match.
- **Diffs.** Line colors, two columns of line numbers, and `+` / `−` marks.
- **Themes.** Eight presets, VS Code color themes, or yours as a
  `ThemeExtension`.
- **All platforms.** Android, iOS, web, Windows, macOS, and Linux.

## Getting started

```console
flutter pub add glaze_flutter
```

Or in `pubspec.yaml`:

```yaml
dependencies:
  glaze_flutter: ^0.3.0
```

```dart
import 'package:glaze_flutter/glaze_flutter.dart';

const block = GlazeCodeBlock(
  code: 'fn main() {\n    println!("hi");\n}',
  fence: 'rust',
);
```

![Code blocks in four languages and themes](https://raw.githubusercontent.com/pro100andrey/glaze/main/packages/glaze_flutter/doc/images/code_blocks.png)

| To show | Use |
| --- | --- |
| a short snippet in text | `GlazeText` |
| a framed block with a copy button | `GlazeCodeBlock` |
| a whole file | `GlazeCodeView`, or `SliverGlazeCode` in your scroll view |
| code to edit | `GlazeCodeField` |
| highlighting in your own `TextField` | `GlazeEditingController` |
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

![A code editor with line numbers, a marked bracket pair, and a wrapped line](https://raw.githubusercontent.com/pro100andrey/glaze/main/packages/glaze_flutter/doc/images/code_field.png)

```dart
import 'package:flutter/widgets.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

final controller = GlazeEditingController(
  text: 'void main() {\n  print("hi");\n}\n',
  language: dartLanguage,
);

Widget editor() => GlazeCodeField(controller: controller, expands: true);
```

`controller.text` is the code; dispose the controller when you are done. It
completes brackets and quotes, indents new lines, marks the matching bracket,
and, in a long text, colors the lines around the visible ones. To know before
you choose it:

- Tab indents and Ctrl+/ (Cmd+/ on Apple) comments. To leave the field with the
  keyboard, press Escape and then Tab.
- Like a `TextField`, it needs a `Material` above it.
- There is no `tabSize`, and no one-line field (`maxLines: 1`).
- Your `inputFormatters` see a change before the typing formatter does.
- Fields that share one controller color everything between what they show.

In your own `TextField`, use the controller alone, or add the same
[typing and line commands](doc/guide.md#your-own-textfield):

```dart
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

Widget plainEditor(GlazeEditingController controller) => TextField(
  controller: controller,
  maxLines: null,
  inputFormatters: [GlazeTypingFormatter(controller)],
);
```

## Stream

For text that grows, such as the answer of a language model:

```dart
import 'package:flutter/widgets.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

final stream = GlazeStreamController(fence: 'python');

Widget answer() => GlazeCodeBlock(streamController: stream, maxHeight: 320);

void onChunk(String chunk) => stream.append(chunk);
```

Passing `maxHeight` bounds the card height, scrolls vertically, and switches to
lazy row virtualization once the line count reaches `virtualizeThreshold`.

## Show a diff

![A diff with two columns of line numbers](https://raw.githubusercontent.com/pro100andrey/glaze/main/packages/glaze_flutter/doc/images/diff.png)

```dart
import 'package:flutter/widgets.dart';
import 'package:glaze/diff.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

Widget diff(String patch) => GlazeCodeView.diff(UnifiedDiff.parse(patch));
```

`GlazeCodeView.diff` and `SliverGlazeCode.diff` highlight the target language
on separate old and new lexer states, fill dual line numbers and `+` / `−`
marks, and apply intraline change overlays through `GlazeDiffAdapter`. You can
still pass `dualLineNumbers`, `showDiffMarks`, and `lineDecorationOf` directly
on `GlazeCodeView.highlighted` for custom diff models.

## Themes

Without any setup the colors are light or dark like the `ThemeData` of
[`material_ui`][material_ui], or like the platform if there is none. To choose a
theme, add `material_ui` to your app and the theme to your `ThemeData`:

```dart
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

final theme = ThemeData(extensions: const [GlazeThemes.githubLight]);
```

The `ThemeData` of `package:flutter/material.dart` is another class, which the
widgets do not see. In such an app, and in one without Material, set the theme
with `GlazeTheme`. It also works for a part of the tree:

```dart
import 'package:flutter/material.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

Widget themed(BuildContext context, Widget child) => GlazeTheme(
  data: Theme.of(context).brightness == Brightness.dark
      ? GlazeThemes.githubDark
      : GlazeThemes.githubLight,
  child: child,
);
```

Eight presets: `oneDark`, `githubDark`, `githubLight`, `vsCodeDark`,
`vsCodeLight`, `sepia`, `highContrastDark`, and `highContrastLight`. `dark` and
`light` stand for two of them, and `GlazeThemes.byName` lists all.
`GlazeText`, `GlazeCodeBlock`, `GlazeCodeView`, `SliverGlazeCode`, and
`GlazeCodeField` have a `theme` parameter, too.

![Sepia, two high-contrast presets, and an imported VS Code theme](https://raw.githubusercontent.com/pro100andrey/glaze/main/packages/glaze_flutter/doc/images/themes.png)

`parseVsCodeTheme` reads the text of a VS Code color theme. All keywords get one
color, since there is one kind of keyword:

```dart
import 'package:glaze_flutter/glaze_flutter.dart';

GlazeThemeData imported(String json) => parseVsCodeTheme(json);
```

The [guide](doc/guide.md#your-own-theme) shows how to build your own.

## More

- [Guide](doc/guide.md): editing, token taps, tabs, themes, HTML, and behavior
  to know.
- [Example](example/main.dart): an app with all of the above.
- [Issues](https://github.com/pro100andrey/glaze/issues): bugs and requests.

[glaze]: https://pub.dev/packages/glaze
[material_ui]: https://pub.dev/packages/material_ui
