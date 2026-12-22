/// YAML language definition and lexer.
library;

import 'dart:math' as math;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// YAML (including `pubspec.lock`, `podfile.lock`, `.clang-format`, and
/// `.clang-tidy`): keys, plain scalars classified without `RegExp` or
/// substrings, quoted scalars, block scalars, flow collections, anchors,
/// aliases, tags, directives, and document markers.
const yamlLanguage = Language(
  name: 'yaml',
  aliases: ['yml'],
  extensions: ['yaml', 'yml'],
  fileNames: ['pubspec.lock', 'podfile.lock', '.clang-format', '.clang-tidy'],
  lexer: _YamlLexer(),
);

const _block = 0; // flags: min content indent
const _flow = 1; // flags: nesting depth
const _single = 2; // flags: flow depth
const _double = 3; // flags: flow depth

final _constants = WordSet.split(
  'true True TRUE false False FALSE null Null NULL ~',
);

final class _YamlLexer extends Lexer {
  const _YamlLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil4(_bar, _greater, _openBracket, _openBrace) == s.length &&
        s.scanUntil2(_quote, _doubleQuote) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state]));

  LexStateNode? _lex(TokenScanner s, LexStateNode? frame) {
    var flow = 0;
    switch (frame?.mode) {
      case _block when !_documentMarker(s):
        final blanks = s.skipBlanks();
        final spaces = s.scanRunOf(_space);
        if (blanks == s.length || spaces >= frame!.flags) {
          s
            ..emit(TokenKind.plain, spaces)
            ..emitRest(TokenKind.string);
          return frame;
        }
      case _flow:
        flow = frame!.flags;
      case _single || _double:
        flow = frame!.flags;
        final quote = frame.mode == _double ? _doubleQuote : _quote;
        if (!_quoted(s, quote, _closing(s, s.pos, quote), TokenKind.string)) {
          return frame;
        }
    }
    if (flow == 0 && s.pos == 0) {
      if (s.current == _percent) {
        s.emit(TokenKind.annotation, _valueEnd(s, s.pos, 0));
      } else if (_documentMarker(s)) {
        s.emitLength(TokenKind.punctuation, 3);
      }
    }
    var keyAllowed = s.pos == 0;
    int? blockScalar;
    var node = -1;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _hash && (s.pos == 0 || isBlankUnit(s.peek(-1)))) {
        s.emitRest(TokenKind.comment);
      } else if (flow == 0 &&
          (c == _dash || c == _question) &&
          keyAllowed &&
          _endsNode(next)) {
        node = s.pos;
        s.emitLength(TokenKind.punctuation, 1);
      } else if (flow == 0 &&
          (c == _bar || c == _greater) &&
          (blockScalar = _blockIndicator(s)) != null) {
        // Already emitted by _blockIndicator.
      } else if (c == _openBracket || c == _openBrace) {
        flow++;
        keyAllowed = true;
        s.emitLength(TokenKind.punctuation, 1);
      } else if (flow > 0 && (c == _closeBracket || c == _closeBrace)) {
        flow--;
        keyAllowed = false;
        s.emitLength(TokenKind.punctuation, 1);
      } else if (flow > 0 && c == _comma) {
        keyAllowed = true;
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == _colon && (flow > 0 || _endsNode(next))) {
        keyAllowed = false;
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == _ampersand || c == _star) {
        s.emit(TokenKind.variable, _scanProperty(s, flow));
      } else if (c == _bang) {
        s.emit(TokenKind.type, _scanProperty(s, flow));
      } else if (c == _quote || c == _doubleQuote) {
        final close = _closing(s, s.pos + 1, c);
        final key = keyAllowed && close >= 0 && _colonAt(s, close + 1);
        if (key) {
          node = s.pos;
        }
        s.emitLength(key ? TokenKind.key : TokenKind.string, 1);
        if (!_quoted(s, c, close, key ? TokenKind.key : TokenKind.string)) {
          return s.states.node(
            c == _doubleQuote ? _double : _single,
            flags: flow,
          );
        }
      } else {
        final colon = keyAllowed ? _keyColon(s, flow) : -1;
        if (colon >= 0) {
          node = s.pos;
          s.emit(TokenKind.key, _trimmed(s, colon));
        } else {
          final end = _valueEnd(s, s.pos, flow);
          s.emit(_scalarKind(s, s.pos, end), end);
        }
      }
    }
    if (blockScalar case final indent?) {
      final minIndent = math.max(0, node) + (indent > 0 ? indent : 1);
      return s.states.node(_block, flags: minIndent);
    }
    return flow > 0 ? s.states.node(_flow, flags: flow) : null;
  }
}

