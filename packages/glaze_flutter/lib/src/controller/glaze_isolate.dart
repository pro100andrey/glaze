/// Adaptive synchronous-or-isolate batch highlighting and search helpers.
library;

import 'dart:typed_data';

import 'package:glaze/glaze.dart';

import '../internal/background.dart'
    if (dart.library.io) '../internal/background_isolate.dart';
import '../span/language_spec.dart';
import 'glaze_search_controller.dart';

/// Highlights inputs synchronously below a byte/code-unit threshold and
/// offloads larger inputs to a background isolate via `Isolate.run`.
///
/// The web has no isolates, so there every helper runs synchronously whatever
/// the thresholds say.
// ignore: avoid_classes_with_only_static_members
abstract final class GlazeIsolate {
  /// Default length threshold (12 KiB / 12,288 code units) above which
  /// highlighting runs in a background isolate.
  static const defaultSyncThreshold = 12288;

  /// Highlights [source] in [language], running in `Isolate.run` when
  /// `source.length >= syncThreshold`.
  static Future<Highlighted> highlight(
    Language language,
    String source, {
    LanguageRegistry? registry,
    int syncThreshold = defaultSyncThreshold,
  }) {
    if (!hasBackground || source.length < syncThreshold) {
      return Future.value(language.highlight(source, registry: registry));
    }
    return runInBackground(
      () => language.highlight(source, registry: registry),
    );
  }

  /// Resolves the language from [language], [fence], [path], or lazy shebang
  /// in [source] and highlights it via [highlight].
  static Future<Highlighted> highlightAuto(
    String source, {
    Language? language,
    String? path,
    String? fence,
    LanguageRegistry? registry,
    int syncThreshold = defaultSyncThreshold,
  }) {
    final resolved = resolveGlazeLanguage(
      language: language,
      path: path,
      fence: fence,
      source: source,
      registry: registry,
    );
    return highlight(
      resolved,
      source,
      registry: registry,
      syncThreshold: syncThreshold,
    );
  }

  /// Highlights UTF-8 [bytes] in [language] without decoding pure-ASCII input,
  /// running in `Isolate.run` when `bytes.length >= syncThreshold`.
  static Future<Highlighted> highlightUtf8(
    Language language,
    Uint8List bytes, {
    LanguageRegistry? registry,
    int syncThreshold = defaultSyncThreshold,
  }) {
    if (!hasBackground || bytes.length < syncThreshold) {
      return Future.value(language.highlightUtf8(bytes, registry: registry));
    }
    return runInBackground(
      () => language.highlightUtf8(bytes, registry: registry),
    );
  }

  /// Resolves the language from [language], [fence], [path], or lazy ASCII
  /// shebang in [bytes] and highlights it via [highlightUtf8].
  static Future<Highlighted> highlightUtf8Auto(
    Uint8List bytes, {
    Language? language,
    String? path,
    String? fence,
    LanguageRegistry? registry,
    int syncThreshold = defaultSyncThreshold,
  }) {
    final resolved = resolveGlazeLanguage(
      language: language,
      path: path,
      fence: fence,
      utf8Bytes: bytes,
      registry: registry,
    );
    return highlightUtf8(
      resolved,
      bytes,
      registry: registry,
      syncThreshold: syncThreshold,
    );
  }

  /// Searches [highlighted] for [query], offloading snapshots with at least
  /// [syncLineThreshold] lines to `Isolate.run`.
  static Future<GlazeSearchResult> searchHighlighted(
    Highlighted highlighted,
    String query, {
    bool caseSensitive = false,
    int maxMatches = GlazeSearchController.defaultMaxMatches,
    int syncLineThreshold = 4096,
  }) {
    if (!hasBackground || highlighted.lineCount < syncLineThreshold) {
      return Future.value(
        searchHighlightedSnapshot(
          highlighted,
          query,
          caseSensitive: caseSensitive,
          maxMatches: maxMatches,
        ),
      );
    }
    return runInBackground(
      () => searchHighlightedSnapshot(
        highlighted,
        query,
        caseSensitive: caseSensitive,
        maxMatches: maxMatches,
      ),
    );
  }
}
