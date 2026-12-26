/// A [GlazeThemeData] as TrueColor ANSI SGR codes for `package:glaze/ansi.dart`.
library;

import 'package:flutter/painting.dart';
import 'package:glaze/ansi.dart';
import 'package:glaze/glaze.dart';

import 'glaze_theme_data.dart';

/// Maps a [GlazeThemeData] to ANSI TrueColor SGR parameter strings compatible
/// with `writeAnsi` and `renderAnsi` from `package:glaze/ansi.dart`.
extension GlazeThemeAnsi on GlazeThemeData {
  /// Returns a [TokenTable] of TrueColor SGR parameter strings for every
  /// [TokenKind].
  ///
  /// When [includeBackground] is `true`, each token's `backgroundColor` is
  /// emitted alongside its foreground color and text decorations.
  TokenTable<String> toAnsiStyles({bool includeBackground = false}) {
    final table = tokens.toTable();
    return TokenTable<String>.generate((kind) {
      final style = table[kind];
      if (style == null) {
        return '';
      }
      final fg = style.color;
      final bg = includeBackground ? style.backgroundColor : null;
      final weight = style.fontWeight;
      final decoration = style.decoration;
      return ansiRgb(
        foreground: fg == null ? null : fg.toARGB32() & 0xFFFFFF,
        background: bg == null ? null : bg.toARGB32() & 0xFFFFFF,
        bold: weight != null && weight.value >= FontWeight.w600.value,
        italic: style.fontStyle == FontStyle.italic,
        underline: decoration?.contains(TextDecoration.underline) ?? false,
        strikethrough:
            decoration?.contains(TextDecoration.lineThrough) ?? false,
      );
    });
  }
}
