/// Assembly language definition and lexer (GAS, NASM, ARM, RISC-V).
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// GNU as, NASM, ARM, and RISC-V assembly: labels, directives, mnemonics,
/// registers (classified with zero substrings), immediates, strings, and
/// multiline `/* */` comments.
const assemblyLanguage = Language(
  name: 'assembly',
  aliases: ['asm', 's', 'gas', 'nasm', 'masm', 'armasm', 'x86asm', 'arm'],
  extensions: ['s', 'asm', 'nasm'],
  lexer: _AssemblyLexer(),
);

const _inComment = 1;

const _regBit = 1;
const _constBit = 2;

final _words = WordTable.combine([
  (
    'rax rbx rcx rdx rsi rdi rbp rsp rip eax ebx ecx edx esi edi ebp esp eip '
            'ax bx cx dx si di bp sp ip al ah bl bh cl ch dl dh sil dil bpl '
            'spl cs ds es fs gs ss eflags rflags cr0 cr2 cr3 cr4 lr pc fp xzr '
            'wzr cpsr spsr zero ra gp tp'
        .split(' '),
    _regBit,
  ),
  (
    'byte word dword qword tword ptr offset short near far rel'.split(' '),
    _constBit,
  ),
]);

final class _AssemblyLexer extends Lexer {
  const _AssemblyLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && !s.isBalancedGuest && s.indexOf('/*') < 0) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    if (!state.isRoot && !_closeComment(s)) {
      return state;
    }
    var statement = true;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _semicolon ||
          c == _slash && next == _slash ||
          c == _at && _afterBlank(s) && _commentAt(next)) {
        s.emitRest(TokenKind.comment);
      } else if (c == _hash && _startsComment(s)) {
        s.emitRest(TokenKind.comment);
      } else if (c == _slash && next == _star) {
        s.emitLength(TokenKind.comment, 2);
        if (!_closeComment(s)) {
          return s.states.state(_inComment);
        }
      } else if (c == _doubleQuote || c == _quote) {
        _string(s, c);
      } else if (c == _dot && isIdentStartUnit(next)) {
        final end = _scanSymbolPart(s, s.pos);
        if (s.startsWithAt(':', end)) {
          s.emit(TokenKind.function, end + 1);
        } else {
          s.emit(TokenKind.macro, end);
          statement = false;
        }
      } else if (c == 0x25 && isIdentStartUnit(next)) {
        s.emit(TokenKind.variable, s.scanIdentifier(s.pos + 1));
        statement = false;
      } else if ((c == _dollar || c == _hash) && _startsNumber(s, s.pos + 1)) {
        s.emit(TokenKind.number, _immediateEnd(s));
        statement = false;
      } else if (isDigitUnit(c)) {
        final end = s.numberEnd();
        if (s.startsWithAt(':', end)) {
          s.emit(TokenKind.function, end + 1);
        } else {
          s.emit(TokenKind.number, end);
          statement = false;
        }
      } else if (isIdentStartUnit(c)) {
        statement = _name(s, statement);
      } else if (c == _at) {
        s.emit(TokenKind.annotation, s.scanIdentifier(s.pos + 1));
      } else if (c == 0x2C ||
          c == 0x28 ||
          c == 0x29 ||
          c == 0x5B ||
          c == 0x5D ||
          c == 0x7B ||
          c == 0x7D ||
          c == 0x3A) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return StateId.root;
  }

  bool _name(TokenScanner s, bool statement) {
    final start = s.pos;
    final end = _scanSymbolPart(s, start);
    if (s.startsWithAt(':', end) && !s.startsWithAt('::', end)) {
      s.emit(TokenKind.function, end + 1);
      return true;
    }
    final TokenKind kind;
    if (statement) {
      kind = TokenKind.keyword;
    } else {
      final tag = s.lookupRange(_words, start, end);
      if ((tag & _regBit) != 0 || _isNumbered(s, start, end)) {
        kind = TokenKind.variable;
      } else if ((tag & _constBit) != 0) {
        kind = TokenKind.type;
      } else {
        kind = TokenKind.plain;
      }
    }
    s.emit(kind, end);
    return false;
  }

  void _string(TokenScanner s, int quote) {
    s.emitLength(TokenKind.string, 1);
    while (!s.atEnd) {
      s.emit(TokenKind.string, s.scanUntil2(quote, _backslash));
      if (s.current == quote) {
        s.emitLength(TokenKind.string, 1);
        return;
      }
      if (!s.atEnd) {
        s.emit(TokenKind.escape, s.characterEnd(s.pos + 1));
      }
    }
  }

  bool _startsComment(TokenScanner s) {
    if (s.skipBlanks(0) == s.pos) {
      return true;
    }
    final next = s.peek(1);
    return next == -1 || isBlankUnit(next) || next == _hash;
  }

  static bool _commentAt(int next) =>
      next == -1 || isBlankUnit(next) || next == _at;

  static bool _afterBlank(TokenScanner s) {
    final before = s.peek(-1);
    return before == -1 || isBlankUnit(before);
  }

  static bool _startsNumber(TokenScanner s, int at) {
    var i = at;
    if (i < s.length && (s.unitAt(i) == 0x2D || s.unitAt(i) == 0x2B)) {
      i++;
    }
    return i < s.length && isDigitUnit(s.unitAt(i));
  }

  int _immediateEnd(TokenScanner s) {
    var i = s.pos + 1;
    if (s.unitAt(i) == 0x2D || s.unitAt(i) == 0x2B) {
      i++;
    }
    return s.scanIdentifier(i);
  }

  /// Zero-substring check for numbered registers (`r0`..`r31`, `r8d`, `xmm7`,
  /// `ymm1`, `zmm0`, `mm0`, `st0`, `cr0`, `x30`, `w1`, `a0`, `t3`, etc.).
  static bool _isNumbered(TokenScanner s, int from, int to) {
    var i = from;
    while (i < to && !isDigitUnit(s.unitAt(i))) {
      i++;
    }
    final letters = i - from;
    if (letters == 0 || letters > 3 || to - i > 2 || i == to) {
      return false;
    }
    var isR = false;
    if (letters == 1) {
      final c0 = foldAscii(s.unitAt(from));
      isR = c0 == 0x72;
      if (!_isSingleRegLetter(c0)) {
        return false;
      }
    } else if (letters == 2) {
      final c0 = foldAscii(s.unitAt(from));
      final c1 = foldAscii(s.unitAt(from + 1));
      final ok =
          (c0 == 0x6D && c1 == 0x6D) || // mm
          (c0 == 0x73 && c1 == 0x74) || // st
          (c0 == 0x63 && c1 == 0x72); // cr
      if (!ok) {
        return false;
      }
    } else {
      final c0 = foldAscii(s.unitAt(from));
      final c1 = foldAscii(s.unitAt(from + 1));
      final c2 = foldAscii(s.unitAt(from + 2));
      if (c1 != 0x6D ||
          c2 != 0x6D ||
          (c0 != 0x78 && c0 != 0x79 && c0 != 0x7A)) {
        return false;
      }
    }
    for (var j = i; j < to; j++) {
      if (!isDigitUnit(s.unitAt(j))) {
        final u = s.unitAt(j);
        return isR && j == to - 1 && (u == 0x64 || u == 0x77 || u == 0x62);
      }
    }
    return true;
  }

  static bool _isSingleRegLetter(int c) => switch (c) {
    0x72 || 0x78 || 0x77 || 0x76 || 0x71 || 0x64 => true, // r x w v q d
    0x73 || 0x62 || 0x68 || 0x61 || 0x74 || 0x66 => true, // s b h a t f
    0x6B => true, // k
    _ => false,
  };
}

int _scanSymbolPart(TokenScanner s, int from) {
  final len = s.length;
  var i = from;
  while (i < len) {
    final u = s.unitAt(i);
    if (!isIdentPartUnit(u) && u != _dot && u != _dollar) {
      break;
    }
    i++;
  }
  return i;
}

bool _closeComment(TokenScanner s) {
  final close = s.indexOf('*/');
  s.emit(TokenKind.comment, close < 0 ? s.length : close + 2);
  return close >= 0;
}

const _semicolon = 0x3B;
const _slash = 0x2F;
const _star = 0x2A;
const _at = 0x40;
const _hash = 0x23;
const _dollar = 0x24;
const _dot = 0x2E;
const _quote = 0x27;
const _doubleQuote = 0x22;
const _backslash = 0x5C;
