/// Language descriptor: [Language].
library;

import 'dart:typed_data';

import '../engine/highlighted.dart';
import 'editing.dart';
import 'registry.dart';
import 'scanner.dart';
import 'state_table.dart';

/// Describes a highlightable language: its canonical [name], lookup [aliases],
/// matching [extensions], [fileNames], [filePrefixes], shebang [interpreters],
/// and stateless [lexer].
final class Language {
  /// Creates a language descriptor.
  ///
  /// All names, aliases, extensions (without leading dot), file names, file
  /// prefixes, and interpreters are lowercase.
  const Language({
    required this.name,
    required this.lexer,
    this.aliases = const [],
    this.extensions = const [],
    this.fileNames = const [],
    this.filePrefixes = const [],
    this.interpreters = const [],
    this.editing = const EditingData(),
  });

  /// Plain text fallback with no highlighting tokens.
  static const plain = Language(
    name: 'text',
    lexer: _PlainLexer(),
    aliases: ['plain', 'plaintext', 'txt'],
    extensions: ['txt'],
  );

  /// Canonical lowercase name of this language.
  final String name;

  /// Alternative lowercase names accepted by registries and Markdown fences.
  final List<String> aliases;

  /// Lowercase file extensions without leading dot; longer suffixes win.
  final List<String> extensions;

  /// Lowercase exact base file names (e.g. `makefile`, `pubspec.lock`).
  final List<String> fileNames;

  /// Lowercase base file name prefixes (e.g. `dockerfile.`, `.env.`).
  final List<String> filePrefixes;

  /// Lowercase shebang interpreter names (e.g. `python3`, `bash`).
  final List<String> interpreters;

  /// Comment markers, bracket pairs, and quotes for editors.
  ///
  /// A language that names none has the brackets `()[]{}` and no comments and
  /// no quotes.
  final EditingData editing;

  /// Stateless line lexer for this language.
  final Lexer lexer;

  /// Highlights [source] into a flat 3-array [Highlighted] snapshot.
  Highlighted highlight(String source, {LanguageRegistry? registry}) =>
      buildHighlighted(this, source, registry: registry);

  /// Highlights UTF-8 [bytes] into a flat 3-array [Highlighted] snapshot,
  /// scanning pure-ASCII inputs directly on [bytes] with zero [String]
  /// allocations.
  Highlighted highlightUtf8(Uint8List bytes, {LanguageRegistry? registry}) =>
      buildHighlightedUtf8(this, bytes, registry: registry);

  /// Whether this language matches [name] or one of its [aliases] in any case.
  bool isNamed(String name) {
    final lower = name.toLowerCase();
    return lower == this.name || aliases.contains(lower);
  }

  @override
  String toString() => 'Language($name)';
}

final class _PlainLexer extends Lexer {
  const _PlainLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => StateId.root;

  @override
  StateId skipLine(TokenScanner s, StateId state) => StateId.root;
}
