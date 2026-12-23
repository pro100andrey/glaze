/// Clojure, ClojureScript, and EDN language definition and lexer.
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Clojure (`.clj`, `.cljs`, `.cljc`, `.edn`, `.bb`): special forms and core
/// macros, the head of a list as a function, `:keyword`, strings and
/// `#"..."` patterns, `\a` characters, reader marks, and `#_` discarded forms.
///
/// `#_` greys the form after it, over several lines if it is a collection or
/// a string. Each further `#_` before that form greys one more, up to
/// $_maxForms, so `#_#_ :b 2` greys both.
const clojureLanguage = Language(
  name: 'clojure',
  aliases: ['clj', 'cljs', 'cljc', 'edn'],
  extensions: ['clj', 'cljs', 'cljc', 'edn', 'bb'],
  interpreters: ['bb', 'clojure', 'clj'],
  editing: EditingData(lineComment: ';', quotes: '"'),
  lexer: _ClojureLexer(),
);

const _string = 0; // flags: _regex
const _discard = 1; // flags: (forms - 1) << 8 | depth << 1 | inside a string

const _regex = 1;
const _maxForms = 8;

/// The units that can change the state of a line of code.
final Uint8List _skipStop = () {
  final table = Uint8List(128);
  for (final unit in const [chDoubleQuote, chSemicolon, chBackslash, chHash]) {
    table[unit] = 1;
  }
  return table;
}();

const _special = 1;
const _definesFunction = 2;
const _definesType = 4;

final _words = WordTable.combine([
  (
    'and as-> assert binding case catch comment cond cond-> cond->> condp '
            'declare def defn defn- defmacro defmethod defmulti defonce '
            'defprotocol defrecord defstruct deftype definterface deftest '
            'delay do doseq dotimes doto extend-protocol extend-type finally '
            'fn for future if if-let if-not if-some import in-ns lazy-seq let '
            'letfn locking loop monitor-enter monitor-exit new ns or proxy '
            'quote recur refer reify require set! some-> some->> testing throw '
            'try use var when when-first when-let when-not when-some while '
            'with-open with-redefs -> ->>'
        .split(' '),
    _special,
  ),
  (
    const ['defn', 'defn-', 'defmacro', 'defmethod', 'defmulti', 'deftest'],
    _definesFunction,
  ),
  (
    const ['defprotocol', 'defrecord', 'deftype', 'definterface'],
    _definesType,
  ),
]);

final _constants = WordSet.split('nil true false');

final class _ClojureLexer extends Lexer {
  const _ClojureLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => _lex(s, state, false);

  @override
  StateId skipLine(TokenScanner s, StateId state) => _lex(s, state, true);

