/// A code editor around the text field of any library: [GlazeCodeFieldShell].
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../controller/glaze_editing_controller.dart';
import '../editing/line_commands.dart';
import '../editing/typing_formatter.dart';
import '../internal/code_extent.dart';
import '../internal/field_sharing.dart';
import '../internal/text_metrics_cache.dart';
import '../rendering/glaze_code_field_frame.dart';
import '../theme/glaze_theme.dart';
import '../theme/glaze_theme_data.dart';
import 'glaze_text_field_settings.dart';

/// A field to edit code in, but for the text field itself, which
/// [fieldBuilder] makes: a [GlazeEditingController], the
/// [GlazeTypingFormatter], the line commands, the mark of matching brackets,
/// line numbers and the current line.
///
/// `GlazeCodeField` of `glaze_material` is one with the `TextField` of
/// `material_ui`. With that of `package:flutter/material.dart` it is:
///
/// ```dart
/// GlazeCodeFieldShell(
///   initialText: code,
///   language: dartLanguage,
///   fieldBuilder: (context, settings) => TextSelectionTheme(
///     data: TextSelectionThemeData(
///       selectionColor: settings.selectionColor,
///       selectionHandleColor: settings.cursorColor,
///     ),
///     child: TextField(
///       controller: settings.controller,
///       focusNode: settings.focusNode,
///       scrollController: settings.scrollController,
///       undoController: settings.undoController,
///       decoration: null,
///       style: settings.style,
///       strutStyle: settings.strutStyle,
///       cursorColor: settings.cursorColor,
///       textDirection: TextDirection.ltr,
///       keyboardType: TextInputType.multiline,
///       textInputAction: TextInputAction.newline,
///       autocorrect: false,
///       enableSuggestions: false,
///       smartDashesType: SmartDashesType.disabled,
///       smartQuotesType: SmartQuotesType.disabled,
///       spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
///       autofillHints: null,
///       readOnly: settings.readOnly,
///       enabled: settings.enabled,
///       autofocus: settings.autofocus,
///       minLines: settings.minLines,
///       maxLines: settings.maxLines,
///       expands: settings.expands,
///       onChanged: settings.onChanged,
///       inputFormatters: settings.inputFormatters,
///     ),
///   ),
/// )
/// ```
///
/// It needs a bounded width, and what the text field needs above it. It is as
/// high as its text, up to the height it is given, and scrolls above that. In
/// a vertical scroll view it grows with its text.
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
class GlazeCodeFieldShell extends StatefulWidget {
  /// Creates a code field around the text field of [fieldBuilder].
  const GlazeCodeFieldShell({
    required this.fieldBuilder,
    this.scrollbarBuilder,
    this.themeOf = GlazeTheme.of,
    this.controller,
    this.initialText,
    this.focusNode,
    this.scrollController,
    this.undoController,
    this.language,
    this.path,
    this.fence,
    this.registry,
    this.theme,
    this.readOnly = false,
    this.enabled = true,
    this.autofocus = false,
    this.showLineNumbers = true,
    this.highlightActiveLine = true,
    this.matchBrackets = true,
    this.indent = '  ',
    this.softWrap = true,
    this.minLines,
    this.maxLines,
    this.expands = false,
    this.padding = const EdgeInsets.all(8),
    this.onChanged,
    this.inputFormatters,
    this.shortcuts,
    this.semanticLabel,
    this.coloredLinesLimit = 1000,
    this.coloredLinesMargin = 100,
    super.key,
  }) : assert(
         controller == null || initialText == null,
         'Give the text to the controller, not as initialText.',
       ),
       assert(
         controller == null || registry == null,
         'Give the registry to the controller.',
       ),
       assert(indent != '', 'indent must not be empty.'),
       assert(
         maxLines == null || maxLines > 1,
         'For one line, use a text field with a GlazeEditingController.',
       ),
       assert(minLines == null || minLines > 0, 'minLines must be positive.'),
       assert(
         minLines == null || maxLines == null || maxLines >= minLines,
         'minLines must not be greater than maxLines.',
       ),
       assert(
         !expands || (minLines == null && maxLines == null),
         'A field that expands takes no minLines or maxLines.',
       ),
       assert(
         coloredLinesLimit >= 0,
         'coloredLinesLimit must not be negative.',
       ),
       assert(coloredLinesMargin > 0, 'coloredLinesMargin must be positive.');

