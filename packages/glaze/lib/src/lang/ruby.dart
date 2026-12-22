/// Ruby language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Ruby: keywords, constants, builtins, symbols, hash keys, instance/class/
/// global variables, `#{...}` interpolation, percent literals, regex literals,
/// `=begin`/`=end` comments, heredocs, and `__END__`.
const rubyLanguage = Language(
  name: 'ruby',
  aliases: ['rb', 'gemfile', 'rakefile'],
  extensions: ['rb', 'rake', 'gemspec', 'podspec', 'ru', 'jbuilder'],
  fileNames: [
    'gemfile', 'rakefile', 'podfile', 'fastfile', 'appfile', 'brewfile', //
    'guardfile', 'vagrantfile', 'capfile', 'dangerfile', 'berksfile',
    'thorfile',
  ],
  interpreters: ['ruby'],
  lexer: _RubyLexer(),
);

const _comment = 1;
const _string = 2;
const _interpolation = 3;
const _heredoc = 4;
const _data = 5;

const _interpolates = 1;
const _regex = 2;
const _singleQuoted = 4;
const _indented = 16;
const _raw = 32;
const _depthShift = 8;

const _kwBit = 1;
const _constBit = 2;
const _builtinBit = 4;
const _valueAfterBit = 8;

final _words = WordTable.combine([
  (
    'BEGIN END alias and begin break case class def defined? do else elsif end '
            'ensure for if in module next not or redo rescue retry return '
            'super then undef unless until when while yield __method__'
        .split(' '),
    _kwBit,
  ),
  (
    'nil true false self __FILE__ __LINE__ __dir__ __ENCODING__'.split(' '),
    _constBit,
  ),
  (
    'puts print p pp require require_relative load include extend prepend '
            'attr_reader attr_writer attr_accessor private public protected '
            'module_function raise loop lambda proc gets format sprintf '
            'printf catch throw fail block_given? binding freeze using'
        .split(' '),
    _builtinBit,
  ),
  (
    'if unless while until and or not return when case in elsif puts p print '
            'yield then do else begin rescue'
        .split(' '),
    _valueAfterBit,
  ),
]);

const _braces = BalancedEmbedExit(
  openChar: chOpenBrace,
  closeChar: chCloseBrace,
);

/// Marks a line that has opened no heredoc yet for the code inside `#{}`.
const _noHeredocs = 'ruby';

final class _Heredocs {
  final labels = <(String, int)>[];
}

