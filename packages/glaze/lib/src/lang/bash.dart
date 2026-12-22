/// Bash and POSIX shell language definition and lexer.
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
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
  aliases: ['sh', 'shell', 'zsh'],
  extensions: ['sh', 'bash', 'zsh'],
  fileNames: [
    'pkgbuild',
    '.bashrc',
    '.bash_profile',
    '.profile',
    '.zshrc',
    '.zshenv',
  ],
  interpreters: ['sh', 'bash', 'zsh', 'dash', 'ash', 'ksh'],
  lexer: _BashLexer(),
);

const _command = 0; // $(...) guest
const _backquote = 1;
const _arithmetic = 2; // flags: nested parens
const _double = 3;
const _single = 4;
const _ansi = 5;
const _heredoc = 6; // text: delimiter; flags: _stripTabs | _literal
const _case = 7; // `case` block inside a command substitution
const _array = 8; // `name=(` array literal
const _continuation = 9; // the line ended in `\` after a command name

// Flags of [_case]: 0 inside the commands of a branch.
const _subject = 1; // before `in`
const _pattern = 2; // before the `)` of a pattern, plus 2 per nested paren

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
  (
    'if then else elif while until do time coproc'.split(' '),
    _cmdKwBit,
  ),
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
        if (commandStarts && next == chOpenParen) {
          s.emitLength(TokenKind.punctuation, 2);
          return s.states.node(_arithmetic, parent: current);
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

  /// Lexes a `case` pattern inside `$(...)` through its `)`, which must not end
  /// the substitution.
  LexStateNode? pattern(LexStateNode start) {
    var frame = start;
    var first = true;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      if (c == chHash && _wordStarts(s.peek(-1))) {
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
          return frame;
        }
      } else if (c == chSemicolon || c == chAmp) {
        // Not a pattern: the code is unfinished.
        commandStarts = false;
        return frame.withFlags(0);
      } else if (c == chBar || c == chLess || c == chGreater) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        final from = s.pos;
        final end = _scanWordEnd(from);
        if (first &&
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

  int _patternEnd() {
    final n = s.length;
    var i = s.pos;
    if (i < n && s.unitAt(i) == chOpenParen) {
      i++;
    }
    while (true) {
      while (i < n && _inPattern(s.unitAt(i))) {
        i++;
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

  bool _casePattern() {
    if (s.pos < _noPatternBefore) {
      return false;
    }
    final end = _patternEnd();
    if (end < 0) {
      return false;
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
        var nextBar = s.pos + 1;
        while (nextBar < end - 1 && s.unitAt(nextBar) != chBar) {
          nextBar++;
        }
        s.emit(TokenKind.plain, nextBar);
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
    if (next == chOpenParen && s.peek(2) == chOpenParen) {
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
    _variable();
    return null;
  }

  void _variable() {
    final next = s.peek(1);
    if (next == chOpenBrace) {
      var depth = 0;
      var inSingle = false;
      var inDouble = false;
      final len = s.length;
      var i = s.pos + 1;
      for (; i < len; i++) {
        final unit = s.unitAt(i);
        if (!inSingle && unit == chBackslash) {
          i++;
          continue;
        }
        if (!inDouble && unit == chQuote) {
          inSingle = !inSingle;
          continue;
        }
        if (!inSingle && unit == chDoubleQuote) {
          inDouble = !inDouble;
          continue;
        }
        if (!inSingle && !inDouble) {
          if (unit == chOpenBrace) {
            depth++;
          } else if (unit == chCloseBrace && --depth == 0) {
            break;
          }
        }
      }
      s.emit(TokenKind.variable, i < len ? i + 1 : len);
    } else if (next == chOpenBracket && _oldArithmeticEnd() > 0) {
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
          commandStarts = false;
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
