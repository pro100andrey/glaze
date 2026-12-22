/// Elixir and HEEx/LEEx template language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Elixir (`.ex`, `.exs`, `mix.exs`, `.heex`, `.leex`): keywords, constants,
/// PascalCase module aliases, `:atom` and `kw:` keys, `@doc`/`@moduledoc`/
/// `@typedoc` triple-quoted docstrings, `~r`/`~s`/`~w`/`~S` sigils, and
/// `#{...}` interpolation.
const elixirLanguage = Language(
  name: 'elixir',
  aliases: ['ex', 'exs'],
  extensions: ['ex', 'exs', 'heex', 'leex'],
  fileNames: ['mix.exs'],
  interpreters: ['elixir'],
  lexer: _ElixirLexer(),
);

const _string = 0; // flags: _double | _triple | _doc | _interp
const _sigil = 1; // flags: closeUnit | (_triple << 8) | (_doc << 16)
const _interpFrame = 2;

const _double = 1;
const _triple = 2;
const _doc = 4;
const _allowInterp = 8;

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);

const _kwBit = 1;
const _constBit = 2;

final _words = WordTable.combine([
  (
    'after alias and case catch cond def defdelegate defexception defguard '
            'defguardp defimpl defmacro defmacrop defmodule defoverridable '
            'defp defprotocol defstruct do else end fn for if import in not '
            'or quote raise receive require rescue super throw try unless '
            'unquote unquote_splicing use when with'
        .split(' '),
    _kwBit,
  ),
  (const ['true', 'false', 'nil'], _constBit),
]);

final _docAttrs = WordSet.split('doc moduledoc typedoc');

