/// OCaml, F#, and Reason language definition and lexer.
library;

import '../kernel/ascii.dart';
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
const _verbatim = 3; // F# `@"..."`
const _triple = 4; // F# `"""..."""`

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
        s.scanUntil3(chOpenParen, chDoubleQuote, chOpenBrace) == s.length) {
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
        _verbatim => _verbatimBody(s, frame),
        _triple => _tripleBody(s, frame),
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
    var unclosed = false;
    while (i < len) {
      final at = s.scanUntil4(chOpenParen, chStar, chDoubleQuote, chQuote, i);
      if (at >= len) {
        i = len;
        break;
      }
      final c = s.unitAt(at);
      if (c == chDoubleQuote) {
        // A string inside a comment hides `*)`; a lone quote does not.
        final close = unclosed ? -1 : _stringClose(s, at + 1);
        unclosed = close < 0;
        i = unclosed ? at + 1 : close + 1;
      } else if (c == chQuote &&
          s.unitAt(at + 1) == chDoubleQuote &&
          s.unitAt(at + 2) == chQuote) {
        i = at + 3;
      } else if (c == chQuote &&
          s.unitAt(at + 1) == chBackslash &&
          s.unitAt(at + 3) == chQuote) {
        i = at + 4;
      } else if (c == chOpenParen && s.unitAt(at + 1) == chStar) {
        if (s.unitAt(at + 2) == chCloseParen) {
          i = at + 3; // `(*)`
          continue;
        }
        depth++;
        i = at + 2;
      } else if (c == chStar && s.unitAt(at + 1) == chCloseParen) {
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
      } else if (c == chOpenParen &&
          s.peek(1) == chStar &&
          s.peek(2) == chCloseParen) {
        s.emitLength(TokenKind.operator, 3); // F# multiplication as a value
      } else if (c == chOpenParen && s.peek(1) == chStar) {
        final doc = s.peek(2) == chStar && s.peek(3) != chCloseParen;
        s.emitLength(doc ? TokenKind.docComment : TokenKind.comment, 2);
        return s.states.node(_comment, flags: 2 | (doc ? 1 : 0));
      } else if (c == chSlash && s.peek(1) == chSlash) {
        final doc = s.peek(2) == chSlash && s.peek(3) != chSlash;
        s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
      } else if (c == chAt &&
          s.peek(1) == chDoubleQuote &&
          s.peek(-1) != chAt) {
        // F# verbatim string; `f @@"x"` applies OCaml's `@@` to a plain one.
        s.emitLength(TokenKind.string, 2);
        final next = _verbatimBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (c == chDoubleQuote &&
          s.peek(1) == chDoubleQuote &&
          s.peek(2) == chDoubleQuote) {
        s.emitLength(TokenKind.string, 3);
        final next = _tripleBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        final next = _stringBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (c == chOpenBrace) {
        final raw = _openRaw(s);
        if (raw != null) {
          return raw;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chOpenBracket &&
          (s.peek(1) == chAt || s.peek(1) == chLess)) {
        final close = s.indexOfChar(chCloseBracket, s.pos + 1);
        s.emit(TokenKind.annotation, close < 0 ? len : close + 1);
      } else if (c == chQuote) {
        if (isIdentStartUnit(s.peek(1))) {
          final idEnd = s.scanIdentifier(s.pos + 1);
          if (idEnd < len && s.unitAt(idEnd) == chQuote) {
            s.emit(TokenKind.string, idEnd + 1);
          } else {
            s.emit(TokenKind.type, idEnd);
          }
        } else if (s.peek(1) == chBackslash) {
          final end = s.pos + 2 < len ? s.characterEnd(s.pos + 2) : len;
          s.emit(
            TokenKind.string,
            end < len && s.unitAt(end) == chQuote ? end + 1 : end,
          );
        } else if (s.peek(2) == chQuote) {
          s.emitLength(TokenKind.string, 3);
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if ((c == chTilde || c == chQuestion) &&
          isIdentStartUnit(s.peek(1))) {
        s.emit(TokenKind.variable, s.scanIdentifier(s.pos + 1));
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        var end = s.scanWord();
        while (end < len && s.unitAt(end) == chQuote) {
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
          c == chCloseBrace) {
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
      if (u == chBar) {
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

  static int _stringClose(TokenScanner s, int from) {
    final len = s.length;
    var i = from;
    while (i < len) {
      final c = s.unitAt(i);
      if (c == chDoubleQuote) {
        return i;
      }
      i += c == chBackslash ? 2 : 1;
    }
    return -1;
  }

  LexStateNode? _verbatimBody(TokenScanner s, LexStateNode? frame) {
    while (!s.atEnd) {
      final close = s.indexOfChar(chDoubleQuote);
      if (close < 0) {
        s.emitRest(TokenKind.string);
        break;
      }
      s.emit(TokenKind.string, close);
      if (s.peek(1) != chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return frame?.parent;
      }
      s.emitLength(TokenKind.escape, 2);
    }
    return frame ?? s.states.node(_verbatim);
  }

  LexStateNode? _tripleBody(TokenScanner s, LexStateNode? frame) {
    final close = s.indexOf('"""');
    s.emit(TokenKind.string, close < 0 ? s.length : close + 3);
    return close < 0 ? frame ?? s.states.node(_triple) : frame?.parent;
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode? frame) {
    final len = s.length;
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(chDoubleQuote, chBackslash));
      if (s.atEnd) {
        break;
      }
      if (s.current == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return frame?.parent;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
    return frame ?? s.states.node(_string);
  }
}
