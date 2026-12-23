/// Dockerfile and Containerfile language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Dockerfiles and Containerfiles (including `Dockerfile.*` and
/// `Containerfile.*` prefixes): caseless instructions, flags, zero-substring
/// parser directives (`# syntax=`, `# escape=`, `# check=`), heredocs, and
/// embedded Bash/JSON for `RUN`, `CMD`, `ENTRYPOINT`, and `SHELL`.
const dockerfileLanguage = Language(
  name: 'dockerfile',
  aliases: ['docker', 'containerfile'],
  extensions: ['dockerfile', 'containerfile'],
  fileNames: ['dockerfile', 'containerfile'],
  filePrefixes: ['dockerfile.', 'containerfile.'],
  editing: EditingData.hashStyle,
  lexer: _DockerLexer(),
);

const _continued = 0;
const _heredoc = 1;
const _ticks = 2;

const _arguments = 0;
const _names = 1;
const _stage = 2;
const _shell = 3;
const _json = 4;
const _kinds = 0xF;

const _tick = 0x10;
const _heredocs = 0x20;
const _stripTabs = 0x40;

const _instBit = 1;
const _shellBit = 2;
const _namedBit = 4;
const _copyBit = 8;

final _words = WordTable.combine(
  const [
    (
      [
        'from', 'run', 'cmd', 'label', 'maintainer', 'expose', 'env', //
        'add', 'copy', 'entrypoint', 'volume', 'user', 'workdir', 'arg',
        'onbuild', 'stopsignal', 'healthcheck', 'shell',
      ],
      _instBit,
    ),
    (['run', 'cmd', 'entrypoint', 'shell'], _shellBit),
    (['env', 'label', 'arg'], _namedBit),
    (['copy', 'add'], _copyBit),
  ],
  caseless: true,
);

const RawEmbedExit _heredocEnd = _HeredocEnd();
const RawEmbedExit _never = _Never();

final class _HeredocEnd extends RawEmbedExit {
  const _HeredocEnd();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    var start = 0;
    if (hostFrame.flags & _stripTabs != 0) {
      while (start < s.length && s.unitAt(start) == chTab) {
        start++;
      }
    }
    return from == 0 &&
            s.length - start == hostFrame.text.length &&
            s.startsWithAt(hostFrame.text, start)
        ? 0
        : limit;
  }
}

final class _Never extends RawEmbedExit {
  const _Never();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) =>
      limit;
}

final class _DockerLexer extends Lexer {
  const _DockerLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.unitAt(s.skipBlanks(0)) != 0x23 &&
        s.scanUntil3(0x5C, 0x60, 0x3C) == s.length) {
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
      line = pooled..reset(s, frame);
    } else {
      line = _Line(s, frame)..reset(s, frame);
    }
    final next = switch (frame?.mode) {
      _heredoc => line.body(frame!),
      _continued => line.continued(frame!),
      _ => line.start(),
    };
    s.lexerScratch = line;
    return s.states.idOf(next);
  }
}

final class _Line {
  _Line(this.s, LexStateNode? frame)
    : tick = switch (frame?.mode) {
        _ticks => true,
        _continued || _heredoc => frame!.flags & _tick != 0,
        _ => false,
      };

  TokenScanner s;
  bool tick;
  var _lead = 0;

  void reset(TokenScanner scanner, LexStateNode? frame) {
    s = scanner;
    tick = switch (frame?.mode) {
      _ticks => true,
      _continued || _heredoc => frame!.flags & _tick != 0,
      _ => false,
    };
    _lead = scanner.skipBlanks(0);
  }

  int get _escape => tick ? chBacktick : chBackslash;

  LexStateNode? get _idle => tick ? s.states.node(_ticks) : null;

  bool _carriedOn() {
    var j = s.length;
    while (j > 0 && isBlankUnit(s.unitAt(j - 1))) {
      j--;
    }
    return j > 0 && s.unitAt(j - 1) == _escape;
  }

  LexStateNode? start() {
    final p = s.skipBlanks();
    if (p >= s.length) {
      return _idle;
    }
    if (s.unitAt(p) == chHash) {
      _comment(p);
      return _idle;
    }
    return _instruction(p);
  }

