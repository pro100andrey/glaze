/// Commands on the lines of a [TextEditingValue]: [indentSelection],
/// [outdentSelection], and [toggleComment], with an [Intent] for each.
///
/// The lines of a selection are the lines it touches, without the line at
/// whose start it ends. Lines end at `\n`, and the `\r` before it is neither
/// content nor indentation. A blank line holds spaces and tabs at most.
///
/// A command that changes the text clears the composing range. One that
/// changes nothing answers the value it was given, as does every command for
/// an invalid selection. Otherwise the selection covers the same text
/// afterwards and keeps its direction.
library;

import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

/// Asks to indent the selection, as [indentSelection] does.
class GlazeIndentIntent extends Intent {
  /// Creates the intent.
  const GlazeIndentIntent();
}

/// Asks to outdent the selection, as [outdentSelection] does.
class GlazeOutdentIntent extends Intent {
  /// Creates the intent.
  const GlazeOutdentIntent();
}

/// Asks to comment out or restore the selection, as [toggleComment] does.
class GlazeToggleCommentIntent extends Intent {
  /// Creates the intent.
  const GlazeToggleCommentIntent();
}

/// Indents [value] by [indent], as the Tab key does.
///
/// A caret, or a selection without a line break, is replaced by [indent]. An
/// [indent] of spaces then reaches the next tab stop only: the next multiple of
/// its length, counted in UTF-16 code units from the start of the line, a tab
/// advancing to such a stop of its own. A selection over a line break puts
/// [indent] before each of its lines that is not empty.
TextEditingValue indentSelection(
  TextEditingValue value, {
  String indent = '  ',
}) {
  assert(indent.isNotEmpty, 'indent must not be empty');
  if (!_isUsable(value)) {
    return value;
  }
  final text = value.text;
  final selection = value.selection;
  var start = selection.start;
  var end = selection.end;
  final lineBreak = text.indexOf('\n', start);
  if (lineBreak < 0 || lineBreak >= end) {
    // Nothing goes between `\r` and `\n`.
    if (_splitsLineBreak(text, start)) {
      start--;
    }
    if (_splitsLineBreak(text, end)) {
      end--;
    }
    final inserted = _toNextStop(text, start, indent);
    return TextEditingValue(
      text: text.replaceRange(start, end, inserted),
      selection: TextSelection.collapsed(offset: start + inserted.length),
    );
  }
  final edits = _Edits(value);
  final line = _Lines(text, selection);
  while (line.moveNext()) {
    if (line.end > line.start) {
      edits.insert(line.start, indent);
    }
  }
  return edits.finish();
}

/// What of [indent] brings [offset] of [text] to the next tab stop.
String _toNextStop(String text, int offset, String indent) {
  if (indent.contains('\t')) {
    return indent;
  }
  final width = indent.length;
  var column = 0;
  for (var i = _lineStart(text, offset); i < offset; i++) {
    column += text.codeUnitAt(i) == _tab ? width - column % width : 1;
  }
  return indent.substring(column % width);
}

/// Takes at most one level of indentation from each line of the selection of
/// [value], the line of a caret included, as Shift+Tab does.
///
/// A level is as wide as [indent], or four columns if [indent] holds a tab. A
/// space is one column wide, and a tab ends the level.
TextEditingValue outdentSelection(
  TextEditingValue value, {
  String indent = '  ',
}) {
  assert(indent.isNotEmpty, 'indent must not be empty');
  if (!_isUsable(value)) {
    return value;
  }
  final text = value.text;
  final width = indent.contains('\t') ? 4 : indent.length;
  final edits = _Edits(value);
  final line = _Lines(text, value.selection);
  while (line.moveNext()) {
    var at = line.start;
    var column = 0;
    while (column < width && at < line.first) {
      column = text.codeUnitAt(at) == _tab ? width : column + 1;
      at++;
    }
    edits.remove(line.start, at - line.start);
  }
  return edits.finish();
}

