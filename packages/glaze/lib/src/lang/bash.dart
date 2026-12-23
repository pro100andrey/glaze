/// Bash and POSIX shell language definition and lexer.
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

/// Bash / POSIX shell: commands, keywords, assignments, variables, parameter
/// expansions, single/double/ANSI-C strings, `$(...)` balanced substitutions,
/// arithmetic `((...))`, case patterns, and heredocs with lazy queue
/// allocation, zero-`RegExp` delimiter unquoting, and guest language embedding
/// when a quoted delimiter matches a registered language (e.g. `<<'JSON'`).
const bashLanguage = Language(
  name: 'bash',
  aliases: ['sh', 'shell', 'zsh', 'ksh', 'shellscript'],
  extensions: ['sh', 'bash', 'zsh', 'ksh'],
  fileNames: [
    'pkgbuild',
    '.bashrc',
    '.bash_profile',
    '.profile',
    '.zshrc',
    '.zshenv',
  ],
  interpreters: ['sh', 'bash', 'zsh', 'dash', 'ash', 'ksh'],
  editing: backtickHashEditing,
  lexer: _BashLexer(),
);

const _command = 0; // $(...) guest
const _backquote = 1;
const _arithmetic = 2; // flags: nested parens; text: 'for' in a loop head
const _double = 3;
const _single = 4;
const _ansi = 5;
const _heredoc = 6; // text: delimiter; flags: _stripTabs | _literal
const _case = 7; // `case` block inside a command substitution
const _array = 8; // `name=(` array literal
const _continuation = 9; // the line ended in `\` after a command name
const _parameter = 10; // `${name:-` of several lines; flags: _plainQuote

// Flag of [_parameter]: `'` stands for itself, as in `"${x:-it's}"`.
const _plainQuote = 1;

// Flags of [_case]: 0 inside the commands of a branch.
const _subject = 1; // before `in`
const _pattern = 2; // before the `)` of a pattern, plus 2 per nested paren

// Text of a [_case] frame that holds one pattern outside `$(...)` and no block.
const _lonePattern = 'lone';

const _stripTabs = 1;
const _literal = 2;

const _kwBit = 1;
const _cmdKwBit = 2;

final _words = WordTable.combine([
  (
    'if then else elif fi case esac for select while until do done function '
            'time coproc'
        .split(' '),
    _kwBit,
  ),
  ('if then else elif while until do time coproc'.split(' '), _cmdKwBit),
]);

const RawEmbedExit _heredocEnd = _HeredocEnd();

const _parentheses = BalancedEmbedExit(
  openChar: chOpenParen,
  closeChar: chCloseParen,
);