final class _ElixirLexer extends Lexer {
  const _ElixirLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil3(_doubleQuote, _quote, _tilde) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    var docNext = false;
    while (!s.atEnd) {
      if (frame == null) {
        final res = _code(s, docNext);
        frame = res.$1;
        docNext = res.$2;
      } else {
        frame = switch (frame.mode) {
          _string => _stringBody(s, frame),
          _sigil => _sigilBody(s, frame),
          _interpFrame => _interpolate(s, frame),
          _ => _code(s, false).$1,
        };
        docNext = false;
      }
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _interpolate(TokenScanner s, LexStateNode frame) {
    final ended = s.embedBalanced(
      this,
      _braces,
      balance: frame.flags,
      inner: s.states.idOf(frame.inner),
    );
    if (ended) {
      s.emitLength(TokenKind.interpolation, 1);
      return frame.parent;
    }
    return s.states.node(
      _interpFrame,
      flags: s.embedBalance,
      parent: frame.parent,
      inner: s.states[s.embedGuest],
    );
  }

  (LexStateNode?, bool) _code(TokenScanner s, bool initialDoc) {
    final len = s.length;
    var docNext = initialDoc;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      final expectDoc = docNext;
      docNext = false;
      if (c == _hash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _at && isIdentStartUnit(s.peek(1))) {
        final from = s.pos + 1;
        final end = s.scanIdentifier(from);
        docNext = s.hasWord(_docAttrs, from, end);
        s.emit(TokenKind.annotation, end);
      } else if (c == _tilde && isAlphaUnit(s.peek(1))) {
        final res = _openSigil(s, expectDoc);
        if (res != null) {
          return (res, false);
        }
      } else if (c == _doubleQuote || c == _quote) {
        final triple = s.peek(1) == c && s.peek(2) == c;
        final flags =
            (c == _doubleQuote ? _double : 0) |
            (triple ? _triple : 0) |
            (expectDoc ? _doc : 0) |
            _allowInterp;
        final kind = expectDoc ? TokenKind.docComment : TokenKind.string;
        s.emitLength(kind, triple ? 3 : 1);
        final frame = s.states.node(_string, flags: flags);
        final next = _stringBody(s, frame);
        if (next != null) {
          return (next, false);
        }
      } else if (c == _colon && isIdentStartUnit(s.peek(1))) {
        s.emit(TokenKind.constant, _scanAtomEnd(s, s.pos + 1));
      } else if (c == _question && s.pos + 1 < len) {
        final end = s.peek(1) == _backslash
            ? (s.pos + 2 < len ? s.characterEnd(s.pos + 2) : len)
            : s.characterEnd(s.pos + 1);
        s.emit(TokenKind.number, end);
      } else if (c == _openBrace || c == _closeBrace) {
        if (s.balance()) {
          return (null, false);
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final next = end < len ? s.unitAt(end) : -1;
        final after = next == _question || next == _bang ? end + 1 : end;
        if (after < len &&
            s.unitAt(after) == _colon &&
            s.unitAt(after + 1) != _colon) {
          s.emit(TokenKind.key, after + 1);
        } else {
          final tag = s.lookupLastWord(_words, start, end);
          final TokenKind kind;
          if ((tag & _constBit) != 0 && after == end) {
            kind = TokenKind.constant;
          } else if ((tag & _kwBit) != 0 && after == end) {
            kind = TokenKind.keyword;
          } else if ((s.wordFlags & wordStartsUpper) != 0) {
            kind = TokenKind.type;
          } else if (after < len && s.unitAt(after) == _openParen) {
            kind = TokenKind.function;
          } else {
            kind = TokenKind.plain;
          }
          s.emit(kind, after);
        }
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return (null, docNext);
  }

  LexStateNode? _openSigil(TokenScanner s, bool expectDoc) {
    final letter = s.peek(1);
    final open = s.peek(2);
    final close = _sigilClose(open);
    if (close < 0) {
      s.emitLength(TokenKind.operator, 1);
      return null;
    }
    final triple =
        (open == _doubleQuote || open == _quote) &&
        s.peek(3) == open &&
        s.peek(4) == open;
    final interp = isLowerUnit(letter) ? _allowInterp : 0;
    final kind = expectDoc ? TokenKind.docComment : TokenKind.string;
    s.emitLength(kind, triple ? 5 : 3);
    final flags =
        close |
        (triple ? _triple << 8 : 0) |
        (expectDoc ? _doc << 8 : 0) |
        (interp << 8);
    return _sigilBody(s, s.states.node(_sigil, flags: flags));
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final f = frame.flags;
    final quote = (f & _double) != 0 ? _doubleQuote : _quote;
    final triple = (f & _triple) != 0;
    final kind = (f & _doc) != 0 ? TokenKind.docComment : TokenKind.string;
    final len = s.length;
    while (!s.atEnd) {
      s.emit(kind, s.scanUntil3(quote, _backslash, _hash));
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == quote) {
        if (!triple) {
          s.emitLength(kind, 1);
          return frame.parent;
        }
        if (s.peek(1) == quote && s.peek(2) == quote) {
          s.emitLength(kind, 3);
          return frame.parent;
        }
        s.emitLength(kind, 1);
      } else if (c == _backslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else if (c == _hash && s.peek(1) == _openBrace) {
        s.emitLength(TokenKind.interpolation, 2);
        if (s.embedBalanced(this, _braces)) {
          s.emitLength(TokenKind.interpolation, 1);
        } else {
          return s.states.node(
            _interpFrame,
            flags: s.embedBalance,
            parent: frame,
            inner: s.states[s.embedGuest],
          );
        }
      } else {
        s.emitLength(kind, 1);
      }
    }
    return frame;
  }

  LexStateNode? _sigilBody(TokenScanner s, LexStateNode frame) {
    final close = frame.flags & 0xFF;
    final sub = frame.flags >> 8;
    final triple = (sub & _triple) != 0;
    final interp = (sub & _allowInterp) != 0;
    final kind = (sub & _doc) != 0 ? TokenKind.docComment : TokenKind.string;
    final len = s.length;
    while (!s.atEnd) {
      final stop = interp
          ? s.scanUntil3(close, _backslash, _hash)
          : s.scanUntil2(close, _backslash);
      s.emit(kind, stop);
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == close) {
        if (!triple) {
          final after = s.scanFlags(charLower, s.pos + 1);
          s.emit(kind, after);
          return frame.parent;
        }
        if (s.peek(1) == close && s.peek(2) == close) {
          final after = s.scanFlags(charLower, s.pos + 3);
          s.emit(kind, after);
          return frame.parent;
        }
        s.emitLength(kind, 1);
      } else if (c == _backslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else if (interp && c == _hash && s.peek(1) == _openBrace) {
        s.emitLength(TokenKind.interpolation, 2);
        if (s.embedBalanced(this, _braces)) {
          s.emitLength(TokenKind.interpolation, 1);
        } else {
          return s.states.node(
            _interpFrame,
            flags: s.embedBalance,
            parent: frame,
            inner: s.states[s.embedGuest],
          );
        }
      } else {
        s.emitLength(kind, 1);
      }
    }
    return frame;
  }
}

int _sigilClose(int open) => switch (open) {
  0x28 => 0x29,
  0x5B => 0x5D,
  0x7B => 0x7D,
  0x3C => 0x3E,
  0x2F || 0x7C || 0x22 || 0x27 => open,
  _ => -1,
};

int _scanAtomEnd(TokenScanner s, int from) {
  var i = s.scanIdentifier(from);
  if (i < s.length && (s.unitAt(i) == _question || s.unitAt(i) == _bang)) {
    i++;
  }
  return i;
}

const _hash = 0x23;
const _at = 0x40;
const _tilde = 0x7E;
const _colon = 0x3A;
const _question = 0x3F;
const _bang = 0x21;
const _doubleQuote = 0x22;
const _quote = 0x27;
const _backslash = 0x5C;
const _openParen = 0x28;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
