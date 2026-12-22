/// Unified diff language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';

/// Unified diffs (`diff -u`, `git diff`): file headers, hunk headers parsed
/// without `RegExp`, and inserted/deleted/context lines tracked using strictly
/// 30-bit JS-safe packed hunk counters (`((old & 0x7FFF) << 15) | (now &
/// 0x7FFF)`).
const diffLanguage = Language(
  name: 'diff',
  aliases: ['patch'],
  extensions: ['diff', 'patch'],
  lexer: _DiffLexer(),
);

const _headers = [
  'diff ', 'index ', 'Index: ', '=====', '--- ', '+++ ', 'new file mode', //
  'deleted file mode', 'old mode', 'new mode', 'similarity index',
  'dissimilarity index', 'rename from', 'rename to', 'copy from', 'copy to',
  'Binary files ',
];

const _counterMask = 0x7FFF;

/// Parses `@@ -a[,b] +c[,d] @@` at offset `0` without `RegExp`.
///
/// Returns `(endOffset, oldCount, newCount)` when matched, or `null`.
(int, int, int)? _parseCountedHunk(TokenScanner s) {
  if (!s.startsWithAt('@@ -', 0)) {
    return null;
  }
  final len = s.length;
  var i = 4;
  i = _skipDigits(s, i, 9);
  if (i < 0) {
    return null;
  }
  var oldCount = 1;
  if (i < len && s.unitAt(i) == _comma) {
    final parsed = _parseDigits(s, i + 1, 9);
    if (parsed == null) {
      return null;
    }
    i = parsed.$1;
    oldCount = parsed.$2;
  }
  if (!s.startsWithAt(' +', i)) {
    return null;
  }
  i = _skipDigits(s, i + 2, 9);
  if (i < 0) {
    return null;
  }
  var newCount = 1;
  if (i < len && s.unitAt(i) == _comma) {
    final parsed = _parseDigits(s, i + 1, 9);
    if (parsed == null) {
      return null;
    }
    i = parsed.$1;
    newCount = parsed.$2;
  }
  if (!s.startsWithAt(' @@', i)) {
    return null;
  }
  return (i + 3, oldCount, newCount);
}

int _skipDigits(TokenScanner s, int from, int maxDigits) {
  final len = s.length;
  var i = from;
  while (i < len && i - from < maxDigits && isDigitUnit(s.unitAt(i))) {
    i++;
  }
  return i == from ? -1 : i;
}

(int, int)? _parseDigits(TokenScanner s, int from, int maxDigits) {
  final len = s.length;
  var i = from;
  var value = 0;
  while (i < len && i - from < maxDigits && isDigitUnit(s.unitAt(i))) {
    value = value * 10 + (s.unitAt(i) - 0x30);
    i++;
  }
  return i == from ? null : (i, value);
}

int _rangeEnd(TokenScanner s) {
  final len = s.length;
  var n = 0;
  while (n < len && s.unitAt(n) == _at) {
    n++;
  }
  if (n < 2) {
    return -1;
  }
  var j = n;
  while (j < len && s.unitAt(j) != _at) {
    j++;
  }
  var count = 0;
  while (j + count < len && count < n && s.unitAt(j + count) == _at) {
    count++;
  }
  if (count == n) {
    return j + n;
  }
  for (var k = n - 1; k >= 2; k--) {
    if (n - k >= k) {
      return 2 * k;
    }
  }
  return -1;
}

final class _DiffLexer extends Lexer {
  const _DiffLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    final c = s.current;
    final node = s.states[state];
    if (node != null) {
      final old = (node.flags >>> 15) & _counterMask;
      final now = node.flags & _counterMask;
      final left = switch (c) {
        _space || -1 when old > 0 && now > 0 => (old - 1, now - 1),
        _minus when old > 0 => (old - 1, now),
        _plus when now > 0 => (old, now - 1),
        _backslash => (old, now),
        _ => null,
      };
      if (left != null) {
        return left.$1 == 0 && left.$2 == 0
            ? StateId.root
            : _hunk(s, left.$1, left.$2);
      }
    }
    if (c == _at) {
      final counted = _parseCountedHunk(s);
      if (counted != null) {
        final old = counted.$2;
        final now = counted.$3;
        return old == 0 && now == 0 ? StateId.root : _hunk(s, old, now);
      }
    }
    return StateId.root;
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final c = s.current;
    final node = s.states[state];
    if (node != null) {
      final old = (node.flags >>> 15) & _counterMask;
      final now = node.flags & _counterMask;
      final left = switch (c) {
        _space || -1 when old > 0 && now > 0 => (old - 1, now - 1),
        _minus when old > 0 => (old - 1, now),
        _plus when now > 0 => (old, now - 1),
        _backslash => (old, now),
        _ => null,
      };
      if (left != null) {
        s.emitRest(_kindOf(c));
        return left.$1 == 0 && left.$2 == 0
            ? StateId.root
            : _hunk(s, left.$1, left.$2);
      }
    }
    if (c == _at) {
      final counted = _parseCountedHunk(s);
      final end = counted != null ? counted.$1 : _rangeEnd(s);
      s
        ..emit(TokenKind.heading, end < 0 ? s.length : end)
        ..emitRest(TokenKind.plain);
      if (counted != null) {
        final old = counted.$2;
        final now = counted.$3;
        return old == 0 && now == 0 ? StateId.root : _hunk(s, old, now);
      }
      return StateId.root;
    }
    var isHeader = false;
    for (var i = 0; i < _headers.length; i++) {
      if (s.startsWithAt(_headers[i], 0)) {
        isHeader = true;
        break;
      }
    }
    s.emitRest(isHeader ? TokenKind.heading : _kindOf(c));
    return StateId.root;
  }

  StateId _hunk(TokenScanner s, int old, int now) {
    final clampedOld = old > _counterMask ? _counterMask : old;
    final clampedNow = now > _counterMask ? _counterMask : now;
    return s.states.state(0, flags: (clampedOld << 15) | clampedNow);
  }
}

TokenKind _kindOf(int unit) => switch (unit) {
  _minus => TokenKind.deleted,
  _plus => TokenKind.inserted,
  _backslash => TokenKind.comment,
  _ => TokenKind.plain,
};

const _space = 0x20;
const _minus = 0x2D;
const _plus = 0x2B;
const _comma = 0x2C;
const _backslash = 0x5C;
const _at = 0x40;