final class _HeredocEnd extends RawEmbedExit {
  const _HeredocEnd();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    var start = 0;
    if (hostFrame.flags & _stripTabs != 0) {
      while (start < s.length && s.unitAt(start) == 0x09) {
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

bool _isSpecialParameter(int unit) =>
    isDigitUnit(unit) ||
    switch (unit) {
      0x40 || 0x2A || 0x23 || 0x3F || 0x24 || 0x21 || 0x2D || 0x5F => true,
      _ => false,
    };

bool _isArithmeticOperator(int unit) => switch (unit) {
  0x2B || 0x2D || 0x2A || 0x2F || 0x25 || 0x3C || 0x3E || 0x3D => true,
  0x21 || 0x26 || 0x7C || 0x5E || 0x7E || 0x3F || 0x3A || 0x2C => true,
  _ => false,
};

bool _isSpace(int unit) =>
    unit == 0x20 ||
    (unit >= 0x09 && unit <= 0x0D) ||
    (unit > 0x7F &&
        (unit == 0xA0 ||
            unit == 0x1680 ||
            (unit >= 0x2000 && unit <= 0x200A) ||
            unit == 0x2028 ||
            unit == 0x2029 ||
            unit == 0x202F ||
            unit == 0x205F ||
            unit == 0x3000 ||
            unit == 0xFEFF));

bool _inPattern(int unit) =>
    !_isSpace(unit) &&
    unit != chOpenParen &&
    unit != chCloseParen &&
    unit != chBar &&
    unit != chSemicolon &&
    unit != chAmp &&
    unit != chLess &&
    unit != chGreater;

final Uint8List _bashRootUnsafe = _buildBashRootUnsafe();

Uint8List _buildBashRootUnsafe() {
  final table = Uint8List(128);
  for (final c in const [
    chQuote,
    chDoubleQuote,
    chBacktick,
    chDollar,
    chLess,
    chBackslash,
  ]) {
    table[c] = 1;
  }
  return table;
}

final class _BashLexer extends Lexer {
  const _BashLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => _run(s, state, skip: false);

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanOutsideTable(_bashRootUnsafe, null, true) == s.length &&
        s.indexOf('((') < 0 &&
        s.indexOf('=(') < 0) {
      return StateId.root;
    }
    return _run(s, state, skip: true);
  }

  StateId _run(TokenScanner s, StateId state, {required bool skip}) {
    final outer = s.scratch;
    final shared = outer is _Line && identical(outer.s, s);
    final _Line line;
    if (shared) {
      line = outer;
    } else {
      final pooled = s.lexerScratch;
      if (pooled is _Line) {
        s.lexerScratch = null;
        line = pooled..reset(s, this);
      } else {
        line = _Line(s, this);
      }
    }
    final savedSkip = line.skip;
    line.skip = skip;
    s.scratch = line;
    final end = _lex(s, line, s.states[state], !shared);
    line.skip = savedSkip;
    s.scratch = outer;
    if (!shared) {
      s.lexerScratch = line;
    }
    return s.states.idOf(end);
  }

  LexStateNode? _lex(
    TokenScanner s,
    _Line line,
    LexStateNode? start,
    bool outermost,
  ) {
    var frame = start;
    if (frame == null && s.pos == 0 && s.startsWith('#!')) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    if (frame != null && frame.mode == _continuation) {
      line.commandStarts = false;
      frame = frame.parent;
    }
    if (frame != null && frame.mode == _heredoc && frame.lang != 0) {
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
    if (frame != null && frame.mode == _heredoc) {
      var end = 0;
      if (frame.flags & _stripTabs != 0) {
        end = s.scanRunOf(0x09);
      }
      if (s.length - end == frame.text.length &&
          s.startsWithAt(frame.text, end)) {
        s.emitRest(TokenKind.string);
        return frame.parent;
      }
      if (frame.flags & _literal != 0) {
        s.emitRest(TokenKind.string);
        return frame;
      }
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _command => line.substitution(frame!),
        _double || _heredoc => line.expanding(frame!),
        _single => line.single(frame!),
        _ansi => line.ansi(frame!),
        _arithmetic => line.arithmetic(frame!),
        _parameter => line.parameter(frame!),
        _case when frame!.flags >= _pattern => line.pattern(frame),
        _ => line.code(frame),
      };
    }
    if (line.continued) {
      line.continued = false;
      if (line.heredocs?.isEmpty ?? true) {
        return s.states.node(_continuation, parent: frame);
      }
    }
    final heredocs = line.heredocs;
    if (outermost && heredocs != null) {
      for (var i = heredocs.length - 1; i >= 0; i--) {
        final (delimiter, flags, lang) = heredocs[i];
        frame = s.states.node(
          _heredoc,
          flags: flags,
          text: delimiter,
          parent: frame,
          lang: lang,
        );
      }
    }
    return frame;
  }
}

final class _Line {
  _Line(this.s, this.lexer);

  TokenScanner s;
  _BashLexer lexer;

  void reset(TokenScanner scanner, _BashLexer owner) {
    s = scanner;
    lexer = owner;
    skip = false;
    continued = false;
    _nested = 0;
    commandStarts = true;
    assignedAt = -1;
    nameNext = false;
    inTest = false;
    expectIn = false;
    _parens = 1;
    _noPatternBefore = 0;
    _noCloseBracket = false;
    _depthFrame = null;
    _depthKnown = 0;
    _depthNested = 0;
    heredocs?.clear();
  }

  var skip = false;
  var continued = false;
  var _nested = 0;
  var commandStarts = true;
  var assignedAt = -1;
  var nameNext = false;
  var inTest = false;
  var expectIn = false;

  // One bit per open paren of the line, above a leading 1: whether a command
  // may follow its `)`. It may after a subshell and after a `case` pattern,
  // which has no `(` as a rule, but not after `*(a|b)`.
  var _parens = 1;
  var _noPatternBefore = 0;
  var _richPattern = false;
  var _noCloseBracket = false; // on the rest of the line

  LexStateNode? _depthFrame;
  var _depthKnown = 0;
  var _depthNested = 0;

  /// Lazily allocated only when a line opens at least one heredoc.
  List<(String, int, int)>? heredocs;

  int _depthOf(LexStateNode? frame) {
    final known = _depthFrame;
    if (_depthNested != _nested) {
      _depthNested = _nested;
      return _depthKnown = _countFrames(frame) + _nested;
    }
    var depth = -1;
    if (identical(frame, known)) {
      depth = _depthKnown;
    } else if (frame != null && known != null) {
      if (identical(frame.parent, known)) {
        depth = _depthKnown + 1;
      } else if (identical(frame, known.parent)) {
        depth = _depthKnown - 1;
      } else if (identical(frame.parent, known.parent)) {
        depth = _depthKnown;
      }
    }
    if (depth < 0) {
      depth = _countFrames(frame) + _nested;
    }
    _depthFrame = frame;
    return _depthKnown = depth;
  }

