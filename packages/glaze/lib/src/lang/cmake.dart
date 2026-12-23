/// CMake language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// CMake: commands, defining-argument keys, quoted arguments, variables,
/// generator expressions, and zero-allocation bracket arguments/comments via
/// [TokenScanner.indexOfClosingBracket].
const cmakeLanguage = Language(
  name: 'cmake',
  extensions: ['cmake'],
  fileNames: ['cmakelists.txt'],
  editing: EditingData(
    lineComment: '#',
    blockComment: (open: '#[[', close: ']]'),
    quotes: '"',
  ),
  lexer: _CMakeLexer(),
);

const _arguments = 0; // flags: depth | _defines | _started
const _quotedArgument = 1;
const _bracketString = 2; // flags: `=` count
const _bracketComment = 3; // flags: `=` count

const int _defines = 1 << 16;
const int _started = 1 << 17;
const _depthMask = 0xFFFF;
const _maxLevel = 256;
const _reach = 1024;

final _commands = WordSet(
  const [
    'if', 'elseif', 'else', 'endif', 'foreach', 'endforeach', 'while', //
    'endwhile', 'function', 'endfunction', 'macro', 'endmacro', 'block',
    'endblock', 'return', 'break', 'continue', 'add_compile_definitions',
    'add_compile_options', 'add_custom_command', 'add_custom_target',
    'add_definitions', 'add_dependencies', 'add_executable', 'add_library',
    'add_link_options', 'add_subdirectory', 'add_test', 'aux_source_directory',
    'build_command', 'cmake_dependent_option', 'cmake_language',
    'cmake_minimum_required', 'cmake_parse_arguments', 'cmake_path',
    'cmake_policy', 'configure_file', 'define_property', 'enable_language',
    'enable_testing', 'execute_process', 'export', 'file', 'find_dependency',
    'find_file', 'find_library', 'find_package', 'find_path', 'find_program',
    'get_cmake_property', 'get_directory_property', 'get_filename_component',
    'get_property', 'get_source_file_property', 'get_target_property',
    'get_test_property', 'include', 'include_directories', 'include_guard',
    'install', 'link_directories', 'link_libraries', 'list',
    'mark_as_advanced', 'math', 'message', 'option', 'project',
    'separate_arguments', 'set', 'set_directory_properties', 'set_property',
    'set_source_files_properties', 'set_target_properties',
    'set_tests_properties', 'site_name', 'source_group', 'string',
    'target_compile_definitions', 'target_compile_features',
    'target_compile_options', 'target_include_directories',
    'target_link_directories', 'target_link_libraries', 'target_link_options',
    'target_precompile_headers', 'target_sources', 'try_compile', 'try_run',
    'unset', 'variable_watch',
  ],
  caseless: true,
);

final _definers = WordSet(
  const [
    'set', 'unset', 'option', 'cmake_dependent_option', 'project', //
    'function', 'macro', 'foreach', 'add_library', 'add_executable',
    'add_custom_target', 'find_library', 'find_path', 'find_program',
    'find_file', 'get_filename_component', 'get_target_property',
    'try_compile',
  ],
  caseless: true,
);

final _words = WordSet(const [
  'AND', 'OR', 'NOT', 'EQUAL', 'LESS', 'GREATER', 'LESS_EQUAL', //
  'GREATER_EQUAL', 'STREQUAL', 'STRLESS', 'STRGREATER', 'VERSION_LESS',
  'VERSION_GREATER', 'VERSION_EQUAL', 'VERSION_LESS_EQUAL',
  'VERSION_GREATER_EQUAL', 'MATCHES', 'DEFINED', 'EXISTS', 'IS_DIRECTORY',
  'IS_ABSOLUTE', 'IN_LIST', 'COMMAND', 'TARGET', 'POLICY', 'TEST', 'PUBLIC',
  'PRIVATE', 'INTERFACE', 'STATIC', 'SHARED', 'MODULE', 'OBJECT', 'ALIAS',
  'IMPORTED', 'GLOBAL', 'EXCLUDE_FROM_ALL', 'REQUIRED', 'QUIET', 'COMPONENTS',
  'OPTIONAL_COMPONENTS', 'CONFIG', 'NO_MODULE', 'EXACT', 'PATHS', 'HINTS',
  'NAMES', 'PATH_SUFFIXES', 'DEPENDS', 'COMMENT', 'WORKING_DIRECTORY',
  'VERBATIM', 'BYPRODUCTS', 'OUTPUT', 'PRE_BUILD', 'PRE_LINK', 'POST_BUILD',
  'APPEND', 'PROPERTIES', 'PROPERTY', 'CACHE', 'INTERNAL', 'FORCE',
  'PARENT_SCOPE', 'BOOL', 'STRING', 'FILEPATH', 'PATH', 'VERSION', 'LANGUAGES',
  'DESCRIPTION', 'HOMEPAGE_URL', 'RANGE', 'IN', 'ITEMS', 'LISTS', 'DIRECTORY',
  'FILES', 'TARGETS', 'DESTINATION', 'RUNTIME', 'LIBRARY', 'ARCHIVE',
  'PERMISSIONS', 'NAMESPACE', 'REGEX', 'REPLACE', 'GLOB', 'GLOB_RECURSE',
  'RELATIVE', 'CONFIGURE_DEPENDS', 'READ', 'WRITE', 'STATUS', 'FATAL_ERROR',
  'SEND_ERROR', 'WARNING', 'AUTHOR_WARNING', 'DEPRECATION', 'NOTICE',
  'VERBOSE', 'DEBUG', 'TRACE', 'CHECK_START', 'CHECK_PASS', 'CHECK_FAIL',
  'FATAL', 'WIN32', 'APPLE', 'UNIX', 'MSVC', 'ENV', 'REMOVE_ITEM',
  'REMOVE_DUPLICATES', 'APPEND_STRING', 'SOURCES', 'COMPILE_DEFINITIONS',
  'COMPILE_OPTIONS', 'LINK_LIBRARIES', 'INCLUDE_DIRECTORIES', 'TOUPPER',
  'TOLOWER', 'LENGTH', 'SUBSTRING', 'STRIP', 'FIND', 'JOIN', 'TRANSFORM',
  'SORT', 'GET', 'INSERT',
]);