/// Comments out the lines of the selection of [value] in [language], or
/// restores them if they are commented out already. Answers `null` if
/// [language] has no comment markers.
///
/// With a line marker, the lines are restored when each one that is not blank
/// starts with the marker after its indentation, and one space after the
/// marker goes with it. Otherwise the marker and a space go to the smallest
/// indentation of these lines. Blank lines are left alone, unless all are
/// blank. `///`, `//!`, a block opener such as `--[[`, and a shebang are not
/// commented out lines. In `.gitignore` the marker is in the first column.
///
/// Without a line marker, one pair of block markers goes around the text from
/// the first to the last of these lines. It is removed if that text is one
/// comment, or if each line that is not blank is one. Otherwise text that
/// holds either marker is left as it is, since comments do not nest.
///
/// Pass the `highlighter` of a `GlazeEditingController` that holds [value] as
/// [highlighter] to tell a marker in a string from a comment: a line in a
/// multiline string is then commented out, not restored. It is ignored unless
/// its source is an [EditableSourceDocument] with these lines. Far below what
/// it has lexed, it may guess.
TextEditingValue? toggleComment(
  TextEditingValue value,
  Language language, {
  Highlighter? highlighter,
}) {
  final marker = language.editing.lineComment;
  final block = language.editing.blockComment;
  if (marker == null && block == null) {
    return null;
  }
  if (!_isUsable(value)) {
    return value;
  }
  final tokens = _Tokens.of(highlighter, value.text, value.selection);
  return marker != null
      ? _toggleLines(value, language, marker, tokens)
      : _toggleBlock(value, block!, tokens);
}

TextEditingValue _toggleLines(
  TextEditingValue value,
  Language language,
  String marker,
  _Tokens? tokens,
) {
  final text = value.text;
  final selection = value.selection;
  final firstColumnOnly = language.name == gitignoreLanguage.name;
  var allCommented = true;
  var indentation = -1;
  var blankIndentation = -1;
  var line = _Lines(text, selection);
  while (line.moveNext()) {
    final width = line.first - line.start;
    if (line.isBlank) {
      if (blankIndentation < 0 || width < blankIndentation) {
        blankIndentation = width;
      }
      continue;
    }
    if (indentation < 0 || width < indentation) {
      indentation = width;
    }
    allCommented =
        allCommented &&
        (!firstColumnOnly || width == 0) &&
        _isLineComment(text, line, marker, language.editing.blockComment) &&
        (tokens == null || tokens.isComment(line, line.first));
  }
  final onlyBlank = indentation < 0;
  final restore = !onlyBlank && allCommented;
  var column = onlyBlank ? blankIndentation : indentation;
  if (firstColumnOnly) {
    column = 0;
  }
  final inserted = '$marker ';
  final edits = _Edits(value);
  line = _Lines(text, selection);
  while (line.moveNext()) {
    if (line.isBlank && !onlyBlank) {
      continue;
    }
    if (restore) {
      final after = line.first + marker.length;
      final space = after < line.end && text.codeUnitAt(after) == _space;
      edits.remove(line.first, marker.length + (space ? 1 : 0));
    } else {
      edits.insert(line.start + column, inserted);
    }
  }
  return edits.finish();
}

bool _isLineComment(
  String text,
  _Lines line,
  String marker,
  ({String open, String close})? block,
) {
  final at = line.first;
  if (!text.startsWith(marker, at)) {
    return false;
  }
  if (block != null &&
      block.open.startsWith(marker) &&
      text.startsWith(block.open, at)) {
    return false;
  }
  final after = at + marker.length;
  final next = after < line.end ? text.codeUnitAt(after) : 0;
  if (marker == '//') {
    // `////` is a plain comment.
    return next != _bang && (next != _slash || text.startsWith('/', after + 1));
  }
  return !(marker == '#' && at == 0 && next == _bang);
}

