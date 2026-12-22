/// Composable single-line syntax-highlighted code row widget.
library;

import 'package:flutter/widgets.dart';

import '../selection/glaze_selectable_line.dart';
import '../selection/glaze_selection_controller.dart';

/// Renders one syntax-highlighted code line with optional background fill and
/// [GlazeSelectionController] integration.
final class GlazeLine extends StatelessWidget {
  /// Creates a single-line widget displaying [span].
  const GlazeLine({
    required this.span,
    this.lineIndex = 0,
    this.lineLength = 0,
    this.backgroundColor,
    this.softWrap = false,
    this.overflow = TextOverflow.visible,
    this.selectionController,
    this.selectionColor,
    super.key,
  });

  /// Prebuilt highlighted span for this line.
  final TextSpan span;

  /// Zero-based line index used when [selectionController] is attached.
  final int lineIndex;

  /// Length of the underlying line text in UTF-16 code units.
  final int lineLength;

  /// Optional line background fill (for example active line or diff tint).
  final Color? backgroundColor;

  /// Whether long lines wrap onto multiple visual lines.
  final bool softWrap;

  /// Overflow policy applied when [softWrap] is `false`.
  final TextOverflow overflow;

  /// Optional virtual selection controller managing copy/highlight across
  /// lazy lists.
  final GlazeSelectionController? selectionController;

  /// Selection highlight color used when [selectionController] is set.
  final Color? selectionColor;

  @override
  Widget build(BuildContext context) {
    Widget content = Text.rich(
      span,
      textDirection: TextDirection.ltr,
      softWrap: softWrap,
      maxLines: softWrap ? null : 1,
      overflow: overflow,
    );
    final controller = selectionController;
    if (controller != null && selectionColor != null) {
      content = GlazeSelectableLine(
        controller: controller,
        line: lineIndex,
        lineLength: lineLength,
        selectionColor: selectionColor!,
        child: content,
      );
    }
    if (backgroundColor != null) {
      content = ColoredBox(color: backgroundColor!, child: content);
    }
    return content;
  }
}
