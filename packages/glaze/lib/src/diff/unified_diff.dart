/// Zero-`RegExp` unified diff parser and dual-stream syntax highlighter.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../engine/highlighted.dart';
import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/registry.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../source/line_index.dart';

/// Classification of one line inside a [UnifiedDiff].
enum DiffLineKind {
  /// File header metadata (`diff --git`, `index`, `---`, `+++`, mode lines).
  header,

  /// Hunk header line (`@@ -a,b +c,d @@`).
  hunk,

  /// Unchanged context line present in both old and new files.
  context,

  /// Line inserted in the new file.
  added,

  /// Line removed from the old file.
  removed,

  /// Patch metadata note such as `\ No newline at end of file`.
  meta,
}

const _maxIntralineLength = 2048;

/// Parsed unified diff pairing per-line kinds, dual old/new line numbers,
/// bounded intraline change spans, and a target-language [Highlighted]
/// snapshot.
final class UnifiedDiff {
  UnifiedDiff._(
    this.language,
    this.oldPath,
    this.newPath,
    this.highlighted,
    this._kinds,
    this._oldLines,
    this._newLines,
    this._changeStarts,
    this._changeEnds,
  );

  /// Parses a unified diff [patch] without regular expressions.
  ///
  /// When [language] is omitted, it is resolved from [path], then the `+++`
  /// new file path, then the `---` old file path via [registry]
  /// ([LanguageRegistry.standard] by default), falling back to
  /// [Language.plain].
  ///
  /// When [stripPrefixes] is `true` (the default), the single leading `' '`,
  /// `'+'`, or `'-'` marker is stripped from hunk body lines in [highlighted].
  /// When [intraline] is `true`, paired removed/added runs compute bounded
  /// changed UTF-16 spans accessible via [changeSpanOf].
  factory UnifiedDiff.parse(
    String patch, {
    Language? language,
    String? path,
    LanguageRegistry? registry,
    bool stripPrefixes = true,
    bool intraline = true,
  }) {
    final reg = registry ?? LanguageRegistry.standard;
    final rawStarts = indexStringLines(patch);
    final lineCount = rawStarts.length - 1;
    final kinds = Uint8List(lineCount);
    final oldLines = Int32List(lineCount)..fillRange(0, lineCount, -1);
    final newLines = Int32List(lineCount)..fillRange(0, lineCount, -1);
    final changeStarts = Int32List(lineCount)..fillRange(0, lineCount, -1);
    final changeEnds = Int32List(lineCount)..fillRange(0, lineCount, -1);
    final lineLangs = List<Language?>.filled(lineCount, null);

    final explicitLang = language ?? (path != null ? reg.byFile(path) : null);
    var firstResolved = explicitLang;
    String? firstOldPath;
    String? firstNewPath;
    var pathsKnown = false;
    var inFile = false;
    var indexLine = -1;
    String? curOldPath;
    String? curNewPath;
    var curLang = explicitLang ?? Language.plain;
    var fileLangHeaderStart = 0;
    var inHeaderBlock = false;

    var oldLine = 0;
    var newLine = 0;
    var oldLeft = 0;
    var newLeft = 0;
    var inHunk = false;

    final out = StringBuffer();
    final dispStarts = Int32List(lineCount + 1);
    final dispEnds = Int32List(lineCount);

    void applyFileLang(int upToExclusive) {
      if (explicitLang == null) {
        final np = curNewPath;
        final op = curOldPath;
        final chosen =
            (np != null ? reg.byFile(np) : null) ??
            (op != null ? reg.byFile(op) : null) ??
            Language.plain;
        curLang = chosen;
        firstResolved ??= chosen == Language.plain ? null : chosen;
      }
      for (var k = fileLangHeaderStart; k < upToExclusive; k++) {
        lineLangs[k] = curLang;
      }
    }

    for (var i = 0; i < lineCount; i++) {
      final rawStart = rawStarts[i];
      var rawEnd = rawStarts[i + 1] - 1;
      if (rawEnd > rawStart && patch.codeUnitAt(rawEnd - 1) == chCr) {
        rawEnd--;
      }
      final rawLen = rawEnd - rawStart;
      final first = rawLen > 0 ? patch.codeUnitAt(rawStart) : -1;

      DiffLineKind kind;
      var strip = 0;
      if (inHunk && (oldLeft > 0 || newLeft > 0)) {
        if (first == chMinus) {
          kind = DiffLineKind.removed;
          oldLines[i] = oldLine++;
          if (oldLeft > 0) {
            oldLeft--;
          }
          strip = stripPrefixes ? 1 : 0;
        } else if (first == chPlus) {
          kind = DiffLineKind.added;
          newLines[i] = newLine++;
          if (newLeft > 0) {
            newLeft--;
          }
          strip = stripPrefixes ? 1 : 0;
        } else if (first == chBackslash) {
          kind = DiffLineKind.meta;
        } else if (first == chSpace || rawLen == 0) {
          kind = DiffLineKind.context;
          oldLines[i] = oldLine++;
          newLines[i] = newLine++;
          if (oldLeft > 0) {
            oldLeft--;
          }
          if (newLeft > 0) {
            newLeft--;
          }
          strip = stripPrefixes && rawLen > 0 ? 1 : 0;
        } else {
          inHunk = false;
          oldLeft = 0;
          newLeft = 0;
          kind = _classifyOutsideHunk(patch, rawStart, rawEnd);
        }
      } else {
        inHunk = false;
        kind = _classifyOutsideHunk(patch, rawStart, rawEnd);
      }

      if (kind == DiffLineKind.hunk) {
        final parsed = _parseHunkHeader(patch, rawStart, rawEnd);
        if (parsed != null) {
          oldLine = parsed.oldStart;
          oldLeft = parsed.oldCount;
          newLine = parsed.newStart;
          newLeft = parsed.newCount;
          inHunk = true;
        }
        if (inHeaderBlock) {
          applyFileLang(i);
          inHeaderBlock = false;
        }
        lineLangs[i] = curLang;
      } else if (kind == DiffLineKind.header) {
        final isGit = _startsWith(patch, rawStart, rawEnd, 'diff --git ');
        final isIndex = _startsWith(patch, rawStart, rawEnd, 'Index: ');
        final startsNewFile =
            !inHeaderBlock ||
            isGit ||
            isIndex ||
            (_startsWith(patch, rawStart, rawEnd, '--- ') &&
                (curOldPath != null || curNewPath != null));
        if (isGit || isIndex) {
          // Subversion writes both lines for one file, with a rule between.
          if (inFile && !(isGit && indexLine >= 0 && i - indexLine <= 2)) {
            pathsKnown = true;
          }
          inFile = true;
          indexLine = isIndex ? i : -1;
        } else if (_isBinaryNote(patch, rawStart, rawEnd)) {
          pathsKnown = true;
        }
        if (startsNewFile) {
          if (inHeaderBlock) {
            applyFileLang(i);
          }
          inHeaderBlock = true;
          fileLangHeaderStart = i;
          curOldPath = null;
          curNewPath = null;
        }
        if (_startsWith(patch, rawStart, rawEnd, '--- ')) {
          curOldPath = _extractDiffPath(patch, rawStart + 4, rawEnd, 'a/');
          if (!pathsKnown) {
            firstOldPath = curOldPath;
          }
        } else if (_startsWith(patch, rawStart, rawEnd, '+++ ')) {
          curNewPath = _extractDiffPath(patch, rawStart + 4, rawEnd, 'b/');
          if (!pathsKnown) {
            // Both of one file: null stands for `/dev/null`.
            firstNewPath = curNewPath;
            pathsKnown = true;
          }
        }
        lineLangs[i] = curLang;
      } else {
        lineLangs[i] = curLang;
      }

      kinds[i] = kind.index;
      final dStart = out.length;
      dispStarts[i] = dStart;
      if (rawStart + strip < rawEnd) {
        out.write(patch.substring(rawStart + strip, rawEnd));
      }
      dispEnds[i] = out.length;
      if (i + 1 < lineCount) {
        out.writeCharCode(chLf);
      }
    }
    if (inHeaderBlock) {
      applyFileLang(lineCount);
    }
    dispStarts[lineCount] = out.length + 1;
    final display = out.toString();

    if (intraline) {
      _computeIntraline(
        display,
        dispStarts,
        dispEnds,
        kinds,
        changeStarts,
        changeEnds,
        prefixOffset: stripPrefixes ? 0 : 1,
      );
    }

    final resolved = firstResolved ?? Language.plain;
    final highlighted = _highlightDiff(
      display,
      dispStarts,
      dispEnds,
      kinds,
      lineLangs,
      resolved,
      registry: reg,
    );

    return UnifiedDiff._(
      resolved,
      firstOldPath,
      firstNewPath,
      highlighted,
      kinds,
      oldLines,
      newLines,
      changeStarts,
      changeEnds,
    );
  }