  void _comment(int from) {
    var j = s.skipBlanks(from + 1);
    final nameStart = j;
    j = _scanLetters(s, j);
    final nameLen = j - nameStart;
    final after = s.skipBlanks(j);
    final isDirective =
        after < s.length &&
        s.unitAt(after) == chEquals &&
        ((nameLen == 6 && s.hasLowerAt('syntax', nameStart)) ||
            (nameLen == 6 && s.hasLowerAt('escape', nameStart)) ||
            (nameLen == 5 && s.hasLowerAt('check', nameStart)));
    if (isDirective) {
      if (nameLen == 6 && s.hasLowerAt('escape', nameStart)) {
        final val = s.skipBlanks(after + 1);
        if (val < s.length && s.unitAt(val) == chBacktick) {
          tick = true;
        }
      }
      s.put(TokenKind.annotation, from, s.length);
    } else {
      s.put(TokenKind.comment, from, s.length);
    }
  }

  LexStateNode? _instruction(int from) {
    final end = _scanLetters(s, from);
    final tag = s.lookupRange(_words, from, end);
    if ((tag & _instBit) == 0 ||
        end < s.length && !isBlankUnit(s.unitAt(end))) {
      return _end(_arguments);
    }
    s.put(TokenKind.keyword, from, end);
    final j = _flags(end);
    if ((tag & _shellBit) != 0) {
      final run = end - from == 3 && s.hasLowerAt('run', from);
      return _command(j, heredocs: run, script: run);
    }
    if (end - from == 7 && s.hasLowerAt('onbuild', from)) {
      return _instruction(s.skipBlanks(j));
    }
    if (end - from == 11 && s.hasLowerAt('healthcheck', from)) {
      final p = s.skipBlanks(j);
      final stop = _scanLetters(s, p);
      if (stop - p == 4 && s.hasLowerAt('none', p)) {
        s.put(TokenKind.keyword, p, stop);
        return _end(_arguments);
      }
      return _instruction(p);
    }
    if (end - from == 4 && s.hasLowerAt('from', from)) {
      _from(j);
      return _end(_stage);
    }
    final kind = (tag & _namedBit) != 0 ? _names : _arguments;
    _wordsScan(j, kind == _names);
    return _end(kind, heredocs: (tag & _copyBit) != 0);
  }

  int _flags(int from) {
    final len = s.length;
    var j = from;
    while (true) {
      j = s.skipBlanks(j);
      if (j + 2 < len &&
          s.unitAt(j) == chMinus &&
          s.unitAt(j + 1) == chMinus &&
          isIdentStartUnit(s.unitAt(j + 2))) {
        var k = j + 2;
        while (k < len &&
            (isIdentPartUnit(s.unitAt(k)) || s.unitAt(k) == chMinus)) {
          k++;
        }
        s.put(TokenKind.key, j, k);
        if (k < len && s.unitAt(k) == chEquals) {
          s.put(TokenKind.punctuation, k, k + 1);
          k++;
          var stop = k;
          while (stop < len && !isBlankUnit(s.unitAt(stop))) {
            stop++;
          }
          _wordsScan(k, false, to: stop);
          k = stop;
        }
        j = k;
      } else {
        return j;
      }
    }
  }

  void _from(int from) {
    final len = s.length;
    var j = from;
    var stage = false;
    while (j < len) {
      j = s.skipBlanks(j);
      if (j >= len) {
        return;
      }
      if (s.unitAt(j) == _escape) {
        j++;
        continue;
      }
      var k = j;
      while (k < len && !isBlankUnit(s.unitAt(k))) {
        k++;
      }
      if (k - j == 2 && s.hasLowerAt('as', j)) {
        s.put(TokenKind.keyword, j, k);
        stage = true;
      } else if (stage) {
        s.put(TokenKind.key, j, k);
        stage = false;
      } else {
        _wordsScan(j, false, to: k);
      }
      j = k;
    }
  }

  LexStateNode? _command(
    int from, {
    required bool heredocs,
    required bool script,
  }) {
    final j = s.skipBlanks(from);
    if (j >= s.length) {
      return _end(_shell, heredocs: heredocs);
    }
    final isJson = _startsJsonArray(j);
    final guest = s.registry.byName(isJson ? 'json' : 'bash');
    if (guest == null || guest == Language.plain) {
      _wordsScan(j, false);
      return _end(_arguments, heredocs: heredocs);
    }
    s.emit(TokenKind.plain, j);
    final kind = isJson ? _json : _shell;
    final host = s.states.node(
      _continued,
      flags: _flagsOf(kind, heredocs: heredocs),
      lang: s.registry.idOf(guest) + 1,
    );
    return _guest(
      host,
      heredocs: heredocs,
      script: script && _isHeredocAlone(j),
    );
  }

