/// INI, properties, xcconfig, and `.env` language definitions and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// INI, `.cfg`, Java properties, `.xcconfig`, and `.editorconfig`: comments
/// (`#`, `;`, `//`), `[section]` headings, `#include`, keys with optional
/// `export` or `[cond]`, quoted values, variables, numbers, and boolean words.
const iniLanguage = Language(
  name: 'ini',
  aliases: ['cfg', 'properties', 'xcconfig', 'editorconfig'],
  extensions: ['ini', 'cfg', 'properties', 'xcconfig', 'editorconfig'],
  fileNames: ['.editorconfig', '.gitmodules'],
  lexer: _IniLexer(multiline: false),
);

/// `.env` and `.env.*` files: extends [iniLanguage] with multiline quoted
/// values.
const dotenvLanguage = Language(
  name: 'dotenv',
  aliases: ['env'],
  extensions: ['env'],
  fileNames: ['.env'],
  filePrefixes: ['.env.'],
  lexer: _IniLexer(multiline: true),
);

const _continued = 0;
const _quoted = 1; // flags: quote code unit

final _constants = WordSet.split(
  'true false yes no on off',
  caseless: true,
);

final class _IniLexer extends Lexer {
  const _IniLexer({required this.multiline});

  final bool multiline;

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && !s.isBalancedGuest) {
      if (!multiline) {
        if (s.atEnd || s.unitAt(s.length - 1) != _backslash) {
          return StateId.root;
        }
      } else if (s.scanUntil3(_backslash, _doubleQuote, _quote) == s.length) {
        return StateId.root;
      }
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final frame = s.states[state];
    final pooled = s.lexerScratch;
    final _Line line;
    if (pooled is _Line) {
      s.lexerScratch = null;
      line = pooled..reset(s, multiline: multiline);
    } else {
      line = _Line(s, multiline: multiline);
    }
    final next = switch (frame?.mode) {
      _quoted => line.quotedRest(frame!.flags),
      _continued => line.value(first: false),
      _ => line.statement(),
    };
    s.lexerScratch = line;
    return s.states.idOf(next);
  }
}

final class _Line {
  _Line(this.s, {required this.multiline});

  TokenScanner s;
  bool multiline;

  void reset(TokenScanner scanner, {required bool multiline}) {
    s = scanner;
    this.multiline = multiline;
  }

