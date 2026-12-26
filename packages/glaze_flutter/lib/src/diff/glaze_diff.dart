/// Flutter decoration and overlay adapter for `package:glaze/diff.dart`.
library;

import 'package:flutter/painting.dart';
import 'package:glaze/diff.dart';

import '../span/line_overlay.dart';
import '../theme/glaze_theme_data.dart';
import '../widgets/glaze_line_decoration.dart';

const _defaultAdded = Color(0xFF2EA043);
const _defaultRemoved = Color(0xFFF85149);

/// Maps a [UnifiedDiff] into [GlazeLineDecoration] rows and intraline
/// [GlazeLineOverlay] spans for `GlazeCodeView` and `SliverGlazeCode`.
final class GlazeDiffAdapter {
  /// Creates an adapter for [diff] using explicit or default translucent green
  /// and red colors.
  GlazeDiffAdapter(
    this.diff, {
    Color addedColor = _defaultAdded,
    Color removedColor = _defaultRemoved,
  }) : _addedBg = addedColor.withAlpha(0x22),
       _addedGutter = addedColor.withAlpha(0x36),
       _addedWordStyle = TextStyle(backgroundColor: addedColor.withAlpha(0x4D)),
       _removedBg = removedColor.withAlpha(0x22),
       _removedGutter = removedColor.withAlpha(0x36),
       _removedWordStyle = TextStyle(
         backgroundColor: removedColor.withAlpha(0x4D),
       );

  /// Creates an adapter deriving diff hues from [theme]'s `inserted` and
  /// `deleted` token styles.
  factory GlazeDiffAdapter.forTheme(
    UnifiedDiff diff,
    GlazeThemeData? theme,
  ) => GlazeDiffAdapter(
    diff,
    addedColor: theme?.tokens.inserted?.color ?? _defaultAdded,
    removedColor: theme?.tokens.deleted?.color ?? _defaultRemoved,
  );

  /// Parsed unified diff rendered by this adapter.
  final UnifiedDiff diff;

  final Color _addedBg;
  final Color _addedGutter;
  final TextStyle _addedWordStyle;
  final Color _removedBg;
  final Color _removedGutter;
  final TextStyle _removedWordStyle;

  /// Returns row tinting, dual line numbers, and `+`/`−` mark for [line].
  GlazeLineDecoration? decorationOf(int line) {
    final kind = diff.kindOf(line);
    return switch (kind) {
      DiffLineKind.added => GlazeLineDecoration(
        backgroundColor: _addedBg,
        gutterBackgroundColor: _addedGutter,
        lineNumber: diff.newLineNumber(line),
        mark: '+',
      ),
      DiffLineKind.removed => GlazeLineDecoration(
        backgroundColor: _removedBg,
        gutterBackgroundColor: _removedGutter,
        secondaryLineNumber: diff.oldLineNumber(line),
        usesRowNumber: false,
        mark: '−',
      ),
      DiffLineKind.context => GlazeLineDecoration(
        secondaryLineNumber: diff.oldLineNumber(line),
        lineNumber: diff.newLineNumber(line),
      ),
      DiffLineKind.header ||
      DiffLineKind.hunk ||
      DiffLineKind.meta => const GlazeLineDecoration(usesRowNumber: false),
    };
  }

  /// Returns the intraline changed-span overlay for [line], if any.
  List<GlazeLineOverlay> overlaysOf(int line) {
    final span = diff.changeSpanOf(line);
    if (span == null) {
      return const [];
    }
    final kind = diff.kindOf(line);
    if (kind != DiffLineKind.added && kind != DiffLineKind.removed) {
      return const [];
    }
    return [
      GlazeLineOverlay(
        start: span.start,
        end: span.end,
        style: kind == DiffLineKind.added ? _addedWordStyle : _removedWordStyle,
        priority: GlazeOverlayPriority.diffWord,
      ),
    ];
  }

  /// Merges this adapter's intraline overlays with optional caller overlays.
  List<GlazeLineOverlay>? Function(int line) mergeOverlays(
    List<GlazeLineOverlay>? Function(int line)? extra,
  ) {
    if (extra == null) {
      return overlaysOf;
    }
    return (line) {
      final own = overlaysOf(line);
      final other = extra(line);
      if (other == null || other.isEmpty) {
        return own;
      }
      if (own.isEmpty) {
        return other;
      }
      return [...own, ...other];
    };
  }
}
