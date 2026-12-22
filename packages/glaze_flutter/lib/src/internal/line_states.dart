/// Per-line lexer end states used to find which lines an edit restyled.
library;

import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';

/// Tracks the lexer state at the end of every line of an
/// [EditableSourceDocument], so an edit invalidates exactly the lines whose
/// highlighting can differ: the replaced ones, and those after them until a
/// line starts in the same state as before.
final class LineStates {
  /// Creates a tracker for [document] lexed as [language].
  LineStates(
    this.document,
    Language language, {
    LanguageRegistry? registry,
  }) : _lexer = language.lexer,
       _registry = registry ?? LanguageRegistry.standard;

  /// Tracked document.
  final EditableSourceDocument document;

  final Lexer _lexer;
  final LanguageRegistry _registry;
  final _states = StateTable();
  late final _scanner = TokenScanner('', _states, _registry)..skipTokens = true;
  List<int>? _ends;

  /// Lexes the whole document if that has not happened yet.
  void ensureComputed() {
    if (_ends != null) {
      return;
    }
    final count = document.lineCount;
    final ends = List<int>.filled(count, 0, growable: true);
    var state = StateId.root;
    for (var i = 0; i < count; i++) {
      state = _lex(i, state);
      ends[i] = state.id;
      if (_states.wantsCollect) {
        state = _collect(ends, i + 1, state);
      }
    }
    _ends = ends;
  }

  /// Updates the states after [edit] was applied to [document] and returns the
  /// exclusive end of the restyled range that starts at `edit.start`.
  ///
  /// Returns `null` when [ensureComputed] has not run, as nothing is known.
  int? apply(LineEdit edit) {
    final ends = _ends;
    if (ends == null) {
      return null;
    }
    // Start state the first untouched line had before this edit.
    var priorStart = edit.end == 0 ? 0 : ends[edit.end - 1];
    ends.replaceRange(
      edit.start,
      edit.end,
      List<int>.filled(edit.inserted, 0),
    );
    var state = StateId(edit.start == 0 ? 0 : ends[edit.start - 1]);
    final inserted = edit.start + edit.inserted;
    var line = edit.start;
    while (line < ends.length) {
      if (line >= inserted) {
        if (state.id == priorStart) {
          break;
        }
        priorStart = ends[line];
      }
      state = _lex(line, state);
      ends[line] = state.id;
      line++;
    }
    if (_states.wantsCollect) {
      _states.collect(ends);
    }
    return line;
  }

  StateId _lex(int line, StateId state) {
    document.feedScanner(_scanner, line, first: line == 0);
    return _lexer.skipLine(_scanner, state);
  }

  StateId _collect(List<int> ends, int known, StateId live) {
    final roots = [...ends.getRange(0, known), live.id];
    _states.collect(roots);
    ends.setRange(0, known, roots);
    return StateId(roots.last);
  }
}