TextEditingValue _toggleBlock(
  TextEditingValue value,
  ({String open, String close}) block,
  _Tokens? tokens,
) {
  final text = value.text;
  final selection = value.selection;
  final (:open, :close) = block;

  // Whether [from], on [line], to [to] is exactly one comment.
  bool isComment(_Lines line, int from, int to) =>
      to - from >= open.length + close.length &&
      text.startsWith(open, from) &&
      _find(text, close, from + open.length, to) == to - close.length &&
      (tokens == null || tokens.isComment(line, from));

  _Lines? head;
  var from = 0;
  var to = 0;
  var eachCommented = true;
  var line = _Lines(text, selection);
  while (line.moveNext()) {
    if (line.isBlank) {
      continue;
    }
    if (head == null) {
      head = line.copy();
      from = line.first;
    }
    to = line.trimmedEnd;
    eachCommented = eachCommented && isComment(line, line.first, to);
  }

  final edits = _Edits(value);

  void unwrap(int from, int to) {
    var after = from + open.length;
    if (after < to && text.codeUnitAt(after) == _space) {
      after++;
    }
    var before = to - close.length;
    if (before > after && text.codeUnitAt(before - 1) == _space) {
      before--;
    }
    edits
      ..remove(from, after - from)
      ..remove(before, to - before);
  }

  if (head != null && isComment(head, from, to)) {
    unwrap(from, to);
  } else if (head != null && eachCommented) {
    line = _Lines(text, selection);
    while (line.moveNext()) {
      if (!line.isBlank) {
        unwrap(line.first, line.trimmedEnd);
      }
    }
  } else {
    if (head == null) {
      // Only blank lines: the pair goes after their white space.
      line = _Lines(text, selection);
      while (line.moveNext()) {
        if (line.index == 0) {
          from = line.end;
        }
        to = line.end;
      }
    } else if (_find(text, open, from, to) >= 0 ||
        _find(text, close, from, to) >= 0 ||
        (tokens != null && tokens.isInComment(head, from))) {
      return value;
    }
    edits
      ..insert(from, '$open ')
      ..insert(to, ' $close', closing: true);
  }
  return edits.finish();
}

const _tab = 0x09;
const _cr = 0x0D;
const _lf = 0x0A;
const _space = 0x20;
const _bang = 0x21;
const _slash = 0x2F;

bool _isUsable(TextEditingValue value) =>
    value.selection.isValid && value.selection.end <= value.text.length;

bool _splitsLineBreak(String text, int offset) =>
    offset > 0 &&
    offset < text.length &&
    text.codeUnitAt(offset) == _lf &&
    text.codeUnitAt(offset - 1) == _cr;

/// The first offset of [pattern] that lies whole in `[from, to)`, or `-1`.
int _find(String text, String pattern, int from, int to) {
  for (var i = from; i <= to - pattern.length; i++) {
    if (text.startsWith(pattern, i)) {
      return i;
    }
  }
  return -1;
}

/// The offset at which the line of [offset] starts.
int _lineStart(String text, int offset) =>
    offset == 0 ? 0 : text.lastIndexOf('\n', offset - 1) + 1;

/// The lines of a selection, one at a time.
final class _Lines {
  _Lines(this.text, TextSelection selection)
    : _last =
          !selection.isCollapsed && text.codeUnitAt(selection.end - 1) == _lf
          ? selection.end - 1
          : selection.end,
      _next = _lineStart(text, selection.start);

  _Lines._(this.text, this._last, this._next);

  final String text;
  final int _last;
  int _next;

  /// The position of the line among those of the selection.
  var index = -1;

  var start = 0;

  /// The end before the line break.
  var end = 0;

  /// The first offset after the indentation.
  var first = 0;

  bool get isBlank => first == end;

  int get trimmedEnd {
    var at = end;
    while (at > first && _isIndentation(text.codeUnitAt(at - 1))) {
      at--;
    }
    return at;
  }

  _Lines copy() => _Lines._(text, _last, _next)
    ..index = index
    ..start = start
    ..end = end
    ..first = first;