bool _documentMarker(TokenScanner s) =>
    s.pos == 0 &&
    (s.startsWith('---') || s.startsWith('...')) &&
    (s.length == 3 || isBlankUnit(s.unitAt(3)));

int? _blockIndicator(TokenScanner s) {
  final len = s.length;
  var end = s.pos + 1;
  var chompSeen = false;
  var indent = 0;
  while (end < len) {
    final u = s.unitAt(end);
    if ((u == _plus || u == _dash) && !chompSeen) {
      chompSeen = true;
      end++;
    } else if (u >= 0x31 && u <= 0x39 && indent == 0) {
      indent = u - 0x30;
      end++;
    } else {
      break;
    }
  }
  if (end < len && !isBlankUnit(s.unitAt(end))) {
    return null;
  }
  final after = s.skipBlanks(end);
  if (after < len && s.unitAt(after) != _hash) {
    return null;
  }
  s.emit(TokenKind.punctuation, end);
  return indent;
}

bool _quoted(TokenScanner s, int quote, int close, TokenKind kind) {
  final end = close < 0 ? s.length : close + 1;
  while (s.pos < end) {
    final c = s.current;
    if (quote == _doubleQuote && c == _backslash) {
      final after = switch (s.peek(1)) {
        0x78 => s.pos + 4,
        0x75 => s.pos + 6,
        0x55 => s.pos + 10,
        _ => s.characterEnd(s.pos + 1),
      };
      s.emit(TokenKind.escape, after > end ? end : after);
    } else if (quote == _quote && c == _quote && s.pos + 1 < end) {
      s.emitLength(TokenKind.escape, 2);
    } else {
      var i = s.pos + 1;
      while (i < end &&
          s.unitAt(i) != quote &&
          (quote != _doubleQuote || s.unitAt(i) != _backslash)) {
        i++;
      }
      s.emit(kind, i);
    }
  }
  return close >= 0;
}

int _closing(TokenScanner s, int from, int quote) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final c = s.unitAt(i);
    if (quote == _doubleQuote && c == _backslash) {
      i += 2;
    } else if (c == quote) {
      if (quote == _quote && i + 1 < len && s.unitAt(i + 1) == _quote) {
        i += 2;
      } else {
        return i;
      }
    } else {
      i++;
    }
  }
  return -1;
}

bool _colonAt(TokenScanner s, int from) {
  final i = s.skipBlanks(from);
  return i < s.length && s.unitAt(i) == _colon;
}

int _keyColon(TokenScanner s, int flow) {
  final len = s.length;
  for (var i = s.pos; i < len; i++) {
    final c = s.unitAt(i);
    if (c == _hash && i > s.pos && isBlankUnit(s.unitAt(i - 1))) {
      return -1;
    }
    if (c == _colon) {
      final next = i + 1 < len ? s.unitAt(i + 1) : -1;
      if (_endsNode(next) || flow > 0 && _isFlowIndicator(next)) {
        return i;
      }
    }
    if (flow > 0 && _isFlowIndicator(c)) {
      return -1;
    }
  }
  return -1;
}

int _valueEnd(TokenScanner s, int from, int flow) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final c = s.unitAt(i);
    if (c == _hash && i > from && isBlankUnit(s.unitAt(i - 1))) {
      break;
    }
    if (flow > 0 &&
        (_isFlowIndicator(c) ||
            c == _colon && i + 1 < len && isBlankUnit(s.unitAt(i + 1)))) {
      break;
    }
    i++;
  }
  return _trimmed(s, i);
}

int _trimmed(TokenScanner s, int end) {
  var i = end;
  while (i > s.pos && isBlankUnit(s.unitAt(i - 1))) {
    i--;
  }
  return i;
}

int _scanProperty(TokenScanner s, int flow) {
  var i = s.pos;
  final len = s.length;
  while (i < len) {
    final u = s.unitAt(i);
    if (isBlankUnit(u) || (flow > 0 && _isFlowIndicator(u))) {
      break;
    }
    i++;
  }
  return i;
}

