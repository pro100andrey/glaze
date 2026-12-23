/// Language detection: [detectLanguage].
library;

import 'dart:typed_data';

import '../kernel/language.dart';
import '../kernel/registry.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import 'hints.dart';

/// Which check of [detectLanguage] named the language.
enum DetectionMethod {
  /// The file name or its extension.
  fileName,

  /// The `#!` line at the start of the text.
  firstLine,

  /// What the text says.
  content,
}

/// The answer of [detectLanguage].
final class Detection {
  /// Creates an answer naming [language], found by [method].
  const Detection(this.language, this.method);

  /// The detected language.
  final Language language;

  /// The check that decided.
  final DetectionMethod method;

  @override
  String toString() => 'Detection(${language.name}, ${method.name})';
}

/// The most UTF-16 code units of a text that are read.
const _sampleLimit = 4096;

/// The smallest content score that is an answer.
const _minScore = 14;

/// The smallest part of [_minScore] that must come from typical strings, for a
/// language that has hints.
const _minHintScore = 8;

/// What a certain string or a telling shape adds, past anything that the other
/// strings can reach.
const _certain = 1000;

/// The smallest lead over the best unrelated language that is an answer.
const _minLead = 3;

/// The most that keywords add to the score of a language with hints.
const _keywordCap = 8;

/// Names the language of [text], or answers `null` when nothing fits.
///
/// The [fileName], a name or a path, is asked first, then the `#!` line of
/// [text], both through [registry] ([LanguageRegistry.standard] by default).
/// Then the start of the text, at most 4096 code units, is judged by the
/// strings typical of each language and by the keywords its lexer finds.
/// Prose, lists of numbers, and blank text give no answer, and neither does a
/// text that two unrelated languages fit about as well.
///
/// Only the [candidates] can be the answer; by default they are the languages
/// of [registry]. [Language.plain] and a language named `generic` never are.
///
/// The work is a few milliseconds at most, but is not meant to run on every
/// frame: keep the answer.
///
/// ```dart
/// final found = detectLanguage(pasted);
/// final language = found?.language ?? Language.plain;
/// ```
Detection? detectLanguage(
  String text, {
  String? fileName,
  LanguageRegistry? registry,
  Iterable<Language>? candidates,
}) {
  final languages = registry ?? LanguageRegistry.standard;
  final allowed = <Language>[
    for (final language in candidates ?? languages.all)
      if (!identical(language, Language.plain) && language.name != 'generic')
        language,
  ];
  if (allowed.isEmpty) {
    return null;
  }
  if (fileName != null) {
    final named = languages.byFile(fileName);
    if (named != null && allowed.contains(named)) {
      return Detection(named, DetectionMethod.fileName);
    }
  }
  final sample = detectionSample(text);
  final lineEnd = sample.indexOf('\n');
  final interpreted = languages.byShebang(
    lineEnd < 0 ? sample : sample.substring(0, lineEnd),
  );
  if (interpreted != null && allowed.contains(interpreted)) {
    return Detection(interpreted, DetectionMethod.firstLine);
  }
  final found = _Sample(sample).best(allowed, languages);
  return found == null ? null : Detection(found, DetectionMethod.content);
}

/// The part of [text] that is read: without a byte order mark, at most
/// [_sampleLimit] units, never cut inside a surrogate pair.
///
/// A longer text is cut after a line end, unless that would leave less than
/// half of the limit, as in minified code.
String detectionSample(String text) {
  final start = text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF ? 1 : 0;
  if (text.length <= _sampleLimit) {
    return start == 0 ? text : text.substring(start);
  }
  var end = _sampleLimit;
  while (end > start && text.codeUnitAt(end - 1) != 0x0A) {
    end--;
  }
  // A long last line would leave next to nothing: read into it instead.
  if (end - start < _sampleLimit ~/ 2) {
    final last = text.codeUnitAt(_sampleLimit - 1);
    end = last >= 0xD800 && last < 0xDC00 ? _sampleLimit - 1 : _sampleLimit;
  }
  return text.substring(start, end);
}

/// One text being judged.
final class _Sample {
  _Sample(this.text) {
    _read();
  }

  final String text;

