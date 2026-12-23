/// Markdown and MDX language definition and lexer.
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import 'php.dart';
import 'yaml.dart';

/// Markdown (including MDX): headings, blockquotes, lists, task boxes, rules,
/// tables, HTML comments, inline formatting, zero-substring `<...>` autolinks,
/// YAML front matter, and fenced code blocks with zero-substring guest
/// language lookup via `registry.byScannerRange`.
const markdownLanguage = Language(
  name: 'markdown',
  aliases: ['md', 'mkd', 'mdown', 'mdx'],
  extensions: ['md', 'markdown', 'mkd', 'mdown', 'mdx', 'rmd'],
  editing: EditingData(
    blockComment: (open: '<!--', close: '-->'),
    quotes: '`',
  ),
  lexer: _MarkdownLexer(),
);

const _htmlComment = 0;
const _fence = 1;
const _frontMatter = 2;
const _list = 3; // flags: _closed, and the block quotes around the list

const _closed =
    1; // no paragraph is open, so that unindented text ends the list
const _listQuoteShift = 1;

const _tilde = 0x10000;
const _fenceLength = 0xFFFF;
const _sniffPhp = 0x20000;
const _quoteShift = 18;
const _maxQuoteDepth = 63;
const _indentShift = 24; // columns before the opening fence
const _maxIndent = 63;
const _lookahead = 256;
const _maxTicks = 30; // a longer run of backticks is text

const RawEmbedExit _fenceEnd = _FenceEnd();
const RawEmbedExit _frontMatterEnd = _FrontMatterEnd();

final Uint8List _mdSpecial = _buildMdSpecial();

Uint8List _buildMdSpecial() {
  final table = Uint8List(128);
  for (final c in const [
    chBackslash,
    chBacktick,
    chStar,
    chUnderscore,
    chOpenBracket,
    chBang,
    chLess,
    chBar,
  ]) {
    table[c] = 1;
  }
  return table;
}

final class _MarkdownLexer extends Lexer {
  const _MarkdownLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => _run(s, state, skip: false);

  @override
  StateId skipLine(TokenScanner s, StateId state) => _run(s, state, skip: true);

  StateId _run(TokenScanner s, StateId state, {required bool skip}) {
    final pooled = s.lexerScratch;
    final _Line line;
    if (pooled is _Line) {
      s.lexerScratch = null;
      line = pooled..reset(s);
    } else {
      line = _Line(s);
    }
    var frame = s.states[state];
    if (frame != null &&
        frame.mode == _fence &&
        _quotePrefix(s, _quotesOf(frame)) < 0) {
      // The block quote holding the fence ended, and the fence with it.
      frame = frame.parent;
    }
    if (s.atEnd && frame != null && frame.mode == _list) {
      frame = _afterBlank(frame, 0);
    }
    if (frame == null && s.isFirstLine && _isFrontMatterMark(s, '---')) {
      s
        ..emitRest(TokenKind.punctuation)
        ..lexerScratch = line;
      return s.states.idOf(s.states.node(_frontMatter));
    }
    if (s.atEnd && (frame?.mode == _fence || frame?.mode == _frontMatter)) {
      // A guest may care about blank lines, as Bash does after a `\`.
      frame = frame!.mode == _fence
          ? line.fenced(frame)
          : line.frontMatter(frame);
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _htmlComment => line.htmlComment(frame!),
        _fence => line.fenced(frame!),
        _frontMatter => line.frontMatter(frame!),
        _ => line.block(frame, skip: skip),
      };
    }
    s.lexerScratch = line;
    return s.states.idOf(frame);
  }
}

/// Number of block quotes around [list].
int _listQuotes(LexStateNode list) => list.flags >> _listQuoteShift;

/// [list] once nothing on the next line can continue its text.
LexStateNode? _close(LexStateNode? list) =>
    list?.withFlags(list.flags | _closed);

/// What a blank line inside [quotes] block quotes leaves of [list].
LexStateNode? _afterBlank(LexStateNode? list, int quotes) =>
    list == null || quotes < _listQuotes(list) ? null : _close(list);

