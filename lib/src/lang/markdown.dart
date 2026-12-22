/// Markdown and MDX language definition and lexer.
library;

import 'dart:typed_data';

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import 'yaml.dart';

/// Markdown (including MDX): headings, blockquotes, lists, task boxes, rules,
/// tables, HTML comments, inline formatting, zero-substring `<...>` autolinks,
/// YAML front matter, and fenced code blocks with zero-substring guest
/// language lookup via `registry.byScannerRange`.
const markdownLanguage = Language(
  name: 'markdown',
  aliases: ['md', 'mkd', 'mdown', 'mdx'],
  extensions: ['md', 'markdown', 'mkd', 'mdown', 'mdx'],
  lexer: _MarkdownLexer(),
);

const _htmlComment = 0;
const _fence = 1;
const _frontMatter = 2;

const _tilde = 0x10000;
const _fenceLength = 0xFFFF;
const _lookahead = 256;

const RawEmbedExit _fenceEnd = _FenceEnd();
const RawEmbedExit _frontMatterEnd = _FrontMatterEnd();

final Uint8List _mdSpecial = _buildMdSpecial();

Uint8List _buildMdSpecial() {
  final table = Uint8List(128);
  for (final c in const [
    _backslash,
    _backtick,
    _star,
    _underscore,
    _openBracket,
    _bang,
    _lt,
    _pipe,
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
    if (frame == null && s.isFirstLine && _isFrontMatterMark(s, '---')) {
      s
        ..emitRest(TokenKind.punctuation)
        ..lexerScratch = line;
      return s.states.idOf(s.states.node(_frontMatter));
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _htmlComment => line.htmlComment(frame!),
        _fence => line.fenced(frame!),
        _frontMatter => line.frontMatter(frame!),
        _ => line.block(skip: skip),
      };
    }
    s.lexerScratch = line;
    return s.states.idOf(frame);
  }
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
      from == 0 && _closesFence(s, hostFrame.flags) ? 0 : limit;
}

