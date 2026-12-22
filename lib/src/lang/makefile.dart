/// Makefile language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// GNU and BSD Makefiles: comments, directives, assignments, rules with
/// targets/prerequisites, `define`/`endef`, variables, and recipe lines
/// delegated to Bash via [TokenScanner.registry].
const makefileLanguage = Language(
  name: 'makefile',
  aliases: ['make', 'mk'],
  extensions: ['mk', 'mak'],
  fileNames: ['makefile', 'gnumakefile', 'bsdmakefile'],
  lexer: _MakeLexer(),
);

const _continued = 0;
const _recipe = 1;
const _define = 2;

const _text = 0;
const _commentKind = 1;
const _prerequisites = 2;

const RawEmbedExit _recipeEnd = _RecipeEnd();

final class _RecipeEnd extends RawEmbedExit {
  const _RecipeEnd();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) =>
      limit;
}

const _dirBit = 1;
const _modBit = 2;

final _words = WordTable.combine(const [
  (
    [
      'include', '-include', 'sinclude', 'ifeq', 'ifneq', 'ifdef', //
      'ifndef', 'else', 'endif', 'define', 'endef', 'undefine', 'vpath',
      'unexport', 'export', 'override', 'private',
    ],
    _dirBit,
  ),
  (['export', 'override', 'private'], _modBit),
]);

final class _MakeLexer extends Lexer {
  const _MakeLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        (s.atEnd ||
            (s.current != _tab &&
                s.unitAt(s.length - 1) != _backslash &&
                s.indexFrom('define', 0) < 0))) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final frame = s.states[state];
    final pooled = s.lexerScratch;
    final _Line line;
    if (pooled is _Line) {
      s.lexerScratch = null;
      line = pooled..reset(s);
    } else {
      line = _Line(s);
    }
    final next = switch (frame?.mode) {
      _define => line.defineBody(frame!),
      _recipe => line.shell(frame),
      _continued => line.continued(frame!.flags),
      _ => line.start(),
    };
    s.lexerScratch = line;
    return s.states.idOf(next);
  }
}

final class _Line {
  _Line(this.s);

  TokenScanner s;
  var _commented = false;

  void reset(TokenScanner scanner) {
    s = scanner;
    _commented = false;
  }

  LexStateNode? _more(int kind) => _carriedOn()
      ? s.states.node(_continued, flags: _commented ? _commentKind : kind)
      : null;

  bool _carriedOn() {
    var i = s.length;
    while (i > 0 && s.unitAt(i - 1) == _backslash) {
      i--;
    }
    return (s.length - i).isOdd;
  }

  LexStateNode? start() {
    final len = s.length;
    if (len > 0 && s.unitAt(0) == _tab) {
      return recipe(1);
    }
    var p = s.skipBlanks();
    if (p >= len) {
      return null;
    }
    if (s.unitAt(p) == _hash) {
      s.put(TokenKind.comment, p, len);
      _commented = true;
      return _more(_commentKind);
    }
    while (true) {
      final word = _wordEnd(p);
      if (word > p &&
          word < len &&
          isBlankUnit(s.unitAt(word)) &&
          (s.lookupRange(_words, p, word) & _modBit) != 0) {
        final next = s.skipBlanks(word);
        if (next < len && s.unitAt(next) != _hash) {
          s.put(TokenKind.keyword, p, word);
          p = next;
          continue;
        }
      }
      break;
    }
    if (_assignment(p)) {
      return _more(_text);
    }
    final word = _wordEnd(p);
    if (word > p &&
        (word == len || isBlankUnit(s.unitAt(word))) &&
        (s.lookupRange(_words, p, word) & _dirBit) != 0) {
      return _directive(p, word);
    }
    final colon = _colonAt(p);
    if (colon >= 0) {
      return _rule(p, colon);
    }
    _textTo(p, len);
    return _more(_text);
  }

  LexStateNode? continued(int kind) {
    if (kind == _commentKind) {
      s.emitRest(TokenKind.comment);
      _commented = true;
      return _more(_commentKind);
    }
    final semicolon = _textTo(
      0,
      s.length,
      prerequisites: kind == _prerequisites,
    );
    if (semicolon < s.length) {
      return _afterSemicolon(semicolon);
    }
    return _more(kind);
  }

