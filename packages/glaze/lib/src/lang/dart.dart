/// Dart language definition and lexer.
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/lexer_common.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Dart: reserved and contextual keywords, built-in and capitalized types,
/// calls, annotations, symbols, numbers with digit separators, nested block
/// comments, `///` and `/** */` documentation comments, raw and triple-quoted
/// strings, and balanced `${...}` / `$ident` interpolation.
const dartLanguage = Language(
  name: 'dart',
  extensions: ['dart'],
  interpreters: ['dart'],
  editing: EditingData.cStyle,
  lexer: _DartLexer(),
);

// Frame modes.
const _comment = 0; // flags: (depth << 1) | doc
const _string = 1; // flags: _double | _triple | _raw
const _interpolation = 2; // embedded Dart; flags: open brace balance

const _double = 1;
const _triple = 2;
const _raw = 4;

const _reservedBit = 1;
const _contextualBit = 2;
const _constantBit = 4;
const _typeBit = 8;

final _words = WordTable.combine([
  (
    'assert break case catch class const continue default do else enum '
            'extends final finally for if in is new rethrow return super '
            'switch this throw try var while with'
        .split(' '),
    _reservedBit,
  ),
  (
    'abstract as async await base covariant deferred export extension '
            'external factory get hide implements import interface late '
            'library mixin on operator part required sealed set show static '
            'sync typedef when yield'
        .split(' '),
    _contextualBit,
  ),
  (const ['true', 'false', 'null'], _constantBit),
  (const ['bool', 'double', 'dynamic', 'int', 'num', 'void'], _typeBit),
]);

const _braces = BalancedEmbedExit(
  openChar: chOpenBrace,
  closeChar: chCloseBrace,
);

/// Units that can change the state of the following lines, so skipping has to
/// stop at them.
final Uint8List _skipStop = _buildSkipStop(
  const [chQuote, chDoubleQuote, chSlash, chHash, chAt],
);

/// [_skipStop] and the braces an interpolation counts.
final Uint8List _skipStopInBraces = _buildSkipStop(
  const [
    chQuote,
    chDoubleQuote,
    chSlash,
    chHash,
    chAt,
    chOpenBrace,
    chCloseBrace,
  ],
);

/// [_skipStopInBraces] and every identifier unit: stops at each name and
/// number.
final Uint8List _skipStopAtNames = _buildSkipStop(
  const [
    chQuote,
    chDoubleQuote,
    chSlash,
    chHash,
    chAt,
    chOpenBrace,
    chCloseBrace,
  ],
  flags: charDollarIdentPart,
);

Uint8List _buildSkipStop(List<int> units, {int flags = 0}) {
  final table = Uint8List(128);
  for (final c in units) {
    table[c] = 1;
  }
  for (var c = 0; c < 128; c++) {
    if ((asciiFlags[c] & flags) != 0) {
      table[c] = 1;
    }
  }
  return table;
}