bool _closesFence(TokenScanner s, int flags) {
  final mark = flags & _tilde != 0 ? _tildeMark : _backtick;
  final len = s.length;
  final start = s.skipBlanks(0);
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

  LexStateNode? fenced(LexStateNode frame) {
    if (frame.lang == 0) {
      if (_closesFence(s, frame.flags)) {
        s.emitRest(TokenKind.markupCode);
        return frame.parent;
      }
      s.emitRest(TokenKind.markupCode);
      return frame;
    }
    final guest = s.registry.at(frame.lang - 1).lexer;
    final next = s.embed(guest, frame, _fenceEnd);
    if (identical(next, frame.parent)) {
      s.emitRest(TokenKind.markupCode);
    }
    return next;
  }

  LexStateNode? block({required bool skip}) {
    s.emit(TokenKind.plain, s.skipBlanks());
    if (s.atEnd) {
      return null;
    }
    var c = s.current;
    while (true) {
      if (c == _gt) {
        s
          ..emitLength(TokenKind.punctuation, 1)
          ..emit(TokenKind.plain, s.skipBlanks());
      } else if ((c == _minus || c == _star || c == _plus) &&
          _isBlankOrEnd(s.peek(1))) {
        if (_isRule(s.pos)) {
          s.emitRest(TokenKind.punctuation);
          return null;
        }
        s
          ..emitLength(TokenKind.punctuation, 1)
          ..emit(TokenKind.plain, s.skipBlanks());
        _taskBox();
      } else if (isDigitUnit(c) && _orderedMarker()) {
        final end = s.scanFlags(charDigit);
        s
          ..emit(TokenKind.punctuation, end + 1)
          ..emit(TokenKind.plain, s.skipBlanks());
        _taskBox();
      } else {
        break;
      }
      if (s.atEnd) {
        return null;
      }
      c = s.current;
    }
    if (c == _backtick || c == _tildeMark) {
      final fence = _openFence();
      if (fence != null) {
        return fence;
      }
    }
    if (c == _hash) {
      final end = s.scanRunOf(_hash);
      if (end - s.pos <= 6 && (end == s.length || isBlankUnit(s.unitAt(end)))) {
        s.emitRest(TokenKind.markupHeading);
        return null;
      }
    }
    if ((c == _equals || c == _minus) && _onlyOf(s.pos, c)) {
      s.emitRest(
        c == _equals ? TokenKind.markupHeading : TokenKind.punctuation,
      );
      return null;
    }
    if ((c == _star || c == _underscore) && _isRule(s.pos)) {
      s.emitRest(TokenKind.punctuation);
      return null;
    }
    if (c == _lt && s.startsWith('<!--')) {
      s.emitLength(TokenKind.comment, 4);
      final close = s.indexOf('-->');
      s.emit(TokenKind.comment, close < 0 ? s.length : close + 3);
      if (close < 0) {
        return s.states.node(_htmlComment);
      }
    }
    if (skip) {
      s.advance(s.length - s.pos);
      return null;
    }
    if (c == _openBracket && _definition()) {
      return null;
    }
    if (c == _pipe) {
      _table();
    } else {
      _inline();
    }
    return null;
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
    return (mark == _dot || mark == _closeParen) &&
        _isBlankOrEnd(end + 1 < s.length ? s.unitAt(end + 1) : -1);
  }

  void _taskBox() {
    if (s.current == _openBracket &&
        s.peek(2) == _closeBracket &&
        (s.peek(1) == _space || foldAscii(s.peek(1)) == 0x78) &&
        _isBlankOrEnd(s.peek(3))) {
      s.emitLength(TokenKind.punctuation, 3);
    }
  }

  LexStateNode? _openFence() {
    final mark = s.current;
    final end = s.scanRunOf(mark);
    final length = end - s.pos;
    if (length < 3) {
      return null;
    }
    if (mark == _backtick && s.indexOfChar(_backtick, end) >= 0) {
      return null;
    }
    final nameStart = s.skipBlanks(end);
    final len = s.length;
    var nameEnd = nameStart;
    while (nameEnd < len) {
      final u = s.unitAt(nameEnd);
      if (isBlankUnit(u) || u == _openBrace || u == _comma) {
        break;
      }
      nameEnd++;
    }
    var lang = 0;
    if (nameEnd > nameStart) {
      final language = s.registry.byScannerRange(s, nameStart, nameEnd);
      if (language != null && language != Language.plain) {
        lang = s.registry.idOf(language) + 1;
      }
    }
    s.emitRest(TokenKind.markupCode);
    return s.states.node(
      _fence,
      flags:
          (length > _fenceLength ? _fenceLength : length) |
          (mark == _tildeMark ? _tilde : 0),
      lang: lang,
    );
  }

  bool _definition() {
    final close = _bracketEnd(s.pos);
    if (close < 0 || close + 1 >= s.length || s.unitAt(close + 1) != _colon) {
      return false;
    }
    s.emit(TokenKind.markupLink, close + 2);
    _inline();
    return true;
  }

  void _table() {
    final len = s.length;
    var rule = true;
    for (var i = s.pos; i < len && rule; i++) {
      final c = s.unitAt(i);
      rule = c == _pipe || c == _minus || c == _colon || isBlankUnit(c);
    }
    if (rule) {
      s.emitRest(TokenKind.punctuation);
      return;
    }
    while (!s.atEnd) {
      if (s.current == _pipe) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        _inlineUntil(_pipe);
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
        case _backslash:
          final esc = s.pos + 1 < len && _isEscapable(s.unitAt(s.pos + 1));
          s.emit(
            esc ? TokenKind.escape : TokenKind.plain,
            s.pos + (esc ? 2 : 1),
          );
        case _backtick:
          _codeSpan();
        case _star || _underscore:
          _emphasis(c);
        case _openBracket:
          _link(s.pos);
        case _bang when s.peek(1) == _openBracket:
          _link(s.pos + 1);
        case _lt:
          _angle();
        default:
          s.emit(TokenKind.plain, s.scanOutsideTable(_mdSpecial, s.pos + 1));
      }
    }
  }

  void _codeSpan() {
    final open = s.scanRunOf(_backtick);
    final length = open - s.pos;
    if (length < 30 && _noCode & (1 << length) == 0) {
      var i = open;
      while (true) {
        i = s.indexOfChar(_backtick, i);
        if (i < 0) {
          _noCode |= 1 << length;
          break;
        }
        final end = s.scanRunOf(_backtick, i);
        if (end - i == length) {
          s.emit(TokenKind.markupCode, end);
          return;
        }
        i = end;
      }
    }
    s.emit(TokenKind.plain, open);
  }

  void _emphasis(int mark) {
    final len = s.length;
    final open = s.scanRunOf(mark);
    final length = open - s.pos;
    final kind = length == 1 ? TokenKind.markupItalic : TokenKind.markupBold;
    final bit = 1 << (length > 3 ? 3 : length);
    final failed = mark == _star ? _noStar : _noUnderscore;
    final opens =
        open < len &&
        !isBlankUnit(s.unitAt(open)) &&
        (mark == _star || !_isWordUnit(s.peek(-1)));
    if (opens && failed & bit == 0) {
      var i = open;
      while (i < len) {
        final u = s.unitAt(i);
        if (u == _backslash) {
          i += 2;
          continue;
        }
        if (u != mark) {
          i++;
          continue;
        }
        final end = s.scanRunOf(mark, i);
        final closes =
            end - i == length &&
            !isBlankUnit(s.unitAt(i - 1)) &&
            (mark == _star || end == len || !_isWordUnit(s.unitAt(end)));
        if (closes) {
          s.emit(kind, end);
          return;
        }
        i = end;
      }
      if (mark == _star) {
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
      if (c == _backslash) {
        i++;
      } else if (c == _openBracket) {
        depth++;
      } else if (c == _closeBracket) {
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
      if (after == _openParen) {
        final limit = close + 2 + _lookahead < len
            ? close + 2 + _lookahead
            : len;
        var depth = 1;
        for (var i = close + 2; i < limit; i++) {
          final c = s.unitAt(i);
          if (c == _backslash) {
            i++;
          } else if (c == _openParen) {
            depth++;
          } else if (c == _closeParen && --depth == 0) {
            s.emit(TokenKind.markupLink, i + 1);
            return;
          }
        }
      } else if (after == _openBracket) {
        final end = _bracketEnd(close + 1);
        if (end >= 0) {
          s.emit(TokenKind.markupLink, end + 1);
          return;
        }
      }
    }
    s.emit(TokenKind.plain, open + 1);
  }

  /// Zero-substring check for `<scheme:path>` / `<user@host>` autolinks vs
  /// inline HTML tags.
  void _angle() {
    final len = s.length;
    final limit = s.pos + _lookahead < len ? s.pos + _lookahead : len;
    final next = s.peek(1);
    if (isAlphaUnit(next) || next == _slash) {
      var hasColonOrAt = false;
      var hasSpace = false;
      for (var i = s.pos + 1; i < limit; i++) {
        final c = s.unitAt(i);
        if (c == _gt) {
          final link = hasColonOrAt && !hasSpace;
          s.emit(link ? TokenKind.markupLink : TokenKind.tag, i + 1);
          return;
        }
        if (c == _lt) {
          break;
        }
        if (c == _colon || c == _at) {
          hasColonOrAt = true;
        } else if (c == _space) {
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

const _backtick = 0x60;
const _tildeMark = 0x7E;
const _hash = 0x23;
const _star = 0x2A;
const _underscore = 0x5F;
const _minus = 0x2D;
const _plus = 0x2B;
const _equals = 0x3D;
const _gt = 0x3E;
const _lt = 0x3C;
const _pipe = 0x7C;
const _bang = 0x21;
const _dot = 0x2E;
const _colon = 0x3A;
const _at = 0x40;
const _space = 0x20;
const _backslash = 0x5C;
const _slash = 0x2F;
const _comma = 0x2C;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBrace = 0x7B;