  /// Target language resolved for this diff (or [Language.plain]).
  final Language language;

  /// Old path of the first file in this diff, or `null` when that file is new
  /// or has no `---` header.
  final String? oldPath;

  /// New path of the first file in this diff, or `null` when that file is
  /// deleted or has no `+++` header.
  final String? newPath;

  /// Syntax-highlighted snapshot of the diff lines.
  final Highlighted highlighted;

  final Uint8List _kinds;
  final Int32List _oldLines;
  final Int32List _newLines;
  final Int32List _changeStarts;
  final Int32List _changeEnds;

  /// Largest number that [oldLineNumber] and [newLineNumber] give for any line
  /// of this diff, or 0 when no line has one.
  late final int maxLineNumber = _maxOf(_newLines, _maxOf(_oldLines, 0));

  static int _maxOf(Int32List numbers, int least) {
    var most = least;
    for (final number in numbers) {
      if (number > most) {
        most = number;
      }
    }
    return most;
  }

  /// Total number of lines in this diff.
  int get lineCount => _kinds.length;

  /// Classification of 0-based [line].
  DiffLineKind kindOf(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    return DiffLineKind.values[_kinds[line]];
  }

  /// 1-based line number in the old file, or `null` if not applicable.
  int? oldLineNumber(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    final n = _oldLines[line];
    return n < 0 ? null : n;
  }

