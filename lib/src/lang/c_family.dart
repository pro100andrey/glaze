/// Shared lexer base for the C family: C, C++, C#, Java, Kotlin, Groovy, and
/// Swift.
library;

import 'dart:typed_data';

import '../kernel/char_table.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Word-role bitmask for keyword tokens in a [WordTable].
const wordKeyword = 1;

/// Word-role bitmask for contextual/soft keywords.
const wordSoftKeyword = 2;

/// Word-role bitmask for built-in types.
const wordType = 4;

/// Word-role bitmask for literal constants (`true`, `false`, `null`).
const wordConstant = 8;

/// Word-role bitmask for words introducing a type name (`class`, `struct`).
const wordIntroducer = 16;

/// Word-role bitmask for string literal prefixes (`L`, `u`, `U`, `u8`).
const wordStringPrefix = 32;

/// Word-role bitmask for C++ raw string prefixes (`R`, `LR`, `uR`, `UR`,
/// `u8R`).
const wordRawPrefix = 64;

/// How string literals interpolate embedded expressions.
enum Interpolation {
  /// No string interpolation.
  none,

  /// `$name` and `${code}` in double-quoted strings (Kotlin, Groovy).
  dollar,

  /// `{code}` in `$`-prefixed strings (C#).
  brace,

  /// `\(code)` in any string (Swift).
  paren,
}

// Frame modes stored in LexStateNode.mode.
const _comment = 0; // flags: (depth << 1) | doc
const _string = 1; // flags: bits below
const _interpolation = 2; // embedded guest; flags: open bracket balance
const _rawString = 3; // C++ R"delim(...): text holds `)delim"`
const _lineComment = 4; // backslash-continued `//`; flags: doc bit

const _double = 1;
const _triple = 2;
const _verbatim = 4;
const _noEscape = 8;
const _interpolates = 16;
const _hashesShift = 8;
const _dollarsShift = 12;

const _braces = BalancedEmbedExit(openChar: _openBrace, closeChar: _closeBrace);
const _parens = BalancedEmbedExit(openChar: _openParen, closeChar: _closeParen);

final Uint8List _cFamilySkipStop = _buildCFamilySkipStop();

Uint8List _buildCFamilySkipStop() {
  final table = Uint8List(128);
  for (final c in const [
    _quote,
    _doubleQuote,
    _slash,
    _hash,
    _at,
    _dollar,
    _openBrace,
    _closeBrace,
    _openParen,
    _closeParen,
  ]) {
    table[c] = 1;
  }
  for (var c = 0; c < 128; c++) {
    if ((asciiFlags[c] & charIdentPart) != 0) {
      table[c] = 1;
    }
  }
  return table;
}

