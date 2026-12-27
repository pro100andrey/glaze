// The text field of the framework, not that of material_ui: the shell has to
// work with any.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

/// Long enough for the history of a field to take a value.
const _pause = Duration(milliseconds: 600);

Widget _field(BuildContext context, GlazeTextFieldSettings settings) =>
    TextSelectionTheme(
      data: TextSelectionThemeData(
        selectionColor: settings.selectionColor,
        selectionHandleColor: settings.cursorColor,
      ),
      child: TextField(
        controller: settings.controller,
        focusNode: settings.focusNode,
        scrollController: settings.scrollController,
        undoController: settings.undoController,
        decoration: null,
        style: settings.style,
        strutStyle: settings.strutStyle,
        cursorColor: settings.cursorColor,
        textDirection: TextDirection.ltr,
        keyboardType: TextInputType.multiline,
        textInputAction: TextInputAction.newline,
        autocorrect: false,
        enableSuggestions: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
        spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
        autofillHints: null,
        readOnly: settings.readOnly,
        enabled: settings.enabled,
        autofocus: settings.autofocus,
        minLines: settings.minLines,
        maxLines: settings.maxLines,
        expands: settings.expands,
        onChanged: settings.onChanged,
        inputFormatters: settings.inputFormatters,
      ),
    );

Widget _app(Widget field) => MaterialApp(
  home: Scaffold(body: SizedBox(width: 500, height: 200, child: field)),
);

void main() {
  EditableTextState editable(WidgetTester tester) =>
      tester.state<EditableTextState>(find.byType(EditableText));

  Future<void> type(WidgetTester tester, String typed) async {
    final value = editable(tester).widget.controller.value;
    final s = value.selection;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: value.text.replaceRange(s.start, s.end, typed),
        selection: TextSelection.collapsed(offset: s.start + typed.length),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'the text field of another library completes, indents and comments',
    (tester) async {
      final changes = <String>[];
      await tester.pumpWidget(
        _app(
          GlazeCodeFieldShell(
            fieldBuilder: _field,
            language: dartLanguage,
            autofocus: true,
            onChanged: changes.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      String text() => editable(tester).widget.controller.text;

      await type(tester, '(');
      expect(text(), '()');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      expect(text(), '( )');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.slash);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(text(), '// ( )');
      expect(changes, ['()', '( )', '// ( )']);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('a switch of softWrap keeps text, caret, and history', (
    tester,
  ) async {
    final history = UndoHistoryController();
    addTearDown(history.dispose);
    Widget shell({required bool wrap}) => _app(
      GlazeCodeFieldShell(
        fieldBuilder: _field,
        initialText: 'ab',
        language: dartLanguage,
        undoController: history,
        autofocus: true,
        softWrap: wrap,
      ),
    );
    await tester.pumpWidget(shell(wrap: true));
    await tester.pumpAndSettle();
    await tester.showKeyboard(find.byType(EditableText));
    editable(tester)
        .widget
        .controller
        .selection = const TextSelection.collapsed(
      offset: 1,
    );
    await tester.pump(_pause);
    await type(tester, 'x');
    await tester.pump(_pause);
    final before = editable(tester);

    await tester.pumpWidget(shell(wrap: false));
    await tester.pumpAndSettle();
    expect(editable(tester), same(before));
    final controller = editable(tester).widget.controller;
    expect(controller.text, 'axb');
    expect(controller.selection, const TextSelection.collapsed(offset: 2));
    expect(history.value.canUndo, isTrue);
    history.undo();
    await tester.pumpAndSettle();
    expect(controller.text, 'ab');
  });

  testWidgets('the scrollbars are plain ones, or those of the builder', (
    tester,
  ) async {
    final axes = <Axis>{};
    Widget shell(GlazeScrollbarBuilder? builder) => _app(
      GlazeCodeFieldShell(
        fieldBuilder: _field,
        scrollbarBuilder: builder,
        initialText: 'final a = "${'long ' * 60}";\n' * 60,
        language: dartLanguage,
        softWrap: false,
      ),
    );
    await tester.pumpWidget(shell(null));
    await tester.pumpAndSettle();
    expect(find.byType(RawScrollbar), findsNWidgets(2));

    await tester.pumpWidget(
      shell(
        (context, child, {required controller, required predicate}) =>
            NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (predicate(notification)) {
                  axes.add(notification.metrics.axis);
                  expect(controller.position.axis, notification.metrics.axis);
                }
                return false;
              },
              child: child,
            ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(RawScrollbar), findsNothing);
    for (final axis in Axis.values) {
      final scroll = tester
          .stateList<ScrollableState>(find.byType(Scrollable))
          .firstWhere((state) => state.position.axis == axis);
      scroll.position.jumpTo(40);
      await tester.pumpAndSettle();
      expect(axes, contains(axis));
    }
  });

  testWidgets('every builder sees the theme and the direction of the code', (
    tester,
  ) async {
    final seen = <String, (GlazeThemeData, TextDirection)>{};
    void see(String what, BuildContext context) =>
        seen[what] = (GlazeTheme.of(context), Directionality.of(context));
    await tester.pumpWidget(
      _app(
        Directionality(
          textDirection: TextDirection.rtl,
          child: GlazeCodeFieldShell(
            theme: GlazeThemes.sepia,
            softWrap: false,
            fieldBuilder: (context, settings) {
              see('field', context);
              return _field(context, settings);
            },
            scrollbarBuilder:
                (context, child, {required controller, required predicate}) {
                  see('${controller.hashCode}', context);
                  return child;
                },
          ),
        ),
      ),
    );
    expect(seen, hasLength(3));
    expect(seen.values.toSet(), {(GlazeThemes.sepia, TextDirection.ltr)});
  });

  testWidgets('themeOf gives the theme where nothing nearer does', (
    tester,
  ) async {
    late GlazeThemeData inside;
    Widget shell({GlazeThemeData? own, GlazeEditingController? controller}) =>
        _app(
          GlazeCodeFieldShell(
            fieldBuilder: (context, settings) {
              inside = GlazeTheme.of(context);
              return _field(context, settings);
            },
            themeOf: (_) => GlazeThemes.sepia,
            theme: own,
            controller: controller,
          ),
        );
    await tester.pumpWidget(shell());
    expect(inside, GlazeThemes.sepia);
    expect(
      editable(tester).widget.style.color,
      GlazeThemes.sepia.textStyle.color,
    );
    final controller = GlazeEditingController(theme: GlazeThemes.oneDark);
    addTearDown(controller.dispose);
    await tester.pumpWidget(shell(controller: controller));
    expect(inside, GlazeThemes.oneDark);
    await tester.pumpWidget(
      shell(controller: controller, own: GlazeThemes.vsCodeLight),
    );
    await tester.pumpAndSettle();
    expect(inside, GlazeThemes.vsCodeLight);
  });
}
