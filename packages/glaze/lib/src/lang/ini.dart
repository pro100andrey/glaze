/// INI, properties, xcconfig, and `.env` language definitions and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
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
  fileNames: ['.editorconfig', '.gitmodules', '.gitconfig', '.npmrc'],
  editing: EditingData.hashStyle,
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
  editing: EditingData.hashStyle,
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
        if (s.atEnd || s.unitAt(s.length - 1) != chBackslash) {
          return StateId.root;
        }
      } else if (s.scanUntil3(chBackslash, chDoubleQuote, chQuote) ==
          s.length) {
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
      } else if (c == chHash || c == chSemicolon) {
        if (c == chHash && s.startsWith('#include')) {
          return _include();
        }
        s.emitRest(TokenKind.comment);
      } else if (c == chSlash && s.peek(1) == chSlash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chOpenBracket && _section()) {
        // Heading emitted.
      } else {
        final (found, frame) = _keyValue();
        if (found) {
          return frame;
        }
        if (c == chBang) {
          s.emitLength(TokenKind.punctuation, 1);
        }
        s.emitRest(TokenKind.plain);
      }
    }
    return null;
  }

  LexStateNode? _include() {
    s.emitLength(TokenKind.keyword, 8);
    if (s.current == chQuestion) {
      s.emitLength(TokenKind.keyword, 1);
    }
    return value(first: false);
  }

  bool _section() {
    var close = s.length;
    while (close > s.pos && isBlankUnit(s.unitAt(close - 1))) {
      close--;
    }
    if (close - 1 > s.pos && s.unitAt(close - 1) == chCloseBracket) {
      close--;
    } else {
      close = s.indexOfChar(chCloseBracket);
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
      if (c == chOpenBracket) {
        final close = s.indexOfChar(chCloseBracket, k);
        if (close < 0) {
          return (false, null);
        }
        k = close + 1;
      } else if (isBlankUnit(c) || c == chEquals || c == chColon) {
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
    if (separator == chColon) {
      if (j + 1 < len && !isBlankUnit(s.unitAt(j + 1))) {
        return (false, null);
      }
    } else if (separator != chEquals) {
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
          (c == chHash ||
              c == chSemicolon ||
              c == chSlash && s.peek(1) == chSlash)) {
        s.emitRest(TokenKind.comment);
        return null;
      }
      if (c == chBackslash) {
        if (s.pos + 1 >= s.length) {
          s.emitLength(TokenKind.escape, 1);
          return s.states.node(_continued);
        }
        s.emit(TokenKind.plain, s.characterEnd(s.pos + 1));
      } else if ((c == chDoubleQuote || c == chQuote) && wordStart) {
        final frame = _string(c, opens);
        if (frame != null) {
          return frame;
        }
      } else if (c == chDollar) {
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
      if (c == chBackslash && quote == chDoubleQuote) {
        i++;
      }
    }
    return -1;
  }

  void _body(int quote, int end) {
    final double = quote == chDoubleQuote;
    var j = s.pos;
    while (j < end) {
      final c = s.unitAt(j);
      if (double && c == chBackslash && j + 1 < end) {
        s.emit(TokenKind.string, j);
        j = s.characterEnd(j + 1);
        s.emit(TokenKind.escape, j);
      } else if (double && c == chDollar && _variableEnd(j, end) != j + 1) {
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
    if (open == chOpenParen || open == chOpenBrace) {
      final close = open == chOpenParen ? chCloseParen : chCloseBrace;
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
          c == chDollar ||
          c == chBackslash ||
          c == chDoubleQuote ||
          c == chQuote) {
        break;
      }
      i++;
    }
    return i;
  }

  static TokenKind _wordKind(TokenScanner s, int from, int to) {
    final c = s.unitAt(from);
    if (isDigitUnit(c) || c == chMinus && to - from > 1) {
      var j = c == chMinus ? from + 1 : from;
      if (!isDigitUnit(s.unitAt(j))) {
        return TokenKind.plain;
      }
      while (j < to && (isDigitUnit(s.unitAt(j)) || s.unitAt(j) == chDot)) {
        j++;
      }
      return j == to ? TokenKind.number : TokenKind.plain;
    }
    return s.hasWord(_constants, from, to)
        ? TokenKind.constant
        : TokenKind.plain;
  }
}
