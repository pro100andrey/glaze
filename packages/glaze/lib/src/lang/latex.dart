/// LaTeX and TeX language definition and lexer.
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

/// LaTeX and TeX (`.tex`, `.sty`, `.cls`, `.ltx`): commands, environment
/// names, section titles, math, `\verb`, verbatim environments, and `%`
/// comments.
///
/// A command is a [TokenKind.function], and one that shapes the document, such
/// as `\documentclass`, `\begin`, or `\newcommand`, is a [TokenKind.keyword],
/// so that the structure stands out among the many commands of the text.
///
/// Math is colored over several lines. It ends at a blank line, as in TeX, so
/// that a stray `$` does not color the rest of a file. The content of
/// `verbatim`, `lstlisting`, `minted`, and `comment` is not read as LaTeX.
const latexLanguage = Language(
  name: 'latex',
  aliases: ['tex'],
  extensions: ['tex', 'sty', 'cls', 'ltx'],
  editing: EditingData(lineComment: '%', quotes: r'$'),
  lexer: _LatexLexer(),
);

const _math = 0; // flags: _dollar, _dollars, _paren, or _bracket
const _mathEnv = 1; // flags: environment << 1 | starred
const _raw = 2; // flags: environment << 1 | starred
const _title = 3; // flags: brace depth

const _dollar = 0;
const _dollars = 1;
const _paren = 2;
const _bracket = 3;

/// Names of the environments that are not text: math first, then those whose
/// content is not read.
const _environments = [
  'equation', 'align', 'alignat', 'flalign', 'gather', 'multline', //
  'eqnarray', 'math', 'displaymath', 'dmath',
  'verbatim', 'comment', 'Verbatim', 'BVerbatim', 'lstlisting', 'minted',
];
const _firstRaw = 10;
const _commentEnv = 11;
const _firstWithOptions = 12;
const _mintedEnv = 15;

/// How far a `]` or the `}` of a language is looked for, so that a line with
/// many openers is not read again for each.
const _lookahead = 256;

final _environmentNames = WordTable.of({
  for (var i = 0; i < _environments.length; i++) _environments[i]: i + 1,
});

const _keyword = 1;
const _section = 2;
const _key = 3; // the argument is a label or a file
const _package = 4;
const _link = 5;
const _begin = 6;
const _end = 7;
const _verb = 8;
const _lstinline = 9;
const _mintinline = 10;

final _commands = WordTable.combine([
  (
    'def edef gdef xdef let newcommand renewcommand providecommand '
            'newenvironment renewenvironment newtheorem newcounter newlength '
            'newif setlength addtolength setcounter addtocounter item else fi '
            'ifx if ifnum ifdim iftrue iffalse makeatletter makeatother '
            'NeedsTeXFormat DeclareOption ProcessOptions maketitle '
            'tableofcontents appendix'
        .split(' '),
    _keyword,
  ),
  (
    'part chapter section subsection subsubsection paragraph subparagraph '
            'title caption'
        .split(' '),
    _section,
  ),
  (
    'label ref eqref pageref autoref cref Cref cite citet citep input include '
            'includegraphics bibliography bibliographystyle addbibresource'
        .split(' '),
    _key,
  ),
  (
    'usepackage documentclass RequirePackage LoadClass ProvidesPackage '
            'ProvidesClass'
        .split(' '),
    _package,
  ),
  (const ['url', 'href', 'path'], _link),
  (const ['begin'], _begin),
  (const ['end'], _end),
  (const ['verb', 'Verb'], _verb),
  (const ['lstinline'], _lstinline),
  (const ['mintinline'], _mintinline),
]);

/// The units that can change the state of a section title.
final Uint8List _titleStop = () {
  final table = Uint8List(128);
  for (final unit in const [
    chBackslash,
    chDollar,
    chPercent,
    chOpenBrace,
    chCloseBrace,
  ]) {
    table[unit] = 1;
  }
  return table;
}();

/// The units of text that are not plain.
final Uint8List _textStop = () {
  final table = Uint8List(128)..setAll(0, _titleStop);
  for (final unit in const [
    chAmp,
    chHash,
    chTilde,
    chOpenBracket,
    chCloseBracket,
  ]) {
    table[unit] = 1;
  }
  return table;
}();

final class _LatexLexer extends Lexer {
  const _LatexLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => _lex(s, state, false);

  @override
  StateId skipLine(TokenScanner s, StateId state) => _lex(s, state, true);