final class _RubyLexer extends Lexer {
  const _RubyLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        !s.startsWith('=begin') &&
        !s.startsWith('__END__') &&
        s.scanUntil4(0x22, 0x27, 0x60, 0x3C) == s.length &&
        s.scanUntil2(0x25, 0x2F) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state]));

  LexStateNode? _lex(TokenScanner s, LexStateNode? start) {
    var frame = start;
    if (frame == null && s.pos == 0) {
      if (s.startsWith('=begin') && (s.length == 6 || isBlankUnit(s.peek(6)))) {
        s.emitRest(TokenKind.comment);
        return s.states.node(_comment);
      }
      if (s.length == 7 && s.startsWithAt('__END__', 0)) {
        s.emitRest(TokenKind.comment);
        return s.states.node(_data);
      }
      if (s.startsWith('#!')) {
        s.emitRest(TokenKind.comment);
        return null;
      }
    }
    if (frame?.mode == _data) {
      return frame;
    }
    // Code inside `#{}` leaves its heredocs to the line around it: their bodies
    // start on the next line whatever is still open. Any other host keeps its
    // own line data in the slot.
    final host = s.scratch;
    final nested = host is _Heredocs || identical(host, _noHeredocs);
    if (!nested) {
      s.scratch = null;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame!),
        _interpolation => _interpolate(s, frame!),
        _heredoc => _heredocBody(s, frame!),
        _ => _code(s, frame),
      };
    }
    if (nested) {
      return frame;
    }
    final opened = s.scratch;
    s.scratch = host;
    if (opened is _Heredocs) {
      for (var i = opened.labels.length - 1; i >= 0; i--) {
        final (label, flags) = opened.labels[i];
        frame = s.states.node(
          _heredoc,
          flags: flags,
          text: label,
          parent: frame,
        );
      }
    }
    return frame;
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final ends = s.startsWith('=end');
    s.emitRest(TokenKind.comment);
    return ends ? frame.parent : frame;
  }

  LexStateNode? _interpolate(TokenScanner s, LexStateNode frame) {
    s.scratch ??= _noHeredocs;
    final next = s.embed(this, frame, _braces);
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.interpolation, 1);
    }
    return next;
  }

  LexStateNode? _heredocBody(TokenScanner s, LexStateNode frame) {
    final label = frame.text;
    if (s.pos == 0) {
      final lead = frame.flags & _indented != 0 ? s.skipBlanks(0) : 0;
      if (s.startsWithAt(label, lead) &&
          s.skipBlanks(lead + label.length) == s.length) {
        s.emitRest(TokenKind.string);
        return frame.parent;
      }
    }
    if (frame.flags & _raw != 0) {
      s.emitRest(TokenKind.string);
      return frame;
    }
    return _text(s, frame, -1, -1, interpolates: true, single: false);
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final marks = frame.text;
    final open = marks.codeUnitAt(0);
    final close = marks.codeUnitAt(marks.length - 1);
    final flags = frame.flags;
    return _text(
      s,
      frame,
      open == close ? -1 : open,
      close,
      interpolates: flags & _interpolates != 0,
      single: flags & _singleQuoted != 0,
    );
  }

  LexStateNode? _text(
    TokenScanner s,
    LexStateNode frame,
    int open,
    int close, {
    required bool interpolates,
    required bool single,
  }) {
    var current = frame;
    final isRegex = frame.flags & _regex != 0;
    final kind = isRegex ? TokenKind.regex : TokenKind.string;
    final len = s.length;
    while (!s.atEnd) {
      var i = s.pos;
      while (i < len) {
        final u = s.unitAt(i);
        if (u == close ||
            u == chBackslash ||
            u == open ||
            (interpolates && u == chHash)) {
          break;
        }
        i++;
      }
      s.emit(kind, i);
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == close) {
        final depth = current.flags >> _depthShift;
        if (depth > 0) {
          current = current.withFlags(current.flags - (1 << _depthShift));
          s.emitLength(kind, 1);
        } else {
          s.emitLength(kind, 1);
          if (isRegex) {
            var flagEnd = s.pos;
            while (flagEnd < len && _isRegexFlag(s.unitAt(flagEnd))) {
              flagEnd++;
            }
            s.emit(kind, flagEnd);
          }
          return frame.parent;
        }
      } else if (c == open) {
        current = current.withFlags(current.flags + (1 << _depthShift));
        s.emitLength(kind, 1);
      } else if (c == chBackslash) {
        final next = s.peek(1);
        if (single && next != chBackslash && next != close && next != open) {
          s.emitLength(kind, 1);
        } else {
          s.emit(TokenKind.escape, _escapeEnd(s));
        }
      } else if (s.peek(1) == chOpenBrace) {
        s.emitLength(TokenKind.interpolation, 2);
        return s.states.node(_interpolation, parent: current);
      } else {
        s.emitLength(kind, 1);
      }
    }
    return current;
  }

  LexStateNode? _code(TokenScanner s, LexStateNode? frame) {
    var declaring = false;
    var typeNext = false;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      final declares = declaring;
      final isType = typeNext;
      if (!isBlankUnit(c)) {
        declaring = false;
        typeNext = false;
      }
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (declares && c == chDot) {
        // `def self./(x)`: the name still follows.
        declaring = true;
        s.emitLength(TokenKind.punctuation, 1);
      } else if (declares && _isOperatorName(c)) {
        var end = s.pos + 1;
        while (end < s.length && _isOperatorName(s.unitAt(end))) {
          end++;
        }
        s.emit(TokenKind.function, end);
      } else if (c == chHash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chDoubleQuote || c == chBacktick) {
        s.emitLength(TokenKind.string, 1);
        return _open(s, frame, c == chDoubleQuote ? '"' : '`', _interpolates);
      } else if (c == chQuote) {
        s.emitLength(TokenKind.string, 1);
        return _open(s, frame, "'", _singleQuoted);
      } else if (c == chSlash && _valueExpected(s)) {
        s.emitLength(TokenKind.regex, 1);
        return _open(s, frame, '/', _interpolates | _regex);
      } else if (c == chPercent) {
        final literal = _percentLiteral(s);
        if (literal != null) {
          return _percentOpen(s, frame, literal);
        }
        s.emitLength(TokenKind.operator, 1);
      } else if (c == chLess && next == chLess && _heredocStart(s)) {
        // Heredoc start emitted and queued.
      } else if (c == chColon && next == chDoubleQuote) {
        s.emitLength(TokenKind.constant, 2);
        return _open(s, frame, '"', _interpolates);
      } else if (c == chQuestion && _characterEnd(s) > 0) {
        s.emit(TokenKind.string, _characterEnd(s));
      } else if (c == chColon && next == chColon) {
        s.emitLength(TokenKind.punctuation, 2);
        if (isIdentStartUnit(s.current)) {
          final end = s.scanIdentifier();
          s.emit(
            s.startsWithAt('(', end) ? TokenKind.function : TokenKind.type,
            end,
          );
        }
      } else if (c == chColon && isIdentStartUnit(next)) {
        s.emit(TokenKind.constant, _nameEnd(s, s.pos + 1));
      } else if (c == chColon && _operatorSymbolEnd(s) > 0) {
        s.emit(TokenKind.constant, _operatorSymbolEnd(s));
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c == chAt || c == chDollar && next != -1) {
        var from = s.pos + 1;
        if (c == chAt && next == chAt) {
          from++;
        }
        final end = from < s.length && isIdentStartUnit(s.unitAt(from))
            ? s.scanIdentifier(from)
            : from + (c == chDollar ? 1 : 0);
        s.emit(TokenKind.variable, end);
      } else if (isIdentStartUnit(c)) {
        final r = _name(s, declares, isType);
        declaring = r == 1 || r == 3;
        typeNext = r == 2;
      } else if (c == chOpenBrace || c == chCloseBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        var end = s.pos + 1;
        final limit = s.pos + 3 < s.length ? s.pos + 3 : s.length;
        while (end < limit) {
          final next = s.unitAt(end);
          if (next < 0 ||
              next >= 128 ||
              (asciiFlags[next] & charCOp) == 0 ||
              next == chSlash && _precedesRegex(s.unitAt(end - 1))) {
            break;
          }
          end++;
        }
        s.emit(TokenKind.operator, end);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return frame;
  }

  LexStateNode _open(
    TokenScanner s,
    LexStateNode? frame,
    String marks,
    int flags,
  ) => s.states.node(_string, flags: flags, text: marks, parent: frame);

  (int, int, int, int)? _percentLiteral(TokenScanner s) {
    final letter = s.peek(1);
    var delimiter = letter;
    var length = 2;
    var flags = _interpolates;
    switch (letter) {
      case 0x77 || 0x69 || 0x71 || 0x73 || 0x78:
        flags = letter == 0x78 ? _interpolates : _singleQuoted;
        delimiter = s.peek(2);
        length = 3;
      case 0x57 || 0x49 || 0x51:
        delimiter = s.peek(2);
        length = 3;
      case 0x72 || 0x52:
        flags = _interpolates | _regex;
        delimiter = s.peek(2);
        length = 3;
    }
    if (delimiter < 0 ||
        isIdentPartUnit(delimiter) ||
        isBlankUnit(delimiter) ||
        delimiter == 0x3D && length == 2 ||
        !_valueExpected(s)) {
      return null;
    }
    final close = switch (delimiter) {
      0x28 => 0x29,
      0x5B => 0x5D,
      0x7B => 0x7D,
      0x3C => 0x3E,
      _ => delimiter,
    };
    return (delimiter, close, flags, length);
  }

  LexStateNode _percentOpen(
    TokenScanner s,
    LexStateNode? frame,
    (int, int, int, int) literal,
  ) {
    final (open, close, flags, length) = literal;
    s.emitLength(
      flags & _regex != 0 ? TokenKind.regex : TokenKind.string,
      length,
    );
    return s.states.node(
      _string,
      flags: flags,
      text: open == close
          ? String.fromCharCode(open)
          : String.fromCharCodes([open, close]),
      parent: frame,
    );
  }

  /// End of the symbol of an operator at [TokenScanner.pos], such as `:/`, or
  /// `-1`. Only those whose operator would open a literal matter.
  static int _operatorSymbolEnd(TokenScanner s) {
    final next = s.peek(1);
    final int end;
    if (next == chSlash || next == chPercent || next == chBacktick) {
      end = s.pos + 2;
    } else if (next == chLess && s.peek(2) == chLess) {
      end = s.pos + 3;
    } else {
      return -1;
    }
    if (isIdentPartUnit(s.peek(-1))) {
      return -1; // `a ?b :/c/`
    }
    final after = s.unitAt(end);
    return after < 0 ||
            isBlankUnit(after) ||
            after == chComma ||
            after == chCloseParen ||
            after == chCloseBracket ||
            after == chCloseBrace ||
            after == chDot ||
            after == chSemicolon
        ? end
        : -1;
  }

  bool _heredocStart(TokenScanner s) {
    final len = s.length;
    var i = s.pos + 2;
    var flags = 0;
    final marked = i < len && (s.unitAt(i) == 0x7E || s.unitAt(i) == 0x2D);
    if (marked) {
      flags |= _indented;
      i++;
    }
    var quote = 0;
    if (i < len &&
        (s.unitAt(i) == chQuote ||
            s.unitAt(i) == chDoubleQuote ||
            s.unitAt(i) == chBacktick)) {
      quote = s.unitAt(i);
      i++;
    }
    if (i >= len) {
      return false;
    }
    final isName = isIdentStartUnit(s.unitAt(i));
    if (!isName && quote == 0) {
      return false;
    }
    if (!marked &&
        (quote == 0 && !isUpperUnit(s.unitAt(i)) || !_valueExpected(s))) {
      return false;
    }
    final from = i;
    i = s.scanIdentifier(i);
    if (quote != 0 && s.unitAt(i) != quote) {
      i = s.indexOfChar(quote, i); // `<<'.,.,'`
      if (i <= from) {
        return false;
      }
    }
    final label = s.substring(from, i);
    if (quote != 0) {
      if (i >= len || s.unitAt(i) != quote) {
        return false;
      }
      i++;
      // After a name it may as well append: `out <<", "`. A label in capitals
      // or an argument after it tells a heredoc.
      if (!marked &&
          s.unitAt(i) != chComma &&
          !_isCapitals(label) &&
          !_valueExpected(s, afterName: false)) {
        return false;
      }
      if (quote == chQuote) {
        flags |= _raw;
      }
    }
    s.emit(TokenKind.string, i);
    final kept = s.scratch;
    final opened = kept is _Heredocs ? kept : _Heredocs();
    s.scratch = opened;
    opened.labels.add((label, flags));
    return true;
  }

  static bool _isCapitals(String label) {
    for (var i = 0; i < label.length; i++) {
      final u = label.codeUnitAt(i);
      if (!isUpperUnit(u) && u != 0x5F && (i == 0 || !isDigitUnit(u))) {
        return false;
      }
    }
    return true;
  }

  /// Whether the text before [TokenScanner.pos] leaves room for a value.
  ///
  /// A name does when it may be a method taking the value as its argument,
  /// unless [afterName] is off.
  bool _valueExpected(TokenScanner s, {bool afterName = true}) {
    var i = s.pos - 1;
    var blank = false;
    while (i >= 0 && isBlankUnit(s.unitAt(i)) && s.pos - i < 64) {
      i--;
      blank = true;
    }
    if (i < 0) {
      return true;
    }
    final u = s.unitAt(i);
    if (isBlankUnit(u)) {
      return false;
    }
    // A `!` or `?` with no name before it is an operator, not a suffix.
    if (isIdentPartUnit(u) ||
        (u == 0x3F || u == 0x21) && isIdentPartUnit(s.unitAt(i - 1))) {
      var from = i;
      while (from > 0 && i - from < 40 && isIdentPartUnit(s.unitAt(from - 1))) {
        from--;
      }
      if ((s.lookupRange(_words, from, i + 1) & _valueAfterBit) != 0) {
        return true;
      }
      if (isDigitUnit(s.unitAt(from))) {
        return false;
      }
      final after = s.peek(1);
      return afterName &&
          blank &&
          after != -1 &&
          !isBlankUnit(after) &&
          after != 0x3D;
    }
    return u != 0x29 &&
        u != 0x5D &&
        u != 0x7D &&
        u != chQuote &&
        u != chDoubleQuote;
  }

  /// End of a `?x` character literal at [TokenScanner.pos], or `-1`.
  ///
  /// Only quotes and escapes matter, and only where no value precedes, so a
  /// ternary is never taken for a literal.
  int _characterEnd(TokenScanner s) {
    final next = s.peek(1);
    if (next <= chSpace || next >= 0x7F || isIdentPartUnit(next)) {
      return -1;
    }
    var i = s.pos - 1;
    while (i >= 0 && isBlankUnit(s.unitAt(i))) {
      i--;
    }
    if (i >= 0) {
      final u = s.unitAt(i);
      if (u == chCloseParen ||
          u == chCloseBracket ||
          u == chCloseBrace ||
          u == chQuote ||
          u == chDoubleQuote ||
          u == chQuestion && isIdentPartUnit(s.unitAt(i - 1))) {
        return -1;
      }
      if (isIdentPartUnit(u)) {
        var from = i;
        while (from > 0 && isIdentPartUnit(s.unitAt(from - 1))) {
          from--;
        }
        if ((s.lookupRange(_words, from, i + 1) & _valueAfterBit) == 0) {
          return -1;
        }
      }
    }
    var end = s.pos + 2;
    if (next == chBackslash) {
      end = s.characterEnd(end);
      if (end == s.pos + 2) {
        return -1;
      }
    }
    return isIdentPartUnit(s.unitAt(end)) ? -1 : end;
  }

  int _name(TokenScanner s, bool declares, bool typeNext) {
    final start = s.pos;
    var end = s.scanIdentifier();
    if (end < s.length) {
      final u = s.unitAt(end);
      if ((u == 0x3F || u == 0x21) &&
          !(end + 1 < s.length &&
              s.unitAt(end + 1) == 0x3D &&
              !(end + 2 < s.length &&
                  (s.unitAt(end + 2) == 0x3D ||
                      s.unitAt(end + 2) == 0x7E ||
                      s.unitAt(end + 2) == 0x3E)))) {
        end++;
      } else if (declares &&
          u == 0x3D &&
          end + 1 < s.length &&
          s.unitAt(end + 1) == 0x28) {
        end++;
      }
    }
    final after = end < s.length ? s.unitAt(end) : -1;
    final member = s.peek(-1) == chDot;
    final scoped = s.peek(-1) == chColon && s.peek(-2) == chColon;
    final call = after == chOpenParen;
    final label =
        after == chColon &&
        s.peek(end - start + 1) != chColon &&
        !member &&
        !scoped &&
        (end + 1 >= s.length || isBlankUnit(s.unitAt(end + 1)));
    final TokenKind kind;
    var result = 0;
    final tag = s.lookupRange(_words, start, end);
    if (label) {
      s
        ..emit(TokenKind.key, end)
        ..emitLength(TokenKind.punctuation, 1);
      return 0;
    } else if (member) {
      kind = call ? TokenKind.function : TokenKind.plain;
    } else if (declares) {
      kind = after == chDot && s.isWord(start, end, 'self')
          ? TokenKind.keyword
          : TokenKind.function;
      if (after == chDot) {
        result = 3;
      }
    } else if (typeNext) {
      kind = TokenKind.type;
    } else if ((tag & _kwBit) != 0) {
      kind = TokenKind.keyword;
      if (s.isWord(start, end, 'def')) {
        result = 1;
      } else if (s.isWord(start, end, 'class') ||
          s.isWord(start, end, 'module')) {
        result = 2;
      }
    } else if ((tag & _constBit) != 0) {
      kind = TokenKind.constant;
    } else if ((tag & _builtinBit) != 0) {
      kind = TokenKind.function;
    } else if (call) {
      kind = TokenKind.function;
    } else if (s.startsWithCapitalAt(start, end)) {
      kind = _hasLower(s, start, end) ? TokenKind.type : TokenKind.constant;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
    return result;
  }

  static int _nameEnd(TokenScanner s, int from) {
    var end = s.scanIdentifier(from);
    if (end < s.length) {
      final u = s.unitAt(end);
      if (u == 0x3F ||
          u == 0x21 ||
          u == 0x3D &&
              !s.startsWithAt('=>', end) &&
              !s.startsWithAt('==', end) &&
              !s.startsWithAt('=~', end)) {
        end++;
      }
    }
    return end;
  }
}

/// Whether a `/` after [u] starts a regex rather than joining the operator.
bool _precedesRegex(int u) =>
    u == chBang || u == chEquals || u == chTilde || u == chAmp || u == chBar;

bool _isOperatorName(int u) => switch (u) {
  0x21 || 0x25 || 0x26 || 0x2A || 0x2B || 0x2D || 0x2F || 0x3C => true,
  0x3D || 0x3E || 0x40 || 0x5B || 0x5D || 0x5E || 0x60 || 0x7C => true,
  0x7E => true,
  _ => false,
};

bool _hasLower(TokenScanner s, int from, int to) {
  for (var i = from; i < to; i++) {
    if (isLowerUnit(s.unitAt(i))) {
      return true;
    }
  }
  return false;
}

bool _isRegexFlag(int u) =>
    u == 0x69 ||
    u == 0x6D ||
    u == 0x78 ||
    u == 0x6F ||
    u == 0x75 ||
    u == 0x6E ||
    u == 0x73 ||
    u == 0x65;

int _escapeEnd(TokenScanner s) {
  final from = s.pos + 1;
  final len = s.length;
  if (from >= len) {
    return len;
  }
  final u = s.unitAt(from);
  if (u == 0x78) {
    final end = s.scanFlags(charHex, from + 1);
    return end - from > 2 ? from + 3 : end;
  }
  if (u == 0x75) {
    if (from + 1 < len && s.unitAt(from + 1) == chOpenBrace) {
      var end = from + 2;
      while (end < len && (isHexUnit(s.unitAt(end)) || s.unitAt(end) == 0x20)) {
        end++;
      }
      return end < len && s.unitAt(end) == chCloseBrace ? end + 1 : from + 1;
    }
    final end = s.scanFlags(charHex, from + 1);
    return end - from > 4 ? from + 5 : end;
  }
  if (isOctalUnit(u)) {
    final end = s.scanFlags(charOctal, from);
    return end - from > 3 ? from + 3 : end;
  }
  return s.characterEnd(from);
}
