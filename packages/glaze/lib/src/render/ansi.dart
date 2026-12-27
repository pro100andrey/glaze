/// [Highlighted] as ANSI SGR-colored text for terminals and CLI tools.
library;

import '../engine/highlighted.dart';
import '../kernel/token.dart';

/// Default 16-color ANSI SGR styles for dark terminal backgrounds.
final defaultAnsiDarkStyles = TokenTable<String>(
  '',
  const {
    TokenKind.keyword: '35',
    TokenKind.type: '33',
    TokenKind.function: '34',
    TokenKind.variable: '36',
    TokenKind.constant: '33',
    TokenKind.string: '32',
    TokenKind.escape: '36',
    TokenKind.interpolation: '35',
    TokenKind.number: '36',
    TokenKind.comment: '90',
    TokenKind.docComment: '3;90',
    TokenKind.annotation: '33',
    TokenKind.key: '34',
    TokenKind.operator: '35',
    TokenKind.inserted: '32',
    TokenKind.deleted: '31',
    TokenKind.heading: '1;36',
    TokenKind.tag: '31',
    TokenKind.attribute: '33',
    TokenKind.property: '36',
    TokenKind.namespace: '33',
    TokenKind.selector: '35',
    TokenKind.regex: '31',
    TokenKind.macro: '35',
    TokenKind.markupHeading: '1;34',
    TokenKind.markupBold: '1',
    TokenKind.markupItalic: '3',
    TokenKind.markupLink: '4;34',
    TokenKind.markupCode: '36',
  },
);

/// Default 16-color ANSI SGR styles for light terminal backgrounds.
final defaultAnsiLightStyles = TokenTable<String>(
  '',
  const {
    TokenKind.keyword: '35',
    TokenKind.type: '33',
    TokenKind.function: '34',
    TokenKind.variable: '31',
    TokenKind.constant: '33',
    TokenKind.string: '32',
    TokenKind.escape: '36',
    TokenKind.interpolation: '35',
    TokenKind.number: '34',
    TokenKind.comment: '90',
    TokenKind.docComment: '3;90',
    TokenKind.annotation: '33',
    TokenKind.key: '34',
    TokenKind.operator: '35',
    TokenKind.inserted: '32',
    TokenKind.deleted: '31',
    TokenKind.heading: '1;34',
    TokenKind.tag: '31',
    TokenKind.attribute: '33',
    TokenKind.property: '34',
    TokenKind.namespace: '33',
    TokenKind.selector: '35',
    TokenKind.regex: '31',
    TokenKind.macro: '35',
    TokenKind.markupHeading: '1;34',
    TokenKind.markupBold: '1',
    TokenKind.markupItalic: '3',
    TokenKind.markupLink: '4;34',
    TokenKind.markupCode: '34',
  },
);

/// Throws an [ArgumentError] unless [sgr] is empty or consists solely of ASCII
/// digits (`0`–`9`) separated by single `;` characters.
///
/// Validated values cannot inject unintended CSI or OSC terminal sequences.
void checkAnsiSgr(String sgr) {
  final len = sgr.length;
  var prevSemi = true;
  for (var i = 0; i < len; i++) {
    final unit = sgr.codeUnitAt(i);
    if (unit >= 0x30 && unit <= 0x39) {
      prevSemi = false;
    } else if (unit == 0x3B && !prevSemi && i + 1 < len) {
      prevSemi = true;
    } else {
      throw ArgumentError.value(
        sgr,
        'sgr',
        'must be empty or digits separated by single semicolons',
      );
    }
  }
}

/// Builds an ANSI SGR parameter string from 16-color SGR codes and attributes.
String ansiSgr({
  int? foreground,
  int? background,
  bool bold = false,
  bool italic = false,
  bool underline = false,
  bool strikethrough = false,
}) {
  if (foreground != null) {
    RangeError.checkValueInInterval(foreground, 0, 107, 'foreground');
  }
  if (background != null) {
    RangeError.checkValueInInterval(background, 0, 107, 'background');
  }
  final out = StringBuffer();
  _writeAttrs(out, bold, italic, underline, strikethrough);
  if (foreground != null) {
    _sep(out).write(foreground);
  }
  if (background != null) {
    _sep(out).write(background);
  }
  return out.toString();
}