  /// Start and end of every line of [text], without its line break.
  final _bounds = <int>[];

  /// [text] as [LanguageHints] describes it.
  late final _Haystack _plain;

  late final _folded = _Haystack(_plain.text.toLowerCase());

  /// Lines that are neither blank nor a `#` or `//` comment.
  var _lines = 0;

  /// Lines of each [LineShape].
  final _shapes = List<int>.filled(LineShape.values.length, 0);

  /// `- ` list items. They are of [LineShape.mapping] only beside a `name:`
  /// line: a bare list is as likely prose.
  var _items = 0;

  /// Whether the last line that is not indented opens a Makefile rule.
  var _rule = false;

  /// Whether the first line of code is `FROM` or `ARG`, as in a Dockerfile.
  var _based = false;

  /// Whether the text starts with a docstring.
  var _documented = false;

  /// Lines that are indented or hold a character that prose rarely has.
  var _codeLines = 0;

  /// Hashes of the keywords found by the lexer being tried.
  final _seen = Uint32List(_keywordCap);

  void _read() {
    final out = StringBuffer('\n');
    final length = text.length;
    var start = 0;
    // Where the closing line of the open fence starts, or `-1`.
    var fence = -1;
    var comment = false;
    // What ends the open bracket comment or docstring.
    String? closer;
    // The indentation that the open YAML block scalar is deeper than.
    var block = -1;
    while (start <= length) {
      var next = text.indexOf('\n', start);
      if (next < 0) {
        next = length;
      }
      var end = next;
      if (end > start && text.codeUnitAt(end - 1) == 0x0D) {
        end--;
      }
      _bounds
        ..add(start)
        ..add(end);
      // Code between two ``` lines is quoted by a Markdown text, so it says
      // nothing about the language of the text itself.
      if (start < fence) {
        start = next + 1;
        continue;
      }
      if (closer == null && start != fence && text.startsWith('```', start)) {
        _count(LineShape.fence);
        final close = text.indexOf('\n```', next);
        fence = close < 0 ? -1 : close + 1;
      }
      var from = start;
      while (from < end && _isBlank(text.codeUnitAt(from))) {
        from++;
      }
      // The script or prose of a block scalar is quoted by the YAML around it.
      if (block >= 0 && (from == end || from - start > block)) {
        start = next + 1;
        continue;
      }
      block = -1;
      var to = end;
      while (to > from && _isBlank(text.codeUnitAt(to - 1))) {
        to--;
      }
      if (closer != null) {
        if (_contains(from, to, closer)) {
          closer = null;
        }
        from = to;
      } else if (_opensBracketComment(from, to) case final end?) {
        closer = _contains(from, to, end) ? null : end;
        from = to;
      } else if (_lines == 0 && _docstring(from, to) != null) {
        final quotes = _docstring(from, to)!;
        _lines++;
        _documented = true;
        closer = _contains(text.indexOf(quotes, from) + 3, to, quotes)
            ? null
            : quotes;
        from = to;
      } else if (comment) {
        comment = !_closes(from, to);
        from = to;
      } else if (text.startsWith('//', from)) {
        from = to;
      } else if (_opensComment(from, next)) {
        comment = !_closes(from + 2, to);
        from = to;
      }
      if (to > from) {
        out.write(text.substring(from, to));
        _measure(from, to, indented: from > start);
        if (_opensBlock(from, to)) {
          block = from - start;
        }
      }
      out.writeCharCode(0x0A);
      start = next + 1;
    }
    _plain = _Haystack(out.toString());
    if (_based && _isImage()) {
      _count(LineShape.image);
    }
    if (_documented && _isModule()) {
      _count(LineShape.docstring);
    }
    if (_isRecord()) {
      _count(LineShape.record);
    }
    if (_shapes[LineShape.mapping.index] > 0) {
      _shapes[LineShape.mapping.index] += _items;
    }
  }

  /// Whether a block comment starts at [from]. A lone `/*` is a pattern or a
  /// string, unless the comment is closed or goes on with a `*`.
  bool _opensComment(int from, int next) {
    if (!text.startsWith('/*', from)) {
      return false;
    }
    if (text.indexOf('*/', from + 2) >= 0) {
      return true;
    }
    var i = next + 1;
    while (i < text.length && _isBlank(text.codeUnitAt(i))) {
      i++;
    }
    return text.startsWith('*', i);
  }

