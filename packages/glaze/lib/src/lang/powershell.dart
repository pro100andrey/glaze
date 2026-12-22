/// PowerShell language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// PowerShell (`.ps1`, `.psm1`, `.psd1`): case-insensitive keywords and
/// operators, `#` and `<# ... #>` comments, `@"..."@` and `@'...'@`
/// here-strings, `"..."` strings with `` ` `` escapes and `$(...)`
/// interpolation, `$var` / `$true` / `$false` / `$null`, `Verb-Noun` cmdlets,
/// and `[Type]` annotations.
const powershellLanguage = Language(
  name: 'powershell',
  aliases: ['ps1', 'pwsh', 'psm1', 'psd1'],
  extensions: ['ps1', 'psm1', 'psd1'],
  interpreters: ['pwsh', 'powershell'],
  lexer: _PowerShellLexer(),
);

const _comment = 0;
const _hereDouble = 1;
const _hereSingle = 2;
const _stringDouble = 3;
const _stringSingle = 4;
const _subExpr = 5;

const _parens = BalancedEmbedExit(openChar: _openParen, closeChar: _closeParen);

final _keywords = WordSet.split(
  'begin break catch class continue data do dynamicparam else elseif end enum '
  'exit filter finally for foreach from function if in inlinescript hidden '
  'parallel param process return sequence switch throw trap try until using '
  'var while workflow',
  caseless: true,
);

final _constants = WordSet.split('true false null', caseless: true);

final _ops = WordSet.split(
  'eq ne gt ge lt le ieq ine igt ige ilt ile ceq cne cgt cge clt cle like '
  'notlike match notmatch contains notcontains in notin is isnot as replace '
  'split join and or xor not band bor bxor bnot shl shr',
  caseless: true,
);

