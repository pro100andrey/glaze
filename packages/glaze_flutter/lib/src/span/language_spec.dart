/// Helpers for resolving a [Language] from an explicit instance, file path,
/// Markdown fence info string, or shebang line.
library;

import 'package:glaze/glaze.dart';

/// Resolves a [Language] using [language], [path], [fence], and [firstLine],
/// returning `null` if no registered language matches.
Language? tryResolveGlazeLanguage({
  Language? language,
  String? path,
  String? fence,
  String? firstLine,
  LanguageRegistry? registry,
}) {
  if (language != null) {
    return language;
  }
  final effectiveRegistry = registry ?? LanguageRegistry.standard;
  if (fence != null) {
    final name = _leadingFenceToken(fence);
    if (name.isNotEmpty) {
      final matched = effectiveRegistry.byName(name);
      if (matched != null) {
        return matched;
      }
    }
  }
  if (path != null && path.isNotEmpty) {
    final byPath = effectiveRegistry.byFile(path);
    if (byPath != null) {
      return byPath;
    }
  }
  if (firstLine != null && firstLine.isNotEmpty) {
    return effectiveRegistry.byShebang(firstLine);
  }
  return null;
}

/// Resolves a [Language] using [tryResolveGlazeLanguage], falling back to
/// [Language.plain] when no registered language matches.
Language resolveGlazeLanguage({
  Language? language,
  String? path,
  String? fence,
  String? firstLine,
  LanguageRegistry? registry,
}) =>
    tryResolveGlazeLanguage(
      language: language,
      path: path,
      fence: fence,
      firstLine: firstLine,
      registry: registry,
    ) ??
    Language.plain;

String _leadingFenceToken(String info) {
  var start = 0;
  final len = info.length;
  while (start < len && _isSpaceOrDelim(info.codeUnitAt(start))) {
    start++;
  }
  var end = start;
  while (end < len && !_isFenceStop(info.codeUnitAt(end))) {
    end++;
  }
  return start == 0 && end == len ? info : info.substring(start, end);
}

bool _isSpaceOrDelim(int unit) =>
    unit == 0x20 || unit == 0x09 || unit == 0x0D || unit == 0x0A;

bool _isFenceStop(int unit) =>
    _isSpaceOrDelim(unit) || unit == 0x2C || unit == 0x7B || unit == 0x3B;
