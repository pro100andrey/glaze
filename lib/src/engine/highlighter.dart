/// Lazy incremental highlighter with ping-pong slab arena and flat Clock
/// slot cache: [Highlighter].
library;

import 'dart:typed_data';

import '../kernel/language.dart';
import '../kernel/registry.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../source/checkpoints.dart';
import '../source/editable_source_document.dart';
import '../source/line_source.dart';
import '../source/source_document.dart';

/// Incremental line-by-line syntax highlighter backed by a [LineSource].
///
/// Nothing is lexed up front. Requesting [lineTokens] lexes from the nearest
/// known checkpoint (every [checkpointInterval] lines, or leaf boundaries of
/// an [EditableSourceDocument]). Checkpoint catch-up invokes [Lexer.skipLine]
/// with [TokenScanner.skipTokens] enabled so no token buffers are written.
///
/// Recently accessed line tokens live in a two-generation ping-pong
/// [Uint32List] slab arena indexed by a fixed-size 4-way set-associative Clock
/// slot table built purely from typed arrays. Slab rotation reuses memory with
/// zero allocations, and hits on the warm slab promote into the active slab so
/// visible viewport lines survive repeated rotations without re-lexing.
final class Highlighter {
  /// Creates a lazy highlighter over [lines] in [language].
  ///
  /// When [lines] is an [EditableSourceDocument], leaf checkpoints and edit
  /// notifications are attached automatically until [dispose] is called.
  Highlighter(
    this.language,
    LineSource lines, {
    LanguageRegistry? registry,
    this.checkpointInterval = defaultCheckpointInterval,
    this.cachedLines = defaultCachedLines,
    this.speculateAfter = defaultSpeculateAfter,
    this.onCorrected,
  }) : _lines = lines,
       registry = registry ?? LanguageRegistry.standard {
    final targetSets = cachedLines <= 4 ? 1 : (cachedLines + 3) ~/ 4;
    var sets = 1;
    while (sets < targetSets) {
      sets *= 2;
    }
    final slots = sets * _ways;
    _setMask = sets - 1;
    _slotLine = Int32List(slots)..fillRange(0, slots, -1);
    _slotGen = Int32List(slots);
    _slotOffset = Int32List(slots);
    _slotCount = Int32List(slots);
    _slotStartState = Int32List(slots);
    _slotEndState = Int32List(slots);
    _slotRef = Uint8List(slots);
    _setHand = Uint8List(sets);
    _attach();
  }

  /// Creates a lazy highlighter over a [String] source.
  factory Highlighter.fromString(
    Language language, [
    String text = '',
    LanguageRegistry? registry,
  ]) => Highlighter(
    language,
    SourceDocument.fromString(text),
    registry: registry,
  );

  /// Creates a lazy highlighter over UTF-8 [bytes] without copying them.
  factory Highlighter.fromUtf8(
    Language language,
    Uint8List bytes, {
    LanguageRegistry? registry,
    int checkpointInterval = defaultCheckpointInterval,
    int cachedLines = defaultCachedLines,
    int speculateAfter = defaultSpeculateAfter,
    void Function(int startLine, int endLine)? onCorrected,
  }) => Highlighter(
    language,
    SourceDocument.fromUtf8(bytes),
    registry: registry,
    checkpointInterval: checkpointInterval,
    cachedLines: cachedLines,
    speculateAfter: speculateAfter,
    onCorrected: onCorrected,
  );

  /// Default number of lines between flat checkpoints.
  static const defaultCheckpointInterval = 64;

  /// Default minimum capacity of the flat Clock line-token cache.
  static const defaultCachedLines = 512;

  /// Default checkpoint distance triggering speculative root-state jumps.
  static const defaultSpeculateAfter = 8;

  static const _slabWords = 8192;
  static const int _maxSlabLine = _slabWords ~/ 4;
  static const _ways = 4;
  static const _noLine = 0x3FFFFFFF;
  static const _maxGeneration = 0x3FFFFFFE;
  static const _emptyGen = -1;
  static const _oversizeGen = -2;
  static const _nodeBytes = 144;

  /// Language used to lex lines.
  final Language language;

