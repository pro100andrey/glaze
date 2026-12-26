# Changelog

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