final class _DartLexer extends Lexer {
  const _DartLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state], skip: false));

  @override
  StateId skipLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state], skip: true));

  LexStateNode? _lex(
    TokenScanner s,
    LexStateNode? start, {
    required bool skip,
  }) {
    var frame = start;
    if (frame == null &&
        s.pos == 0 &&
        s.current == chHash &&
        s.peek(1) == 0x21) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame!, skip: skip),
        _interpolation => _interpolate(s, frame!, skip: skip),
        _ => _code(s, skip: skip),
      };
    }
    var carried = frame;
    while (carried != null &&
        carried.mode == _string &&
        carried.flags & _triple == 0) {
      carried = carried.parent;
    }
    return carried;
  }

  LexStateNode? _interpolate(
    TokenScanner s,
    LexStateNode frame, {
    required bool skip,
  }) {
    final ended = s.embedBalanced(
      this,
      _braces,
      balance: frame.flags,
      inner: s.states.idOf(frame.inner),
      skip: skip,
    );
    if (ended) {
      s.emitLength(TokenKind.interpolation, 1);
      return frame.parent;
    }
    return s.states.node(
      _interpolation,
      flags: s.embedBalance,
      parent: frame.parent,
      inner: s.states[s.embedGuest],
    );
  }

  LexStateNode? _code(TokenScanner s, {required bool skip}) {
    var stops = s.isBalancedGuest ? _skipStopInBraces : _skipStop;
    while (!s.atEnd) {
      if (skip) {
        final names = identical(stops, _skipStopAtNames);
        final next = s.scanOutsideTable(stops, null, names);
        final skipped = next - s.pos;
        if (skipped > 0) {
          if (names || s.unitAt(next - 1) != _r) {
            s.advance(skipped);
            continue;
          }
          switch (_rawPrefix(s, next)) {
            case true:
              s.advance(skipped - 1);
            case false:
              s.advance(skipped);
              continue;
            case null:
              stops = _skipStopAtNames;
              continue;
          }
        }
      }
      final c = s.current;
      if (c == 0x20 || c == 0x09) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (_isNameStart(c)) {
        if (c == _r) {
          final next = s.peek(1);
          if (next == chQuote || next == chDoubleQuote) {
            if (s.peek(2) != next || s.peek(3) != next) {
              final close = s.indexOfChar(next, s.pos + 2);
              if (close >= 0) {
                s.emit(TokenKind.string, close + 1);
                continue;
              }
            }
            return _openString(s, 1);
          }
        }
        if (skip) {
          s.emit(TokenKind.plain, s.scanDollarIdentifier());
        } else {
          _name(s);
        }
      } else if (c == chOpenBrace || c == chCloseBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 && c != chDot) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chQuote || c == chDoubleQuote) {
        final second = s.peek(1);
        if (second == c && s.peek(2) != c) {
          s.emitLength(TokenKind.string, 2);
          continue;
        }
        if (second != c || s.peek(2) != c) {
          final stop = s.scanUntil3(c, chBackslash, chDollar, s.pos + 1);
          if (stop < s.length && s.unitAt(stop) == c) {
            s.emit(TokenKind.string, stop + 1);
            continue;
          }
        }
        return _openString(s, 0);
      } else if (c == chSlash) {
        final next = s.peek(1);
        if (next == chSlash) {
          final doc = s.peek(2) == chSlash && s.peek(3) != chSlash;
          s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
        } else if (next == chStar) {
          final doc = s.peek(2) == chStar && s.peek(3) != chSlash;
          final kind = doc ? TokenKind.docComment : TokenKind.comment;
          final close = s.indexFrom('*/', s.pos + 2);
          if (close >= 0) {
            final nested = s.indexFrom('/*', s.pos + 2);
            if (nested < 0 || nested > close) {
              s.emit(kind, close + 2);
              continue;
            }
          }
          s.emitLength(kind, 2);
          return s.states.node(_comment, flags: 2 | (doc ? 1 : 0));
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (isDigitUnit(c) || c == chDot && isDigitUnit(s.peek(1))) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c == chAt) {
        s.emit(
          skip ? TokenKind.plain : TokenKind.annotation,
          _dottedNameEnd(s, s.pos + 1),
        );
      } else if (c == chHash) {
        final end = _isNameStart(s.peek(1))
            ? _dottedNameEnd(s, s.pos + 1)
            : s.scanFlags(charCOp, s.pos + 1);
        s.emit(skip ? TokenKind.plain : TokenKind.constant, end);
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chDot) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return null;
  }

  /// Whether the `r` right before [at] is a word of its own, which makes the
  /// quote at [at] open a raw string.
  ///
  /// Returns `null` when the `r` follows a digit: whether `1r` is one number or
  /// a number and a word takes real tokens to tell.
  bool? _rawPrefix(TokenScanner s, int at) {
    var start = at - 1;
    while (start > s.pos &&
        (charFlagsOf(s.unitAt(start - 1)) & charDollarIdentPart) != 0) {
      start--;
    }
    if (isDigitUnit(s.unitAt(start))) {
      return null;
    }
    return start == at - 1;
  }

  void _name(TokenScanner s) {
    final start = s.pos;
    final end = s.scanWord(allowDollar: true);
    final member = s.peek(-1) == chDot && s.peek(-2) != chDot;
    final after = end < s.length ? s.unitAt(end) : -1;
    final call =
        after == chOpenParen || after == chLess && _hasGenericCall(s, end);
    final wf = s.wordFlags;
    final startsUpper = (wf & wordStartsUpper) != 0;
    final typeOrPlain = startsUpper ? TokenKind.type : TokenKind.plain;
    final TokenKind kind;
    if (member) {
      kind = call ? TokenKind.function : typeOrPlain;
    } else if (startsUpper) {
      kind = TokenKind.type;
    } else {
      final tag = s.lookupLastWord(_words, start, end);
      if ((tag & _reservedBit) != 0) {
        kind = TokenKind.keyword;
      } else if ((tag & _constantBit) != 0) {
        kind = TokenKind.constant;
      } else if ((tag & _typeBit) != 0) {
        kind = TokenKind.type;
      } else if (!call && (tag & _contextualBit) != 0) {
        kind = TokenKind.keyword;
      } else if (call) {
        kind = TokenKind.function;
      } else {
        kind = TokenKind.plain;
      }
    }
    s.emit(kind, end);
  }

  LexStateNode _openString(TokenScanner s, int prefix) {
    final quote = s.peek(prefix);
    final triple = s.peek(prefix + 1) == quote && s.peek(prefix + 2) == quote;
    s.emitLength(TokenKind.string, prefix + (triple ? 3 : 1));
    return s.states.node(
      _string,
      flags:
          (quote == chDoubleQuote ? _double : 0) |
          (triple ? _triple : 0) |
          (prefix > 0 ? _raw : 0),
    );
  }

  LexStateNode? _stringBody(
    TokenScanner s,
    LexStateNode frame, {
    required bool skip,
  }) {
    final quote = frame.flags & _double != 0 ? chDoubleQuote : chQuote;
    final triple = frame.flags & _triple != 0;
    final raw = frame.flags & _raw != 0;
    final len = s.length;
    while (!s.atEnd) {
      final end = raw
          ? s.indexOfChar(quote)
          : s.scanUntil3(quote, chBackslash, chDollar);
      s.emit(TokenKind.string, end < 0 ? len : end);
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == quote) {
        if (!triple) {
          s.emitLength(TokenKind.string, 1);
          return frame.parent;
        }
        if (s.peek(1) == quote && s.peek(2) == quote) {
          // Counted only up to 6, so a long quote run stays linear.
          var run = 3;
          while (run < 6 && s.peek(run) == quote) {
            run++;
          }
          s.emitLength(TokenKind.string, run < 6 ? run : 3);
          return frame.parent;
        }
        s.emitLength(TokenKind.string, 1);
      } else if (c == chBackslash) {
        s.emit(TokenKind.escape, _escapeEnd(s));
      } else if (c == chDollar) {
        final next = s.peek(1);
        if (next == chOpenBrace) {
          s.emitLength(TokenKind.interpolation, 2);
          if (s.embedBalanced(this, _braces, skip: skip)) {
            s.emitLength(TokenKind.interpolation, 1);
            continue;
          }
          return s.states.node(
            _interpolation,
            flags: s.embedBalance,
            parent: frame,
            inner: s.states[s.embedGuest],
          );
        }
        if (isAsciiIdentStartUnit(next)) {
          s.emit(
            TokenKind.variable,
            s.scanFlags(charAsciiIdentPart, s.pos + 1),
          );
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      }
    }
    return frame;
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) =>
      scanNestedSlashStarComment(s, frame);
}