  /// Whether the exec form `["a", ...]` starts at [at], as opposed to a shell
  /// test such as `[ -f x ]` or `[[ ... ]]`.
  bool _startsJsonArray(int at) {
    if (s.unitAt(at) != chOpenBracket) {
      return false;
    }
    var i = s.skipBlanks(at + 1);
    final first = s.unitAt(i);
    if (first != chDoubleQuote) {
      return first < 0 || first == chCloseBracket || first == _escape;
    }
    final len = s.length;
    for (i++; i < len && s.unitAt(i) != chDoubleQuote; i++) {
      if (s.unitAt(i) == chBackslash) {
        i++;
      }
    }
    i = s.skipBlanks(i + 1);
    var next = s.unitAt(i);
    if (next == chCloseBracket) {
      // `[ "$DEBUG" ] && echo on` is a test as well.
      next = s.unitAt(s.skipBlanks(i + 1));
      return next < 0 || next == _escape;
    }
    return next < 0 || next == chComma || next == _escape;
  }

  int _flagsOf(int kind, {bool heredocs = false}) =>
      kind | (tick ? _tick : 0) | (heredocs ? _heredocs : 0);

  LexStateNode? _guest(
    LexStateNode host, {
    required bool heredocs,
    bool script = false,
  }) {
    final next = s.embed(s.registry.at(host.lang - 1).lexer, host, _never);
    if (_carriedOn()) {
      return next;
    }
    return _afterInstruction(heredocs: heredocs, script: script);
  }

  bool _isHeredocAlone(int from) {
    final open = _heredocAt(from);
    return open != null && s.skipBlanks(open.end) >= s.length;
  }

  LexStateNode? _end(int kind, {bool heredocs = false}) {
    if (_carriedOn()) {
      return s.states.node(
        _continued,
        flags: _flagsOf(kind, heredocs: heredocs),
      );
    }
    return _afterInstruction(heredocs: heredocs);
  }

  LexStateNode? _afterInstruction({
    required bool heredocs,
    bool script = false,
  }) {
    var frame = _idle;
    if (!heredocs) {
      return frame;
    }
    List<({int end, String word, bool tabs})>? openers;
    var j = 0;
    final limit = s.length - 2;
    while (j < limit) {
      if (s.unitAt(j) == chLess && s.unitAt(j + 1) == chLess) {
        final open = _heredocAt(j);
        if (open == null) {
          j += 2;
          continue;
        }
        (openers ??= []).add(open);
        j = open.end;
      } else {
        j++;
      }
    }
    if (openers == null) {
      return frame;
    }
    final bash = s.registry.byName('bash');
    for (var i = openers.length - 1; i >= 0; i--) {
      final open = openers[i];
      final guest = script && i == 0 && bash != null && bash != Language.plain
          ? s.registry.idOf(bash) + 1
          : 0;
      frame = s.states.node(
        _heredoc,
        flags: (tick ? _tick : 0) | (open.tabs ? _stripTabs : 0),
        text: open.word,
        parent: frame,
        lang: guest,
      );
    }
    return frame;
  }

  ({int end, String word, bool tabs})? _heredocAt(int at) {
    final len = s.length;
    if (!s.startsWithAt('<<', at) || at > 0 && !isBlankUnit(s.unitAt(at - 1))) {
      return null;
    }
    var k = at + 2;
    if (k < len && s.unitAt(k) == chLess) {
      return null;
    }
    final tabs = k < len && s.unitAt(k) == chMinus;
    if (tabs) {
      k++;
    }
    final quote =
        k < len && (s.unitAt(k) == chQuote || s.unitAt(k) == chDoubleQuote)
        ? s.unitAt(k)
        : -1;
    if (quote != -1) {
      k++;
    }
    final start = k;
    while (k < len && (isIdentPartUnit(s.unitAt(k)) || s.unitAt(k) == chDot)) {
      k++;
    }
    if (k == start) {
      return null;
    }
    final word = s.substring(start, k);
    if (quote != -1 && k < len && s.unitAt(k) == quote) {
      k++;
    }
    return (end: k, word: word, tabs: tabs);
  }

