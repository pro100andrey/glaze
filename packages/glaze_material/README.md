# glaze_material

Material for [glaze_flutter](https://pub.dev/packages/glaze_flutter), built on
[material_ui](https://pub.dev/packages/material_ui). It exports
`package:glaze_flutter/glaze_flutter.dart`, so an app needs one import.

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
    home: const Scaffold(body: GlazeCodeView(code: 'void main() {}')),
  ),
);
```
