/// R and R Markdown language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// R (`.r`, `.rmd`, `.rprofile`): keywords, constants, `#'` Roxygen2 doc
/// comments, `#` comments, `r"(...)"` / `R"-(...)-"` raw strings, quoted
/// backtick names, `%...%` infix operators, `<-`/`->`/`|>`/`::` operators,
/// dotted identifiers, and `42L`/`1i` numeric literals.
const rLanguage = Language(
  name: 'r',
  aliases: ['rlang', 'rscript'],
  extensions: ['r', 'rmd'],
  fileNames: ['.rprofile'],
  interpreters: ['rscript', 'r'],
  lexer: _RLexer(),
);

const _string = 0; // flags: quote unit
const _rawString = 1; // text holds closing delimiter

final _keywords = WordSet.split(
  'if else repeat while function for in next break return library require',
);

final _constants = WordSet.split(
  'TRUE FALSE NULL Inf NaN NA NA_integer_ NA_real_ NA_complex_ NA_character_ '
  'T F',
);

final class _RLexer extends Lexer {
  const _RLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil2(_doubleQuote, _quote) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _string => _stringBody(s, frame!),
        _rawString => _rawBody(s, frame!),
        _ => _code(s),
      };
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _rawBody(TokenScanner s, LexStateNode frame) {
    if (frame.text.isNotEmpty) {
      final close = s.indexOf(frame.text);
      s.emit(
        TokenKind.string,
        close < 0 ? s.length : close + frame.text.length,
      );
      return close < 0 ? frame : frame.parent;
    }
    final dashes = frame.flags >>> 16;
    final closeBrace = (frame.flags >>> 8) & 0xFF;
    final quote = frame.flags & 0xFF;
    final len = s.length;
    final needed = dashes + 2;
    final limit = len - needed;
    var i = s.pos;
    while (i <= limit) {
      final at = s.indexOfChar(closeBrace, i);
      if (at < 0 || at > limit) {
        break;
      }
      var match = true;
      for (var d = 1; d <= dashes; d++) {
        if (s.unitAt(at + d) != _minus) {
          match = false;
          break;
        }
      }
      if (match && s.unitAt(at + dashes + 1) == quote) {
        s.emit(TokenKind.string, at + needed);
        return frame.parent;
      }
      i = at + 1;
    }
    s.emitRest(TokenKind.string);
    return frame;
  }

  LexStateNode? _code(TokenScanner s) {
    final len = s.length;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _hash) {
        s.emitRest(
          s.peek(1) == _quote ? TokenKind.docComment : TokenKind.comment,
        );
      } else if ((c == 0x72 || c == 0x52) &&
          (s.peek(1) == _doubleQuote || s.peek(1) == _quote)) {
        final raw = _openRaw(s);
        if (raw != null) {
          return raw;
        }
        s.emitLength(TokenKind.plain, 1);
      } else if (c == _doubleQuote || c == _quote) {
        s.emitLength(TokenKind.string, 1);
        final next = _stringBody(s, s.states.node(_string, flags: c));
        if (next != null) {
          return next;
        }
      } else if (c == _backtick) {
        final close = s.indexOfChar(_backtick, s.pos + 1);
        s.emit(TokenKind.variable, close < 0 ? len : close + 1);
      } else if (c == _percent) {
        final close = s.indexOfChar(_percent, s.pos + 1);
        s.emit(TokenKind.operator, close < 0 ? s.pos + 1 : close + 1);
      } else if (isIdentStartUnit(c) || (c == _dot && isAlphaUnit(s.peek(1)))) {
        final start = s.pos;
        final end = _scanRIdent(s, start);
        final TokenKind kind;
        if (s.hasWord(_keywords, start, end)) {
          kind = TokenKind.keyword;
        } else if (s.hasWord(_constants, start, end)) {
          kind = TokenKind.constant;
        } else if (end + 1 < len &&
            s.unitAt(end) == _colon &&
            s.unitAt(end + 1) == _colon) {
          kind = TokenKind.namespace;
        } else if (end < len && s.unitAt(end) == _openParen) {
          kind = TokenKind.function;
        } else {
          kind = TokenKind.plain;
        }
        s.emit(kind, end);
      } else if (isDigitUnit(c) || (c == _dot && isDigitUnit(s.peek(1)))) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == _openBrace ||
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
    final quote = s.peek(1);
    final dashesStart = s.pos + 2;
    var i = dashesStart;
    while (i < len && s.unitAt(i) == _minus) {
      i++;
    }
    if (i >= len) {
      return null;
    }
    final closeBrace = _rawClose(s.unitAt(i));
    if (closeBrace < 0) {
      return null;
    }
    final dashCount = i - dashesStart;
    s.emit(TokenKind.string, i + 1);
    if (dashCount <= 1023) {
      return s.states.node(
        _rawString,
        flags: (dashCount << 16) | (closeBrace << 8) | quote,
      );
    }
    final dashes = s.substring(dashesStart, i);
    final closer =
        '${String.fromCharCode(closeBrace)}$dashes'
        '${String.fromCharCode(quote)}';
    return s.states.node(_rawString, text: closer);
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final quote = frame.flags;
    final len = s.length;
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(quote, _backslash));
      if (s.atEnd) {
        break;
      }
      if (s.current == quote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
    return frame;
  }
}

int _scanRIdent(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final u = s.unitAt(i);
    if (isIdentPartUnit(u) || u == _dot) {
      i++;
    } else {
      break;
    }
  }
  return i;
}

int _rawClose(int open) => switch (open) {
  0x28 => 0x29,
  0x5B => 0x5D,
  0x7B => 0x7D,
  _ => -1,
};

const _hash = 0x23;
const _dot = 0x2E;
const _minus = 0x2D;
const _percent = 0x25;
const _colon = 0x3A;
const _doubleQuote = 0x22;
const _quote = 0x27;
const _backtick = 0x60;
const _backslash = 0x5C;
const _openParen = 0x28;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