  /// 1-based line number in the new file, or `null` if not applicable.
  int? newLineNumber(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    final n = _newLines[line];
    return n < 0 ? null : n;
  }

  /// Changed UTF-16 span `[start, end)` within [line], or `null` if none.
  ({int start, int end})? changeSpanOf(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    final start = _changeStarts[line];
    if (start < 0) {
      return null;
    }
    return (start: start, end: _changeEnds[line]);
  }
}

DiffLineKind _classifyOutsideHunk(String s, int start, int end) {
  if (_startsWith(s, start, end, '@@ ')) {
    return DiffLineKind.hunk;
  }
  if (_startsWith(s, start, end, 'diff --git ') ||
      _startsWith(s, start, end, 'Index: ') ||
      _startsWith(s, start, end, '===') ||
      _startsWith(s, start, end, 'index ') ||
      _startsWith(s, start, end, '--- ') ||
      _startsWith(s, start, end, '+++ ') ||
      _startsWith(s, start, end, 'new file mode ') ||
      _startsWith(s, start, end, 'deleted file mode ') ||
      _startsWith(s, start, end, 'old mode ') ||
      _startsWith(s, start, end, 'new mode ') ||
      _startsWith(s, start, end, 'similarity index ') ||
      _startsWith(s, start, end, 'rename from ') ||
      _startsWith(s, start, end, 'rename to ') ||
      _startsWith(s, start, end, 'Binary files ')) {
    return DiffLineKind.header;
  }
  if (end > start && s.codeUnitAt(start) == chBackslash) {
    return DiffLineKind.meta;
  }
  return DiffLineKind.header;
}

/// Whether the line is `Binary files a and b differ`.
bool _isBinaryNote(String s, int start, int end) =>
    _startsWith(s, start, end, 'Binary files ') &&
    _startsWith(s, end - 7, end, ' differ');

bool _startsWith(String s, int start, int end, String prefix) {
  final n = prefix.length;
  if (end - start < n) {
    return false;
  }
  for (var i = 0; i < n; i++) {
    if (s.codeUnitAt(start + i) != prefix.codeUnitAt(i)) {
      return false;
    }
  }
  return true;
}

String? _extractDiffPath(String s, int start, int end, String stripPrefix) {
  var from = start;
  while (from < end && s.codeUnitAt(from) == chSpace) {
    from++;
  }
  String rawPath;
  if (from < end && s.codeUnitAt(from) == chDoubleQuote) {
    final buf = StringBuffer();
    final utf8Bytes = <int>[];
    void flushBytes() {
      if (utf8Bytes.isNotEmpty) {
        buf.write(utf8.decode(utf8Bytes, allowMalformed: true));
        utf8Bytes.clear();
      }
    }

    var i = from + 1;
    while (i < end) {
      final u = s.codeUnitAt(i);
      if (u == chDoubleQuote) {
        break;
      }
      if (u == chBackslash && i + 1 < end) {
        final next = s.codeUnitAt(i + 1);
        if (next >= chZero && next <= 0x37) {
          var val = 0;
          var count = 0;
          i++;
          while (i < end && count < 3) {
            final d = s.codeUnitAt(i);
            if (d < chZero || d > 0x37) {
              break;
            }
            val = (val << 3) + (d - chZero);
            i++;
            count++;
          }
          utf8Bytes.add(val & 0xFF);
          continue;
        }
        flushBytes();
        switch (next) {
          case 0x6E:
            buf.writeCharCode(chLf);
          case 0x74:
            buf.writeCharCode(chTab);
          case 0x72:
            buf.writeCharCode(chCr);
          case 0x61:
            buf.writeCharCode(0x07);
          case 0x62:
            buf.writeCharCode(0x08);
          case 0x66:
            buf.writeCharCode(0x0C);
          case 0x76:
            buf.writeCharCode(0x0B);
          default:
            buf.writeCharCode(next);
        }
        i += 2;
        continue;
      }
      flushBytes();
      buf.writeCharCode(u);
      i++;
    }
    flushBytes();
    rawPath = buf.toString();
  } else {
    var stop = from;
    while (stop < end && s.codeUnitAt(stop) != chTab) {
      stop++;
    }
    rawPath = s.substring(from, stop);
  }
  if (rawPath == '/dev/null') {
    return null;
  }
  if (rawPath.startsWith(stripPrefix)) {
    rawPath = rawPath.substring(stripPrefix.length);
  }
  return rawPath.isEmpty ? null : rawPath;
}

