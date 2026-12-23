/// nginx configuration language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// nginx configuration (`nginx.conf`): directive names, `location` and `if`
/// with their modifiers and patterns, `$variables`, sizes and times such as
/// `10m`, `on` and `off`, comments, quoted strings over several lines, and Lua
/// in `*_by_lua_block`.
///
/// The extension `conf` is not claimed, because many formats use it.
const nginxLanguage = Language(
  name: 'nginx',
  aliases: ['nginxconf'],
  fileNames: ['nginx.conf'],
  editing: EditingData.hashStyle,
  lexer: _NginxLexer(),
);

const _code = 0; // flags: what is expected | parentheses << 3
const _string = 1; // flags: code flags | _singleQuoted | _pattern
const _lua = 2; // flags: braces << 1 | inside a long bracket

// What is expected, the low bits of the flags.
const _directive = 0;
const _arguments = 1;
const _location = 2;
const _condition = 3; // inside `if`
const _rewrite = 4; // a pattern comes first
const _luaBlock = 5; // `{` opens Lua
const _operand = 6; // a pattern of `location` comes next
const _match = 7; // a pattern of `if` comes next

const _expected = 7;
const _parens = 0x38;
const _paren = 8;
const _singleQuoted = 0x40;
const _pattern = 0x80;

final _constants = WordSet.split('on off', caseless: true);