  LexStateNode? defineBody(LexStateNode frame) {
    final len = s.length;
    final p = s.skipBlanks();
    if (p >= len) {
      return frame;
    }
    final word = _wordEnd(p);
    var depth = frame.flags;
    if (s.isWord(p, word, 'endef')) {
      depth--;
      s.put(TokenKind.keyword, p, word);
      return depth == 0 ? null : frame.withFlags(depth);
    }
    if (s.isWord(p, word, 'define')) {
      depth++;
    }
    _textTo(p, len);
    return frame.withFlags(depth);
  }

  int _wordEnd(int from) {
    final len = s.length;
    var j = from;
    if (j < len && s.unitAt(j) == _minus) {
      j++;
    }
    while (j < len && isAlphaUnit(s.unitAt(j))) {
      j++;
    }
    return j;
  }

  LexStateNode? _directive(int from, int wordEnd) {
    final len = s.length;
    s.put(TokenKind.keyword, from, wordEnd);
    final p = s.skipBlanks(wordEnd);
    if (s.isWord(from, wordEnd, 'else')) {
      final next = _wordEnd(p);
      if (next > p &&
          (next == len || isBlankUnit(s.unitAt(next))) &&
          (s.lookupRange(_words, p, next) & _dirBit) != 0) {
        return _directive(p, next);
      }
      _textTo(p, len);
    } else if (s.isWord(from, wordEnd, 'define')) {
      var nameEnd = p;
      while (nameEnd < len && !isBlankUnit(s.unitAt(nameEnd))) {
        nameEnd++;
      }
      s.put(TokenKind.key, p, nameEnd);
      _textTo(nameEnd, len);
      return s.states.node(_define, flags: 1);
    } else {
      _textTo(p, len);
    }
    return _more(_text);
  }

  int _colonAt(int from) {
    final len = s.length;
    var j = from;
    while (j < len) {
      final c = s.unitAt(j);
      if (c == _dollar) {
        j = _refEnd(j, len);
      } else if (c == _colon) {
        return j;
      } else if (c == _hash || c == _semicolon) {
        return -1;
      } else {
        j++;
      }
    }
    return -1;
  }

  int _refEnd(int at, int to) {
    final open = at + 1 < to ? s.unitAt(at + 1) : -1;
    if (open == _openParen || open == _openBrace) {
      final close = open == _openParen ? _closeParen : _closeBrace;
      var depth = 1;
      var j = at + 2;
      while (j < to && depth > 0) {
        final c = s.unitAt(j);
        if (c == open) {
          depth++;
        } else if (c == close) {
          depth--;
        }
        j++;
      }
      return j;
    }
    return open == -1 ? at + 1 : s.characterEnd(at + 1);
  }

  bool _assignment(int from) {
    final to = s.length;
    var j = from;
    var operator = -1;
    var operatorEnd = -1;
    while (j < to && operator == -1) {
      final c = s.unitAt(j);
      if (c == _dollar) {
        j = _refEnd(j, to);
      } else if (c == _equals) {
        operator = j;
        operatorEnd = j + 1;
      } else if ((c == _plus || c == _question || c == _bang) &&
          j + 1 < to &&
          s.unitAt(j + 1) == _equals) {
        operator = j;
        operatorEnd = j + 2;
      } else if (c == _colon) {
        var k = j;
        while (k < to && s.unitAt(k) == _colon) {
          k++;
        }
        if (k < to && s.unitAt(k) == _equals && k - j <= 3) {
          operator = j;
          operatorEnd = k + 1;
        } else {
          return false;
        }
      } else if (c == _hash || c == _semicolon) {
        return false;
      } else {
        j++;
      }
    }
    if (operator == -1) {
      return false;
    }
    var nameEnd = operator;
    while (nameEnd > from && isBlankUnit(s.unitAt(nameEnd - 1))) {
      nameEnd--;
    }
    if (nameEnd == from) {
      return false;
    }
    _names(from, nameEnd, TokenKind.key);
    s.put(TokenKind.punctuation, operator, operatorEnd);
    _textTo(operatorEnd, to);
    return true;
  }

