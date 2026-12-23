/// Line breaks in what a `SelectionArea` copies from a code block.
///
/// A paragraph copies its own text only, and a region joins the parts with
/// nothing in between. [GlazeBlockLines] joins the lines of a block, and
/// [GlazeBlockEdges] sets the block apart from the text around it.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../span/span_builder.dart';
import '../widgets/token_tap.dart';

/// A container registers with the one around it when it gets content. Outside
/// a frame that one takes it in after the next frame, and does not ask for
/// one. A block has more levels of containers than a scroll view, so this
/// happens on an idle screen, and would leave a press with nothing to select.
base class _NestedDelegate extends StaticSelectionContainerDelegate {
  @override
  void didChangeSelectables() {
    final hadContent = value.hasContent;
    super.didChangeSelectables();
    if (value.hasContent != hadContent) {
      SchedulerBinding.instance.ensureVisualUpdate();
    }
  }
}

/// The selectables of blocks, which bring their own leading line break.
final _blocks = Expando<bool>();

/// Puts a line break between what is copied from [child] and from the
/// selected text beside it.
///
/// It is outside the horizontal scroll view of a block, whose own container
/// hides the text around the block from [GlazeBlockLines].
final class GlazeBlockEdges extends StatefulWidget {
  /// Creates the edges of a block inside [parent].
  const GlazeBlockEdges({
    required this.parent,
    required this.child,
    super.key,
  });

  /// The registrar around the block.
  final SelectionRegistrar parent;

  /// The lines of the block.
  final Widget child;

  @override
  State<GlazeBlockEdges> createState() => _GlazeBlockEdgesState();
}

class _GlazeBlockEdgesState extends State<GlazeBlockEdges>
    implements SelectionRegistrar {
  late final _delegate = _EdgesDelegate(this);

  /// What this block has registered with its parent.
  Selectable? _entry;

  @override
  void add(Selectable selectable) {
    _blocks[selectable] = true;
    _entry = selectable;
    widget.parent.add(selectable);
  }

  @override
  void remove(Selectable selectable) => widget.parent.remove(selectable);

  @override
  void didUpdateWidget(GlazeBlockEdges oldWidget) {
    super.didUpdateWidget(oldWidget);
    final entry = _entry;
    // The container registers with this state, which it sees as unchanged.
    if (!identical(oldWidget.parent, widget.parent) &&
        entry != null &&
        entry.value.hasContent) {
      oldWidget.parent.remove(entry);
      widget.parent.add(entry);
    }
  }

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionContainer(
    registrar: this,
    delegate: _delegate,
    child: widget.child,
  );
}

final class _EdgesDelegate extends _NestedDelegate {
  _EdgesDelegate(this._state);

  final _GlazeBlockEdgesState _state;

  /// The selectables the block stands among, or null when no container
  /// around it holds it.
  ///
  /// The registrar of the block need not be that container: a list puts one of
  /// its own around each child, which passes selectables on.
  List<Selectable>? _siblings(Selectable entry) {
    List<Selectable>? found;
    _state.context.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is SelectionRegistrarScope) {
        final registrar = widget.registrar;
        if (registrar is MultiSelectableSelectionContainerDelegate &&
            registrar.selectables.contains(entry)) {
          found = registrar.selectables;
        }
      }
      return found == null;
    });
    return found;
  }

  @override
  SelectedContent? getSelectedContent() {
    final content = super.getSelectedContent();
    final entry = _state._entry;
    if (content == null || entry == null) {
      return content;
    }
    final siblings = _siblings(entry);
    if (siblings == null) {
      return content;
    }
    final at = siblings.indexOf(entry);
    final before = at > 0 && _isSelected(siblings[at - 1]);
    final after = at + 1 < siblings.length && _isSelected(siblings[at + 1]);
    final breakAfter = after && _blocks[siblings[at + 1]] == null;
    final text = content.plainText;
    if (text.isEmpty) {
      return before && breakAfter
          ? const SelectedContent(plainText: '\n')
          : content;
    }
    return SelectedContent(
      plainText: '${before ? '\n' : ''}$text${breakAfter ? '\n' : ''}',
    );
  }

  static bool _isSelected(Selectable selectable) =>
      selectable.value.status == SelectionStatus.uncollapsed;
}