  int _countFrames(LexStateNode? frame) {
    var depth = 0;
    for (var f = frame; f != null; f = f.parent) {
      depth++;
    }
    _depthFrame = frame;
    return depth;
  }

  LexStateNode? substitution(LexStateNode frame) {
    _nested++;
    final next = s.embed(lexer, frame, _parentheses);
    _nested--;
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.punctuation, 1);
      commandStarts = false;
    }
    return next;
  }

  LexStateNode? code(LexStateNode? frame) {
    var current = frame;
    if (current?.mode == _array) {
      commandStarts = false;
    }
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        if (assignedAt == _depthOf(current)) {
          commandStarts = true;
          assignedAt = -1;
        }
      } else if (c == chHash && _wordStarts(s.peek(-1))) {
        s.emitRest(TokenKind.comment);
      } else if (c == chBackslash) {
        continued = s.pos == s.length - 1 && !commandStarts;
        _escape();
        commandStarts = false;
      } else if (c == chQuote || c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        commandStarts = false;
        return s.states.node(c == chQuote ? _single : _double, parent: current);
      } else if (c == chBacktick) {
        s.emitLength(TokenKind.punctuation, 1);
        if (current?.mode == _backquote) {
          commandStarts = false;
          return current!.parent;
        }
        commandStarts = true;
        return s.states.node(_backquote, parent: current);
      } else if (c == chDollar) {
        final opened = _dollarFrame(current);
        if (opened != null) {
          return opened;
        }
        commandStarts = false;
      } else if (c == chOpenParen) {
        if (next == chOpenParen) {
          final loop = expectIn && !commandStarts; // `for ((;;))`
          if (loop || commandStarts && _calculates(s.pos)) {
            expectIn = false;
            s.emitLength(TokenKind.punctuation, 2);
            return s.states.node(
              _arithmetic,
              text: loop ? 'for' : '',
              parent: current,
            );
          }
        }
        if (s.balance()) {
          return current;
        }
        s.emitLength(TokenKind.punctuation, 1);
        _parens = (_parens << 1 | (commandStarts ? 1 : 0)) & 0x3FFFFFFF;
        commandStarts = true;
      } else if (c == chCloseParen) {
        if (current?.mode == _array) {
          s.emitLength(TokenKind.punctuation, 1);
          commandStarts = false;
          return current!.parent;
        }
        if (s.balance()) {
          return current;
        }
        s.emitLength(TokenKind.punctuation, 1);
        commandStarts = !inTest && _parens & 1 != 0;
        if (_parens > 1) {
          _parens >>= 1;
        }
      } else if (c == chLess && next == chLess && s.peek(2) != chLess) {
        _heredocStart();
      } else if (c == chLess ||
          c == chGreater ||
          c == chAmp && next == chGreater) {
        s.emit(TokenKind.operator, _scanRedirection());
      } else if (c == chSemicolon || c == chAmp || c == chBar) {
        final end = _scanControl();
        final endsBranch = c == chSemicolon && end - s.pos > 1;
        s.emit(TokenKind.operator, end);
        commandStarts = !inTest;
        assignedAt = -1;
        if (endsBranch && current?.mode == _case && current!.flags == 0) {
          return current.withFlags(_pattern);
        }
      } else if (commandStarts &&
          current == null &&
          _nested == 0 &&
          _parens == 1 &&
          _casePattern()) {
        if (_richPattern) {
          return s.states.node(_case, flags: _pattern, text: _lonePattern);
        }
        commandStarts = true;
      } else {
        final opened = _word(current);
        if (!identical(opened, current)) {
          if (opened?.mode == _array ||
              opened?.mode == _case && opened!.flags >= _pattern) {
            return opened;
          }
          current = opened;
        }
      }
    }
    return current;
  }

  /// Lexes a `case` pattern through its `)`, which inside `$(...)` must not end
  /// the substitution.
  LexStateNode? pattern(LexStateNode start) {
    var frame = start;
    final lone = frame.text == _lonePattern;
    var first = true;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      // A lone pattern is known to end on this line, so `#` is no comment.
      if (c == chHash && !lone && _wordStarts(s.peek(-1))) {
        s.emitRest(TokenKind.comment);
      } else if (c == chBackslash) {
        _escape();
      } else if (c == chQuote || c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return s.states.node(c == chQuote ? _single : _double, parent: frame);
      } else if (c == chBacktick) {
        s.emitLength(TokenKind.punctuation, 1);
        commandStarts = true;
        return s.states.node(_backquote, parent: frame);
      } else if (c == chDollar) {
        final opened = _dollarFrame(frame);
        if (opened != null) {
          return opened;
        }
      } else if (c == chOpenParen) {
        // `(a)` is as good as `a)`, but the parens of `@(a|b)` nest.
        if (!first || !_wordStarts(s.peek(-1))) {
          frame = frame.withFlags(frame.flags + _pattern);
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chCloseParen) {
        s.emitLength(TokenKind.punctuation, 1);
        frame = frame.withFlags(frame.flags - _pattern);
        if (frame.flags < _pattern) {
          commandStarts = true;
          return lone ? frame.parent : frame;
        }
      } else if (c == chSemicolon || c == chAmp) {
        // Not a pattern: the code is unfinished.
        commandStarts = false;
        return lone ? frame.parent : frame.withFlags(0);
      } else if (c == chBar || c == chLess || c == chGreater) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        final from = s.pos;
        final end = _scanWordEnd(from);
        if (first &&
            !lone &&
            _wordStarts(s.peek(-1)) &&
            s.isWord(from, end, 'esac') &&
            (end == s.length || _endsWord(s.unitAt(end)))) {
          s.emit(TokenKind.keyword, end);
          commandStarts = false;
          return frame.parent;
        }
        s.emit(TokenKind.plain, end);
      }
      first = false;
    }
    return frame;
  }

  int _scanRedirection() {
    var i = s.pos;
    final len = s.length;
    while (i < len) {
      final u = s.unitAt(i);
      if (u != chLess && u != chGreater && u != chAmp) {
        break;
      }
      i++;
    }
    return i;
  }

  int _scanControl() {
    var i = s.pos;
    final len = s.length;
    while (i < len) {
      final u = s.unitAt(i);
      if (!_isControl(u)) {
        break;
      }
      i++;
    }
    return i;
  }

  int _scanWordEnd(int from) {
    var i = from;
    final len = s.length;
    while (i < len) {
      final u = s.unitAt(i);
      if (!_inWord(u)) {
        break;
      }
      i++;
    }
    return i;
  }

  static bool _inSubject(LexStateNode? frame) =>
      frame?.mode == _case && frame!.flags == _subject;

  /// Lexes one word and returns the frame that follows it.
  LexStateNode? _word(LexStateNode? frame) {
    final start = s.pos;
    final c = s.current;
    if (isDigitUnit(c) && _numberStarts(s.peek(-1))) {
      final end = s.scanFlags(charDigit);
      if (end == s.length || _endsWord(s.unitAt(end))) {
        s.emit(TokenKind.number, end);
        commandStarts = false;
        return frame;
      }
    }
    final nameEnd = s.scanIdentifier();
    if (nameEnd > start && !isDigitUnit(c)) {
      final assigns = s.startsWithAt('=', nameEnd)
          ? 1
          : s.startsWithAt('+=', nameEnd)
          ? 2
          : 0;
      if (assigns > 0) {
        s
          ..emit(TokenKind.variable, nameEnd)
          ..emitLength(TokenKind.operator, assigns);
        if (commandStarts) {
          assignedAt = _depthOf(frame);
          commandStarts = false;
        }
        if (s.current == chOpenParen) {
          s.emitLength(TokenKind.punctuation, 1);
          commandStarts = false;
          assignedAt = -1;
          return s.states.node(_array, parent: frame);
        }
        return frame;
      }
    }
    final end = _scanWordEnd(start);
    final whole = end == s.length || _endsWord(s.unitAt(end));
    if (nameNext) {
      nameNext = false;
      s.emit(TokenKind.function, end);
    } else if ((expectIn || _inSubject(frame)) &&
        s.isWord(start, end, 'in') &&
        whole) {
      expectIn = false;
      s.emit(TokenKind.keyword, end);
      if (_inSubject(frame)) {
        return frame!.withFlags(_pattern);
      }
    } else if ((s.isWord(start, end, '{') || s.isWord(start, end, '}')) &&
        whole) {
      s.emit(TokenKind.punctuation, end);
      commandStarts = s.isWord(start, end, '{');
    } else if ((s.isWord(start, end, ']') || s.isWord(start, end, ']]')) &&
        whole) {
      s.emit(TokenKind.punctuation, end);
      inTest = false;
    } else if (s.isWord(start, end, '!') && whole) {
      s.emit(TokenKind.operator, end);
    } else if (!commandStarts) {
      s.emit(TokenKind.plain, end);
    } else {
      final tag = whole ? s.lookupRange(_words, start, end) : 0;
      if ((tag & _kwBit) != 0) {
        s.emit(TokenKind.keyword, end);
        commandStarts = (tag & _cmdKwBit) != 0;
        nameNext = s.isWord(start, end, 'function');
        expectIn =
            s.isWord(start, end, 'for') ||
            s.isWord(start, end, 'select') ||
            s.isWord(start, end, 'case');
        // Inside `$(...)` the `)` of a pattern must not end the substitution.
        if (s.isBalancedGuest) {
          if (s.isWord(start, end, 'case')) {
            return s.states.node(_case, flags: _subject, parent: frame);
          }
          if (frame?.mode == _case && s.isWord(start, end, 'esac')) {
            return frame!.parent;
          }
        }
      } else if ((s.isWord(start, end, '[') || s.isWord(start, end, '[[')) &&
          whole) {
        s.emit(TokenKind.punctuation, end);
        commandStarts = false;
        inTest = s.isWord(start, end, '[[');
      } else {
        s.emit(TokenKind.function, end);
        commandStarts = false;
      }
    }
    return frame;
  }

  /// Offset after the `)` of the pattern at [TokenScanner.pos], or `-1`. Sets
  /// [_richPattern] when the pattern has more to it than names and `|`.
  int _patternEnd() {
    _richPattern = false;
    final n = s.length;
    var i = s.pos;
    if (i < n && s.unitAt(i) == chOpenParen) {
      i++;
    }
    while (true) {
      while (i < n) {
        final u = s.unitAt(i);
        if (!_inPattern(u)) {
          break;
        }
        if (_isPlain(u)) {
          _richPattern = _richPattern || u == chBacktick;
          i++;
        } else if (i > s.pos && s.unitAt(i - 1) == chEquals) {
          _noPatternBefore = i; // the value of an assignment
          return -1;
        } else {
          _richPattern = true;
          i = _partEnd(i);
        }
      }
      // `@(a|b)` and its kin, whose parens are part of the pattern.
      if (i > s.pos &&
          i < n &&
          s.unitAt(i) == chOpenParen &&
          _isGlobMark(s.unitAt(i - 1))) {
        final end = _groupEnd(i, code: false);
        if (end >= 0) {
          _richPattern = true;
          i = end;
          continue;
        }
      }
      var j = i;
      while (j < n && _isSpace(s.unitAt(j))) {
        j++;
      }
      if (j < n && s.unitAt(j) == chBar) {
        i = j + 1;
        while (i < n && _isSpace(s.unitAt(i))) {
          i++;
        }
        continue;
      }
      if (i < n && s.unitAt(i) == chCloseParen) {
        return i + 1;
      }
      _noPatternBefore = i;
      return -1;
    }
  }

  static bool _isGlobMark(int u) => switch (u) {
    chAt || chStar || chPlus || chQuestion || chBang => true,
    _ => false,
  };

  /// Offset after the `)` that closes the `(` at [open], or `-1`. Only [code],
  /// as in `$(...)`, has blanks and operators between the words of a group.
  int _groupEnd(int open, {required bool code}) {
    var depth = 0;
    var i = open;
    while (i < s.length) {
      final u = s.unitAt(i);
      if (u == chOpenParen) {
        depth++;
        i++;
      } else if (u == chCloseParen) {
        i++;
        if (--depth == 0) {
          return i;
        }
      } else if (!code && u != chBar && !_inPattern(u)) {
        return -1;
      } else if (code && u == chDollar && s.unitAt(i + 1) == chOpenParen) {
        i++; // counted here: [_partEnd] would scan it again
      } else {
        i = _isPlain(u) ? i + 1 : _partEnd(i);
      }
    }
    return -1;
  }

  static bool _isPlain(int u) =>
      u != chQuote && u != chDoubleQuote && u != chBackslash && u != chDollar;

  /// End of the part of a pattern at [from]: a string, an expansion, an escaped
  /// unit, or a single one. The line ends an unclosed string.
  int _partEnd(int from) {
    final u = s.unitAt(from);
    if (u == chBackslash) {
      return from + 1 < s.length ? from + 2 : from + 1;
    }
    if (u == chQuote) {
      final close = s.indexOfChar(chQuote, from + 1);
      return close < 0 ? s.length : close + 1;
    }
    if (u == chDoubleQuote) {
      var i = from + 1;
      while (i < s.length) {
        final v = s.unitAt(i);
        if (v == chDoubleQuote) {
          return i + 1;
        }
        i += v == chBackslash ? 2 : 1;
      }
      return s.length;
    }
    if (u == chDollar && s.unitAt(from + 1) == chOpenBrace) {
      final close = _braceEnd(from + 1, plainQuote: false);
      return close < 0 ? s.length : close;
    }
    if (u == chDollar && s.unitAt(from + 1) == chOpenParen) {
      final end = _groupEnd(from + 1, code: true);
      return end < 0 ? s.length : end;
    }
    return from + 1;
  }

  /// Whether a pattern starts at [TokenScanner.pos]. Lexes it through its `)`
  /// too, unless it is a [_richPattern], which [pattern] does.
  bool _casePattern() {
    if (s.pos < _noPatternBefore) {
      return false;
    }
    final end = _patternEnd();
    if (end < 0) {
      return false;
    }
    if (_richPattern) {
      return true;
    }
    while (s.pos < end - 1) {
      final c = s.current;
      if (c == chBar || c == chOpenParen) {
        s.emitLength(
          c == chBar ? TokenKind.operator : TokenKind.punctuation,
          1,
        );
      } else {
        // Bounded by the pattern, not the line.
        var bar = s.pos + 1;
        while (bar < end - 1 && s.unitAt(bar) != chBar) {
          bar++;
        }
        s.emit(TokenKind.plain, bar);
      }
    }
    s.emitLength(TokenKind.punctuation, 1);
    return true;
  }

  void _heredocStart() {
    final strip = s.peek(2) == chMinus;
    s.emitLength(TokenKind.operator, strip ? 3 : 2);
    s.emit(TokenKind.plain, s.skipBlanks());
    final start = s.pos;
    final len = s.length;
    var end = start;
    while (end < len) {
      final u = s.unitAt(end);
      if (isBlankUnit(u) ||
          _isControl(u) ||
          u == chLess ||
          u == chGreater ||
          u == chOpenParen ||
          u == chCloseParen) {
        break;
      }
      end++;
    }
    if (end == start) {
      return;
    }
    // Strip `'`, `"`, and `\` without RegExp or StringBuffer on common cases.
    var quoted = false;
    var innerQuoteOrSlash = false;
    for (var i = start; i < end; i++) {
      final u = s.unitAt(i);
      if (u == chQuote || u == chDoubleQuote || u == chBackslash) {
        quoted = true;
        if (i > start && i < end - 1) {
          innerQuoteOrSlash = true;
          break;
        }
      }
    }
    final String delimiter;
    var lang = 0;
    if (!quoted) {
      delimiter = s.substring(start, end);
    } else if (!innerQuoteOrSlash &&
        end - start >= 2 &&
        (s.unitAt(start) == chQuote || s.unitAt(start) == chDoubleQuote) &&
        s.unitAt(end - 1) == s.unitAt(start)) {
      delimiter = s.substring(start + 1, end - 1);
      if (delimiter.isNotEmpty) {
        final language = s.registry.byScannerRange(s, start + 1, end - 1);
        if (language != null && language != Language.plain) {
          lang = s.registry.idOf(language) + 1;
        }
      }
    } else {
      final buf = StringBuffer();
      for (var i = start; i < end; i++) {
        final u = s.unitAt(i);
        if (u != chQuote && u != chDoubleQuote && u != chBackslash) {
          buf.writeCharCode(u);
        }
      }
      delimiter = buf.toString();
      if (delimiter.isNotEmpty) {
        final language = s.registry.byName(delimiter);
        if (language != null && language != Language.plain) {
          lang = s.registry.idOf(language) + 1;
        }
      }
    }
    s.emit(TokenKind.string, end);
    if (delimiter.isNotEmpty) {
      (heredocs ??= <(String, int, int)>[]).add((
        delimiter,
        (strip ? _stripTabs : 0) | (quoted ? _literal : 0),
        lang,
      ));
    }
  }

  LexStateNode? _dollarFrame(LexStateNode? outer) {
    final next = s.peek(1);
    if (next == chOpenParen &&
        s.peek(2) == chOpenParen &&
        _calculates(s.pos + 1)) {
      s.emitLength(TokenKind.punctuation, 3);
      return s.states.node(_arithmetic, parent: outer);
    }
    if (next == chOpenParen) {
      s.emitLength(TokenKind.punctuation, 2);
      commandStarts = true;
      return s.states.node(_command, parent: outer);
    }
    if (next == chQuote && outer?.mode != _double && outer?.mode != _heredoc) {
      s.emitLength(TokenKind.string, 2);
      return s.states.node(_ansi, parent: outer);
    }
    if (next == chOpenBrace) {
      return _braced(outer);
    }
    _variable();
    return null;
  }

  /// Brackets deeper than this are not matched ahead of the lexer, so a line of
  /// many unclosed ones takes linear time.
  static const _maxScanDepth = 16;

  /// Whether the `((` at [open] starts arithmetic rather than a subshell in a
  /// subshell or in a substitution, as in `$((cd a; ls) | wc)`.
  bool _calculates(int open) {
    var depth = 0;
    final len = s.length;
    for (var i = open; i < len; i++) {
      final u = s.unitAt(i);
      if (u == chOpenParen) {
        if (++depth > _maxScanDepth) {
          break;
        }
      } else if (u == chCloseParen) {
        depth--;
        if (depth == 1) {
          return s.unitAt(i + 1) == chCloseParen;
        }
      } else if (!_isPlain(u) &&
          (u != chDollar || s.unitAt(i + 1) == chOpenBrace)) {
        i = _partEnd(i) - 1;
      }
    }
    // Goes on: a name and an argument make a command.
    var i = s.skipBlanks(open + 2);
    final name = i;
    i = s.scanIdentifier(i);
    final after = s.skipBlanks(i);
    if (i == name || after == i || after >= len) {
      return true;
    }
    final u = s.unitAt(after);
    return !(isIdentPartUnit(u) ||
        u == chQuote ||
        u == chDoubleQuote ||
        u == chDollar ||
        u == chMinus && isIdentStartUnit(s.unitAt(after + 1)));
  }

  /// Lexes the `${` at [TokenScanner.pos], through its `}` if that is on the
  /// line.
  LexStateNode? _braced(LexStateNode? outer) {
    final len = s.length;
    var at = s.pos + 2;
    for (var i = at; i < len; i++) {
      final u = s.unitAt(i);
      if (u == chCloseBrace) {
        s.emit(TokenKind.variable, i + 1);
        return null;
      }
      if (u == chOpenBrace || !_isPlain(u) && u != chDollar) {
        break;
      }
    }
    if (s.unitAt(at) == chBang) {
      at++;
    }
    final name = at;
    at = s.scanIdentifier(at);
    if (at == name && at < len && _isSpecialParameter(s.unitAt(at))) {
      at++;
    }
    if (s.unitAt(at) == chOpenBracket && !_noCloseBracket) {
      final close = s.indexOfChar(chCloseBracket, at);
      _noCloseBracket = close < 0;
      at = close < 0 ? at : close + 1;
    }
    final inHeredoc = outer?.mode == _heredoc;
    // Quotes keep their meaning in the pattern of `"${x%'}'}"`.
    final plainQuote =
        (inHeredoc ||
            outer?.mode == _double ||
            outer?.mode == _parameter && outer!.flags & _plainQuote != 0) &&
        _takesWord(s.unitAt(at));
    final end = _braceEnd(s.pos + 1, plainQuote: plainQuote);
    if (end >= 0) {
      s.emit(TokenKind.variable, end);
      return null;
    }
    // An unfinished `${name` ends with the line, and so does all in a heredoc,
    // whose delimiter must stay in reach.
    if (at >= len || isBlankUnit(s.unitAt(at)) || inHeredoc) {
      s.emit(TokenKind.variable, len);
      return null;
    }
    s.emit(TokenKind.variable, at);
    return s.states.node(
      _parameter,
      flags: plainQuote ? _plainQuote : 0,
      parent: outer,
    );
  }

  /// Whether a word rather than a pattern follows [operator] in `${name...}`.
  static bool _takesWord(int operator) => switch (operator) {
    chColon || chMinus || chPlus || chEquals || chQuestion => true,
    _ => false,
  };

  LexStateNode? parameter(LexStateNode frame) {
    final plainQuote = frame.flags & _plainQuote != 0;
    for (var i = s.pos; i < s.length; i++) {
      final u = s.unitAt(i);
      if (u == chCloseBrace) {
        s.emit(TokenKind.variable, i + 1);
        commandStarts = false;
        return frame.parent;
      } else if (u == chBackslash) {
        s
          ..emit(TokenKind.variable, i)
          ..emit(TokenKind.escape, s.characterEnd(i + 1));
        i = s.pos - 1;
      } else if (u == chDoubleQuote || u == chQuote && !plainQuote) {
        s
          ..emit(TokenKind.variable, i)
          ..emitLength(TokenKind.string, 1);
        return s.states.node(u == chQuote ? _single : _double, parent: frame);
      } else if (u == chBacktick) {
        s
          ..emit(TokenKind.variable, i)
          ..emitLength(TokenKind.punctuation, 1);
        commandStarts = true;
        return s.states.node(_backquote, parent: frame);
      } else if (u == chDollar) {
        s.emit(TokenKind.variable, i);
        final opened = _dollarFrame(frame);
        if (opened != null) {
          return opened;
        }
        i = s.pos - 1;
      }
    }
    s.emitRest(TokenKind.variable);
    return frame;
  }

  /// Offset after the `}` that closes the `{` at [open], or `-1` when the line
  /// has none.
  ///
  /// That is the first one after nested expansions, but the balanced one shows
  /// the default of `${x:-{}}` better.
  int _braceEnd(int open, {required bool plainQuote}) {
    var depth = 0;
    var nested = 0;
    var first = -1;
    var inSingle = false;
    var inDouble = false;
    final len = s.length;
    for (var i = open; i < len; i++) {
      final unit = s.unitAt(i);
      if (!inSingle && unit == chBackslash) {
        i++;
        continue;
      }
      if (unit == chQuote && !inDouble && !plainQuote) {
        inSingle = !inSingle;
        continue;
      }
      if (!inSingle && unit == chDoubleQuote) {
        inDouble = !inDouble;
        continue;
      }
      if (!inSingle && !inDouble) {
        if (unit == chOpenBrace) {
          if (++depth > _maxScanDepth) {
            break;
          }
          if (i > open && s.unitAt(i - 1) == chDollar) {
            nested++;
          }
        } else if (unit == chCloseBrace) {
          if (--depth == 0) {
            return i + 1;
          }
          if (nested > 0) {
            nested--;
          } else if (first < 0) {
            first = i + 1;
          }
        }
      }
    }
    return first;
  }

  void _variable() {
    final next = s.peek(1);
    if (next == chOpenBracket && _oldArithmeticEnd() > 0) {
      s.emit(TokenKind.variable, _oldArithmeticEnd());
    } else if (isIdentStartUnit(next)) {
      s.emit(TokenKind.variable, s.scanIdentifier(s.pos + 1));
    } else if (_isSpecialParameter(next)) {
      s.emitLength(TokenKind.variable, 2);
    } else {
      s.emitLength(TokenKind.plain, 1);
    }
  }

  /// End of a deprecated `$[...]` expression, or `-1` when it does not close
  /// before a quote.
  int _oldArithmeticEnd() {
    final len = s.length;
    for (var i = s.pos + 2; i < len; i++) {
      final u = s.unitAt(i);
      if (u == chCloseBracket) {
        return i + 1;
      }
      if (u == chQuote || u == chDoubleQuote || u == chDollar) {
        break;
      }
    }
    return -1;
  }

  void _escape() => s.emit(TokenKind.escape, s.characterEnd(s.pos + 1));

  LexStateNode? expanding(LexStateNode frame) {
    final quoted = frame.mode == _double;
    while (!s.atEnd) {
      final end = quoted
          ? s.scanUntil4(chBackslash, chDollar, chBacktick, chDoubleQuote)
          : s.scanUntil3(chBackslash, chDollar, chBacktick);
      s.emit(TokenKind.string, end);
      final c = s.current;
      if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      } else if (c == chBackslash) {
        final next = s.peek(1);
        if (next < 0 ||
            next == chDollar ||
            next == chBacktick ||
            next == chBackslash ||
            quoted && next == chDoubleQuote) {
          _escape();
        } else {
          s.emit(TokenKind.string, s.characterEnd(s.pos + 1));
        }
      } else if (c == chBacktick) {
        s.emitLength(TokenKind.punctuation, 1);
        commandStarts = true;
        return s.states.node(_backquote, parent: frame);
      } else if (c == chDollar) {
        final opened = _dollarFrame(frame);
        if (opened != null) {
          return opened;
        }
      }
    }
    return frame;
  }

  LexStateNode? single(LexStateNode frame) {
    final close = s.indexOfChar(chQuote);
    s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
    return close < 0 ? frame : frame.parent;
  }

  LexStateNode? ansi(LexStateNode frame) {
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(chQuote, chBackslash));
      if (s.current == chQuote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      }
      if (s.current == chBackslash) {
        _escape();
      }
    }
    return frame;
  }

  LexStateNode? arithmetic(LexStateNode frame) {
    var current = frame;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        s.emit(TokenKind.variable, s.scanIdentifier());
      } else if (c == chDollar) {
        final opened = _dollarFrame(current);
        if (opened != null) {
          return opened;
        }
      } else if (c == chOpenParen) {
        s.emitLength(TokenKind.punctuation, 1);
        current = current.withFlags(current.flags + 1);
      } else if (c == chCloseParen) {
        if (current.flags == 0 && s.peek(1) == chCloseParen) {
          s.emitLength(TokenKind.punctuation, 2);
          commandStarts = current.text.isNotEmpty; // `do` may follow at once
          return current.parent;
        }
        s.emitLength(TokenKind.punctuation, 1);
        if (current.flags > 0) {
          current = current.withFlags(current.flags - 1);
        }
      } else if (_isArithmeticOperator(c)) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return current;
  }
}

bool _wordStarts(int unit) =>
    unit < 0 ||
    isBlankUnit(unit) ||
    _isControl(unit) ||
    unit == chOpenParen ||
    unit == chCloseParen ||
    unit == chBacktick;

bool _numberStarts(int unit) =>
    _wordStarts(unit) || unit == chLess || unit == chGreater || unit == 0x3D;

bool _endsWord(int unit) =>
    isBlankUnit(unit) ||
    _isControl(unit) ||
    unit == chLess ||
    unit == chGreater ||
    unit == chOpenParen ||
    unit == chCloseParen ||
    unit == chBacktick;

bool _inWord(int unit) =>
    !_endsWord(unit) &&
    unit != chQuote &&
    unit != chDoubleQuote &&
    unit != chBackslash &&
    unit != chDollar;

bool _isControl(int unit) =>
    unit == chSemicolon || unit == chAmp || unit == chBar;
