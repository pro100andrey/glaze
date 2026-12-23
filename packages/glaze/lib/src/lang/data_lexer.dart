/// A lexer made from data alone: [DataLexer].
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// The delimiters of one form of string of a [DataLexer].
final class StringDelimiter {
  /// Creates a string that [open] starts and [close] ends; [close] is [open]
  /// when it is not given.
  const StringDelimiter(
    this.open, {
    String? close,
    this.multiline = false,
    this.raw = false,
  }) : close = close ?? open;

  /// The marker that starts the string, of one or more units.
  final String open;

  /// The marker that ends the string.
  final String close;

  /// Whether the string may go on over lines. Otherwise it ends at the end of
  /// its line, closed or not.
  final bool multiline;

  /// Whether the escape character is a character like any other here.
  final bool raw;
}

/// A lexer for a language that is described by word lists, comment markers,
/// string delimiters, and an escape character, with no subclass.
///
/// ```dart
/// final lexer = DataLexer(
///   words: {TokenKind.keyword: ['let', 'if', 'else']},
///   lineComments: ['--'],
///   strings: [StringDelimiter("'")],
/// );
/// final demoLanguage = lexer.toLanguage(name: 'demo', extensions: ['demo']);
/// ```
///
/// Numbers, operators, and brackets need no data. A name is letters, digits,
/// `_`, all characters outside ASCII, and the `wordCharacters`.
///
/// Markers are compared by code units, in their letter case. One is looked for
/// where a token starts, so not inside a name; a marker that starts outside
/// ASCII also ends a name. Where two markers fit, the longer one wins. A marker
/// that ends with an ASCII letter, digit, or `_` does not fit the start of a
/// longer name: `rem` is not found in `remove`.
///
/// A language that needs more than this needs a [Lexer] of its own.
final class DataLexer extends Lexer {
  /// Creates a lexer, and throws an [ArgumentError] that names the value if
  /// the data cannot work.
  ///
  /// [words] gives the words of each kind. A word is in one kind, and it must
  /// be a name as described above. [caseless] lets words, not markers, match
  /// in any case of their ASCII letters.
  ///
  /// [lineComments] comment out the rest of a line. A marker that starts with
  /// `//` does not start right after `:`, so that `https://` is no comment.
  /// [blockComments] go on over lines, and hold each other if [nestedComments]
  /// is set.
  ///
  /// [escape] is one code unit, or `null` for none. [wordCharacters] are
  /// further units of names, such as `-`, `$` or `@`. If [functionCalls] is
  /// set, a name before `(` that is in no list is a function.
  factory DataLexer({
    Map<TokenKind, Iterable<String>> words = const {},
    bool caseless = false,
    List<String> lineComments = const [],
    List<({String open, String close})> blockComments = const [],
    bool nestedComments = false,
    List<StringDelimiter> strings = const [],
    String? escape = r'\',
    String wordCharacters = '',
    bool functionCalls = true,
  }) {
    final wordStop = _wordStopTable(wordCharacters);
    final escapeUnit = _escapeUnit(escape);

    final ascii = List<List<_Marker>?>.filled(128, null);
    final other = <int, List<_Marker>>{};
    final opens = <String, _Marker>{};
    void add(String text, String name, int role, int index) {
      _checkMarker(text, name);
      final first = text.codeUnitAt(0);
      if (first == chSpace || first == chTab) {
        throw ArgumentError.value(text, name, 'a marker starts with no blank');
      }
      if (opens.containsKey(text)) {
        throw ArgumentError.value(text, name, 'this marker is used twice');
      }
      final marker = opens[text] = _Marker(text, role, index);
      (first < 128 ? ascii[first] ??= [] : other.putIfAbsent(first, () => []))
        ..add(marker)
        ..sort((a, b) => b.text.length - a.text.length);
    }

    for (var i = 0; i < lineComments.length; i++) {
      add(lineComments[i], 'lineComments', _lineRole, i);
    }
    for (var i = 0; i < blockComments.length; i++) {
      add(blockComments[i].open, 'blockComments', _blockRole, i);
      _checkMarker(blockComments[i].close, 'blockComments');
    }
    for (var i = 0; i < strings.length; i++) {
      final string = strings[i];
      add(string.open, 'strings', _stringRole, i);
      _checkMarker(string.close, 'strings');
      if (!string.raw && string.close.codeUnitAt(0) == escapeUnit) {
        throw ArgumentError.value(
          string.close,
          'strings',
          'a string that is not raw cannot end with the escape character',
        );
      }
    }

    final tags = <String, int>{};
    final narrow = <String, int>{};
    final wide = <int, List<(String, int)>>{};
    for (final MapEntry(key: kind, value: list) in words.entries) {
      for (final word in list) {
        _checkWord(word, wordStop, opens.values, caseless: caseless);
        final key = caseless ? _foldAll(word) : word;
        final tag = kind.index + 1;
        final before = tags[key];
        if (before != null) {
          if (before != tag) {
            throw ArgumentError.value(word, 'words', 'a word of two kinds');
          }
          continue;
        }
        tags[key] = tag;
        if (key.length <= 255 && key.codeUnits.every((c) => c < 128)) {
          narrow[key] = tag;
        } else {
          wide.putIfAbsent(key.length, () => []).add((key, tag));
        }
      }
    }

    final quotes = StringBuffer();
    for (final string in strings) {
      if (string.open.length == 1 && string.open == string.close) {
        quotes.write(string.open);
      }
    }

    return DataLexer._(
      WordTable.of(narrow, caseless: caseless),
      wide.isEmpty ? null : wide,
      caseless,
      ascii,
      other.isEmpty ? null : other,
      List.of(blockComments, growable: false),
      nestedComments,
      List.of(strings, growable: false),
      escapeUnit,
      wordStop,
      _skipStopTable(opens.values, wordStop),
      functionCalls,
      EditingData(
        lineComment: lineComments.isEmpty ? null : lineComments.first,
        blockComment: blockComments.isEmpty ? null : blockComments.first,
        quotes: quotes.toString(),
      ),
    );
  }

