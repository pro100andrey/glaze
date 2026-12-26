/// Per-line visual decoration and diff-gutter metadata for virtualized code
/// views.
library;

import 'package:flutter/widgets.dart';

/// Describes optional line-level background tinting, custom line numbering,
/// and diff markers (`+` / `−`) for a single row in `GlazeCodeView` or
/// `SliverGlazeCode`.
final class GlazeLineDecoration {
  /// Creates a line decoration.
  const GlazeLineDecoration({
    this.backgroundColor,
    this.gutterBackgroundColor,
    this.lineNumber,
    this.secondaryLineNumber,
    this.usesRowNumber = true,
    this.mark,
  });

  /// Optional background fill painted behind the full row (overridden when
  /// the row is the active or active-search line).
  final Color? backgroundColor;

  /// Optional background fill painted behind this row's gutter cell.
  final Color? gutterBackgroundColor;

  /// Optional override for the primary 1-based line number, on the right when
  /// `dualLineNumbers` is enabled.
  ///
  /// A row without one shows its own number, unless [usesRowNumber] is `false`,
  /// or `dualLineNumbers` is enabled and [secondaryLineNumber] is given: a line
  /// removed by a diff has a number in the old file only.
  final int? lineNumber;

  /// Optional secondary 1-based line number, shown on the left when
  /// `dualLineNumbers` is enabled.
  final int? secondaryLineNumber;

  /// Whether a row without a [lineNumber] shows its own number, counted from 1.
  ///
  /// `false` leaves the place empty, as in the header rows of a diff, where the
  /// number would read as one of the file.
  final bool usesRowNumber;

  /// Optional diff marker glyph (`'+'` or `'−'`) shown when `showDiffMarks` is
  /// enabled.
  final String? mark;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GlazeLineDecoration &&
          other.backgroundColor == backgroundColor &&
          other.gutterBackgroundColor == gutterBackgroundColor &&
          other.lineNumber == lineNumber &&
          other.secondaryLineNumber == secondaryLineNumber &&
          other.usesRowNumber == usesRowNumber &&
          other.mark == mark;

  @override
  int get hashCode => Object.hash(
    backgroundColor,
    gutterBackgroundColor,
    lineNumber,
    secondaryLineNumber,
    usesRowNumber,
    mark,
  );
}

/// Callback supplying an optional [GlazeLineDecoration] for 0-based [line].
typedef GlazeLineDecorationBuilder = GlazeLineDecoration? Function(int line);