  /// Registry used when lexing embedded guest languages.
  final LanguageRegistry registry;

  /// Interval between checkpoints for non-tree sources.
  final int checkpointInterval;

  /// Requested capacity of the flat Clock line-token cache.
  final int cachedLines;

  /// Checkpoint distance beyond which [lineTokens] jumps speculatively from
  /// [StateId.root] instead of catching up synchronously.
  final int speculateAfter;

  /// Called with `[startLine, endLine)` when [catchUp] or checkpoint lexing
  /// discovers that a speculative guess was wrong and invalidates cached lines.
  void Function(int startLine, int endLine)? onCorrected;

  LineSource _lines;
  final _states = StateTable();
  late CheckpointStore _store;
  var _known = 1;
  var _barrier = 0;

  // Two-generation ping-pong token slab arena.
  var _activeSlab = Uint32List(_slabWords);
  var _warmSlab = Uint32List(_slabWords);
  var _activeTop = 0;
  var _generation = 1;
  var _warmGen = 0;

  // 4-way set-associative flat Clock cache over packed line slices.
  late final int _setMask;
  late final Int32List _slotLine;
  late final Int32List _slotGen;
  late final Int32List _slotOffset;
  late final Int32List _slotCount;
  late final Int32List _slotStartState;
  late final Int32List _slotEndState;
  late final Uint8List _slotRef;
  late final Uint8List _setHand;
  Map<int, Uint32List>? _oversize;

  // Incremental cursor for sequential reads.
  var _cursor = -1;
  StateId _cursorState = StateId.root;
  var _cursorVerified = false;
  int _unverifiedFrom = _noLine;
  var _dirtyMax = 0;
  var _priorKnown = 0;
  var _editVerifyLine = -1;
  var _editPriorEndState = -1;

  // Lazily allocated map of checkpoint index -> guessed StateId.
  Map<int, int>? _guesses;

  late final _scanner = TokenScanner('', _states, registry);
  late final _walker = TokenScanner('', _states, registry);
  var _walkerMade = false;

  /// Total number of lines in the source (at least `1`).
  int get lineCount => _lines.lineCount;

  /// Text of line [index] without its line break.
  String line(int index) => _lines.line(index);

  /// Length of line [index] in UTF-16 code units.
  int lineLength(int index) => _lines.lineLength(index);

  /// Whether every checkpoint state is known.
  bool get isCaughtUp => _known >= _store.length;

  /// Number of line strings materialized by scanners when lexers accessed
  /// [TokenScanner.line].
  int get linesSliced =>
      _scanner.linesSliced + (_walkerMade ? _walker.linesSliced : 0);

  /// Estimated live bytes retained by slabs, slot cache, scanners, checkpoints,
  /// guesses, and interned state nodes (excluding the source text itself).
  int get retainedBytes {
    var bytes =
        _activeSlab.lengthInBytes +
        _warmSlab.lengthInBytes +
        _slotLine.lengthInBytes +
        _slotGen.lengthInBytes +
        _slotOffset.lengthInBytes +
        _slotCount.lengthInBytes +
        _slotStartState.lengthInBytes +
        _slotEndState.lengthInBytes +
        _slotRef.lengthInBytes +
        _setHand.lengthInBytes +
        _scanner.bufferBytes +
        _store.length * 4 +
        _states.length * _nodeBytes;
    if (_walkerMade) {
      bytes += _walker.bufferBytes;
    }
    final oversize = _oversize;
    if (oversize != null) {
      for (final words in oversize.values) {
        bytes += words.lengthInBytes + 40;
      }
    }
    final guesses = _guesses;
    if (guesses != null) {
      bytes += guesses.length * 40;
    }
    return bytes;
  }

  /// Returns a zero-copy [LineTokens] view for line [index].
  ///
  /// The returned view remains valid while the line stays in the active or warm
  /// slab and is not invalidated by an edit or speculative correction.
  LineTokens lineTokens(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    return _tokensAtSlot(_ensureSlot(index));
  }

  /// Returns the number of explicit packed token words on line [index] without
  /// allocating a [LineTokens] wrapper.
  int lineTokenCount(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    return _slotCount[_ensureSlot(index)];
  }