  bool _closes(int from, int to) => _contains(from, to, '*/');

  bool _contains(int from, int to, String part) {
    final at = text.indexOf(part, from);
    return at >= 0 && at < to;
  }

  /// What closes the bracket comment at [from], `#[==[` of CMake or `--[==[`
  /// of Lua, if one starts there.
  String? _opensBracketComment(int from, int to) {
    final open = text.startsWith('#[', from)
        ? from + 2
        : text.startsWith('--[', from)
        ? from + 3
        : -1;
    if (open < 0) {
      return null;
    }
    var i = open;
    while (i < to && text.codeUnitAt(i) == 0x3D) {
      i++;
    }
    return i < to && text.codeUnitAt(i) == 0x5B
        ? ']${'=' * (i - open)}]'
        : null;
  }

  /// The quotes of the docstring that `[from, to)` opens, if it opens one.
  String? _docstring(int from, int to) {
    final at = text.startsWith('r', from) ? from + 1 : from;
    return text.startsWith('"""', at) ? '"""' : null;
  }

  /// Whether the text goes on as a Dockerfile after its `FROM` or `ARG`.
  bool _isImage() =>
      _plain.count('\nRUN ', 1) > 0 ||
      _plain.count('\nCOPY ', 1) > 0 ||
      _plain.count('\nCMD ', 1) > 0 ||
      _plain.count('\nENV ', 1) > 0 ||
      _plain.count('\nWORKDIR ', 1) > 0 ||
      _plain.count('\nENTRYPOINT ', 1) > 0;

  /// Whether a Python module follows the leading docstring.
  bool _isModule() =>
      (_plain.count('\nimport ', 1) > 0 ||
          _plain.count('\nfrom ', 1) > 0 ||
          _plain.count('\ndef ', 1) > 0 ||
          _plain.count('__all__', 1) > 0) &&
      _plain.count('\nend\n', 1) == 0 &&
      _plain.count('\nusing ', 1) == 0;

  /// Whether `[from, to)` is `name: |`, `- >-`, or the like.
  bool _opensBlock(int from, int to) {
    var i = to - 1;
    if (i > from &&
        (text.codeUnitAt(i) == 0x2D || text.codeUnitAt(i) == 0x2B)) {
      i--;
    }
    final mark = text.codeUnitAt(i);
    if (mark != 0x7C && mark != 0x3E || i - from < 2) {
      return false;
    }
    if (text.codeUnitAt(i - 1) != 0x20) {
      return false;
    }
    final before = text.codeUnitAt(i - 2);
    if (before == 0x2D) {
      return i - 2 == from;
    }
    if (before != 0x3A) {
      return false;
    }
    var at = text.startsWith('- ', from) ? from + 2 : from;
    while (at < i - 2) {
      final c = text.codeUnitAt(at++);
      if (!_isWord(c) && c != 0x2D && c != 0x2E) {
        return false;
      }
    }
    return true;
  }

  /// Whether the text opens like a JSON object or array of objects and goes on
  /// with quoted keys, on one line or many.
  bool _isRecord() {
    var i = 1;
    final plain = _plain.text;
    var braces = 0;
    var object = false;
    while (i < plain.length) {
      final c = plain.codeUnitAt(i);
      if (c == 0x7B) {
        object = true;
      } else if (c != 0x5B && c != 0x0A && !_isBlank(c)) {
        break;
      }
      if (++braces > 8) {
        return false;
      }
      i++;
    }
    return object &&
        i < plain.length &&
        plain.codeUnitAt(i) == 0x22 &&
        _plain.count('":', 3) == 3 &&
        _plain.count(';\n', 1) == 0;
  }