({int oldStart, int oldCount, int newStart, int newCount})? _parseHunkHeader(
  String s,
  int start,
  int end,
) {
  if (!_startsWith(s, start, end, '@@ -')) {
    return null;
  }
  var i = start + 4;
  final oldStartRes = _readInt(s, i, end);
  if (oldStartRes == null) {
    return null;
  }
  final oldStart = oldStartRes.$1;
  i = oldStartRes.$2;
  var oldCount = 1;
  if (i < end && s.codeUnitAt(i) == chComma) {
    final c = _readInt(s, i + 1, end);
    if (c == null) {
      return null;
    }
    oldCount = c.$1;
    i = c.$2;
  }
  if (i + 1 >= end ||
      s.codeUnitAt(i) != chSpace ||
      s.codeUnitAt(i + 1) != chPlus) {
    return null;
  }
  i += 2;
  final newStartRes = _readInt(s, i, end);
  if (newStartRes == null) {
    return null;
  }
  final newStart = newStartRes.$1;
  i = newStartRes.$2;
  var newCount = 1;
  if (i < end && s.codeUnitAt(i) == chComma) {
    final c = _readInt(s, i + 1, end);
    if (c == null) {
      return null;
    }
    newCount = c.$1;
  }
  return (
    oldStart: oldStart,
    oldCount: oldCount,
    newStart: newStart,
    newCount: newCount,
  );
}

(int, int)? _readInt(String s, int from, int end) {
  var i = from;
  var value = 0;
  while (i < end && isDigitUnit(s.codeUnitAt(i))) {
    value = value * 10 + (s.codeUnitAt(i) - chZero);
    i++;
  }
  return i == from ? null : (value, i);
}

void _computeIntraline(
  String text,
  Int32List starts,
  Int32List ends,
  Uint8List kinds,
  Int32List changeStarts,
  Int32List changeEnds, {
  required int prefixOffset,
}) {
  final lineCount = kinds.length;
  var i = 0;
  while (i < lineCount) {
    if (kinds[i] != DiffLineKind.removed.index) {
      i++;
      continue;
    }
    final r0 = i;
    while (i < lineCount && kinds[i] == DiffLineKind.removed.index) {
      i++;
    }
    final r1 = i;
    while (i < lineCount && kinds[i] == DiffLineKind.meta.index) {
      i++;
    }
    final a0 = i;
    while (i < lineCount && kinds[i] == DiffLineKind.added.index) {
      i++;
    }
    final a1 = i;
    final pairs = (r1 - r0) < (a1 - a0) ? (r1 - r0) : (a1 - a0);
    for (var k = 0; k < pairs; k++) {
      final ri = r0 + k;
      final ai = a0 + k;
      final rStart = starts[ri] + prefixOffset;
      final rEnd = ends[ri];
      final aStart = starts[ai] + prefixOffset;
      final aEnd = ends[ai];
      if (rStart > rEnd || aStart > aEnd) {
        continue;
      }
      final rLen = rEnd - rStart;
      final aLen = aEnd - aStart;
      if (rLen > _maxIntralineLength || aLen > _maxIntralineLength) {
        continue;
      }
      final minLen = rLen < aLen ? rLen : aLen;
      var prefix = 0;
      while (prefix < minLen &&
          text.codeUnitAt(rStart + prefix) ==
              text.codeUnitAt(aStart + prefix)) {
        prefix++;
      }
      // Do not split a UTF-16 surrogate pair at the prefix boundary.
      if (prefix > 0 &&
          prefix < minLen &&
          _isLowSurrogate(text.codeUnitAt(rStart + prefix)) &&
          _isHighSurrogate(text.codeUnitAt(rStart + prefix - 1))) {
        prefix--;
      }
      var suffix = 0;
      final maxSuffix = minLen - prefix;
      while (suffix < maxSuffix &&
          text.codeUnitAt(rEnd - 1 - suffix) ==
              text.codeUnitAt(aEnd - 1 - suffix)) {
        suffix++;
      }
      if (suffix > 0 &&
          suffix < maxSuffix &&
          _isHighSurrogate(text.codeUnitAt(rEnd - suffix - 1)) &&
          _isLowSurrogate(text.codeUnitAt(rEnd - suffix))) {
        suffix--;
      }
      if (prefix == 0 && suffix == 0) {
        continue;
      }
      final rMidEnd = rLen - suffix;
      final aMidEnd = aLen - suffix;
      if (prefix < rMidEnd) {
        changeStarts[ri] = prefixOffset + prefix;
        changeEnds[ri] = prefixOffset + rMidEnd;
      }
      if (prefix < aMidEnd) {
        changeStarts[ai] = prefixOffset + prefix;
        changeEnds[ai] = prefixOffset + aMidEnd;
      }
    }
  }
}