/// Stateless base lexer parameterized by C-family syntax features and a single
/// combined [WordTable] per language.
abstract base class CFamilyLexer extends Lexer {
  /// Creates a C-family lexer with the specified language flags.
  const CFamilyLexer({
    this.nestedComments = false,
    this.interpolation = Interpolation.none,
    this.tripleQuotes = false,
    this.rawTriples = false,
    this.singleQuoteIsString = false,
    this.charLiterals = true,
    this.csharpStrings = false,
    this.hashStrings = false,
    this.annotations = false,
    this.preprocessor = false,
    this.hashMacros = false,
    this.includes = false,
    this.shebang = false,
    this.cppRawStrings = false,
    this.lineContinuation = false,
    this.cppAttributes = false,
    this.scopes = false,
    this.dottedTemplates = false,
    this.objcLiterals = false,
  });

  /// Whether `/* ... */` block comments nest.
  final bool nestedComments;

  /// String interpolation style.
  final Interpolation interpolation;

  /// Whether `"""` (and `'''` if [singleQuoteIsString]) open multiline strings.
  final bool tripleQuotes;

  /// Whether triple-quoted strings suppress backslash escapes.
  final bool rawTriples;

  /// Whether single quotes open string literals instead of char literals.
  final bool singleQuoteIsString;

  /// Whether single quotes open character literals.
  final bool charLiterals;

  /// Whether C# `@"..."`, `$"..."`, and raw interpolated strings are enabled.
  final bool csharpStrings;

  /// Whether Swift `#"..."#` extended delimiter strings are enabled.
  final bool hashStrings;

  /// Whether `@Name` annotations are highlighted.
  final bool annotations;

  /// Whether leading `#` starts a preprocessor directive.
  final bool preprocessor;

  /// Whether `#name` highlights as a macro anywhere.
  final bool hashMacros;

  /// Whether `#include <header>` highlights the header as a string.
  final bool includes;

  /// Whether `#!` on line 0 is a comment.
  final bool shebang;

  /// Whether C++ `R"delim(...)delim"` raw strings are enabled.
  final bool cppRawStrings;

  /// Whether a trailing `\` continues a `//` comment onto the next line.
  final bool lineContinuation;

  /// Whether C++ `[[attribute]]` spans are highlighted.
  final bool cppAttributes;

  /// Whether `ns::member` highlights `ns` as [TokenKind.namespace].
  final bool scopes;

  /// Whether `$a.b` highlights dotted member paths in string templates.
  final bool dottedTemplates;

  /// Whether Objective-C `@"..."` string literals and `@directives` are
  /// enabled.
  final bool objcLiterals;

  /// Combined role bitmask table for this language's identifiers.
  WordTable get words;

  @override
  StateId lexLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state], skip: false));

  @override
  StateId skipLine(TokenScanner s, StateId state) =>
      s.states.idOf(_lex(s, s.states[state], skip: true));

  LexStateNode? _lex(
    TokenScanner s,
    LexStateNode? start, {
    required bool skip,
  }) {
    var frame = start;
    if (frame == null &&
        s.pos == 0 &&
        shebang &&
        s.current == _hash &&
        s.peek(1) == _bang) {
      s.emitRest(TokenKind.comment);
      return null;
    }
    if (frame?.mode == _lineComment && s.atEnd) {
      return null;
    }
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _blockComment(s, frame!),
        _string => _stringBody(s, frame!, skip: skip),
        _interpolation => _interpolate(s, frame!, skip: skip),
        _rawString => _rawBody(s, frame!),
        _lineComment => _continuedComment(s, frame!),
        _ => _code(s, skip: skip),
      };
    }
    var carried = frame;
    while (carried != null &&
        carried.mode == _string &&
        carried.flags & (_triple | _verbatim) == 0) {
      carried = carried.parent;
    }
    return carried;
  }

  LexStateNode? _interpolate(
    TokenScanner s,
    LexStateNode frame, {
    required bool skip,
  }) {
    final string = frame.parent!;
    final exit = interpolation == Interpolation.paren ? _parens : _braces;
    final ended = s.embedBalanced(
      this,
      exit,
      balance: frame.flags,
      inner: s.states.idOf(frame.inner),
      skip: skip,
    );
    if (ended) {
      final dollars = (string.flags >> _dollarsShift) & 15;
      s.emitLength(
        TokenKind.interpolation,
        interpolation == Interpolation.brace && dollars > 1 ? dollars : 1,
      );
      return string;
    }
    return s.states.node(
      _interpolation,
      flags: s.embedBalance,
      parent: string,
      inner: s.states[s.embedGuest],
    );
  }

  LexStateNode? _continuedComment(TokenScanner s, LexStateNode frame) {
    s.emitRest(frame.flags == 1 ? TokenKind.docComment : TokenKind.comment);
    return s.unitAt(s.length - 1) == _backslash ? frame : frame.parent;
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final doc = frame.flags & 1;
    final kind = doc == 1 ? TokenKind.docComment : TokenKind.comment;
    var depth = frame.flags >> 1;
    if (!nestedComments) {
      final close = s.indexOf('*/');
      if (close < 0) {
        s.emitRest(kind);
        return frame;
      }
      s.emit(kind, close + 2);
      return frame.parent;
    }
    final len = s.length;
    var i = s.pos;
    while (i < len) {
      final at = s.scanUntil2(_slash, _star, i);
      if (at >= len) {
        i = len;
        break;
      }
      final c = s.unitAt(at);
      if (c == _slash && s.unitAt(at + 1) == _star) {
        depth++;
        i = at + 2;
      } else if (c == _star && s.unitAt(at + 1) == _slash) {
        depth--;
        i = at + 2;
        if (depth == 0) {
          s.emit(kind, i);
          return frame.parent;
        }
      } else {
        i = at + 1;
      }
    }
    s.emit(kind, i);
    final clamped = depth > StateTable.maxDepth ? StateTable.maxDepth : depth;
    return frame.withFlags((clamped << 1) | doc);
  }

  LexStateNode? _rawBody(TokenScanner s, LexStateNode frame) {
    final close = s.indexOf(frame.text);
    s.emit(TokenKind.string, close < 0 ? s.length : close + frame.text.length);
    return close < 0 ? frame : frame.parent;
  }

  LexStateNode? _code(TokenScanner s, {required bool skip}) {
    var typeNext = false;
    while (!s.atEnd) {
      if (skip) {
        final next = s.scanOutsideTable(_cFamilySkipStop, null, true);
        if (next > s.pos) {
          typeNext = false;
          s.advance(next - s.pos);
          continue;
        }
      }
      final c = s.current;
      final afterIntroducer = typeNext;
      if (c == 0x20 || c == 0x09) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      typeNext = false;
      if (isIdentStartUnit(c)) {
        final raw = skip
            ? _skipNameOrPrefix(s)
            : _nameOrPrefix(s, afterIntroducer);
        if (raw is LexStateNode) {
          return raw;
        }
        typeNext = raw == true;
      } else if (c == _openBrace ||
          c == _closeBrace ||
          c == _openParen ||
          c == _closeParen) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 &&
          (asciiFlags[c] & charCPunct) != 0 &&
          c != _dot &&
          !(cppAttributes && c == _openBracket)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == _doubleQuote) {
        if (interpolation == Interpolation.none && !tripleQuotes) {
          final stop = s.scanUntil2(_doubleQuote, _backslash, s.pos + 1);
          if (stop < s.length && s.unitAt(stop) == _doubleQuote) {
            s.emit(TokenKind.string, stop + 1);
            continue;
          }
        }
        return _openString(s, s.pos);
      } else if (c == _quote) {
        if (singleQuoteIsString) {
          return _openString(s, s.pos);
        } else if (charLiterals) {
          _char(s);
        } else {
          s.emitLength(TokenKind.plain, 1);
        }
      } else if (c == _slash) {
        final next = s.peek(1);
        if (next == _slash) {
          final doc = s.peek(2) == _slash && s.peek(3) != _slash;
          s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
          if (lineContinuation && s.unitAt(s.length - 1) == _backslash) {
            return s.states.node(_lineComment, flags: doc ? 1 : 0);
          }
        } else if (next == _star) {
          final doc = s.peek(2) == _star && s.peek(3) != _slash;
          final kind = doc ? TokenKind.docComment : TokenKind.comment;
          final close = s.indexFrom('*/', s.pos + 2);
          if (close >= 0) {
            if (!nestedComments) {
              s.emit(kind, close + 2);
              continue;
            }
            final nested = s.indexFrom('/*', s.pos + 2);
            if (nested < 0 || nested > close) {
              s.emit(kind, close + 2);
              continue;
            }
          }
          s.emitLength(kind, 2);
          return s.states.node(_comment, flags: 2 | (doc ? 1 : 0));
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (isDigitUnit(c) || c == _dot && isDigitUnit(s.peek(1))) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (c == _at) {
        if (objcLiterals) {
          final next = s.peek(1);
          if (next == _doubleQuote) {
            return _openString(s, s.pos + 1);
          }
          if (next == _quote ||
              next == _openParen ||
              next == _openBracket ||
              next == _openBrace ||
              isDigitUnit(next)) {
            s.emitLength(TokenKind.operator, 1);
            continue;
          }
        }
        final string = csharpStrings ? _csharpString(s) : null;
        if (string != null) {
          return string;
        }
        _annotation(s, skip: skip);
      } else if (c == _dollar && csharpStrings) {
        final string = _csharpString(s);
        if (string != null) {
          return string;
        }
        s.emitLength(TokenKind.plain, 1);
      } else if (c == _hash) {
        final string = _hashToken(s, skip: skip);
        if (string != null) {
          return string;
        }
      } else if (c == _openBracket &&
          cppAttributes &&
          s.peek(1) == _openBracket) {
        if (skip) {
          s.emitLength(TokenKind.punctuation, 2);
          continue;
        }
        final memo = _LineMemo.of(s);
        final none = memo?.noCloseFrom;
        final close = none != null && s.pos >= none ? -1 : s.indexOf(']]');
        if (close < 0 && none == null) {
          memo?.noCloseFrom = s.pos;
        }
        s.emit(
          close < 0 ? TokenKind.punctuation : TokenKind.annotation,
          close < 0 ? s.pos + 2 : close + 2,
        );
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 && (asciiFlags[c] & charCPunct) != 0) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return null;
  }

  LexStateNode? _hashToken(TokenScanner s, {required bool skip}) {
    if (hashStrings) {
      final quote = s.scanRunOf(_hash);
      if (quote < s.length && s.unitAt(quote) == _doubleQuote) {
        return _openString(s, quote, hashes: quote - s.pos);
      }
    }
    if (preprocessor && _atLineStart(s)) {
      final word = s.skipBlanks(s.pos + 1);
      final end = s.scanIdentifier(word);
      final isInclude =
          includes &&
          (s.isWord(word, end, 'include') ||
              s.isWord(word, end, 'import') ||
              s.isWord(word, end, 'include_next'));
      s.emit(TokenKind.macro, end);
      if (isInclude) {
        s.emit(TokenKind.plain, s.skipBlanks());
        if (s.current == _less) {
          final close = s.indexOfChar(_greater);
          s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
        }
      }
    } else if (hashMacros && isIdentStartUnit(s.peek(1))) {
      s.emit(TokenKind.macro, s.scanIdentifier(s.pos + 1));
    } else if (hashMacros && s.pos == 0 && s.peek(1) == _bang) {
      s.emitRest(TokenKind.comment);
    } else {
      s.emitLength(TokenKind.punctuation, 1);
    }
    return null;
  }

  LexStateNode? _csharpString(TokenScanner s) {
    var i = s.pos;
    var dollars = 0;
    var verbatim = false;
    final limit = s.length;
    while (i < limit && i - s.pos < 16) {
      final u = s.unitAt(i);
      if (u == _dollar) {
        dollars++;
      } else if (u == _at) {
        verbatim = true;
      } else {
        break;
      }
      i++;
    }
    if (i < limit && s.unitAt(i) == _doubleQuote) {
      return _openString(s, i, dollars: dollars, verbatim: verbatim);
    }
    return null;
  }

  bool _atLineStart(TokenScanner s) {
    final memo = _LineMemo.of(s);
    final lead = memo?.lead ?? s.skipBlanks(0);
    memo?.lead = lead;
    return s.pos == lead;
  }

  LexStateNode _openString(
    TokenScanner s,
    int quoteAt, {
    int dollars = 0,
    bool verbatim = false,
    int hashes = 0,
  }) {
    final quote = s.unitAt(quoteAt);
    final triple =
        tripleQuotes &&
        !verbatim &&
        quoteAt + 2 < s.length &&
        s.unitAt(quoteAt + 1) == quote &&
        s.unitAt(quoteAt + 2) == quote;
    final interpolates = switch (interpolation) {
      Interpolation.none => false,
      Interpolation.dollar => quote == _doubleQuote,
      Interpolation.brace => dollars > 0,
      Interpolation.paren => true,
    };
    final flags =
        (quote == _doubleQuote ? _double : 0) |
        (triple ? _triple : 0) |
        (verbatim ? _verbatim | _noEscape : 0) |
        (triple && rawTriples ? _noEscape : 0) |
        (interpolates ? _interpolates : 0) |
        (hashes << _hashesShift) |
        (dollars << _dollarsShift);
    s.emit(TokenKind.string, quoteAt + (triple ? 3 : 1));
    return s.states.node(_string, flags: flags);
  }

  LexStateNode? _stringBody(
    TokenScanner s,
    LexStateNode frame, {
    required bool skip,
  }) {
    final f = frame.flags;
    final quote = f & _double != 0 ? _doubleQuote : _quote;
    final triple = f & _triple != 0;
    final verbatim = f & _verbatim != 0;
    final escapes = f & _noEscape == 0;
    final hashes = (f >> _hashesShift) & 15;
    final dollars = (f >> _dollarsShift) & 15;
    final interpolates = f & _interpolates != 0;
    final dollar = interpolates && interpolation == Interpolation.dollar;
    final brace = interpolates && interpolation == Interpolation.brace;
    final paren = interpolates && interpolation == Interpolation.paren;
    final doubled = dollars == 1 && !triple;
    final len = s.length;
    while (!s.atEnd) {
      int end;
      if (dollar) {
        end = escapes
            ? s.scanUntil3(quote, _backslash, _dollar)
            : s.scanUntil2(quote, _dollar);
      } else if (brace) {
        end = escapes
            ? s.scanUntil4(quote, _backslash, _openBrace, _closeBrace)
            : s.scanUntil3(quote, _openBrace, _closeBrace);
      } else if (escapes || paren) {
        end = s.scanUntil2(quote, _backslash);
      } else {
        end = s.indexOfChar(quote);
        if (end < 0) {
          end = len;
        }
      }
      s.emit(TokenKind.string, end);
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      if (c == quote) {
        if (verbatim) {
          if (s.peek(1) == quote) {
            s.emitLength(TokenKind.escape, 2);
            continue;
          }
          s.emitLength(TokenKind.string, 1);
          return frame.parent;
        }
        final quotes = triple ? 3 : 1;
        if ((!triple || s.peek(1) == quote && s.peek(2) == quote) &&
            _hashesAt(s, quotes, hashes)) {
          s.emitLength(TokenKind.string, quotes + hashes);
          return frame.parent;
        }
        s.emitLength(TokenKind.string, 1);
      } else if (c == _backslash) {
        if (hashes > 0 && !_hashesAt(s, 1, hashes)) {
          s.emitLength(TokenKind.string, 1);
        } else if (paren && s.peek(1 + hashes) == _openParen) {
          s.emitLength(TokenKind.interpolation, 2 + hashes);
          if (s.embedBalanced(this, _parens, skip: skip)) {
            s.emitLength(TokenKind.interpolation, 1);
            continue;
          }
          return s.states.node(
            _interpolation,
            flags: s.embedBalance,
            parent: frame,
            inner: s.states[s.embedGuest],
          );
        } else {
          s.emit(TokenKind.escape, _escapeEnd(s, s.pos + 1 + hashes));
        }
      } else if (c == _dollar) {
        final next = s.peek(1);
        if (next == _openBrace) {
          s.emitLength(TokenKind.interpolation, 2);
          if (s.embedBalanced(this, _braces, skip: skip)) {
            s.emitLength(TokenKind.interpolation, 1);
            continue;
          }
          return s.states.node(
            _interpolation,
            flags: s.embedBalance,
            parent: frame,
            inner: s.states[s.embedGuest],
          );
        }
        if (isAsciiIdentStartUnit(next)) {
          var idEnd = _scanAsciiIdentPart(s, s.pos + 1);
          while (dottedTemplates &&
              idEnd + 1 < len &&
              s.unitAt(idEnd) == _dot &&
              isAsciiIdentStartUnit(s.unitAt(idEnd + 1))) {
            idEnd = _scanAsciiIdentPart(s, idEnd + 1);
          }
          s.emit(TokenKind.variable, idEnd);
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      } else if (c == _openBrace) {
        if (doubled && s.peek(1) == _openBrace) {
          s.emitLength(TokenKind.escape, 2);
        } else {
          final run = s.scanRunOf(_openBrace) - s.pos;
          if (run < dollars) {
            s.emitLength(TokenKind.string, run);
          } else {
            if (run > dollars) {
              s.emitLength(TokenKind.string, run - dollars);
            }
            s.emitLength(TokenKind.interpolation, dollars);
            if (s.embedBalanced(this, _braces, skip: skip)) {
              s.emitLength(TokenKind.interpolation, dollars > 1 ? dollars : 1);
              continue;
            }
            return s.states.node(
              _interpolation,
              flags: s.embedBalance,
              parent: frame,
              inner: s.states[s.embedGuest],
            );
          }
        }
      } else {
        if (doubled && s.peek(1) == _closeBrace) {
          s.emitLength(TokenKind.escape, 2);
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      }
    }
    return frame;
  }

  static bool _hashesAt(TokenScanner s, int offset, int count) {
    for (var i = 0; i < count; i++) {
      if (s.peek(offset + i) != _hash) {
        return false;
      }
    }
    return true;
  }

  void _char(TokenScanner s) {
    s.emitLength(TokenKind.string, 1);
    if (s.current == _backslash) {
      s.emit(TokenKind.escape, _escapeEnd(s, s.pos + 1));
    } else if (!s.atEnd && s.current != _quote) {
      s.emit(TokenKind.string, s.characterEnd(s.pos));
    }
    if (s.current == _quote) {
      s.emitLength(TokenKind.string, 1);
    }
  }

  void _annotation(TokenScanner s, {required bool skip}) {
    if (!annotations || !isIdentStartUnit(s.peek(1))) {
      s.emitLength(TokenKind.plain, 1);
      return;
    }
    final from = s.pos + 1;
    var end = s.scanIdentifier(from);
    if (!skip &&
        (s.isWord(from, end, 'interface') ||
            (objcLiterals && s.hasWord(_objcDirectives, from, end)))) {
      s.emit(TokenKind.keyword, end);
      return;
    }
    final len = s.length;
    while (end + 1 < len &&
        s.unitAt(end) == _dot &&
        isIdentStartUnit(s.unitAt(end + 1))) {
      end = s.scanIdentifier(end + 1);
    }
    s.emit(TokenKind.annotation, end);
  }

  Object _skipNameOrPrefix(TokenScanner s) {
    final start = s.pos;
    final end = s.scanIdentifier();
    final after = end < s.length ? s.unitAt(end) : -1;
    if (cppRawStrings && after == _doubleQuote) {
      final tag = s.lookupRange(words, start, end);
      if ((tag & wordRawPrefix) != 0) {
        final raw = _openRaw(s, end);
        if (raw != null) {
          return raw;
        }
      }
    }
    s.emit(TokenKind.plain, end);
    return false;
  }

  Object _nameOrPrefix(TokenScanner s, bool declaresType) {
    final start = s.pos;
    final end = s.scanWord();
    final after = end < s.length ? s.unitAt(end) : -1;
    final member = s.peek(-1) == _dot && s.peek(-2) != _dot;
    final call =
        after == _openParen || after == _less && _hasGenericCall(s, end);
    final wf = s.wordFlags;
    final capitalCase =
        (wf & (wordStartsUpper | wordHasLower)) ==
        (wordStartsUpper | wordHasLower);
    if (member && after != _doubleQuote && after != _quote) {
      s.emit(
        call
            ? TokenKind.function
            : (capitalCase ? TokenKind.type : TokenKind.plain),
        end,
      );
      return false;
    }
    final tag = s.lookupLastWord(words, start, end);
    if (after == _doubleQuote || after == _quote) {
      if (cppRawStrings &&
          after == _doubleQuote &&
          (tag & wordRawPrefix) != 0) {
        final raw = _openRaw(s, end);
        if (raw != null) {
          return raw;
        }
      }
      if ((tag & wordStringPrefix) != 0) {
        s.emit(TokenKind.string, end);
        return false;
      }
    }
    final scope =
        scopes && after == _colon && s.peek(end - start + 1) == _colon;
    final TokenKind kind;
    if (member) {
      kind = call
          ? TokenKind.function
          : (capitalCase ? TokenKind.type : TokenKind.plain);
    } else if ((tag & wordKeyword) != 0) {
      kind = TokenKind.keyword;
    } else if ((tag & wordConstant) != 0) {
      kind = TokenKind.constant;
    } else if (declaresType) {
      kind = TokenKind.type;
    } else if ((tag & wordType) != 0) {
      kind = TokenKind.type;
    } else if (!call && (tag & wordSoftKeyword) != 0) {
      kind = TokenKind.keyword;
    } else if (call) {
      kind = TokenKind.function;
    } else if (scope) {
      kind = TokenKind.namespace;
    } else if (capitalCase) {
      kind = TokenKind.type;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
    return !member && (tag & wordIntroducer) != 0;
  }

  LexStateNode? _openRaw(TokenScanner s, int quote) {
    final len = s.length;
    var i = quote + 1;
    while (i < len && i - quote <= 17) {
      final u = s.unitAt(i);
      if (u == _openParen) {
        final delimiter = s.substring(quote + 1, i);
        s.emit(TokenKind.string, i + 1);
        return s.states.node(_rawString, text: ')$delimiter"');
      }
      if (u == 0x20 ||
          u == _closeParen ||
          u == _backslash ||
          u == _doubleQuote) {
        return null;
      }
      i++;
    }
    return null;
  }
}

final class _LineMemo {
  int? lead;
  int? noCloseFrom;

  void reset() {
    lead = null;
    noCloseFrom = null;
  }

  static _LineMemo? of(TokenScanner s) {
    final cur = s.scratch;
    if (cur is _LineMemo) {
      return cur;
    }
    if (cur != null) {
      return null;
    }
    final pooled = s.lexerScratch;
    if (pooled is _LineMemo) {
      pooled.reset();
      return s.scratch = pooled;
    }
    final made = _LineMemo();
    s
      ..lexerScratch = made
      ..scratch = made;
    return made;
  }
}

int _scanAsciiIdentPart(TokenScanner s, int from) =>
    s.scanFlags(charAsciiIdentPart, from);

int _escapeEnd(TokenScanner s, int from) {
  final len = s.length;
  if (from >= len) {
    return len;
  }
  final unit = s.unitAt(from);
  switch (unit) {
    case 0x78: // x
      return _hexUpTo(s, from + 1, 4);
    case 0x55: // U
      return _hexUpTo(s, from + 1, 8);
    case 0x75: // u
      if (from + 1 < len && s.unitAt(from + 1) == _openBrace) {
        final digits = s.scanFlags(charHex, from + 2);
        return digits < len && s.unitAt(digits) == _closeBrace
            ? digits + 1
            : from + 1;
      }
      return _hexUpTo(s, from + 1, 4);
    case >= 0x30 && <= 0x37:
      final end = s.scanFlags(charOctal, from);
      return end - from > 3 ? from + 3 : end;
  }
  return s.characterEnd(from);
}

int _hexUpTo(TokenScanner s, int from, int count) {
  final end = s.scanFlags(charHex, from);
  return end - from > count ? from + count : end;
}

bool _hasGenericCall(TokenScanner s, int open) {
  var depth = 0;
  final len = s.length;
  final limit = open + _lookahead < len ? open + _lookahead : len;
  for (var i = open; i < limit; i++) {
    final u = s.unitAt(i);
    if (u == _less) {
      depth++;
    } else if (u == _greater) {
      if (--depth == 0) {
        final j = s.skipBlanks(i + 1);
        return j < len && s.unitAt(j) == _openParen;
      }
    } else if (u == 0x3B ||
        u == _openBrace ||
        u == _closeBrace ||
        u == 0x22 ||
        u == 0x27) {
      return false;
    }
  }
  return false;
}

final _objcDirectives = WordSet.split(
  'interface implementation protocol property synthesize dynamic end selector '
  'encode synchronized autoreleasepool try catch finally throw optional '
  'required class public private protected package compatibility_alias defs '
  'available',
);

const _slash = 0x2F;
const _star = 0x2A;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
const _dollar = 0x24;
const _dot = 0x2E;
const _at = 0x40;
const _hash = 0x23;
const _bang = 0x21;
const _colon = 0x3A;
const _less = 0x3C;
const _greater = 0x3E;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _openBracket = 0x5B;
const _lookahead = 128;
