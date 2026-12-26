/// Sideways scrolling of a view whose lines are drawn shifted.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Puts a scroll strip under [child] and scrolls it by a drag, a wheel, or a
/// trackpad over [child].
///
/// [child] scrolls vertically by itself and draws its lines at the offset of
/// [controller]. Input is left to the widgets around it when the lines fit.
final class GlazeSideScroll extends StatefulWidget {
  /// Creates a sideways scrolling area for lines of [contentWidth].
  const GlazeSideScroll({
    required this.controller,
    required this.contentWidth,
    required this.stripLeft,
    required this.thumbColor,
    required this.onMetricsChanged,
    required this.child,
    super.key,
  });

  /// Controller of the strip.
  final ScrollController controller;

  /// Width of the widest line with its margins.
  final double contentWidth;

  /// Where the strip begins: the width of the gutter.
  final double stripLeft;

  /// Color of the scrollbar thumb.
  final Color? thumbColor;

  /// Called when the extent changes, which can move the offset without telling
  /// the listeners of [controller].
  final VoidCallback onMetricsChanged;

  /// The vertically scrolling view.
  final Widget child;

  @override
  State<GlazeSideScroll> createState() => _GlazeSideScrollState();
}

class _GlazeSideScrollState extends State<GlazeSideScroll> {
  Drag? _pan;

  /// The position to scroll, or null while there is nothing to scroll to.
  ScrollPosition? get _scrollable {
    final positions = widget.controller.positions;
    if (positions.isEmpty) {
      return null;
    }
    final position = positions.last;
    return position.hasContentDimensions &&
            position.physics.shouldAcceptUserOffset(position)
        ? position
        : null;
  }

  double _sidewaysDelta(PointerScrollEvent event) {
    final delta = event.scrollDelta;
    // As in a `Scrollable`, only the wheel of a mouse changes its axis.
    final turned =
        event.kind == PointerDeviceKind.mouse &&
        HardwareKeyboard.instance.logicalKeysPressed.any(
          ScrollConfiguration.of(context).pointerAxisModifiers.contains,
        );
    return turned && delta.dy != 0 ? delta.dy : delta.dx;
  }

  void _handleSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) {
      return;
    }
    final delta = _sidewaysDelta(event);
    final position = _scrollable;
    if (delta == 0 || position == null || !_moves(position, delta)) {
      return;
    }
    if (delta == event.scrollDelta.dx && event.scrollDelta.dy != 0) {
      // Diagonal: the view takes the event for its own axis.
      position.pointerScroll(delta);
    } else {
      GestureBinding.instance.pointerSignalResolver.register(event, (event) {
        position.pointerScroll(delta);
        (event as PointerScrollEvent).respond(allowPlatformDefault: false);
      });
    }
  }

  static bool _moves(ScrollPosition position, double delta) => delta < 0
      ? position.pixels > position.minScrollExtent
      : position.pixels < position.maxScrollExtent;

  void _startPan(DragStartDetails details) {
    _pan = _scrollable?.drag(details, () => _pan = null);
  }

  @override
  void dispose() {
    _pan?.cancel();
    _pan = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    // A mouse selects text.
    final devices = {...behavior.dragDevices}..remove(PointerDeviceKind.mouse);
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    return Column(
      children: [
        Expanded(
          child: Listener(
            onPointerSignal: _handleSignal,
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                widget.child,
                // Over the view, to be asked before the gestures of selection.
                Positioned.fill(
                  child: RawGestureDetector(
                    behavior: HitTestBehavior.translucent,
                    excludeFromSemantics: true,
                    gestures: {
                      _SidewaysDragRecognizer:
                          GestureRecognizerFactoryWithHandlers<
                            _SidewaysDragRecognizer
                          >(
                            () => _SidewaysDragRecognizer(
                              () => _scrollable != null,
                            ),
                            (recognizer) => recognizer
                              ..onStart = _startPan
                              ..onUpdate = ((details) => _pan?.update(details))
                              ..onEnd = ((details) => _pan?.end(details))
                              ..onCancel = (() => _pan?.cancel())
                              ..velocityTrackerBuilder = behavior
                                  .velocityTrackerBuilder(context)
                              ..gestureSettings = settings
                              ..supportedDevices = devices,
                          ),
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(left: widget.stripLeft),
          child: RawScrollbar(
            controller: widget.controller,
            thumbVisibility: false,
            thickness: 6,
            radius: const Radius.circular(3),
            thumbColor: widget.thumbColor,
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (_) {
                widget.onMetricsChanged();
                return false;
              },
              child: SingleChildScrollView(
                controller: widget.controller,
                scrollDirection: Axis.horizontal,
                child: SizedBox(width: widget.contentWidth, height: 10),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A horizontal drag that is not claimed while there is nothing to scroll, so
/// that a `PageView` around the code gets it.
final class _SidewaysDragRecognizer extends HorizontalDragGestureRecognizer {
  _SidewaysDragRecognizer(this._canScroll);

  final ValueGetter<bool> _canScroll;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      _canScroll() && super.isPointerAllowed(event);

  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) =>
      _canScroll() && super.isPointerPanZoomAllowed(event);
}
