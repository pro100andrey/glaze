/// OCaml, F#, and Reason language definitions and their lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// OCaml (`.ml`, `.mli`, `.mll`, `.mly`): nested `(* ... *)` / `(** ... *)`
/// comments, `{id|...|id}` raw quoted strings, `'a` type variables vs `'c'`
/// character literals, attributes, labels, constructors, and keywords.
///
/// `//` is an operator here; see [fsharpLanguage] and [reasonLanguage].
const ocamlLanguage = Language(
  name: 'ocaml',
  aliases: ['ml', 'mli'],
  extensions: ['ml', 'mli', 'mll', 'mly'],
  interpreters: ['ocaml', 'utop'],
  editing: EditingData(
    blockComment: (open: '(*', close: '*)'),
    quotes: '"',
  ),
  lexer: _OcamlLexer(_ocaml),
);

/// F# (`.fs`, `.fsi`, `.fsx`): [ocamlLanguage] with `//` / `///` comments,
/// `(*)` as an operator, `@"..."` and triple-quoted strings, `[<...>]`
/// attributes, and `{| ... |}` records instead of raw strings.
const fsharpLanguage = Language(
  name: 'fsharp',
  aliases: ['fs', 'fsi', 'fsx', 'f#'],
  extensions: ['fs', 'fsi', 'fsx'],
  interpreters: ['fsharpi'],
  editing: EditingData(
    lineComment: '//',
    blockComment: (open: '(*', close: '*)'),
    quotes: '"',
  ),
  lexer: _OcamlLexer(_fsharp),
);

/// Reason (`.re`, `.rei`): [ocamlLanguage] with `//` and nested `/* ... */`
/// comments.
const reasonLanguage = Language(
  name: 'reason',
  aliases: ['reasonml'],
  extensions: ['re', 'rei'],
  editing: doubleQuotedCEditing,
  lexer: _OcamlLexer(_reason),
);

// Dialects. A keyword of one has its bit in [_words].
const _ocaml = 1;
const _fsharp = 2;
const _reason = 4;

const _comment = 0; // flags: (depth << 1) | doc
const _string = 1;
const _rawString = 2; // text holds `|id}`
const _verbatim = 3; // F# `@"..."`
const _triple = 4; // F# `"""..."""`

const _typeBit = 8;
const _constBit = 16;

final _words = WordTable.combine([
  (
    'and as assert asr begin class constraint do done downto else end '
            'exception external for fun function functor if in include '
            'inherit initializer land lazy let lor lsl lsr lxor match method '
            'mod module mutable new nonrec object of open or private rec sig '
            'struct then to try type val virtual when while with'
        .split(' '),
    _ocaml,
  ),
  (
    'abstract and as asr assert async base begin class default delegate do '
            'done downcast downto elif else end exception extern finally '
            'fixed for fun function global if in inherit inline interface '
            'internal land lazy let lor lsl lsr lxor match member mod module '
            'mutable namespace new null of open or override private public rec '
            'return select sig static struct then to try type upcast use '
            'val void when while with yield'
        .split(' '),
    _fsharp,
  ),
  (
    'and as assert asr begin class constraint do done downto else end esfun '
            'exception external for fun function functor if in include '
            'inherit initializer land lazy let lor lsl lsr lxor mod module '
            'mutable new nonrec object of open or pri pub rec sig struct '
            'switch then to try type val virtual when while with'
        .split(' '),
    _reason,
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
  const _OcamlLexer(this._dialect);

  final int _dialect;

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil3(
              _dialect == _reason ? chSlash : chOpenParen,
              chDoubleQuote,
              chOpenBrace,
            ) ==
            s.length) {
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
    final open = _dialect == _reason ? chSlash : chOpenParen;
    final shut = _dialect == _reason ? chSlash : chCloseParen;
    final len = s.length;
    var i = s.pos;
    var unclosed = false;
    while (i < len) {
      final at = s.scanUntil4(open, chStar, chDoubleQuote, chQuote, i);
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
      } else if (c == open && s.unitAt(at + 1) == chStar) {
        if (_dialect == _fsharp && s.unitAt(at + 2) == chCloseParen) {
          i = at + 3; // `(*)`
          continue;
        }
        depth++;
        i = at + 2;
      } else if (c == chStar && s.unitAt(at + 1) == shut) {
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
    final fsharp = _dialect == _fsharp;
    final open = _dialect == _reason ? chSlash : chOpenParen;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (fsharp &&
          c == chOpenParen &&
          s.peek(1) == chStar &&
          s.peek(2) == chCloseParen) {
        s.emitLength(TokenKind.operator, 3); // multiplication as a value
      } else if (c == open && s.peek(1) == chStar) {
        final after = s.peek(3);
        final doc =
            s.peek(2) == chStar && after != chCloseParen && after != chSlash;
        s.emitLength(doc ? TokenKind.docComment : TokenKind.comment, 2);
        return s.states.node(_comment, flags: 2 | (doc ? 1 : 0));
      } else if (_dialect != _ocaml && c == chSlash && s.peek(1) == chSlash) {
        final doc = s.peek(2) == chSlash && s.peek(3) != chSlash;
        s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
      } else if (fsharp && c == chAt && s.peek(1) == chDoubleQuote) {
        s.emitLength(TokenKind.string, 2);
        final next = _verbatimBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (fsharp &&
          c == chDoubleQuote &&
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
        final raw = fsharp ? null : _openRaw(s);
        if (raw != null) {
          return raw;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chOpenBracket && s.peek(1) == (fsharp ? chLess : chAt)) {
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
        } else if ((tag & _dialect) != 0) {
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
