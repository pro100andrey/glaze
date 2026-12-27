import 'package:glaze_material/glaze_material.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(const ExampleApp());

/// An editor over a viewer, colored by the light and dark themes of the app.
class ExampleApp extends StatelessWidget {
  /// Creates the example.
  const ExampleApp({super.key});

  static const _code = r'''
void main() {
  final names = ['Ada', 'Grace'];
  for (final name in names) {
    print('Hello, $name!');
  }
}
''';

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: ThemeData(
      extensions: const [GlazeThemeExtension(GlazeThemes.githubLight)],
    ),
    darkTheme: ThemeData(
      brightness: Brightness.dark,
      extensions: const [GlazeThemeExtension(GlazeThemes.githubDark)],
    ),
    builder: (context, child) => GlazeMaterial(child: child!),
    home: Scaffold(
      appBar: AppBar(title: const Text('glaze_material')),
      body: const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: GlazeCodeField(initialText: _code, language: dartLanguage),
          ),
          Expanded(
            child: GlazeCodeView(code: _code, language: dartLanguage),
          ),
        ],
      ),
    ),
  );
}
