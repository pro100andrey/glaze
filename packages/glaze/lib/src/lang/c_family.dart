/// Shared lexer base for the C family: C, C++, C#, Java, Kotlin, Groovy, and
/// Swift.
library;

import 'dart:typed_data';

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/lexer_common.dart';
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
const _slashy = 32; // Groovy `/.../`
const _dollarSlashy = 64; // Groovy `$/.../$`
const _hashesShift = 8;
const _dollarsShift = 12;

const _braces = BalancedEmbedExit(
  openChar: chOpenBrace,
  closeChar: chCloseBrace,
);
const _parens = BalancedEmbedExit(
  openChar: chOpenParen,
  closeChar: chCloseParen,
);

final Uint8List _cFamilySkipStop = _buildCFamilySkipStop();

/// Also stops at `[`, so `[[attribute]]` spans are consumed as in `lexLine`.
final Uint8List _attributeSkipStop = _buildCFamilySkipStop()
  ..[chOpenBracket] = 1;

Uint8List _buildCFamilySkipStop() {
  final table = Uint8List(128);
  for (final c in const [
    chQuote,
    chDoubleQuote,
    chSlash,
    chHash,
    chAt,
    chDollar,
    chOpenBrace,
    chCloseBrace,
    chOpenParen,
    chCloseParen,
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
    this.firstLineShebang = false,
    this.cppRawStrings = false,
    this.lineContinuation = false,
    this.cppAttributes = false,
    this.scopes = false,
    this.dottedTemplates = false,
    this.objcLiterals = false,
    this.digitSeparators = false,
    this.hashComments = false,
    this.slashyStrings = false,
    this.modules = false,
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

  /// Whether `#!` at the start of a line outside any other construct is a
  /// comment, as a script in a fenced block begins below the first line.
  final bool shebang;

  /// Whether `#!` is a comment on the first line of the source only.
  final bool firstLineShebang;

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

  /// Whether `'` may separate digits, as in C++14 and C23 `1'000'000`.
  final bool digitSeparators;

  /// Whether `#` starts a line comment, as in protobuf text format.
  final bool hashComments;

  /// Whether Groovy `/.../` and `$/.../$` strings are enabled.
  final bool slashyStrings;

  /// Whether `module` and `import` are keywords where they start a C++ module
  /// directive.
  final bool modules;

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
        (shebang || firstLineShebang && s.isFirstLine) &&
        s.current == chHash &&
        s.peek(1) == chBang) {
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
    if (lineContinuation &&
        carried != null &&
        carried.mode == _string &&
        _endsWithEscape(s)) {
      return carried;
    }
    while (carried != null &&
        carried.mode == _string &&
        carried.flags & (_triple | _verbatim | _slashy | _dollarSlashy) == 0) {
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
      _closeInterpolation(s, (string.flags >> _dollarsShift) & 15);
      return string;
    }
    return s.states.node(
      _interpolation,
      flags: s.embedBalance,
      parent: string,
      inner: s.states[s.embedGuest],
    );
  }

  /// Emits the end of an interpolation: as many `}` as the string has
  /// [dollars], or fewer while they are being typed.
  void _closeInterpolation(TokenScanner s, int dollars) {
    var length = 1;
    if (interpolation == Interpolation.brace && dollars > 1) {
      final run = s.scanRunOf(chCloseBrace) - s.pos;
      length = run < dollars ? run : dollars;
    }
    s.emitLength(TokenKind.interpolation, length);
  }

  LexStateNode? _continuedComment(TokenScanner s, LexStateNode frame) {
    s.emitRest(frame.flags == 1 ? TokenKind.docComment : TokenKind.comment);
    return s.unitAt(s.length - 1) == chBackslash ? frame : frame.parent;
  }

  LexStateNode? _blockComment(TokenScanner s, LexStateNode frame) {
    final doc = frame.flags & 1;
    final kind = doc == 1 ? TokenKind.docComment : TokenKind.comment;
    if (!nestedComments) {
      final close = s.indexOf('*/');
      if (close < 0) {
        s.emitRest(kind);
        return frame;
      }
      s.emit(kind, close + 2);
      return frame.parent;
    }
    return scanNestedSlashStarComment(s, frame);
  }

  LexStateNode? _rawBody(TokenScanner s, LexStateNode frame) {
    final close = s.indexOf(frame.text);
    s.emit(TokenKind.string, close < 0 ? s.length : close + frame.text.length);
    return close < 0 ? frame : frame.parent;
  }

  LexStateNode? _code(TokenScanner s, {required bool skip}) {
    var typeNext = false;
    final stop = cppAttributes ? _attributeSkipStop : _cFamilySkipStop;
    while (!s.atEnd) {
      if (skip) {
        final next = s.scanOutsideTable(stop, null, true);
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
        // `im` of `import`, `mo` of `module`.
        if ((c == 0x69 && s.peek(1) == 0x6D ||
                c == 0x6D && s.peek(1) == 0x6F) &&
            modules &&
            _moduleWord(s)) {
          continue;
        }
        final raw = skip
            ? _skipNameOrPrefix(s)
            : _nameOrPrefix(s, afterIntroducer);
        if (raw is LexStateNode) {
          return raw;
        }
        typeNext = raw == true;
      } else if (c == chOpenBrace ||
          c == chCloseBrace ||
          c == chOpenParen ||
          c == chCloseParen) {
        if (s.balance()) {
          return null;
        }
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 &&
          (asciiFlags[c] & charCPunct) != 0 &&
          c != chDot &&
          !(cppAttributes && c == chOpenBracket)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chDoubleQuote) {
        if (interpolation == Interpolation.none && !tripleQuotes) {
          final stop = s.scanUntil2(chDoubleQuote, chBackslash, s.pos + 1);
          if (stop < s.length && s.unitAt(stop) == chDoubleQuote) {
            s.emit(TokenKind.string, stop + 1);
            continue;
          }
        }
        return _openString(s, s.pos);
      } else if (c == chQuote) {
        if (singleQuoteIsString) {
          return _openString(s, s.pos);
        } else if (charLiterals) {
          _char(s);
        } else {
          s.emitLength(TokenKind.plain, 1);
        }
      } else if (c == chSlash) {
        final next = s.peek(1);
        if (next == chSlash) {
          final doc = s.peek(2) == chSlash && s.peek(3) != chSlash;
          s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
          if (lineContinuation && s.unitAt(s.length - 1) == chBackslash) {
            return s.states.node(_lineComment, flags: doc ? 1 : 0);
          }
        } else if (next == chStar) {
          final doc = s.peek(2) == chStar && s.peek(3) != chSlash;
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
        } else if (slashyStrings && _opensSlashy(s)) {
          s.emitLength(TokenKind.regex, 1);
          return s.states.node(_string, flags: _slashy | _interpolates);
        } else {
          s.emitLength(TokenKind.operator, 1);
        }
      } else if (isDigitUnit(c) || c == chDot && isDigitUnit(s.peek(1))) {
        var end = s.numberEnd();
        if (digitSeparators && s.unitAt(end) == chQuote) {
          end = _separatedNumberEnd(s, end);
        }
        s.emit(TokenKind.number, end);
      } else if (c == chAt) {
        if (objcLiterals) {
          final next = s.peek(1);
          if (next == chDoubleQuote) {
            return _openString(s, s.pos + 1);
          }
          if (next == chQuote ||
              next == chOpenParen ||
              next == chOpenBracket ||
              next == chOpenBrace ||
              isDigitUnit(next)) {
            s.emitLength(TokenKind.operator, 1);
            continue;
          }
        }
        final string = csharpStrings ? _csharpString(s) : null;
        if (string != null) {
          return string;
        }
        _annotation(s);
      } else if (c == chDollar &&
          slashyStrings &&
          s.peek(1) == chSlash &&
          _mayOpenDollarSlashy(s.peek(-1))) {
        s.emitLength(TokenKind.string, 2);
        return s.states.node(_string, flags: _dollarSlashy | _interpolates);
      } else if (c == chDollar && csharpStrings) {
        final string = _csharpString(s);
        if (string != null) {
          return string;
        }
        s.emitLength(TokenKind.plain, 1);
      } else if (c == chHash) {
        final string = _hashToken(s, skip: skip);
        if (string != null) {
          return string;
        }
      } else if (c == chOpenBracket &&
          cppAttributes &&
          s.peek(1) == chOpenBracket) {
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
      final quote = s.scanRunOf(chHash);
      if (quote < s.length && s.unitAt(quote) == chDoubleQuote) {
        return _openString(s, quote, hashes: quote - s.pos);
      }
      if (quote - s.pos > 1) {
        // Consume the run at once; rescanning it per `#` is quadratic.
        s.emit(TokenKind.punctuation, quote - 1);
        return null;
      }
    }
    if (hashComments) {
      s.emitRest(TokenKind.comment);
    } else if (preprocessor && _atLineStart(s)) {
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
        if (s.current == chLess) {
          final close = s.indexOfChar(chGreater);
          s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
        }
      }
    } else if (hashMacros && isIdentStartUnit(s.peek(1))) {
      s.emit(TokenKind.macro, s.scanIdentifier(s.pos + 1));
    } else if (hashMacros && s.pos == 0 && s.peek(1) == chBang) {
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
      if (u == chDollar) {
        dollars++;
      } else if (u == chAt) {
        verbatim = true;
      } else {
        break;
      }
      i++;
    }
    if (i < limit && s.unitAt(i) == chDoubleQuote) {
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
      Interpolation.dollar => quote == chDoubleQuote,
      Interpolation.brace => dollars > 0,
      Interpolation.paren => true,
    };
    var quotes = triple ? 3 : 1;
    var extra = hashes;
    if (triple && csharpStrings) {
      // A C# raw string closes with as many quotes as opened it.
      quotes = s.scanRunOf(quote, quoteAt) - quoteAt;
      extra = quotes > 18 ? 15 : quotes - 3;
    }
    final flags =
        (quote == chDoubleQuote ? _double : 0) |
        (triple ? _triple : 0) |
        (verbatim ? _verbatim | _noEscape : 0) |
        (triple && rawTriples ? _noEscape : 0) |
        (interpolates ? _interpolates : 0) |
        (extra << _hashesShift) |
        (dollars << _dollarsShift);
    s.emit(TokenKind.string, quoteAt + quotes);
    return s.states.node(_string, flags: flags);
  }

  LexStateNode? _stringBody(
    TokenScanner s,
    LexStateNode frame, {
    required bool skip,
  }) {
    final f = frame.flags;
    if (f & (_slashy | _dollarSlashy) != 0) {
      return _slashyBody(s, frame, skip: skip);
    }
    final quote = f & _double != 0 ? chDoubleQuote : chQuote;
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
    final dollarLanguage = interpolation == Interpolation.dollar;
    final len = s.length;
    while (!s.atEnd) {
      int end;
      if (dollar) {
        end = escapes
            ? s.scanUntil3(quote, chBackslash, chDollar)
            : s.scanUntil2(quote, chDollar);
      } else if (brace) {
        end = escapes
            ? s.scanUntil4(quote, chBackslash, chOpenBrace, chCloseBrace)
            : s.scanUntil3(quote, chOpenBrace, chCloseBrace);
      } else if (escapes || paren) {
        end = s.scanUntil2(quote, chBackslash);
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
        if (triple && (csharpStrings || dollarLanguage)) {
          // Extra quotes before the closing ones are content.
          final run = s.scanRunOf(quote) - s.pos;
          s.emitLength(TokenKind.string, run);
          if (run >= 3 + hashes) {
            return frame.parent;
          }
          continue;
        }
        final quotes = triple ? 3 : 1;
        if ((!triple || s.peek(1) == quote && s.peek(2) == quote) &&
            _hashesAt(s, quotes, hashes)) {
          s.emitLength(TokenKind.string, quotes + hashes);
          return frame.parent;
        }
        s.emitLength(TokenKind.string, 1);
      } else if (c == chBackslash) {
        if (hashes > 0 && !_hashesAt(s, 1, hashes)) {
          s.emitLength(TokenKind.string, 1);
        } else if (paren && s.peek(1 + hashes) == chOpenParen) {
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
      } else if (c == chDollar) {
        final opened = _template(s, frame, TokenKind.string, skip: skip);
        if (opened != null) {
          return opened;
        }
      } else if (c == chOpenBrace) {
        if (doubled && s.peek(1) == chOpenBrace) {
          s.emitLength(TokenKind.escape, 2);
        } else {
          final run = s.scanRunOf(chOpenBrace) - s.pos;
          if (run < dollars) {
            s.emitLength(TokenKind.string, run);
          } else {
            if (run > dollars) {
              s.emitLength(TokenKind.string, run - dollars);
            }
            s.emitLength(TokenKind.interpolation, dollars);
            if (s.embedBalanced(this, _braces, skip: skip)) {
              _closeInterpolation(s, dollars);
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
        if (doubled && s.peek(1) == chCloseBrace) {
          s.emitLength(TokenKind.escape, 2);
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      }
    }
    return frame;
  }

  /// Lexes the `$` at [TokenScanner.pos] in a string of [frame]: `$name`,
  /// `${code}`, or else one unit of [literal]. Returns the frame of code that
  /// goes on past the line.
  LexStateNode? _template(
    TokenScanner s,
    LexStateNode frame,
    TokenKind literal, {
    required bool skip,
  }) {
    final next = s.peek(1);
    if (next == chOpenBrace) {
      s.emitLength(TokenKind.interpolation, 2);
      if (s.embedBalanced(this, _braces, skip: skip)) {
        s.emitLength(TokenKind.interpolation, 1);
        return null;
      }
      return s.states.node(
        _interpolation,
        flags: s.embedBalance,
        parent: frame,
        inner: s.states[s.embedGuest],
      );
    }
    if (isAsciiIdentStartUnit(next)) {
      var end = _scanAsciiIdentPart(s, s.pos + 1);
      while (dottedTemplates &&
          end + 1 < s.length &&
          s.unitAt(end) == chDot &&
          isAsciiIdentStartUnit(s.unitAt(end + 1))) {
        end = _scanAsciiIdentPart(s, end + 1);
      }
      s.emit(TokenKind.variable, end);
    } else {
      s.emitLength(literal, 1);
    }
    return null;
  }

  /// The body of a `/.../` or `$/.../$` string of Groovy.
  LexStateNode? _slashyBody(
    TokenScanner s,
    LexStateNode frame, {
    required bool skip,
  }) {
    final dollarSlashy = frame.flags & _dollarSlashy != 0;
    final kind = dollarSlashy ? TokenKind.string : TokenKind.regex;
    while (!s.atEnd) {
      s.emit(
        kind,
        dollarSlashy
            ? s.scanUntil2(chSlash, chDollar)
            : s.scanUntil3(chSlash, chBackslash, chDollar),
      );
      if (s.atEnd) {
        break;
      }
      final c = s.current;
      final next = s.peek(1);
      if (c == chSlash) {
        if (!dollarSlashy) {
          s.emitLength(kind, 1);
          return frame.parent;
        }
        if (next == chDollar) {
          s.emitLength(kind, 2);
          return frame.parent;
        }
        s.emitLength(kind, 1);
      } else if (c == chBackslash) {
        // `\/` is the only escape; the rest belongs to the pattern.
        if (next == chSlash) {
          s.emitLength(TokenKind.escape, 2);
        } else {
          s.emit(kind, s.characterEnd(s.pos + 1));
        }
      } else if (dollarSlashy && (next == chDollar || next == chSlash)) {
        s.emitLength(TokenKind.escape, 2);
      } else {
        final opened = _template(s, frame, kind, skip: skip);
        if (opened != null) {
          return opened;
        }
      }
    }
    return frame;
  }

  /// Whether the `/` at [TokenScanner.pos] starts a string rather than divides.
  ///
  /// It does where a value is expected, and only if the line has the closing
  /// `/`. A string of several lines needs more, so that no wrong guess colors
  /// the rest of a file: `~/`, or a `/` that ends the line after `=`, `(`,
  /// `,`, `:` or `[`.
  bool _opensSlashy(TokenScanner s) {
    var i = s.pos - 1;
    while (i >= 0 && isBlankUnit(s.unitAt(i))) {
      i--;
    }
    if (!_expectsValue(s, i)) {
      return false;
    }
    final memo = _LineMemo.of(s);
    final none = memo?.noCloseFrom;
    if (none == null || s.pos < none) {
      var depth = 0;
      for (var j = s.pos + 1; j < s.length; j++) {
        final u = s.unitAt(j);
        if (u == chBackslash) {
          j++;
        } else if (u == chDollar && s.unitAt(j + 1) == chOpenBrace) {
          depth++;
          j++;
        } else if (u == chCloseBrace && depth > 0) {
          depth--;
        } else if (u == chSlash && depth == 0) {
          return true;
        }
      }
      // Searching again from each `/` of the line is quadratic.
      memo?.noCloseFrom = s.pos;
    }
    return s.peek(-1) == 0x7E ||
        i >= 0 && _isOpener(s.unitAt(i)) && s.skipBlanks(s.pos + 1) >= s.length;
  }

  /// `=`, `(`, `,`, `:` and `[`.
  static bool _isOpener(int unit) => switch (unit) {
    0x3D || 0x28 || 0x2C || 0x3A || 0x5B => true,
    _ => false,
  };

  /// Whether a `$/` after [before] opens a string. Elsewhere it is the end of a
  /// pattern, as in `.*$/`.
  static bool _mayOpenDollarSlashy(int before) =>
      before < 0 ||
      isBlankUnit(before) ||
      _isOpener(before) ||
      before == chOpenBrace ||
      before == chPlus ||
      before == 0x7E;

  /// Whether a value may follow the unit at [at], the last one before a `/`
  /// that is no blank.
  bool _expectsValue(TokenScanner s, int at) {
    // At the start of a line, `/ x` goes on with a division.
    if (at < 0) {
      return !isBlankUnit(s.peek(1));
    }
    final u = s.unitAt(at);
    if (isIdentPartUnit(u)) {
      var start = at;
      while (start > 0 && isIdentPartUnit(s.unitAt(start - 1))) {
        start--;
      }
      final member = start > 0 && s.unitAt(start - 1) == chDot;
      final end = at + 1;
      return !member &&
          (s.isWord(start, end, 'return') ||
              s.isWord(start, end, 'case') ||
              s.isWord(start, end, 'in') ||
              s.isWord(start, end, 'assert') ||
              s.isWord(start, end, 'else') ||
              s.isWord(start, end, 'throw'));
    }
    return switch (u) {
      // `i++ / 2` divides.
      chPlus || chMinus => s.unitAt(at - 1) != u,
      // Also `{`, and no `}`: a closure is a value.
      _ => u < 128 && _beforeValue(u),
    };
  }

  static bool _beforeValue(int unit) => switch (unit) {
    0x3D || 0x28 || 0x5B || 0x7B || 0x2C || 0x3B || 0x3A || 0x21 => true,
    0x26 || 0x7C || 0x3F || 0x2A || 0x25 || 0x3C || 0x3E || 0x7E => true,
    0x5E => true,
    _ => false,
  };

  /// Lexes `module` or `import` as a keyword where it starts a directive: at
  /// the start of a line, or after `export` there, and before a name, a
  /// string, `<header>`, `:` or `;`.
  bool _moduleWord(TokenScanner s) {
    final end = s.scanIdentifier();
    final isImport = s.isWord(s.pos, end, 'import');
    if (!isImport && !s.isWord(s.pos, end, 'module')) {
      return false;
    }
    if (!_atLineStart(s)) {
      final lead = s.skipBlanks(0);
      if (!s.isWord(lead, s.scanIdentifier(lead), 'export') ||
          s.skipBlanks(lead + 6) != s.pos) {
        return false;
      }
    }
    final next = s.skipBlanks(end);
    final u = s.unitAt(next);
    var header = -1;
    if (isImport && u == chLess) {
      final close = s.indexOfChar(chGreater, next);
      if (close >= 0) {
        // `import<int>(x);` calls a template.
        final after = s.unitAt(s.skipBlanks(close + 1));
        if (after != chOpenParen) {
          header = close + 1;
        }
      }
    }
    final names =
        next > end && isIdentStartUnit(u) || isImport && u == chDoubleQuote;
    if (header < 0 &&
        !names &&
        u != chSemicolon &&
        !(u == chColon && s.unitAt(next + 1) != chColon)) {
      return false;
    }
    s.emit(TokenKind.keyword, end);
    if (header >= 0) {
      s
        ..emit(TokenKind.plain, next)
        ..emit(TokenKind.string, header);
    }
    return true;
  }

  static bool _hashesAt(TokenScanner s, int offset, int count) {
    for (var i = 0; i < count; i++) {
      if (s.peek(offset + i) != chHash) {
        return false;
      }
    }
    return true;
  }

  void _char(TokenScanner s) {
    s.emitLength(TokenKind.string, 1);
    if (s.current == chBackslash) {
      s.emit(TokenKind.escape, _escapeEnd(s, s.pos + 1));
    } else if (!s.atEnd && s.current != chQuote) {
      s.emit(TokenKind.string, s.characterEnd(s.pos));
    }
    if (s.current == chQuote) {
      s.emitLength(TokenKind.string, 1);
    }
  }

  void _annotation(TokenScanner s) {
    if (!annotations || !isIdentStartUnit(s.peek(1))) {
      s.emitLength(TokenKind.plain, 1);
      return;
    }
    final from = s.pos + 1;
    var end = s.scanIdentifier(from);
    if (s.isWord(from, end, 'interface') ||
        (objcLiterals && s.hasWord(_objcDirectives, from, end))) {
      s.emit(TokenKind.keyword, end);
      return;
    }
    final len = s.length;
    while (end + 1 < len &&
        s.unitAt(end) == chDot &&
        isIdentStartUnit(s.unitAt(end + 1))) {
      end = s.scanIdentifier(end + 1);
    }
    s.emit(TokenKind.annotation, end);
  }

  Object _skipNameOrPrefix(TokenScanner s) {
    final start = s.pos;
    final end = s.scanIdentifier();
    final after = end < s.length ? s.unitAt(end) : -1;
    if (cppRawStrings && after == chDoubleQuote) {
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
    final member = s.peek(-1) == chDot && s.peek(-2) != chDot;
    final call =
        after == chOpenParen || after == chLess && _hasGenericCall(s, end);
    final wf = s.wordFlags;
    final capitalCase =
        (wf & (wordStartsUpper | wordHasLower)) ==
        (wordStartsUpper | wordHasLower);
    if (member && after != chDoubleQuote && after != chQuote) {
      s.emit(
        call
            ? TokenKind.function
            : (capitalCase ? TokenKind.type : TokenKind.plain),
        end,
      );
      return false;
    }
    final tag = s.lookupLastWord(words, start, end);
    if (after == chDoubleQuote || after == chQuote) {
      if (cppRawStrings &&
          after == chDoubleQuote &&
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
        scopes && after == chColon && s.peek(end - start + 1) == chColon;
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
      if (u == chOpenParen) {
        final delimiter = s.substring(quote + 1, i);
        s.emit(TokenKind.string, i + 1);
        return s.states.node(_rawString, text: ')$delimiter"');
      }
      if (u == 0x20 ||
          u == chCloseParen ||
          u == chBackslash ||
          u == chDoubleQuote) {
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

bool _endsWithEscape(TokenScanner s) {
  var i = s.length;
  while (i > 0 && s.unitAt(i - 1) == chBackslash) {
    i--;
  }
  return (s.length - i).isOdd;
}

/// Extends a number ending at the `'` digit separator at [from].
int _separatedNumberEnd(TokenScanner s, int from) {
  final hex = (s.peek(1) | 0x20) == 0x78;
  var end = from;
  while (true) {
    final u = s.unitAt(end);
    if (u == chQuote && isHexUnit(s.unitAt(end + 1))) {
      end = s.scanFlags(charAsciiIdentPart, end + 1);
    } else if (u == chDot && isDigitUnit(s.unitAt(end + 1))) {
      end = s.scanFlags(charAsciiIdentPart, end + 1);
    } else if (!hex &&
        (u == chPlus || u == chMinus) &&
        (s.unitAt(end - 1) | 0x20) == 0x65 &&
        isDigitUnit(s.unitAt(end + 1))) {
      end = s.scanFlags(charAsciiIdentPart, end + 1);
    } else {
      return end;
    }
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
      return scanHexUpTo(s, from + 1, 4);
    case 0x55: // U
      return scanHexUpTo(s, from + 1, 8);
    case 0x75: // u
      if (from + 1 < len && s.unitAt(from + 1) == chOpenBrace) {
        final digits = s.scanFlags(charHex, from + 2);
        return digits < len && s.unitAt(digits) == chCloseBrace
            ? digits + 1
            : from + 1;
      }
      return scanHexUpTo(s, from + 1, 4);
    case >= 0x30 && <= 0x37:
      return scanOctalUpTo(s, from, 3);
  }
  return s.characterEnd(from);
}

bool _hasGenericCall(TokenScanner s, int open) => hasGenericAngleCall(s, open);

final _objcDirectives = WordSet.split(
  'interface implementation protocol property synthesize dynamic end selector '
  'encode synchronized autoreleasepool try catch finally throw optional '
  'required class public private protected package compatibility_alias defs '
  'available',
);
