/// Packed token representation and token kinds shared by every language lexer.
library;

import 'dart:convert';
import 'dart:typed_data';

/// What a run of source text represents, used by callers to map tokens to a
/// syntax color theme.
///
/// [plain] is always index 0 and is left implicit at the end of a line.
enum TokenKind {
  /// Text of no other kind: plain identifiers, whitespace, and fallback text.
  plain,

  /// A reserved or contextual keyword: `if`, `class`, `return`.
  keyword,

  /// A type name: a built-in type, capitalized type, YAML tag, or lifetime.
  type,

  /// A function or method declaration/call, Rust macro, or shell command.
  function,

  /// A variable sigil or binding: `$x` in shell or PHP, YAML anchor/alias.
  variable,

  /// A literal constant other than a number: `true`, `false`, `null`, symbols.
  constant,

  /// A string or character literal, including its quotes, or scalar text.
  string,

  /// An escape sequence inside a string: `\n`, `\u{1F600}`, doubled quotes.
  escape,

  /// An interpolation delimiter opening or closing embedded code: `${`, `}`.
  interpolation,

  /// A numeric literal including prefixes and suffixes: `0xFF`, `1.5e-3`.
  number,

  /// A regular comment including its delimiters.
  comment,

  /// A documentation comment: `///`, `//!`, `/** */`, docstrings.
  docComment,

  /// An annotation, decorator, attribute, or directive: `@override`, `#[attr]`.
  annotation,

  /// A mapping or object key: JSON keys, YAML keys, hash labels, Make targets.
  key,

  /// Brackets, separators, and delimiters: `( ) { } , ;`.
  punctuation,

  /// An operator: `+`, `=`, `=>`, `&&`, shell redirections.
  operator,

  /// An inserted line in a unified diff.
  inserted,

  /// A deleted line in a unified diff.
  deleted,

  /// A header line in a diff, INI/TOML section, or linker file.
  heading,

  /// A markup tag name: `div` in `<div>`, JSX intrinsic element.
  tag,

  /// A markup attribute name: `class` in `<a class="x">`.
  attribute,

  /// A property or field name: CSS property, member after `.` or `->`.
  property,

  /// A namespace, package, or module name: `std` in `std::io`.
  namespace,

  /// A CSS selector: `.row > a:hover`.
  selector,

  /// A regular expression literal including delimiters and flags.
  regex,

  /// A macro or preprocessor directive: `#include`, `<?php`, `.text`.
  macro,

  /// A Markdown heading line.
  markupHeading,

  /// Strong emphasis in Markdown: `**bold**`.
  markupBold,

  /// Emphasis in Markdown: `*italic*`.
  markupItalic,

  /// A link or image in Markdown: `[text](url)`, autolink.
  markupLink,

  /// Inline code or unfenced/unknown fenced code block in Markdown.
  markupCode,
}

/// One token run on a line: `[start, end)` relative to the line's start.
typedef TokenRun = ({int start, int end, TokenKind kind});

/// Zero-closure callback invoked for each token run in `[start, end)`.
///
/// Passing a caller-owned [state] object with a top-level or static tear-off
/// eliminates closure and context allocations on hot rendering loops.
typedef LineRunVisitor<S> = void Function(
  S state,
  int start,
  int end,
  TokenKind kind,
);

/// UI-agnostic fixed-size lookup table mapping every [TokenKind] to a value of
/// type [T] in O(1) via array indexing without a `switch` statement.
final class TokenTable<T> {
  /// Creates a table initialized to [fallback] and overridden by [overrides].
  TokenTable(T fallback, [Map<TokenKind, T> overrides = const {}])
    : _values = List<T>.filled(TokenKind.values.length, fallback) {
    for (final entry in overrides.entries) {
      _values[entry.key.index] = entry.value;
    }
  }

  /// Creates a table by evaluating [build] once for each [TokenKind].
  TokenTable.generate(T Function(TokenKind kind) build)
    : _values = List<T>.generate(
        TokenKind.values.length,
        (i) => build(TokenKind.values[i]),
        growable: false,
      );

  TokenTable._(this._values);

  final List<T> _values;

  /// Returns the value mapped to [kind].
  @pragma('vm:prefer-inline')
  T operator [](TokenKind kind) => _values[kind.index];

  /// Returns the value mapped to raw [TokenKind.index] [kindIndex].
  @pragma('vm:prefer-inline')
  T byIndex(int kindIndex) => _values[kindIndex];

  /// Returns a new table copying this table and applying [overrides].
  TokenTable<T> copyWith(Map<TokenKind, T> overrides) {
    final copy = List<T>.of(_values, growable: false);
    for (final entry in overrides.entries) {
      copy[entry.key.index] = entry.value;
    }
    return TokenTable<T>._(copy);
  }
}

/// A materialized piece of source text paired with its [TokenKind].
final class Token {
  /// Creates a token of [kind] spanning [text].
  const Token(this.kind, this.text);

  /// The classification of [text].
  final TokenKind kind;

  /// The token text without any trailing line break.
  final String text;

  @override
  bool operator ==(Object other) =>
      other is Token && other.kind == kind && other.text == text;

  @override
  int get hashCode => Object.hash(kind, text);

  @override
  String toString() => '${kind.name}${jsonEncode(text)}';
}

/// Maximum number of UTF-16 code units lexed on a single line.
///
/// Anything beyond this length is left as plain text, keeping every token end
/// offset within the 24-bit payload of [PackedToken].
const maxTokenizedLineLength = 65536;