  void _names(int from, int to, TokenKind kind) {
    var j = from;
    var run = -1;
    while (j < to) {
      final c = s.unitAt(j);
      if (c == _dollar) {
        if (run >= 0) {
          s.put(kind, run, j);
          run = -1;
        }
        final stop = _refEnd(j, to);
        _reference(j, stop);
        j = stop;
      } else if (isBlankUnit(c)) {
        if (run >= 0) {
          s.put(kind, run, j);
          run = -1;
        }
        j++;
      } else {
        if (run < 0) {
          run = j;
        }
        j++;
      }
    }
    if (run >= 0) {
      s.put(kind, run, j);
    }
  }

  void _reference(int from, int to) {
    if (to - from == 2 && s.unitAt(from + 1) == _dollar) {
      s.put(TokenKind.escape, from, to);
    } else if (to - from > 1) {
      s.put(TokenKind.variable, from, to);
    }
  }

  LexStateNode? _rule(int from, int colon) {
    _targets(from, colon);
    var after = colon + 1;
    if (after < s.length && s.unitAt(after) == _colon) {
      after++;
    }
    s.put(TokenKind.punctuation, colon, after);
    final p = s.skipBlanks(after);
    if (_assignment(p)) {
      return _more(_text);
    }
    final semicolon = _textTo(p, s.length, prerequisites: true);
    if (semicolon < s.length) {
      return _afterSemicolon(semicolon);
    }
    return _more(_prerequisites);
  }

  LexStateNode? _afterSemicolon(int semicolon) {
    s.put(TokenKind.punctuation, semicolon, semicolon + 1);
    return recipe(s.skipBlanks(semicolon + 1));
  }

  void _targets(int from, int to) {
    var j = from;
    while (j < to) {
      if (isBlankUnit(s.unitAt(j))) {
        j++;
        continue;
      }
      var stop = j;
      while (stop < to && !isBlankUnit(s.unitAt(stop))) {
        stop = s.unitAt(stop) == _dollar ? _refEnd(stop, to) : stop + 1;
      }
      if (_isSpecialTarget(j, stop)) {
        s.put(TokenKind.keyword, j, stop);
      } else {
        _names(j, stop, TokenKind.key);
      }
      j = stop;
    }
  }

  bool _isSpecialTarget(int from, int to) {
    if (to - from < 2 || s.unitAt(from) != _dot) {
      return false;
    }
    for (var j = from + 1; j < to; j++) {
      final c = s.unitAt(j);
      if (!isUpperUnit(c) && c != _underscore) {
        return false;
      }
    }
    return true;
  }

  LexStateNode? recipe(int from) {
    final len = s.length;
    var p = from;
    while (p < len) {
      final c = s.unitAt(p);
      if (c == _at || c == _minus || c == _plus) {
        s.put(TokenKind.punctuation, p, p + 1);
      } else if (!isBlankUnit(c)) {
        break;
      }
      p++;
    }
    s.emit(TokenKind.plain, p);
    return shell(null);
  }

  LexStateNode? shell(LexStateNode? frame) {
    final carried = _carriedOn();
    final bash = s.registry.byName('bash');
    if (bash == null || bash == Language.plain || s.atEnd) {
      s.emitRest(TokenKind.plain);
      return carried ? frame ?? s.states.node(_continued) : null;
    }
    final host =
        frame ?? s.states.node(_recipe, lang: s.registry.idOf(bash) + 1);
    final next = s.embed(bash.lexer, host, _recipeEnd);
    return carried ? next : null;
  }

  int _textTo(int from, int to, {bool prerequisites = false}) {
    var j = from;
    while (j < to) {
      final c = s.unitAt(j);
      if (c == _dollar) {
        final stop = _refEnd(j, to);
        _reference(j, stop);
        j = stop;
      } else if (c == _backslash) {
        j += 2;
      } else if (c == _hash) {
        s.put(TokenKind.comment, j, to);
        _commented = true;
        return to;
      } else if (prerequisites && c == _semicolon) {
        return j;
      } else if (prerequisites && c == _pipe) {
        s.put(TokenKind.punctuation, j, j + 1);
        j++;
      } else {
        j++;
      }
    }
    return to;
  }
}

const _tab = 0x09;
const _hash = 0x23;
const _dollar = 0x24;
const _backslash = 0x5C;
const _colon = 0x3A;
const _semicolon = 0x3B;
const _equals = 0x3D;
const _plus = 0x2B;
const _minus = 0x2D;
const _question = 0x3F;
const _bang = 0x21;
const _at = 0x40;
const _pipe = 0x7C;
const _dot = 0x2E;
const _underscore = 0x5F;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
