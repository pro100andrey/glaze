import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_material/glaze_material.dart';
import 'package:material_ui/material_ui.dart';

const _code = 'hello world\nsecond line';

ThemeData _with(GlazeThemeData data, {Brightness? brightness}) => ThemeData(
  brightness: brightness,
  extensions: [GlazeThemeExtension(data)],
);

void main() {
  late GlazeThemeData seen;
  final probe = Builder(
    builder: (context) {
      seen = GlazeTheme.of(context);
      return const SizedBox.shrink();
    },
  );

  Widget bridged(Widget home, {ThemeData? theme}) => MaterialApp(
    theme: theme,
    builder: (context, child) => GlazeMaterial(child: child!),
    home: Material(child: home),
  );

  group('GlazeThemeExtension', () {
    test('copies, compares and blends', () {
      const dark = GlazeThemeExtension(GlazeThemes.dark);
      const light = GlazeThemeExtension(GlazeThemes.light);
      expect(dark.copyWith(), dark);
      expect(dark.copyWith(data: GlazeThemes.light), light);
      expect(dark.copyWith().hashCode, dark.hashCode);
      expect(dark, isNot(light));
      expect(dark.lerp(null, 0.5), dark);
      expect(
        dark.lerp(light, 0.5).data,
        GlazeThemeData.lerp(GlazeThemes.dark, GlazeThemes.light, 0.5),
      );
    });

    testWidgets('an animated theme passes through blended colors', (
      tester,
    ) async {
      final light = _with(GlazeThemes.light);
      final dark = _with(GlazeThemes.dark);
      await tester.pumpWidget(bridged(probe, theme: light));
      expect(seen, GlazeThemes.light);
      await tester.pumpWidget(bridged(probe, theme: dark));
      await tester.pump(kThemeAnimationDuration ~/ 2);
      expect(seen.backgroundColor, isNot(GlazeThemes.light.backgroundColor));
      expect(seen.backgroundColor, isNot(GlazeThemes.dark.backgroundColor));
      await tester.pumpAndSettle();
      expect(seen, GlazeThemes.dark);
    });
  });

  group('the theme of GlazeMaterial', () {
    testWidgets('is that of the extension', (tester) async {
      await tester.pumpWidget(
        bridged(probe, theme: _with(GlazeThemes.vsCodeDark)),
      );
      expect(seen, GlazeThemes.vsCodeDark);
    });

    testWidgets('follows the brightness of the app, not of the platform', (
      tester,
    ) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(
        tester.platformDispatcher.clearPlatformBrightnessTestValue,
      );
      await tester.pumpWidget(bridged(probe, theme: ThemeData.dark()));
      expect(seen, GlazeThemes.dark);
    });

    testWidgets('is that of a GlazeTheme above', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: _with(GlazeThemes.vsCodeDark),
          home: GlazeTheme(
            data: GlazeThemes.sepia,
            child: GlazeMaterial(
              child: Theme(
                data: _with(GlazeThemes.githubLight),
                child: GlazeMaterial(child: probe),
              ),
            ),
          ),
        ),
      );
      expect(seen, GlazeThemes.sepia);
    });

    testWidgets('is that of a Theme between two of them', (tester) async {
      Widget nested(GlazeThemeData inner) => bridged(
        Theme(
          data: _with(inner),
          child: GlazeMaterial(child: probe),
        ),
        theme: _with(GlazeThemes.vsCodeDark),
      );
      await tester.pumpWidget(nested(GlazeThemes.githubLight));
      expect(seen, GlazeThemes.githubLight);
      await tester.pumpWidget(nested(GlazeThemes.sepia));
      expect(seen, GlazeThemes.sepia);
    });

    testWidgets('is that of a GlazeTheme between two of them', (tester) async {
      await tester.pumpWidget(
        bridged(
          GlazeTheme(
            data: GlazeThemes.sepia,
            child: GlazeMaterial(child: probe),
          ),
          theme: _with(GlazeThemes.vsCodeDark),
        ),
      );
      expect(seen, GlazeThemes.sepia);
    });

    testWidgets('reaches a dialog, which may have a Theme of its own', (
      tester,
    ) async {
      late BuildContext page;
      final opener = Builder(
        builder: (context) {
          page = context;
          return const SizedBox.shrink();
        },
      );
      Future<void> open(Widget home, Widget content) async {
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: _with(GlazeThemes.vsCodeDark),
            home: home,
          ),
        );
        showDialog<void>(context: page, builder: (_) => content);
        await tester.pumpAndSettle();
      }

      final themed = Theme(
        data: _with(GlazeThemes.githubLight),
        child: GlazeMaterial(child: probe),
      );
      final bridge = GlazeMaterial(child: opener);
      await open(bridge, probe);
      expect(seen, GlazeThemes.vsCodeDark);
      await open(bridge, themed);
      expect(seen, GlazeThemes.githubLight);
      await open(
        GlazeMaterial(
          child: GlazeTheme(data: GlazeThemes.sepia, child: opener),
        ),
        themed,
      );
      expect(seen, GlazeThemes.sepia);
      // The theme of the app has the data of the bridge, and a scope of the
      // app is between them.
      await open(
        GlazeMaterial(
          child: GlazeTheme(
            data: GlazeThemes.vsCodeDark,
            child: GlazeSelectionScope(
              builder: GlazeSelectionScope.plainRegion,
              child: opener,
            ),
          ),
        ),
        themed,
      );
      expect(seen, GlazeThemes.vsCodeDark);
    });

    testWidgets('is that of the platform without a Theme', (tester) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(platformBrightness: Brightness.dark),
          child: GlazeMaterial(child: probe),
        ),
      );
      expect(seen, GlazeThemes.dark);
    });
  });

  group('a GlazeCodeView below GlazeMaterial', () {
    testWidgets(
      'has the menu and the handles of Material',
      (tester) async {
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
            }
            return null;
          },
        );
        await tester.pumpWidget(
          bridged(
            const GlazeCodeView(code: _code),
            theme: _with(GlazeThemes.sepia),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SelectionArea), findsOneWidget);
        await tester.longPressAt(
          tester.getTopLeft(find.byType(RichText).first) + const Offset(10, 8),
        );
        await tester.pumpAndSettle();
        // One leader for the toolbar and one for each handle.
        expect(tester.layers.whereType<LeaderLayer>(), hasLength(3));
        await tester.tap(find.text('Copy'));
        await tester.pumpAndSettle();
        expect(copied, 'hello');
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );

    testWidgets('selects in the scope that the app set, above or below', (
      tester,
    ) async {
      Widget own(Widget child) => GlazeSelectionScope(
        builder: (context, child) =>
            KeyedSubtree(key: const ValueKey('own'), child: child),
        child: child,
      );
      Widget nested(Widget child) => Theme(
        data: _with(GlazeThemes.sepia),
        child: GlazeMaterial(child: child),
      );
      const view = GlazeCodeView(code: _code);
      for (final home in [own(nested(view)), nested(own(view))]) {
        await tester.pumpWidget(bridged(home));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('own')), findsOneWidget);
        expect(find.byType(SelectionArea), findsNothing);
      }
      await tester.pumpWidget(bridged(nested(view)));
      await tester.pumpAndSettle();
      expect(find.byType(SelectionArea), findsOneWidget);
    });

    testWidgets('shows its code without an Overlay or localizations', (
      tester,
    ) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: GlazeMaterial(child: GlazeCodeView(code: _code)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SelectableRegion), findsNothing);
      expect(find.byType(RichText), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a GlazeCodeField follows the ThemeData without GlazeMaterial', (
    tester,
  ) async {
    Widget field(ThemeData theme) => MaterialApp(
      theme: theme,
      home: const Material(
        child: GlazeCodeField(initialText: 'final a = 1;', path: 'a.dart'),
      ),
    );
    void expectTheme(GlazeThemeData data) {
      final editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      expect(editable.widget.style.color, data.textStyle.color);
      final colors = <Color?>{};
      editable.renderEditable.text!.visitChildren((span) {
        colors.add(span.style?.color);
        return true;
      });
      expect(colors, contains(data.tokens.keyword!.color));
    }

    await tester.pumpWidget(field(_with(GlazeThemes.vsCodeDark)));
    await tester.pumpAndSettle();
    expectTheme(GlazeThemes.vsCodeDark);
    await tester.pumpWidget(field(_with(GlazeThemes.sepia)));
    await tester.pumpAndSettle();
    expectTheme(GlazeThemes.sepia);
  });

  testWidgets('a GlazeCodeField has the colors of the views beside it', (
    tester,
  ) async {
    Widget page({required bool own}) {
      const field = GlazeCodeField(initialText: 'final a = 1;');
      final beside = Column(
        children: [
          probe,
          const Expanded(child: field),
        ],
      );
      return bridged(
        Theme(
          data: _with(GlazeThemes.githubLight),
          child: own ? GlazeMaterial(child: beside) : beside,
        ),
        theme: _with(GlazeThemes.vsCodeDark),
      );
    }

    for (final (own, expected) in [
      (false, GlazeThemes.vsCodeDark),
      (true, GlazeThemes.githubLight),
    ]) {
      await tester.pumpWidget(page(own: own));
      await tester.pumpAndSettle();
      expect(seen, expected);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).style.color,
        expected.textStyle.color,
      );
    }
  });
}
