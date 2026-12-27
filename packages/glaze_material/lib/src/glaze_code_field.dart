/// A code editor over `TextField`: [GlazeCodeField].
library;

import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'glaze_material.dart';

/// A field to edit code in: a [TextField] with a [GlazeEditingController], the
/// [GlazeTypingFormatter], the line commands, the mark of matching brackets,
/// line numbers and the current line.
///
/// Like a [TextField], it needs a [Material], [MaterialLocalizations] and an
/// [Overlay] above it, and a bounded width. It is as high as its text, up to
/// the height it is given, and scrolls above that. In a vertical scroll view it
/// grows with its text.
///
/// Without a [theme] and one of its [controller] it has the colors of the
/// nearest [GlazeMaterial] or [GlazeTheme], as the other code widgets. Without
/// any of them it takes those of the ambient [ThemeData] by itself.
///
/// ## Keys
///
/// Tab indents, Shift+Tab outdents, and Ctrl+/ (Cmd+/ on macOS and iOS)
/// comments lines out and back. To move the focus on with the keyboard, press
/// Escape and then Tab or Shift+Tab. A read-only field takes no key that would
/// change the text, so Tab moves the focus. See [shortcuts] to replace these
/// keys; an `Actions` widget above the field replaces what they do.
///
/// ## Long texts
///
/// A text of more than [coloredLinesLimit] lines is colored where it can be
/// seen, and [coloredLinesMargin] lines around that. The field sets
/// [GlazeEditingController.coloredLines] and
/// [GlazeEditingController.matchBrackets] of its controller. Fields that share
/// a controller color the lines from the first that one of them shows to the
/// last.
final class GlazeCodeField extends GlazeCodeFieldShell {
  /// Creates a code field.
  const GlazeCodeField({
    super.controller,
    super.initialText,
    super.focusNode,
    super.scrollController,
    super.undoController,
    super.language,
    super.path,
    super.fence,
    super.registry,
    super.theme,
    super.readOnly,
    super.enabled,
    super.autofocus,
    super.showLineNumbers,
    super.highlightActiveLine,
    super.matchBrackets,
    super.indent,
    super.softWrap,
    super.minLines,
    super.maxLines,
    super.expands,
    super.padding,
    super.onChanged,
    super.inputFormatters,
    super.shortcuts,
    super.semanticLabel,
    super.coloredLinesLimit,
    super.coloredLinesMargin,
    super.key,
  }) : super(
         fieldBuilder: _buildField,
         scrollbarBuilder: _buildScrollbar,
         themeOf: _themeOf,
       );

  /// The keys of the commands on the current platform:
  /// [GlazeCodeFieldShell.defaultShortcuts].
  static Map<ShortcutActivator, Intent> get defaultShortcuts =>
      GlazeCodeFieldShell.defaultShortcuts;

  static GlazeThemeData _themeOf(BuildContext context) =>
      GlazeTheme.maybeOf(context) ?? GlazeMaterial.themeOf(context);

  static Widget _buildField(
    BuildContext context,
    GlazeTextFieldSettings settings,
  ) => TextSelectionTheme(
    data: TextSelectionThemeData(
      cursorColor: settings.cursorColor,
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

  static Widget _buildScrollbar(
    BuildContext context,
    Widget child, {
    required ScrollController controller,
    required ScrollNotificationPredicate predicate,
  }) => Scrollbar(
    controller: controller,
    notificationPredicate: predicate,
    child: child,
  );
}