  LexStateNode? continued(LexStateNode frame) {
    final kind = frame.flags & _kinds;
    final p = s.skipBlanks();
    if (p >= s.length || s.unitAt(p) == chHash) {
      s.put(TokenKind.comment, p, s.length);
      return frame;
    }
    final heredocs = frame.flags & _heredocs != 0;
    if (kind == _shell || kind == _json) {
      return _guest(frame, heredocs: heredocs);
    }
    _wordsScan(0, kind == _names, first: false);
    return _end(kind, heredocs: heredocs);
  }

  LexStateNode? body(LexStateNode frame) {
    if (frame.lang != 0) {
      if (s.atEnd) {
        return frame;
      }
      final next = s.embed(
        s.registry.at(frame.lang - 1).lexer,
        frame,
        _heredocEnd,
      );
      if (identical(next, frame.parent)) {
        s.emitRest(TokenKind.string);
      }
      return next;
    }
    final start = frame.flags & _stripTabs != 0 ? s.scanRunOf(chTab) : 0;
    s.emitRest(TokenKind.string);
    return s.length - start == frame.text.length &&
            s.startsWithAt(frame.text, start)
        ? frame.parent
        : frame;
  }

  void _wordsScan(int from, bool keys, {int? to, bool first = true}) {
    final stop = to ?? s.length;
    var j = from;
    var isFirst = first;
    var wantKeys = keys;
    while (j < stop) {
      final c = s.unitAt(j);
      if (isBlankUnit(c)) {
        j++;
        continue;
      }
      if (c == chHash && _lead == j) {
        s.put(TokenKind.comment, j, stop);
        return;
      }
      if (c == chDoubleQuote || c == chQuote) {
        j = _string(j, stop, c);
      } else if (c == chDollar) {
        j = _variable(j, stop);
      } else {
        var k = j;
        while (k < stop) {
          final d = s.unitAt(k);
          if (isBlankUnit(d) ||
              d == chDoubleQuote ||
              d == chQuote ||
              d == chDollar ||
              d == _escape ||
              wantKeys && d == chEquals) {
            break;
          }
          k++;
        }
        if (k == j) {
          if (c == chEquals) {
            s.put(TokenKind.punctuation, j, j + 1);
          }
          k = j + 1;
        } else if (wantKeys && k < stop && s.unitAt(k) == chEquals) {
          s.put(TokenKind.key, j, k);
        } else if (wantKeys && isFirst) {
          s.put(TokenKind.key, j, k);
          wantKeys = false;
        } else if (_isNumber(j, k)) {
          s.put(TokenKind.number, j, k);
        }
        j = k;
      }
      isFirst = false;
    }
  }

  bool _isNumber(int from, int to) {
    for (var j = from; j < to; j++) {
      if (!isDigitUnit(s.unitAt(j))) {
        return false;
      }
    }
    return true;
  }

  int _string(int from, int to, int quote) {
    var j = from + 1;
    while (j < to) {
      final c = s.unitAt(j);
      if (c == quote) {
        j++;
        break;
      }
      if (quote == chDoubleQuote && c == chBackslash && j + 1 < to) {
        s.put(TokenKind.string, from, j);
        final stop = s.characterEnd(j + 1);
        s.put(TokenKind.escape, j, stop);
        j = stop;
      } else if (quote == chDoubleQuote && c == chDollar) {
        final stop = _variableEnd(j, to);
        if (stop == j + 1) {
          j++;
        } else {
          s
            ..put(TokenKind.string, from, j)
            ..put(TokenKind.variable, j, stop);
          j = stop;
        }
      } else {
        j++;
      }
    }
    s.put(TokenKind.string, from, j);
    return j;
  }

  int _variable(int from, int to) {
    final stop = _variableEnd(from, to);
    if (stop > from + 1) {
      s.put(TokenKind.variable, from, stop);
    }
    return stop;
  }

  int _variableEnd(int at, int to) {
    final next = at + 1 < to ? s.unitAt(at + 1) : -1;
    if (next == chOpenBrace) {
      var j = at + 2;
      var depth = 1;
      while (j < to && depth > 0) {
        final c = s.unitAt(j);
        if (c == chOpenBrace) {
          depth++;
        } else if (c == chCloseBrace) {
          depth--;
        }
        j++;
      }
      return j;
    }
    if (isIdentStartUnit(next)) {
      return s.scanIdentifier(at + 2).clamp(0, to);
    }
    return at + 1;
  }
}

int _scanLetters(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len && isAlphaUnit(s.unitAt(i))) {
    i++;
  }
  return i;
}