int _escapeEnd(TokenScanner s) {
  final start = s.pos + 1;
  switch (s.peek(1)) {
    case -1:
      return start;
    case _x:
      return scanHexUpTo(s, start + 1, 2);
    case _u when s.peek(2) == chOpenBrace:
      return _bracedUnicodeEnd(s, start);
    case _u:
      final digits = s.scanFlags(charHex, start + 1);
      return digits - (start + 1) >= 4 ? start + 5 : start + 1;
  }
  return s.characterEnd(start);
}

int _bracedUnicodeEnd(TokenScanner s, int start) {
  final digits = s.scanFlags(charHex, start + 2);
  final count = digits - (start + 2);
  if (count >= 1 && count <= 6 && s.unitAt(digits) == chCloseBrace) {
    var value = 0;
    for (var i = start + 2; i < digits; i++) {
      final u = s.unitAt(i);
      value = value * 16 + (u <= 0x39 ? u - 0x30 : (u | 0x20) - 0x61 + 10);
    }
    if (value <= 0x10FFFF) {
      return digits + 1;
    }
  }
  return start + 1;
}

bool _hasGenericCall(TokenScanner s, int open) => hasGenericAngleCall(s, open);

int _dottedNameEnd(TokenScanner s, int from) =>
    scanDottedIdent(s, from, allowDollar: true);

@pragma('vm:prefer-inline')
bool _isNameStart(int unit) => unit >= 0 && unit < 128
    ? (asciiFlags[unit] & charDollarIdentStart) != 0
    : unit >= 0x80;

const _r = 0x72;
const _u = 0x75;
const _x = 0x78;
