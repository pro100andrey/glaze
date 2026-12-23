/// Imperative scroll and panning controller for `GlazeCodeView` and
/// `SliverGlazeCode`.
library;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../controller/glaze_search_controller.dart';

/// A built row of a soft-wrapped viewport: its line, scroll offset of its top,
/// and height (package-internal).
typedef GlazeRowExtent = ({int line, double offset, double height});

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
    this.verticalController.addListener(_yieldSeek);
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

  List<GlazeRowExtent> Function()? _rows;

  /// Zero-based index of the first currently visible line (or `0`).
  int get firstVisibleLine {
    if (!verticalController.hasClients || _lineCount == 0 || _lineExtent <= 0) {
      return 0;
    }
    if (_rows?.call() case final rows? when rows.isNotEmpty) {
      final top = verticalController.offset;
      for (final row in rows) {
        if (row.offset + row.height > top + _epsilon) {
          return row.line;
        }
      }
      return rows.last.line;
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
    if (_rows?.call() case final rows? when rows.isNotEmpty) {
      final bottom = pos.pixels + pos.viewportDimension;
      var last = 0;
      for (final row in rows) {
        if (row.offset < bottom - _epsilon) {
          last = row.line;
        }
      }
      return last;
    }
    final count = ((pos.pixels + pos.viewportDimension) / _lineExtent).ceil();
    return count.clamp(1, _lineCount) - 1;
  }

  void _syncHorizontal() {
    if (horizontalController.hasClients) {
      _horizontalOffset.value = horizontalController.offset;
    }
  }

  static const _epsilon = 0.5;
  static const _maxSeekSteps = 32;
  var _seekTicket = 0;
  var _seeking = false;
  var _jumping = false;

  /// Gives up the running [_seek] when anything else scrolls the view.
  void _yieldSeek() {
    if (_seeking && !_jumping) {
      _seeking = false;
      _seekTicket++;
    }
  }

  /// Supplies the measured rows of a soft-wrapped viewport, sorted by line, or
  /// `null` when every line is [lineExtent] tall (package-internal).
  void attachRows(List<GlazeRowExtent> Function()? rows) => _rows = rows;

  /// Forgets [rows] if they are still the attached ones (package-internal).
  void detachRows(List<GlazeRowExtent> Function() rows) {
    if (_rows == rows) {
      _rows = null;
    }
  }

  /// Re-reads the horizontal scroll position, which changes without notifying
  /// when the content shrinks (package-internal).
  void syncHorizontalOffset() => _syncHorizontal();

  /// Jumps towards a wrapped row that may not be built yet, correcting the
  /// estimate frame by frame until the row can be placed exactly.
  void _seek(int line, double alignment, int ticket, int step) {
    final provider = _rows;
    if (ticket != _seekTicket) {
      return;
    }
    _seeking = false;
    if (provider == null || !verticalController.hasClients) {
      return;
    }
    final rows = provider();
    final pos = verticalController.position;
    if (rows.isEmpty) {
      // The code is scrolled away: go where it is about to be, then look again.
      if (step == 0) {
        _step(
          _targetOffsetForLine(line, alignment),
          line,
          alignment,
          ticket,
          1,
        );
      }
      return;
    }
    GlazeRowExtent? target;
    var height = 0.0;
    for (final row in rows) {
      height += row.height;
      if (row.line == line) {
        target = row;
      }
    }
    final anchor = target ?? (line < rows.first.line ? rows.first : rows.last);
    final estimate =
        anchor.offset + (line - anchor.line) * (height / rows.length);
    final to = (estimate - pos.viewportDimension * alignment).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if (target != null && (to - pos.pixels).abs() < _epsilon) {
      return;
    }
    _step(to, line, alignment, ticket, step + 1);
  }

  /// Jumps to offset [to] and goes on with [step] of the [_seek] after a frame.
  void _step(double to, int line, double alignment, int ticket, int step) {
    if ((to - verticalController.offset).abs() >= _epsilon) {
      _jumping = true;
      verticalController.jumpTo(to);
      _jumping = false;
    }
    if (step <= _maxSeekSteps) {
      _seeking = true;
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _seek(line, alignment, ticket, step))
        ..ensureVisualUpdate();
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
    final ticket = ++_seekTicket;
    if (_rows != null) {
      _seek(line.clamp(0, _lineCount - 1), alignment, ticket, 0);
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
    final ticket = ++_seekTicket;
    if (_rows case final rows?) {
      final target = line.clamp(0, _lineCount - 1);
      final mounted = rows();
      final pos = verticalController.position;
      var to = _targetOffsetForLine(target, alignment);
      if (mounted.isNotEmpty) {
        final anchor = mounted.firstWhere(
          (row) => row.line >= target,
          orElse: () => mounted.last,
        );
        to =
            (anchor.offset +
                    (target - anchor.line) * _lineExtent -
                    pos.viewportDimension * alignment)
                .clamp(pos.minScrollExtent, pos.maxScrollExtent);
      }
      _seeking = false;
      return verticalController
          .animateTo(to, duration: duration, curve: curve)
          .then((_) {
            // The future also completes when the user takes over on the way.
            if (verticalController.hasClients) {
              final now = verticalController.position;
              final end = to.clamp(now.minScrollExtent, now.maxScrollExtent);
              if ((now.pixels - end).abs() < _epsilon) {
                _seek(target, alignment, ticket, 0);
              }
            }
          });
    }
    return verticalController.animateTo(
      _targetOffsetForLine(line, alignment),
      duration: duration,
      curve: curve,
    );
  }

  /// Ensures UTF-16 [column] is visible horizontally when panning is active.
  ///
  /// The column is placed at `column * charAdvance`. Where the line has tabs
  /// drawn to stops or wide characters before [column], give as [charAdvance]
  /// the width up to [column] divided by it.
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
    verticalController.removeListener(_yieldSeek);
    _horizontalOffset.dispose();
    if (_ownsVertical) {
      verticalController.dispose();
    }
    if (_ownsHorizontal) {
      horizontalController.dispose();
    }
  }
}