/// Number of block quotes around [fence].
int _quotesOf(LexStateNode fence) =>
    (fence.flags >> _quoteShift) & _maxQuoteDepth;

/// Offset past [depth] block quote markers at the start of the line, or `-1`
/// when the line has fewer.
int _quotePrefix(TokenScanner s, int depth) {
  var i = 0;
  for (var n = 0; n < depth; n++) {
    i = s.skipBlanks(i);
    if (s.unitAt(i) != chGreater) {
      return -1;
    }
    i++;
    if (s.unitAt(i) == chSpace) {
      i++;
    }
  }
  return i;
}

final class _FrontMatterEnd extends RawEmbedExit {
  const _FrontMatterEnd();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) =>
      from == 0 &&
          (_isFrontMatterMark(s, '---') || _isFrontMatterMark(s, '...'))
      ? 0
      : limit;
}

bool _isFrontMatterMark(TokenScanner s, String mark) {
  if (!s.startsWithAt(mark, 0)) {
    return false;
  }
  final len = s.length;
  for (var i = mark.length; i < len; i++) {
    if (!isBlankUnit(s.unitAt(i))) {
      return false;
    }
  }
  return true;
}

final class _FenceEnd extends RawEmbedExit {
  const _FenceEnd();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) =>
      _closesFence(s, hostFrame.flags, from) ? from : limit;
}

bool _closesFence(TokenScanner s, int flags, int from) {
  final mark = flags & _tilde != 0 ? chTilde : chBacktick;
  final len = s.length;
  final start = s.skipBlanks(from);
  final end = s.scanRunOf(mark, start);
  if (end - start < (flags & _fenceLength)) {
    return false;
  }
  return s.skipBlanks(end) == len;
}

final class _Line {
  _Line(this.s);

  TokenScanner s;
  var _noCode = 0;
  // Where no code span of a length opens any more, for the lengths in
  // [_noCode]: at the run that found no closer and past it.
  final _noCodeFrom = Int32List(_maxTicks);
  var _noStar = 0;
  var _noUnderscore = 0;

  void reset(TokenScanner scanner) {
    s = scanner;
    _noCode = 0;
    _noStar = 0;
    _noUnderscore = 0;
  }

  LexStateNode? htmlComment(LexStateNode frame) {
    final close = s.indexOf('-->');
    s.emit(TokenKind.comment, close < 0 ? s.length : close + 3);
    return close < 0 ? frame : frame.parent;
  }

  LexStateNode? frontMatter(LexStateNode frame) {
    final next = s.embed(yamlLanguage.lexer, frame, _frontMatterEnd);
    if (identical(next, frame.parent)) {
      s.emitRest(TokenKind.punctuation);
    }
    return next;
  }

  LexStateNode? fenced(LexStateNode start) {
    var frame = start;
    final depth = _quotesOf(frame);
    if (depth > 0 && s.pos == 0) {
      final prefix = _quotePrefix(s, depth);
      if (prefix > 0) {
        s.emit(TokenKind.punctuation, prefix);
      }
    }
    if (frame.flags & _sniffPhp != 0) {
      final first = s.skipBlanks(s.pos);
      if (first < s.length && !_closesFence(s, frame.flags, s.pos)) {
        frame = frame.withInner(
          s.unitAt(first) == chLess ? null : phpCodeFrame(s.states),
          flags: frame.flags & ~_sniffPhp,
        );
      }
    }
    if (frame.lang == 0) {
      if (_closesFence(s, frame.flags, s.pos)) {
        s.emitRest(TokenKind.markupCode);
        return frame.parent;
      }
      s.emitRest(TokenKind.markupCode);
      return frame;
    }
    // The guest starts where the fence did, so that its own checks for the
    // start of a line hold.
    final indent = frame.flags >> _indentShift;
    if (indent > 0 && (s.pos == 0 || depth > 0)) {
      var to = s.pos;
      while (to - s.pos < indent && isBlankUnit(s.unitAt(to))) {
        to++;
      }
      s.emit(TokenKind.plain, to);
    }
    final guest = s.registry.at(frame.lang - 1).lexer;
    final next = s.embed(guest, frame, _fenceEnd, rebase: true);
    if (identical(next, frame.parent)) {
      s.emitRest(TokenKind.markupCode);
    }
    return next;
  }

