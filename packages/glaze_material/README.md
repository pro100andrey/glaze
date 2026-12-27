# glaze_material

A code editor and Material theming for [`glaze_flutter`][glaze_flutter], built on
[`material_ui`][material_ui].

![A code editor with line numbers, a marked bracket pair, and a wrapped line](https://raw.githubusercontent.com/pro100andrey/glaze/main/packages/glaze_flutter/doc/images/code_field.png)

- **`GlazeCodeField`**: an editor with line numbers, bracket completion and
  matching, and keys for indent and comments.
- **`GlazeMaterial`**: colors the code widgets below it like your `ThemeData`, and
  gives `GlazeCodeView` the selection handles and the menu of Material.
- **`GlazeThemeExtension`**: a code theme in `ThemeData.extensions`.

It exports `glaze_flutter`, so one import is enough. The code blocks, the viewer,
search, diffs, and presets are described [there][glaze_flutter].

## Getting started

```console
flutter pub add glaze_material material_ui
```

Put `GlazeMaterial` into the `builder` of the app:

```dart
import 'package:glaze_material/glaze_material.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(
  MaterialApp(
    theme: ThemeData(
      extensions: const [GlazeThemeExtension(GlazeThemes.githubLight)],
    ),
    darkTheme: ThemeData(
      brightness: Brightness.dark,
      extensions: const [GlazeThemeExtension(GlazeThemes.githubDark)],
    ),
    builder: (context, child) => GlazeMaterial(child: child!),
    home: const Scaffold(
      body: GlazeCodeView(code: 'void main() {}', path: 'main.dart'),
    ),
  ),
);
```

Without a `GlazeThemeExtension` the code is light or dark like the `ThemeData`. A
`GlazeTheme` that you set wins over both, and a `GlazeSelectionScope` that you
set keeps its own menu. A part of the app with a `Theme` of its own needs its own
`GlazeMaterial` to follow it.

An app of `package:flutter/material.dart` does not need this package: see
[With Material, and without][without].

## Edit

```dart
import 'package:glaze_material/glaze_material.dart';
import 'package:material_ui/material_ui.dart';

final controller = GlazeEditingController(
  text: 'void main() {\n  print("hi");\n}\n',
  language: dartLanguage,
);

Widget editor() => GlazeCodeField(controller: controller, expands: true);
```

`controller.text` is the code; dispose the controller when you are done. The
field completes brackets and quotes, indents new lines, marks the matching
bracket, and, in a long text, colors the lines around the visible ones. To know
before you choose it:

- Tab indents and Ctrl+/ (Cmd+/ on Apple) comments. To leave the field with the
  keyboard, press Escape and then Tab.
- Like a `TextField`, it needs a `Material` above it, but no `GlazeMaterial`.
- There is no `tabSize`, and no one-line field (`maxLines: 1`).
- Your `inputFormatters` see a change before the typing formatter does.
- Fields that share one controller color everything between what they show.

`shortcuts` replaces the keys. Without Tab among them, Tab moves the focus:

```dart
import 'package:glaze_material/glaze_material.dart';
import 'package:material_ui/material_ui.dart';

Widget editor() => GlazeCodeField(
  language: dartLanguage,
  shortcuts: {
    for (final entry in GlazeCodeField.defaultShortcuts.entries)
      if (entry.value is! GlazeIndentIntent) entry.key: entry.value,
  },
);
```

## From glaze_flutter 0.3.0

`GlazeCodeField` and the theme in `ThemeData.extensions` were part of
`glaze_flutter` up to 0.3.0. Its [changelog][changelog] has the steps.

[changelog]: https://pub.dev/packages/glaze_flutter/changelog
[glaze_flutter]: https://pub.dev/packages/glaze_flutter
[material_ui]: https://pub.dev/packages/material_ui
[without]: https://pub.dev/packages/glaze_flutter#with-material-and-without
