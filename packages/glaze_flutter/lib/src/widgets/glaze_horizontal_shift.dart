/// Paint-only horizontal viewport shift driven by a [ValueListenable<double>].
library;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Translates [child] horizontally by `-offset.value` during painting without
/// rebuilding line widgets or re-laying out text on horizontal scroll.
final class GlazeHorizontalShift extends SingleChildRenderObjectWidget {
  /// Creates a clipped paint-only horizontal shifter following [offset].
  const GlazeHorizontalShift({required this.offset, super.child, super.key});

  /// Horizontal scroll offset in logical pixels.
  final ValueListenable<double> offset;

  @override
  RenderGlazeHorizontalShift createRenderObject(BuildContext context) =>
      RenderGlazeHorizontalShift(offset);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderGlazeHorizontalShift renderObject,
  ) {
    renderObject.offset = offset;
  }
}

/// Render object backing [GlazeHorizontalShift].
final class RenderGlazeHorizontalShift extends RenderProxyBox {
  /// Creates a render object listening to [_offset].
  RenderGlazeHorizontalShift(this._offset);

  ValueListenable<double> _offset;
  final _clipLayer = LayerHandle<ClipRectLayer>();

  /// Active horizontal offset listenable.
  ValueListenable<double> get offset => _offset;

  set offset(ValueListenable<double> value) {
    if (identical(value, _offset)) {
      return;
    }
    if (attached) {
      _offset.removeListener(markNeedsPaint);
      value.addListener(markNeedsPaint);
    }
    _offset = value;
    markNeedsPaint();
  }

  double get _dx => _offset.value;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _offset.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _offset.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _clipLayer.layer = null;
    super.dispose();
  }

  BoxConstraints _unboundedWidth(BoxConstraints constraints) => BoxConstraints(
    minHeight: constraints.minHeight,
    maxHeight: constraints.maxHeight,
  );

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(_unboundedWidth(constraints), parentUsesSize: true);
    size = constraints.constrain(
      Size(
        constraints.hasBoundedWidth ? constraints.maxWidth : child.size.width,
        child.size.height,
      ),
    );
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final child = this.child;
    final height = child == null
        ? 0.0
        : child.getDryLayout(_unboundedWidth(constraints)).height;
    return constraints.constrain(
      Size(constraints.hasBoundedWidth ? constraints.maxWidth : 0, height),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) {
      return;
    }
    final dx = _dx;
    if (dx == 0 && child.size.width <= size.width) {
      _clipLayer.layer = null;
      context.paintChild(child, offset);
      return;
    }
    _clipLayer.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (context, offset) => context.paintChild(child, offset - Offset(dx, 0)),
      oldLayer: _clipLayer.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) {
      return false;
    }
    final shift = Offset(-_dx, 0);
    return result.addWithPaintOffset(
      offset: shift,
      position: position,
      hitTest: (result, position) => child.hitTest(result, position: position),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(-_dx, 0, 0, 1);
  }
}