  LexStateNode? block(LexStateNode? list, {required bool skip}) {
    // The list that text on this line belongs to, and the one that any other
    // block does: unindented text may go on with a paragraph of the list.
    var context = list;
    var outer = list;
    final lineStart = s.pos;
    s.emit(TokenKind.plain, s.skipBlanks());
    if (s.atEnd) {
      return lineStart == 0 ? _afterBlank(list, 0) : _close(list);
    }
    var indented = _isIndented(lineStart);
    var quotes = 0;
    var contentStart = lineStart;
    var c = s.current;
    // Whether the lists of the lines above still have to be matched.
    var matching = list != null && lineStart == 0;
    while (true) {
      if (matching) {
        final depth = _listQuotes(list!);
        final inside =
            quotes > depth || quotes == depth && s.pos > contentStart;
        if (!inside && (c != chGreater || quotes == depth)) {
          outer = null;
          if (list.flags & _closed != 0 || c == chGreater) {
            context = null;
          }
        }
        matching = c == chGreater && quotes < depth;
      }
      if (c == chGreater) {
        if (quotes < _maxQuoteDepth) {
          quotes++;
        }
        s.emitLength(TokenKind.punctuation, 1);
        final after = s.pos;
        contentStart = s.current == chSpace ? after + 1 : after;
        s.emit(TokenKind.plain, s.skipBlanks());
        indented = _isIndented(after + 1);
      } else if ((c == chMinus || c == chStar || c == chPlus) &&
          _isBlankOrEnd(s.peek(1))) {
        if (_isRule(s.pos)) {
          s.emitRest(TokenKind.punctuation);
          return _close(outer);
        }
        context = outer = _openList(quotes);
        s
          ..emitLength(TokenKind.punctuation, 1)
          ..emit(TokenKind.plain, s.skipBlanks());
        _taskBox();
      } else if (isDigitUnit(c) && _orderedMarker()) {
        context = outer = _openList(quotes);
        final end = s.scanFlags(charDigit);
        s
          ..emit(TokenKind.punctuation, end + 1)
          ..emit(TokenKind.plain, s.skipBlanks());
        _taskBox();
      } else {
        break;
      }
      if (s.atEnd) {
        return _afterBlank(outer, quotes);
      }
      c = s.current;
    }
    if (c == chBacktick || c == chTilde) {
      final fence = _openFence(
        _close(outer),
        quotes,
        indent: s.pos - contentStart,
        isCode: indented && outer == null,
      );
      if (fence != null) {
        return fence;
      }
    }
    if (c == chHash) {
      final end = s.scanRunOf(chHash);
      if (end - s.pos <= 6 && (end == s.length || isBlankUnit(s.unitAt(end)))) {
        if (skip || s.indexOfChar(chBacktick, end) < 0) {
          s.emitRest(TokenKind.markupHeading);
        } else {
          _emitAround(TokenKind.markupHeading, s.length);
        }
        return _close(outer);
      }
    }
    if ((c == chEquals || c == chMinus) && _onlyOf(s.pos, c)) {
      s.emitRest(
        c == chEquals ? TokenKind.markupHeading : TokenKind.punctuation,
      );
      return _close(outer);
    }
    if ((c == chStar || c == chUnderscore) && _isRule(s.pos)) {
      s.emitRest(TokenKind.punctuation);
      return _close(outer);
    }
    if (c == chLess && s.startsWith('<!--')) {
      s.emitLength(TokenKind.comment, 4);
      final close = s.indexOf('-->');
      s.emit(TokenKind.comment, close < 0 ? s.length : close + 3);
      if (close < 0) {
        return s.states.node(_htmlComment, parent: _close(outer));
      }
    }
    if (context != null && context.flags & _closed != 0) {
      context = context.withFlags(context.flags & ~_closed);
    }
    if (skip) {
      s.advance(s.length - s.pos);
      return context;
    }
    if (c == chOpenBracket && _definition()) {
      return context;
    }
    if (c == chBar) {
      _table();
    } else {
      _inline();
    }
    return context;
  }

