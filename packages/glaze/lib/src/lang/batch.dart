/// Windows Batch language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Windows Batch files (`.bat`, `.cmd`): commands in any case, `rem` and `::`
/// comments, `:labels`, `%var%`, `%~dp0`, `%%i`, and `!var!` variables, `set`,
/// `if`, `for`, redirections, `echo` text, and `^` as escape and line
/// continuation.
///
/// Quotes and variables end at the end of their line.
const batchLanguage = Language(
  name: 'batch',
  aliases: ['bat', 'cmd'],
  extensions: ['bat', 'cmd'],
  editing: EditingData(lineComment: 'rem', brackets: '()', quotes: '"'),
  lexer: _BatchLexer(),
);

// The mode of a line that goes on after `^`: what comes next.
const _command = 0;
const _arguments = 1;
const _echo = 2;

const int _letters = charLower | charUpper;

const _control = 1;
const _isEcho = 2;
const _isSet = 3;
const _isRem = 4;
const _isIf = 5;
const _isGoto = 6;
const _isCall = 7;
const _takesCommand = 8; // `else`, `do`
const _isIn = 9;
const _isFor = 10;

final _words = WordTable.combine([
  (
    const ['exit', 'shift', 'setlocal', 'endlocal', 'start'],
    _control,
  ),
  (const ['for'], _isFor),
  (const ['echo'], _isEcho),
  (const ['set'], _isSet),
  (const ['rem'], _isRem),
  (const ['if'], _isIf),
  (const ['goto'], _isGoto),
  (const ['call'], _isCall),
  (const ['else', 'do'], _takesCommand),
  (const ['in'], _isIn),
], caseless: true);

final _compare = WordSet.split('equ neq lss leq gtr geq', caseless: true);
final _tests = WordSet.split(
  'exist defined errorlevel cmdextversion',
  caseless: true,
);
final _devices = WordSet.split('nul con prn aux', caseless: true);

// Where the condition of an `if` stands.
const _left = 1; // the first operand, or a test such as `exist`
const _operator = 2;
const _right = 3; // the last operand

final class _BatchLexer extends Lexer {
  const _BatchLexer();

