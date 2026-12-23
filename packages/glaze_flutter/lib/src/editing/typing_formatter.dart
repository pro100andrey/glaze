/// Completion of pairs and indentation of new lines while typing:
/// [GlazeTypingFormatter].
library;

import 'package:flutter/services.dart';
import 'package:glaze/glaze.dart';

import '../controller/glaze_editing_controller.dart';
import '../internal/typing_state.dart';

const _tab = 0x09;
const _newline = 0x0A;
const _return = 0x0D;
const _space = 0x20;
const _doubleQuote = 0x22;
const _quote = 0x27;
const _slash = 0x2F;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;

/// Empty lines above the caret that are passed to find what it is in.
const _emptyLines = 64;

/// Makes typing in a `TextField` with a [GlazeEditingController] behave as in
/// a code editor, with the brackets and quotes of [Language.editing].
///
/// It completes brackets and quotes, types over the closers it inserted,
/// deletes an empty pair it completed, puts a pair around a selection, and
/// indents a new line. Each of these can be turned off.
///
/// Every change the formatter makes is part of the value of the key that
/// caused it, so one undo takes both back. Text that an input method is still
/// composing is left alone, as is every change but one typed or deleted
/// character.
///
/// Put it last in `TextField.inputFormatters`: an edit that a later formatter
/// changes is no longer the one it saw. For code, also set
/// `smartQuotesType: SmartQuotesType.disabled` and
/// `smartDashesType: SmartDashesType.disabled` on the field.
///
/// What the editor has inserted is kept on the [controller], so a new
/// formatter may be made in each build.
///
/// ```dart
/// TextField(
///   controller: controller,
///   maxLines: null,
///   smartQuotesType: SmartQuotesType.disabled,
///   smartDashesType: SmartDashesType.disabled,
///   inputFormatters: [GlazeTypingFormatter(controller)],
/// )
/// ```
final class GlazeTypingFormatter extends TextInputFormatter {
  /// Creates a formatter for the field of [controller].
  GlazeTypingFormatter(
    this.controller, {
    this.indent = '  ',
    this.completeBrackets = true,
    this.completeQuotes = true,
    this.typeOverClosers = true,
    this.deleteEmptyPairs = true,
    this.surroundSelection = true,
    this.indentNewLines = true,
  }) : _state = typingStateOf(controller);

  /// The controller of the field.
  final GlazeEditingController controller;

  /// One level of indentation.
  final String indent;

  /// Whether a typed opening bracket gets its closing one, before a space, a
  /// closing character, or the end of a line.
  final bool completeBrackets;

  /// Whether a typed quote gets a second one, where a bracket would be
  /// completed, unless it follows a letter, a digit, `_` or the same quote, or
  /// is inside a string or a comment.
  final bool completeQuotes;

  /// Whether typing a closer that the editor inserted moves the caret over it.
  final bool typeOverClosers;

  /// Whether Backspace in an empty pair that the editor completed deletes both
  /// characters.
  final bool deleteEmptyPairs;

  /// Whether an opening bracket or a quote typed over a selection goes around
  /// the selected text.
  final bool surroundSelection;

  /// Whether a new line starts with the indentation of the current one, one
  /// level deeper after an opening bracket.
  final bool indentNewLines;

  final TypingState _state;

