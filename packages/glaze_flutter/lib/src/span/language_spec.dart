/// Helpers for resolving a [Language] from an explicit instance, file path,
/// Markdown fence info string, or lazy shebang line.
library;

import 'dart:typed_data';

import 'package:glaze/glaze.dart';

/// Resolves a [Language] using [language], [fence], [path], [firstLine],
/// [source], or [utf8Bytes], returning `null` if no registered language
/// matches.
Language? tryResolveGlazeLanguage({
  Language? language,
  String? path,
  String? fence,
  String? firstLine,
  String? source,
  Uint8List? utf8Bytes,
  LanguageRegistry? registry,
}) {
  if (language != null) {
    return language;
  }
  final effectiveRegistry = registry ?? LanguageRegistry.standard;
  if (fence != null) {
    var start = 0;
    final len = fence.length;
    while (start < len && _isSpaceOrDelim(fence.codeUnitAt(start))) {
      start++;
    }
    var end = start;
    while (end < len && !_isFenceStop(fence.codeUnitAt(end))) {
      end++;
    }
    if (end > start) {
      final matched = effectiveRegistry.byNameRange(fence, start, end);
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
  if (source != null && _hasStringShebang(source)) {
    final shebang = _shebangFromString(source);
    return effectiveRegistry.byShebang(shebang);
  }
  if (utf8Bytes != null && _hasBytesShebang(utf8Bytes)) {
    final shebang = _shebangFromBytes(utf8Bytes);
    if (shebang != null) {
      return effectiveRegistry.byShebang(shebang);
    }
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
  String? source,
  Uint8List? utf8Bytes,
  LanguageRegistry? registry,
}) =>
    tryResolveGlazeLanguage(
      language: language,
      path: path,
      fence: fence,
      firstLine: firstLine,
      source: source,
      utf8Bytes: utf8Bytes,
      registry: registry,
    ) ??
    Language.plain;

bool _hasStringShebang(String s) =>
    s.length >= 3 && s.codeUnitAt(0) == 0x23 && s.codeUnitAt(1) == 0x21;

String _shebangFromString(String s) {
  final limit = s.length < 256 ? s.length : 256;
  var end = 2;
  while (end < limit) {
    final u = s.codeUnitAt(end);
    if (u == 0x0A || u == 0x0D) {
      break;
    }
    end++;
  }
  return end == s.length ? s : s.substring(0, end);
}

bool _hasBytesShebang(Uint8List b) =>
    b.length >= 3 && b[0] == 0x23 && b[1] == 0x21;

String? _shebangFromBytes(Uint8List b) {
  final limit = b.length < 256 ? b.length : 256;
  var end = 2;
  while (end < limit) {
    final u = b[end];
    if (u == 0x0A || u == 0x0D) {
      break;
    }
    if (u >= 0x80) {
      return null;
    }
    end++;
  }
  return String.fromCharCodes(b, 0, end);
}

bool _isSpaceOrDelim(int unit) =>
    unit == 0x20 || unit == 0x09 || unit == 0x0D || unit == 0x0A;

bool _isFenceStop(int unit) =>
    _isSpaceOrDelim(unit) || unit == 0x2C || unit == 0x7B || unit == 0x3B;
