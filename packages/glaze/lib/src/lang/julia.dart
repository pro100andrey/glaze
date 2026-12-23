/// Julia language definition and lexer.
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

/// Julia: keywords, types, nested `#= =#` comments, strings and commands with
/// `$name` and `$(...)` interpolation, `"""`, prefixed literals such as
/// `r"..."` and `raw"..."`, characters and the `'` transpose, `:symbol`, and
/// `@macro`.
const juliaLanguage = Language(
  name: 'julia',
  aliases: ['jl'],
  extensions: ['jl'],
  interpreters: ['julia'],
  editing: EditingData(
    lineComment: '#',
    blockComment: (open: '#=', close: '=#'),
    quotes: '"`',
  ),
  lexer: _JuliaLexer(),
);

const _comment = 0; // flags: depth
const _string = 1; // flags: quote | _triple | _raw | _regex
const _interp = 2; // flags: open parentheses; parent: the string

const _quoteMask = 0x7F;
const _triple = 0x80;
const _raw = 0x100;
const _regex = 0x200;

const _parens = BalancedEmbedExit(
  openChar: chOpenParen,
  closeChar: chCloseParen,
);

/// The units that can change the state of a line of code.
final Uint8List _skipStop = () {
  final table = Uint8List(128);
  for (final unit in const [
    chHash,
    chDoubleQuote,
    chQuote,
    chBacktick,
    chOpenParen,
    chCloseParen,
  ]) {
    table[unit] = 1;
  }
  return table;
}();

final _keywords = WordSet.split(
  'abstract baremodule begin break catch const continue do else elseif end '
  'export finally for function global if import in isa let local macro module '
  'mutable outer primitive public quote return struct try using where while',
);

final _constants = WordSet.split(
  'true false nothing missing NaN Inf NaN32 Inf32 pi im',
);

final class _JuliaLexer extends Lexer {
  const _JuliaLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => _lex(s, state, false);

  @override
  StateId skipLine(TokenScanner s, StateId state) => _lex(s, state, true);