final _constants = WordSet.split('on off true false yes no', caseless: true);

final class _CMakeLexer extends Lexer {
  const _CMakeLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil3(0x28, 0x22, 0x5B) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    final pooled = s.lexerScratch;
    final _Line line;
    if (pooled is _Line) {
      s.lexerScratch = null;
      line = pooled..reset(s);
    } else {
      line = _Line(s);
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _arguments => line.arguments(frame!),
        _quotedArgument => line.quotedRest(frame!),
        _bracketString || _bracketComment => line.bracketRest(frame!),
        _ => line.top(),
      };
    }
    s.lexerScratch = line;
    return s.states.idOf(frame);
  }
}

final class _Line {
  _Line(this.s);

  TokenScanner s;

  void reset(TokenScanner scanner) {
    s = scanner;
  }

  LexStateNode _args(int depth, bool defines, bool started) => s.states.node(
    _arguments,
    flags:
        (depth > _depthMask ? _depthMask : depth) |
        (defines ? _defines : 0) |
        (started ? _started : 0),
  );

  int _bracketLevel(int at) {
    if (at >= s.length || s.unitAt(at) != chOpenBracket) {
      return -1;
    }
    final j = s.scanRunOf(chEquals, at + 1);
    return j < s.length &&
            s.unitAt(j) == chOpenBracket &&
            j - at - 1 <= _maxLevel
        ? j - at - 1
        : -1;
  }

  int _bracketClose(int from, int level) {
    final found = s.indexOfClosingBracket(from, level);
    return found < 0 ? -1 : found + level + 2;
  }

  LexStateNode? top() {
    final c = s.current;
    if (c == chHash) {
      final open = _comment();
      return open < 0 ? null : s.states.node(_bracketComment, flags: open);
    }
    if (isIdentStartUnit(c)) {
      return _command();
    }
    s.emitLength(TokenKind.plain, 1);
    return null;
  }

  int _comment() {
    final level = _bracketLevel(s.pos + 1);
    if (level < 0) {
      s.emitRest(TokenKind.comment);
      return -1;
    }
    final close = _bracketClose(s.pos + level + 3, level);
    s.emit(TokenKind.comment, close < 0 ? s.length : close);
    return close < 0 ? level : -1;
  }

  LexStateNode? _command() {
    final start = s.pos;
    final nameEnd = s.scanIdentifier();
    final j = s.skipBlanks(nameEnd);
    if (j >= s.length || s.unitAt(j) != chOpenParen) {
      s.emit(TokenKind.plain, nameEnd);
      return null;
    }
    if (s.hasWord(_commands, start, nameEnd)) {
      s.emit(TokenKind.keyword, nameEnd);
    }
    s.emit(TokenKind.plain, j + 1);
    return _args(1, s.hasWord(_definers, start, nameEnd), false);
  }

