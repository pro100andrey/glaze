import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// [child] in a 400 by 300 box inside a Material app.
Widget app(Widget child, {TextDirection direction = TextDirection.ltr}) =>
    MaterialApp(
      home: Scaffold(
        body: Directionality(
          textDirection: direction,
          child: Center(child: SizedBox(width: 400, height: 300, child: child)),
        ),
      ),
    );

/// The built paragraph whose whole text is [line].
RenderParagraph paragraph(WidgetTester tester, String line) => tester
    .renderObjectList<RenderParagraph>(find.byType(RichText))
    .firstWhere((p) => p.text.toPlainText() == line);

/// Color of the first run of [line] that contains [part].
Color? colorOf(WidgetTester tester, String line, [String part = '']) {
  Color? color;
  paragraph(tester, line).text.visitChildren((span) {
    if (span is TextSpan &&
        (span.text?.isNotEmpty ?? false) &&
        span.text!.contains(part)) {
      color = span.style?.color;
      return false;
    }
    return true;
  });
  return color;
}

/// Records what is written to the clipboard.
List<String> mockClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  return copied;
}