  /// Builds the text field, with a context in which [GlazeTheme.of] is the
  /// theme of the code field.
  final GlazeTextFieldBuilder fieldBuilder;

  /// Builds the two scrollbars, with such a context, too. Without one they are
  /// plain [RawScrollbar]s.
  final GlazeScrollbarBuilder? scrollbarBuilder;

  /// Finds the theme of a field that has none, nor has its controller.
  final GlazeThemeData Function(BuildContext context) themeOf;

  /// Holds the text. Without one the field makes its own, with [initialText].
  final GlazeEditingController? controller;

  /// The text the field starts with when it has no [controller].
  final String? initialText;

  /// Focus of the field.
  final FocusNode? focusNode;

  /// Scrolls the text up and down.
  final ScrollController? scrollController;

  /// Undoes and redoes.
  final UndoHistoryController? undoController;

  /// The language of the text. Given with a [controller], it replaces that of
  /// the controller, as [path] and [fence] do.
  final Language? language;

  /// File path used for language detection.
  final String? path;

  /// Markdown fence info string used for language detection.
  final String? fence;

  /// Custom language registry. With a [controller], the controller has it.
  final LanguageRegistry? registry;

  /// Theme of the field, over that of the controller and [themeOf].
  final GlazeThemeData? theme;

  /// Whether the text can be selected and copied only.
  final bool readOnly;

  /// Whether the field can be focused and used at all.
  final bool enabled;

  /// Whether the field takes the focus when it appears.
  final bool autofocus;

  /// Whether each line has its number beside its first row.
  final bool showLineNumbers;

  /// Whether the line of the caret is filled while the field has the focus.
  final bool highlightActiveLine;

  /// Whether the bracket at the caret and its match are marked while the field
  /// has the focus.
  final bool matchBrackets;

  /// One level of indentation: spaces or a tab.
  final String indent;

  /// Whether long lines wrap. Without it they scroll sideways.
  final bool softWrap;

  /// Least height in rows.
  final int? minLines;

  /// Most height in rows, above which the text scrolls.
  final int? maxLines;

  /// Whether the field fills the height it is given.
  final bool expands;

  /// Space around the text.
  final EdgeInsets padding;

  /// Called when the user changes the text.
  final ValueChanged<String>? onChanged;

  /// Formatters that see each change before the typing formatter does: what
  /// they make of a key is what gets completed and indented. A formatter that
  /// limits the length does not see what the editor adds.
  final List<TextInputFormatter>? inputFormatters;

  /// The keys of the commands, in place of [defaultShortcuts].
  ///
  /// The intents are [GlazeIndentIntent], [GlazeOutdentIntent] and
  /// [GlazeToggleCommentIntent]. A key left out does what it does around the
  /// field: without Tab here, Tab moves the focus.
  final Map<ShortcutActivator, Intent>? shortcuts;

  /// Label of the field for assistive technology.
  final String? semanticLabel;

  /// How many lines a text has at most to be colored whole.
  final int coloredLinesLimit;

  /// How many lines around the visible ones of a longer text are colored.
  final int coloredLinesMargin;

  /// The keys of the commands on the current platform.
  ///
  /// Ctrl+/ is Cmd+/ on macOS and iOS. It is matched as the slash key and the
  /// divide key of the numeric keypad, and as the character `/` for layouts
  /// that type it with Shift. The last works where the platform reports the
  /// character while Ctrl or Cmd is held. AltGr is never taken for Ctrl.
  static Map<ShortcutActivator, Intent> get defaultShortcuts {
    final apple =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.iOS;
    const comment = GlazeToggleCommentIntent();
    return {
      const SingleActivator(LogicalKeyboardKey.tab): const GlazeIndentIntent(),
      const SingleActivator(LogicalKeyboardKey.tab, shift: true):
          const GlazeOutdentIntent(),
      SingleActivator(
        LogicalKeyboardKey.slash,
        control: !apple,
        meta: apple,
      ): comment,
      SingleActivator(
        LogicalKeyboardKey.numpadDivide,
        control: !apple,
        meta: apple,
      ): comment,
      CharacterActivator('/', control: !apple, meta: apple): comment,
    };
  }

