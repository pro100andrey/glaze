import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const GlazeExampleApp());
}

/// Interactive demo showcasing `GlazeText`, `GlazeCodeBlock`, `GlazeCodeView`,
/// `GlazeSearchController`, `GlazeStreamController`, and the
/// `GlazeEditingController` of a `TextField`.
final class GlazeExampleApp extends StatefulWidget {
  /// Creates the example app.
  const GlazeExampleApp({super.key});

  @override
  State<GlazeExampleApp> createState() => _GlazeExampleAppState();
}

class _GlazeExampleAppState extends State<GlazeExampleApp> {
  var _dark = true;
  var _tapped = 'Tap a token of the large file';
  final _search = GlazeSearchController();
  final _stream = GlazeStreamController(
    fence: 'dart',
    initialText: 'void greet(String name) {\n',
  );
  final _editing = GlazeEditingController(
    text: 'final greeting = "Hello, glaze_flutter!";\nprint(greeting);\n',
    language: dartLanguage,
  );
  late final Highlighted _largeSnapshot = dartLanguage.highlight(_buildLarge());

  static String _buildLarge() {
    final buf = StringBuffer();
    for (var i = 0; i < 50000; i++) {
      buf.writeln('final line$i = ${i * 2}; // generated row $i');
    }
    return buf.toString();
  }

  @override
  void initState() {
    super.initState();
    _search.attachHighlighted(_largeSnapshot);
  }

  @override
  void dispose() {
    _search.dispose();
    _stream.dispose();
    _editing.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = _dark ? GlazeThemes.oneDark : GlazeThemes.githubLight;
    return MaterialApp(
      theme: ThemeData(
        brightness: _dark ? Brightness.dark : Brightness.light,
      ),
      builder: (context, child) => GlazeTheme(
        data: theme,
        child: GlazeSelectionScope(
          builder: (context, child) => SelectionArea(child: child),
          child: child!,
        ),
      ),
      home: Scaffold(
        appBar: AppBar(
          title: const Text('glaze_flutter demo'),
          actions: [
            TextButton(
              onPressed: () => setState(() => _dark = !_dark),
              child: Text(_dark ? 'Light' : 'Dark'),
            ),
            TextButton(
              onPressed: () => _stream.append("  print('chunk');\n"),
              child: const Text('Stream'),
            ),
            TextButton(
              onPressed: () => _search.setQuery('line4200'),
              child: const Text('Find 4200'),
            ),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              const GlazeText('const pi = 3.14159;', fence: 'dart'),
              GlazeCodeBlock(
                streamController: _stream,
                showLineNumbers: true,
                tabSize: 4,
              ),
              TextField(
                controller: _editing,
                style: theme.textStyle,
                maxLines: 6,
              ),
              Text(_tapped),
              Expanded(
                child: GlazeCodeView.highlighted(
                  _largeSnapshot,
                  searchController: _search,
                  onTokenTap: (token) => setState(
                    () => _tapped = '${token.kind.name}: ${token.text}',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