  StateId _lex(TokenScanner s, StateId state, bool skip) {
    var frame = s.states[state];
    // A blank line ends a paragraph, and with it any math or title.
    if (frame != null && frame.mode != _raw && s.skipBlanks(0) == s.length) {
      frame = null;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _math || _mathEnv => _mathBody(s, frame!, skip),
        _raw => _rawBody(s, frame!),
        _ => _text(s, frame, skip),
      };
    }
    return s.states.idOf(frame);
  }

  /// Text, or a section title if [frame] is one. Returns when the line ends or
  /// the mode changes.
  LexStateNode? _text(TokenScanner s, LexStateNode? frame, bool skip) {
    final title = frame != null;
    var depth = title ? frame.flags : 0;
    final plain = title ? TokenKind.markupHeading : TokenKind.plain;
    // Inside the `[...]` of a command.
    var options = false;
    // What the next `{...}` holds.
    var argument = 0;
    while (!s.atEnd) {
      if (skip) {
        s.advance(
          (title
                  ? s.scanOutsideTable(_titleStop)
                  : s.scanUntil3(chBackslash, chDollar, chPercent)) -
              s.pos,
        );
        if (s.atEnd) {
          break;
        }
      }
      final c = s.current;
      if (c == chBackslash) {
        final next = s.peek(1);
        if (next == chOpenParen || next == chOpenBracket) {
          s.emitLength(TokenKind.string, 2);
          return s.states.node(
            _math,
            flags: next == chOpenParen ? _paren : _bracket,
            parent: _at(s, frame, depth),
          );
        }
        if (!_isLetter(next)) {
          _controlSymbol(s);
          continue;
        }
        final tag = _commandTag(s);
        switch (tag) {
          case _begin:
            final opened = _beginEnvironment(s, frame, depth);
            if (opened != null) {
              return opened;
            }
          case _end:
            _endEnvironment(s);
          case _section:
            final opened = _heading(s, frame, depth);
            if (opened != null) {
              return opened;
            }
          case _verb || _lstinline || _mintinline:
            _verbatim(s, tag);
          case _link:
            _url(s);
          default:
            argument = tag == _key || tag == _package ? tag : 0;
        }
      } else if (c == chDollar) {
        final twice = s.peek(1) == chDollar;
        s.emitLength(TokenKind.string, twice ? 2 : 1);
        return s.states.node(
          _math,
          flags: twice ? _dollars : _dollar,
          parent: _at(s, frame, depth),
        );
      } else if (c == chPercent) {
        s.emitRest(TokenKind.comment);
      } else if (c == chOpenBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        depth++;
        if (argument != 0 && !skip) {
          _argument(s, argument);
        }
        argument = 0;
      } else if (c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        if (title && --depth == 0) {
          return frame.parent;
        }
      } else if (c == chOpenBracket) {
        final before = s.peek(-1);
        options =
            _isLetter(before) ||
            before == chStar ||
            before == chCloseBrace ||
            before == chCloseBracket ||
            before == chBackslash;
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chCloseBracket) {
        options = false;
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chAmp || c == chTilde) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chHash) {
        _parameter(s);
      } else if (options) {
        _option(s);
      } else {
        argument = 0;
        s.emit(plain, s.scanOutsideTable(_textStop, s.pos + 1));
      }
    }
    return _at(s, frame, depth);
  }

  /// The title [frame] with [depth] open braces.
  LexStateNode? _at(TokenScanner s, LexStateNode? frame, int depth) =>
      frame?.withFlags(
        depth > StateTable.maxDepth ? StateTable.maxDepth : depth,
      );

  /// Emits the command at the cursor and returns its tag.
  int _commandTag(TokenScanner s) {
    final end = _nameEnd(s, s.pos + 1);
    final tag = s.lookupRange(_commands, s.pos + 1, end);
    s.emit(
      tag == 0 || tag == _key || tag == _link || tag >= _verb
          ? TokenKind.function
          : TokenKind.keyword,
      end,
    );
    return tag;
  }

  /// `\%`, `\\`, `\,`, and the like.
  void _controlSymbol(TokenScanner s) {
    final next = s.pos + 1;
    s.emit(TokenKind.escape, next < s.length ? s.characterEnd(next) : next);
  }

  /// The end of the `{name}` at the cursor, or `-1`.
  int _nameClose(TokenScanner s) {
    final open = s.skipBlanks();
    if (s.unitAt(open) != chOpenBrace) {
      return -1;
    }
    var end = _nameEnd(s, open + 1);
    while (s.unitAt(end) == chStar || isDigitUnit(s.unitAt(end))) {
      end++;
    }
    return end > open + 1 && s.unitAt(end) == chCloseBrace ? end : -1;
  }

  /// Emits the `{name}` that ends at [close].
  void _environmentName(TokenScanner s, int close) {
    s
      ..emit(TokenKind.plain, s.skipBlanks())
      ..emitLength(TokenKind.punctuation, 1)
      ..emit(TokenKind.type, close)
      ..emitLength(TokenKind.punctuation, 1);
  }

  /// The environment code of the name between [from] and [to], or `-1`.
  int _environment(TokenScanner s, int from, int to) {
    final star = s.unitAt(to - 1) == chStar ? 1 : 0;
    final found = s.lookupRange(_environmentNames, from, to - star);
    return found == 0 ? -1 : (found - 1) << 1 | star;
  }

  /// `{name}` after `\begin`. Returns the frame of a math or verbatim
  /// environment.
  LexStateNode? _beginEnvironment(
    TokenScanner s,
    LexStateNode? frame,
    int depth,
  ) {
    final close = _nameClose(s);
    if (close < 0) {
      return null;
    }
    final code = _environment(s, s.skipBlanks() + 1, close);
    _environmentName(s, close);
    if (code < 0) {
      return null;
    }
    final index = code >> 1;
    if (index >= _firstWithOptions) {
      _environmentOptions(s, index);
    }
    return s.states.node(
      index < _firstRaw ? _mathEnv : _raw,
      flags: code,
      parent: _at(s, frame, depth),
    );
  }

  void _endEnvironment(TokenScanner s) {
    final close = _nameClose(s);
    if (close >= 0) {
      _environmentName(s, close);
    }
  }

  /// `[options]`, and for `minted` the `{language}`, before the content.
  void _environmentOptions(TokenScanner s, int index) {
    var open = s.skipBlanks();
    if (s.unitAt(open) == chOpenBracket) {
      final close = _closing(s, open);
      s
        ..emit(TokenKind.plain, open)
        ..emitLength(TokenKind.punctuation, 1);
      if (close < 0) {
        s.emitRest(TokenKind.plain);
        return;
      }
      s
        ..emit(TokenKind.plain, close)
        ..emitLength(TokenKind.punctuation, 1);
      open = s.skipBlanks();
    }
    if (index == _mintedEnv && s.unitAt(open) == chOpenBrace) {
      final close = _languageEnd(s, open);
      if (close >= 0) {
        s
          ..emit(TokenKind.plain, open)
          ..emitLength(TokenKind.punctuation, 1)
          ..emit(TokenKind.string, close)
          ..emitLength(TokenKind.punctuation, 1);
      }
    }
  }

  /// The `]` that closes the `[` at [open], ignoring one inside braces, or
  /// `-1` if none is near.
  int _closing(TokenScanner s, int open) {
    final limit = _limit(s, open);
    var depth = 0;
    for (var i = open + 1; i < limit; i++) {
      final c = s.unitAt(i);
      if (c == chBackslash) {
        i++;
      } else if (c == chOpenBrace) {
        depth++;
      } else if (c == chCloseBrace) {
        depth--;
      } else if (c == chCloseBracket && depth <= 0) {
        return i;
      }
    }
    return -1;
  }

  int _limit(TokenScanner s, int open) =>
      open + _lookahead < s.length ? open + _lookahead : s.length;

  /// The `}` of the `{language}` at [open], or `-1` if none is near.
  int _languageEnd(TokenScanner s, int open) {
    final limit = _limit(s, open);
    for (var i = open + 1; i < limit; i++) {
      if (s.unitAt(i) == chCloseBrace) {
        return i;
      }
    }
    return -1;
  }

  /// The `}` that closes the `{` at [open], or `-1`.
  int _closingBrace(TokenScanner s, int open) {
    final len = s.length;
    var depth = 0;
    for (var i = open; i < len; i++) {
      final c = s.unitAt(i);
      if (c == chBackslash) {
        i++;
      } else if (c == chOpenBrace) {
        depth++;
      } else if (c == chCloseBrace && --depth == 0) {
        return i;
      }
    }
    return -1;
  }

  /// `*`, `[short title]`, and `{` after a sectioning command. Returns the
  /// frame of the title.
  LexStateNode? _heading(TokenScanner s, LexStateNode? frame, int depth) {
    if (s.current == chStar) {
      s.emitLength(TokenKind.keyword, 1);
    }
    var open = s.skipBlanks();
    if (s.unitAt(open) == chOpenBracket) {
      final close = _closing(s, open);
      if (close < 0 || s.unitAt(s.skipBlanks(close + 1)) != chOpenBrace) {
        return null;
      }
      s
        ..emit(TokenKind.plain, open)
        ..emitLength(TokenKind.punctuation, 1)
        ..emit(TokenKind.markupHeading, close)
        ..emitLength(TokenKind.punctuation, 1);
      open = s.skipBlanks();
    }
    if (s.unitAt(open) != chOpenBrace) {
      return null;
    }
    s
      ..emit(TokenKind.plain, open)
      ..emitLength(TokenKind.punctuation, 1);
    return s.states.node(_title, flags: 1, parent: _at(s, frame, depth));
  }

  /// The rest of `\verb|x|`, `\lstinline{x}`, or `\mintinline{lang}{x}`.
  void _verbatim(TokenScanner s, int tag) {
    if (s.current == chStar) {
      s.emitLength(TokenKind.function, 1);
    }
    var at = s.skipBlanks();
    if (tag != _verb && s.unitAt(at) == chOpenBracket) {
      final close = _closing(s, at);
      if (close < 0) {
        return;
      }
      s
        ..emit(TokenKind.plain, at)
        ..emitLength(TokenKind.punctuation, 1)
        ..emit(TokenKind.plain, close)
        ..emitLength(TokenKind.punctuation, 1);
      at = s.skipBlanks();
    }
    if (tag == _mintinline && s.unitAt(at) == chOpenBrace) {
      final close = _languageEnd(s, at);
      if (close < 0) {
        return;
      }
      s
        ..emit(TokenKind.plain, at)
        ..emitLength(TokenKind.punctuation, 1)
        ..emit(TokenKind.string, close)
        ..emitLength(TokenKind.punctuation, 1);
      at = s.skipBlanks();
    }
    if (at >= s.length) {
      return;
    }
    final delimiter = s.unitAt(at);
    final close = delimiter == chOpenBrace && tag != _verb
        ? _closingBrace(s, at)
        : s.indexOfChar(delimiter, at + 1);
    s
      ..emit(TokenKind.plain, at)
      ..emit(
        TokenKind.markupCode,
        close < 0 ? s.length : s.characterEnd(close),
      );
  }

  /// `{url}`, where `%` and `#` are part of the address.
  void _url(TokenScanner s) {
    final open = s.skipBlanks();
    if (s.unitAt(open) != chOpenBrace) {
      return;
    }
    final close = _closingBrace(s, open);
    s
      ..emit(TokenKind.plain, open)
      ..emitLength(TokenKind.punctuation, 1);
    if (close < 0) {
      s.emitRest(TokenKind.markupLink);
    } else {
      s
        ..emit(TokenKind.markupLink, close)
        ..emitLength(TokenKind.punctuation, 1);
    }
  }

  /// A label, file, or package name, if the braces hold nothing else.
  void _argument(TokenScanner s, int argument) {
    final len = s.length;
    var i = s.pos;
    while (i < len) {
      final c = s.unitAt(i);
      if (c == chBackslash ||
          c == chPercent ||
          c == chDollar ||
          c == chHash ||
          c == chOpenBrace ||
          c == chCloseBrace) {
        break;
      }
      i++;
    }
    if (s.unitAt(i) == chCloseBrace) {
      s.emit(argument == _package ? TokenKind.namespace : TokenKind.string, i);
    }
  }

  /// `#1`, or `##1` in a definition inside a definition.
  void _parameter(TokenScanner s) {
    final at = s.scanRunOf(chHash);
    if (isDigitUnit(s.unitAt(at))) {
      s.emit(TokenKind.variable, at + 1);
    } else {
      s.emit(TokenKind.plain, at);
    }
  }

  /// One key, value, or separator between `[` and `]`.
  void _option(TokenScanner s) {
    final c = s.current;
    if (c == chEquals) {
      s.emitLength(TokenKind.operator, 1);
    } else if (c == chComma) {
      s.emitLength(TokenKind.punctuation, 1);
    } else if (isBlankUnit(c)) {
      s.emit(TokenKind.plain, s.skipBlanks());
    } else if (isDigitUnit(c)) {
      var end = s.scanFlags(charDigit);
      if (s.unitAt(end) == chDot) {
        end = s.scanFlags(charDigit, end + 1);
      }
      // The unit of a length, as in `3cm`.
      s.emit(TokenKind.number, s.scanFlags(charLower, end));
    } else {
      final len = s.length;
      var end = s.pos + 1;
      while (end < len) {
        final u = s.unitAt(end);
        if (u == chEquals || u == chComma || u < 128 && _textStop[u] != 0) {
          break;
        }
        end++;
      }
      s.emit(
        s.unitAt(end) == chEquals ? TokenKind.attribute : TokenKind.plain,
        end,
      );
    }
  }

  LexStateNode? _rawBody(TokenScanner s, LexStateNode frame) {
    final index = frame.flags >> 1;
    final name = _environments[index];
    final star = frame.flags & 1;
    final kind = index == _commentEnv
        ? TokenKind.comment
        : TokenKind.markupCode;
    var at = s.indexOfChar(chBackslash);
    while (at >= 0) {
      final from = at + 5; // after `\end{`
      final to = from + name.length + star;
      if (s.startsWithAt(r'\end{', at) &&
          s.startsWithAt(name, from) &&
          (star == 0 || s.unitAt(to - 1) == chStar) &&
          s.unitAt(to) == chCloseBrace) {
        // `\end{name}` is text again.
        s
          ..emit(kind, at)
          ..emitLength(TokenKind.keyword, 4);
        _environmentName(s, to);
        return frame.parent;
      }
      at = s.indexOfChar(chBackslash, at + 1);
    }
    s.emitRest(kind);
    return frame;
  }

  LexStateNode? _mathBody(TokenScanner s, LexStateNode frame, bool skip) {
    final closer = frame.mode == _math ? frame.flags : -1;
    while (!s.atEnd) {
      if (skip) {
        s.advance(s.scanUntil3(chBackslash, chDollar, chPercent) - s.pos);
        if (s.atEnd) {
          break;
        }
      }
      final c = s.current;
      if (c == chBackslash) {
        final next = s.peek(1);
        if (next == chCloseParen && closer == _paren ||
            next == chCloseBracket && closer == _bracket) {
          s.emitLength(TokenKind.string, 2);
          return frame.parent;
        }
        if (!_isLetter(next)) {
          _controlSymbol(s);
          continue;
        }
        if (closer < 0 && _endsEnvironment(s, frame.flags)) {
          s.emitLength(TokenKind.keyword, 4);
          _environmentName(s, _nameClose(s));
          return frame.parent;
        }
        final tag = _commandTag(s);
        if (tag == _begin || tag == _end) {
          _endEnvironment(s);
        }
      } else if (c == chDollar) {
        if (closer == _dollar) {
          s.emitLength(TokenKind.string, 1);
          return frame.parent;
        }
        if (closer == _dollars && s.peek(1) == chDollar) {
          s.emitLength(TokenKind.string, 2);
          return frame.parent;
        }
        s.emitLength(TokenKind.string, 1);
      } else if (c == chPercent) {
        s.emitRest(TokenKind.comment);
      } else if (c == chOpenBrace || c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chAmp ||
          c == chCaret ||
          c == chUnderscore ||
          c == chTilde) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chHash) {
        _parameter(s);
      } else if (isDigitUnit(c)) {
        var end = s.scanFlags(charDigit);
        if (s.unitAt(end) == chDot && isDigitUnit(s.unitAt(end + 1))) {
          end = s.scanFlags(charDigit, end + 1);
        }
        s.emit(TokenKind.number, end);
      } else {
        s.emit(TokenKind.string, s.characterEnd(s.pos));
      }
    }
    return frame;
  }

  /// Whether `\end{name}` of the environment [code] is at the cursor.
  bool _endsEnvironment(TokenScanner s, int code) {
    if (!s.startsWith(r'\end')) {
      return false;
    }
    final open = s.skipBlanks(s.pos + 4);
    final name = _environments[code >> 1];
    final to = open + 1 + name.length + (code & 1);
    return s.unitAt(open) == chOpenBrace &&
        s.startsWithAt(name, open + 1) &&
        (code & 1 == 0 || s.unitAt(to - 1) == chStar) &&
        s.unitAt(to) == chCloseBrace;
  }
}

/// Letters, and `@`, which is one in packages and classes.
bool _isLetter(int c) => isAlphaUnit(c) || c == chAt;

int _nameEnd(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len && _isLetter(s.unitAt(i))) {
    i++;
  }
  return i;
}
