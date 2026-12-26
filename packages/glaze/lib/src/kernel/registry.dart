/// Fast language lookup registry: [LanguageRegistry].
library;

import '../languages.dart';
import 'char_table.dart';
import 'language.dart';
import 'scanner.dart';
import 'word_table.dart';

/// Maps language names, aliases, extensions, file names, prefixes, and shebang
/// interpreters to [Language] instances and stable integer ids.
///
/// [standard] is immutable; call [fork] to add or override languages.
final class LanguageRegistry {
  LanguageRegistry._(this._mutable);

  factory LanguageRegistry._buildStandard() => LanguageRegistry._buildOf(
    _standardLanguages,
  );

  factory LanguageRegistry._buildOf(Iterable<Language> languages) {
    final registry = LanguageRegistry._(true).._register(Language.plain);
    for (final language in languages) {
      registry._register(language);
    }
    registry._mutable = false;
    return registry;
  }

  /// Creates an immutable registry containing [Language.plain] and [languages].
  ///
  /// Passing only the languages an application needs lets Dart tree-shake the
  /// remaining built-in lexers. Call [fork] to obtain a mutable copy.
  factory LanguageRegistry.of(Iterable<Language> languages) =
      LanguageRegistry._buildOf;

  /// Immutable minimal registry containing only [Language.plain].
  static final empty = LanguageRegistry._buildOf(const []);

  /// Immutable standard registry containing [Language.plain] (and built-in
  /// languages registered via [setDefaultLanguages]).
  static final standard = LanguageRegistry._buildStandard();

  static List<Language> _standardLanguages = languages;

  /// Installs the default built-in language list before [standard] is first
  /// initialized.
  static void setDefaultLanguages(List<Language> languages) {
    _standardLanguages = languages;
  }

  bool _mutable;

  final _list = <Language>[];
  final _ids = <Language, int>{};
  final _idsByOwnName = <String, int>{};
  final _byName = <String, Language>{};
  final _byExtension = <String, Language>{};
  final _byFileName = <String, Language>{};
  final _byPrefix = <(String, Language)>[];
  final _byInterpreter = <String, Language>{};
  WordTable? _nameTable;
  WordTable? _fileNameTable;
  WordTable? _extensionTable;

  /// Creates a mutable copy of this registry in which every name, extension,
  /// file name, prefix, and interpreter keeps its owner.
  LanguageRegistry fork() => LanguageRegistry._(true)
    .._list.addAll(_list)
    .._ids.addAll(_ids)
    .._idsByOwnName.addAll(_idsByOwnName)
    .._byName.addAll(_byName)
    .._byExtension.addAll(_byExtension)
    .._byFileName.addAll(_byFileName)
    .._byPrefix.addAll(_byPrefix)
    .._byInterpreter.addAll(_byInterpreter);

  /// Unmodifiable list of all registered languages, indexed by [idOf].
  List<Language> get all => List.unmodifiable(_list);

  /// Registers [language] and claims all of its names, extensions, file
  /// names, prefixes, and interpreters, in any letter case.
  ///
  /// Replaces the language of the same [Language.name], if there is one. A
  /// language that only had that name as an alias stays registered and loses
  /// the alias.
  void register(Language language) {
    if (!_mutable) {
      throw StateError('this registry cannot be changed: fork() it first');
    }
    _register(language);
  }

  /// Registers every language in [languages].
  void registerAll(Iterable<Language> languages) {
    for (final language in languages) {
      register(language);
    }
  }

  void _register(Language language) {
    final name = language.name.toLowerCase();
    final id = _idsByOwnName[name];
    if (id != null) {
      final existing = _list[id];
      _ids.remove(existing);
      _ids[language] = id;
      _list[id] = language;
      _byName.removeWhere((_, l) => identical(l, existing));
      _byExtension.removeWhere((_, l) => identical(l, existing));
      _byFileName.removeWhere((_, l) => identical(l, existing));
      _byPrefix.removeWhere((pair) => identical(pair.$2, existing));
      _byInterpreter.removeWhere((_, l) => identical(l, existing));
    } else {
      _idsByOwnName[name] = _list.length;
      _ids[language] = _list.length;
      _list.add(language);
    }
    // Lookups fold case, so two spellings of one key must share one owner.
    _byName[name] = language;
    for (final alias in language.aliases) {
      _byName[alias.toLowerCase()] = language;
    }
    for (final extension in language.extensions) {
      _byExtension[extension.toLowerCase()] = language;
    }
    for (final fileName in language.fileNames) {
      _byFileName[fileName.toLowerCase()] = language;
    }
    for (final raw in language.filePrefixes) {
      final prefix = raw.toLowerCase();
      _byPrefix
        ..removeWhere((pair) => pair.$1 == prefix)
        ..add((prefix, language));
    }
    for (final interpreter in language.interpreters) {
      _byInterpreter[interpreter.toLowerCase()] = language;
    }
    _nameTable = null;
    _fileNameTable = null;
    _extensionTable = null;
  }

  WordTable get _names => _nameTable ??= WordTable.of({
    for (final entry in _byName.entries) entry.key: _ids[entry.value]! + 1,
  }, caseless: true);

  WordTable get _fileNames => _fileNameTable ??= WordTable.of({
    for (final entry in _byFileName.entries) entry.key: _ids[entry.value]! + 1,
  }, caseless: true);

  WordTable get _extensions => _extensionTable ??= WordTable.of({
    for (final entry in _byExtension.entries) entry.key: _ids[entry.value]! + 1,
  }, caseless: true);

  /// Stable integer id of [language] in this registry, or `-1` if absent.
  @pragma('vm:prefer-inline')
  int idOf(Language language) => _ids[language] ?? -1;

  /// Returns the language registered at [id].
  @pragma('vm:prefer-inline')
  Language at(int id) => _list[id];