  @override
  State<GlazeCodeFieldShell> createState() => _GlazeCodeFieldShellState();
}

class _GlazeCodeFieldShellState extends State<GlazeCodeFieldShell> {
  GlazeEditingController? _ownedController;
  FocusNode? _ownedFocus;
  ScrollController? _ownedScroll;
  final _horizontal = ScrollController();

  late GlazeEditingController _controller;
  late FocusNode _focus;
  final _client = GlazeFieldClient();

  // Whether the next Tab leaves the field.
  var _tabReleased = false;
  TextEditingValue _value = TextEditingValue.empty;
  GlazeThemeData? _controllerTheme;
  var _inCommand = false;

  // Keeps the state of the text field, its undo history with it, where a
  // switched parameter puts it somewhere else in the tree.
  final GlobalKey _field = GlobalKey();

  // The sideways scroll that a finger drags.
  Drag? _pan;

  // The widest line, followed while long lines do not wrap.
  final _extent = CodeExtent();
  final _metrics = GlazeTextMetricsCache();
  EditableSourceDocument? _measured;
  var _extentStale = true;
  var _style = const TextStyle();
  TextScaler _scaler = TextScaler.noScaling;
  var _widthScale = 1.0;
  var _contentWidth = 0.0;
  var _widthScheduled = false;

  GlazeEditingController get _effectiveController =>
      widget.controller ?? _ownedController!;