  bool moveNext() {
    if (_next < 0) {
      return false;
    }
    index++;
    start = _next;
    final lineBreak = text.indexOf('\n', start);
    end = lineBreak < 0 ? text.length : lineBreak;
    // The next line belongs too if the selection reaches its start.
    _next = lineBreak < 0 || lineBreak >= _last ? -1 : lineBreak + 1;
    if (end > start && text.codeUnitAt(end - 1) == _cr) {
      end--;
    }
    first = start;
    while (first < end && _isIndentation(text.codeUnitAt(first))) {
      first++;
    }
    return true;
  }

  static bool _isIndentation(int unit) => unit == _space || unit == _tab;
}

/// The token kinds on the lines of a selection, from a highlighter.
final class _Tokens {
  _Tokens._(this._highlighter, this._firstLine);

  static _Tokens? of(
    Highlighter? highlighter,
    String text,
    TextSelection selection,
  ) {
    final document = highlighter?.source;
    if (document is! EditableSourceDocument || document.length != text.length) {
      return null;
    }
    final line = document.lineAt(selection.start);
    return document.lineStart(line) == _lineStart(text, selection.start)
        ? _Tokens._(highlighter!, line)
        : null;
  }

  final Highlighter _highlighter;
  final int _firstLine;

  /// Whether a comment marker at [offset] of [line] is one.
  bool isComment(_Lines line, int offset) {
    final index = _firstLine + line.index;
    if (!_holds(line, index)) {
      return true;
    }
    final tokens = _highlighter.lineTokens(index);
    final column = offset - line.start;
    final token = tokens.tokenAt(column);
    if (token == tokens.count) {
      return true;
    }
    return switch (tokens.tokenKind(token)) {
      TokenKind.string ||
      TokenKind.escape ||
      TokenKind.interpolation ||
      TokenKind.regex => false,
      // A doc comment that began earlier holds the marker as its text.
      TokenKind.docComment => tokens.tokenStart(token) == column,
      _ => true,
    };
  }

  /// Whether [offset] of [line] is in a comment.
  bool isInComment(_Lines line, int offset) {
    final index = _firstLine + line.index;
    if (!_holds(line, index)) {
      return false;
    }
    final tokens = _highlighter.lineTokens(index);
    final token = tokens.tokenAt(offset - line.start);
    if (token == tokens.count) {
      return false;
    }
    final kind = tokens.tokenKind(token);
    return kind == TokenKind.comment || kind == TokenKind.docComment;
  }

  bool _holds(_Lines line, int index) =>
      index < _highlighter.lineCount &&
      _highlighter.lineLength(index) == line.end - line.start;
}

/// Changes to the text of a value, made from its start to its end, that move
/// the selection along.
final class _Edits {
  _Edits(this._value)
    : _base = _value.selection.baseOffset,
      _extent = _value.selection.extentOffset;

  final TextEditingValue _value;
  final _text = StringBuffer();
  var _copied = 0;
  var _changed = false;
  int _base;
  int _extent;

  /// Inserts [inserted] at [at]. The start of the selection, or a caret, at
  /// [at] moves behind it, unless it is [closing].
  void insert(int at, String inserted, {bool closing = false}) {
    _copyTo(at);
    _text.write(inserted);
    final selection = _value.selection;
    final moving = closing ? -1 : selection.start;
    bool moves(int offset) => offset > at || (offset == at && at == moving);
    if (moves(selection.baseOffset)) {
      _base += inserted.length;
    }
    if (moves(selection.extentOffset)) {
      _extent += inserted.length;
    }
  }

  void remove(int at, int length) {
    if (length == 0) {
      return;
    }
    _copyTo(at);
    _copied = at + length;
    _base -= (_value.selection.baseOffset - at).clamp(0, length);
    _extent -= (_value.selection.extentOffset - at).clamp(0, length);
  }

  void _copyTo(int at) {
    _changed = true;
    _text.write(_value.text.substring(_copied, at));
    _copied = at;
  }

  TextEditingValue finish() {
    if (!_changed) {
      return _value;
    }
    _text.write(_value.text.substring(_copied));
    return TextEditingValue(
      text: _text.toString(),
      selection: _value.selection.copyWith(
        baseOffset: _base,
        extentOffset: _extent,
      ),
    );
  }
}
