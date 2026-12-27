import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

const _code = 'hello world\nsecond line';

void main() {
  Future<void> drag(WidgetTester tester) async {
    final origin = tester.getTopLeft(find.byType(RichText).first);
    final gesture = await tester.startGesture(
      origin + const Offset(1, 8),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveTo(origin + const Offset(60, 8));
    await tester.pump();
    await gesture.moveTo(origin + const Offset(70, 30));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a default code view selects and copies',
    (tester) async {
      final copied = mockClipboard(tester);
      await tester.pumpWidget(app(const GlazeCodeView(code: _code)));
      await tester.pumpAndSettle();
      await drag(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(copied, [_code]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'long press in the region of a scope shows its toolbar and handles',
    (tester) async {
      final selection = GlazeSelectionController(
        lineCount: 0,
        lineTextOf: (_) => '',
      );
      addTearDown(selection.dispose);
      await tester.pumpWidget(
        app(
          GlazeSelectionScope(
            builder: (context, child) => SelectionArea(child: child),
            child: GlazeCodeView(code: _code, selectionController: selection),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.longPressAt(
        tester.getTopLeft(find.byType(RichText).first) + const Offset(10, 8),
      );
      await tester.pumpAndSettle();

      expect(selection.selectedText, 'hello');
      expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
      // One leader for the toolbar and one for each handle.
      expect(tester.layers.whereType<LeaderLayer>(), hasLength(3));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'long press without a scope selects, with no toolbar and no handles',
    (tester) async {
      final selection = GlazeSelectionController(
        lineCount: 0,
        lineTextOf: (_) => '',
      );
      addTearDown(selection.dispose);
      await tester.pumpWidget(
        app(GlazeCodeView(code: _code, selectionController: selection)),
      );
      await tester.pumpAndSettle();
      await tester.longPressAt(
        tester.getTopLeft(find.byType(RichText).first) + const Offset(10, 8),
      );
      await tester.pumpAndSettle();

      expect(selection.selectedText, 'hello');
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'a view in a WidgetsApp selects with the mouse and copies',
    (tester) async {
      final copied = mockClipboard(tester);
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xFF000000),
          pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
            settings: settings,
            pageBuilder: (context, _, _) => builder(context),
          ),
          home: const GlazeCodeView(code: _code),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SelectionArea), findsNothing);
      await drag(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(copied.single, startsWith('hello world\nse'));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('a view without an Overlay shows its code', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: GlazeCodeView(code: _code),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SelectableRegion), findsNothing);
    expect(paragraph(tester, 'hello world'), isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a view follows the nearest scope and its builder', (
    tester,
  ) async {
    const view = GlazeCodeView(code: _code);
    Widget region(String name, Widget child) =>
        KeyedSubtree(key: ValueKey(name), child: child);
    Widget scoped(String name) => app(
      GlazeSelectionScope(
        builder: (context, child) => region('outer', child),
        child: GlazeSelectionScope(
          builder: (context, child) => region(name, child),
          child: view,
        ),
      ),
    );
    await tester.pumpWidget(scoped('first'));
    expect(find.byKey(const ValueKey('first')), findsOneWidget);
    await tester.pumpWidget(scoped('second'));
    expect(find.byKey(const ValueKey('first')), findsNothing);
    expect(find.byKey(const ValueKey('second')), findsOneWidget);
    expect(find.byKey(const ValueKey('outer')), findsNothing);
  });

  testWidgets('a dialog takes the scope of the widget that opened it', (
    tester,
  ) async {
    late BuildContext page;
    await tester.pumpWidget(
      app(
        GlazeSelectionScope(
          builder: (context, child) => SelectionArea(child: child),
          child: Builder(
            builder: (context) {
              page = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    showDialog<void>(
      context: page,
      builder: (_) => const Dialog(child: GlazeCodeView(code: _code)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SelectionArea), findsOneWidget);
  });

  testWidgets('swapping the selection controller moves its listeners', (
    tester,
  ) async {
    GlazeSelectionController make() => GlazeSelectionController(
      lineCount: 2,
      lineTextOf: (line) => _code.split('\n')[line],
    );
    final first = make();
    final second = make();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    Widget view(GlazeSelectionController c) =>
        app(GlazeCodeView(code: _code, selectionController: c));
    await tester.pumpWidget(view(first));
    await tester.pumpAndSettle();
    await tester.pumpWidget(view(second));
    await tester.pumpAndSettle();

    // Only the test asks whether anything still listens.
    // ignore: invalid_use_of_protected_member
    expect(first.hasListeners, isFalse);
    await drag(tester);
    expect(second.selectedText, isNotEmpty);
    expect(tester.takeException(), isNull);
  });
}
