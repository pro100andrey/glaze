/// Virtualized `Selectable` host bridging a code list into `SelectionArea`.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'glaze_selectable_line.dart';
import 'glaze_selection_controller.dart';

/// Bridges a virtualized list of [GlazeSelectableLine] rows into an enclosing
/// `SelectionArea` while disabling child `RichText` selectable registration.
final class GlazeVirtualSelectable extends StatelessWidget {
  /// Creates a virtual selectable wrapper over [child].
  const GlazeVirtualSelectable({
    required this.controller,
    required this.child,
    this.verticalController,
    this.horizontalController,
    this.codeLeft = 0,
    super.key,
  });

  /// Selection controller tracking the full document range.
  final GlazeSelectionController controller;

  /// Optional vertical scroll controller for edge auto-scrolling during drag.
  final ScrollController? verticalController;

  /// Optional horizontal scroll controller for edge auto-scrolling.
  final ScrollController? horizontalController;

  /// Left inset (for example gutter width) triggering backward horizontal
  /// auto-scroll when dragging past it.
  final double codeLeft;

  /// Virtualized list subtree containing [GlazeSelectableLine] rows.
  final Widget child;

  @override
  Widget build(BuildContext context) => _GlazeVirtualSelectableBox(
    controller: controller,
    verticalController: verticalController,
    horizontalController: horizontalController,
    codeLeft: codeLeft,
    child: SelectionContainer.disabled(child: child),
  );
}

final class _GlazeVirtualSelectableBox extends SingleChildRenderObjectWidget {
  const _GlazeVirtualSelectableBox({
    required this.controller,
    required this.verticalController,
    required this.horizontalController,
    required this.codeLeft,
    required super.child,
  });

  final GlazeSelectionController controller;
  final ScrollController? verticalController;
  final ScrollController? horizontalController;
  final double codeLeft;

  @override
  RenderGlazeVirtualSelectable createRenderObject(BuildContext context) =>
      RenderGlazeVirtualSelectable(
        controller,
        verticalController,
        horizontalController,
        codeLeft,
      )..registrar = SelectionContainer.maybeOf(context);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderGlazeVirtualSelectable renderObject,
  ) {
    renderObject
      ..update(controller, verticalController, horizontalController, codeLeft)
      ..registrar = SelectionContainer.maybeOf(context);
  }
}