  LexStateNode? arguments(LexStateNode frame) {
    var depth = frame.flags & _depthMask;
    final defines = frame.flags & _defines != 0;
    var started = frame.flags & _started != 0;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chHash) {
        final open = _comment();
        if (open >= 0) {
          return s.states.node(
            _bracketComment,
            flags: open,
            parent: _args(depth, defines, started),
          );
        }
      } else if (c == chOpenParen) {
        depth++;
        s.emitLength(TokenKind.plain, 1);
      } else if (c == chCloseParen) {
        s.emitLength(TokenKind.plain, 1);
        if (--depth == 0) {
          return null;
        }
      } else if (c == chDoubleQuote) {
        started = true;
        if (!_quoted(continuing: false)) {
          return s.states.node(
            _quotedArgument,
            parent: _args(depth, defines, started),
          );
        }
      } else if (_bracketLevel(s.pos) >= 0) {
        final level = _bracketLevel(s.pos);
        started = true;
        final close = _bracketClose(s.pos + level + 2, level);
        s.emit(TokenKind.string, close < 0 ? s.length : close);
        if (close < 0) {
          return s.states.node(
            _bracketString,
            flags: level,
            parent: _args(depth, defines, started),
          );
        }
      } else {
        _unquoted(defines && !started);
        started = true;
      }
    }
    return _args(depth, defines, started);
  }

  LexStateNode? quotedRest(LexStateNode frame) =>
      _quoted(continuing: true) ? frame.parent : frame;

  LexStateNode? bracketRest(LexStateNode frame) {
    final close = _bracketClose(s.pos, frame.flags);
    s.emit(
      frame.mode == _bracketComment ? TokenKind.comment : TokenKind.string,
      close < 0 ? s.length : close,
    );
    return close < 0 ? frame : frame.parent;
  }

  bool _quoted({required bool continuing}) {
    final len = s.length;
    var j = continuing ? s.pos : s.pos + 1;
    while (j < len) {
      final c = s.unitAt(j);
      if (c == chDoubleQuote) {
        s.emit(TokenKind.string, j + 1);
        return true;
      }
      if (c == chBackslash) {
        s.emit(TokenKind.string, j);
        j = s.characterEnd(j + 1);
        s.emit(TokenKind.escape, j);
        continue;
      }
      final stop = c == chDollar || c == chAt
          ? _referenceEnd(j, quoted: true)
          : j + 1;
      if (stop > j + 1) {
        s
          ..emit(TokenKind.string, j)
          ..emit(TokenKind.variable, stop);
      }
      j = stop;
    }
    s.emit(TokenKind.string, len);
    return false;
  }

  void _unquoted(bool defines) {
    final len = s.length;
    final start = s.pos;
    var references = false;
    var j = start;
    while (j < len) {
      final c = s.unitAt(j);
      if (isBlankUnit(c) ||
          c == chOpenParen ||
          c == chCloseParen ||
          c == chHash ||
          c == chDoubleQuote) {
        break;
      }
      if (c == chBackslash) {
        j = s.characterEnd(j + 1);
        continue;
      }
      final stop = c == chDollar || c == chAt
          ? _referenceEnd(j, quoted: false)
          : j + 1;
      if (stop > j + 1) {
        s.put(TokenKind.variable, j, stop);
        references = true;
      }
      j = stop;
    }
    if (j == start) {
      s.emitLength(TokenKind.plain, 1);
      return;
    }
    if (!references) {
      s.put(_wordKind(start, j, defines), start, j);
    }
    s.emit(TokenKind.plain, j);
  }

  TokenKind _wordKind(int from, int to, bool defines) {
    if (defines) {
      return TokenKind.key;
    }
    if (s.hasWord(_words, from, to)) {
      return TokenKind.keyword;
    }
    if (to - from <= 5 && s.hasWord(_constants, from, to)) {
      return TokenKind.constant;
    }
    var digits = false;
    for (var j = from; j < to; j++) {
      final c = s.unitAt(j);
      if (isDigitUnit(c)) {
        digits = true;
      } else if (c != chDot) {
        return TokenKind.plain;
      }
    }
    return digits ? TokenKind.number : TokenKind.plain;
  }

  /// End of the reference at [at], or `at + 1` when there is none. The quote
  /// that ends a quoted argument ends its references too.
  int _referenceEnd(int at, {required bool quoted}) {
    final len = s.length;
    final limit = at + _reach < len ? at + _reach : len;
    final next = at + 1 < len ? s.unitAt(at + 1) : -1;
    if (s.unitAt(at) == chAt) {
      if (!isIdentStartUnit(next)) {
        return at + 1;
      }
      final j = s.scanIdentifier(at + 2);
      return j < len && s.unitAt(j) == chAt ? j + 1 : at + 1;
    }
    if (next == chLess) {
      var depth = 1;
      var j = at + 2;
      while (j < limit && depth > 0) {
        final c = s.unitAt(j);
        if (quoted && c == chDoubleQuote) {
          return at + 1;
        }
        if (quoted && c == chBackslash) {
          j++;
        } else if (c == chDollar &&
            j + 1 < limit &&
            s.unitAt(j + 1) == chLess) {
          depth++;
          j++;
        } else if (c == chGreater) {
          depth--;
        }
        j++;
      }
      return j < len ? j : len;
    }
    var open = at + 1;
    while (open < limit && isUpperUnit(s.unitAt(open))) {
      open++;
    }
    if (open >= limit || s.unitAt(open) != chOpenBrace) {
      return at + 1;
    }
    var depth = 1;
    var j = open + 1;
    while (j < limit && depth > 0) {
      final c = s.unitAt(j);
      if (quoted && c == chDoubleQuote) {
        return at + 1;
      }
      if (c == chOpenBrace) {
        depth++;
      } else if (c == chCloseBrace) {
        depth--;
      }
      j++;
    }
    return j;
  }
}
