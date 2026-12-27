# Changelog

## 0.4.0

`glaze_flutter` no longer depends on `material_ui`: an app without Material does
not take it along any more. What needs it is in the new package
[`glaze_material`](https://pub.dev/packages/glaze_material).

### Breaking

- `GlazeCodeField` is in `glaze_material`.
- `GlazeThemeData` is a plain class, not a `ThemeExtension`. Its `lerp` is
  static: `GlazeThemeData.lerp(a, b, t)`.
- `GlazeTheme.of` looks for a `GlazeTheme` and then at the brightness of the
  platform, not at a `ThemeData`.
- `GlazeCodeView` has selection handles and a menu only below a
  `GlazeSelectionScope` or a `GlazeMaterial`.

### Migration from 0.3.0

An app of `material_ui`:

1. Add `glaze_material`, and import `package:glaze_material/glaze_material.dart`
   in place of `package:glaze_flutter/glaze_flutter.dart`, which it exports.
2. Put the bridge into the app:
   `MaterialApp(builder: (context, child) => GlazeMaterial(child: child!))`.
   A part of the app with a `Theme` of its own needs its own `GlazeMaterial`.
3. In `ThemeData.extensions`, write `GlazeThemeExtension(GlazeThemes.githubDark)`
   for `GlazeThemes.githubDark`.
4. For `Theme.of(context).extension<GlazeThemeData>()`, write
   `GlazeMaterial.themeOf(context)`.

An app of `package:flutter/material.dart`:

1. Keep your `GlazeTheme`. New is that a `GlazeSelectionScope` whose builder
   returns the `SelectionArea` of that library gives `GlazeCodeView` its handles
   and its menu.
2. For `GlazeCodeField`, give a `TextField` of that library to
   `GlazeCodeFieldShell`, as the guide shows. Or add `glaze_material`, whose
   field needs a `Material` and the localizations of `material_ui` above it, as
   before.

An app without Material changes nothing, unless it had `GlazeCodeField`: then it
takes the step above.

### Changes

- `GlazeCodeFieldShell`: the code editor around the text field of any library.
- `GlazeSelectionScope`: the selection region of any library for `GlazeCodeView`.
- `GlazeThemeData.merge` and `GlazeTheme.maybeOf`.
- `rendering.dart` exports `GlazeCodeFieldFrame` and its render object.

## 0.3.0

- `GlazeCodeView.diff`, `SliverGlazeCode.diff`, and `GlazeDiffAdapter`
  display parsed `UnifiedDiff`s with target-language syntax highlighting,
  dual line numbers, `+` / `−` marks, and intraline change overlays.
- `GlazeThemeAnsi.toAnsiStyles` exports a `GlazeThemeData` as TrueColor
  ANSI SGR styles for `package:glaze/ansi.dart`.
- `GlazeCodeBlock` accepts `maxHeight` and `virtualizeThreshold` to bound
  tall blocks, scroll vertically, and virtualize rows.
- `GlazeCodeView` scrolls sideways by touch, by a trackpad, and by Shift with
  the wheel.
- `GlazeLineDecoration.usesRowNumber` leaves the number of a row out.
- Fix for 0.2.0: a `GlazeCodeView` of short lines does not scroll sideways past
  them.

## 0.2.0

### Breaking

- `GlazeSpanBuilder.theme` is `GlazeThemeData?`: `null` for a builder made by `GlazeSpanBuilder.styles` until it is given a theme.
- `GlazeThemeData.copyWith` returns `GlazeThemeData`, so its result needs no cast. A subclass that overrides it has to return that type, too.

### Changes

- `GlazeCodeField`: an editor with line numbers, bracket completion and
  matching, and keys to indent and comment.
- For your own `TextField`: `GlazeTypingFormatter`, `indentSelection`,
  `outdentSelection`, `toggleComment` with their intents, and
  `GlazeEditingController.matchBrackets`.
- `GlazeEditingController.coloredLines` colors a range of lines of a long text.
- `onTokenTap` in `GlazeCodeBlock`, `GlazeCodeView`, and `SliverGlazeCode`.
- `tabSize` in the code views and `GlazeText`, `GlazeTabStops`, and
  `GlazeSpanBuilder.styles`.
- Presets `sepia`, `highContrastDark`, `highContrastLight`, and
  `GlazeThemes.byName`: eight presets in all.
- `parseVsCodeTheme` imports a VS Code color theme.
- `toStylesheet` and `toInlineStyles` for the HTML of `package:glaze/html.dart`.
- Fixes for 0.1.0: a `GlazeCodeBlock` under a `SelectionArea` is copied with its
  line breaks and without its header, and its border is visible beside the line
  numbers and the header.

## 0.1.0

First release.

- `GlazeCodeView` and `SliverGlazeCode`: a virtualized viewer for files of
  100,000 lines and more, with line numbers, selection, soft wrap, and diffs.
- `GlazeCodeBlock` and `GlazeText`: framed blocks with a copy button, and
  snippets.
- `GlazeEditingController`: highlighting in any `TextField`.
- `GlazeStreamController`: text that arrives in chunks, such as the answer of a
  language model.
- `GlazeSearchController`: search with next and previous, in views and editors.
- `GlazeThemeData`: five presets, or a theme of your own as a `ThemeExtension`.
- Bracket pair colors in every widget.
- Android, iOS, web, Windows, macOS, and Linux.