/// One token on a line packed into a single 32-bit unsigned integer:
/// `(end << 8) | kind.index`.
///
/// The token's start offset is the previous token's [end], or `0` for the
/// first token on the line.
extension type const PackedToken._(int word) {
  /// Packs a token of [kind] ending at UTF-16 offset [end].
  PackedToken(int end, TokenKind kind) : this._((end << 8) | kind.index);

  /// Wraps an already-packed 32-bit token [word].
  const PackedToken.fromWord(int word) : this._(word);

  /// The exclusive UTF-16 end offset of this token within its line.
  int get end => word >>> 8;

  /// The raw numeric index of this token's [TokenKind].
  int get kindIndex => word & 0xFF;

  /// The [TokenKind] of this token.
  TokenKind get kind => TokenKind.values[word & 0xFF];

  /// The raw 32-bit packed integer value.
  int get raw => word;
}

/// A zero-copy view of one line's packed tokens inside a shared [arena].
///
/// Tokens are stored strictly in ascending end-offset order with no empty
/// tokens and no two adjacent tokens of the same kind. Any trailing text after
/// [lastEnd] is implicitly [TokenKind.plain] and occupies zero words.
final class LineTokens {
  /// Creates a view over [count] packed words in [arena] starting at [offset].
  const LineTokens(this.arena, this.offset, this.count);

  /// An empty token view representing a wholly plain or empty line.
  static final empty = LineTokens(Uint32List(0), 0, 0);

  /// Backing typed array shared with other lines.
  final Uint32List arena;

  /// Index of the first token word in [arena].
  final int offset;

  /// Number of explicit token words (trailing plain text excluded).
  final int count;

  /// Exclusive end offset of token [i].
  @pragma('vm:prefer-inline')
  int tokenEnd(int i) => arena[offset + i] >>> 8;

  /// Inclusive start offset of token [i].
  @pragma('vm:prefer-inline')
  int tokenStart(int i) => i == 0 ? 0 : arena[offset + i - 1] >>> 8;

  /// Numeric [TokenKind.index] of token [i].
  @pragma('vm:prefer-inline')
  int tokenKindIndex(int i) => arena[offset + i] & 0xFF;

  /// The [TokenKind] of token [i].
  @pragma('vm:prefer-inline')
  TokenKind tokenKind(int i) => TokenKind.values[arena[offset + i] & 0xFF];

  /// End offset of the last explicit token, or `0` when [count] is zero.
  int get lastEnd => count == 0 ? 0 : arena[offset + count - 1] >>> 8;

  /// Returns the index of the token covering [codeUnitOffset] in O(log count),
  /// or [count] if it falls in the implicit plain tail.
  int tokenAt(int codeUnitOffset) {
    var low = 0;
    var high = count;
    while (low < high) {
      final mid = (low + high) >>> 1;
      if ((arena[offset + mid] >>> 8) > codeUnitOffset) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    return low;
  }

  /// Visits each token run covering `[0, lineLength)`.
  ///
  /// When [includePlain] is `false` (the default), [TokenKind.plain] runs are
  /// skipped so callers only receive highlighted spans.
  void forEachRun(
    int lineLength,
    void Function(int start, int end, TokenKind kind) f, {
    bool includePlain = false,
  }) {
    var start = 0;
    for (var i = 0; i < count; i++) {
      final word = arena[offset + i];
      final end = word >>> 8;
      final kindIndex = word & 0xFF;
      if (kindIndex != 0 || includePlain) {
        f(start, end, TokenKind.values[kindIndex]);
      }
      start = end;
    }
    if (includePlain && start < lineLength) {
      f(start, lineLength, TokenKind.plain);
    }
  }

  /// Visits token runs clipped to `[startCol, endCol)` with a zero-closure
  /// [visit] callback using O(log count) binary search for [startCol].
  void visitRuns<S>(
    int lineLength,
    S state,
    LineRunVisitor<S> visit, {
    int startCol = 0,
    int? endCol,
    bool includePlain = false,
  }) {
    final from = startCol < 0 ? 0 : startCol;
    final hasEnd = endCol != null;
    final limit = hasEnd && endCol < lineLength ? endCol : lineLength;
    if (hasEnd && limit <= from) {
      return;
    }
    final low = from == 0 ? 0 : tokenAt(from);
    var pos = low == 0 ? 0 : (arena[offset + low - 1] >>> 8);
    for (var i = low; i < count; i++) {
      final word = arena[offset + i];
      final runEnd = word >>> 8;
      if (hasEnd && pos >= limit) {
        return;
      }
      final kindIndex = word & 0xFF;
      if (kindIndex != 0 || includePlain) {
        final s = pos < from ? from : pos;
        final e = hasEnd && runEnd > limit ? limit : runEnd;
        if (e > s) {
          visit(state, s, e, TokenKind.values[kindIndex]);
        }
      }
      pos = runEnd;
    }
    if (includePlain) {
      final tailStart = pos < from ? from : pos;
      if (tailStart < limit) {
        visit(state, tailStart, limit, TokenKind.plain);
      }
    }
  }

  /// Materializes the tokens of [line] into an unmodifiable list of [Token]s,
  /// including any trailing plain segment.
  List<Token> toTokens(String line) {
    final tokens = <Token>[];
    var start = 0;
    for (var i = 0; i < count; i++) {
      final word = arena[offset + i];
      final end = word >>> 8;
      tokens.add(
        Token(TokenKind.values[word & 0xFF], line.substring(start, end)),
      );
      start = end;
    }
    if (start < line.length) {
      tokens.add(Token(TokenKind.plain, line.substring(start)));
    }
    return List.unmodifiable(tokens);
  }
}
