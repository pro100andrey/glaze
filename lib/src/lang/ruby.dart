/// Ruby language definition and lexer.
library;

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

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);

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
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame!),
        _interpolation => _interpolate(s, frame!),
        _heredoc => _heredocBody(s, frame!),
        _ => _code(s, frame),
      };
    }
    final opened = s.scratch;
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
            u == _backslash ||
            u == open ||
            (interpolates && u == _hash)) {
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
      } else if (c == _backslash) {
        final next = s.peek(1);
        if (single && next != _backslash && next != close && next != open) {
          s.emitLength(kind, 1);
        } else {
          s.emit(TokenKind.escape, _escapeEnd(s));
        }
      } else if (s.peek(1) == _openBrace) {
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
      } else if (c == _hash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _doubleQuote || c == _backtick) {
        s.emitLength(TokenKind.string, 1);
        return _open(s, frame, c == _doubleQuote ? '"' : '`', _interpolates);
      } else if (c == _quote) {
        s.emitLength(TokenKind.string, 1);
        return _open(s, frame, "'", _singleQuoted);
      } else if (c == _slash && _valueExpected(s)) {
        s.emitLength(TokenKind.regex, 1);
        return _open(s, frame, '/', _interpolates | _regex);
      } else if (c == _percent) {
        final literal = _percentLiteral(s);
        if (literal != null) {
          return _percentOpen(s, frame, literal);
        }
        s.emitLength(TokenKind.operator, 1);
      } else if (c == _less && next == _less && _heredocStart(s)) {
        // Heredoc start emitted and queued.
      } else if (c == _colon && next == _doubleQuote) {
        s.emitLength(TokenKind.constant, 2);
        return _open(s, frame, '"', _interpolates);
      } else if (c == _colon && next == _colon) {
        s.emitLength(TokenKind.punctuation, 2);
        if (isIdentStartUnit(s.current)) {
          final end = s.scanIdentifier();
          s.emit(
            s.startsWithAt('(', end) ? TokenKind.function : TokenKind.type,
            end,
          );
        }
      } else if (c == _colon && isIdentStartUnit(next)) {
        s.emit(TokenKind.constant, _nameEnd(s, s.pos + 1));
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c == _at || c == _dollar && next != -1) {
        var from = s.pos + 1;
        if (c == _at && next == _at) {
          from++;
        }
        final end = from < s.length && isIdentStartUnit(s.unitAt(from))
            ? s.scanIdentifier(from)
            : from + (c == _dollar ? 1 : 0);
        s.emit(TokenKind.variable, end);
      } else if (isIdentStartUnit(c)) {
        final r = _name(s, declares, isType);
        declaring = r == 1 || r == 3;
        typeNext = r == 2;
      } else if (c == _openBrace || c == _closeBrace) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        var end = s.pos + 1;
        final limit = s.pos + 3 < s.length ? s.pos + 3 : s.length;
        while (end < limit) {
          final next = s.unitAt(end);
          if (next < 0 || next >= 128 || (asciiFlags[next] & charCOp) == 0) {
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
        (s.unitAt(i) == _quote ||
            s.unitAt(i) == _doubleQuote ||
            s.unitAt(i) == _backtick)) {
      quote = s.unitAt(i);
      i++;
    }
    if (i >= len || !isIdentStartUnit(s.unitAt(i))) {
      return false;
    }
    if (quote == 0 && !marked) {
      if (!isUpperUnit(s.unitAt(i)) || !_valueExpected(s)) {
        return false;
      }
    }
    final from = i;
    i = s.scanIdentifier(i);
    final label = s.substring(from, i);
    if (quote != 0) {
      if (i >= len || s.unitAt(i) != quote) {
        return false;
      }
      i++;
      if (quote == _quote) {
        flags |= _raw;
      }
    }
    s.emit(TokenKind.string, i);
    final kept = s.scratch;
    final opened = kept is _Heredocs ? kept : _Heredocs();
    if (kept == null) {
      s.scratch = opened;
    }
    opened.labels.add((label, flags));
    return true;
  }

  bool _valueExpected(TokenScanner s) {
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
    if (isIdentPartUnit(u) || u == 0x3F || u == 0x21) {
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
      return blank && after != -1 && !isBlankUnit(after) && after != 0x3D;
    }
    return u != 0x29 &&
        u != 0x5D &&
        u != 0x7D &&
        u != _quote &&
        u != _doubleQuote;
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
    final member = s.peek(-1) == _dot;
    final scoped = s.peek(-1) == _colon && s.peek(-2) == _colon;
    final call = after == _openParen;
    final label =
        after == _colon &&
        s.peek(end - start + 1) != _colon &&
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
      kind = after == _dot && s.isWord(start, end, 'self')
          ? TokenKind.keyword
          : TokenKind.function;
      if (after == _dot) {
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
    if (from + 1 < len && s.unitAt(from + 1) == _openBrace) {
      var end = from + 2;
      while (end < len && (isHexUnit(s.unitAt(end)) || s.unitAt(end) == 0x20)) {
        end++;
      }
      return end < len && s.unitAt(end) == _closeBrace ? end + 1 : from + 1;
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

const _hash = 0x23;
const _slash = 0x2F;
const _percent = 0x25;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backtick = 0x60;
const _backslash = 0x5C;
const _dollar = 0x24;
const _at = 0x40;
const _dot = 0x2E;
const _colon = 0x3A;
const _less = 0x3C;
const _openParen = 0x28;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