  /// Counts the line `[from, to)`, which is not blank.
  void _measure(int from, int to, {required bool indented}) {
    if (!indented &&
        (text.startsWith('<template', from) ||
            text.startsWith('<script setup', from))) {
      _count(LineShape.component);
    }
    if (!indented) {
      _rule = _isRule(from, to);
    } else if (_rule && text.codeUnitAt(_bounds[_bounds.length - 2]) == 0x09) {
      _count(LineShape.recipe);
    }
    final first = text.codeUnitAt(from);
    if (first == 0x23 || text.startsWith('//', from)) {
      return;
    }
    if (_lines == 0 &&
        (text.startsWith('FROM ', from) || text.startsWith('ARG ', from))) {
      _based = true;
    }
    _lines++;
    final last = text.codeUnitAt(to - 1);
    final closed = last == 0x3B; // ;
    final open = last == 0x7B || last == 0x2C || last == 0x28;
    if (indented || closed || open || last == 0x7D || _hasCodeUnit(from, to)) {
      _codeLines++;
    }
    if (first == 0x2D && to - from > 1 && text.codeUnitAt(from + 1) == 0x20) {
      _items++;
      return;
    }
    var i = from;
    var exported = false;
    if (text.startsWith('export ', from)) {
      exported = true;
      i += 7;
    }
    final nameStart = i;
    var upper = true;
    while (i < to) {
      final c = text.codeUnitAt(i);
      if (!_isWord(c) && c != 0x2D && c != 0x2E) {
        break;
      }
      upper = upper && !(c >= 0x61 && c <= 0x7A);
      i++;
    }
    if (i == nameStart) {
      return;
    }
    final nameEnd = i;
    while (i < to && _isBlank(text.codeUnitAt(i))) {
      i++;
    }
    if (i >= to) {
      return;
    }
    final c = text.codeUnitAt(i);
    if (c == 0x3A && !exported) {
      if (i + 1 == to) {
        _count(LineShape.mapping);
      } else if (_isBlank(text.codeUnitAt(i + 1))) {
        if (closed) {
          _count(LineShape.declaration);
        } else if (!open) {
          _count(LineShape.mapping);
        }
      }
    } else if (c == 0x3D && !closed && !open) {
      final shell =
          upper && i == nameEnd && i + 1 < to && text.codeUnitAt(i + 1) == 0x27;
      if (upper && i == nameEnd) {
        _count(shell ? LineShape.shellValue : LineShape.environment);
      }
      if (!exported && !shell) {
        _count(LineShape.assignment);
      }
    }
  }

  /// Whether `[from, to)` is `target:` or `target: prerequisites`.
  bool _isRule(int from, int to) {
    var i = from;
    while (i < to) {
      final c = text.codeUnitAt(i);
      // . - / % $ ( )
      if (!_isWord(c) &&
          c != 0x2E &&
          c != 0x2D &&
          c != 0x2F &&
          c != 0x25 &&
          c != 0x24 &&
          c != 0x28 &&
          c != 0x29) {
        break;
      }
      i++;
    }
    final name = i - from;
    while (i < to && _isBlank(text.codeUnitAt(i))) {
      i++;
    }
    if (name == 0 || i >= to || text.codeUnitAt(i) != 0x3A) {
      return false;
    }
    final last = text.codeUnitAt(to - 1);
    return last != 0x7B &&
        last != 0x3B &&
        !(i + 1 < to && text.codeUnitAt(i + 1) == 0x3D) &&
        !text.startsWith('public', from) &&
        !text.startsWith('private', from) &&
        !text.startsWith('protected', from) &&
        !text.startsWith('default', from) &&
        !text.startsWith('else', from);
  }

  void _count(LineShape shape) => _shapes[shape.index]++;

  bool _hasCodeUnit(int from, int to) {
    for (var i = from; i < to; i++) {
      final c = text.codeUnitAt(i);
      // = { } < > | [ ] `
      if (c == 0x3D ||
          c == 0x7B ||
          c == 0x7D ||
          c == 0x3C ||
          c == 0x3E ||
          c == 0x7C ||
          c == 0x5B ||
          c == 0x5D ||
          c == 0x60) {
        return true;
      }
    }
    return false;
  }