  StateId _lex(TokenScanner s, StateId state, bool skip) {
    var frame = s.states[state];
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame!, skip),
        _interp => _interpolate(s, frame!, skip),
        _ => _code(s, skip),
      };
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _interpolate(TokenScanner s, LexStateNode frame, bool skip) {
    final ended = s.embedBalanced(
      this,
      _parens,
      balance: frame.flags,
      inner: s.states.idOf(frame.inner),
      skip: skip,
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
    var depth = frame.flags;
    final len = s.length;
    var i = s.pos;
    while (i < len) {
      final at = s.scanUntil2(chHash, chEquals, i);
      if (at >= len) {
        break;
      }
      final unit = s.unitAt(at);
      if (unit == chHash && s.unitAt(at + 1) == chEquals) {
        depth++;
        i = at + 2;
      } else if (unit == chEquals && s.unitAt(at + 1) == chHash) {
        depth--;
        i = at + 2;
        if (depth == 0) {
          s.emit(TokenKind.comment, i);
          return frame.parent;
        }
      } else {
        i = at + 1;
      }
    }
    s.emitRest(TokenKind.comment);
    return frame.withFlags(
      depth > StateTable.maxDepth ? StateTable.maxDepth : depth,
    );
  }

  LexStateNode? _code(TokenScanner s, bool skip) {
    final len = s.length;
    while (!s.atEnd) {
      if (skip) {
        s.advance(s.scanOutsideTable(_skipStop) - s.pos);
        if (s.atEnd) {
          break;
        }
      }
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chHash) {
        if (s.peek(1) == chEquals) {
          s.emitLength(TokenKind.comment, 2);
          return s.states.node(_comment, flags: 1);
        }
        s.emitRest(TokenKind.comment);
      } else if (c == chDoubleQuote || c == chBacktick) {
        // A name right before the quote makes it a prefixed literal.
        final raw = _isNameUnit(s.peek(-1));
        final triple = s.peek(1) == c && s.peek(2) == c;
        final regex = c == chDoubleQuote && _isRegexPrefix(s);
        s.emitLength(
          regex ? TokenKind.regex : TokenKind.string,
          triple ? 3 : 1,
        );
        final frame = s.states.node(
          _string,
          flags:
              c |
              (triple ? _triple : 0) |
              (raw ? _raw : 0) |
              (regex ? _regex : 0),
        );
        final next = _stringBody(s, frame, skip);
        if (next != null) {
          return next;
        }
      } else if (c == chQuote) {
        _charOrTranspose(s);
      } else if (c == chOpenParen || c == chCloseParen) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (isDigitUnit(c) || c == chDot && isDigitUnit(s.peek(1))) {
        s.emit(TokenKind.number, _numberEnd(s));
      } else if (_isNameStart(c)) {
        _name(s);
      } else if (c == chColon) {
        final next = s.peek(1);
        if (next == chColon) {
          s.emitLength(TokenKind.operator, 2);
        } else if (_isNameStart(next) && _startsSymbol(s.peek(-1))) {
          s.emit(TokenKind.constant, _nameEnd(s, s.pos + 1));
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if (c == chAt) {
        var end = s.pos + 1;
        if (s.unitAt(end) == chDot) {
          end++;
        }
        while (end < len && _isNameStart(s.unitAt(end))) {
          end = _nameEnd(s, end);
          if (s.unitAt(end) != chDot || !_isNameStart(s.unitAt(end + 1))) {
            break;
          }
          end++;
        }
        s.emit(TokenKind.macro, end);
      } else if (c == chDot ||
          c == chComma ||
          c == chSemicolon ||
          c == chOpenBracket ||
          c == chCloseBracket ||
          c == chOpenBrace ||
          c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chDollar ||
          c == chBackslash ||
          _isMathOperator(c) ||
          c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return null;
  }

  static void _name(TokenScanner s) {
    final start = s.pos;
    final end = _nameEnd(s, start);
    final next = s.unitAt(end);
    final member = s.peek(-1) == chDot && s.peek(-2) != chDot;
    final TokenKind kind;
    if (next == chDoubleQuote || next == chBacktick) {
      kind = next == chDoubleQuote && end == start + 1 && s.current == 0x72
          ? TokenKind.regex
          : TokenKind.string;
    } else if (!member && s.hasWord(_keywords, start, end)) {
      kind = TokenKind.keyword;
    } else if (!member && s.hasWord(_constants, start, end)) {
      kind = TokenKind.constant;
    } else if (!member &&
        s.isWord(start, end, 'type') &&
        _isNameStart(s.unitAt(s.skipBlanks(end)))) {
      kind = TokenKind.keyword;
    } else if (isUpperUnit(s.unitAt(start))) {
      kind = TokenKind.type;
    } else if (next == chOpenParen ||
        next == chDot && s.unitAt(end + 1) == chOpenParen) {
      kind = TokenKind.function;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
  }

  static void _charOrTranspose(TokenScanner s) {
    final before = s.peek(-1);
    if (_endsValue(before)) {
      s.emitLength(TokenKind.operator, 1);
      return;
    }
    final from = s.pos + 1;
    var close = -1;
    if (s.unitAt(from) == chBackslash) {
      close = s.indexOfChar(chQuote, from + 2);
    } else if (from < s.length) {
      final end = s.characterEnd(from);
      if (s.unitAt(end) == chQuote) {
        close = end;
      }
    }
    if (close < 0) {
      s.emitLength(TokenKind.operator, 1);
    } else if (s.unitAt(from) == chBackslash) {
      s
        ..emitLength(TokenKind.string, 1)
        ..emit(TokenKind.escape, close)
        ..emitLength(TokenKind.string, 1);
    } else {
      s.emit(TokenKind.string, close + 1);
    }
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame, bool skip) {
    final flags = frame.flags;
    final quote = flags & _quoteMask;
    final triple = flags & _triple != 0;
    final raw = flags & _raw != 0;
    final regex = flags & _regex != 0;
    final kind = regex ? TokenKind.regex : TokenKind.string;
    final len = s.length;
    while (!s.atEnd) {
      s.emit(
        kind,
        raw
            ? s.scanUntil2(quote, chBackslash)
            : s.scanUntil3(quote, chBackslash, chDollar),
      );
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == quote) {
        if (!triple || s.peek(1) == quote && s.peek(2) == quote) {
          var end = s.pos + (triple ? 3 : 1);
          if (regex) {
            end = s.scanFlags(charLower, end); // flags, as in `r"a"i`
          }
          s.emit(kind, end);
          return frame.parent;
        }
        s.emitLength(kind, 1);
      } else if (c == chBackslash) {
        final next = s.pos + 1;
        final end = next < len ? s.characterEnd(next) : len;
        final unit = s.unitAt(next);
        // A raw literal escapes only its quote and the backslash.
        s.emit(
          raw && !regex && unit != quote && unit != chBackslash
              ? kind
              : TokenKind.escape,
          end,
        );
      } else if (s.peek(1) == chOpenParen) {
        s.emitLength(TokenKind.interpolation, 2);
        if (s.embedBalanced(this, _parens, skip: skip)) {
          s.emitLength(TokenKind.interpolation, 1);
        } else {
          return s.states.node(
            _interp,
            flags: s.embedBalance,
            parent: frame,
            inner: s.states[s.embedGuest],
          );
        }
      } else if (_isNameStart(s.peek(1))) {
        s.emit(TokenKind.variable, _nameEnd(s, s.pos + 1));
      } else {
        s.emitLength(kind, 1);
      }
    }
    return frame;
  }
}

/// Non-ASCII operators such as `≤`, `→`, and `∈`. `∂`, `∇`, `∑`, and the like
/// are names.
bool _isMathOperator(int c) =>
    c == 0xAC ||
    c == 0xD7 ||
    c == 0xF7 ||
    c >= 0x2190 && c <= 0x21FF ||
    c >= 0x2208 && c <= 0x220D ||
    c >= 0x2212 && c <= 0x221D ||
    c >= 0x2223 && c <= 0x222A ||
    c >= 0x2234 && c <= 0x22FF ||
    c >= 0x27F0 && c <= 0x27FF ||
    c >= 0x2900 && c <= 0x2AFF;

bool _isNameStart(int c) => isIdentStartUnit(c) && !_isMathOperator(c);

bool _isNameUnit(int c) => isIdentPartUnit(c) && !_isMathOperator(c);

/// Whether the quote at the cursor follows the prefix `r`.
bool _isRegexPrefix(TokenScanner s) =>
    s.peek(-1) == 0x72 && !_isNameUnit(s.peek(-2));

/// Whether a `:` after [c] may start a symbol, not a range or `<:`.
bool _startsSymbol(int c) => !_endsValue(c) && c != chColon && c != chLess;

/// Whether [c] ends a value, so that a `'` after it transposes.
bool _endsValue(int c) =>
    _isNameUnit(c) ||
    c == chBang ||
    c == chCloseParen ||
    c == chCloseBracket ||
    c == chCloseBrace ||
    c == chQuote;

/// End of the name at [from], with any `!` that is not part of `!=`.
int _nameEnd(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final c = s.unitAt(i);
    if (!_isNameUnit(c) && !(c == chBang && s.unitAt(i + 1) != chEquals)) {
      break;
    }
    i++;
  }
  return i;
}

bool _isExponent(int c) => c == 0x65 || c == 0x45 || c == 0x66;

/// End of a number. A name right after it, as in `2x`, is a factor and not
/// part of it; `im` is.
int _numberEnd(TokenScanner s) {
  var i = s.pos;
  if (s.current == chZero) {
    final prefix = s.peek(1);
    if (prefix == 0x78 || prefix == 0x62 || prefix == 0x6F) {
      return s.scanFlags(charAsciiIdentPart, i + 2);
    }
  }
  i = s.scanFlags(charDigitSep, i);
  // `1.` and `1.f0` are floats; `1..2` and `2.x` keep their dot.
  if (s.unitAt(i) == chDot &&
      s.unitAt(i + 1) != chDot &&
      (!_isNameStart(s.unitAt(i + 1)) ||
          _isExponent(s.unitAt(i + 1)) && isDigitUnit(s.unitAt(i + 2)))) {
    i = s.scanFlags(charDigitSep, i + 1);
  }
  if (_isExponent(s.unitAt(i))) {
    var j = i + 1;
    if (s.unitAt(j) == chPlus || s.unitAt(j) == chMinus) {
      j++;
    }
    if (isDigitUnit(s.unitAt(j))) {
      i = s.scanFlags(charDigit, j);
    }
  }
  if (s.unitAt(i) == 0x69 && s.unitAt(i + 1) == 0x6D) {
    i += 2; // `im`
  }
  return i;
}