/// Joins what is selected in the rows of [child] with line breaks, taking the
/// text from the source.
///
/// Every row is [lineHeight] high and is selectable, a blank one too.
final class GlazeBlockLines extends StatefulWidget {
  /// Creates the lines of [highlighted], or of [highlighter] without it.
  const GlazeBlockLines({
    required this.highlighted,
    required this.highlighter,
    required this.lineCount,
    required this.lineHeight,
    required this.tabSize,
    required this.child,
    super.key,
  });

  /// The snapshot the rows show, or null for a stream.
  final Highlighted? highlighted;

  /// The highlighter of a stream, or null.
  final Highlighter? highlighter;

  /// Rows shown.
  final int lineCount;

  /// Height of a row.
  final double lineHeight;

  /// Tab size the rows are drawn with.
  final int tabSize;

  /// The column of rows.
  final Widget child;

  @override
  State<GlazeBlockLines> createState() => _GlazeBlockLinesState();
}

class _GlazeBlockLinesState extends State<GlazeBlockLines> {
  late final _delegate = _LinesDelegate(this);

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _delegate, child: widget.child);
}

/// The selection in the rows, in lines and columns of the source.
typedef _Span = ({int first, int from, int last, int to});

final class _LinesDelegate extends _NestedDelegate {
  _LinesDelegate(this._state);

  final _GlazeBlockLinesState _state;

  GlazeBlockLines get _widget => _state.widget;

  /// Where the pointer last put the edges, in the coordinates of the rows. The
  /// base class keeps global ones, which point at other lines once an outer
  /// view scrolls.
  Offset? _start;
  Offset? _end;

  RenderBox get _box => _state.context.findRenderObject()! as RenderBox;

  @override
  void updateLastSelectionEdgeLocation({
    required Offset globalSelectionEdgeLocation,
    required bool forEnd,
  }) {
    super.updateLastSelectionEdgeLocation(
      globalSelectionEdgeLocation: globalSelectionEdgeLocation,
      forEnd: forEnd,
    );
    final local = _box.globalToLocal(globalSelectionEdgeLocation);
    if (forEnd) {
      _end = local;
    } else {
      _start = local;
    }
  }

  void _moveEdges() {
    final start = _start;
    final end = _end;
    if (start != null) {
      super.updateLastSelectionEdgeLocation(
        globalSelectionEdgeLocation: _box.localToGlobal(start),
        forEnd: false,
      );
    }
    if (end != null) {
      super.updateLastSelectionEdgeLocation(
        globalSelectionEdgeLocation: _box.localToGlobal(end),
        forEnd: true,
      );
    }
  }

  @override
  void ensureChildUpdated(Selectable selectable) {
    _moveEdges();
    super.ensureChildUpdated(selectable);
  }

  @override
  void didChangeSelectables() {
    _moveEdges();
    super.didChangeSelectables();
  }

  // The keys move an edge away from where the pointer put it.
  @override
  SelectionResult handleGranularlyExtendSelection(
    GranularlyExtendSelectionEvent event,
  ) {
    _forget(isEnd: event.isEnd);
    return super.handleGranularlyExtendSelection(event);
  }

  @override
  SelectionResult handleDirectionallyExtendSelection(
    DirectionallyExtendSelectionEvent event,
  ) {
    _forget(isEnd: event.isEnd);
    return super.handleDirectionallyExtendSelection(event);
  }

  void _forget({required bool isEnd}) {
    if (isEnd) {
      _end = null;
    } else {
      _start = null;
    }
  }

  @override
  void clearInternalSelectionState() {
    _start = _end = null;
    super.clearInternalSelectionState();
  }

  /// Lines the source has now; a stream may be ahead of its rows.
  int get _lineCount => math.min(
    _widget.lineCount,
    _widget.highlighter?.lineCount ?? _widget.highlighted!.lineCount,
  );

  String _lineText(int line) =>
      _widget.highlighter?.line(line) ?? _widget.highlighted!.lineText(line);

  int _lineLength(int line) =>
      _widget.highlighter?.lineLength(line) ??
      _widget.highlighted!.lineLength(line);

