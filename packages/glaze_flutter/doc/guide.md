# Guide

Details beyond the [README](../README.md).

## Your own theme

`GlazeThemeData.fromPalette` makes a theme from a few colors:

```dart
import 'package:flutter/widgets.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

final custom = GlazeThemeData.fromPalette(
  brightness: Brightness.dark,
  background: const Color(0xFF101010),
  foreground: const Color(0xFFE6EDF3),
  muted: const Color(0xFF6E7681),
  border: const Color(0xFF30363D),
  accent: const Color(0xFF58A6FF),
  keyword: const Color(0xFFFF7B72),
  type: const Color(0xFFFFA657),
  function: const Color(0xFFD2A8FF),
  string: const Color(0xFFA5D6FF),
  number: const Color(0xFF79C0FF),
  comment: const Color(0xFF8B949E),
  operatorColor: const Color(0xFFFF7B72),
  property: const Color(0xFF79C0FF),
  annotation: const Color(0xFFFFA657),
  rainbowBrackets: GlazeBracketPalette.dark,
);
```

The `GlazeThemeData` constructor gives full control: `GlazeTokenStyles` has a
style for each of the 31 token kinds, and `GlazeGutterTheme`,
`GlazeOverlayTheme`, and `GlazeBlockTheme` cover line numbers, search and
selection colors, and the frame of a code block.