  /// Looks up a language by name or alias (case-insensitive), or `null`.
  Language? byName(String name) => byNameRange(name, 0, name.length);

  /// Zero-substring case-insensitive lookup of `[start, end)` in [source].
  Language? byNameRange(String source, int start, int end) {
    final tag = _names.lookupString(source, start, end);
    return tag == 0 ? null : _list[tag - 1];
  }

  /// Zero-substring case-insensitive lookup of `[start, end)` directly from
  /// [scanner] (works for both `String` and pure-ASCII `Uint8List` backing).
  Language? byScannerRange(TokenScanner scanner, int start, int end) {
    final tag = scanner.lookupRange(_names, start, end);
    return tag == 0 ? null : _list[tag - 1];
  }

  /// Returns [byName] if found, otherwise [Language.plain].
  Language named(String name) => byName(name) ?? Language.plain;

  /// Detects a language from file [path], with no substring allocation.
  ///
  /// The exact base name wins, then a prefix if the name starts with a capital
  /// letter (`Dockerfile.go`), then the longest known extension, then a prefix
  /// (`dockerfile.dev`).
  Language? byFile(String path) {
    final len = path.length;
    var start = 0;
    for (var i = len - 1; i >= 0; i--) {
      final c = path.codeUnitAt(i);
      if (c == 0x2F || c == 0x5C) {
        start = i + 1;
        break;
      }
    }
    if (start >= len) {
      return null;
    }
    final fileTag = _fileNames.lookupString(path, start, len);
    if (fileTag != 0) {
      return _list[fileTag - 1];
    }
    final first = path.codeUnitAt(start);
    if (first >= 0x41 && first <= 0x5A) {
      final prefixed = _byFilePrefix(path, start, len);
      if (prefixed != null) {
        return prefixed;
      }
    }
    for (var i = start + 1; i < len; i++) {
      if (path.codeUnitAt(i) == 0x2E) {
        final extTag = _extensions.lookupString(path, i + 1, len);
        if (extTag != 0) {
          return _list[extTag - 1];
        }
      }
    }
    return _byFilePrefix(path, start, len);
  }

  Language? _byFilePrefix(String path, int start, int end) {
    for (final (prefix, language) in _byPrefix) {
      if (_startsWithCaseless(path, start, end, prefix)) {
        return language;
      }
    }
    return null;
  }

  static bool _startsWithCaseless(
    String path,
    int start,
    int end,
    String prefix,
  ) {
    final pLen = prefix.length;
    if (end - start < pLen) {
      return false;
    }
    for (var i = 0; i < pLen; i++) {
      if (foldAscii(path.codeUnitAt(start + i)) !=
          foldAscii(prefix.codeUnitAt(i))) {
        return false;
      }
    }
    return true;
  }

  /// Detects a language from a `#!` shebang line without regular expressions.
  Language? byShebang(String firstLine) {
    if (firstLine.length < 3 ||
        firstLine.codeUnitAt(0) != 0x23 ||
        firstLine.codeUnitAt(1) != 0x21) {
      return null;
    }
    final len = firstLine.length;
    var i = _skipSpace(firstLine, 2, len);
    var wordEnd = _scanNonSpace(firstLine, i, len);
    if (wordEnd == i) {
      return null;
    }
    var program = _base(firstLine, i, wordEnd);
    if (program == 'env') {
      i = wordEnd;
      while (i < len) {
        i = _skipSpace(firstLine, i, len);
        wordEnd = _scanNonSpace(firstLine, i, len);
        if (wordEnd == i) {
          return null;
        }
        if (firstLine.codeUnitAt(i) != 0x2D &&
            !_containsUnit(firstLine, i, wordEnd, 0x3D)) {
          program = _base(firstLine, i, wordEnd);
          break;
        }
        i = wordEnd;
      }
      if (program == 'env') {
        return null;
      }
    }
    for (String? name = program; name != null; name = _shorter(name)) {
      final found = _byInterpreter[name];
      if (found != null) {
        return found;
      }
    }
    return null;
  }

  /// Detects the language of [path], falling back to [firstLine] shebang and
  /// finally [Language.plain].
  Language forFile(String path, {String? firstLine}) =>
      byFile(path) ??
      (firstLine == null ? null : byShebang(firstLine)) ??
      Language.plain;

  static int _skipSpace(String s, int i, int len) {
    var p = i;
    while (p < len && _isSpace(s.codeUnitAt(p))) {
      p++;
    }
    return p;
  }

  static int _scanNonSpace(String s, int i, int len) {
    var p = i;
    while (p < len && !_isSpace(s.codeUnitAt(p))) {
      p++;
    }
    return p;
  }

  static bool _isSpace(int c) =>
      c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A;

  static bool _containsUnit(String s, int from, int to, int unit) {
    for (var i = from; i < to; i++) {
      if (s.codeUnitAt(i) == unit) {
        return true;
      }
    }
    return false;
  }

  static String _base(String s, int from, int to) {
    var start = from;
    for (var i = to - 1; i >= from; i--) {
      final c = s.codeUnitAt(i);
      if (c == 0x2F || c == 0x5C) {
        start = i + 1;
        break;
      }
    }
    return _lower(s.substring(start, to));
  }

  static String? _shorter(String name) {
    var end = name.length;
    while (end > 0 && isDigitUnit(name.codeUnitAt(end - 1))) {
      end--;
    }
    if (end == name.length || end == 0) {
      return null;
    }
    if (name.codeUnitAt(end - 1) == 0x2E) {
      end--;
    }
    return end == 0 ? null : name.substring(0, end);
  }

  static String _lower(String s) {
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c >= 0x41 && c <= 0x5A) {
        return s.toLowerCase();
      }
    }
    return s;
  }
}
