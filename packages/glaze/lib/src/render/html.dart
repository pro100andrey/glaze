/// [Highlighted] as HTML text with one `span` for each styled run.
library;

import '../engine/highlighted.dart';
import '../kernel/token.dart';

/// What stands before the name of a token kind in a class name, as in
/// `glz-keyword`, unless the caller says otherwise.
const defaultHtmlClassPrefix = 'glz-';

/// Throws an [ArgumentError] unless [classPrefix] is empty or is an ASCII
/// letter or `_` followed by ASCII letters, digits, `_`, and `-`.
///
/// Such a prefix can stand in an HTML attribute and in a CSS selector as it is.
void checkHtmlClassPrefix(String classPrefix) {
  for (var i = 0; i < classPrefix.length; i++) {
    final unit = classPrefix.codeUnitAt(i);
    final lower = unit | 0x20;
    final starts = (lower >= 0x61 && lower <= 0x7A) || unit == 0x5F;
    final follows = (unit >= 0x30 && unit <= 0x39) || unit == 0x2D;
    if (!starts && (i == 0 || !follows)) {
      throw ArgumentError.value(
        classPrefix,
        'classPrefix',
        'must be a letter or _ followed by letters, digits, _, and -',
      );
    }
  }
}

/// Writes lines [startLine] up to but not including [endLine] of [highlighted]
/// to [sink] as HTML. Without [endLine] the lines run to the last one.
///
/// Without [styles] each run that is not plain is a `span` whose class is
/// [classPrefix] followed by the name of its [TokenKind]. With [styles] each
/// run whose style is not empty is a `span` with that style, there are no
/// classes, and [classPrefix] is not used.
///
/// Lines are joined by a line feed, with none behind the last one, and no
/// `span` reaches over from one line into the next. A CRLF of the source is one
/// line feed, and so is a CR on its own. The text content of the output is
/// that of the lines: `&`, `<`, `>`, and `"` are written as character
/// references. An HTML parser drops a NUL, and encoding the output as UTF-8
/// replaces a surrogate that has no partner.
///
/// Nothing is written around the spans; the `pre` or other element is the
/// caller's. An HTML parser drops a line feed right behind a `<pre>` tag, so
/// write one more there, `'<pre>\n'`, or an empty first line is lost.
///
/// No write to [sink] ends between the two halves of a surrogate pair, so a
/// sink that encodes each write on its own gets whole characters.
///
/// Throws a [RangeError] for lines that are not there and an [ArgumentError]
/// for a [classPrefix] that [checkHtmlClassPrefix] refuses.
void writeHtml(
  StringSink sink,
  Highlighted highlighted, {
  TokenTable<String>? styles,
  String classPrefix = defaultHtmlClassPrefix,
  int startLine = 0,
  int? endLine,
}) {
  final last = RangeError.checkValidRange(
    startLine,
    endLine,
    highlighted.lineCount,
    'startLine',
    'endLine',
  );
  if (styles == null) {
    checkHtmlClassPrefix(classPrefix);
  }
  if (startLine == last) {
    return;
  }
  final (text, base, endsInCr) = textOfLines(highlighted, startLine, last);
  final writer = _HtmlWriter(sink, text, styles, classPrefix);
  for (var line = startLine; line < last; line++) {
    if (line > startLine) {
      sink.write('\n');
    }
    writer
      ..lineStart = highlighted.lineStart(line) - base
      ..lineEnd = highlighted.lineEnd(line) - base
      ..written = highlighted.lineStart(line) - base;
    highlighted.visitLineRuns(line, writer, _HtmlWriter.visit);
    writer.plainTo(writer.lineEnd);
  }
  // A CR that ends the whole text is a line break with no line behind it.
  if (endsInCr) {
    sink.write('\n');
  }
}

/// [writeHtml] into a new [String].
String renderHtml(
  Highlighted highlighted, {
  TokenTable<String>? styles,
  String classPrefix = defaultHtmlClassPrefix,
  int startLine = 0,
  int? endLine,
}) {
  final buffer = StringBuffer();
  writeHtml(
    buffer,
    highlighted,
    styles: styles,
    classPrefix: classPrefix,
    startLine: startLine,
    endLine: endLine,
  );
  return buffer.toString();
}

/// Where the writing of one line stands. Offsets are into [text].
final class _HtmlWriter {
  _HtmlWriter(this.sink, this.text, this.styles, this.classPrefix);

  final StringSink sink;
  final String text;
  final TokenTable<String>? styles;
  final String classPrefix;

  var lineStart = 0;
  var lineEnd = 0;

  /// How far the line is written.
  var written = 0;

  static void visit(_HtmlWriter w, int start, int end, TokenKind kind) {
    final style = w.styles?.byIndex(kind.index);
    // Text without a span is written along with the plain text around it,
    // unless plain text has a span of its own.
    final bare = style != null && style.isEmpty;
    if (bare && w.styles!.byIndex(0).isEmpty) {
      return;
    }
    final from = w.boundary(w.lineStart + start);
    final to = w.boundary(w.lineStart + end);
    w.plainTo(from);
    if (to <= w.written) {
      return;
    }
    if (bare) {
      w.escape(w.text, w.written, to);
    } else {
      if (style == null) {
        w.sink
          ..write('<span class="')
          ..write(w.classPrefix)
          ..write(kind.name)
          ..write('">');
      } else {
        w.openStyled(style);
      }
      w
        ..escape(w.text, w.written, to)
        ..sink.write('</span>');
    }
    w.written = to;
  }

  /// [at], or one more where it falls between the halves of a surrogate pair.
  int boundary(int at) =>
      at > lineStart &&
          at < lineEnd &&
          (text.codeUnitAt(at) & 0xFC00) == 0xDC00 &&
          (text.codeUnitAt(at - 1) & 0xFC00) == 0xD800
      ? at + 1
      : at;

  /// Writes the plain text up to [to].
  void plainTo(int to) {
    if (to <= written) {
      return;
    }
    final style = styles?.byIndex(0);
    if (style == null || style.isEmpty) {
      escape(text, written, to);
    } else {
      openStyled(style);
      escape(text, written, to);
      sink.write('</span>');
    }
    written = to;
  }

  void openStyled(String style) {
    sink.write('<span style="');
    escape(style, 0, style.length);
    sink.write('">');
  }

  /// Writes `[from, to)` of [s], in one piece between two characters that are
  /// written another way.
  void escape(String s, int from, int to) {
    var piece = from;
    for (var i = from; i < to; i++) {
      final unit = s.codeUnitAt(i);
      // Everything above `>` stays as it is.
      if (unit > 0x3E) {
        continue;
      }
      final String instead;
      if (unit == 0x3C) {
        instead = '&lt;';
      } else if (unit == 0x3E) {
        instead = '&gt;';
      } else if (unit == 0x26) {
        instead = '&amp;';
      } else if (unit == 0x22) {
        instead = '&quot;';
      } else if (unit == 0x0D) {
        instead = '\n';
      } else {
        continue;
      }
      if (i > piece) {
        sink.write(s.substring(piece, i));
      }
      sink.write(instead);
      piece = i + 1;
    }
    if (to > piece) {
      sink.write(s.substring(piece, to));
    }
  }
}