  StateId _lex(TokenScanner s, StateId state, bool skip) {
    var frame = s.states[state];
    if (frame == null &&
        s.isFirstLine &&
        s.pos == 0 &&
        s.current == chHash &&
        s.peek(1) == chBang) {
      s.emitRest(TokenKind.comment);
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _string => _stringBody(s, frame!),
        _discard => _discarded(s, frame!),
        _ => _code(s, skip),
      };
    }
    return s.states.idOf(frame);
  }

  LexStateNode? _stringBody(TokenScanner s, LexStateNode frame) {
    final kind = frame.flags == _regex ? TokenKind.regex : TokenKind.string;
    final len = s.length;
    while (!s.atEnd) {
      s.emit(kind, s.scanUntil2(chDoubleQuote, chBackslash));
      if (s.atEnd) {
        break;
      }
      if (s.current == chDoubleQuote) {
        s.emitLength(kind, 1);
        return frame.parent;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
    return frame;
  }

  /// Greys the forms after `#_`. A depth of 0 means the next one has not
  /// started.
  LexStateNode? _discarded(TokenScanner s, LexStateNode frame) {
    var forms = (frame.flags >> 8) + 1;
    var depth = (frame.flags >> 1) & 0x7F;
    var inString = frame.flags & 1 != 0;
    final len = s.length;
    var i = s.pos;
    while (i < len && forms > 0) {
      final c = s.unitAt(i);
      if (inString) {
        if (c == chBackslash) {
          i += 2;
          continue;
        }
        i++;
        if (c == chDoubleQuote) {
          inString = false;
          if (depth == 0) {
            forms--;
          }
        }
      } else if (c == chDoubleQuote) {
        inString = true;
        i++;
      } else if (c == chSemicolon) {
        break;
      } else if (c == chOpenParen || c == chOpenBracket || c == chOpenBrace) {
        depth++;
        i++;
      } else if (c == chCloseParen ||
          c == chCloseBracket ||
          c == chCloseBrace) {
        // A closer with no form before it belongs to the list around.
        if (depth == 0) {
          forms = 0;
        } else {
          i++;
          if (--depth == 0) {
            forms--;
          }
        }
      } else if (c == chBackslash) {
        i = _charEnd(s, i);
        if (depth == 0) {
          forms--;
        }
      } else if (c == chHash && s.unitAt(i + 1) == chUnderscore) {
        if (depth == 0 && forms < _maxForms) {
          forms++;
        }
        i += 2;
      } else if (c == chHash) {
        // `#{`, `#(`, `#"` go on after the mark, and `#?(` after its `?`.
        i += s.unitAt(i + 1) == chQuestion ? 2 : 1;
      } else if (depth > 0 || _isPrefix(c) || _isSpace(c)) {
        i++;
      } else {
        i = _symbolEnd(s, i);
        forms--;
      }
    }
    if (forms == 0) {
      s.emit(TokenKind.comment, i);
      return frame.parent;
    }
    s.emitRest(TokenKind.comment);
    final clamped = depth > StateTable.maxDepth ? StateTable.maxDepth : depth;
    return frame.withFlags(
      (forms - 1) << 8 | clamped << 1 | (inString ? 1 : 0),
    );
  }

  LexStateNode? _code(TokenScanner s, bool skip) {
    final len = s.length;
    var defines = 0;
    // Inside `^meta` before a defined name, and how deep in its brackets.
    var meta = false;
    var metaDepth = 0;
    while (!s.atEnd) {
      if (skip) {
        s.advance(s.scanOutsideTable(_skipStop) - s.pos);
        if (s.atEnd) {
          break;
        }
      }
      final c = s.current;
      if (_isSpace(c)) {
        s.emit(TokenKind.plain, s.skipBlanks(s.pos + 1));
      } else if (c == chSemicolon) {
        s.emitRest(TokenKind.comment);
      } else if (c == chDoubleQuote) {
        s.emitLength(TokenKind.string, 1);
        final next = _stringBody(s, s.states.node(_string));
        if (next != null) {
          return next;
        }
        meta = metaDepth > 0;
      } else if (c == chBackslash) {
        s.emit(TokenKind.string, _charEnd(s, s.pos));
      } else if (c == chHash) {
        final next = s.peek(1);
        if (next == chUnderscore) {
          s.emitLength(TokenKind.comment, 2);
          return s.states.node(_discard);
        }
        if (next == chDoubleQuote) {
          s.emitLength(TokenKind.regex, 2);
          final open = _stringBody(s, s.states.node(_string, flags: _regex));
          if (open != null) {
            return open;
          }
        } else if (skip) {
          s.advance();
        } else if (next == chQuote || next == chQuestion) {
          s.emitLength(TokenKind.operator, 2);
        } else if (next == chHash &&
            s.peek(2) != chUnderscore &&
            s.peek(2) != chDoubleQuote) {
          s.emit(TokenKind.constant, _symbolEnd(s, s.pos + 2));
        } else if (isAlphaUnit(next) || next == chColon) {
          s.emit(TokenKind.annotation, _symbolEnd(s, s.pos + 1));
        } else {
          s.emitLength(TokenKind.punctuation, 1);
        }
      } else if (c == chOpenParen ||
          c == chCloseParen ||
          c == chOpenBracket ||
          c == chCloseBracket ||
          c == chOpenBrace ||
          c == chCloseBrace) {
        if (meta) {
          metaDepth +=
              c == chOpenParen || c == chOpenBracket || c == chOpenBrace
              ? 1
              : -1;
          meta = metaDepth > 0;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (_isPrefix(c)) {
        meta = meta || c == chCaret && defines != 0;
        s.emitLength(TokenKind.operator, 1);
      } else if (isDigitUnit(c) ||
          (c == chPlus || c == chMinus) && isDigitUnit(s.peek(1))) {
        s.emit(TokenKind.number, _symbolEnd(s, s.pos + 1));
      } else if (c == chColon) {
        s.emit(TokenKind.constant, _symbolEnd(s, s.pos + 1));
        if (!meta) {
          defines = 0;
        }
        meta = metaDepth > 0;
      } else if (meta) {
        _symbol(s, len, 0);
        meta = metaDepth > 0;
      } else {
        defines = _symbol(s, len, defines);
      }
    }
    return null;
  }

  /// Emits the symbol at the cursor and returns what it defines, so that the
  /// next symbol is coloured as its name.
  static int _symbol(TokenScanner s, int len, int defines) {
    final start = s.pos;
    final end = _symbolEnd(s, start + 1);
    var before = start - 1;
    while (before >= 0 && _isSpace(s.unitAt(before))) {
      before--;
    }
    final head = s.unitAt(before) == chOpenParen;
    final first = s.current;
    if (first == chPercent) {
      s.emit(TokenKind.variable, end);
      return 0;
    }
    var slash = start;
    while (slash < end && s.unitAt(slash) != chSlash) {
      slash++;
    }
    if (slash > start && slash < end - 1) {
      s
        ..emit(
          isUpperUnit(first) ? TokenKind.type : TokenKind.namespace,
          slash,
        )
        ..emitLength(TokenKind.operator, 1)
        ..emit(head ? TokenKind.function : TokenKind.plain, end);
      return 0;
    }
    final tag = head ? s.lookupRange(_words, start, end) : 0;
    final TokenKind kind;
    if (defines != 0) {
      kind = defines == _definesType ? TokenKind.type : TokenKind.function;
    } else if (tag != 0) {
      kind = TokenKind.keyword;
    } else if (s.hasWord(_constants, start, end)) {
      kind = TokenKind.constant;
    } else if (isUpperUnit(first)) {
      kind = TokenKind.type;
    } else if (head) {
      kind = TokenKind.function;
    } else if (end == start + 1 && first == chAmp) {
      kind = TokenKind.operator;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
    return tag & (_definesFunction | _definesType);
  }
}

bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == chComma;

/// Reader marks that stand before a form.
bool _isPrefix(int c) =>
    c == chQuote ||
    c == chBacktick ||
    c == chTilde ||
    c == chAt ||
    c == chCaret;

bool _isSymbolUnit(int c) => switch (c) {
  -1 || 0x20 || 0x09 || 0x2C || 0x28 || 0x29 || 0x5B || 0x5D => false,
  0x7B || 0x7D || 0x22 || 0x3B || 0x60 || 0x7E || 0x40 || 0x5E => false,
  0x5C => false,
  _ => true,
};

/// End of the symbol at [from]. `#_` and `#"` are not part of it.
int _symbolEnd(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final c = s.unitAt(i);
    if (!_isSymbolUnit(c)) {
      break;
    }
    if (c == chHash) {
      final next = s.unitAt(i + 1);
      if (next == chUnderscore || next == chDoubleQuote) {
        break;
      }
    }
    i++;
  }
  return i;
}

/// End of the character literal whose `\` is at [at].
int _charEnd(TokenScanner s, int at) =>
    at + 1 < s.length ? _symbolEnd(s, s.characterEnd(at + 1)) : s.length;
