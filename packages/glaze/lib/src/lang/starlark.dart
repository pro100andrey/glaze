/// Starlark / Bazel build language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Starlark and Bazel (`*.bzl`, `*.star`, `*.bazel`, `BUILD.bazel`,
/// `WORKSPACE.bazel`, `MODULE.bazel`, `Tiltfile`, `BUCK`): `#` comments,
/// single/double/triple/raw strings, Starlark keywords, Bazel built-ins, and
/// keyword arguments.
const starlarkLanguage = Language(
  name: 'starlark',
  aliases: ['bazel', 'bzl'],
  extensions: ['bzl', 'star', 'bazel'],
  fileNames: [
    'build.bazel',
    'workspace.bazel',
    'module.bazel',
    'tiltfile',
    'buck',
  ],
  editing: EditingData.hashStyle,
  lexer: _StarlarkLexer(),
);

const _string = 1; // flags: _double | _triple | _raw
const _double = 1;
const _triple = 2;
const _raw = 4;

const _kwBit = 1;
const _constBit = 2;
const _builtinBit = 4;

final _words = WordTable.combine([
  (
    'and break continue def elif else for if in lambda load not or pass return'
        .split(' '),
    _kwBit,
  ),
  (const ['True', 'False', 'None'], _constBit),
  (
    'bazel_dep module use_extension use_repo archive_override git_override '
            'local_path_override package exports_files glob select licenses '
            'visibility struct provider rule aspect repository_rule depset '
            'fail getattr hasattr print range dict list tuple int str bool '
            'len enumerate zip sorted reversed all any'
        .split(' '),
    _builtinBit,
  ),
]);

final class _StarlarkLexer extends Lexer {
  const _StarlarkLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil2(chDoubleQuote, chQuote) >= s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    if (frame != null && s.atEnd && (frame.flags & _triple) == 0) {
      // An empty line ends a string continued by a backslash.
      frame = null;
    }
    while (!s.atEnd) {
      if (frame != null) {
        frame = _stringBody(s, frame);
        continue;
      }
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chHash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chDoubleQuote || c == chQuote) {
        frame = _openString(s, c, raw: false);
      } else if ((c == 0x72 || c == 0x52 || c == 0x62 || c == 0x42) &&
          (s.peek(1) == chDoubleQuote || s.peek(1) == chQuote)) {
        final raw = (c | 0x20) == 0x72;
        s.emitLength(TokenKind.string, 1);
        frame = _openString(s, s.current, raw: raw);
      } else if (_isRawBytesPrefix(c, s.peek(1)) &&
          (s.peek(2) == chDoubleQuote || s.peek(2) == chQuote)) {
        s.emitLength(TokenKind.string, 2);
        frame = _openString(s, s.current, raw: true);
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        final tag = s.lookupLastWord(_words, start, end);
        final after = s.skipBlanks(end);
        if ((tag & _kwBit) != 0) {
          s.emit(TokenKind.keyword, end);
        } else if ((tag & _constBit) != 0) {
          s.emit(TokenKind.constant, end);
        } else if ((tag & _builtinBit) != 0 && s.unitAt(after) == chOpenParen) {
          s.emit(TokenKind.function, end);
        } else if (s.unitAt(after) == chEquals &&
            s.unitAt(after + 1) != chEquals) {
          s.emit(TokenKind.key, end);
        } else if (s.unitAt(after) == chOpenParen) {
          s.emit(TokenKind.function, end);
        } else {
          s.emit(TokenKind.plain, end);
        }
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == chOpenBrace ||
          c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emit(TokenKind.plain, s.characterEnd(s.pos));
      }
    }
    return s.states.idOf(frame);
  }

  /// Whether the two units are `rb` or `br` in any case.
  static bool _isRawBytesPrefix(int first, int second) {
    final a = first | 0x20;
    final b = second | 0x20;
    return a == 0x72 && b == 0x62 || a == 0x62 && b == 0x72;
  }

  static LexStateNode? _openString(
    TokenScanner s,
    int quote, {
    required bool raw,
  }) {
    final triple = s.peek(1) == quote && s.peek(2) == quote;
    s.emitLength(TokenKind.string, triple ? 3 : 1);
    final flags =
        (quote == chDoubleQuote ? _double : 0) |
        (triple ? _triple : 0) |
        (raw ? _raw : 0);
    return _stringBody(s, s.states.node(_string, flags: flags));
  }

  static LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final flags = frame.flags;
    final quote = (flags & _double) != 0 ? chDoubleQuote : chQuote;
    final triple = (flags & _triple) != 0;
    final raw = (flags & _raw) != 0;
    final len = s.length;
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(quote, chBackslash));
      if (s.atEnd) {
        return triple ? frame : null;
      }
      if (s.current == chBackslash) {
        // In a raw string the backslash is text, and still keeps a quote after
        // it from closing the string.
        final next = s.pos + 1;
        s.emit(
          raw ? TokenKind.string : TokenKind.escape,
          next < len ? s.characterEnd(next) : len,
        );
        if (next >= len) {
          // The string goes on below.
          return frame;
        }
      } else if (triple) {
        if (s.peek(1) == quote && s.peek(2) == quote) {
          s.emitLength(TokenKind.string, 3);
          return null;
        }
        s.emitLength(TokenKind.string, 1);
      } else {
        s.emitLength(TokenKind.string, 1);
        return null;
      }
    }
    return triple ? frame : null;
  }
}
