/// Drop-in memoized inline/snippet syntax-highlighted text widget.
library;

import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../span/language_spec.dart';
import '../span/span_builder.dart';
import '../theme/glaze_theme.dart';
import '../theme/glaze_theme_data.dart';

/// Displays syntax-highlighted [code] and memoizes the built [TextSpan] across
/// parent rebuilds when inputs and effective theme remain unchanged.
final class GlazeText extends StatefulWidget {
  /// Creates a highlighted text snippet for [code].
  const GlazeText(
    this.code, {
    this.language,
    this.path,
    this.fence,
    this.registry,
    this.theme,
    this.style,
    this.maxLines,
    this.softWrap = false,
    this.overflow = TextOverflow.clip,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.tabSize = 0,
    super.key,
  });

  /// Source text to highlight.
  final String code;

  /// Explicit highlighting language.
  final Language? language;

  /// Optional file path used for language detection when [language] is `null`.
  final String? path;

  /// Optional Markdown fence info string used for language detection.
  final String? fence;

  /// Optional custom language registry.
  final LanguageRegistry? registry;

  /// Optional explicit theme overriding `GlazeTheme.of(context)`.
  final GlazeThemeData? theme;

  /// Optional base text style overriding `theme.textStyle`.
  final TextStyle? style;

  /// Maximum number of lines to display.
  final int? maxLines;

  /// Whether lines wrap at the available width.
  final bool softWrap;

  /// Overflow policy for clipped lines.
  final TextOverflow overflow;

  /// Whether ASCII spaces between identical foreground-only tokens merge.
  final bool bridgeSpaces;

  /// Optional override enabling or disabling rainbow bracket coloring.
  final bool? rainbowBrackets;

  /// Columns from one tab stop to the next; 0 or less, the default, hands tabs
  /// to the paragraph as they are.
  ///
  /// A selection made with an enclosing `SelectionArea` copies what is drawn:
  /// with a tab size it has spaces where [code] has tabs.
  final int tabSize;

  @override
  State<GlazeText> createState() => _GlazeTextState();
}

class _GlazeTextState extends State<GlazeText> {
  GlazeSpanBuilder? _builder;
  TextSpan? _cachedSpan;
  Language? _cachedLanguage;
  GlazeThemeData? _cachedTheme;
  TextStyle? _cachedStyle;
  String? _cachedCode;
  LanguageRegistry? _cachedRegistry;
  bool? _cachedBridge;
  bool? _cachedBrackets;
  int? _cachedTabSize;

  @override
  Widget build(BuildContext context) {
    final effectiveTheme = widget.theme ?? GlazeTheme.of(context);
    final resolvedLanguage = resolveGlazeLanguage(
      language: widget.language,
      path: widget.path,
      fence: widget.fence,
      source: widget.code,
      registry: widget.registry,
    );
    final effectiveStyle = widget.style ?? effectiveTheme.textStyle;

    final span = _cachedSpan;
    if (span == null ||
        _cachedCode != widget.code ||
        !identical(_cachedRegistry, widget.registry) ||
        !identical(_cachedLanguage, resolvedLanguage) ||
        _cachedTheme != effectiveTheme ||
        _cachedStyle != effectiveStyle ||
        _cachedBridge != widget.bridgeSpaces ||
        _cachedBrackets != widget.rainbowBrackets ||
        _cachedTabSize != widget.tabSize) {
      var builder = _builder;
      if (builder == null || builder.tabSize != widget.tabSize) {
        builder = _builder = GlazeSpanBuilder(
          effectiveTheme,
          tabSize: widget.tabSize,
        );
      }
      builder.updateTheme(effectiveTheme);
      final highlighted = resolvedLanguage.highlight(
        widget.code,
        registry: widget.registry,
      );
      _cachedSpan = builder.buildDocument(
        highlighted,
        baseStyle: effectiveStyle,
        bridgeSpaces: widget.bridgeSpaces,
        rainbowBrackets: widget.rainbowBrackets,
      );
      _cachedCode = widget.code;
      _cachedRegistry = widget.registry;
      _cachedLanguage = resolvedLanguage;
      _cachedTheme = effectiveTheme;
      _cachedStyle = effectiveStyle;
      _cachedBridge = widget.bridgeSpaces;
      _cachedBrackets = widget.rainbowBrackets;
      _cachedTabSize = widget.tabSize;
    }

    return Text.rich(
      _cachedSpan!,
      textDirection: TextDirection.ltr,
      maxLines: widget.maxLines,
      softWrap: widget.softWrap,
      overflow: widget.overflow,
    );
  }
}
