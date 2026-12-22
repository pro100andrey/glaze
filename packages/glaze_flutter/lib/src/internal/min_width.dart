/// Narrow-viewport guard that clips code rows instead of overflowing them.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Lays [child] out no narrower than [minWidth], clipping what does not fit.
final class MinWidthClip extends SingleChildRenderObjectWidget {
  /// Creates a guard around [child].
  const MinWidthClip({required this.minWidth, super.child, super.key});

  /// Smallest width the child is laid out with.
  final double minWidth;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMinWidthClip(minWidth);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderMinWidthClip).minWidth = minWidth;
  }
}

final class _RenderMinWidthClip extends RenderProxyBox {
  _RenderMinWidthClip(this._minWidth);

  double _minWidth;
  final _clip = LayerHandle<ClipRectLayer>();

  double get minWidth => _minWidth;

  set minWidth(double value) {
    if (value != _minWidth) {
      _minWidth = value;
      markNeedsLayout();
    }
  }

  BoxConstraints _widen(BoxConstraints constraints) =>
      constraints.maxWidth >= _minWidth
      ? constraints
      : constraints.copyWith(
          minWidth: math.max(constraints.minWidth, _minWidth),
          maxWidth: _minWidth,
        );

  @override
  void performLayout() {
    child!.layout(_widen(constraints), parentUsesSize: true);
    size = constraints.constrain(child!.size);
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      constraints.constrain(child!.getDryLayout(_widen(constraints)));

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child!.size.width <= size.width) {
      _clip.layer = null;
      context.paintChild(child!, offset);
      return;
    }
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      super.paint,
      oldLayer: _clip.layer,
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      size.contains(position) && super.hitTest(result, position: position);

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}
