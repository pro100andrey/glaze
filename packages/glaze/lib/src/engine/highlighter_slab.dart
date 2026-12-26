part of 'highlighter.dart';

extension _HighlighterSlab on Highlighter {
  @pragma('vm:prefer-inline')
  int _setOf(int line) =>
      (((line & 0xFFFFFF) * 2654435) & 0x3FFFFFFF) & _setMask;

  @pragma('vm:prefer-inline')
  bool _isLiveSlabGen(int gen) => gen == _generation || gen == _warmGen;

  int _peekVerifiedEndState(int line) {
    if (line >= _unverifiedFrom) {
      return -1;
    }
    final slotLine = _slotLine;
    final slotGen = _slotGen;
    final base = _setOf(line) * Highlighter._ways;
    for (var w = 0; w < Highlighter._ways; w++) {
      final slot = base + w;
      if (slotLine[slot] != line) {
        continue;
      }
      final gen = slotGen[slot];
      if (gen == Highlighter._emptyGen ||
          (gen == Highlighter._oversizeGen && _oversize?[line] != null) ||
          gen == _generation ||
          (gen == _warmGen && _warmGen > 0)) {
        return _slotEndState[slot];
      }
    }
    return -1;
  }

  /// Buffer holding the tokens of a slot of generation [gen] caching [line].
  ///
  /// A separate call on purpose: picking the buffer inside a reading loop makes
  /// every `[]` of the loop a dynamic dispatch in AOT code.
  @pragma('vm:never-inline')
  Uint32List _arenaOf(int gen, int line) {
    if (gen == Highlighter._oversizeGen) {
      return _oversize![line]!;
    }
    return gen == _generation ? _activeSlab : _warmSlab;
  }

  int _lookupSlotIndex(int line) {
    final slotLine = _slotLine;
    final slotGen = _slotGen;
    final slotRef = _slotRef;
    final base = _setOf(line) * Highlighter._ways;
    for (var w = 0; w < Highlighter._ways; w++) {
      final slot = base + w;
      if (slotLine[slot] != line) {
        continue;
      }
      final gen = slotGen[slot];
      if (gen == Highlighter._emptyGen) {
        slotRef[slot] = 1;
        return slot;
      }
      if (gen == Highlighter._oversizeGen) {
        final arr = _oversize?[line];
        if (arr == null) {
          slotLine[slot] = -1;
          slotGen[slot] = 0;
          return -1;
        }
        slotRef[slot] = 1;
        return slot;
      }
      if (gen == _generation) {
        slotRef[slot] = 1;
        return slot;
      }
      if (gen == _warmGen && _warmGen > 0) {
        final oldOffset = _slotOffset[slot];
        final count = _slotCount[slot];
        slotRef[slot] = 1;
        if (_activeTop + count <= _activeSlab.length) {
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
          slotGen[slot] = _generation;
          _slotOffset[slot] = newOffset;
        }
        return slot;
      }
      // Stale generation from a prior slab rotation.
      slotLine[slot] = -1;
      slotGen[slot] = 0;
      slotRef[slot] = 0;
    }
    return -1;
  }