bool _isHighSurrogate(int unit) => (unit & 0xFC00) == 0xD800;

bool _isLowSurrogate(int unit) => (unit & 0xFC00) == 0xDC00;

Highlighted _highlightDiff(
  String display,
  Int32List lineStarts,
  Int32List lineEnds,
  Uint8List kinds,
  List<Language?> lineLangs,
  Language defaultLang, {
  required LanguageRegistry registry,
}) {
  final lineCount = kinds.length;
  final lineOffsets = Int32List(lineCount + 1);
  final states = StateTable();
  final scanner = TokenScanner('', states, registry);
  final skipScanner = TokenScanner('', states, registry)..skipTokens = true;
  var capacity = lineCount * 8;
  if (capacity < 64) {
    capacity = 64;
  }
  var tokens = Uint32List(capacity);
  var total = 0;
  var oldState = StateId.root;
  var newState = StateId.root;
  final roots = [0, 0];

  for (var i = 0; i < lineCount; i++) {
    lineOffsets[i] = total;
    final start = lineStarts[i];
    final end = lineEnds[i];
    final kind = DiffLineKind.values[kinds[i]];
    final lang = lineLangs[i] ?? defaultLang;
    final lexer = lang.lexer;

    scanner.resetRangeTrusted(display, start, end, first: i == 0);
    if (tokens.length - total >= 64) {
      scanner.bindArena(tokens, total);
    }

    switch (kind) {
      case DiffLineKind.header:
        oldState = StateId.root;
        newState = StateId.root;
        scanner.emitRest(TokenKind.heading);
      case DiffLineKind.hunk:
        oldState = StateId.root;
        newState = StateId.root;
        scanner.emitRest(TokenKind.heading);
      case DiffLineKind.meta:
        scanner.emitRest(TokenKind.comment);
      case DiffLineKind.removed:
        oldState = lexer.lexLine(scanner, oldState);
      case DiffLineKind.added:
        newState = lexer.lexLine(scanner, newState);
      case DiffLineKind.context:
        final prevNew = newState;
        newState = lexer.lexLine(scanner, newState);
        if (oldState == prevNew) {
          oldState = newState;
        } else {
          skipScanner.resetRangeTrusted(display, start, end, first: i == 0);
          oldState = lexer.skipLine(skipScanner, oldState);
        }
    }

    final count = scanner.packedCount;
    if (scanner.isInBoundArena) {
      total += count;
    } else {
      if (total + count > tokens.length) {
        var nextSize = tokens.length * 2;
        while (nextSize < total + count) {
          nextSize *= 2;
        }
        tokens = Uint32List(nextSize)..setRange(0, total, tokens);
      }
      if (count > 0) {
        scanner.copyPackedInto(tokens, total);
        total += count;
      }
    }
    if (states.wantsCollect) {
      roots[0] = oldState.id;
      roots[1] = newState.id;
      states.collect(roots);
      oldState = StateId(roots[0]);
      newState = StateId(roots[1]);
    }
  }
  scanner.unbindArena();
  lineOffsets[lineCount] = total;
  final trimmed = total == 0
      ? Uint32List(0)
      : total >= (tokens.length >> 1)
      ? Uint32List.sublistView(tokens, 0, total)
      : (Uint32List(total)..setRange(0, total, tokens));
  return makeHighlighted(display, lineStarts, lineOffsets, trimmed);
}