  DataLexer._(
    this._words,
    this._wideWords,
    this._caseless,
    this._ascii,
    this._other,
    this._blocks,
    this._nested,
    this._strings,
    this._escape,
    this._wordStop,
    this._skipStop,
    this._functionCalls,
    this.editing,
  );

  /// The words that fit a [WordTable], tagged with their kind's index + 1.
  final WordTable _words;

  /// The other words by length: outside ASCII, or very long.
  final Map<int, List<(String, int)>>? _wideWords;
  final bool _caseless;

  /// The markers by their first unit, longest first.
  final List<List<_Marker>?> _ascii;
  final Map<int, List<_Marker>>? _other;
  final List<({String open, String close})> _blocks;
  final bool _nested;
  final List<StringDelimiter> _strings;
  final int _escape;

  /// `0` for the ASCII units of names, `1` for the others.
  final Uint8List _wordStop;

  /// The units that [skipLine] has to look at, or `null` if it has to read
  /// every token.
  final Uint8List? _skipStop;
  final bool _functionCalls;

  /// The first line comment and block comment markers of the data, and its
  /// quotes of one unit, for an editor.
  final EditingData editing;

  /// A [Language] with this lexer and its [editing] data; the other arguments
  /// are those of [Language.new].
  Language toLanguage({
    required String name,
    List<String> aliases = const [],
    List<String> extensions = const [],
    List<String> fileNames = const [],
    List<String> filePrefixes = const [],
    List<String> interpreters = const [],
  }) => Language(
    name: name,
    lexer: this,
    aliases: aliases,
    extensions: extensions,
    fileNames: fileNames,
    filePrefixes: filePrefixes,
    interpreters: interpreters,
    editing: editing,
  );

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state], skip: false));

  @override
  StateId skipLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state], skip: true));

  LexStateNode? _lex(
    TokenScanner s,
    LexStateNode? frame, {
    required bool skip,
  }) {
    if (frame != null) {
      final open = frame.mode == _inString
          ? _stringBody(s, frame.flags)
          : _commentBody(
              s,
              frame.flags % _blocks.length,
              frame.flags ~/ _blocks.length,
            );
      if (open != null) {
        return open;
      }
    }
    final stop = skip ? _skipStop : null;
    while (!s.atEnd) {
      if (stop != null) {
        s.advance(s.scanOutsideTable(stop) - s.pos);
        if (s.atEnd) {
          break;
        }
      }
      final c = s.current;
      final marker = _match(s, s.pos, c);
      if (marker != null) {
        if (marker.role == _lineRole) {
          s.emitRest(TokenKind.comment);
          break;
        }
        final LexStateNode? open;
        if (marker.role == _blockRole) {
          s.emitLength(TokenKind.comment, marker.text.length);
          open = _commentBody(s, marker.index, 1);
        } else {
          s.emitLength(TokenKind.string, marker.text.length);
          open = _stringBody(s, marker.index);
        }
        if (open != null) {
          return open;
        }
      } else if (c == chSpace || c == chTab) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (isDigitUnit(c) || c == chDot && isDigitUnit(s.peek(1))) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (_isNameUnit(c) &&
          // `-1` is a sign and a number even where `-` is part of names.
          !((c == chMinus || c == chPlus) && isDigitUnit(s.peek(1)))) {
        _name(s, skip: skip);
      } else if (c == chOpenParen ||
          c == chCloseParen ||
          c == chOpenBrace ||
          c == chCloseBrace) {
        if (s.balance()) {
          break;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0) {
        if ((c == chOpenBracket || c == chCloseBracket) && s.balance()) {
          break;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chSlash && s.peek(-1) == chColon) {
        // The `//` of a URL, as a whole: its second `/` starts no comment.
        s.emit(TokenKind.operator, s.scanRunOf(chSlash));
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    return null;
  }

  @pragma('vm:prefer-inline')
  bool _isNameUnit(int unit) =>
      unit >= 128 || unit >= 0 && _wordStop[unit] == 0;

  /// The marker that starts at [at], where the unit is [unit].
  _Marker? _match(TokenScanner s, int at, int unit) {
    final markers = unit < 128 ? _ascii[unit] : _other?[unit];
    if (markers == null) {
      return null;
    }
    for (var i = 0; i < markers.length; i++) {
      final marker = markers[i];
      final end = at + marker.text.length;
      if (s.startsWithAt(marker.text, at) &&
          !(marker.bounded && _isNameUnit(s.unitAt(end))) &&
          !(marker.isSlashComment && at > 0 && s.unitAt(at - 1) == chColon)) {
        return marker;
      }
    }
    return null;
  }

  void _name(TokenScanner s, {required bool skip}) {
    final from = s.pos;
    final end = _other == null
        ? s.scanOutsideTable(_wordStop, from + 1)
        : _nameEndBeforeMarker(s, from + 1);
    if (skip) {
      s.advance(end - from);
      return;
    }
    var tag = s.lookupRange(_words, from, end);
    if (tag == 0 && _wideWords != null) {
      tag = _wideTag(s, from, end);
    }
    if (tag != 0) {
      s.emit(TokenKind.values[tag - 1], end);
      return;
    }
    // Units of `wordCharacters` alone, as the `-` of `a - (b)`, are no name.
    var i = from;
    while (i < end && !isIdentPartUnit(s.unitAt(i))) {
      i++;
    }
    if (i == end) {
      final c = s.current;
      final operator = c < 128 && (asciiFlags[c] & charCOp) != 0;
      s.emit(operator ? TokenKind.operator : TokenKind.plain, end);
      return;
    }
    final call = _functionCalls && s.unitAt(s.skipBlanks(end)) == chOpenParen;
    s.emit(call ? TokenKind.function : TokenKind.plain, end);
  }

  /// The end of a name that a marker outside ASCII may cut short. It reads no
  /// further than that marker, or a line of them would take quadratic time.
  int _nameEndBeforeMarker(TokenScanner s, int from) {
    var i = from;
    while (i < s.length) {
      final unit = s.unitAt(i);
      if (!_isNameUnit(unit) || unit >= 128 && _match(s, i, unit) != null) {
        break;
      }
      i++;
    }
    return i;
  }

  int _wideTag(TokenScanner s, int from, int to) {
    final words = _wideWords![to - from];
    if (words != null) {
      for (var i = 0; i < words.length; i++) {
        final (word, tag) = words[i];
        if (_caseless ? s.hasLowerAt(word, from) : s.startsWithAt(word, from)) {
          return tag;
        }
      }
    }
    return 0;
  }

  /// Reads a comment from inside, [depth] of them being open, and returns the
  /// frame of one that goes on past the line.
  LexStateNode? _commentBody(TokenScanner s, int index, int depth) {
    final (:open, :close) = _blocks[index];
    final openUnit = _nested ? open.codeUnitAt(0) : -1;
    final closeUnit = close.codeUnitAt(0);
    var level = depth;
    var i = s.pos;
    while (true) {
      final at = s.scanUntil2(closeUnit, openUnit, i);
      if (at >= s.length) {
        break;
      }
      final opens = _nested && s.startsWithAt(open, at);
      if (s.startsWithAt(close, at) && !(opens && open.length > close.length)) {
        i = at + close.length;
        if (--level == 0) {
          s.emit(TokenKind.comment, i);
          return null;
        }
      } else if (opens) {
        level++;
        i = at + open.length;
      } else {
        i = at + 1;
      }
    }
    s.emitRest(TokenKind.comment);
    if (level > StateTable.maxDepth) {
      level = StateTable.maxDepth;
    }
    return s.states.node(_inComment, flags: level * _blocks.length + index);
  }

  /// Reads a string from inside and returns the frame of one that goes on past
  /// the line.
  LexStateNode? _stringBody(TokenScanner s, int index) {
    final string = _strings[index];
    final close = string.close;
    final closeUnit = close.codeUnitAt(0);
    final escape = string.raw ? -1 : _escape;
    var i = s.pos;
    while (true) {
      final at = s.scanUntil2(closeUnit, escape, i);
      if (at >= s.length) {
        break;
      }
      if (s.unitAt(at) == escape) {
        s
          ..emit(TokenKind.string, at)
          ..emit(
            TokenKind.escape,
            at + 1 < s.length ? s.characterEnd(at + 1) : s.length,
          );
        i = s.pos;
      } else if (s.startsWithAt(close, at)) {
        s.emit(TokenKind.string, at + close.length);
        return null;
      } else {
        i = at + 1;
      }
    }
    s.emitRest(TokenKind.string);
    return string.multiline ? s.states.node(_inString, flags: index) : null;
  }
}

const _inComment = 1; // flags: depth * block comment count + index
const _inString = 2; // flags: index of the delimiter

const _lineRole = 0;
const _blockRole = 1;
const _stringRole = 2;

/// An opening marker and what it opens.
final class _Marker {
  _Marker(this.text, this.role, this.index)
    : bounded = isAsciiIdentPartUnit(text.codeUnitAt(text.length - 1)),
      isSlashComment = role == _lineRole && text.startsWith('//');

  final String text;
  final int role;
  final int index;

  /// Whether no name may go on right after the marker.
  final bool bounded;
  final bool isSlashComment;
}

String _foldAll(String word) =>
    String.fromCharCodes([for (final c in word.codeUnits) foldAscii(c)]);

bool _isWellFormed(String text) {
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c >= 0xD800 && c < 0xDC00 && i + 1 < text.length) {
      final next = text.codeUnitAt(i + 1);
      if (next >= 0xDC00 && next < 0xE000) {
        i++;
        continue;
      }
    }
    if (c >= 0xD800 && c < 0xE000) {
      return false;
    }
  }
  return true;
}

void _checkMarker(String marker, String name) {
  final String? fault;
  if (marker.isEmpty) {
    fault = 'a marker is not empty';
  } else if (marker.contains('\n') || marker.contains('\r')) {
    fault = 'a marker has no line break';
  } else if (!_isWellFormed(marker)) {
    fault = 'a marker has no half of a surrogate pair';
  } else {
    return;
  }
  throw ArgumentError.value(marker, name, fault);
}

int _escapeUnit(String? escape) {
  if (escape == null) {
    return -1;
  }
  final unit = escape.length == 1 ? escape.codeUnitAt(0) : -1;
  if (unit <= chSpace || unit >= 0xD800 && unit < 0xE000) {
    throw ArgumentError.value(
      escape,
      'escape',
      'the escape character is one code unit and no blank',
    );
  }
  return unit;
}

Uint8List _wordStopTable(String wordCharacters) {
  final table = Uint8List(128);
  for (var c = 0; c < 128; c++) {
    table[c] = isAsciiIdentPartUnit(c) ? 0 : 1;
  }
  for (final c in wordCharacters.codeUnits) {
    if (c <= chSpace) {
      throw ArgumentError.value(
        wordCharacters,
        'wordCharacters',
        'a blank or a line break is no part of a word',
      );
    }
    if (c < 128) {
      table[c] = 0;
    }
  }
  return table;
}

/// Throws unless a name of a line can equal [word].
void _checkWord(
  String word,
  Uint8List wordStop,
  Iterable<_Marker> markers, {
  required bool caseless,
}) {
  Never refuse(String fault) => throw ArgumentError.value(word, 'words', fault);

  if (word.isEmpty) {
    refuse('a word is not empty');
  }
  if (!_isWellFormed(word)) {
    refuse('a word has no half of a surrogate pair');
  }
  for (final c in word.codeUnits) {
    if (c < 128 && wordStop[c] != 0) {
      refuse(
        c <= chSpace
            ? 'a word has no blank and no line break'
            : 'a word has only letters, digits, `_` and wordCharacters',
      );
    }
  }
  final first = word.codeUnitAt(0);
  if (isDigitUnit(first) ||
      (first == chDot || first == chMinus || first == chPlus) &&
          word.length > 1 &&
          isDigitUnit(word.codeUnitAt(1))) {
    refuse('this is read as a number');
  }
  for (final marker in markers) {
    final text = marker.text;
    // A marker has its case, so another spelling of the word may pass it.
    if (caseless && text.codeUnits.any(isAlphaUnit)) {
      continue;
    }
    final at = word.indexOf(text);
    // Past its start, only a marker outside ASCII is found in a name.
    if (at < 0 || at > 0 && text.codeUnitAt(0) < 128) {
      continue;
    }
    if (!(marker.bounded && at + text.length < word.length)) {
      refuse('the marker $text is read first');
    }
  }
}

/// The table of [DataLexer.skipLine]: it may jump to the next of these units
/// only if no marker can start inside a name or a number.
Uint8List? _skipStopTable(Iterable<_Marker> markers, Uint8List wordStop) {
  final table = Uint8List(128);
  for (final unit in const [
    chOpenParen,
    chCloseParen,
    chOpenBrace,
    chCloseBrace,
    chOpenBracket,
    chCloseBracket,
  ]) {
    table[unit] = 1;
  }
  for (final marker in markers) {
    final text = marker.text;
    final first = text.codeUnitAt(0);
    if (first >= 128 || wordStop[first] == 0 || first == chDot) {
      return null;
    }
    // The sign of the exponent in `1e-5`.
    if ((first == chMinus || first == chPlus) &&
        (text.length == 1 || isDigitUnit(text.codeUnitAt(1)))) {
      return null;
    }
    table[first] = 1;
  }
  return table;
}