/// Builds an ANSI 256-color SGR parameter string.
String ansi256({
  int? foreground,
  int? background,
  bool bold = false,
  bool italic = false,
  bool underline = false,
  bool strikethrough = false,
}) {
  if (foreground != null) {
    RangeError.checkValueInInterval(foreground, 0, 255, 'foreground');
  }
  if (background != null) {
    RangeError.checkValueInInterval(background, 0, 255, 'background');
  }
  final out = StringBuffer();
  _writeAttrs(out, bold, italic, underline, strikethrough);
  if (foreground != null) {
    _sep(out)
      ..write('38;5;')
      ..write(foreground);
  }
  if (background != null) {
    _sep(out)
      ..write('48;5;')
      ..write(background);
  }
  return out.toString();
}

/// Builds a TrueColor (24-bit RGB) ANSI SGR parameter string.
///
/// Uses strictly 30-bit-safe shifts for JavaScript and WebAssembly parity.
String ansiRgb({
  int? foreground,
  int? background,
  bool bold = false,
  bool italic = false,
  bool underline = false,
  bool strikethrough = false,
}) {
  if (foreground != null) {
    RangeError.checkValueInInterval(foreground, 0, 0xFFFFFF, 'foreground');
  }
  if (background != null) {
    RangeError.checkValueInInterval(background, 0, 0xFFFFFF, 'background');
  }
  final out = StringBuffer();
  _writeAttrs(out, bold, italic, underline, strikethrough);
  if (foreground != null) {
    _sep(out)
      ..write('38;2;')
      ..write((foreground >> 16) & 0xFF)
      ..write(';')
      ..write((foreground >> 8) & 0xFF)
      ..write(';')
      ..write(foreground & 0xFF);
  }
  if (background != null) {
    _sep(out)
      ..write('48;2;')
      ..write((background >> 16) & 0xFF)
      ..write(';')
      ..write((background >> 8) & 0xFF)
      ..write(';')
      ..write(background & 0xFF);
  }
  return out.toString();
}

StringBuffer _sep(StringBuffer out) {
  if (out.isNotEmpty) {
    out.write(';');
  }
  return out;
}

void _writeAttrs(
  StringBuffer out,
  bool bold,
  bool italic,
  bool underline,
  bool strikethrough,
) {
  if (bold) {
    _sep(out).write('1');
  }
  if (italic) {
    _sep(out).write('3');
  }
  if (underline) {
    _sep(out).write('4');
  }
  if (strikethrough) {
    _sep(out).write('9');
  }
}

/// Writes lines [startLine] up to but not including [endLine] of [highlighted]
/// to [sink] using ANSI SGR escape codes.
///
/// Uses [defaultAnsiDarkStyles] when [styles] is omitted. Every styled span
/// closes with `\x1B[0m` before any line break so every output line is
/// self-contained. CRLF and standalone CR line breaks are normalized to `\n`,
/// and no write to [sink] splits a UTF-16 surrogate pair.
///
/// When [escapeControls] is `true` (the default), C0 control characters
/// (except `\t` and line breaks), `DEL` (`0x7F`), and C1 control characters
/// (`0x80`–`0x9F`, including 8-bit CSI/OSC) in the source text are replaced
/// with visible Unicode control pictures or `\uFFFD` so untrusted input cannot
/// inject terminal escape sequences.
///
/// Throws a [RangeError] for invalid line ranges and an [ArgumentError] if any
/// entry of [styles] fails [checkAnsiSgr].
void writeAnsi(
  StringSink sink,
  Highlighted highlighted, {
  TokenTable<String>? styles,
  int startLine = 0,
  int? endLine,
  bool escapeControls = true,
}) {
  final last = RangeError.checkValidRange(
    startLine,
    endLine,
    highlighted.lineCount,
    'startLine',
    'endLine',
  );
  final table = styles ?? defaultAnsiDarkStyles;
  if (styles != null) {
    for (var i = 0; i < TokenKind.values.length; i++) {
      checkAnsiSgr(table.byIndex(i));
    }
  }
  if (startLine == last) {
    return;
  }
  final (text, base, endsInCr) = textOfLines(highlighted, startLine, last);
  final writer = _AnsiWriter(
    sink,
    text,
    table,
    escapeControls: escapeControls,
  );
  for (var line = startLine; line < last; line++) {
    if (line > startLine) {
      sink.write('\n');
    }
    final lineStart = highlighted.lineStart(line) - base;
    writer
      ..lineStart = lineStart
      ..lineEnd = highlighted.lineEnd(line) - base
      ..written = lineStart;
    highlighted.visitLineRuns(line, writer, _AnsiWriter.visit);
    writer.plainTo(writer.lineEnd);
  }
  if (endsInCr) {
    sink.write('\n');
  }
}