  /// Only a `^` at the end carries anything to the next line.
  @override
  StateId skipLine(TokenScanner s, StateId state) =>
      s.unitAt(s.length - 1) == chCaret ? lexLine(s, state) : StateId.root;

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var expected = s.states[state]?.mode ?? _command;
    var condition = 0;
    var depth = 0;
    var afterIn = false;
    var loop = false;
    var arithmetic = false;
    final first = s.skipBlanks();
    if (expected == _command && s.unitAt(first) == chColon) {
      s.emit(TokenKind.plain, first);
      if (s.peek(1) == chColon) {
        s.emitRest(TokenKind.comment);
      } else {
        s.emit(TokenKind.key, _labelEnd(s, first + 1));
        s.emitRest(TokenKind.comment);
      }
      return StateId.root;
    }
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chCaret) {
        if (s.pos + 1 >= s.length) {
          s.emitLength(TokenKind.escape, 1);
          final next = condition != 0 ? _arguments : expected;
          return next == _command ? StateId.root : s.states.state(next);
        }
        s.emit(TokenKind.escape, s.characterEnd(s.pos + 1));
      } else if (c == chAmp || c == chBar) {
        s.emitLength(TokenKind.operator, s.peek(1) == c ? 2 : 1);
        expected = _command;
        condition = 0;
        arithmetic = false;
      } else if (c == chLess ||
          c == chGreater ||
          isDigitUnit(c) && _isRedirect(s)) {
        _redirect(s);
      } else if (c == chPercent) {
        _percent(s, TokenKind.plain, s.length);
        if (condition != 0) {
          condition = _after(s, condition);
          expected = condition == 0 ? _command : expected;
        } else if (expected == _command) {
          expected = _arguments;
        }
      } else if (c == chBang && _bang(s, s.length) || c == chDoubleQuote) {
        if (c == chDoubleQuote) {
          _quoted(s);
        }
        if (condition != 0) {
          condition = _after(s, condition);
          expected = condition == 0 ? _command : expected;
        } else if (expected == _command) {
          expected = _arguments;
        }
      } else if (expected == _echo) {
        if (c == chCloseParen && depth > 0) {
          s.emitLength(TokenKind.punctuation, 1);
          depth--;
          expected = _command;
        } else {
          _echoText(s, depth);
        }
      } else if (c == chOpenParen) {
        s.emitLength(TokenKind.punctuation, 1);
        depth++;
        // The list of a `for` is not a command.
        expected = afterIn ? _arguments : _command;
        afterIn = false;
      } else if (c == chCloseParen) {
        s.emitLength(TokenKind.punctuation, 1);
        depth--;
        // `else` follows.
        expected = _command;
      } else if (c == chEquals) {
        final twice = s.peek(1) == chEquals;
        s.emitLength(TokenKind.operator, twice ? 2 : 1);
        if (twice && condition == _operator) {
          condition = _right;
        }
      } else if (c == chAt && expected == _command) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chColon && expected == _command && s.peek(1) == chColon) {
        s.emitRest(TokenKind.comment);
      } else if (c == chSlash && expected != _command && !arithmetic) {
        var end = s.pos + 1;
        if (s.unitAt(end) == chQuestion) {
          end++;
        } else {
          end = s.scanFlags(charAsciiIdentPart, end);
        }
        s.emit(TokenKind.attribute, end);
      } else if (c == chComma || c == chSemicolon) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (arithmetic) {
        _arithmetic(s);
      } else if (condition != 0) {
        final end = _wordEnd(s);
        if (condition == _left &&
            s.hasLowerAt('not', s.pos) &&
            end == s.pos + 3) {
          s.emit(TokenKind.keyword, end);
        } else if (condition == _left && s.hasWord(_tests, s.pos, end)) {
          s.emit(TokenKind.keyword, end);
          condition = _right;
        } else if (condition == _operator && s.hasWord(_compare, s.pos, end)) {
          s.emit(TokenKind.keyword, end);
          condition = _right;
        } else {
          _plainWord(s, end);
          condition = _after(s, condition);
        }
        if (condition == 0) {
          expected = _command;
        }
      } else if (expected == _command) {
        final end = _commandEnd(s);
        final tag = s.lookupRange(_words, s.pos, end);
        if (tag == _isRem) {
          s.emitRest(TokenKind.comment);
          return StateId.root;
        }
        s.emit(
          tag == 0 ? TokenKind.function : TokenKind.keyword,
          end,
        );
        expected = _arguments;
        switch (tag) {
          case _isEcho:
            expected = _echo;
            _afterEcho(s);
          case _isSet:
            arithmetic = _set(s, depth);
          case _isIf:
            condition = _left;
          case _isGoto:
            _target(s);
          case _isCall:
            if (s.unitAt(s.skipBlanks()) == chColon) {
              _target(s);
            } else {
              expected = _command;
            }
          case _takesCommand:
            expected = _command;
          case _isFor:
            loop = true;
        }
      } else {
        final end = _wordEnd(s);
        final tag = s.lookupRange(_words, s.pos, end);
        if (loop && tag == _isIn) {
          s.emit(TokenKind.keyword, end);
          afterIn = true;
        } else if (loop && tag == _takesCommand) {
          s.emit(TokenKind.keyword, end);
          expected = _command;
        } else {
          _plainWord(s, end);
        }
      }
    }
    return StateId.root;
  }

  /// The condition after the operand, or a part of one, that ends here.
  static int _after(TokenScanner s, int condition) {
    final next = s.current;
    if (next >= 0 && !isBlankUnit(next) && next != chEquals) {
      return condition;
    }
    return switch (condition) {
      _left => _operator,
      _right => 0,
      _ => condition,
    };
  }

  /// Whether the digit at the cursor is the handle of a redirection, as in
  /// `2>nul`.
  static bool _isRedirect(TokenScanner s) {
    final next = s.peek(1);
    final before = s.peek(-1);
    return (next == chGreater || next == chLess) &&
        (before < 0 || isBlankUnit(before) || before == chCloseParen);
  }

  /// `>`, `>>`, `<`, `2>&1`.
  static void _redirect(TokenScanner s) {
    var i = s.pos;
    if (isDigitUnit(s.unitAt(i))) {
      i++;
    }
    i++;
    if (s.unitAt(i) == chGreater) {
      i++;
    }
    if (s.unitAt(i) == chAmp) {
      s.emit(TokenKind.operator, i + 1);
      if (isDigitUnit(s.current)) {
        s.emitLength(TokenKind.number, 1);
      }
    } else {
      s.emit(TokenKind.operator, i);
      final from = s.skipBlanks();
      final end = s.scanFlags(charAsciiIdentPart, from);
      if (s.hasWord(_devices, from, end)) {
        s
          ..emit(TokenKind.plain, from)
          ..emit(TokenKind.constant, end);
      }
    }
  }

  /// The end of the variable at the `%` at [at], or `at + 1` if it opens none.
  static int _percentEnd(TokenScanner s, int at) {
    final next = s.unitAt(at + 1);
    if (next == chPercent) {
      var i = at + 2;
      if (s.unitAt(i) == chTilde) {
        i = s.scanFlags(charAsciiIdentPart, i + 1);
        return i > at + 3 ? i : at + 2;
      }
      return isAsciiIdentPartUnit(s.unitAt(i)) &&
              !isAsciiIdentPartUnit(s.unitAt(i + 1))
          ? i + 1
          : at + 2;
    }
    if (next == chTilde) {
      final i = s.scanFlags(_letters, at + 2);
      final last = s.unitAt(i);
      return isDigitUnit(last) || last == chStar ? i + 1 : at + 1;
    }
    if (isDigitUnit(next) || next == chStar) {
      return at + 2;
    }
    final close = s.indexOfChar(chPercent, at + 1);
    return close < 0 ? at + 1 : close + 1;
  }

  /// A variable or `%%` at the cursor that ends by [limit], or else one `%`
  /// of [kind].
  static void _percent(TokenScanner s, TokenKind kind, int limit) {
    var end = _percentEnd(s, s.pos);
    if (end > limit) {
      end = s.pos + 1;
    }
    if (end == s.pos + 1) {
      s.emit(kind, end);
    } else if (end == s.pos + 2 && s.peek(1) == chPercent) {
      s.emit(TokenKind.escape, end);
    } else {
      s.emit(TokenKind.variable, end);
    }
  }

  /// `!var!` that ends by [limit], if the cursor starts one.
  static bool _bang(TokenScanner s, int limit) {
    final next = s.peek(1);
    if (next < 0 || isBlankUnit(next) || next == chEquals || next == chBang) {
      return false;
    }
    final close = s.indexOfChar(chBang, s.pos + 1);
    if (close < 0 || close >= limit || isBlankUnit(s.unitAt(close - 1))) {
      return false;
    }
    s.emit(TokenKind.variable, close + 1);
    return true;
  }

  /// Emits up to [end] as [kind] with the variables in it.
  static void _withVariables(TokenScanner s, int end, TokenKind kind) {
    while (s.pos < end) {
      s.emit(kind, _scanToVariable(s, end));
      if (s.pos >= end) {
        break;
      }
      if (s.current == chPercent) {
        _percent(s, kind, end);
      } else if (!_bang(s, end)) {
        s.emitLength(kind, 1);
      }
    }
  }

  static int _scanToVariable(TokenScanner s, int end) {
    var i = s.pos;
    while (i < end) {
      final c = s.unitAt(i);
      if (c == chPercent || c == chBang) {
        break;
      }
      i++;
    }
    return i;
  }

  /// The `"` that closes the one at the cursor, or the end of the line.
  static int _quoteEnd(TokenScanner s) {
    final close = s.indexOfChar(chDoubleQuote, s.pos + 1);
    return close < 0 ? s.length : close + 1;
  }

  static void _quoted(TokenScanner s) {
    final end = _quoteEnd(s);
    s.emitLength(TokenKind.string, 1);
    _withVariables(s, end, TokenKind.string);
  }

  /// The `.` of `echo.`, and `on` or `off`.
  static void _afterEcho(TokenScanner s) {
    final c = s.current;
    if (c == chDot || c == chColon || c == chSlash || c == chOpenParen) {
      s.emitLength(TokenKind.keyword, 1);
      return;
    }
    final from = s.skipBlanks();
    final end = s.scanFlags(charAsciiIdentPart, from);
    if ((end - from == 2 && s.hasLowerAt('on', from) ||
            end - from == 3 && s.hasLowerAt('off', from)) &&
        _isLast(s, end)) {
      s
        ..emit(TokenKind.plain, from)
        ..emit(TokenKind.constant, end);
    }
  }

  /// Whether nothing but a redirection or another command follows [from].
  static bool _isLast(TokenScanner s, int from) {
    final c = s.unitAt(s.skipBlanks(from));
    return c < 0 ||
        c == chAmp ||
        c == chBar ||
        c == chGreater ||
        c == chLess ||
        c == chCloseParen;
  }

  /// Text of `echo` up to a variable, quote, escape, redirection, or, inside
  /// parentheses on this line, `)`.
  static void _echoText(TokenScanner s, int depth) {
    final len = s.length;
    var i = s.pos + 1;
    while (i < len) {
      final c = s.unitAt(i);
      if (c == chPercent ||
          c == chBang ||
          c == chCaret ||
          c == chDoubleQuote ||
          c == chAmp ||
          c == chBar ||
          c == chLess ||
          c == chGreater ||
          c == chCloseParen && depth > 0 ||
          isDigitUnit(c) &&
              isBlankUnit(s.unitAt(i - 1)) &&
              (s.unitAt(i + 1) == chGreater || s.unitAt(i + 1) == chLess)) {
        break;
      }
      i++;
    }
    s.emit(TokenKind.string, i);
  }

  /// `/a`, `/p`, and `name=` after `set`. Returns whether the rest is
  /// arithmetic.
  static bool _set(TokenScanner s, int depth) {
    var at = s.skipBlanks();
    var arithmetic = false;
    var prompt = false;
    if (s.unitAt(at) == chSlash) {
      final option = foldAscii(s.unitAt(at + 1));
      arithmetic = option == 0x61; // a
      prompt = option == 0x70; // p
      s
        ..emit(TokenKind.plain, at)
        ..emit(TokenKind.attribute, s.scanFlags(charAsciiIdentPart, at + 1));
      at = s.skipBlanks();
    }
    if (arithmetic) {
      return true;
    }
    final quoted = s.unitAt(at) == chDoubleQuote;
    final from = quoted ? at + 1 : at;
    final len = s.length;
    var equals = from;
    while (equals < len) {
      final c = s.unitAt(equals);
      if (c == chEquals || c == chDoubleQuote || c == chAmp || c == chBar) {
        break;
      }
      equals++;
    }
    if (s.unitAt(equals) != chEquals) {
      return false;
    }
    s.emit(TokenKind.plain, at);
    var end = len;
    if (quoted) {
      // The value goes on to the last quote of the command.
      end = _commandLimit(s, at, depth) - 1;
      while (end > equals && s.unitAt(end) != chDoubleQuote) {
        end--;
      }
      s.emitLength(TokenKind.string, 1);
    }
    _withVariables(s, equals, TokenKind.variable);
    s.emit(TokenKind.operator, equals + 1);
    if (quoted) {
      final closed = end > equals;
      _withVariables(
        s,
        closed ? end + 1 : _commandLimit(s, at, depth),
        TokenKind.string,
      );
    } else {
      _withVariables(
        s,
        _commandLimit(s, s.pos, depth),
        prompt ? TokenKind.string : TokenKind.plain,
      );
    }
    return false;
  }

  /// Where the command that goes on at [from] ends: at a redirection,
  /// another command, the `)` of a block, or a `^` that goes on to the next
  /// line. Quotes hide them.
  static int _commandLimit(TokenScanner s, int from, int depth) {
    final len = s.length;
    var quoted = false;
    var i = from;
    while (i < len) {
      final c = s.unitAt(i);
      if (c == chDoubleQuote) {
        quoted = !quoted;
      } else if (!quoted) {
        if (c == chAmp ||
            c == chBar ||
            c == chLess ||
            c == chGreater ||
            c == chCloseParen && depth > 0 ||
            c == chCaret && i + 1 >= len) {
          break;
        }
        if (c == chCaret) {
          i++;
        }
      }
      i++;
    }
    return i > len ? len : i;
  }

  /// One number, name, or operator of `set /a`.
  static void _arithmetic(TokenScanner s) {
    final c = s.current;
    if (isDigitUnit(c)) {
      s.emit(TokenKind.number, s.scanFlags(charAsciiIdentPart));
    } else if (isIdentStartUnit(c)) {
      s.emit(TokenKind.variable, s.scanIdentifier());
    } else if (c == chOpenParen || c == chCloseParen) {
      s.emitLength(TokenKind.punctuation, 1);
    } else {
      s.emitLength(TokenKind.operator, 1);
    }
  }

  /// The label after `goto` or `call`.
  static void _target(TokenScanner s) {
    final from = s.skipBlanks();
    final colon = s.unitAt(from) == chColon ? 1 : 0;
    final first = s.unitAt(from + colon);
    if (first == chPercent || first == chBang) {
      return;
    }
    final end = _labelEnd(s, from + colon);
    if (end > from) {
      s
        ..emit(TokenKind.plain, from)
        ..emit(TokenKind.key, end);
    }
  }

  static int _labelEnd(TokenScanner s, int from) {
    final len = s.length;
    var i = from;
    while (i < len) {
      final c = s.unitAt(i);
      if (isBlankUnit(c) ||
          c == chAmp ||
          c == chBar ||
          c == chLess ||
          c == chGreater ||
          c == chCloseParen ||
          c == chColon) {
        break;
      }
      i++;
    }
    return i;
  }

  static bool _isDelimiter(int c) => switch (c) {
    // blank " & ( ) , ; < = > | ^ %
    0x20 || 0x09 || 0x22 || 0x26 || 0x28 || 0x29 || 0x2C || 0x3B => true,
    0x3C || 0x3D || 0x3E || 0x7C || 0x5E || 0x25 => true,
    _ => false,
  };

  static int _wordEnd(TokenScanner s) {
    final len = s.length;
    var i = s.pos + 1;
    while (i < len && !_isDelimiter(s.unitAt(i))) {
      i++;
    }
    return i;
  }

  /// The end of a command name. `echo.`, `cd..`, and `if/i` stop after the
  /// name; a path goes on.
  static int _commandEnd(TokenScanner s) {
    final end = _wordEnd(s);
    final letters = s.scanFlags(_letters);
    if (letters > s.pos && letters < end) {
      final next = s.unitAt(letters);
      if ((next == chDot ||
              next == chSlash ||
              next == chColon ||
              next == chBackslash) &&
          (s.lookupRange(_words, s.pos, letters) != 0 ||
              letters - s.pos == 2 && s.hasLowerAt('cd', s.pos))) {
        return letters;
      }
    }
    return end;
  }

  /// A word that is no command: a number, a device, or plain.
  static void _plainWord(TokenScanner s, int end) {
    if (s.hasWord(_devices, s.pos, end)) {
      s.emit(TokenKind.constant, end);
    } else if (isDigitUnit(s.current) && s.scanFlags(charDigit) == end) {
      s.emit(TokenKind.number, end);
    } else {
      _withVariables(s, end, TokenKind.plain);
    }
  }
}
