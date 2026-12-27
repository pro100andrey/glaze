/// What a code field asks of the text field in it: [GlazeTextFieldSettings].
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controller/glaze_editing_controller.dart';

/// Builds the text field of a code field.
///
/// The field has to follow every value of [settings], show no decoration, be
/// left to right, and take several lines ([TextInputType.multiline] with
/// [TextInputAction.newline]). Autocorrection, suggestions, smart quotes, smart
/// dashes, spell check and autofill do not suit code.
typedef GlazeTextFieldBuilder = Widget Function(
  BuildContext context,
  GlazeTextFieldSettings settings,
);

/// Builds a scrollbar for [controller] around [child], showing the
/// notifications that [predicate] lets through.
///
/// A code field has one for each direction.
typedef GlazeScrollbarBuilder = Widget Function(
  BuildContext context,
  Widget child, {
  required ScrollController controller,
  required ScrollNotificationPredicate predicate,
});

/// What a code field asks of the text field in it.
@immutable
final class GlazeTextFieldSettings {
  /// Creates the settings of a text field.
  const GlazeTextFieldSettings({
    required this.controller,
    required this.focusNode,
    required this.scrollController,
    required this.style,
    required this.strutStyle,
    required this.cursorColor,
    required this.selectionColor,
    required this.inputFormatters,
    this.undoController,
    this.onChanged,
    this.minLines,
    this.maxLines,
    this.expands = false,
    this.readOnly = false,
    this.enabled = true,
    this.autofocus = false,
  });

  /// Holds the text and colors it.
  final GlazeEditingController controller;

  /// Focus of the text field.
  final FocusNode focusNode;

  /// Scrolls the text up and down.
  final ScrollController scrollController;

  /// Undoes and redoes, or `null` for the text field's own.
  final UndoHistoryController? undoController;

  /// Style of the code.
  final TextStyle style;

  /// Gives every row the height of [style], whatever its characters are.
  final StrutStyle strutStyle;

  /// Color of the caret and of selection handles.
  final Color cursorColor;

  /// Color behind selected text.
  final Color selectionColor;

  /// Formatters of the code field, to be given on in this order.
  final List<TextInputFormatter> inputFormatters;

  /// Called when the user changes the text.
  final ValueChanged<String>? onChanged;

  /// Least height in rows.
  final int? minLines;

  /// Most height in rows; `null` for as many as the text has.
  final int? maxLines;

  /// Whether the text field fills the height it is given.
  final bool expands;

  /// Whether the text can be selected and copied only.
  final bool readOnly;

  /// Whether the text field can be focused and used at all.
  final bool enabled;

  /// Whether the text field takes the focus when it appears.
  final bool autofocus;
}
