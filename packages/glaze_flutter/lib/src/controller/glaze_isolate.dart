/// Adaptive synchronous-or-isolate batch highlighting helpers.
library;

import 'dart:isolate';
import 'dart:typed_data';

import 'package:glaze/glaze.dart';

/// Highlights inputs synchronously below a byte/code-unit threshold and
/// offloads larger inputs to a background isolate via [Isolate.run].
// ignore: avoid_classes_with_only_static_members
abstract final class GlazeIsolate {
  /// Default length threshold (12 KiB / 12,288 code units) above which
  /// highlighting runs in a background isolate.
  static const defaultSyncThreshold = 12288;

  /// Highlights [source] in [language], running in [Isolate.run] when
  /// `source.length >= syncThreshold`.
  static Future<Highlighted> highlight(
    Language language,
    String source, {
    LanguageRegistry? registry,
    int syncThreshold = defaultSyncThreshold,
  }) {
    if (source.length < syncThreshold) {
      return Future.value(language.highlight(source, registry: registry));
    }
    return Isolate.run(() => language.highlight(source, registry: registry));
  }

  /// Highlights UTF-8 [bytes] in [language] without decoding pure-ASCII input,
  /// running in [Isolate.run] when `bytes.length >= syncThreshold`.
  static Future<Highlighted> highlightUtf8(
    Language language,
    Uint8List bytes, {
    LanguageRegistry? registry,
    int syncThreshold = defaultSyncThreshold,
  }) {
    if (bytes.length < syncThreshold) {
      return Future.value(language.highlightUtf8(bytes, registry: registry));
    }
    return Isolate.run(() => language.highlightUtf8(bytes, registry: registry));
  }
}