  ScrollController get _scroll =>
      widget.scrollController ?? (_ownedScroll ??= ScrollController());

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownedController = _newController(widget.initialText);
    }
    _focus = widget.focusNode ?? (_ownedFocus = FocusNode());
    _focus.addListener(_handleFocus);
    _attach(_effectiveController);
  }

  GlazeEditingController _newController(String? text) => GlazeEditingController(
    text: text,
    language: widget.language,
    path: widget.path,
    fence: widget.fence,
    registry: widget.registry,
  );

  void _attach(GlazeEditingController controller) {
    _controller = controller;
    _client
      ..theme = widget.theme
      ..matchBrackets = widget.matchBrackets && _focus.hasFocus
      ..limit = widget.coloredLinesLimit
      ..margin = widget.coloredLinesMargin;
    GlazeFieldSharing.attach(controller, _client);
    if (widget.controller != null) {
      _applyLanguage();
    }
    controller.addListener(_handleChange);
    _value = controller.value;
    _controllerTheme = controller.theme;
    _extentStale = true;
  }

  void _detach() {
    _controller.removeListener(_handleChange);
    _follow(null);
    GlazeFieldSharing.detach(_controller, _client);
  }

  void _applyLanguage() {
    if (widget.language != null ||
        widget.path != null ||
        widget.fence != null) {
      _controller.setLanguage(
        language: widget.language,
        path: widget.path,
        fence: widget.fence,
      );
    }
  }

  @override
  void didUpdateWidget(GlazeCodeFieldShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.focusNode, widget.focusNode)) {
      _focus.removeListener(_handleFocus);
      _disposeLater(_ownedFocus);
      _ownedFocus = null;
      _focus = widget.focusNode ?? (_ownedFocus = FocusNode());
      _focus.addListener(_handleFocus);
      _tabReleased = false;
    }
    if (!identical(oldWidget.scrollController, widget.scrollController) &&
        widget.scrollController != null) {
      _disposeLater(_ownedScroll);
      _ownedScroll = null;
    }
    final replaced =
        !identical(oldWidget.controller, widget.controller) ||
        widget.controller == null &&
            !identical(oldWidget.registry, widget.registry);
    if (replaced) {
      _detach();
      final old = _ownedController;
      _ownedController = null;
      if (widget.controller == null) {
        // Goes on with the text of the one before.
        _ownedController = _newController(_controller.text)
          ..selection = _controller.selection;
      }
      _disposeLater(old);
      _widthScale = 1;
      _attach(_effectiveController);
      return;
    }
    final changedLanguage =
        !identical(oldWidget.language, widget.language) ||
        oldWidget.path != widget.path ||
        oldWidget.fence != widget.fence;
    if (changedLanguage) {
      if (widget.controller == null) {
        _controller.setLanguage(
          language: widget.language,
          path: widget.path,
          fence: widget.fence,
        );
      } else {
        _applyLanguage();
      }
    }
    _client
      ..theme = widget.theme
      ..matchBrackets = widget.matchBrackets && _focus.hasFocus
      ..limit = widget.coloredLinesLimit
      ..margin = widget.coloredLinesMargin;
    GlazeFieldSharing.update(_controller, _client);
    if (oldWidget.softWrap != widget.softWrap) {
      _extentStale = true;
    }
  }

  /// Disposes [notifier] once nothing listens to it, after this build.
  void _disposeLater(ChangeNotifier? notifier) {
    if (notifier != null) {
      SchedulerBinding.instance
        ..addPostFrameCallback((_) => notifier.dispose())
        ..ensureVisualUpdate();
    }
  }

  @override
  void dispose() {
    _detach();
    _focus.removeListener(_handleFocus);
    _ownedController?.dispose();
    _ownedFocus?.dispose();
    _ownedScroll?.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  void _handleFocus() {
    _tabReleased = false;
    _client.matchBrackets = widget.matchBrackets && _focus.hasFocus;
    GlazeFieldSharing.update(_controller, _client);
    if (mounted) {
      setState(() {});
    }
  }

  /// The controller has a new value, or new colors.
  void _handleChange() {
    if (_controller.value != _value) {
      _value = _controller.value;
      _tabReleased = false;
    }
    GlazeFieldSharing.follow(_controller, _client);
    if (_controller.theme != _controllerTheme ||
        !widget.softWrap && _measure() != _contentWidth) {
      _controllerTheme = _controller.theme;
      _rebuild();
    }
  }

  void _rebuild() {
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase != SchedulerPhase.persistentCallbacks &&
        phase != SchedulerPhase.midFrameMicrotasks) {
      setState(() {});
    } else if (!_widthScheduled) {
      _widthScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _widthScheduled = false;
        if (mounted) {
          setState(() {});
        }
      });
    }
  }

  void _follow(EditableSourceDocument? document) {
    if (!identical(document, _measured)) {
      _measured?.removeEditListener(_handleEdit);
      _measured = document;
      document?.addEditListener(_handleEdit);
      _extentStale = true;
    }
  }

  void _handleEdit(LineEdit edit) {
    final document = _measured!;
    if (!_extentStale &&
        !_extent.replace(
          edit.start,
          edit.end,
          edit.inserted,
          lengthOf: document.lineLength,
          isAscii: document.isAsciiLine,
          textOf: document.readLine,
        )) {
      _extentStale = true;
    }
  }

  /// Width that no line wraps in, as far as can be told before layout.
  double _measure() {
    final document = _controller.document;
    _follow(document);
    if (_extentStale) {
      _extentStale = false;
      _extent.rescan(
        document.lineCount,
        lengthOf: document.lineLength,
        isAscii: document.isAsciiLine,
        textOf: document.readLine,
      );
    }
    final advance = _metrics.resolve(_style, _scaler).charAdvance;
    final width = _extent.width(
      charAdvance: advance,
      style: _style,
      scaler: _scaler,
      textOf: document.readLine,
    );
    // The caret needs room behind the last character.
    return (width * _widthScale + advance + 4).ceilToDouble();
  }

  void _handleWrappedLine(int line) {
    // Bounded, as some text wraps at any width.
    if (_widthScheduled || _widthScale > 8) {
      return;
    }
    final text = _controller.document.readLine(line);
    if (_hasOwnBreak(text)) {
      return;
    }
    final needed = measureCodeWidth(text, _style, _scaler) + 8;
    final grown = needed / _contentWidth;
    _widthScale *= grown > 1.25 ? grown : 1.25;
    _rebuild();
  }

  /// Whether [line] takes several rows however wide the field is.
  static bool _hasOwnBreak(String line) {
    for (var i = 0; i < line.length; i++) {
      final unit = line.codeUnitAt(i);
      if (unit >= 0x0B && unit <= 0x0D ||
          unit == 0x85 ||
          unit == 0x2028 ||
          unit == 0x2029) {
        return true;
      }
    }
    return false;
  }

  void _handleVisibleLines(int first, int last) =>
      GlazeFieldSharing.show(_controller, _client, first, last);

  bool get _canEdit =>
      widget.enabled &&
      !widget.readOnly &&
      (!_controller.value.composing.isValid ||
          _controller.value.composing.isCollapsed);

  void _run(TextEditingValue? Function(TextEditingValue value) command) {
    final value = _controller.value;
    final next = command(value);
    final editable = _focus.context
        ?.findAncestorStateOfType<EditableTextState>();
    if (next == null || next == value || editable == null) {
      return;
    }
    // As a change of the user: formatters, onChanged, and the caret in sight.
    _inCommand = true;
    try {
      editable.userUpdateTextEditingValue(next, SelectionChangedCause.keyboard);
    } finally {
      _inCommand = false;
    }
  }

  Action<T> _action<T extends Intent>(
    BuildContext context,
    bool Function() enabled,
    void Function() invoke,
  ) => Action<T>.overridable(
    context: context,
    defaultAction: _FieldAction<T>(enabled, invoke),
  );

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent) {
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.escape) {
        _tabReleased = true;
      } else if (key != LogicalKeyboardKey.tab &&
          key != LogicalKeyboardKey.shiftLeft &&
          key != LogicalKeyboardKey.shiftRight) {
        _tabReleased = false;
      }
    }
    // Escape goes on, so that it still closes a dialog.
    return KeyEventResult.ignored;
  }

  /// [field] as wide as its widest line, in a horizontal scroll view.
  Widget _sideways(Widget field, GlazeThemeData theme) => LayoutBuilder(
    builder: (context, constraints) {
      final wider = _contentWidth > constraints.maxWidth;
      return Stack(
        fit: StackFit.passthrough,
        children: [
          _scrollbar(
            theme,
            controller: _horizontal,
            predicate: defaultScrollNotificationPredicate,
            child: SingleChildScrollView(
              controller: _horizontal,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: wider ? _contentWidth : constraints.maxWidth,
                child: field,
              ),
            ),
          ),
          // The text field takes a horizontal drag of a finger for itself,
          // before the scroll view around it. A detector above the field is
          // asked first.
          if (wider)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                supportedDevices: const {PointerDeviceKind.touch},
                excludeFromSemantics: true,
                onHorizontalDragStart: _startPan,
                onHorizontalDragUpdate: (details) => _pan?.update(details),
                onHorizontalDragEnd: (details) => _pan?.end(details),
                onHorizontalDragCancel: () => _pan?.cancel(),
              ),
            ),
        ],
      );
    },
  );

  Widget _scrollbar(
    GlazeThemeData theme, {
    required ScrollController controller,
    required ScrollNotificationPredicate predicate,
    required Widget child,
  }) {
    final builder = widget.scrollbarBuilder;
    return builder != null
        ? Builder(
            builder: (context) => builder(
              context,
              child,
              controller: controller,
              predicate: predicate,
            ),
          )
        : RawScrollbar(
            controller: controller,
            notificationPredicate: predicate,
            thickness: 6,
            radius: const Radius.circular(3),
            thumbColor: theme.gutter.dividerColor,
            child: child,
          );
  }

  static bool _isVertical(ScrollNotification notification) =>
      notification.metrics.axis == Axis.vertical;

  void _startPan(DragStartDetails details) {
    if (_horizontal.hasClients) {
      _pan = _horizontal.position.drag(details, () => _pan = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme ?? _controller.theme ?? widget.themeOf(context);
    final style = theme.textStyle;
    _style = renderedCodeStyle(context, style);
    _scaler = MediaQuery.textScalerOf(context);
    final cursor = style.color ?? const Color(0xFF808080);
    final selection = theme.overlays.selectionColor;

    Widget text(Widget field) => widget.semanticLabel == null
        ? field
        : Semantics(label: widget.semanticLabel, child: field);

    final settings = GlazeTextFieldSettings(
      controller: _controller,
      focusNode: _focus,
      scrollController: _scroll,
      undoController: widget.undoController,
      style: style,
      strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
      cursorColor: cursor,
      selectionColor: selection,
      readOnly: widget.readOnly,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      expands: widget.expands,
      onChanged: widget.onChanged,
      inputFormatters: [
        ...?widget.inputFormatters,
        _TypingGate(
          GlazeTypingFormatter(_controller, indent: widget.indent),
          () => _inCommand,
        ),
      ],
    );
    // In a Builder, the field finds the theme and the direction set below.
    Widget field = Builder(
      key: _field,
      builder: (context) => widget.fieldBuilder(context, settings),
    );
    // The scrollbar of the field would be at the end of the widest line.
    field = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: field,
    );

    if (widget.softWrap) {
      field = text(field);
    } else {
      _contentWidth = _measure();
      field = _sideways(text(field), theme);
    }

    final scrolls = <Listenable>[_scroll, if (!widget.softWrap) _horizontal];
    // A scroll view around the field moves what can be seen of it.
    var outer = context.findAncestorStateOfType<ScrollableState>();
    while (outer != null) {
      scrolls.add(outer.position);
      outer = outer.context.findAncestorStateOfType<ScrollableState>();
    }

    field = _scrollbar(
      theme,
      controller: _scroll,
      predicate: _isVertical,
      child: GlazeCodeFieldFrame(
        controller: _controller,
        theme: theme,
        textScaler: _scaler,
        showLineNumbers: widget.showLineNumbers,
        showActiveLine: widget.highlightActiveLine && _focus.hasFocus,
        watchWraps: !widget.softWrap,
        scrolls: scrolls,
        onVisibleLines: _handleVisibleLines,
        onWrappedLine: _handleWrappedLine,
        child: Padding(padding: widget.padding, child: field),
      ),
    );

    // Without a decorator, nothing else makes an empty field fill its height.
    if (widget.expands) {
      field = SizedBox.expand(child: field);
    }

    field = Actions(
      actions: {
        GlazeIndentIntent: _action<GlazeIndentIntent>(
          context,
          () => _canEdit && !_tabReleased,
          () => _run(
            (value) => indentSelection(value, indent: widget.indent),
          ),
        ),
        GlazeOutdentIntent: _action<GlazeOutdentIntent>(
          context,
          () => _canEdit && !_tabReleased,
          () => _run(
            (value) => outdentSelection(value, indent: widget.indent),
          ),
        ),
        GlazeToggleCommentIntent: _action<GlazeToggleCommentIntent>(
          context,
          () {
            final editing = _controller.language.editing;
            return _canEdit &&
                (editing.lineComment != null || editing.blockComment != null);
          },
          () => _run(
            (value) => toggleComment(
              value,
              _controller.language,
              highlighter: _controller.highlighter,
            ),
          ),
        ),
      },
      child: Shortcuts(
        shortcuts: widget.shortcuts ?? GlazeCodeFieldShell.defaultShortcuts,
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          onKeyEvent: _handleKey,
          child: field,
        ),
      ),
    );

    // Code is left to right whatever the ambient direction is. The controller
    // takes its colors from the GlazeTheme above the text field.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: GlazeTheme(
        data: theme,
        child: DefaultSelectionStyle(
          cursorColor: cursor,
          selectionColor: selection,
          child: field,
        ),
      ),
    );
  }
}

final class _FieldAction<T extends Intent> extends Action<T> {
  _FieldAction(this._enabled, this._invoke);

  final bool Function() _enabled;
  final void Function() _invoke;

  @override
  bool isEnabled(T intent) => _enabled();

  @override
  Object? invoke(T intent) {
    _invoke();
    return null;
  }
}

/// The typing formatter, out of the way while a command changes the text.
final class _TypingGate extends TextInputFormatter {
  _TypingGate(this._typing, this._closed);

  final GlazeTypingFormatter _typing;
  final bool Function() _closed;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => _closed() ? newValue : _typing.formatEditUpdate(oldValue, newValue);
}