  LineTokens _tokensAtSlot(int slot) {
    final gen = _slotGen[slot];
    if (gen == Highlighter._emptyGen) {
      return LineTokens.empty;
    }
    if (gen == Highlighter._oversizeGen) {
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
      _slotGen[slot] = Highlighter._emptyGen;
      _slotOffset[slot] = 0;
      _slotCount[slot] = 0;
      return slot;
    }
    if (count > Highlighter._maxSlabLine) {
      final copy = Uint32List(count);
      scanner.copyPackedInto(copy, 0);
      (_oversize ??= <int, Uint32List>{})[line] = copy;
      _slotGen[slot] = Highlighter._oversizeGen;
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
    if (_activeTop + count > _activeSlab.length) {
      if (_activeTop + count > Highlighter._slabWords) {
        _flipSlab();
      } else {
        _growSlab(_activeTop + count);
      }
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
    var set = _setOf(line);
    var base = set * Highlighter._ways;
    var slotLine = _slotLine;
    var slotGen = _slotGen;
    for (var w = 0; w < Highlighter._ways; w++) {
      final slot = base + w;
      if (slotLine[slot] == line) {
        if (slotGen[slot] == Highlighter._oversizeGen) {
          _oversize?.remove(line);
        }
        return slot;
      }
    }
    for (var w = 0; w < Highlighter._ways; w++) {
      final slot = base + w;
      final existing = slotLine[slot];
      final gen = slotGen[slot];
      if (existing == -1 || (gen > 0 && !_isLiveSlabGen(gen))) {
        return slot;
      }
    }
    if (_setMask + 1 < _maxSets) {
      _growSlots();
      set = _setOf(line);
      base = set * Highlighter._ways;
      slotLine = _slotLine;
      slotGen = _slotGen;
      for (var w = 0; w < Highlighter._ways; w++) {
        final slot = base + w;
        if (slotLine[slot] == -1) {
          return slot;
        }
      }
    }
    final slotRef = _slotRef;
    var hand = _setHand[set];
    while (true) {
      final slot = base + hand;
      if (slotRef[slot] == 0) {
        if (slotGen[slot] == Highlighter._oversizeGen) {
          _oversize?.remove(slotLine[slot]);
        }
        _setHand[set] = (hand + 1) & (Highlighter._ways - 1);
        return slot;
      }
      slotRef[slot] = 0;
      hand = (hand + 1) & (Highlighter._ways - 1);
    }
  }

  /// Doubles the 4-way slot table up to [_maxSets], preserving live entries.
  @pragma('vm:never-inline')
  void _growSlots() {
    final oldLine = _slotLine;
    final oldGen = _slotGen;
    final oldOffset = _slotOffset;
    final oldCount = _slotCount;
    final oldStartState = _slotStartState;
    final oldEndState = _slotEndState;
    final oldRef = _slotRef;
    final currentSets = _setMask + 1;
    final nextSets = currentSets * 2 < _maxSets ? currentSets * 2 : _maxSets;
    final nextMask = nextSets - 1;
    final slots = nextSets * Highlighter._ways;
    final nextLine = Int32List(slots)..fillRange(0, slots, -1);
    final nextGen = Int32List(slots);
    final nextOffset = Int32List(slots);
    final nextCount = Int32List(slots);
    final nextStartState = Int32List(slots);
    final nextEndState = Int32List(slots);
    final nextRef = Uint8List(slots);
    for (var i = 0; i < oldLine.length; i++) {
      final line = oldLine[i];
      if (line < 0) {
        continue;
      }
      final gen = oldGen[i];
      if (gen > 0 && !_isLiveSlabGen(gen)) {
        continue;
      }
      final base =
          ((((line & 0xFFFFFF) * 2654435) & 0x3FFFFFFF) & nextMask) *
          Highlighter._ways;
      for (var w = 0; w < Highlighter._ways; w++) {
        final slot = base + w;
        if (nextLine[slot] == -1) {
          nextLine[slot] = line;
          nextGen[slot] = gen;
          nextOffset[slot] = oldOffset[i];
          nextCount[slot] = oldCount[i];
          nextStartState[slot] = oldStartState[i];
          nextEndState[slot] = oldEndState[i];
          nextRef[slot] = oldRef[i];
          break;
        }
      }
    }
    _setMask = nextMask;
    _slotLine = nextLine;
    _slotGen = nextGen;
    _slotOffset = nextOffset;
    _slotCount = nextCount;
    _slotStartState = nextStartState;
    _slotEndState = nextEndState;
    _slotRef = nextRef;
    _setHand = Uint8List(nextSets);
  }

  /// Replaces the active slab by one of at least [words] words, its tokens at
  /// the same offsets. Tokens handed out keep the one they point into.
  @pragma('vm:never-inline')
  void _growSlab(int words) {
    var size = _activeSlab.length * 2;
    while (size < words) {
      size *= 2;
    }
    if (size > Highlighter._slabWords) {
      size = Highlighter._slabWords;
    }
    _activeSlab = Uint32List(size)..setRange(0, _activeTop, _activeSlab);
  }

  void _flipSlab() {
    final recycled = _warmSlab;
    _warmSlab = _activeSlab;
    _activeSlab = recycled.isEmpty
        ? Uint32List(Highlighter._slabWords)
        : recycled;
    _warmGen = _generation;
    _generation++;
    _activeTop = 0;
    if (_generation >= Highlighter._maxGeneration) {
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
    _unverifiedFrom = Highlighter._noLine;
    _dirtyMax = 0;
    _priorKnown = 0;
    _editVerifyLine = -1;
    _editPriorEndState = -1;
    _cursorVerified = false;
  }

  void _evictLine(int line) {
    final base = _setOf(line) * Highlighter._ways;
    for (var w = 0; w < Highlighter._ways; w++) {
      final slot = base + w;
      if (_slotLine[slot] == line) {
        if (_slotGen[slot] == Highlighter._oversizeGen) {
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
        if (_slotGen[i] == Highlighter._oversizeGen && oversize != null) {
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
      _correct(k);
    }
    guesses[k] = state.id;
  }

  /// Forgets the lines lexed from the wrong guess at [k] and says so.
  void _correct(int k) {
    final from = _store.lineOf(k);
    final to = k + 1 < _store.length ? _store.lineOf(k + 1) : lineCount;
    _forget(k);
    _corrections++;
    onCorrected?.call(from, to);
  }

  /// Takes back the frontier from before an edit in place that turned out to
  /// change no state after it.
  void _restoreKnown() {
    final from = _known;
    final to = _priorKnown;
    _priorKnown = 0;
    if (to <= from) {
      return;
    }
    _known = to;
    _barrier = _priorBarrier;
    if (_guesses?.isNotEmpty ?? false) {
      for (var k = from; k < to; k++) {
        _check(k, _store[k]);
      }
    }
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
      _correct(k);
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
    // Slots hold state ids too, and collecting has just renumbered them all.
    final cursorVerified = _cursorVerified;
    _clearCache();
    _cursorVerified = cursorVerified;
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
    _unverifiedFrom = Highlighter._noLine;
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
    if (edit.end == edit.start && edit.inserted == 0) {
      return;
    }
    _version++;
    final wasKnown = _known;
    final kept = _store.edited(edit);
    // States past the old frontier were lexed from an older text. Catching up
    // may not converge on this edit's own barrier and jump over them: they have
    // to be compared at the frontier first.
    var pending = _barrier;
    if (wasKnown > pending && wasKnown < _store.length - kept.moved) {
      pending = wasKnown;
    }
    if (_known > kept.head) {
      _known = kept.head;
    }
    var barrier = kept.barrier;
    if (pending >= kept.from && pending + kept.moved > barrier) {
      barrier = pending + kept.moved;
    }
    _barrier = barrier > _store.length ? _store.length : barrier;
    final leaf = edit.leaf;
    final sameLayout = leaf.removed <= 1 && leaf.added == leaf.removed;
    // Lines of a leaf that was split or joined now belong to other checkpoints,
    // so its own guess no longer covers what was lexed from it.
    final droppedGuesses = _dropGuesses(sameLayout ? kept.head : leaf.first);
    var start = edit.start;
    if (droppedGuesses) {
      _corrections++;
      if (!sameLayout && leaf.first < _store.length) {
        final first = _store.lineOf(leaf.first);
        start = first < start ? first : start;
      }
    }
    if (_cursor >= start) {
      _cursor = -1;
    }
    final removed = edit.end - edit.start;
    // Lines lexed from a dropped guess stay in the cache with nothing left to
    // correct them, so they go together with the guess.
    if (edit.inserted == removed && removed > 0 && !droppedGuesses) {
      if (_unverifiedFrom == Highlighter._noLine) {
        final priorEnd = _peekVerifiedEndState(edit.end - 1);
        if (priorEnd >= 0 && sameLayout) {
          _editVerifyLine = edit.end - 1;
          _editPriorEndState = priorEnd;
          _priorKnown = wasKnown;
          _priorBarrier = pending;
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
    } else if (edit.inserted != removed || droppedGuesses) {
      _editVerifyLine = -1;
      _priorKnown = 0;
      _invalidateRange(start, Highlighter._noLine);
      if (_unverifiedFrom >= start) {
        _unverifiedFrom = Highlighter._noLine;
        _dirtyMax = 0;
      } else if (_dirtyMax > start) {
        _dirtyMax = start;
      }
    }
  }

  /// Drops guesses at checkpoints from [head] on and returns whether there were
  /// any.
  bool _dropGuesses(int head) {
    final guesses = _guesses;
    if (guesses == null || guesses.isEmpty) {
      return false;
    }
    final before = guesses.length;
    guesses.removeWhere((k, _) => k >= head);
    return guesses.length < before;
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
  int codeUnitAt(int index, int offset) => lines[index].codeUnitAt(offset);

  @override
  bool isAsciiLine(int index) {
    final text = lines[index];
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) >= 0x80) {
        return false;
      }
    }
    return true;
  }

  @override
  void feedScanner(TokenScanner scanner, int index, {bool first = false}) {
    final text = lines[index];
    scanner.resetRange(text, 0, text.length, first: first);
  }
}
