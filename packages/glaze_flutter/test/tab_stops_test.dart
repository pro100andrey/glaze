import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

const _mark = TextStyle(backgroundColor: Color(0xFF112233));

/// [text] with every tab as spaces to the next stop, one unit at a time: the
/// plain way, to check the fast one against.
String _expanded(String text, int tabSize) {
  final out = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    if (text[i] == '\t') {
      do {
        out.write(' ');
      } while (out.length % tabSize != 0);
    } else {
      out.write(text[i]);
    }
  }
  return out.toString();
}

/// The text of the parts of [span] that have the overlay's background.
String _marked(TextSpan span) {
  final out = StringBuffer();
  span.visitChildren((child) {
    if (child is TextSpan &&
        child.style?.backgroundColor == _mark.backgroundColor) {
      out.write(child.text);
    }
    return true;
  });
  return out.toString();
}

GlazeSpanBuilder _builder([int tabSize = 4]) =>
    GlazeSpanBuilder(GlazeThemes.oneDark, tabSize: tabSize);

void main() {
  const lines = [
    '',
    '\t',
    '\t\t\t',
    'a\tb',
    'abcd\te',
    '\tif (a) {\t// b\t}',
    'ab\t\tc\t',
    'x = "\t"; // \t\r',
    '\t😀\tz',
    'no tabs (here)',
  ];

  test('a span has spaces to the next stop, whatever cuts it', () {
    for (final tabSize in [1, 2, 4, 8]) {
      final builder = _builder(tabSize);
      for (final line in lines) {
        final snap = dartLanguage.highlight(line);
        final expected = _expanded(line, tabSize);
        for (final span in [
          builder.buildLine(line, LineTokens.empty),
          builder.buildHighlightedLine(snap, 0, lineText: line),
          builder.buildHighlightedLine(
            snap,
            0,
            lineText: line,
            bridgeSpaces: false,
            overlays: [
              if (line.length > 2)
                GlazeLineOverlay(
                  start: 1,
                  end: line.length - 1,
                  style: _mark,
                ),
            ],
          ),
        ]) {
          expect(
            span.toPlainText(),
            expected,
            reason: '$tabSize ${line.codeUnits}',
          );
        }
      }
    }
  });

  test('a clip takes source columns and keeps the stops of the line', () {
    const line = 'ab\tc\t(d)\te';
    final builder = _builder();
    final stops = GlazeTabStops(builder.tabSize);
    final whole = stops.drawnText(line);
    expect(whole, 'ab  c   (d) e');
    for (var from = 0; from <= line.length; from++) {
      for (var to = from; to <= line.length; to++) {
        final span = builder.buildHighlightedLine(
          dartLanguage.highlight(line),
          0,
          startCol: from,
          endCol: to,
        );
        expect(
          span.toPlainText(),
          whole.substring(
            stops.drawnColumn(line, from),
            stops.drawnColumn(line, to),
          ),
          reason: '$from-$to',
        );
      }
    }
  });

  test('an overlay takes source columns', () {
    final builder = _builder();
    String marked(int start, int end) => _marked(
      builder.buildLine(
        'a\tbc\td',
        LineTokens.empty,
        overlays: [GlazeLineOverlay(start: start, end: end, style: _mark)],
      ),
    );
    expect(marked(1, 2), '   ');
    expect(marked(2, 4), 'bc');
    expect(marked(3, 6), 'c  d');
    expect(marked(0, 1), 'a');
  });

  test('a token that holds a tab and rainbow brackets keep their styles', () {
    final theme = GlazeThemes.oneDark.copyWith(
      rainbowBrackets: GlazeBracketPalette.dark,
    ) as GlazeThemeData;
    final builder = GlazeSpanBuilder(theme, tabSize: 4);
    const line = '\t("\tb")';
    final span = builder.buildHighlightedLine(dartLanguage.highlight(line), 0);
    final parts = [
      for (final child in span.children!) (child as TextSpan).text,
    ];
    expect(parts, ['    ', '(', '"  b"', ')']);
    expect(
      (span.children![1] as TextSpan).style?.color,
      GlazeBracketPalette.dark.colors.first,
    );
  });

  test('buildDocument expands the tabs of each line from its own start', () {
    const source = 'a\tb\n\tc\nd';
    final span = _builder().buildDocument(dartLanguage.highlight(source));
    expect(span.toPlainText(), 'a   b\n    c\nd');
  });

  test('without a tab size a tab is handed on as it is', () {
    const line = '\ta\tb';
    for (final size in [0, -2]) {
      expect(_builder(size).buildLine(line, LineTokens.empty).text, line);
      final stops = GlazeTabStops(size);
      expect(stops.drawnText(line), same(line));
      expect(stops.drawnLength(line), line.length);
      expect(stops.drawnColumn(line, 3), 3);
      expect(stops.textColumn(line, 3), 3);
      expect(stops.textColumn(line, 9), line.length);
    }
  });

  test('columns go to the drawn line and back', () {
    for (final tabSize in [1, 2, 4, 8]) {
      final stops = GlazeTabStops(tabSize);
      for (final line in lines) {
        final drawn = _expanded(line, tabSize);
        expect(stops.drawnText(line), drawn);
        expect(stops.drawnLength(line), drawn.length);
        final columns = [
          for (var i = 0; i <= line.length; i++)
            _expanded(line.substring(0, i), tabSize).length,
        ];
        for (var i = 0; i <= line.length; i++) {
          expect(stops.drawnColumn(line, i), columns[i]);
          expect(stops.textColumn(line, columns[i]), i);
        }
        for (var d = 0; d <= drawn.length; d++) {
          // inside a tab: the column after it
          expect(
            stops.textColumn(line, d),
            columns.indexWhere((c) => c >= d),
            reason: '$tabSize ${line.codeUnits} $d',
          );
        }
        expect(stops.drawnColumn(line, -1), 0);
        expect(stops.drawnColumn(line, line.length + 5), drawn.length);
        expect(stops.textColumn(line, -1), 0);
        expect(stops.textColumn(line, drawn.length + 5), line.length);
      }
    }
  });
}