final class _NginxLexer extends Lexer {
  const _NginxLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    final frame = s.states[state];
    if (frame == null || frame.mode == _code) {
      final first = s.skipBlanks(0);
      // A blank line or a comment changes nothing.
      if (first == s.length || s.unitAt(first) == chHash) {
        return state;
      }
      if (_endsStatement(s, first)) {
        return StateId.root;
      }
    }
    return lexLine(s, state);
  }

  /// Whether the line ends in `;`, and holds nothing that could hide it or
  /// start a block.
  bool _endsStatement(TokenScanner s, int from) {
    var end = s.length;
    while (end > from && isBlankUnit(s.unitAt(end - 1))) {
      end--;
    }
    if (s.unitAt(end - 1) != chSemicolon) {
      return false;
    }
    // A `{` may open Lua.
    return s.scanUntil4(chDoubleQuote, chQuote, chHash, chBackslash, from) ==
            s.length &&
        s.indexOfChar(chOpenBrace, from) < 0;
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _string => _stringBody(s, frame!),
        _lua => _luaBody(s, frame!),
        _ => _statement(s, frame?.flags ?? 0),
      };
    }
    // An empty line leaves a frame as it is.
    return s.states.idOf(frame);
  }

  LexStateNode? _codeFrame(TokenScanner s, int flags) =>
      flags == _directive ? null : s.states.node(_code, flags: flags);

  LexStateNode? _statement(TokenScanner s, int from) {
    var flags = from;
    final len = s.length;
    while (!s.atEnd) {
      final c = s.current;
      final expected = flags & _expected;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chHash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chSemicolon || c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        flags = _directive;
      } else if (c == chOpenBrace) {
        s.emitLength(TokenKind.punctuation, 1);
        if (expected == _luaBlock) {
          return _openLua(s);
        }
        flags = _directive;
      } else if (c == chDoubleQuote || c == chQuote) {
        final pattern =
            expected == _operand || expected == _match || expected == _rewrite;
        flags = _after(flags);
        final frame = s.states.node(
          _string,
          flags:
              flags |
              (c == chQuote ? _singleQuoted : 0) |
              (pattern ? _pattern : 0),
        );
        s.emitLength(pattern ? TokenKind.regex : TokenKind.string, 1);
        final open = _stringBody(s, frame);
        if (open != null && open.mode == _string) {
          return open;
        }
      } else if (expected == _directive) {
        flags = _directiveName(s);
      } else if (expected == _condition && c == chOpenParen) {
        s.emitLength(TokenKind.punctuation, 1);
        if (flags & _parens != _parens) {
          flags += _paren;
        }
      } else if (expected == _condition && c == chCloseParen) {
        s.emitLength(TokenKind.punctuation, 1);
        if (flags & _parens != 0) {
          flags -= _paren;
        }
      } else if (c == chTilde) {
        // `~`, `~*`, and a pattern after it, in `server_name` or `map` too.
        s.emitLength(TokenKind.operator, s.peek(1) == chStar ? 2 : 1);
        flags = flags & _parens | _pattern1(expected);
      } else if ((expected == _location &&
              (c == chEquals || c == chCaret && s.peek(1) == chTilde)) ||
          expected == _condition && _isTest(s)) {
        final end = _operatorEnd(s);
        // In `location`, `^~` comes before a prefix, not a pattern.
        final match =
            expected == _condition &&
            (s.unitAt(end - 1) == chTilde || s.unitAt(end - 1) == chStar);
        s.emit(TokenKind.operator, end);
        if (match) {
          flags = flags & _parens | _match;
        }
      } else if (expected == _operand ||
          expected == _match ||
          expected == _rewrite) {
        s.emit(TokenKind.regex, _patternEnd(s, flags));
        flags = _after(flags);
      } else {
        _word(s, len, flags);
        flags = _after(flags);
      }
    }
    return _codeFrame(s, flags);
  }

  static int _pattern1(int expected) =>
      expected == _condition || expected == _match ? _match : _operand;

  /// The flags after an argument.
  static int _after(int flags) => switch (flags & _expected) {
    _operand || _rewrite => flags & _parens | _arguments,
    _match => flags & _parens | _condition,
    _directive => _arguments,
    _ => flags,
  };

  int _directiveName(TokenScanner s) {
    final start = s.pos;
    final end = _wordEnd(s, start);
    final first = s.current;
    if (first == chTilde) {
      // An entry of `map`.
      s.emitLength(TokenKind.operator, s.peek(1) == chStar ? 2 : 1);
      return _operand;
    }
    var i = start;
    while (i < end && isAsciiIdentPartUnit(s.unitAt(i))) {
      i++;
    }
    final named = i == end && i > start && isAlphaUnit(first);
    if (!named) {
      _word(s, s.length, _arguments);
      return _arguments;
    }
    s.emit(TokenKind.keyword, end);
    if (s.isWord(start, end, 'location')) {
      return _location;
    }
    if (s.isWord(start, end, 'if')) {
      return _condition;
    }
    if (s.isWord(start, end, 'rewrite')) {
      return _rewrite;
    }
    if (end - start > 13 && s.startsWithAt('_by_lua_block', end - 13)) {
      return _luaBlock;
    }
    return _arguments;
  }

  /// `=`, `!=`, `~`, `!~*`, `-f`, `!-d`, and the like, in `if`.
  bool _isTest(TokenScanner s) {
    final c = s.current;
    if (c == chEquals) {
      return true;
    }
    final at = c == chBang ? s.pos + 1 : s.pos;
    final u = s.unitAt(at);
    if (c == chBang && (u == chEquals || u == chTilde)) {
      return true;
    }
    final test = s.unitAt(at + 1);
    final after = s.unitAt(at + 2);
    // -f -d -e -x
    return u == chMinus &&
        (test == 0x66 || test == 0x64 || test == 0x65 || test == 0x78) &&
        (after < 0 || isBlankUnit(after));
  }

  int _operatorEnd(TokenScanner s) {
    var i = s.pos;
    if (s.unitAt(i) == chBang) {
      i++;
    }
    final u = s.unitAt(i);
    if (u == chMinus) {
      return i + 2;
    }
    if (u == chCaret) {
      return i + 2;
    }
    if (u == chTilde && s.unitAt(i + 1) == chStar) {
      return i + 2;
    }
    return i + 1;
  }

  /// The end of the word at [from]: it stops at a blank, `;`, or a `{` that
  /// does not follow `$`.
  int _wordEnd(TokenScanner s, int from) {
    final len = s.length;
    var i = from;
    while (i < len) {
      final c = s.unitAt(i);
      if (isBlankUnit(c) ||
          c == chSemicolon ||
          c == chOpenBrace && (i == from || s.unitAt(i - 1) != chDollar)) {
        break;
      }
      i += c == chBackslash ? 2 : 1;
    }
    return i > len ? len : i;
  }

  /// A pattern ends as a word does, and in `if` before the `)` of the
  /// condition.
  int _patternEnd(TokenScanner s, int flags) {
    final end = _wordEnd(s, s.pos);
    if (flags & _expected != _match) {
      return end;
    }
    var depth = 0;
    for (var i = s.pos; i < end; i++) {
      final c = s.unitAt(i);
      if (c == chBackslash) {
        i++;
      } else if (c == chOpenParen) {
        depth++;
      } else if (c == chCloseParen && depth-- == 0) {
        return i > s.pos ? i : i + 1;
      }
    }
    return end;
  }

  /// An argument: variables, numbers, `on` and `off`, and the rest.
  void _word(TokenScanner s, int len, int flags) {
    final start = s.pos;
    var end = _wordEnd(s, start);
    if (flags & _expected == _condition) {
      var i = start + 1;
      while (i < end && s.unitAt(i) != chCloseParen) {
        i++;
      }
      end = i;
    }
    if (end <= start) {
      s.emitLength(TokenKind.plain, 1);
      return;
    }
    if (isDigitUnit(s.unitAt(start)) && _isNumber(s, start, end)) {
      s.emit(TokenKind.number, end);
    } else if (s.hasWord(_constants, start, end)) {
      s.emit(TokenKind.constant, end);
    } else {
      _withVariables(s, end, TokenKind.plain);
    }
  }

  /// A size or time such as `10m` or `1h30m`, or an address such as
  /// `127.0.0.1:80`.
  bool _isNumber(TokenScanner s, int from, int to) {
    var i = from;
    while (i < to) {
      final c = s.unitAt(i);
      if (isDigitUnit(c)) {
        i++;
        continue;
      }
      if (!isDigitUnit(s.unitAt(i - 1))) {
        return false;
      }
      if (c == chDot || c == chColon || c == chSlash) {
        i++;
      } else if (c == 0x6D && s.unitAt(i + 1) == 0x73) {
        i += 2; // ms
      } else if (_isUnit(c)) {
        i++;
      } else {
        return false;
      }
    }
    return true;
  }

  // k K m M g G s h d w y
  static bool _isUnit(int c) => switch (c) {
    0x6B || 0x4B || 0x6D || 0x4D || 0x67 || 0x47 => true,
    0x73 || 0x68 || 0x64 || 0x77 || 0x79 => true,
    _ => false,
  };

  /// Emits up to [end] as [kind], with `$name` and `${name}` as variables.
  void _withVariables(TokenScanner s, int end, TokenKind kind) {
    var i = s.pos;
    while (i < end) {
      final c = s.unitAt(i);
      if (c == chBackslash) {
        i += 2;
        continue;
      }
      if (c != chDollar) {
        i++;
        continue;
      }
      final braced = s.unitAt(i + 1) == chOpenBrace;
      final name = i + (braced ? 2 : 1);
      var stop = name;
      while (stop < end && isAsciiIdentPartUnit(s.unitAt(stop))) {
        stop++;
      }
      if (stop == name || braced && s.unitAt(stop) != chCloseBrace) {
        i++;
        continue;
      }
      if (braced) {
        stop++;
      }
      s
        ..emit(kind, i)
        ..emit(TokenKind.variable, stop);
      i = stop;
    }
    s.emit(kind, end);
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final flags = frame.flags;
    final quote = flags & _singleQuoted != 0 ? chQuote : chDoubleQuote;
    final pattern = flags & _pattern != 0;
    final kind = pattern ? TokenKind.regex : TokenKind.string;
    final len = s.length;
    while (!s.atEnd) {
      final at = s.scanUntil2(quote, chBackslash);
      _withVariables(s, at, kind);
      if (s.atEnd) {
        break;
      }
      if (s.current == quote) {
        s.emitLength(kind, 1);
        return _codeFrame(s, flags & (_expected | _parens));
      }
      final next = s.pos + 1;
      s.emit(
        pattern ? kind : TokenKind.escape,
        next < len ? s.characterEnd(next) : len,
      );
    }
    return frame;
  }

  LexStateNode _openLua(TokenScanner s) {
    final lua = s.registry.byName('lua');
    return s.states.node(
      _lua,
      flags: 1 << 1,
      lang: lua == null ? 0 : s.registry.idOf(lua) + 1,
    );
  }

  LexStateNode? _luaBody(TokenScanner s, LexStateNode frame) {
    final scan = _luaScan(s, s.pos, frame.flags);
    final closes = scan < 0;
    if (frame.lang == 0) {
      s.emit(TokenKind.plain, closes ? -scan - 1 : s.length);
    } else {
      final next = s.embed(
        s.registry.at(frame.lang - 1).lexer,
        frame,
        _luaExit,
      );
      if (!closes) {
        return next!.withFlags(scan);
      }
    }
    if (!closes) {
      return frame.withFlags(scan);
    }
    s.emitLength(TokenKind.punctuation, 1);
    return null;
  }
}

