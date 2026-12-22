/// GNU ld linker script language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// GNU ld linker scripts: commands, `MEMORY`/`SECTIONS`, `/DISCARD/`,
/// location counter `.`, section/symbol keys, numbers, strings, and multiline
/// `/* */` comments.
const linkerScriptLanguage = Language(
  name: 'ld',
  aliases: ['lds', 'linker-script', 'linkerscript'],
  extensions: ['ld', 'lds'],
  lexer: _LinkerScriptLexer(),
);

const _comment = 0;
const _discard = '/DISCARD/';

const _kwBit = 1;
const _memAttrBit = 2;

final _words = WordTable.combine([
  (
    const [
      'ENTRY', 'INCLUDE', 'INPUT', 'GROUP', 'AS_NEEDED', 'OUTPUT', //
      'SEARCH_DIR', 'STARTUP', 'OUTPUT_FORMAT', 'OUTPUT_ARCH', 'TARGET',
      'REGION_ALIAS', 'ASSERT', 'EXTERN', 'FORCE_COMMON_ALLOCATION',
      'INHIBIT_COMMON_ALLOCATION', 'FORCE_GROUP_ALLOCATION', 'INSERT', 'AFTER',
      'BEFORE', 'NOCROSSREFS', 'NOCROSSREFS_TO', 'LD_FEATURE', 'MEMORY',
      'SECTIONS', 'PHDRS', 'VERSION', 'OVERLAY', 'HIDDEN', 'PROVIDE',
      'PROVIDE_HIDDEN', 'KEEP', 'SORT', 'SORT_BY_NAME', 'SORT_BY_ALIGNMENT',
      'SORT_BY_INIT_PRIORITY', 'SORT_NONE', 'REVERSE', 'EXCLUDE_FILE',
      'INPUT_SECTION_FLAGS', 'COMMON', 'CREATE_OBJECT_SYMBOLS', 'CONSTRUCTORS',
      'FILL', 'BYTE', 'SHORT', 'LONG', 'QUAD', 'SQUAD', 'ASCII', 'ASCIZ',
      'LINKER_VERSION', 'SUBALIGN', 'ONLY_IF_RO', 'ONLY_IF_RW', 'AT', 'NOLOAD',
      'DSECT', 'COPY', 'INFO', 'READONLY', 'TYPE', 'FILEHDR', 'FLAGS',
      'PT_NULL', 'PT_LOAD', 'PT_DYNAMIC', 'PT_INTERP', 'PT_NOTE', 'PT_SHLIB',
      'PT_PHDR', 'PT_TLS', 'ABSOLUTE', 'ADDR', 'ALIGN', 'ALIGNOF', 'BLOCK',
      'DATA_SEGMENT_ALIGN', 'DATA_SEGMENT_END', 'DATA_SEGMENT_RELRO_END',
      'DEFINED', 'LENGTH', 'LOADADDR', 'LOG2CEIL', 'MAX', 'MIN', 'NEXT',
      'ORIGIN', 'SEGMENT_START', 'SIZEOF', 'SIZEOF_HEADERS', 'CONSTANT',
      'MAXPAGESIZE', 'COMMONPAGESIZE',
    ],
    _kwBit,
  ),
  (const ['org', 'o', 'len', 'l'], _memAttrBit),
]);

final class _LinkerScriptLexer extends Lexer {
  const _LinkerScriptLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => _lex(s, state, skip: false);

  @override
  StateId skipLine(TokenScanner s, StateId state) => _lex(s, state, skip: true);

  StateId _lex(TokenScanner s, StateId state, {required bool skip}) {
    if (s.states[state]?.mode == _comment && !_closeComment(s)) {
      return state;
    }
    var opens = true;
    var before = -1;
    while (!s.atEnd) {
      final c = s.current;
      if (c == _slash && s.peek(1) == _star) {
        s.emitLength(TokenKind.comment, 2);
        if (!_closeComment(s)) {
          return s.states.state(_comment);
        }
        continue;
      }
      if (c == _quote) {
        final close = s.indexOfChar(_quote, s.pos + 1);
        s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
        opens = false;
        before = c;
        continue;
      }
      if (skip) {
        s.emit(TokenKind.plain, s.scanUntil2(_slash, _quote, s.pos + 1));
        continue;
      }
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      final opened = opens;
      final after = before;
      opens = c == _openBrace || c == _closeBrace || c == _semicolon;
      before = c;
      if (isDigitUnit(c)) {
        s.emit(TokenKind.number, s.scanIdentifier());
      } else if (c == _slash && s.startsWith(_discard)) {
        s.emitLength(TokenKind.keyword, _discard.length);
      } else if (isIdentStartUnit(c) || c == _dot || c == _dollar) {
        final start = s.pos;
        final end = _scanNameChar(s, start);
        final tag = s.lookupRange(_words, start, end);
        if ((tag & _kwBit) != 0 ||
            (after == _colon || after == _comma) &&
                (tag & _memAttrBit) != 0 &&
                _assigned(s, end)) {
          s.emit(TokenKind.keyword, end);
        } else if (opened &&
            !(end - start == 1 && c == _dot) &&
            _defines(s, end)) {
          s.emit(TokenKind.key, end);
        } else {
          s.emit(TokenKind.plain, end);
        }
      } else if (_isOperator(c)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return StateId.root;
  }

  static bool _closeComment(TokenScanner s) {
    final close = s.indexOf('*/');
    s.emit(TokenKind.comment, close < 0 ? s.length : close + 2);
    return close >= 0;
  }

  static int _scanNameChar(TokenScanner s, int from) {
    final len = s.length;
    var i = from;
    while (i < len) {
      final c = s.unitAt(i);
      if (!isIdentPartUnit(c) && c != _dot && c != _dollar) {
        break;
      }
      i++;
    }
    return i;
  }

  static bool _isOperator(int c) => switch (c) {
    0x3D || 0x2B || 0x2D || 0x2A || 0x2F || 0x25 || 0x3C || 0x3E => true,
    0x21 || 0x26 || 0x7C || 0x5E || 0x7E || 0x3F || 0x3A => true,
    _ => false,
  };

  static bool _defines(TokenScanner s, int from) {
    final len = s.length;
    for (var j = from; j < len; j++) {
      final c = s.unitAt(j);
      if (c == _colon) {
        return true;
      }
      if (c == _equals ||
          c == _semicolon ||
          c == _openBrace ||
          c == _closeBrace) {
        return false;
      }
    }
    return false;
  }

  static bool _assigned(TokenScanner s, int from) {
    final j = s.skipBlanks(from);
    return j < s.length && s.unitAt(j) == _equals && s.unitAt(j + 1) != _equals;
  }
}

const _slash = 0x2F;
const _star = 0x2A;
const _quote = 0x22;
const _dollar = 0x24;
const _dot = 0x2E;
const _colon = 0x3A;
const _comma = 0x2C;
const _equals = 0x3D;
const _semicolon = 0x3B;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