/// Custom [Selectable] render object exposing a full virtualized code document
/// to Flutter's `SelectionArea`.
final class RenderGlazeVirtualSelectable extends RenderProxyBox
    with Selectable, SelectionRegistrant {
  /// Creates a virtual selectable render object.
  RenderGlazeVirtualSelectable(
    this._controller,
    this._vertical,
    this._horizontal,
    this._codeLeft,
  );

  GlazeSelectionController _controller;
  ScrollController? _vertical;
  ScrollController? _horizontal;
  double _codeLeft;

  static const _edgeZone = 12.0;
  static const _minStep = 4.0;
  static const _maxStep = 48.0;

  /// Updates controller and scroll dependencies.
  void update(
    GlazeSelectionController controller,
    ScrollController? vertical,
    ScrollController? horizontal,
    double codeLeft,
  ) {
    _codeLeft = codeLeft;
    if (identical(_controller, controller) &&
        identical(_vertical, vertical) &&
        identical(_horizontal, horizontal)) {
      return;
    }
    if (attached) {
      _unlisten();
    }
    _controller = controller;
    _vertical = vertical;
    _horizontal = horizontal;
    if (attached) {
      _listen();
    }
  }

  void _listen() {
    _vertical?.addListener(_onScroll);
    _horizontal?.addListener(_onScroll);
  }

  void _unlisten() {
    _vertical?.removeListener(_onScroll);
    _horizontal?.removeListener(_onScroll);
  }

  void _onScroll() {
    if (_controller.hasSelection) {
      _controller.notifyScroll();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen();
  }

  @override
  void detach() {
    _unlisten();
    super.detach();
  }

  @override
  void dispose() {
    registrar = null;
    super.dispose();
  }

  @override
  void addListener(VoidCallback listener) => _controller.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _controller.removeListener(listener);

  @override
  List<Rect> get boundingBoxes => [paintBounds];

  @override
  void pushHandleLayers(LayerLink? startHandle, LayerLink? endHandle) {}

  @override
  int get contentLength => _controller.contentLength;

  @override
  SelectedContent? getSelectedContent() => _controller.hasSelection
      ? SelectedContent(plainText: _controller.selectedText)
      : null;

  @override
  SelectedContentRange? getSelection() => _controller.selectedContentRange;

  @override
  SelectionGeometry get value {
    final ordered = _controller.selectionRange;
    if (ordered == null || !attached || !hasSize) {
      return SelectionGeometry(
        status: SelectionStatus.none,
        hasContent: _controller.lineCount > 0,
      );
    }
    final rects = <Rect>[];
    SelectionPoint? start;
    SelectionPoint? end;
    var firstMounted = _controller.lineCount;
    for (final row in _controller.mountedRows) {
      if (!row.hasSize) {
        continue;
      }
      firstMounted = math.min(firstMounted, row.line);
      final range = _controller.rangeForLine(row.line, row.lineLength);
      final holdsEdge =
          row.line == ordered.$1.line || row.line == ordered.$2.line;
      if (range == null && !holdsEdge) {
        continue;
      }
      final topLeft = row.localToGlobal(Offset.zero, ancestor: this);
      final rect = topLeft & row.size;
      if (range != null) {
        rects.add(rect);
      }
      if (row.line == ordered.$1.line) {
        start = SelectionPoint(
          localPosition: rect.bottomLeft,
          lineHeight: rect.height,
          handleType: TextSelectionHandleType.left,
        );
      }
      if (row.line == ordered.$2.line) {
        end = SelectionPoint(
          localPosition: rect.bottomRight,
          lineHeight: rect.height,
          handleType: TextSelectionHandleType.right,
        );
      }
    }
    SelectionPoint fallback(GlazeTextPosition p, {required bool left}) =>
        SelectionPoint(
          localPosition: p.line < firstMounted
              ? Offset.zero
              : size.bottomLeft(Offset.zero),
          lineHeight: 0,
          handleType: left
              ? TextSelectionHandleType.left
              : TextSelectionHandleType.right,
        );
    return SelectionGeometry(
      status: _controller.hasSelection
          ? SelectionStatus.uncollapsed
          : SelectionStatus.collapsed,
      hasContent: true,
      selectionRects: rects,
      startSelectionPoint: start ?? fallback(ordered.$1, left: true),
      endSelectionPoint: end ?? fallback(ordered.$2, left: false),
    );
  }

  GlazeTextPosition? _positionAt(Offset global) {
    final local = globalToLocal(global);
    final clamped = localToGlobal(
      Offset(
        local.dx.clamp(0, size.width),
        local.dy.clamp(0, math.max(0, size.height - 1)),
      ),
    );
    RenderGlazeSelectableLine? nearest;
    var bestGap = double.infinity;
    for (final row in _controller.mountedRows) {
      if (!row.hasSize) {
        continue;
      }
      final top = row.localToGlobal(Offset.zero).dy;
      final bottom = top + row.size.height;
      final gap = clamped.dy < top
          ? top - clamped.dy
          : clamped.dy >= bottom
          ? clamped.dy - bottom
          : 0.0;
      if (gap < bestGap) {
        bestGap = gap;
        nearest = row;
      }
    }
    if (nearest == null) {
      return null;
    }
    return (line: nearest.line, column: nearest.columnAt(clamped));
  }

  bool _autoScroll(Offset global) {
    final local = globalToLocal(global);
    final bottom = size.height - _edgeZone;
    final right = size.width - _edgeZone;
    final dy = local.dy < _edgeZone
        ? local.dy - _edgeZone
        : local.dy > bottom
        ? local.dy - bottom
        : 0.0;
    final dx = local.dx < _codeLeft
        ? local.dx - _codeLeft
        : local.dx > right
        ? local.dx - right
        : 0.0;
    bool step(ScrollController? controller, double past) {
      if (past == 0 || controller == null || !controller.hasClients) {
        return false;
      }
      final delta = (_minStep + past.abs() * 0.4).clamp(_minStep, _maxStep);
      final pos = controller.position;
      final to = (pos.pixels + (past.isNegative ? -delta : delta)).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if (to == pos.pixels) {
        return false;
      }
      pos.jumpTo(to);
      return true;
    }

    final movedV = step(_vertical, dy);
    return step(_horizontal, dx) || movedV;
  }

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) {
    switch (event) {
      case SelectAllSelectionEvent():
        _controller.selectAll();
      case ClearSelectionEvent():
        _controller.clear();
      case SelectWordSelectionEvent(:final globalPosition):
        if (_positionAt(globalPosition) case final p?) {
          _controller.takeSelection(p, TextGranularity.word);
        }
      case SelectParagraphSelectionEvent(:final globalPosition):
        if (_positionAt(globalPosition) case final p?) {
          _controller.takeSelection(p, TextGranularity.paragraph);
        }
      case final SelectionEdgeUpdateEvent edge:
        final p = _positionAt(edge.globalPosition);
        if (p == null) {
          return SelectionResult.end;
        }
        if (edge.type == SelectionEventType.startEdgeUpdate) {
          _controller.dragSelectionStart(p);
          return SelectionResult.end;
        }
        _controller.dragSelectionEnd(p, edge.granularity);
        if (_controller.hasSelection && _autoScroll(edge.globalPosition)) {
          return SelectionResult.pending;
        }
      case GranularlyExtendSelectionEvent(
        :final forward,
        :final isEnd,
        :final granularity,
      ):
        _controller.extendSelection(
          isEnd: isEnd,
          move: (edge) => _controller.movePosition(
            edge,
            forward: forward,
            by: granularity,
          ),
        );
      case DirectionallyExtendSelectionEvent(:final isEnd, :final direction):
        _controller.moveVerticalSelection(
          down:
              direction == SelectionExtendDirection.nextLine ||
              direction == SelectionExtendDirection.forward,
          isEnd: isEnd,
        );
      default:
        return SelectionResult.none;
    }
    return SelectionResult.end;
  }
}