  /// Whether the blanks from [from] to [TokenScanner.pos] make indented code.
  bool _isIndented(int from) {
    if (s.pos - from >= 4) {
      return true;
    }
    for (var i = from; i < s.pos; i++) {
      if (s.unitAt(i) == 0x09) {
        return true;
      }
    }
    return false;
  }

  bool _isBlankOrEnd(int unit) => unit == -1 || isBlankUnit(unit);

  bool _isRule(int from) {
    final mark = s.unitAt(from);
    final len = s.length;
    var count = 0;
    for (var i = from; i < len; i++) {
      final c = s.unitAt(i);
      if (c == mark) {
        count++;
      } else if (!isBlankUnit(c)) {
        return false;
      }
    }
    return count >= 3;
  }

  bool _onlyOf(int from, int mark) {
    final end = s.scanRunOf(mark, from);
    return s.skipBlanks(end) == s.length;
  }

  bool _orderedMarker() {
    final end = s.scanFlags(charDigit);
    if (end - s.pos > 9) {
      return false;
    }
    final mark = end < s.length ? s.unitAt(end) : -1;
    return (mark == chDot || mark == chCloseParen) &&
        _isBlankOrEnd(end + 1 < s.length ? s.unitAt(end + 1) : -1);
  }

  void _taskBox() {
    if (s.current == chOpenBracket &&
        s.peek(2) == chCloseBracket &&
        (s.peek(1) == chSpace || foldAscii(s.peek(1)) == 0x78) &&
        _isBlankOrEnd(s.peek(3))) {
      s.emitLength(TokenKind.punctuation, 3);
    }
  }

  LexStateNode _openList(int quotes) =>
      s.states.node(_list, flags: quotes << _listQuoteShift);

  /// Opens the fence at [TokenScanner.pos].
  ///
  /// Text indented by four columns [isCode] already, but MDX has no such code,
  /// so a fence that names a language opens there too.
  LexStateNode? _openFence(
    LexStateNode? list,
    int quotes, {
    required int indent,
    required bool isCode,
  }) {
    final mark = s.current;
    final end = s.scanRunOf(mark);
    final length = end - s.pos;
    if (length < 3) {
      return null;
    }
    if (mark == chBacktick && s.indexOfChar(chBacktick, end) >= 0) {
      return null;
    }
    var nameStart = s.skipBlanks(end);
    // `{r setup, echo=FALSE}` of R Markdown, `{.python}` of Pandoc.
    final braced = s.unitAt(nameStart) == chOpenBrace;
    if (braced) {
      nameStart = s.skipBlanks(nameStart + 1);
      if (s.unitAt(nameStart) == chDot || s.unitAt(nameStart) == chEquals) {
        nameStart++;
      }
    }
    final len = s.length;
    var nameEnd = nameStart;
    while (nameEnd < len) {
      final u = s.unitAt(nameEnd);
      if (isBlankUnit(u) ||
          u == chOpenBrace ||
          u == chComma ||
          braced && u == chCloseBrace) {
        break;
      }
      nameEnd++;
    }
    var lang = 0;
    var sniff = 0;
    if (nameEnd > nameStart) {
      final language = s.registry.byScannerRange(s, nameStart, nameEnd);
      if (language != null && language != Language.plain) {
        lang = s.registry.idOf(language) + 1;
        sniff = identical(language, phpLanguage) ? _sniffPhp : 0;
      }
    }
    if (isCode && lang == 0) {
      return null;
    }
    s.emitRest(TokenKind.markupCode);
    return s.states.node(
      _fence,
      flags:
          (length > _fenceLength ? _fenceLength : length) |
          (mark == chTilde ? _tilde : 0) |
          sniff |
          ((quotes > _maxQuoteDepth ? _maxQuoteDepth : quotes) << _quoteShift) |
          ((indent > _maxIndent ? _maxIndent : indent) << _indentShift),
      lang: lang,
      parent: list,
    );
  }

