/// What the fields of one controller want of it, put together.
library;

import '../controller/glaze_editing_controller.dart';
import '../theme/glaze_theme_data.dart';

/// What one field wants of its controller.
final class GlazeFieldClient {
  /// Theme of the field, or `null` for that of the controller.
  GlazeThemeData? theme;

  /// Whether the brackets at the caret are to be marked now.
  var matchBrackets = false;

  /// How many lines a text has at most to be colored whole.
  var limit = 0;

  /// How many lines around the visible ones are colored.
  var margin = 1;

  // The lines to color for this field, or `null` for all.
  ({int first, int last})? _lines;
}

/// The fields of each controller, and what the controller was before them.
///
/// A controller has one value of [GlazeEditingController.coloredLines] for all
/// of its fields, so they must not each set their own.
final class GlazeFieldSharing {
  GlazeFieldSharing._(GlazeEditingController controller)
    : _lines = controller.coloredLines,
      _matchBrackets = controller.matchBrackets;

  static final _of = Expando<GlazeFieldSharing>();

  final ({int first, int last})? _lines;
  final bool _matchBrackets;
  GlazeThemeData? _theme;
  // Whether the theme of the controller is that of a field now.
  var _themed = false;
  final _clients = <GlazeFieldClient>[];

  /// Counts [client] in.
  static void attach(
    GlazeEditingController controller,
    GlazeFieldClient client,
  ) {
    final sharing = _of[controller] ??= GlazeFieldSharing._(controller);
    sharing._clients.add(client);
    final count = controller.document.lineCount;
    client._lines = count <= client.limit
        ? null
        : (first: 0, last: client.margin * 2);
    sharing._apply(controller);
  }

  /// Takes [client] out; the last one puts the controller back.
  static void detach(
    GlazeEditingController controller,
    GlazeFieldClient client,
  ) {
    final sharing = _of[controller];
    if (sharing == null) {
      return;
    }
    sharing._clients.remove(client);
    if (sharing._clients.isEmpty) {
      _of[controller] = null;
      sharing._applyTheme(controller, null);
      controller
        ..coloredLines = sharing._lines
        ..matchBrackets = sharing._matchBrackets;
    } else {
      sharing._apply(controller);
    }
  }

  /// Applies what [client] changed.
  static void update(
    GlazeEditingController controller,
    GlazeFieldClient client,
  ) {
    follow(controller, client);
    _of[controller]?._apply(controller);
  }

  /// Notices that the text became long or short.
  static void follow(
    GlazeEditingController controller,
    GlazeFieldClient client,
  ) {
    final count = controller.document.lineCount;
    if (count <= client.limit) {
      if (client._lines != null) {
        client._lines = null;
        _of[controller]?._apply(controller);
      }
      return;
    }
    if (client._lines == null) {
      final selection = controller.selection;
      final line =
          selection.isValid &&
              selection.extentOffset <= controller.document.length
          ? controller.document.lineAt(selection.extentOffset)
          : 0;
      client._lines = _around(line, line, client.margin);
      _of[controller]?._apply(controller);
    }
  }

  /// Notes that [client] shows the lines [first] through [last].
  ///
  /// The range moves only when they come within half a margin of its edge, or
  /// when it has become much wider than they need, as each move lays the whole
  /// text out again.
  static void show(
    GlazeEditingController controller,
    GlazeFieldClient client,
    int first,
    int last,
  ) {
    final count = controller.document.lineCount;
    if (count <= client.limit) {
      return;
    }
    final margin = client.margin;
    final slack = margin >> 1;
    final lines = client._lines;
    if (lines != null &&
        (lines.first == 0 || first - slack >= lines.first) &&
        (lines.last >= count - 1 || last + slack <= lines.last) &&
        lines.last - lines.first <= last - first + margin * 4) {
      return;
    }
    client._lines = _around(first, last, margin);
    _of[controller]?._apply(controller);
  }

  static ({int first, int last}) _around(int first, int last, int margin) =>
      (first: first > margin ? first - margin : 0, last: last + margin);

  void _apply(GlazeEditingController controller) {
    ({int first, int last})? lines;
    var whole = false;
    var match = false;
    GlazeThemeData? theme;
    for (var i = 0; i < _clients.length; i++) {
      final client = _clients[i];
      match = match || client.matchBrackets;
      theme = client.theme ?? theme;
      final wanted = client._lines;
      if (wanted == null) {
        whole = true;
      } else if (lines == null) {
        lines = wanted;
      } else {
        lines = (
          first: wanted.first < lines.first ? wanted.first : lines.first,
          last: wanted.last > lines.last ? wanted.last : lines.last,
        );
      }
    }
    _applyTheme(controller, theme);
    controller
      ..matchBrackets = match
      ..coloredLines = whole ? null : lines;
  }

  // Without a field that has a theme, that of the controller is the business
  // of whoever set it.
  void _applyTheme(GlazeEditingController controller, GlazeThemeData? theme) {
    if (theme != null) {
      if (!_themed) {
        _theme = controller.theme;
        _themed = true;
      }
      controller.theme = theme;
    } else if (_themed) {
      _themed = false;
      controller.theme = _theme;
    }
  }
}