  /// The candidate with the highest score of at least [_minScore], or `null`.
  ///
  /// Of equal scores the earlier candidate wins, but a language never wins a
  /// tie against its [LanguageHints.base].
  Language? best(List<Language> candidates, LanguageRegistry registry) {
    if (_lines == 0) {
      return null;
    }
    final states = StateTable();
    final scanner = TokenScanner('', states, registry);
    final names = {for (final language in candidates) language.name};
    Language? best;
    var bestScore = _minScore - 1;
    // The best score of a language that is not related to [best].
    var runnerUp = 0;
    for (final language in candidates) {
      final hints = languageHints[language.name];
      var score = 0;
      if (hints != null) {
        if (!_hasOwnSign(hints, names)) {
          continue;
        }
        score = _hintScore(hints);
        // Keywords cannot lift it near the best one, so the lexer can rest.
        if (score < _minHintScore ||
            score + _keywordCap <= bestScore - _minLead) {
          continue;
        }
        score += _keywords(language, scanner);
      } else if (_codeLines * 3 >= _lines) {
        // Without hints, four different keywords are the least that counts.
        final keywords = _keywords(language, scanner);
        score = keywords < 4 ? 0 : keywords * 3;
      }
      final related = best != null && _related(best.name, language.name);
      final wins =
          score > bestScore ||
          (score == bestScore &&
              best != null &&
              languageHints[best.name]?.base == language.name);
      if (wins) {
        if (best != null && !related) {
          runnerUp = bestScore;
        }
        best = language;
        bestScore = score;
      } else if (score > runnerUp && !related) {
        runnerUp = score;
      }
    }
    return bestScore - runnerUp < _minLead ? null : best;
  }

  /// Whether one of the two languages extends the other.
  static bool _related(String a, String b) => _extends(a, b) || _extends(b, a);

  static bool _extends(String name, String base) {
    for (var h = languageHints[name]; h != null; h = languageHints[h.base]) {
      if (h.base == base) {
        return true;
      }
    }
    return false;
  }

  /// Whether a language that extends another shows something of its own, which
  /// it must when what it extends is a candidate too.
  bool _hasOwnSign(LanguageHints hints, Set<String> names) {
    if (hints.ruledOutBy.any((hint) => _plain.count(hint, 1) > 0) &&
        names.contains(hints.base)) {
      return false;
    }
    if (hints.needs.isNotEmpty &&
        !hints.needs.any((hint) => _plain.count(hint, 1) > 0) &&
        names.contains(hints.base)) {
      return false;
    }
    if (!names.contains(hints.base)) {
      return true;
    }
    final proof = languageHints[hints.proof];
    if (proof != null && _own(proof) < 10) {
      return false;
    }
    return _own(hints) > 0 ||
        hints.shape == LineShape.component &&
            _shapes[LineShape.component.index] > 0;
  }

  /// The score of the certain, sure, and likely strings of [hints] alone.
  int _own(LanguageHints hints) {
    final plain = hints.caseless ? _folded : _plain;
    var score = 0;
    for (final hint in hints.certain) {
      score += _weight(plain, hint, 10);
    }
    for (final hint in hints.sure) {
      score += _weight(plain, hint, 10);
    }
    for (final hint in hints.likely) {
      score += _weight(plain, hint, 5);
    }
    return score;
  }

  /// What the typical strings and the shape of the lines say for [hints].
  int _hintScore(LanguageHints hints) {
    final plain = hints.caseless ? _folded : _plain;
    var score = 0;
    var rank = 0;
    for (LanguageHints? h = hints; h != null; h = languageHints[h.base]) {
      score += _own(h);
      if (h.rank > rank && h.certain.any((hint) => plain.count(hint, 1) > 0)) {
        rank = h.rank;
      }
    }
    final shape = hints.shape;
    if (shape != null) {
      final count = _shapes[shape.index];
      switch (shape) {
        case LineShape.recipe ||
            LineShape.record ||
            LineShape.fence ||
            LineShape.component ||
            LineShape.docstring ||
            LineShape.image:
          // Code in braces has labels with tabbed lines under them too.
          if (count > 0 &&
              (shape != LineShape.recipe || plain.count('{\n', 1) == 0)) {
            rank = rank < hints.rank ? hints.rank : rank;
            score += 20;
          }
        case LineShape.mapping ||
            LineShape.shellValue ||
            LineShape.assignment ||
            LineShape.environment ||
            LineShape.declaration:
          final share = _lines > 1 ? count * 100 ~/ _lines : 0;
          // Assignments are everywhere in code, so most lines must be one.
          if (share >= (shape == LineShape.declaration ? 30 : 60)) {
            score += share * 3 ~/ 10;
          }
      }
    }
    // Weak strings only support something better.
    if (score == 0) {
      return 0;
    }
    score += rank * _certain;
    for (LanguageHints? h = hints; h != null; h = languageHints[h.base]) {
      for (final hint in h.weak) {
        score += _weight(plain, hint, 2);
      }
    }
    for (final hint in hints.never) {
      if (plain.count(hint, 1) > 0) {
        score -= 8;
      }
    }
    return score;
  }