  /// Visits each token run on line [index] in ascending order without
  /// allocating a [LineTokens] wrapper.
  ///
  /// When [includePlain] is `false` (the default), [TokenKind.plain] runs are
  /// skipped.
  void forEachLineRun(
    int index,
    void Function(int start, int end, TokenKind kind) fn, {
    bool includePlain = false,
  }) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final slot = _ensureSlot(index);
    final gen = _slotGen[slot];
    final count = _slotCount[slot];
    final lineLen = includePlain ? _lines.lineLength(index) : 0;
    if (gen == _emptyGen || count == 0) {
      if (includePlain && lineLen > 0) {
        fn(0, lineLen, TokenKind.plain);
      }
      return;
    }
    final Uint32List arena;
    final int offset;
    if (gen == _oversizeGen) {
      arena = _oversize![index]!;
      offset = 0;
    } else if (gen == _generation) {
      arena = _activeSlab;
      offset = _slotOffset[slot];
    } else {
      arena = _warmSlab;
      offset = _slotOffset[slot];
    }
    var start = 0;
    for (var i = 0; i < count; i++) {
      final word = arena[offset + i];
      final end = word >>> 8;
      final kindIndex = word & 0xFF;
      if (kindIndex != 0 || includePlain) {
        fn(start, end, TokenKind.values[kindIndex]);
      }
      start = end;
    }
    if (includePlain && start < lineLen) {
      fn(start, lineLen, TokenKind.plain);
    }
  }

  /// Visits token runs on line [index] clipped to `[startCol, endCol)` with a
  /// zero-closure [visit] callback and O(log K) binary search for [startCol].
  void visitLineRuns<S>(
    int index,
    S state,
    LineRunVisitor<S> visit, {
    int startCol = 0,
    int? endCol,
    bool includePlain = false,
  }) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final slot = _ensureSlot(index);
    final gen = _slotGen[slot];
    final count = _slotCount[slot];
    final from = startCol < 0 ? 0 : startCol;
    final hasEnd = endCol != null;
    final lineLen = includePlain || hasEnd ? _lines.lineLength(index) : 0;
    final limit = hasEnd && endCol < lineLen ? endCol : lineLen;
    if (hasEnd && limit <= from) {
      return;
    }
    if (gen == _emptyGen || count == 0) {
      if (includePlain && from < limit) {
        visit(state, from, limit, TokenKind.plain);
      }
      return;
    }
    final Uint32List arena;
    final int offset;
    if (gen == _oversizeGen) {
      arena = _oversize![index]!;
      offset = 0;
    } else if (gen == _generation) {
      arena = _activeSlab;
      offset = _slotOffset[slot];
    } else {
      arena = _warmSlab;
      offset = _slotOffset[slot];
    }
    var low = 0;
    if (from > 0) {
      var high = count;
      while (low < high) {
        final mid = (low + high) >>> 1;
        if ((arena[offset + mid] >>> 8) > from) {
          high = mid;
        } else {
          low = mid + 1;
        }
      }
    }
    var pos = low == 0 ? 0 : (arena[offset + low - 1] >>> 8);
    for (var i = low; i < count; i++) {
      final word = arena[offset + i];
      final runEnd = word >>> 8;
      if (hasEnd && pos >= limit) {
        return;
      }
      final kindIndex = word & 0xFF;
      if (kindIndex != 0 || includePlain) {
        final s = pos < from ? from : pos;
        final e = hasEnd && runEnd > limit ? limit : runEnd;
        if (e > s) {
          visit(state, s, e, TokenKind.values[kindIndex]);
        }
      }
      pos = runEnd;
    }
    if (includePlain) {
      final tailStart = pos < from ? from : pos;
      if (tailStart < limit) {
        visit(state, tailStart, limit, TokenKind.plain);
      }
    }
  }

  int _ensureSlot(int index) {
    if (index < _unverifiedFrom) {
      final cached = _lookupSlotIndex(index);
      if (cached >= 0) {
        return cached;
      }
    }
    final checkpoint = _store.indexOf(index);
    var at = _store.lineOf(checkpoint);
    var next = checkpoint;
    StateId state;
    bool verifiedOrigin;
    if (_cursor >= at && _cursor <= index && _cursor <= _unverifiedFrom) {
      if (_cursor > at) {
        next = checkpoint + 1;
      }
      at = _cursor;
      state = _cursorState;
      verifiedOrigin = _cursorVerified;
    } else if (checkpoint < _known) {
      state = StateId(_store[checkpoint]);
      verifiedOrigin = true;
    } else if (checkpoint - _known >= speculateAfter) {
      final guesses = _guesses ??= <int, int>{};
      state = StateId(guesses[checkpoint] ?? 0);
      guesses[checkpoint] = state.id;
      verifiedOrigin = false;
    } else {
      _know(checkpoint);
      state = StateId(_store[checkpoint]);
      verifiedOrigin = true;
    }
    var nextLine = next < _store.length ? _store.lineOf(next) : _noLine;
    final lexer = language.lexer;
    final s = _scanner;
    var targetSlot = -1;
    for (; at <= index; at++) {
      if (at == nextLine) {
        if (next >= _known) {
          if (verifiedOrigin && next == _known) {
            _learn(state);
          } else {
            _guess(next, state);
          }
        }
        next++;
        nextLine = next < _store.length ? _store.lineOf(next) : _noLine;
      }
      final existing = _lookupSlotIndex(at);
      if (existing >= 0 && _slotStartState[existing] == state.id) {
        state = StateId(_slotEndState[existing]);
        if (verifiedOrigin && at == _unverifiedFrom) {
          if (at >= _dirtyMax || at + 1 >= lineCount) {
            _unverifiedFrom = _noLine;
            _dirtyMax = 0;
            _editVerifyLine = -1;
            if (_priorKnown > _known) {
              _known = _priorKnown;
              _barrier = 0;
            }
            _priorKnown = 0;
          } else {
            _unverifiedFrom = at + 1;
          }
        }
        if (at == index) {
          targetSlot = existing;
        }
        continue;
      }
      final inState = state.id;
      _lines.feedScanner(s, at, first: at == 0);
      final boundOffset = _activeSlab.length - _activeTop >= 64
          ? _activeTop
          : -1;
      if (boundOffset >= 0) {
        s.bindArena(_activeSlab, boundOffset);
      }
      state = lexer.lexLine(s, state);
      final stored = _storeSlotIndex(at, s, inState, state.id, boundOffset);
      s.unbindArena();
      if (_unverifiedFrom < _noLine && at + 1 > _dirtyMax) {
        _dirtyMax = at + 1;
      }
      if (verifiedOrigin && at == _unverifiedFrom) {
        if (at == _editVerifyLine && state.id == _editPriorEndState) {
          _unverifiedFrom = _noLine;
          _dirtyMax = 0;
          _editVerifyLine = -1;
          if (_priorKnown > _known) {
            _known = _priorKnown;
            _barrier = 0;
          }
          _priorKnown = 0;
        } else {
          if (at == _editVerifyLine) {
            _editVerifyLine = -1;
            _priorKnown = 0;
          }
          _unverifiedFrom = at + 1;
          if (_unverifiedFrom >= lineCount) {
            _unverifiedFrom = _noLine;
            _dirtyMax = 0;
          }
        }
      }
      if (at == index) {
        targetSlot = stored;
      }
    }
    s.trim();
    _cursor = index + 1;
    _cursorState = state;
    _cursorVerified = verifiedOrigin;
    return targetSlot >= 0 ? targetSlot : _lookupSlotIndex(index);
  }

  /// Materializes the tokens of line [index] as [Token] instances.
  List<Token> tokens(int index) =>
      lineTokens(index).toTokens(_lines.line(index));

  /// Streams tokens for lines `[start, end)` in order without populating the
  /// line-token cache.
  ///
  /// The [LineTokens] passed to [visit] are valid only for the duration of that
  /// callback. [visit] must not call back into this highlighter.
  void walk(
    int start,
    int end,
    void Function(int line, LineTokens tokens) visit,
  ) {
    RangeError.checkValidRange(start, end, lineCount);
    if (start == end) {
      return;
    }
    final first = _store.indexOf(start);
    _know(first);
    var state = StateId(_store[first]);
    final lexer = language.lexer;
    _walkerMade = true;
    final s = _walker;
    var next = first + 1;
    var nextLine = next < _store.length ? _store.lineOf(next) : _noLine;
    for (var at = _store.lineOf(first); at < end; at++) {
      if (at == nextLine) {
        if (next == _known) {
          _learn(state);
          if (_states.wantsCollect) {
            state = _collectStates(state);
          }
        }
        next++;
        nextLine = next < _store.length ? _store.lineOf(next) : _noLine;
      }
      _lines.feedScanner(s, at, first: at == 0);
      state = lexer.lexLine(s, state);
      if (at >= start) {
        visit(at, s.packed);
      }
    }
    s.trim();
  }

  /// Advances up to [maxCheckpoints] unknown checkpoints using
  /// [Lexer.skipLine] and returns [isCaughtUp].
  bool catchUp([int maxCheckpoints = 4]) {
    var done = 0;
    while (done < maxCheckpoints && !isCaughtUp) {
      _lexCheckpoint();
      done++;
    }
    return isCaughtUp;
  }

  /// Replaces lines `[start, end)` with [lines] without lexing immediately.
  void replaceLines(int start, int end, List<String> lines) {
    RangeError.checkValidRange(start, end, lineCount);
    if (_lines is! _ListLines) {
      final copy = _ListLines([
        for (var i = 0; i < _lines.lineCount; i++) _lines.line(i),
      ]);
      if (_lines is EditableSourceDocument) {
        _detach();
        _lines = copy;
        _attach();
      } else {
        _lines = copy;
      }
    }
    final own = _lines as _ListLines;
    own.lines.replaceRange(start, end, lines);
    if (own.lines.isEmpty) {
      own.lines.add('');
    }
    _edited(LineEdit(start, end, lines.length));
  }

  /// Replaces the source with [text], re-lexing only the differing line span.
  void update(String text) => updateSource(SourceDocument.fromString(text));

  /// Replaces the source with [lines], comparing [SourceDocument] lines without
  /// allocating strings when ASCII.
  void updateSource(LineSource lines) {
    final old = _lines;
    if (identical(old, lines) && lines is EditableSourceDocument) {
      return;
    }
    if (old is EditableSourceDocument || lines is EditableSourceDocument) {
      _detach();
      _lines = lines;
      _attach();
      return;
    }
    final oldCount = old.lineCount;
    final count = lines.lineCount;
    final shorter = count < oldCount ? count : oldCount;
    var head = 0;
    var tail = 0;
    if (old is SourceDocument && lines is SourceDocument) {
      while (head < shorter && old.lineEquals(head, lines, head)) {
        head++;
      }
      while (tail < shorter - head &&
          old.lineEquals(oldCount - 1 - tail, lines, count - 1 - tail)) {
        tail++;
      }
    } else {
      while (head < shorter && old.line(head) == lines.line(head)) {
        head++;
      }
      while (tail < shorter - head &&
          old.line(oldCount - 1 - tail) == lines.line(count - 1 - tail)) {
        tail++;
      }
    }
    _lines = lines;
    if (head + tail == count && head + tail == oldCount) {
      return;
    }
    _edited(LineEdit(head, oldCount - tail, count - tail - head));
  }

  /// Detaches edit listeners and releases leaf checkpoint slots when attached
  /// to an [EditableSourceDocument].
  void dispose() => _detach();

  @pragma('vm:prefer-inline')
  int _setOf(int line) =>
      (((line & 0xFFFFFF) * 2654435) & 0x3FFFFFFF) & _setMask;

  @pragma('vm:prefer-inline')
  bool _isLiveSlabGen(int gen) => gen == _generation || gen == _warmGen;

  int _peekVerifiedEndState(int line) {
    if (line >= _unverifiedFrom) {
      return -1;
    }
    final base = _setOf(line) * _ways;
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      if (_slotLine[slot] != line) {
        continue;
      }
      final gen = _slotGen[slot];
      if (gen == _emptyGen ||
          (gen == _oversizeGen && _oversize?[line] != null) ||
          gen == _generation ||
          (gen == _warmGen && _warmGen > 0)) {
        return _slotEndState[slot];
      }
    }
    return -1;
  }

  int _lookupSlotIndex(int line) {
    final base = _setOf(line) * _ways;
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      if (_slotLine[slot] != line) {
        continue;
      }
      final gen = _slotGen[slot];
      if (gen == _emptyGen) {
        _slotRef[slot] = 1;
        return slot;
      }
      if (gen == _oversizeGen) {
        final arr = _oversize?[line];
        if (arr == null) {
          _slotLine[slot] = -1;
          _slotGen[slot] = 0;
          return -1;
        }
        _slotRef[slot] = 1;
        return slot;
      }
      if (gen == _generation) {
        _slotRef[slot] = 1;
        return slot;
      }
      if (gen == _warmGen && _warmGen > 0) {
        final oldOffset = _slotOffset[slot];
        final count = _slotCount[slot];
        _slotRef[slot] = 1;
        if (_activeTop + count <= _slabWords) {
          final newOffset = _activeTop;
          final active = _activeSlab;
          final warm = _warmSlab;
          if (count <= 32) {
            for (var i = 0; i < count; i++) {
              active[newOffset + i] = warm[oldOffset + i];
            }
          } else {
            active.setRange(newOffset, newOffset + count, warm, oldOffset);
          }
          _activeTop = newOffset + count;
          _slotGen[slot] = _generation;
          _slotOffset[slot] = newOffset;
        }
        return slot;
      }
      // Stale generation from a prior slab rotation.
      _slotLine[slot] = -1;
      _slotGen[slot] = 0;
      _slotRef[slot] = 0;
    }
    return -1;
  }

  LineTokens _tokensAtSlot(int slot) {
    final gen = _slotGen[slot];
    if (gen == _emptyGen) {
      return LineTokens.empty;
    }
    if (gen == _oversizeGen) {
      final arr = _oversize![_slotLine[slot]]!;
      return LineTokens(arr, 0, arr.length);
    }
    if (gen == _generation) {
      return LineTokens(_activeSlab, _slotOffset[slot], _slotCount[slot]);
    }
    return LineTokens(_warmSlab, _slotOffset[slot], _slotCount[slot]);
  }

  int _storeSlotIndex(
    int line,
    TokenScanner scanner,
    int startState,
    int endState,
    int boundOffset,
  ) {
    final count = scanner.packedCount;
    final slot = _claimSlot(line);
    _slotLine[slot] = line;
    _slotStartState[slot] = startState;
    _slotEndState[slot] = endState;
    _slotRef[slot] = 1;
    if (count == 0) {
      _slotGen[slot] = _emptyGen;
      _slotOffset[slot] = 0;
      _slotCount[slot] = 0;
      return slot;
    }
    if (count > _maxSlabLine) {
      final copy = Uint32List(count);
      scanner.copyPackedInto(copy, 0);
      (_oversize ??= <int, Uint32List>{})[line] = copy;
      _slotGen[slot] = _oversizeGen;
      _slotOffset[slot] = 0;
      _slotCount[slot] = count;
      return slot;
    }
    if (boundOffset >= 0 && scanner.isInBoundArena) {
      _activeTop = boundOffset + count;
      _slotGen[slot] = _generation;
      _slotOffset[slot] = boundOffset;
      _slotCount[slot] = count;
      return slot;
    }
    if (_activeTop + count > _slabWords) {
      _flipSlab();
    }
    final offset = _activeTop;
    scanner.copyPackedInto(_activeSlab, offset);
    _activeTop = offset + count;
    _slotGen[slot] = _generation;
    _slotOffset[slot] = offset;
    _slotCount[slot] = count;
    return slot;
  }

  int _claimSlot(int line) {
    final set = _setOf(line);
    final base = set * _ways;
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      if (_slotLine[slot] == line) {
        if (_slotGen[slot] == _oversizeGen) {
          _oversize?.remove(line);
        }
        return slot;
      }
    }
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      final existing = _slotLine[slot];
      final gen = _slotGen[slot];
      if (existing == -1 || (gen > 0 && !_isLiveSlabGen(gen))) {
        return slot;
      }
    }
    var hand = _setHand[set];
    while (true) {
      final slot = base + hand;
      if (_slotRef[slot] == 0) {
        if (_slotGen[slot] == _oversizeGen) {
          _oversize?.remove(_slotLine[slot]);
        }
        _setHand[set] = (hand + 1) & (_ways - 1);
        return slot;
      }
      _slotRef[slot] = 0;
      hand = (hand + 1) & (_ways - 1);
    }
  }

  void _flipSlab() {
    final recycled = _warmSlab;
    _warmSlab = _activeSlab;
    _activeSlab = recycled;
    _warmGen = _generation;
    _generation++;
    _activeTop = 0;
    if (_generation >= _maxGeneration) {
      _clearCache();
      _generation = 1;
      _warmGen = 0;
    }
  }

  void _clearCache() {
    _slotLine.fillRange(0, _slotLine.length, -1);
    _slotGen.fillRange(0, _slotGen.length, 0);
    _slotRef.fillRange(0, _slotRef.length, 0);
    _setHand.fillRange(0, _setHand.length, 0);
    _oversize?.clear();
    _activeTop = 0;
    _unverifiedFrom = _noLine;
    _dirtyMax = 0;
    _priorKnown = 0;
    _editVerifyLine = -1;
    _editPriorEndState = -1;
    _cursorVerified = false;
  }

  void _evictLine(int line) {
    final base = _setOf(line) * _ways;
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      if (_slotLine[slot] == line) {
        if (_slotGen[slot] == _oversizeGen) {
          _oversize?.remove(line);
        }
        _slotLine[slot] = -1;
        _slotGen[slot] = 0;
        _slotRef[slot] = 0;
        return;
      }
    }
  }

  void _invalidateRange(int from, int to) {
    if (to - from <= 32) {
      for (var line = from; line < to; line++) {
        _evictLine(line);
      }
      return;
    }
    final oversize = _oversize;
    for (var i = 0; i < _slotLine.length; i++) {
      final line = _slotLine[i];
      if (line >= from && line < to) {
        if (_slotGen[i] == _oversizeGen && oversize != null) {
          oversize.remove(line);
        }
        _slotLine[i] = -1;
        _slotGen[i] = 0;
        _slotRef[i] = 0;
      }
    }
  }

  void _guess(int k, StateId state) {
    final guesses = _guesses ??= <int, int>{};
    final was = guesses[k];
    if (was != null && was != state.id) {
      _forget(k);
    }
    guesses[k] = state.id;
  }

  void _forget(int k) {
    final from = _store.lineOf(k);
    final to = k + 1 < _store.length ? _store.lineOf(k + 1) : lineCount;
    _invalidateRange(from, to);
    if (_cursor >= from && _cursor <= to) {
      _cursor = -1;
    }
  }

  void _check(int k, int state) {
    final guesses = _guesses;
    if (guesses == null || guesses.isEmpty) {
      return;
    }
    final guess = guesses.remove(k);
    if (guess != null && guess != state) {
      final from = _store.lineOf(k);
      final to = k + 1 < _store.length ? _store.lineOf(k + 1) : lineCount;
      _forget(k);
      onCorrected?.call(from, to);
    }
  }

  void _know(int k) {
    while (_known <= k) {
      _lexCheckpoint();
    }
  }

  void _lexCheckpoint() {
    final from = _store.lineOf(_known - 1);
    final to = _store.lineOf(_known);
    var state = StateId(_store[_known - 1]);
    final lexer = language.lexer;
    final s = _scanner..skipTokens = true;
    try {
      for (var i = from; i < to; i++) {
        _lines.feedScanner(s, i, first: i == 0);
        state = lexer.skipLine(s, state);
      }
    } finally {
      s.skipTokens = false;
    }
    s.trim();
    _learn(state);
    if (_states.wantsCollect) {
      _collectStates();
    }
  }

  void _learn(StateId state) {
    final length = _store.length;
    if (_known >= _barrier && _store[_known] == state.id) {
      var k = _known;
      while (k < length && _store[k] >= 0) {
        _check(k, _store[k]);
        k++;
      }
      _known = k;
      _barrier = 0;
      return;
    }
    _store[_known] = state.id;
    _check(_known, state.id);
    _known++;
    if (_known >= length) {
      _barrier = 0;
    }
  }

  StateId _collectStates([StateId live = StateId.root]) {
    final guesses = _guesses;
    final guessKeys = guesses == null || guesses.isEmpty
        ? const <int>[]
        : guesses.keys.toList();
    final length = _store.length;
    final roots = [
      for (var k = 0; k < length; k++) _store[k],
      for (final k in guessKeys) guesses![k]!,
      _cursorState.id,
      live.id,
    ];
    _states.collect(roots);
    final liveId = roots.removeLast();
    _cursorState = StateId(roots.removeLast());
    for (var i = guessKeys.length - 1; i >= 0; i--) {
      guesses![guessKeys[i]] = roots.removeLast();
    }
    for (var k = length - 1; k >= 0; k--) {
      _store[k] = roots.removeLast();
    }
    return StateId(liveId);
  }

  void _attach() {
    final lines = _lines;
    _known = 1;
    _barrier = 0;
    _cursor = -1;
    _cursorVerified = false;
    _unverifiedFrom = _noLine;
    _dirtyMax = 0;
    _priorKnown = 0;
    _editVerifyLine = -1;
    _editPriorEndState = -1;
    _guesses?.clear();
    _clearCache();
    if (lines is EditableSourceDocument) {
      _store = lines.openCheckpoints();
      lines.addEditListener(_edited);
    } else {
      _store = FlatCheckpoints(checkpointInterval, () => _lines.lineCount);
    }
  }

  void _detach() {
    final lines = _lines;
    if (lines is EditableSourceDocument) {
      lines.removeEditListener(_edited);
    }
    _store.release();
  }

  void _edited(LineEdit edit) {
    final wasKnown = _known;
    final kept = _store.edited(edit);
    if (_known > kept.head) {
      _known = kept.head;
    }
    var barrier = kept.barrier;
    if (_barrier > 0 && _barrier >= kept.from) {
      barrier = barrier > _barrier + kept.moved
          ? barrier
          : _barrier + kept.moved;
    }
    _barrier = barrier > _store.length ? _store.length : barrier;
    final start = edit.start;
    if (_cursor >= start) {
      _cursor = -1;
    }
    final removed = edit.end - start;
    if (edit.inserted == removed && removed > 0) {
      if (_unverifiedFrom == _noLine) {
        final priorEnd = _peekVerifiedEndState(edit.end - 1);
        if (priorEnd >= 0) {
          _editVerifyLine = edit.end - 1;
          _editPriorEndState = priorEnd;
          _priorKnown = wasKnown;
        } else {
          _editVerifyLine = -1;
          _priorKnown = 0;
        }
      } else {
        _editVerifyLine = -1;
        _priorKnown = 0;
      }
      _invalidateRange(start, edit.end);
      if (start < _unverifiedFrom) {
        _unverifiedFrom = start;
      }
      if (edit.end > _dirtyMax) {
        _dirtyMax = edit.end;
      }
    } else if (edit.inserted == removed) {
      _invalidateRange(start, edit.end);
    } else {
      _editVerifyLine = -1;
      _priorKnown = 0;
      _invalidateRange(start, _noLine);
      if (_unverifiedFrom >= start) {
        _unverifiedFrom = _noLine;
        _dirtyMax = 0;
      } else if (_dirtyMax > start) {
        _dirtyMax = start;
      }
    }
    final guesses = _guesses;
    if (guesses != null && guesses.isNotEmpty) {
      guesses.removeWhere((k, _) => k >= kept.head);
    }
  }
}

final class _ListLines implements LineSource {
  _ListLines(this.lines);

  final List<String> lines;

  @override
  int get lineCount => lines.length;

  @override
  String line(int index) => lines[index];

  @override
  String readLine(int index) => lines[index];

  @override
  int lineLength(int index) => lines[index].length;

  @override
  void feedScanner(TokenScanner scanner, int index, {bool first = false}) {
    final text = lines[index];
    scanner.resetRange(text, 0, text.length, first: first);
  }
}