  bool _definition() {
    final close = _bracketEnd(s.pos);
    if (close < 0 || close + 1 >= s.length || s.unitAt(close + 1) != chColon) {
      return false;
    }
    _emitAround(TokenKind.markupLink, close + 2);
    _inline();
    return true;
  }

  void _table() {
    final len = s.length;
    var rule = true;
    for (var i = s.pos; i < len && rule; i++) {
      final c = s.unitAt(i);
      rule = c == chBar || c == chMinus || c == chColon || isBlankUnit(c);
    }
    if (rule) {
      s.emitRest(TokenKind.punctuation);
      return;
    }
    while (!s.atEnd) {
      if (s.current == chBar) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        _inlineUntil(chBar);
      }
    }
  }

  void _inline() => _inlineUntil(-1);

  void _inlineUntil(int stop) {
    final len = s.length;
    while (!s.atEnd) {
      final c = s.current;
      if (c == stop) {
        return;
      }
      switch (c) {
        case chBackslash:
          final esc = s.pos + 1 < len && _isEscapable(s.unitAt(s.pos + 1));
          s.emit(
            esc ? TokenKind.escape : TokenKind.plain,
            s.pos + (esc ? 2 : 1),
          );
        case chBacktick:
          _codeSpan();
        case chStar || chUnderscore:
          _emphasis(c);
        case chOpenBracket:
          _link(s.pos);
        case chBang when s.peek(1) == chOpenBracket:
          _link(s.pos + 1);
        case chLess:
          _angle();
        default:
          s.emit(TokenKind.plain, s.scanOutsideTable(_mdSpecial, s.pos + 1));
      }
    }
  }

  void _codeSpan() {
    final open = s.scanRunOf(chBacktick);
    final end = _codeEnd(s.pos, open);
    s.emit(
      end < 0 ? TokenKind.plain : TokenKind.markupCode,
      end < 0 ? open : end,
    );
  }

  /// Offset after the code span that the backticks of `[from, open)` open, or
  /// `-1` when they are text.
  int _codeEnd(int from, int open) {
    final length = open - from;
    if (length >= _maxTicks ||
        _noCode & (1 << length) != 0 && from >= _noCodeFrom[length]) {
      return -1;
    }
    var i = open;
    while (true) {
      i = s.indexOfChar(chBacktick, i);
      if (i < 0) {
        _noCode |= 1 << length;
        _noCodeFrom[length] = from;
        return -1;
      }
      final end = s.scanRunOf(chBacktick, i);
      if (end - i == length) {
        return end;
      }
      i = end;
    }
  }

  /// Emits `[pos, to)` as [kind], with its code spans as code.
  void _emitAround(TokenKind kind, int to) {
    var i = s.pos;
    while (i < to) {
      final u = s.unitAt(i);
      if (u == chBackslash) {
        i += 2;
      } else if (u == chBacktick) {
        final open = s.scanRunOf(chBacktick, i);
        final end = _codeEnd(i, open);
        if (end >= 0 && end <= to) {
          s
            ..emit(kind, i)
            ..emit(TokenKind.markupCode, end);
          i = end;
        } else {
          i = open;
        }
      } else {
        i++;
      }
    }
    s.emit(kind, to);
  }

  void _emphasis(int mark) {
    final len = s.length;
    final open = s.scanRunOf(mark);
    final length = open - s.pos;
    final kind = length == 1 ? TokenKind.markupItalic : TokenKind.markupBold;
    final bit = 1 << (length > 3 ? 3 : length);
    final failed = mark == chStar ? _noStar : _noUnderscore;
    final opens =
        open < len &&
        !isBlankUnit(s.unitAt(open)) &&
        (mark == chStar || !_isWordUnit(s.peek(-1)));
    if (opens && failed & bit == 0) {
      var i = open;
      var code = false;
      while (i < len) {
        final u = s.unitAt(i);
        if (u == chBackslash) {
          i += 2;
          continue;
        }
        if (u != mark) {
          // A code span binds tighter: a mark in it closes nothing.
          if (u == chBacktick) {
            final run = s.scanRunOf(chBacktick, i);
            final end = _codeEnd(i, run);
            code = code || end >= 0;
            i = end < 0 ? run : end;
          } else {
            i++;
          }
          continue;
        }
        final end = s.scanRunOf(mark, i);
        final closes =
            end - i == length &&
            !isBlankUnit(s.unitAt(i - 1)) &&
            (mark == chStar || end == len || !_isWordUnit(s.unitAt(end)));
        if (closes) {
          if (code) {
            _emitAround(kind, end);
          } else {
            s.emit(kind, end);
          }
          return;
        }
        i = end;
      }
      if (mark == chStar) {
        _noStar |= bit;
      } else {
        _noUnderscore |= bit;
      }
    }
    s.emit(TokenKind.plain, open);
  }

  bool _isWordUnit(int unit) =>
      isDigitUnit(unit) || isAlphaUnit(unit) || unit >= 0x80;

  int _bracketEnd(int open) {
    final len = s.length;
    final limit = open + _lookahead < len ? open + _lookahead : len;
    var depth = 0;
    for (var i = open; i < limit; i++) {
      final c = s.unitAt(i);
      if (c == chBackslash) {
        i++;
      } else if (c == chOpenBracket) {
        depth++;
      } else if (c == chCloseBracket) {
        if (--depth == 0) {
          return i;
        }
      }
    }
    return -1;
  }

  void _link(int open) {
    final len = s.length;
    final close = _bracketEnd(open);
    if (close >= 0 && close + 1 < len) {
      final after = s.unitAt(close + 1);
      if (after == chOpenParen) {
        final limit = close + 2 + _lookahead < len
            ? close + 2 + _lookahead
            : len;
        var depth = 1;
        for (var i = close + 2; i < limit; i++) {
          final c = s.unitAt(i);
          if (c == chBackslash) {
            i++;
          } else if (c == chOpenParen) {
            depth++;
          } else if (c == chCloseParen && --depth == 0) {
            _emitLink(close, i + 1);
            return;
          }
        }
      } else if (after == chOpenBracket) {
        final end = _bracketEnd(close + 1);
        if (end >= 0) {
          _emitLink(close, end + 1);
          return;
        }
      }
    }
    s.emit(TokenKind.plain, open + 1);
  }

  /// Emits the link up to [end], whose text ends with the `]` at [close].
  void _emitLink(int close, int end) {
    _emitAround(TokenKind.markupLink, close);
    s.emit(TokenKind.markupLink, end);
  }

  /// Zero-substring check for `<scheme:path>` / `<user@host>` autolinks vs
  /// inline HTML tags.
  void _angle() {
    final len = s.length;
    final limit = s.pos + _lookahead < len ? s.pos + _lookahead : len;
    final next = s.peek(1);
    if (isAlphaUnit(next) || next == chSlash) {
      var hasColonOrAt = false;
      var hasSpace = false;
      for (var i = s.pos + 1; i < limit; i++) {
        final c = s.unitAt(i);
        if (c == chGreater) {
          final link = hasColonOrAt && !hasSpace;
          s.emit(link ? TokenKind.markupLink : TokenKind.tag, i + 1);
          return;
        }
        if (c == chLess) {
          break;
        }
        if (c == chColon || c == chAt) {
          hasColonOrAt = true;
        } else if (c == chSpace) {
          hasSpace = true;
        }
      }
    }
    s.emit(TokenKind.plain, s.pos + 1);
  }
}

bool _isEscapable(int unit) => switch (unit) {
  >= 0x21 && <= 0x2F || >= 0x3A && <= 0x40 => true,
  >= 0x5B && <= 0x60 || >= 0x7B && <= 0x7E => true,
  _ => false,
};