  /// [weight] for the first place [hint] is found and half of it for each of
  /// the next two.
  static int _weight(_Haystack plain, String hint, int weight) {
    final found = plain.count(hint, 3);
    return found == 0 ? 0 : weight + (found - 1) * (weight ~/ 2);
  }

  /// How many different keywords the lexer of [language] finds, up to
  /// [_keywordCap].
  int _keywords(Language language, TokenScanner scanner) {
    final lexer = language.lexer;
    var state = StateId.root;
    var found = 0;
    for (var line = 0; line < _bounds.length; line += 2) {
      final start = _bounds[line];
      scanner.resetRange(text, start, _bounds[line + 1], first: line == 0);
      state = lexer.lexLine(scanner, state);
      final tokens = scanner.packed;
      var from = 0;
      for (var i = 0; i < tokens.count; i++) {
        final to = tokens.tokenEnd(i);
        if (tokens.tokenKindIndex(i) == TokenKind.keyword.index) {
          var hash = 0;
          for (var at = start + from; at < start + to; at++) {
            hash = (hash * 31 + text.codeUnitAt(at)) & 0x3FFFFFF;
          }
          var known = 0;
          while (known < found && _seen[known] != hash) {
            known++;
          }
          if (known == found) {
            _seen[found++] = hash;
            if (found == _keywordCap) {
              return found;
            }
          }
        }
        from = to;
      }
    }
    return found;
  }
}

/// A text of hints with the places of every ASCII character in it, so that a
/// hint is only compared where its rarest character stands.
final class _Haystack {
  _Haystack(this.text) : _next = Int32List(text.length) {
    for (var i = text.length - 1; i >= 0; i--) {
      final c = text.codeUnitAt(i);
      if (c < 128) {
        _next[i] = _first[c] - 1;
        _first[c] = i + 1;
        _counts[c]++;
      }
    }
  }

  /// Starts and ends with `\n`.
  final String text;

  /// One past the first place of each character, or zero.
  final _first = Int32List(128);

  /// The next place of the character at each offset, or `-1`.
  final Int32List _next;

  final _counts = Int32List(128);

  /// How often the ASCII [hint] is found not inside a longer word, up to
  /// [limit].
  int count(String hint, int limit) {
    final length = hint.length;
    var pivot = 0;
    var rarest = _counts[hint.codeUnitAt(0)];
    for (var i = 1; i < length && rarest > 0; i++) {
      final n = _counts[hint.codeUnitAt(i)];
      if (n < rarest) {
        rarest = n;
        pivot = i;
      }
    }
    final wordStart = _isWord(hint.codeUnitAt(0));
    // A hint that ends with `_` is the start of a longer name.
    final last = hint.codeUnitAt(length - 1);
    final wordEnd = _isWord(last) && last != 0x5F;
    var found = 0;
    var at = _first[hint.codeUnitAt(pivot)] - 1;
    while (at >= 0 && found < limit) {
      final start = at - pivot;
      // [text] starts and ends with `\n`, so a word has both neighbors.
      if (start >= 0 &&
          text.startsWith(hint, start) &&
          !(wordStart && _isWord(text.codeUnitAt(start - 1))) &&
          !(wordEnd && _isWord(text.codeUnitAt(start + length)))) {
        found++;
      }
      at = _next[at];
    }
    return found;
  }
}

bool _isBlank(int c) => c == 0x20 || c == 0x09;

bool _isWord(int c) =>
    c >= 0x61 && c <= 0x7A ||
    c >= 0x41 && c <= 0x5A ||
    c >= 0x30 && c <= 0x39 ||
    c == 0x5F;
