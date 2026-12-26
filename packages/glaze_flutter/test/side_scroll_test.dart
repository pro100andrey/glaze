import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

import 'support.dart';

final String _short = List.generate(200, (i) => 'a$i').join('\n');
final String _long = List.generate(
  200,
  (i) => 'a$i ${'long ' * 40}',
).join('\n');

// A `SelectionArea` takes every sideways swipe for itself, around any text, so
// the short code, whose swipe is to reach the pages, goes without one.
Widget _view(String code) => GlazeCodeView(
  code: code,
  language: dartLanguage,
  selectable: code != _short,
);

Widget _block(String code) =>
    GlazeCodeBlock(code: code, language: dartLanguage, maxHeight: 220);

/// How far the lines are drawn to the left.
double _shift(WidgetTester tester) => tester
    .widget<GlazeHorizontalShift>(find.byType(GlazeHorizontalShift).first)
    .offset
    .value;

void main() {
  for (final (name, build) in [
    ('GlazeCodeView', _view),
    ('a virtualized GlazeCodeBlock', _block),
  ]) {
    group(name, () {
      Future<PageController> pump(WidgetTester tester, String code) async {
        final pages = PageController();
        addTearDown(pages.dispose);
        await tester.pumpWidget(
          app(
            PageView(
              controller: pages,
              children: [build(code), const SizedBox()],
            ),
          ),
        );
        await tester.pumpAndSettle();
        return pages;
      }

      testWidgets('leaves a swipe to a PageView when its lines fit', (
        tester,
      ) async {
        final pages = await pump(tester, _short);
        await tester.fling(find.byType(PageView), const Offset(-300, 0), 2000);
        await tester.pumpAndSettle();
        expect(pages.page, 1);
      });

      testWidgets('takes the swipe when its lines are longer', (tester) async {
        final pages = await pump(tester, _long);
        await tester.drag(find.byType(PageView), const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(pages.page, 0);
        expect(_shift(tester), greaterThan(50));
      });

      testWidgets('scrolls sideways by Shift and the wheel', (tester) async {
        final pages = await pump(tester, _long);
        final mouse = TestPointer(1, PointerDeviceKind.mouse)
          ..hover(tester.getCenter(find.byType(PageView)));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
        await tester.pumpAndSettle();
        expect(_shift(tester), 100);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        // Without Shift the wheel moves the lines up and not to the side.
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
        await tester.pumpAndSettle();
        expect(_shift(tester), 100);
        // A wheel with an axis of its own is not taken by the pages as well.
        await tester.sendEventToBinding(mouse.scroll(const Offset(40, 0)));
        await tester.pumpAndSettle();
        expect(_shift(tester), 140);
        expect(pages.offset, 0);
      });

      testWidgets('scrolls sideways by a trackpad', (tester) async {
        await pump(tester, _long);
        await tester.trackpadFling(
          find.byType(PageView),
          const Offset(-200, 0),
          300,
        );
        await tester.pumpAndSettle();
        expect(_shift(tester), greaterThan(100));
      });

      testWidgets('goes away in the middle of a drag', (tester) async {
        await pump(tester, _long);
        final finger = await tester.startGesture(
          tester.getCenter(find.byType(PageView)),
        );
        await finger.moveBy(const Offset(-60, 0));
        await tester.pump();
        await tester.pumpWidget(app(const SizedBox()));
        await finger.moveBy(const Offset(-60, 0));
        await finger.up();
        expect(tester.takeException(), isNull);
      });
    });
  }
}
