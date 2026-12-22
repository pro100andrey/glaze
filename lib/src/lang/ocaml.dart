/// OCaml, F#, and Reason language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// OCaml, F#, and Reason (`.ml`, `.mli`, `.fs`, `.fsi`, `.fsx`, `.re`,
/// `.rei`): nested `(* ... *)` / `(** ... *)` comments, F# `//`/`///`
/// comments, `{id|...|id}` raw quoted strings, `'a` type variables vs `'c'`
/// character literals, attributes, labels, constructors, and keywords.
const ocamlLanguage = Language(
  name: 'ocaml',
  aliases: ['ml', 'mli', 'fsharp', 'fs', 'reason'],
  extensions: ['ml', 'mli', 'mll', 'mly', 'fs', 'fsi', 'fsx', 're', 'rei'],
  interpreters: ['ocaml', 'utop'],
  lexer: _OcamlLexer(),
);

const _comment = 0; // flags: (depth << 1) | doc
const _string = 1;
const _rawString = 2; // text holds `|id}`

const _kwBit = 1;
const _typeBit = 2;
const _constBit = 4;

final _words = WordTable.combine([
  (
    'and as assert asr begin class constraint do done downto else end '
            'exception external for fun function functor if in include '
            'inherit initializer land lazy let lor lsl lsr lxor match '
            'method mod module mutable new nonrec object of open or private '
            'rec sig struct then to try type val virtual when while with '
            'abstract async base default delegate elif extern finally global '
            'interface member namespace override return select static use '
            'yield'
        .split(' '),
    _kwBit,
  ),
  (
    'bool bytes char exn float int int32 int64 list option ref result string '
            'unit array seq map set decimal byte sbyte uint32 uint64 obj'
        .split(' '),
    _typeBit,
  ),
  (const ['true', 'false', 'None', 'Some', 'Ok', 'Error'], _constBit),
]);

final class _OcamlLexer extends Lexer {
  const _OcamlLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil3(_openParen, _doubleQuote, _openBrace) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame),
        _rawString => _rawBody(s, frame!),
        _ => _code(s),
      };
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final doc = frame.flags & 1;
    final kind = doc == 1 ? TokenKind.docComment : TokenKind.comment;
    var depth = frame.flags >> 1;
    final len = s.length;
    var i = s.pos;
    while (i < len) {
      final at = s.scanUntil2(_openParen, _star, i);
      if (at >= len) {
        i = len;
        break;
      }
      final c = s.unitAt(at);
      if (c == _openParen && s.unitAt(at + 1) == _star) {
        depth++;
        i = at + 2;
      } else if (c == _star && s.unitAt(at + 1) == _closeParen) {
        depth--;
        i = at + 2;
        if (depth == 0) {
          s.emit(kind, i);
          return frame.parent;
        }
      } else {
        i = at + 1;
      }
    }
    s.emit(kind, i);
    final clamped = depth > StateTable.maxDepth ? StateTable.maxDepth : depth;
    return frame.withFlags((clamped << 1) | doc);
  }

  LexStateNode? _rawBody(TokenScanner s, LexStateNode frame) {
    final close = s.indexOf(frame.text);
    s.emit(TokenKind.string, close < 0 ? s.length : close + frame.text.length);
    return close < 0 ? frame : frame.parent;
  }

  LexStateNode? _code(TokenScanner s) {
    final len = s.length;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _openParen && s.peek(1) == _star) {
        final doc = s.peek(2) == _star && s.peek(3) != _closeParen;
        s.emitLength(doc ? TokenKind.docComment : TokenKind.comment, 2);
        return s.states.node(_comment, flags: 2 | (doc ? 1 : 0));
      } else if (c == _slash && s.peek(1) == _slash) {
        final doc = s.peek(2) == _slash && s.peek(3) != _slash;
        s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
      } else if (c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        final next = _stringBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (c == _openBrace) {
        final raw = _openRaw(s);
        if (raw != null) {
          return raw;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == _openBracket &&
          (s.peek(1) == _at || s.peek(1) == _less)) {
        final close = s.indexOfChar(_closeBracket, s.pos + 1);
        s.emit(TokenKind.annotation, close < 0 ? len : close + 1);
      } else if (c == _quote) {
        if (isIdentStartUnit(s.peek(1))) {
          final idEnd = s.scanIdentifier(s.pos + 1);
          if (idEnd < len && s.unitAt(idEnd) == _quote) {
            s.emit(TokenKind.string, idEnd + 1);
          } else {
            s.emit(TokenKind.type, idEnd);
          }
        } else if (s.peek(1) == _backslash) {
          final end = s.pos + 2 < len ? s.characterEnd(s.pos + 2) : len;
          s.emit(
            TokenKind.string,
            end < len && s.unitAt(end) == _quote ? end + 1 : end,
          );
        } else if (s.peek(2) == _quote) {
          s.emitLength(TokenKind.string, 3);
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if ((c == _tilde || c == _question) &&
          isIdentStartUnit(s.peek(1))) {
        s.emit(TokenKind.variable, s.scanIdentifier(s.pos + 1));
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        var end = s.scanWord();
        while (end < len && s.unitAt(end) == _quote) {
          end++;
        }
        final tag = s.lookupLastWord(_words, start, end);
        final TokenKind kind;
        if ((tag & _constBit) != 0) {
          kind = TokenKind.constant;
        } else if ((tag & _kwBit) != 0) {
          kind = TokenKind.keyword;
        } else if ((tag & _typeBit) != 0 ||
            (s.wordFlags & wordStartsUpper) != 0) {
          kind = TokenKind.type;
        } else {
          kind = TokenKind.plain;
        }
        s.emit(kind, end);
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == _closeBrace) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return null;
  }

  LexStateNode? _openRaw(TokenScanner s) {
    final len = s.length;
    var i = s.pos + 1;
    while (i < len && i - s.pos <= 24) {
      final u = s.unitAt(i);
      if (u == _pipe) {
        final closer = i == s.pos + 1 ? '|}' : '|${s.substring(s.pos + 1, i)}}';
        s.emit(TokenKind.string, i + 1);
        return s.states.node(_rawString, text: closer);
      }
      if (!isLowerUnit(u) && u != 0x5F) {
        return null;
      }
      i++;
    }
    return null;
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode? frame) {
    final len = s.length;
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(_doubleQuote, _backslash));
      if (s.atEnd) {
        break;
      }
      if (s.current == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return frame?.parent;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
    return frame ?? s.states.node(_string);
  }
}

const _openParen = 0x28;
const _closeParen = 0x29;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _star = 0x2A;
const _slash = 0x2F;
const _at = 0x40;
const _less = 0x3C;
const _pipe = 0x7C;
const _tilde = 0x7E;
const _question = 0x3F;
const _doubleQuote = 0x22;
const _quote = 0x27;
const _backslash = 0x5C;
