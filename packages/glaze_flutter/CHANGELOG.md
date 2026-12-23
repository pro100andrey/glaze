# Changelog

## 0.2.0

### Breaking

- `GlazeSpanBuilder.theme` is `GlazeThemeData?`: `null` for a builder made by `GlazeSpanBuilder.styles` until it is given a theme.
- A subclass of `GlazeThemeData` that overrides `copyWith` has to return `GlazeThemeData`.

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
  `GlazeThemes.byName`: eight presets now.
- `parseVsCodeTheme` imports a VS Code color theme.
- `toStylesheet` and `toInlineStyles` for the HTML of `package:glaze/html.dart`.
- `GlazeThemeData.copyWith` returns a `GlazeThemeData`, so a cast of it is not
  needed.
- Fixed: a selection over several lines of a `GlazeCodeBlock` under a
  `SelectionArea` is copied with its line breaks, and the border of a block is
  no longer hidden behind its line numbers and header.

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
