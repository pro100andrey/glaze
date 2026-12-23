/// Meson build language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Meson build definitions (`meson.build`, `meson_options.txt`,
/// `meson.options`): `#` comments, single and triple-quoted strings (including
/// `f'...'` / `f'''...'''` with `@var@` placeholders), `kwarg:` keys, keywords,
/// booleans, built-in functions, and numbers.
const mesonLanguage = Language(
  name: 'meson',
  fileNames: ['meson.build', 'meson_options.txt', 'meson.options'],
  editing: EditingData(
    lineComment: '#',
    quotes: "'",
  ),
  lexer: _MesonLexer(),
);

const _triple = 1; // flags: 1 when format string (f''')

const _kwBit = 1;
const _constBit = 2;
const _builtinBit = 4;

final _words = WordTable.combine([
  (
    'if elif else endif foreach endforeach break continue and or not in'.split(
      ' ',
    ),
    _kwBit,
  ),
  (const ['true', 'false'], _constBit),
  (
    'add_global_arguments add_global_link_arguments add_languages '
            'add_project_arguments add_project_dependencies '
            'add_project_link_arguments add_test_setup alias_target assert '
            'benchmark both_libraries build_machine build_target '
            'configuration_data configure_file custom_target '
            'declare_dependency dependency disabler environment error '
            'executable files find_library find_program generator '
            'get_option get_variable host_machine import include_directories '
            'install_data install_headers install_man install_subdir '
            'is_disabler is_variable jar join_paths library meson message '
            'option project range run_command run_target set_variable '
            'shared_library shared_module static_library subdir '
            'subdir_done subproject summary target_machine test warning'
        .split(' '),
    _builtinBit,
  ),
]);

final class _MesonLexer extends Lexer {
  const _MesonLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && !s.isBalancedGuest && s.indexOf("'''") < 0) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    while (!s.atEnd) {
      final current = frame;
      if (current != null && current.mode == _triple) {
        frame = _tripleBody(s, current, format: current.flags == 1);
      } else {
        frame = _code(s);
      }
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _code(TokenScanner s) {
    final len = s.length;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chHash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chQuote || ((c == _lowerF) && s.peek(1) == chQuote)) {
        final format = c == _lowerF;
        final qPos = format ? s.pos + 1 : s.pos;
        if (s.unitAt(qPos + 1) == chQuote && s.unitAt(qPos + 2) == chQuote) {
          s.emitLength(TokenKind.string, format ? 4 : 3);
          final next = _tripleBody(s, null, format: format);
          if (next != null) {
            return next;
          }
        } else {
          s.emitLength(TokenKind.string, format ? 2 : 1);
          _singleString(s, format: format);
        }
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanWord();
        if (end < len &&
            s.unitAt(end) == chColon &&
            s.unitAt(end + 1) != chColon) {
          s.emit(TokenKind.key, end);
        } else {
          final tag = s.lookupLastWord(_words, start, end);
          final TokenKind kind;
          if ((tag & _kwBit) != 0) {
            kind = TokenKind.keyword;
          } else if ((tag & _constBit) != 0) {
            kind = TokenKind.constant;
          } else if ((tag & _builtinBit) != 0) {
            kind = TokenKind.function;
          } else {
            kind = TokenKind.plain;
          }
          s.emit(kind, end);
        }
      } else if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0 ||
          c == chOpenBrace ||
          c == chCloseBrace) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return null;
  }

  LexStateNode? _tripleBody(
    TokenScanner s,
    LexStateNode? frame, {
    required bool format,
  }) {
    final len = s.length;
    while (!s.atEnd) {
      final stop = format
          ? s.scanUntil3(chQuote, chBackslash, chAt)
          : s.scanUntil2(chQuote, chBackslash);
      s.emit(TokenKind.string, stop);
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == chQuote && s.peek(1) == chQuote && s.peek(2) == chQuote) {
        s.emitLength(TokenKind.string, 3);
        return frame?.parent;
      }
      if (c == chBackslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else if (format && c == chAt && _emitPlaceholder(s)) {
        // Placeholder emitted.
      } else {
        s.emitLength(TokenKind.string, 1);
      }
    }
    return frame ?? s.states.node(_triple, flags: format ? 1 : 0);
  }

  static void _singleString(TokenScanner s, {required bool format}) {
    final len = s.length;
    while (!s.atEnd) {
      final stop = format
          ? s.scanUntil3(chQuote, chBackslash, chAt)
          : s.scanUntil2(chQuote, chBackslash);
      s.emit(TokenKind.string, stop);
      if (s.atEnd) {
        return;
      }
      final c = s.current;
      if (c == chQuote) {
        s.emitLength(TokenKind.string, 1);
        return;
      }
      if (c == chBackslash) {
        final next = s.pos + 1;
        s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
      } else if (format && c == chAt && _emitPlaceholder(s)) {
        // Placeholder emitted.
      } else {
        s.emitLength(TokenKind.string, 1);
      }
    }
  }

  static bool _emitPlaceholder(TokenScanner s) {
    final close = s.indexOfChar(chAt, s.pos + 1);
    if (close <= s.pos + 1) {
      return false;
    }
    for (var i = s.pos + 1; i < close; i++) {
      final u = s.unitAt(i);
      if (!isIdentPartUnit(u) && u != 0x2E) {
        return false;
      }
    }
    s.emit(TokenKind.interpolation, close + 1);
    return true;
  }
}

const _lowerF = 0x66;