  /// The source column of the drawn offset [drawn] of [line]. A tab selected
  /// in part counts as selected.
  int _column(int line, int drawn, {required bool isEnd}) {
    final tabSize = _widget.tabSize;
    var column = drawn;
    if (tabSize > 0 && drawn > 0) {
      final text = _lineText(line);
      if (isEnd) {
        column = glazeSourceColumn(text, drawn - 1, tabSize) + 1;
      } else if (drawn < GlazeTabStops(tabSize).drawnLength(text)) {
        column = glazeSourceColumn(text, drawn, tabSize);
      } else {
        // No character is drawn here to ask for.
        column = text.length;
      }
    }
    return math.min(column, _lineLength(line));
  }

  /// The line of [lines] under [edge], or null outside the rows.
  int? _lineAt(Offset? edge, int lines) {
    final dy = edge?.dy ?? -1;
    // False for a position that is not a number, too.
    return dy >= 0 && dy < lines * _widget.lineHeight
        ? dy ~/ _widget.lineHeight
        : null;
  }

  _Span? _span() {
    final lines = _lineCount;
    var first = lines;
    var last = -1;
    var from = 0;
    var to = 0;
    final head = math.min(currentSelectionStartIndex, currentSelectionEndIndex);
    final tail = math.max(currentSelectionStartIndex, currentSelectionEndIndex);
    for (var i = 0; i < selectables.length; i++) {
      final selectable = selectables[i];
      final range = selectable.getSelection();
      // The keys may leave an empty selection behind, outside the edges.
      if (range == null ||
          ((i < head || i > tail) && range.startOffset == range.endOffset)) {
        continue;
      }
      final center = MatrixUtils.transformPoint(
        getTransformFrom(selectable),
        selectable.boundingBoxes.first.center,
      );
      final line = center.dy ~/ _widget.lineHeight;
      if (line >= lines) {
        continue;
      }
      // A line may have several selectables.
      final low = math.min(range.startOffset, range.endOffset);
      final high = math.max(range.startOffset, range.endOffset);
      if (line < first || (line == first && low < from)) {
        first = line;
        from = low;
      }
      if (line > last || (line == last && high > to)) {
        last = line;
        to = high;
      }
    }
    if (last < 0) {
      return null;
    }
    from = _column(first, from, isEnd: false);
    to = _column(last, to, isEnd: true);
    // An edge past the end of a line, or before the start of one, leaves
    // nothing selected there, and the base class drops that line together
    // with its break.
    final startLine = _lineAt(_start, lines);
    final endLine = _lineAt(_end, lines);
    // Both on one line is a click, or a drag that crosses no break.
    if (startLine == endLine) {
      return (first: first, from: from, last: last, to: to);
    }
    for (final line in [startLine, endLine]) {
      if (line == null) {
        continue;
      }
      if (line < first) {
        first = line;
        from = _lineLength(line);
      } else if (line > last) {
        last = line;
        to = 0;
      }
    }
    return (first: first, from: from, last: last, to: to);
  }

  @override
  SelectedContent? getSelectedContent() {
    final span = _span();
    if (span == null) {
      return null;
    }
    final (:first, :from, :last, :to) = span;
    if (first == last) {
      return SelectedContent(
        plainText: from < to ? _lineText(first).substring(from, to) : '',
      );
    }
    final text = StringBuffer(_lineText(first).substring(from));
    for (var line = first + 1; line < last; line++) {
      text
        ..write('\n')
        ..write(_lineText(line));
    }
    text
      ..write('\n')
      ..write(_lineText(last).substring(0, to));
    return SelectedContent(plainText: text.toString());
  }

  /// Source code units with one for each line break, as copied.
  @override
  int get contentLength {
    final lines = _lineCount;
    var length = math.max(lines - 1, 0);
    for (var line = 0; line < lines; line++) {
      length += _lineLength(line);
    }
    return length;
  }

  @override
  SelectedContentRange? getSelection() {
    final drawn = super.getSelection();
    final span = drawn == null ? null : _span();
    if (span == null) {
      return null;
    }
    var offset = 0;
    var start = 0;
    for (var line = 0; line < span.last; line++) {
      if (line == span.first) {
        start = offset;
      }
      offset += _lineLength(line) + 1;
    }
    if (span.first == span.last) {
      start = offset;
    }
    start += span.from;
    final end = math.max(start, offset + span.to);
    return drawn!.startOffset <= drawn.endOffset
        ? SelectedContentRange(startOffset: start, endOffset: end)
        : SelectedContentRange(startOffset: end, endOffset: start);
  }
}
