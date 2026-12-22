/// Shared zero-allocation helper routines for language lexers.
library;

import 'ascii.dart';
import 'char_table.dart';
import 'scanner.dart';
import 'state_table.dart';
import 'token.dart';

/// Scans up to [maxDigits] ASCII hexadecimal digits starting at [from].
@pragma('vm:prefer-inline')
int scanHexUpTo(TokenScanner s, int from, int maxDigits) {
  final end = s.scanFlags(charHex, from);
  return end - from > maxDigits ? from + maxDigits : end;
}

/// Scans up to [maxDigits] ASCII octal digits starting at [from].
@pragma('vm:prefer-inline')
int scanOctalUpTo(TokenScanner s, int from, int maxDigits) {
  final end = s.scanFlags(charOctal, from);
  return end - from > maxDigits ? from + maxDigits : end;
}

/// Scans a dot-separated identifier path (for example `@a.b.c`) starting at
/// [from].
@pragma('vm:prefer-inline')
int scanDottedIdent(
  TokenScanner s,
  int from, {
  bool allowDollar = false,
}) {
  var end = allowDollar ? s.scanDollarIdentifier(from) : s.scanIdentifier(from);
  final len = s.length;
  while (end > from && end + 1 < len && s.unitAt(end) == chDot) {
    final next = s.unitAt(end + 1);
    final starts = allowDollar
        ? (next >= 0 && next < 128
              ? (asciiFlags[next] & charDollarIdentStart) != 0
              : next >= 0x80)
        : isIdentStartUnit(next);
    if (!starts) {
      break;
    }
    end = allowDollar
        ? s.scanDollarIdentifier(end + 1)
        : s.scanIdentifier(end + 1);
  }
  return end;
}

/// Whether `<...>` starting at [openLessPos] looks like a generic argument list
/// immediately followed by `(` within [lookahead] code units.
bool hasGenericAngleCall(
  TokenScanner s,
  int openLessPos, {
  int lookahead = 128,
}) {
  var depth = 0;
  final len = s.length;
  final limit = openLessPos + lookahead < len ? openLessPos + lookahead : len;
  for (var i = openLessPos; i < limit; i++) {
    final u = s.unitAt(i);
    if (u == chLess) {
      depth++;
    } else if (u == chGreater) {
      if (--depth == 0) {
        final j = s.skipBlanks(i + 1);
        return j < len && s.unitAt(j) == chOpenParen;
      }
    } else if (u == chSemicolon ||
        u == chOpenBrace ||
        u == chCloseBrace ||
        u == chDoubleQuote ||
        u == chQuote) {
      return false;
    }
  }
  return false;
}

/// Advances inside a nested `/* ... */` block comment where `frame.flags`
/// encodes `(depth << 1) | docBit` using `scanUntil2` and clamping depth to
/// [StateTable.maxDepth].
LexStateNode? scanNestedSlashStarComment(
  TokenScanner s,
  LexStateNode frame,
) {
  final doc = frame.flags & 1;
  final kind = doc == 1 ? TokenKind.docComment : TokenKind.comment;
  var depth = frame.flags >> 1;
  final len = s.length;
  var i = s.pos;
  while (i < len) {
    final at = s.scanUntil2(chSlash, chStar, i);
    if (at >= len) {
      i = len;
      break;
    }
    final c = s.unitAt(at);
    if (c == chSlash && at + 1 < len && s.unitAt(at + 1) == chStar) {
      depth++;
      i = at + 2;
    } else if (c == chStar && at + 1 < len && s.unitAt(at + 1) == chSlash) {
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
  final nextFlags = (clamped << 1) | doc;
  return nextFlags == frame.flags ? frame : frame.withFlags(nextFlags);
}