A widget takes its theme from the first of these that is set: its `theme`
parameter, the nearest `GlazeTheme`, and then the `light` or `dark` preset,
whichever matches the brightness of the platform. The `ThemeData` of a design
library is not among them: see the
[README](../README.md#with-material-and-without).

`GlazeThemeData.lerp` blends two themes, for an animated change.

`parseVsCodeTheme` follows `include` through `resolveInclude`, which gets a path
and returns the text of that file. It throws a `FormatException` for a theme it
cannot read:

```dart
import 'package:glaze_flutter/glaze_flutter.dart';

GlazeThemeData imported(Map<String, String> files) => parseVsCodeTheme(
  files['theme.json']!,
  resolveInclude: (path) => files[path],
);
```

## Your own TextField

The code field is made of parts that work with any `TextField`:
`GlazeTypingFormatter` completes pairs and indents new lines,
`indentSelection`, `outdentSelection`, and `toggleComment` change a
`TextEditingValue`, and `GlazeEditingController.matchBrackets` marks the bracket
at the caret and its match. Each command has an `Intent`:

```dart
import 'package:flutter/services.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

Widget editor(GlazeEditingController controller) => Shortcuts(
  shortcuts: const {
    SingleActivator(LogicalKeyboardKey.tab): GlazeIndentIntent(),
  },
  child: Actions(
    actions: {
      GlazeIndentIntent: CallbackAction<GlazeIndentIntent>(
        onInvoke: (_) =>
            controller.value = indentSelection(controller.value),
      ),
    },
    child: TextField(
      controller: controller..matchBrackets = true,
      maxLines: null,
      smartQuotesType: SmartQuotesType.disabled,
      smartDashesType: SmartDashesType.disabled,
      inputFormatters: [GlazeTypingFormatter(controller)],
    ),
  ),
);
```

## A code field of another library

`GlazeCodeFieldShell` is the whole editor but for the text field, which you
build from the settings it hands you. Give all of them on; the shell counts on
each. This is one with `package:flutter/material.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

Widget editor(GlazeEditingController controller) => GlazeCodeFieldShell(
  controller: controller,
  fieldBuilder: (context, settings) => TextSelectionTheme(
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
  ),
);
```

`scrollbarBuilder` replaces the two scrollbars, which are plain ones otherwise.
`shortcuts` replaces the keys; start from `GlazeCodeFieldShell.defaultShortcuts`
to change a few. Without Tab among them, Tab moves the focus.

`findGlazeBrackets` finds the pair at a position of a `Highlighter`, within
2,000 lines.

## Tapping a token

```dart
import 'package:flutter/widgets.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

Widget tappable(Highlighted code) => GlazeCodeView.highlighted(
  code,
  onTokenTap: (token) => debugPrint('${token.kind.name} ${token.text}'),
);
```

`GlazeCodeBlock` and `SliverGlazeCode` take `onTokenTap`, too.

## Tabs

`GlazeText`, `GlazeCodeBlock`, `GlazeCodeView`, and `SliverGlazeCode` draw tabs
to their stops with `tabSize`. Columns in taps, selections, search matches, and
overlays stay those of the source; `GlazeTabStops` maps between them and the
drawn ones. With a theme of your own type, `GlazeSpanBuilder.styles` builds
spans from token styles alone.

## HTML

A theme gives the stylesheet for the HTML of `package:glaze/html.dart`. Add
`glaze` to your dependencies to import it:

```dart
import 'package:glaze/html.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

String page(Highlighted code) =>
    '<style>${GlazeThemes.githubLight.toStylesheet()}</style>\n'
    '<pre class="glz">\n${renderHtml(code)}</pre>';
```

For inline styles, pass `toInlineStyles()` as `styles` and `toBaseStyle()` as
the style of the `pre` element.

## Terminal (ANSI)

`toAnsiStyles` converts a theme into TrueColor SGR codes for
`package:glaze/ansi.dart`:

```dart
import 'package:glaze/ansi.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

String terminal(Highlighted code) =>
    renderAnsi(code, styles: GlazeThemes.githubDark.toAnsiStyles());
```

## Sources of a code view

| Constructor | Source |
| --- | --- |
| `GlazeCodeView(code: …)` | a string |
| `GlazeCodeView.utf8` | UTF-8 bytes, not decoded while they are ASCII |
| `GlazeCodeView.highlighted` | a finished snapshot |
| `GlazeCodeView.highlighter` | your `Highlighter`, for example over an `EditableSourceDocument` |
| `GlazeCodeView.stream` | a `GlazeStreamController` |
| `GlazeCodeView.diff` | a parsed `UnifiedDiff` |

`SliverGlazeCode` has the same constructors.

## Scrolling

`GlazeCodeViewController` scrolls to a line or a match and tells which lines are
visible:

```dart
import 'package:flutter/widgets.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

final controller = GlazeCodeViewController();

Widget view(Highlighted code) =>
    GlazeCodeView.highlighted(code, controller: controller);

void jump() => controller.scrollToLine(1200);
```

With `softWrap`, a line that was not built yet has no known height, so scrolling
to it may take a few frames to settle.

## Searching while typing

Attach the search controller to the highlighter of the editing controller:

```dart
import 'package:glaze_flutter/glaze_flutter.dart';

final search = GlazeSearchController();
final editor = GlazeEditingController(
  text: 'final a = 1;',
  language: dartLanguage,
  searchController: search,
);

void open() => search
  ..attachHighlighter(editor.highlighter)
  ..setQuery('final');
```

Matches follow the text as it changes. In a snapshot of many lines,
`setQueryAsync` searches in another isolate.

## Selection

A selection in a `GlazeCodeView` may span lines that are not built. Pass
`selectable: false` to turn selection off. Handles and a menu come from the
`GlazeSelectionScope` above the view, or from `GlazeMaterial`.

## Behavior to know

- Under a `SelectionArea`, the code of a `GlazeCodeBlock` can be selected, and
  its header cannot.
- A `GlazeCodeBlock` with `maxHeight` scrolls vertically and virtualizes its
  rows once `virtualizeThreshold` is reached.
- A `TextField`, and so a code field, lays out its whole text after an edit.
  For a long file that is only read, use `GlazeCodeView`.
- In a long text, a code field shows one frame without colors after a jump
  far away.
- Without `softWrap`, a line of a long text that was not seen yet may wrap until
  it is scrolled into view.
- An editing command shortly after typing is undone together with that typing.
- Code is laid out left to right, also under a right-to-left `Directionality`.
  The label in the header of a block follows the ambient direction.
- The web has no isolates. There `GlazeIsolate` and
  `GlazeSearchController.setQueryAsync` do their work at once, on the UI thread.
- A view scrolls to the active match when it is mounted and on every `next`,
  `previous`, or `selectMatch`, even if the match is the same.
- Work in the background, such as learning the state of lines far ahead, keeps
  to a budget per frame and stops when it is done.

## Render objects

`package:glaze_flutter/rendering.dart` exports the `RenderGlaze*` classes, for
widgets of your own that draw code.
