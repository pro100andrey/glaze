/// Nix expression language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Nix (`flake.nix`, `default.nix`, `shell.nix`, `configuration.nix`):
/// keywords, constants, `#`/`/* */` comments, `"..."` and `''...''` multiline
/// strings with `${...}` interpolation and `''` escapes, `<path>` search paths,
/// relative paths, and attribute keys.
const nixLanguage = Language(
  name: 'nix',
  extensions: ['nix'],
  fileNames: ['flake.nix', 'default.nix', 'shell.nix', 'configuration.nix'],
  lexer: _NixLexer(),
);

const _comment = 0;
const _doubleString = 1;
const _indentedString = 2;
const _interp = 3;

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);

final _keywords = WordSet.split(
  'assert else if in inherit let or rec then with',
);
final _constants = WordSet.split('true false null');

final class _NixLexer extends Lexer {
  const _NixLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil3(_slash, _doubleQuote, _quote) == s.length) {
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
        _doubleString => _stringBody(s, frame),
        _indentedString => _indentedBody(s, frame),
        _interp => _interpolate(s, frame!),
        _ => _code(s),
      };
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
      _interp,
      flags: s.embedBalance,
      parent: frame.parent,
      inner: s.states[s.embedGuest],
    );
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final close = s.indexOf('*/');
    s.emit(TokenKind.comment, close < 0 ? s.length : close + 2);
    return close < 0 ? frame : frame.parent;
  }

  LexStateNode? _code(TokenScanner s) {
    final len = s.length;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _hash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _slash && s.peek(1) == _star) {
        final close = s.indexFrom('*/', s.pos + 2);
        if (close >= 0) {
          s.emit(TokenKind.comment, close + 2);
          continue;
        }
        s.emitRest(TokenKind.comment);
        return s.states.node(_comment);
      } else if (c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        final next = _stringBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (c == _quote && s.peek(1) == _quote) {
        s.emitLength(TokenKind.string, 2);
        final next = _indentedBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (c == _less && isIdentStartUnit(s.peek(1))) {
        final close = _searchPathEnd(s, s.pos + 1);
        if (close > 0) {
          s.emit(TokenKind.string, close + 1);
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if ((c == _dot && s.peek(1) == _slash) ||
          (c == _dot && s.peek(1) == _dot && s.peek(2) == _slash)) {
        s.emit(TokenKind.string, _pathEnd(s, s.pos));
      } else if (c == _openBrace || c == _closeBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = _scanIdent(s, start);
        final after = s.skipBlanks(end);
        final member = s.peek(-1) == _dot;
        final TokenKind kind;
        if (member) {
          kind = TokenKind.property;
        } else if (s.hasWord(_keywords, start, end)) {
          kind = TokenKind.keyword;
        } else if (s.hasWord(_constants, start, end)) {
          kind = TokenKind.constant;
        } else if (after < len &&
            s.unitAt(after) == _equals &&
            s.unitAt(after + 1) != _equals) {
          kind = TokenKind.key;
        } else {
          kind = TokenKind.plain;
        }
        s.emit(kind, end);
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
    return null;
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode? frame) {
    final len = s.length;
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil3(_doubleQuote, _backslash, _dollar));
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        return frame?.parent;
      }
      if (c == _backslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else if (c == _dollar && s.peek(1) == _openBrace) {
        s.emitLength(TokenKind.interpolation, 2);
        if (s.embedBalanced(this, _braces)) {
          s.emitLength(TokenKind.interpolation, 1);
        } else {
          return s.states.node(
            _interp,
            flags: s.embedBalance,
            parent: frame ?? s.states.node(_doubleString),
            inner: s.states[s.embedGuest],
          );
        }
      } else {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame ?? s.states.node(_doubleString);
  }

  LexStateNode? _indentedBody(TokenScanner s, LexStateNode? frame) {
    final len = s.length;
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(_quote, _dollar));
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == _quote && s.peek(1) == _quote) {
        final third = s.peek(2);
        if (third == _quote || third == _dollar) {
          s.emitLength(TokenKind.escape, 3);
        } else if (third == _backslash) {
          final end = s.pos + 3 < len ? s.characterEnd(s.pos + 3) : len;
          s.emit(TokenKind.escape, end);
        } else {
          s.emitLength(TokenKind.string, 2);
          return frame?.parent;
        }
      } else if (c == _dollar && s.peek(1) == _openBrace) {
        s.emitLength(TokenKind.interpolation, 2);
        if (s.embedBalanced(this, _braces)) {
          s.emitLength(TokenKind.interpolation, 1);
        } else {
          return s.states.node(
            _interp,
            flags: s.embedBalance,
            parent: frame ?? s.states.node(_indentedString),
            inner: s.states[s.embedGuest],
          );
        }
      } else {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame ?? s.states.node(_indentedString);
  }
}

int _scanIdent(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final u = s.unitAt(i);
    if (isIdentPartUnit(u) || u == _minus || u == _quote) {
      i++;
    } else {
      break;
    }
  }
  return i;
}

int _searchPathEnd(TokenScanner s, int from) {
  final len = s.length;
  for (var i = from; i < len; i++) {
    final u = s.unitAt(i);
    if (u == _greater) {
      return i;
    }
    if (!isIdentPartUnit(u) &&
        u != _dot &&
        u != _slash &&
        u != _minus &&
        u != _plus) {
      return -1;
    }
  }
  return -1;
}

int _pathEnd(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final u = s.unitAt(i);
    if (isIdentPartUnit(u) || u == _dot || u == _slash || u == _minus) {
      i++;
    } else {
      break;
    }
  }
  return i;
}

const _hash = 0x23;
const _slash = 0x2F;
const _star = 0x2A;
const _doubleQuote = 0x22;
const _quote = 0x27;
const _backslash = 0x5C;
const _dollar = 0x24;
const _dot = 0x2E;
const _minus = 0x2D;
const _plus = 0x2B;
const _less = 0x3C;
const _greater = 0x3E;
const _equals = 0x3D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
