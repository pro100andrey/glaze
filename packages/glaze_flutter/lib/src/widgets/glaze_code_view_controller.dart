/// Imperative scroll and panning controller for `GlazeCodeView` and
/// `SliverGlazeCode`.
library;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../controller/glaze_search_controller.dart';

/// Coordinates vertical scrolling, paint-only horizontal panning, and viewport
/// queries for a `GlazeCodeView`.
final class GlazeCodeViewController {
  /// Creates a controller with optional caller-owned scroll controllers.
  GlazeCodeViewController({
    ScrollController? verticalController,
    ScrollController? horizontalController,
  }) : verticalController = verticalController ?? ScrollController(),
       horizontalController = horizontalController ?? ScrollController(),
       _ownsVertical = verticalController == null,
       _ownsHorizontal = horizontalController == null {
    this.horizontalController.addListener(_syncHorizontal);
  }

  /// Vertical scroll controller bound to the code viewport.
  final ScrollController verticalController;

  /// Horizontal scroll controller driving paint-only panning.
  final ScrollController horizontalController;

  final bool _ownsVertical;
  final bool _ownsHorizontal;
  final _horizontalOffset = ValueNotifier<double>(0);
  var _lineExtent = 18.85;
  var _lineCount = 0;

  /// Paint-only horizontal shift offset listenable.
  ValueListenable<double> get horizontalOffset => _horizontalOffset;

  /// Total number of lines reported by the attached code viewport.
  int get lineCount => _lineCount;

  /// Resolved single-line extent in logical pixels.
  double get lineExtent => _lineExtent;

  /// Zero-based index of the first currently visible line (or `0`).
  int get firstVisibleLine {
    if (!verticalController.hasClients || _lineCount == 0 || _lineExtent <= 0) {
      return 0;
    }
    return (verticalController.offset / _lineExtent).floor().clamp(
      0,
      _lineCount - 1,
    );
  }

  /// Zero-based index of the last currently visible line (or `0`).
  int get lastVisibleLine {
    if (!verticalController.hasClients || _lineCount == 0 || _lineExtent <= 0) {
      return 0;
    }
    final pos = verticalController.position;
    final count = ((pos.pixels + pos.viewportDimension) / _lineExtent).ceil();
    return count.clamp(1, _lineCount) - 1;
  }

  void _syncHorizontal() {
    if (horizontalController.hasClients) {
      _horizontalOffset.value = horizontalController.offset;
    }
  }

  /// Records resolved viewport metrics (package-internal).
  void attachMetrics(double lineExtent, int lineCount) {
    _lineExtent = lineExtent;
    _lineCount = lineCount;
  }

  double _targetOffsetForLine(int line, double alignment) {
    final clampedLine = line.clamp(0, _lineCount - 1);
    final pos = verticalController.position;
    final target =
        clampedLine * _lineExtent - pos.viewportDimension * alignment;
    return target.clamp(pos.minScrollExtent, pos.maxScrollExtent);
  }

  /// Jumps vertically so 0-based [line] sits at [alignment] (`0.0` top,
  /// `0.5` center).
  void scrollToLine(int line, {double alignment = 0.2}) {
    if (!verticalController.hasClients || _lineCount == 0) {
      return;
    }
    verticalController.jumpTo(_targetOffsetForLine(line, alignment));
  }

  /// Smoothly animates vertically so 0-based [line] sits at [alignment].
  Future<void> animateToLine(
    int line, {
    double alignment = 0.2,
    Duration duration = const Duration(milliseconds: 220),
    Curve curve = Curves.easeOutCubic,
  }) {
    if (!verticalController.hasClients || _lineCount == 0) {
      return Future.value();
    }
    return verticalController.animateTo(
      _targetOffsetForLine(line, alignment),
      duration: duration,
      curve: curve,
    );
  }

  /// Ensures UTF-16 [column] is visible horizontally when panning is active.
  void revealColumn(int column, double charAdvance) {
    if (!horizontalController.hasClients) {
      return;
    }
    final pos = horizontalController.position;
    final x = column * charAdvance;
    const margin = 24.0;
    if (x >= pos.pixels && x <= pos.pixels + pos.viewportDimension - margin) {
      return;
    }
    final target = x - pos.viewportDimension * 0.3;
    horizontalController.jumpTo(
      target.clamp(pos.minScrollExtent, pos.maxScrollExtent),
    );
  }

  /// Scrolls vertically to [match] and optionally pans horizontally to its
  /// starting column when [charAdvance] is provided.
  void scrollToMatch(
    GlazeSearchMatch match, {
    double alignment = 0.2,
    double? charAdvance,
  }) {
    scrollToLine(match.line, alignment: alignment);
    if (charAdvance != null) {
      revealColumn(match.start, charAdvance);
    }
  }

  /// Releases internally owned scroll controllers and offset notifier.
  void dispose() {
    horizontalController.removeListener(_syncHorizontal);
    _horizontalOffset.dispose();
    if (_ownsVertical) {
      verticalController.dispose();
    }
    if (_ownsHorizontal) {
      horizontalController.dispose();
    }
  }
}