TokenKind _scalarKind(TokenScanner s, int start, int end) {
  if (s.hasWord(_constants, start, end)) {
    return TokenKind.constant;
  }
  if (end <= start) {
    return TokenKind.string;
  }
  return _isYamlNumber(s, start, end) ? TokenKind.number : TokenKind.string;
}

/// Zero-allocation, zero-`RegExp` YAML 1.2 number detector.
bool _isYamlNumber(TokenScanner s, int start, int end) {
  var i = start;
  final first = s.unitAt(i);
  if (first == _dash || first == _plus) {
    i++;
    if (i >= end) {
      return false;
    }
  }
  final rem = end - i;
  // .inf / .Inf / .INF and unsigned .nan / .NaN / .NAN.
  if (s.unitAt(i) == _dot) {
    if (rem == 4) {
      final a = foldAscii(s.unitAt(i + 1));
      final b = foldAscii(s.unitAt(i + 2));
      final c = foldAscii(s.unitAt(i + 3));
      if (a == 0x69 && b == 0x6E && c == 0x66) {
        return _isMixedOrUniformCase(s, i + 1, 0x69, 0x6E, 0x66);
      }
      if (i == start && a == 0x6E && b == 0x61 && c == 0x6E) {
        return _isMixedOrUniformCase(s, i + 1, 0x6E, 0x61, 0x6E);
      }
    }
    if (rem < 2 || !isDigitUnit(s.unitAt(i + 1))) {
      return false;
    }
    i++;
    while (i < end && isDigitUnit(s.unitAt(i))) {
      i++;
    }
    return _optionalExponent(s, i, end);
  }
  // 0x... or 0o... (unsigned only).
  if (i == start && s.unitAt(i) == 0x30 && rem > 2) {
    final prefix = s.unitAt(i + 1);
    if (prefix == 0x78) {
      for (var j = i + 2; j < end; j++) {
        final u = s.unitAt(j);
        if (!isHexUnit(u) && u != _underscore) {
          return false;
        }
      }
      return true;
    }
    if (prefix == 0x6F) {
      for (var j = i + 2; j < end; j++) {
        final u = s.unitAt(j);
        if (!isOctalUnit(u) && u != _underscore) {
          return false;
        }
      }
      return true;
    }
  }
  if (!isDigitUnit(s.unitAt(i))) {
    return false;
  }
  i++;
  while (i < end && (isDigitUnit(s.unitAt(i)) || s.unitAt(i) == _underscore)) {
    i++;
  }
  if (i < end && s.unitAt(i) == _dot) {
    i++;
    while (i < end && isDigitUnit(s.unitAt(i))) {
      i++;
    }
  }
  return _optionalExponent(s, i, end);
}

bool _optionalExponent(TokenScanner s, int from, int end) {
  if (from == end) {
    return true;
  }
  final e = s.unitAt(from);
  if (e != 0x65 && e != 0x45) {
    return false;
  }
  var i = from + 1;
  if (i < end && (s.unitAt(i) == _plus || s.unitAt(i) == _dash)) {
    i++;
  }
  if (i >= end) {
    return false;
  }
  for (; i < end; i++) {
    if (!isDigitUnit(s.unitAt(i))) {
      return false;
    }
  }
  return true;
}

bool _isMixedOrUniformCase(
  TokenScanner s,
  int from,
  int lo0,
  int lo1,
  int lo2,
) {
  final a = s.unitAt(from);
  final b = s.unitAt(from + 1);
  final c = s.unitAt(from + 2);
  // Matches `xyz`, `Xyz`, or `XYZ`.
  return (a == lo0 && b == lo1 && c == lo2) ||
      (a == lo0 - 0x20 && b == lo1 && c == lo2) ||
      (a == lo0 - 0x20 && b == lo1 - 0x20 && c == lo2 - 0x20);
}

bool _endsNode(int unit) => unit == -1 || isBlankUnit(unit);

bool _isFlowIndicator(int unit) =>
    unit == _comma ||
    unit == _openBracket ||
    unit == _closeBracket ||
    unit == _openBrace ||
    unit == _closeBrace;

const _space = 0x20;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _hash = 0x23;
const _percent = 0x25;
const _dash = 0x2D;
const _plus = 0x2B;
const _dot = 0x2E;
const _underscore = 0x5F;
const _question = 0x3F;
const _colon = 0x3A;
const _comma = 0x2C;
const _bar = 0x7C;
const _greater = 0x3E;
const _ampersand = 0x26;
const _star = 0x2A;
const _bang = 0x21;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