final class _PowerShellLexer extends Lexer {
  const _PowerShellLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil4(_less, _at, _doubleQuote, _quote) == s.length) {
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
        _hereDouble => _hereLine(s, frame!, expand: true),
        _hereSingle => _hereLine(s, frame!, expand: false),
        _stringDouble => _doubleBody(s, frame),
        _stringSingle => _singleBody(s, frame),
        _subExpr => _subExpression(s, frame!),
        _ => _code(s),
      };
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _subExpression(TokenScanner s, LexStateNode frame) {
    final ended = s.embedBalanced(
      this,
      _parens,
      balance: frame.flags,
      inner: s.states.idOf(frame.inner),
    );
    if (ended) {
      s.emitLength(TokenKind.interpolation, 1);
      return frame.parent;
    }
    return s.states.node(
      _subExpr,
      flags: s.embedBalance,
      parent: frame.parent,
      inner: s.states[s.embedGuest],
    );
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final close = s.indexOf('#>');
    s.emit(TokenKind.comment, close < 0 ? s.length : close + 2);
    return close < 0 ? frame : frame.parent;
  }

  LexStateNode? _hereLine(
    TokenScanner s,
    LexStateNode frame, {
    required bool expand,
  }) {
    final close = expand ? '"@' : "'@";
    if (s.pos == 0 && s.startsWith(close)) {
      s.emitLength(TokenKind.string, 2);
      return frame.parent;
    }
    if (expand) {
      _expandLine(s, frame, stopAtQuote: false);
    } else {
      s.emitRest(TokenKind.string);
    }
    return frame;
  }

  LexStateNode? _code(TokenScanner s) {
    final len = s.length;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _less && s.peek(1) == _hash) {
        final close = s.indexFrom('#>', s.pos + 2);
        if (close >= 0) {
          s.emit(TokenKind.comment, close + 2);
          continue;
        }
        s.emitRest(TokenKind.comment);
        return s.states.node(_comment);
      } else if (c == _hash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _at &&
          (s.peek(1) == _doubleQuote || s.peek(1) == _quote) &&
          s.skipBlanks(s.pos + 2) == len) {
        final isDouble = s.peek(1) == _doubleQuote;
        s.emitRest(TokenKind.string);
        return s.states.node(isDouble ? _hereDouble : _hereSingle);
      } else if (c == _doubleQuote) {
        s.emitLength(TokenKind.string, 1);
        final next = _doubleBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (c == _quote) {
        s.emitLength(TokenKind.string, 1);
        final next = _singleBody(s, null);
        if (next != null) {
          return next;
        }
      } else if (c == _dollar &&
          (isIdentStartUnit(s.peek(1)) || s.peek(1) == _question)) {
        final from = s.pos + 1;
        var end = s.peek(1) == _question ? from + 1 : s.scanIdentifier(from);
        if (end + 1 < len &&
            s.unitAt(end) == _colon &&
            isIdentStartUnit(s.unitAt(end + 1))) {
          end = s.scanIdentifier(end + 1);
        }
        final isConst = s.hasWord(_constants, from, end);
        s.emit(isConst ? TokenKind.constant : TokenKind.variable, end);
      } else if (c == _minus && isAlphaUnit(s.peek(1))) {
        final from = s.pos + 1;
        final end = s.scanIdentifier(from);
        s.emit(
          s.hasWord(_ops, from, end) ? TokenKind.operator : TokenKind.attribute,
          end,
        );
      } else if (c == _openParen || c == _closeParen) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == _openBracket) {
        final close = s.indexOfChar(_closeBracket, s.pos + 1);
        if (close > s.pos + 1 && isAlphaUnit(s.peek(1))) {
          s.emit(TokenKind.type, close + 1);
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = _scanCmdlet(s, start);
        if (s.hasWord(_keywords, start, end)) {
          s.emit(TokenKind.keyword, end);
        } else if (_hasHyphen(s, start, end)) {
          s.emit(TokenKind.function, end);
        } else {
          s.emit(TokenKind.plain, end);
        }
      } else if (isDigitUnit(c)) {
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

  LexStateNode? _doubleBody(TokenScanner s, LexStateNode? frame) =>
      _expandLine(s, frame, stopAtQuote: true);

  LexStateNode? _expandLine(
    TokenScanner s,
    LexStateNode? frame, {
    required bool stopAtQuote,
  }) {
    final len = s.length;
    while (!s.atEnd) {
      final stop = stopAtQuote
          ? s.scanUntil3(_doubleQuote, _backtick, _dollar)
          : s.scanUntil2(_backtick, _dollar);
      s.emit(TokenKind.string, stop);
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (stopAtQuote && c == _doubleQuote) {
        if (s.peek(1) == _doubleQuote) {
          s.emitLength(TokenKind.escape, 2);
          continue;
        }
        s.emitLength(TokenKind.string, 1);
        return frame?.parent;
      }
      if (c == _backtick) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else if (c == _dollar && s.peek(1) == _openParen) {
        s.emitLength(TokenKind.interpolation, 2);
        if (s.embedBalanced(this, _parens)) {
          s.emitLength(TokenKind.interpolation, 1);
        } else {
          return s.states.node(
            _subExpr,
            flags: s.embedBalance,
            parent: frame ?? s.states.node(_stringDouble),
            inner: s.states[s.embedGuest],
          );
        }
      } else if (c == _dollar && isIdentStartUnit(s.peek(1))) {
        s.emit(TokenKind.variable, s.scanIdentifier(s.pos + 1));
      } else {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame ?? (stopAtQuote ? s.states.node(_stringDouble) : null);
  }

  LexStateNode? _singleBody(TokenScanner s, LexStateNode? frame) {
    while (!s.atEnd) {
      final close = s.indexOfChar(_quote);
      if (close < 0) {
        s.emitRest(TokenKind.string);
        return frame ?? s.states.node(_stringSingle);
      }
      s.emit(TokenKind.string, close);
      if (s.peek(1) == _quote) {
        s.emitLength(TokenKind.escape, 2);
      } else {
        s.emitLength(TokenKind.string, 1);
        return frame?.parent;
      }
    }
    return frame ?? s.states.node(_stringSingle);
  }
}

int _scanCmdlet(TokenScanner s, int from) {
  final len = s.length;
  var i = s.scanIdentifier(from);
  if (i + 1 < len && s.unitAt(i) == _minus && isAlphaUnit(s.unitAt(i + 1))) {
    i = s.scanIdentifier(i + 1);
  }
  return i;
}

bool _hasHyphen(TokenScanner s, int from, int to) {
  for (var i = from; i < to; i++) {
    if (s.unitAt(i) == _minus) {
      return true;
    }
  }
  return false;
}

const _hash = 0x23;
const _at = 0x40;
const _less = 0x3C;
const _minus = 0x2D;
const _colon = 0x3A;
const _dollar = 0x24;
const _question = 0x3F;
const _doubleQuote = 0x22;
const _quote = 0x27;
const _backtick = 0x60;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