  LexStateNode? statement() {
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _hash || c == _semicolon) {
        if (c == _hash && s.startsWith('#include')) {
          return _include();
        }
        s.emitRest(TokenKind.comment);
      } else if (c == _slash && s.peek(1) == _slash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _openBracket && _section()) {
        // Heading emitted.
      } else {
        final (found, frame) = _keyValue();
        if (found) {
          return frame;
        }
        if (c == _bang) {
          s.emitLength(TokenKind.punctuation, 1);
        }
        s.emitRest(TokenKind.plain);
      }
    }
    return null;
  }

  LexStateNode? _include() {
    s.emitLength(TokenKind.keyword, 8);
    if (s.current == _question) {
      s.emitLength(TokenKind.keyword, 1);
    }
    return value(first: false);
  }

  bool _section() {
    var close = s.length;
    while (close > s.pos && isBlankUnit(s.unitAt(close - 1))) {
      close--;
    }
    if (close - 1 > s.pos && s.unitAt(close - 1) == _closeBracket) {
      close--;
    } else {
      close = s.indexOfChar(_closeBracket);
      if (close < 0) {
        return false;
      }
    }
    s.emit(TokenKind.heading, close + 1);
    return true;
  }

  (bool, LexStateNode?) _keyValue() {
    final len = s.length;
    var k = s.pos;
    var exported = -1;
    if (s.startsWithAt('export', k) && isBlankUnit(s.peek(6))) {
      exported = k + 6;
      k = s.skipBlanks(exported);
    }
    final keyStart = k;
    while (k < len) {
      final c = s.unitAt(k);
      if (c == _openBracket) {
        final close = s.indexOfChar(_closeBracket, k);
        if (close < 0) {
          return (false, null);
        }
        k = close + 1;
      } else if (isBlankUnit(c) || c == _equals || c == _colon) {
        break;
      } else {
        k++;
      }
    }
    if (k == keyStart) {
      return (false, null);
    }
    final j = s.skipBlanks(k);
    final separator = j < len ? s.unitAt(j) : -1;
    if (separator == _colon) {
      if (j + 1 < len && !isBlankUnit(s.unitAt(j + 1))) {
        return (false, null);
      }
    } else if (separator != _equals) {
      return (false, null);
    }
    if (exported >= 0) {
      s
        ..emit(TokenKind.keyword, exported)
        ..emit(TokenKind.plain, keyStart);
    }
    s
      ..emit(TokenKind.key, k)
      ..emit(TokenKind.plain, j)
      ..emitLength(TokenKind.punctuation, 1);
    return (true, value(first: true));
  }

  LexStateNode? quotedRest(int quote) {
    final close = _closing(quote, s.pos);
    if (close < 0) {
      _body(quote, s.length);
      return s.states.node(_quoted, flags: quote);
    }
    _body(quote, close + 1);
    return value(first: false);
  }

  LexStateNode? value({required bool first}) {
    var opens = first;
    var wordStart = true;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        wordStart = true;
        continue;
      }
      if (wordStart &&
          !opens &&
          (c == _hash ||
              c == _semicolon ||
              c == _slash && s.peek(1) == _slash)) {
        s.emitRest(TokenKind.comment);
        return null;
      }
      if (c == _backslash) {
        if (s.pos + 1 >= s.length) {
          s.emitLength(TokenKind.escape, 1);
          return s.states.node(_continued);
        }
        s.emit(TokenKind.plain, s.characterEnd(s.pos + 1));
      } else if ((c == _doubleQuote || c == _quote) && wordStart) {
        final frame = _string(c, opens);
        if (frame != null) {
          return frame;
        }
      } else if (c == _dollar) {
        _variable();
      } else {
        _word();
      }
      wordStart = false;
      opens = false;
    }
    return null;
  }

  LexStateNode? _string(int quote, bool first) {
    final close = _closing(quote, s.pos + 1);
    if (close < 0 && !first) {
      _word();
      return null;
    }
    s.emitLength(TokenKind.string, 1);
    _body(quote, close < 0 ? s.length : close + 1);
    return close < 0 && multiline ? s.states.node(_quoted, flags: quote) : null;
  }

  int _closing(int quote, int from) {
    final len = s.length;
    for (var i = from; i < len; i++) {
      final c = s.unitAt(i);
      if (c == quote) {
        return i;
      }
      if (c == _backslash && quote == _doubleQuote) {
        i++;
      }
    }
    return -1;
  }

  void _body(int quote, int end) {
    final double = quote == _doubleQuote;
    var j = s.pos;
    while (j < end) {
      final c = s.unitAt(j);
      if (double && c == _backslash && j + 1 < end) {
        s.emit(TokenKind.string, j);
        j = s.characterEnd(j + 1);
        s.emit(TokenKind.escape, j);
      } else if (double && c == _dollar && _variableEnd(j, end) != j + 1) {
        s.emit(TokenKind.string, j);
        j = _variableEnd(j, end);
        s.emit(TokenKind.variable, j);
      } else {
        j++;
      }
    }
    s.emit(TokenKind.string, end);
  }

  void _variable() {
    final stop = _variableEnd(s.pos, s.length);
    s.emit(stop == s.pos + 1 ? TokenKind.plain : TokenKind.variable, stop);
  }

  int _variableEnd(int at, int limit) {
    final open = at + 1 < limit ? s.unitAt(at + 1) : -1;
    if (open == _openParen || open == _openBrace) {
      final close = open == _openParen ? _closeParen : _closeBrace;
      var depth = 1;
      var j = at + 2;
      while (j < limit && depth > 0) {
        final c = s.unitAt(j);
        if (c == open) {
          depth++;
        } else if (c == close) {
          depth--;
        }
        j++;
      }
      return j;
    }
    if (isIdentStartUnit(open)) {
      return s.scanIdentifier(at + 2).clamp(0, limit);
    }
    return at + 1;
  }

  void _word() {
    final start = s.pos;
    var end = _scanWord(start);
    if (end == start) {
      end = start + 1;
      s.emit(TokenKind.plain, end);
      return;
    }
    s.emit(_wordKind(s, start, end), end);
  }

  int _scanWord(int from) {
    var i = from;
    final len = s.length;
    while (i < len) {
      final c = s.unitAt(i);
      if (isBlankUnit(c) ||
          c == _dollar ||
          c == _backslash ||
          c == _doubleQuote ||
          c == _quote) {
        break;
      }
      i++;
    }
    return i;
  }

  static TokenKind _wordKind(TokenScanner s, int from, int to) {
    final c = s.unitAt(from);
    if (isDigitUnit(c) || c == _minus && to - from > 1) {
      var j = c == _minus ? from + 1 : from;
      if (!isDigitUnit(s.unitAt(j))) {
        return TokenKind.plain;
      }
      while (j < to && (isDigitUnit(s.unitAt(j)) || s.unitAt(j) == _dot)) {
        j++;
      }
      return j == to ? TokenKind.number : TokenKind.plain;
    }
    return s.hasWord(_constants, from, to)
        ? TokenKind.constant
        : TokenKind.plain;
  }
}

const _hash = 0x23;
const _semicolon = 0x3B;
const _slash = 0x2F;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _equals = 0x3D;
const _colon = 0x3A;
const _bang = 0x21;
const _question = 0x3F;
const _minus = 0x2D;
const _dot = 0x2E;
const _dollar = 0x24;
const _backslash = 0x5C;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