const RawEmbedExit _luaExit = _LuaExit();

final class _LuaExit extends RawEmbedExit {
  const _LuaExit();

  @override
  int findExit(TokenScanner s, int from, int limit, LexStateNode hostFrame) {
    final scan = _luaScan(s, from, hostFrame.flags);
    return scan < 0 ? -scan - 1 : limit;
  }
}

/// Counts the braces of the Lua from [from], outside strings and comments.
///
/// Returns `-(at + 1)` if the `}` at `at` closes the block, or else the flags
/// for the next line.
int _luaScan(TokenScanner s, int from, int flags) {
  final len = s.length;
  var depth = flags >> 1;
  var long = flags & 1 != 0;
  var quote = 0;
  for (var i = from; i < len; i++) {
    final c = s.unitAt(i);
    if (long) {
      if (c == chCloseBracket && s.unitAt(i + 1) == chCloseBracket) {
        long = false;
        i++;
      }
    } else if (quote != 0) {
      if (c == chBackslash) {
        i++;
      } else if (c == quote) {
        quote = 0;
      }
    } else if (c == chDoubleQuote || c == chQuote) {
      quote = c;
    } else if (c == chOpenBracket && s.unitAt(i + 1) == chOpenBracket) {
      long = true;
      i++;
    } else if (c == chMinus && s.unitAt(i + 1) == chMinus) {
      if (s.unitAt(i + 2) != chOpenBracket ||
          s.unitAt(i + 3) != chOpenBracket) {
        break;
      }
      i++;
    } else if (c == chOpenBrace) {
      if (depth < StateTable.maxDepth) {
        depth++;
      }
    } else if (c == chCloseBrace && --depth <= 0) {
      return -i - 1;
    }
  }
  return depth << 1 | (long ? 1 : 0);
}