  EditingData get _editing => controller.language.editing;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    // Undo and redo come here too, and are to be left as they are.
    if (_state.isRestored(newValue)) {
      _state.drop();
      return newValue;
    }
    final old = oldValue.selection;
    final next = newValue.selection;
    final composing = newValue.composing;
    final before = oldValue.text;
    if (!old.isValid ||
        !next.isValid ||
        !next.isCollapsed ||
        composing.isValid && !composing.isCollapsed ||
        // The highlighter has to hold the text that was edited.
        !identical(controller.value.text, before)) {
      return newValue;
    }
    final after = newValue.text;
    final start = old.start;
    final end = old.end;
    final caret = next.start;
    final grown = after.length - before.length;
    if (end > before.length || caret > after.length) {
      return newValue;
    }
    if (old.isCollapsed && grown == -1 && caret == start - 1) {
      return _backspace(before, newValue, caret);
    }
    if (caret != start + 1 ||
        grown != 1 - (end - start) ||
        start > 0 &&
            after.codeUnitAt(start - 1) != before.codeUnitAt(start - 1) ||
        end < before.length &&
            after.codeUnitAt(caret) != before.codeUnitAt(end)) {
      return newValue;
    }
    final unit = after.codeUnitAt(start);
    if (unit == _newline) {
      return indentNewLines ? _newLine(before, newValue, start, end) : newValue;
    }
    final editing = _editing;
    final closer = editing.closingBracket(unit);
    final isQuote = editing.isQuote(unit);
    if (!old.isCollapsed) {
      // Text that was composed and only now gets committed is not typed over.
      if (!surroundSelection ||
          !oldValue.composing.isCollapsed ||
          closer < 0 && !isQuote) {
        return newValue;
      }
      return _surround(
        oldValue,
        after,
        String.fromCharCode(closer < 0 ? unit : closer),
      );
    }
    if (typeOverClosers &&
        start < before.length &&
        before.codeUnitAt(start) == unit &&
        _state.isCloser(start)) {
      return TextEditingValue(
        text: before,
        selection: TextSelection.collapsed(offset: caret),
      );
    }
    if (closer >= 0) {
      return completeBrackets && _isBoundary(before, start)
          ? _complete(after, caret, closer)
          : newValue;
    }
    if (isQuote && completeQuotes && _isBoundary(before, start)) {
      if (start > 0) {
        final previous = before.codeUnitAt(start - 1);
        if (previous == unit || _isWord(previous)) {
          return newValue;
        }
      }
      if (!_isInLiteral(start)) {
        return _complete(after, caret, unit);
      }
    }
    return newValue;
  }

  TextEditingValue _complete(String after, int caret, int closer) {
    final text =
        '${after.substring(0, caret)}${String.fromCharCode(closer)}'
        '${after.substring(caret)}';
    _state.expect(text, caret - 1, caret);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
    );
  }

  TextEditingValue _surround(
    TextEditingValue oldValue,
    String after,
    String closer,
  ) {
    final old = oldValue.selection;
    final at = old.start + 1;
    final selected = oldValue.text.substring(old.start, old.end);
    final text =
        '${after.substring(0, at)}$selected$closer${after.substring(at)}';
    _state.expect(text, old.start, old.end + 1);
    return TextEditingValue(
      text: text,
      selection: old.copyWith(
        baseOffset: old.baseOffset + 1,
        extentOffset: old.extentOffset + 1,
      ),
    );
  }

  TextEditingValue _backspace(
    String before,
    TextEditingValue newValue,
    int caret,
  ) {
    final after = newValue.text;
    if (!deleteEmptyPairs ||
        !_state.isEmptyPair(caret) ||
        after.codeUnitAt(caret) != before.codeUnitAt(caret + 1) ||
        caret > 0 &&
            after.codeUnitAt(caret - 1) != before.codeUnitAt(caret - 1)) {
      return newValue;
    }
    return TextEditingValue(
      text: '${after.substring(0, caret)}${after.substring(caret + 1)}',
      selection: TextSelection.collapsed(offset: caret),
    );
  }

  /// The value for a line break typed over `[start, end)` of [before].
  TextEditingValue _newLine(
    String before,
    TextEditingValue newValue,
    int start,
    int end,
  ) {
    // Between the units of a `\r\n` there is no line to speak of.
    if (start > 0 &&
        start < before.length &&
        before.codeUnitAt(start - 1) == _return &&
        before.codeUnitAt(start) == _newline) {
      return newValue;
    }
    final document = controller.document;
    final line = document.lineAt(start);
    final lineStart = document.lineStart(line);
    // The break of this line, or of the one above for the last line.
    final at = line + 1 < document.lineCount
        ? document.lineStart(line + 1) - 1
        : lineStart - 1;
    final lineBreak = at > 0 && before.codeUnitAt(at - 1) == _return
        ? '\r\n'
        : '\n';

    var indented = lineStart;
    while (indented < start && _isBlank(before.codeUnitAt(indented))) {
      indented++;
    }
    final indentation = before.substring(lineStart, indented);

    var last = start - 1;
    while (last >= lineStart && _isBlank(before.codeUnitAt(last))) {
      last--;
    }
    var closer = last < lineStart
        ? -1
        : _editing.closingBracket(before.codeUnitAt(last));
    if (closer >= 0 && _isLiteralAt(line, last - lineStart)) {
      closer = -1;
    }
    if (closer < 0 && indentation.isEmpty && lineBreak == '\n') {
      return newValue;
    }
    final head =
        '${before.substring(0, start)}$lineBreak$indentation'
        '${closer < 0 ? '' : indent}';
    final ownLine =
        closer >= 0 && end < before.length && before.codeUnitAt(end) == closer
        ? '$lineBreak$indentation'
        : '';
    return TextEditingValue(
      text: '$head$ownLine${before.substring(end)}',
      selection: TextSelection.collapsed(offset: head.length),
    );
  }

  /// Whether a pair may be completed before [offset] of [text].
  bool _isBoundary(String text, int offset) {
    if (offset == text.length) {
      return true;
    }
    final unit = text.codeUnitAt(offset);
    return _isBlank(unit) ||
        unit == _newline ||
        unit == _return ||
        _editing.openingBracket(unit) >= 0 ||
        _state.isCloser(offset);
  }

  static bool _isBlank(int unit) => unit == _space || unit == _tab;

  /// Whether [unit] is a digit, `_`, or a letter.
  ///
  /// Above ASCII, the blocks of punctuation and symbols and the surrogates are
  /// taken for no letters.
  static bool _isWord(int unit) {
    if (unit < 0x80) {
      final lower = unit | 0x20;
      return lower >= 0x61 && lower <= 0x7A ||
          unit >= 0x30 && unit <= 0x39 ||
          unit == 0x5F;
    }
    return unit >= 0xC0 &&
        unit != 0xD7 &&
        unit != 0xF7 &&
        !(unit >= 0x2000 && unit <= 0x2BFF) &&
        !(unit >= 0x3000 && unit <= 0x303F) &&
        !(unit >= 0xD800 && unit <= 0xDFFF);
  }

  // What follows reads the tokens of the highlighter to tell code from strings
  // and comments. A view of tokens is not used after another line was read.

  /// Whether the caret at [offset] is inside a string or a comment.
  bool _isInLiteral(int offset) {
    final document = controller.document;
    final line = document.lineAt(offset);
    final column = offset - document.lineStart(line);
    final tokens = controller.highlighter.lineTokens(line);
    if (column == 0) {
      return line > 0 &&
          (document.lineLength(line) == 0 ||
              tokens.count > 0 && _isLiteral(line, tokens, 0)) &&
          _isOpenAfter(line - 1);
    }
    final i = tokens.tokenAt(column - 1);
    if (i >= tokens.count) {
      return false;
    }
    // The string goes on after an interpolation.
    if (tokens.tokenKind(i) == TokenKind.interpolation &&
        document.codeUnitAt(line, column - 1) == _closeBrace) {
      return true;
    }
    if (!_isLiteral(line, tokens, i)) {
      return false;
    }
    return tokens.tokenEnd(i) > column ||
        i + 1 < tokens.count && _isLiteral(line, tokens, i + 1) ||
        !_isClosed(line, i);
  }

  /// Whether the unit at [column] of [line] is part of a string or a comment.
  bool _isLiteralAt(int line, int column) {
    final tokens = controller.highlighter.lineTokens(line);
    final i = tokens.tokenAt(column);
    return i < tokens.count && _isLiteral(line, tokens, i);
  }

  bool _isLiteral(int line, LineTokens tokens, int i) =>
      switch (tokens.tokenKind(i)) {
        TokenKind.string ||
        TokenKind.escape ||
        TokenKind.comment ||
        TokenKind.docComment ||
        TokenKind.regex => true,
        // A quoted key, say.
        _ => _isQuoteUnit(
          controller.document.codeUnitAt(line, tokens.tokenStart(i)),
        ),
      };

  bool _isQuoteUnit(int unit) =>
      unit == _quote || unit == _doubleQuote || _editing.isQuote(unit);

  /// Whether [marker] is at [column] of [line].
  bool _matches(int line, int column, String marker) {
    final document = controller.document;
    if (column < 0 || column + marker.length > document.lineLength(line)) {
      return false;
    }
    for (var i = 0; i < marker.length; i++) {
      if (document.codeUnitAt(line, column + i) != marker.codeUnitAt(i)) {
        return false;
      }
    }
    return true;
  }

  /// Whether the literal that is token [i] of [line] ends where the token does.
  bool _isClosed(int line, int i) {
    final tokens = controller.highlighter.lineTokens(line);
    final start = tokens.tokenStart(i);
    final end = tokens.tokenEnd(i);
    final kind = tokens.tokenKind(i);
    final previous = i > 0 ? tokens.tokenKind(i - 1) : null;
    final document = controller.document;
    final editing = _editing;

    final block = editing.blockComment;
    if (block != null) {
      final opens = _matches(line, start, block.open);
      if (_matches(line, end - block.close.length, block.close) &&
          (!opens || end - start >= block.open.length + block.close.length)) {
        return true;
      }
      if (opens) {
        return false;
      }
    }
    final marker = editing.lineComment;
    if (marker != null && _matches(line, start, marker) ||
        kind == TokenKind.comment ||
        kind == TokenKind.escape) {
      return false;
    }
    final last = document.codeUnitAt(line, end - 1);
    if (kind == TokenKind.regex) {
      return end - start > 1 && last == _slash;
    }
    if (!_isQuoteUnit(last)) {
      return false;
    }
    if (end - start == 1) {
      // A closing quote on its own follows the string it closes.
      if (previous == null) {
        return line > 0 && _endsInString(line - 1);
      }
      return previous == TokenKind.string ||
          previous == TokenKind.escape ||
          previous == TokenKind.interpolation &&
              document.codeUnitAt(line, start - 1) != _openBrace;
    }
    // The opening quote, after a prefix such as `r` or `rb`.
    var at = start;
    while (at < end &&
        at < start + 4 &&
        !_isQuoteUnit(document.codeUnitAt(line, at))) {
      at++;
    }
    if (at == end || at == start + 4) {
      return true;
    }
    final quote = document.codeUnitAt(line, at);
    bool continued() => start == 0 && line > 0 && _endsInString(line - 1);
    if (quote != last) {
      return continued();
    }
    final triple =
        at + 2 < end &&
        document.codeUnitAt(line, at + 1) == quote &&
        document.codeUnitAt(line, at + 2) == quote;
    if (!triple) {
      return end - at >= 2;
    }
    if (end - at >= 6) {
      return document.codeUnitAt(line, end - 2) == quote &&
          document.codeUnitAt(line, end - 3) == quote;
    }
    return continued();
  }

  /// The last line at or above [line] that is not empty, or `-1`.
  int _filledLine(int line) {
    final document = controller.document;
    var at = line;
    while (at >= 0 && line - at < _emptyLines && document.lineLength(at) == 0) {
      at--;
    }
    return at >= 0 && document.lineLength(at) > 0 ? at : -1;
  }

  /// Whether [line] ends in a token of a string.
  bool _endsInString(int line) {
    final at = _filledLine(line);
    if (at < 0) {
      return false;
    }
    final tokens = controller.highlighter.lineTokens(at);
    if (tokens.lastEnd != controller.document.lineLength(at)) {
      return false;
    }
    final i = tokens.count - 1;
    final kind = tokens.tokenKind(i);
    final marker = _editing.lineComment;
    return kind == TokenKind.string ||
        kind == TokenKind.escape ||
        kind == TokenKind.docComment &&
            !(marker != null && _matches(at, tokens.tokenStart(i), marker));
  }

  /// Whether a string or a comment goes on after [line].
  bool _isOpenAfter(int line) {
    final at = _filledLine(line);
    if (at < 0) {
      return false;
    }
    final tokens = controller.highlighter.lineTokens(at);
    final i = tokens.count - 1;
    if (tokens.lastEnd != controller.document.lineLength(at) ||
        !_isLiteral(at, tokens, i)) {
      return false;
    }
    final start = tokens.tokenStart(i);
    final marker = _editing.lineComment;
    if (marker != null && _matches(at, start, marker)) {
      return false;
    }
    return !_isClosed(at, i);
  }
}