/// [writeAnsi] into a new [String].
String renderAnsi(
  Highlighted highlighted, {
  TokenTable<String>? styles,
  int startLine = 0,
  int? endLine,
  bool escapeControls = true,
}) {
  final buffer = StringBuffer();
  writeAnsi(
    buffer,
    highlighted,
    styles: styles,
    startLine: startLine,
    endLine: endLine,
    escapeControls: escapeControls,
  );
  return buffer.toString();
}

final class _AnsiWriter {
  _AnsiWriter(
    this.sink,
    this.text,
    this.styles, {
    required this.escapeControls,
  });

  final StringSink sink;
  final String text;
  final TokenTable<String> styles;
  final bool escapeControls;

  var lineStart = 0;
  var lineEnd = 0;
  var written = 0;

  static void visit(_AnsiWriter w, int start, int end, TokenKind kind) {
    final sgr = w.styles.byIndex(kind.index);
    final bare = sgr.isEmpty;
    if (bare && w.styles.byIndex(0).isEmpty) {
      return;
    }
    final from = w.boundary(w.lineStart + start);
    final to = w.boundary(w.lineStart + end);
    w.plainTo(from);
    if (to <= w.written) {
      return;
    }
    if (bare) {
      w.writeNormalized(w.written, to);
    } else {
      w.writeStyled(sgr, w.written, to);
    }
    w.written = to;
  }

  int boundary(int at) =>
      at > lineStart &&
          at < lineEnd &&
          (text.codeUnitAt(at) & 0xFC00) == 0xDC00 &&
          (text.codeUnitAt(at - 1) & 0xFC00) == 0xD800
      ? at + 1
      : at;

  void plainTo(int to) {
    if (to <= written) {
      return;
    }
    final sgr = styles.byIndex(0);
    if (sgr.isEmpty) {
      writeNormalized(written, to);
    } else {
      writeStyled(sgr, written, to);
    }
    written = to;
  }

  late final bool _hasCr = text.contains('\r');

  /// Writes the units in the style [sgr], which a line break does not leave
  /// open.
  void writeStyled(String sgr, int from, int to) {
    var piece = from;
    if (_hasCr) {
      for (var i = from; i < to; i++) {
        if (text.codeUnitAt(i) == 0x0D) {
          _writePiece(sgr, piece, i);
          sink.write('\n');
          piece = i + 1;
        }
      }
    }
    _writePiece(sgr, piece, to);
  }

  void _writePiece(String sgr, int from, int to) {
    if (from >= to) {
      return;
    }
    sink
      ..write('\x1B[')
      ..write(sgr)
      ..write('m');
    writeNormalized(from, to);
    sink.write('\x1B[0m');
  }

  void writeNormalized(int from, int to) {
    var piece = from;
    for (var i = from; i < to; i++) {
      final unit = text.codeUnitAt(i);
      if (unit == 0x0D) {
        if (i > piece) {
          sink.write(text.substring(piece, i));
        }
        sink.write('\n');
        piece = i + 1;
        continue;
      }
      if (!escapeControls ||
          (unit >= 0x20 && unit < 0x7F) ||
          unit >= 0xA0 ||
          unit == 0x09) {
        continue;
      }
      if (i > piece) {
        sink.write(text.substring(piece, i));
      }
      if (unit < 0x20) {
        sink.writeCharCode(0x2400 + unit);
      } else if (unit == 0x7F) {
        sink.writeCharCode(0x2421);
      } else {
        sink.writeCharCode(0xFFFD);
      }
      piece = i + 1;
    }
    if (to > piece) {
      sink.write(text.substring(piece, to));
    }
  }
}
