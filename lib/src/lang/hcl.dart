/// HCL, Terraform, Nomad, and Packer language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// HCL (Terraform `.tf`/`.tfvars`, Nomad, Packer): `#`/`//`/`/* */` comments,
/// `"..."` strings with `${...}` and `%{...}` interpolation (and `$${`/`%%{`
/// escapes), `<<EOF`/`<<-EOF` heredocs, attribute keys, keywords, types,
/// constants, and built-in functions.
const hclLanguage = Language(
  name: 'hcl',
  aliases: ['terraform', 'tf', 'tfvars', 'nomad', 'packer'],
  extensions: ['hcl', 'tf', 'tfvars', 'nomad', 'pkr.hcl'],
  lexer: _HclLexer(),
);

const _comment = 0;
const _string = 1;
const _interp = 2;
const _heredoc = 3; // flags: 1 for indented <<-

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);

const _kwBit = 1;
const _typeBit = 2;
const _constBit = 4;

final _words = WordTable.combine([
  (
    'resource data variable output locals module provider terraform backend '
            'required_providers required_version for in if else endif endfor '
            'dynamic content lifecycle moved import check removed'
        .split(' '),
    _kwBit,
  ),
  (
    'string number bool list set map object tuple any null'.split(' '),
    _typeBit,
  ),
  (const ['true', 'false', 'null'], _constBit),
]);

final class _HclLexer extends Lexer {
  const _HclLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil3(_slash, _doubleQuote, _less) == s.length) {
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
        _interp => _interpolate(s, frame!),
        _heredoc => _heredocLine(s, frame!),
        _ => _code(s),
      };
    }
    if (frame?.mode == _string) {
      return s.states.idOf(frame!.parent);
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

  LexStateNode? _heredocLine(TokenScanner s, LexStateNode frame) {
    final start = frame.flags == 1 ? s.skipBlanks(0) : 0;
    final tag = frame.text;
    final end = start + tag.length;
    if (s.startsWithAt(tag, start) && s.skipBlanks(end) == s.length) {
      s.emitRest(TokenKind.string);
      return frame.parent;
    }
    s.emitRest(TokenKind.string);
    return frame;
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
      } else if (c == _slash) {
        final next = s.peek(1);
        if (next == _slash) {
          s.emitRest(TokenKind.comment);
        } else if (next == _star) {
          final close = s.indexFrom('*/', s.pos + 2);
          if (close >= 0) {
            s.emit(TokenKind.comment, close + 2);
            continue;
          }
          s.emitRest(TokenKind.comment);
          return s.states.node(_comment);
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        final next = _stringBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (c == _less && s.peek(1) == _less) {
        final indented = s.peek(2) == _minus;
        final from = s.pos + (indented ? 3 : 2);
        final end = s.scanFlags(charIdentPart, from);
        if (end > from && s.skipBlanks(end) == len) {
          final delim = s.substring(from, end);
          s.emitRest(TokenKind.string);
          return s.states.node(
            _heredoc,
            flags: indented ? 1 : 0,
            text: delim,
          );
        }
        s.emitLength(TokenKind.operator, indented ? 3 : 2);
      } else if (c == _openBrace || c == _closeBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final after = s.skipBlanks(end);
        final member = s.peek(-1) == _dot && s.peek(-2) != _dot;
        final tag = member ? 0 : s.lookupLastWord(_words, start, end);
        final TokenKind kind;
        if (member) {
          kind = end < len && s.unitAt(end) == _openParen
              ? TokenKind.function
              : TokenKind.property;
        } else if ((tag & _constBit) != 0) {
          kind = TokenKind.constant;
        } else if ((tag & _kwBit) != 0) {
          kind = TokenKind.keyword;
        } else if ((tag & _typeBit) != 0) {
          kind = TokenKind.type;
        } else if (end < len && s.unitAt(end) == _openParen) {
          kind = TokenKind.function;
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
      s.emit(
        TokenKind.string,
        s.scanUntil4(_doubleQuote, _backslash, _dollar, _percent),
      );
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
      } else if ((c == _dollar || c == _percent) &&
          s.peek(1) == c &&
          s.peek(2) == _openBrace) {
        s.emitLength(TokenKind.escape, 3);
      } else if ((c == _dollar || c == _percent) && s.peek(1) == _openBrace) {
        s.emitLength(TokenKind.interpolation, 2);
        if (s.embedBalanced(this, _braces)) {
          s.emitLength(TokenKind.interpolation, 1);
        } else {
          return s.states.node(
            _interp,
            flags: s.embedBalance,
            parent: frame ?? s.states.node(_string),
            inner: s.states[s.embedGuest],
          );
        }
      } else {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame;
  }
}

const _hash = 0x23;
const _slash = 0x2F;
const _star = 0x2A;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _dollar = 0x24;
const _percent = 0x25;
const _less = 0x3C;
const _minus = 0x2D;
const _dot = 0x2E;
const _equals = 0x3D;
const _openParen = 0x28;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
