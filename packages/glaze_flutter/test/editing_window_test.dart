import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

const _style = TextStyle(fontSize: 13);

/// Parts of random texts.
const _parts = [
  'a',
  ' ',
  'final ',
  '1',
  '(',
  ')',
  '{',
  '}',
  '[',
  ']',
  '"',
  "'''",
  '"""',
  '/*',
  '*/',
  '//',
  '\n',
  '\n',
  '\r\n',
  '\r',
  '😀',
];

/// A function that builds the spans of a controller as a text field does.
Future<TextSpan Function(GlazeEditingController)> _builder(
  WidgetTester tester,
) async {
  await tester.pumpWidget(app(const SizedBox()));
  final context = tester.element(find.byType(SizedBox).last);
  TextSpan build(GlazeEditingController controller) => controller.buildTextSpan(
    context: context,
    withComposing: true,
    style: _style,
  );
  return build;
}

GlazeEditingController _controller(
  String text, {
  Language? language,
  List<GlazeLineOverlay>? Function(int line)? overlaysForLine,
}) {
  final controller = GlazeEditingController(
    text: text,
    language: language ?? dartLanguage,
    theme: GlazeThemes.oneDark,
    overlaysForLine: overlaysForLine,
  );
  addTearDown(controller.dispose);
  return controller;
}

/// The underlined text of [span].
String _underlined(InlineSpan span) {
  final out = StringBuffer();
  void walk(InlineSpan span, bool above) {
    final text = span as TextSpan;
    final here = above || text.style?.decoration == TextDecoration.underline;
    if (here) {
      out.write(text.text ?? '');
    }
    for (final child in text.children ?? const <InlineSpan>[]) {
      walk(child, here);
    }
  }

  walk(span, false);
  return out.toString();
}

/// The underlined text without line breaks: a line of the range does not
/// underline its own, the text outside it does.
String _underlinedText(InlineSpan span) =>
    _underlined(span).replaceAll('\r', '').replaceAll('\n', '');

/// Every color used under [span].
Set<Color?> _colors(InlineSpan span) {
  final out = <Color?>{};
  span.visitChildren((child) {
    out.add(child.style?.color);
    return true;
  });
  return out;
}

String _random(Random random, int parts) => List.generate(
  parts,
  (_) => _parts[random.nextInt(_parts.length)],
).join();

/// An offset of [text] that does not split a surrogate pair.
int _offset(Random random, String text) {
  final at = random.nextInt(text.length + 1);
  return at > 0 && at < text.length && (text.codeUnitAt(at) & 0xFC00) == 0xDC00
      ? at - 1
      : at;
}

/// What opens something that restyles the lines below.
const _openers = ['/*', '"""', "'''"];

/// Edits, moves and clears the range, changes the language and the search at
/// random, and compares with a controller that never had a range.
Future<void> _compare(
  WidgetTester tester, {
  required int seed,
  required String text,
  required int rounds,
}) async {
  final random = Random(seed);
  final build = await _builder(tester);
  final full = _controller(text);
  final windowed = _controller(text);
  var lines = '\n'.allMatches(text).length + 1;
  var first = 0;
  var length = 10;
  windowed.coloredLines = (first: first, last: first + length);
  final searches = [
    for (final controller in [full, windowed])
      GlazeSearchController()..attachSource(controller.document),
  ];
  for (final (i, controller) in [full, windowed].indexed) {
    addTearDown(searches[i].dispose);
    controller.searchController = searches[i];
  }
  var python = false;

  for (var round = 0; round < rounds; round++) {
    final reason = 'seed $seed, round $round';
    var value = full.value;
    final action = random.nextInt(12);
    var cleared = false;
    if (action < 5) {
      final old = value.text;
      // Mostly near the range, where typing happens.
      final near = windowed.document.lineCount > first && action < 3;
      final from = near
          ? _offset(
              random,
              old.substring(
                0,
                min(old.length, windowed.document.lineStart(first) + 40),
              ),
            )
          : _offset(random, old);
      var to = min(old.length, from + (action == 4 ? random.nextInt(60) : 0));
      if (to < old.length && (old.codeUnitAt(to) & 0xFC00) == 0xDC00) {
        to++;
      }
      final inserted = _random(random, random.nextInt(4));
      final next = old.replaceRange(from, to, inserted);
      value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: from + inserted.length),
      );
    } else if (action == 5 && value.text.isNotEmpty) {
      final a = _offset(random, value.text);
      final b = _offset(random, value.text);
      value = value.copyWith(
        composing: TextRange(start: min(a, b), end: max(a, b)),
      );
    } else if (action < 8) {
      lines = full.document.lineCount;
      first = random.nextInt(lines + 5) - 2;
      length = random.nextInt(30);
      first = max(first, 0);
    } else if (action < 10) {
      // No range, and an edit before anything is built again.
      cleared = true;
      windowed.coloredLines = null;
      final line = min(first + random.nextInt(3), full.document.lineCount - 1);
      final at = full.document.lineStart(line);
      final opener = _openers[random.nextInt(_openers.length)];
      value = TextEditingValue(
        text: value.text.replaceRange(at, at, opener),
        selection: TextSelection.collapsed(offset: at + opener.length),
      );
    } else if (action == 10) {
      python = !python;
      for (final controller in [full, windowed]) {
        controller.setLanguage(
          language: python ? pythonLanguage : dartLanguage,
        );
      }
    } else {
      final query = ['', 'a', 'f(', '/*', '1'][random.nextInt(5)];
      for (final search in searches) {
        search.setQuery(query);
      }
    }
    full.value = value;
    windowed.value = value;
    if (!cleared) {
      windowed.coloredLines = (first: first, last: first + length);
    }
    // Sometimes the next changes come before anything is built again, or
    // before anything is caught up.
    if (random.nextInt(4) == 0 && round != rounds - 1) {
      continue;
    }
    final settle = random.nextInt(3) > 0 || round == rounds - 1;
    var root = build(windowed);
    expect(root.toPlainText(), value.text, reason: reason);
    build(full);
    if (!settle) {
      continue;
    }
    await tester.pumpAndSettle();
    root = build(windowed);
    final expected = build(full);
    expect(root.toPlainText(), value.text, reason: reason);
    expect(_underlinedText(root), _underlinedText(expected), reason: reason);
    final end = windowed.document.lineCount - 1;
    final from = cleared ? 0 : min(first, end);
    final to = cleared ? end : min(first + length, end);
    for (var line = 0; line <= end; line++) {
      expect(
        windowed.cachedLineSpan(line),
        line < from || line > to ? isNull : full.cachedLineSpan(line),
        reason: '$reason, line $line of $from..$to',
      );
    }
  }
}

void main() {
  testWidgets('random edits color a short text as without a range', (
    tester,
  ) async {
    for (var seed = 0; seed < 12; seed++) {
      await _compare(
        tester,
        seed: seed,
        text: _random(Random(seed), 300),
        rounds: 80,
      );
    }
  });

  testWidgets('random edits color a long text as without a range', (
    tester,
  ) async {
    for (var seed = 0; seed < 3; seed++) {
      final random = Random(seed);
      final text = List.generate(
        3000,
        (i) => i % 7 == 0 ? _random(random, 6) : 'f($i) { a[$i]; }',
      ).join(seed.isEven ? '\n' : '\r\n');
      await _compare(tester, seed: seed, text: text, rounds: 60);
    }
  });

  testWidgets('the text outside the range is one plain span on each side', (
    tester,
  ) async {
    final build = await _builder(tester);
    final asked = <int>{};
    final controller = _controller(
      'var a;\r\nvar b;\r\nvar c;\r\nvar d;\r',
      overlaysForLine: (line) {
        asked.add(line);
        return null;
      },
    )..coloredLines = (first: 1, last: 2);
    final root = build(controller);
    expect(root.toPlainText(), controller.text);
    expect(asked, {1, 2});
    final first = root.children!.first as TextSpan;
    final last = root.children!.last as TextSpan;
    expect(first.text, 'var a;\r\n');
    expect(last.text, '\r\nvar d;\r');
    expect(first.children, isNull);
    expect(last.children, isNull);
    expect(first.style, _style);
    expect(last.style, _style);
  });

  testWidgets('every range keeps the text of the value', (tester) async {
    final build = await _builder(tester);
    for (final text in ['', '\n', '\r\n', '\r', 'a', 'a\r\n', 'a\r\nb\r\n']) {
      final controller = _controller(text);
      for (var first = -1; first < 4; first++) {
        for (var last = -1; last < 4; last++) {
          controller.coloredLines = (first: first, last: last);
          expect(build(controller).toPlainText(), text);
        }
      }
    }
  });

  testWidgets('a range past the end is clamped, also as the text shrinks', (
    tester,
  ) async {
    final build = await _builder(tester);
    final controller = _controller('a\nb\nc')
      ..coloredLines = (first: 10, last: 20);
    expect(build(controller).toPlainText(), 'a\nb\nc');
    expect(controller.cachedLineSpan(2), isNotNull);
    expect(controller.cachedLineSpan(1), isNull);
    controller.text = 'a';
    expect(build(controller).toPlainText(), 'a');
    expect(controller.cachedLineSpan(0), isNotNull);
    controller.text = '';
    expect(build(controller).toPlainText(), '');
    // The range stays as set, so a longer text is colored there again.
    controller.text = List.filled(40, 'x').join('\n');
    build(controller);
    expect(controller.coloredLines, (first: 10, last: 20));
    expect(controller.cachedLineSpan(9), isNull);
    expect(controller.cachedLineSpan(10), isNotNull);
    expect(controller.cachedLineSpan(20), isNotNull);
    expect(controller.cachedLineSpan(21), isNull);
  });

  testWidgets('listeners hear of a range only when the lines change', (
    tester,
  ) async {
    final build = await _builder(tester);
    var heard = 0;
    final controller = _controller('a\nb\nc')
      ..addListener(() => heard++)
      ..coloredLines = null;
    expect(heard, 0);
    controller.coloredLines = (first: 1, last: 9);
    expect(heard, 1);
    final root = build(controller);
    controller
      ..coloredLines = (first: 1, last: 9)
      ..coloredLines = (first: 1, last: 12);
    expect(heard, 1);
    expect(identical(build(controller), root), isTrue);
    controller.coloredLines = (first: 0, last: 12);
    expect(heard, 2);
    controller.coloredLines = null;
    expect(heard, 3);
  });

  testWidgets('a range may be set while a frame is built', (tester) async {
    final controller = _controller('var a;\nvar b;\nvar c;');
    final range = ValueNotifier(0);
    addTearDown(range.dispose);
    await tester.pumpWidget(
      app(
        Column(
          children: [
            TextField(controller: controller, maxLines: 3),
            ValueListenableBuilder(
              valueListenable: range,
              builder: (_, line, _) {
                controller.coloredLines = (first: line, last: line);
                return const SizedBox();
              },
            ),
          ],
        ),
      ),
    );
    range.value = 2;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final editable = tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable;
    expect(
      (editable.text! as TextSpan).children!.first.toPlainText(),
      'var a;\nvar b;\n',
    );
  });

  testWidgets('a caret move with a range returns the same root span', (
    tester,
  ) async {
    final build = await _builder(tester);
    final controller = _controller(List.filled(100, 'var a;').join('\n'))
      ..coloredLines = (first: 20, last: 30);
    final root = build(controller);
    await tester.pumpAndSettle();
    final settled = build(controller);
    controller.selection = const TextSelection.collapsed(offset: 3);
    expect(identical(build(controller), settled), isTrue);
    expect(root.toPlainText(), controller.text);
  });

  testWidgets('composing is underlined inside and outside the range', (
    tester,
  ) async {
    final build = await _builder(tester);
    const text = 'aaa\nbbb\nccc\nd😀d\neee';
    final controller = _controller(text)..coloredLines = (first: 1, last: 2);
    for (final (start, end) in [
      (0, 2), // above
      (2, 6), // across the start
      (5, 7), // inside
      (9, 14), // across the end
      (13, 15), // below, half of an emoji at each end of 14
      (17, 20), // below
      (0, 20), // all
    ]) {
      controller.value = TextEditingValue(
        text: text,
        composing: TextRange(start: start, end: end),
      );
      final root = build(controller);
      expect(root.toPlainText(), text);
      // Line breaks inside the range are not underlined, as without one.
      final full = _controller(text)..value = controller.value;
      expect(
        _underlinedText(root),
        _underlinedText(build(full)),
        reason: '$start..$end',
      );
    }
    controller.value = const TextEditingValue(
      text: text,
      composing: TextRange(start: 14, end: 15),
    );
    expect(_underlined(build(controller)), '😀');
  });

  testWidgets('a block comment above the range colors it', (tester) async {
    final build = await _builder(tester);
    final comment = GlazeThemes.oneDark.tokens.comment?.color;
    final text = List.filled(5000, 'final y = 1;').join('\n');
    final controller = _controller(text)
      ..coloredLines = (first: 4000, last: 4010);
    build(controller);
    await tester.pumpAndSettle();
    build(controller);
    expect(controller.cachedLineSpan(4005)?.style?.color, isNot(comment));

    controller.text = '/*\n$text';
    build(controller);
    await tester.pumpAndSettle();
    build(controller);
    expect(controller.cachedLineSpan(4005)?.style?.color, comment);

    // And in a text that never had a build without it.
    final opened = _controller('/*\n$text')
      ..coloredLines = (first: 4000, last: 4010);
    build(opened);
    await tester.pumpAndSettle();
    build(opened);
    expect(opened.cachedLineSpan(4005)?.style?.color, comment);
  });

  testWidgets('bracket depth far down is plain until it is known', (
    tester,
  ) async {
    final build = await _builder(tester);
    const palette = GlazeBracketPalette.dark;
    final controller = _controller(
      ['{', '{', ...List.filled(5000, 'a;'), '()'].join('\n'),
    )..coloredLines = (first: 5002, last: 5002);
    var notified = 0;
    controller.addListener(() => notified++);
    final colored = {palette.colorAt(0), palette.colorAt(1)};
    expect(_colors(build(controller)).intersection(colored), isEmpty);
    await tester.pumpAndSettle();
    expect(notified, greaterThan(0));
    build(controller);
    expect(
      _colors(controller.cachedLineSpan(5002)!),
      contains(palette.colorAt(2)),
    );

    // An edit above the range changes the depth there.
    controller.text = controller.text.replaceFirst('{', 'b');
    build(controller);
    await tester.pumpAndSettle();
    build(controller);
    expect(
      _colors(controller.cachedLineSpan(5002)!),
      contains(palette.colorAt(1)),
    );
  });

  testWidgets('bracket depth near the top is known at once', (tester) async {
    final build = await _builder(tester);
    final controller = _controller(
      ['{', ...List.filled(5000, 'a;')..[199] = '()'].join('\n'),
    )..coloredLines = (first: 200, last: 200);
    build(controller);
    expect(
      _colors(controller.cachedLineSpan(200)!),
      contains(GlazeBracketPalette.dark.colorAt(1)),
    );
  });

  testWidgets('the work per key and per move depends on the range', (
    tester,
  ) async {
    final build = await _builder(tester);
    final asked = <int>[];
    final text = List.filled(20000, 'f(a) {}').join('\n');
    final controller = _controller(
      text,
      overlaysForLine: (line) {
        asked.add(line);
        return null;
      },
    )..coloredLines = (first: 10000, last: 10050);
    build(controller);
    await tester.pumpAndSettle();
    build(controller);

    /// Lines asked about and line strings made by one build.
    (int, int) cost() {
      asked.clear();
      final made = controller.document.linesMade;
      build(controller);
      return (asked.length, controller.document.linesMade - made);
    }

    final at = controller.document.lineStart(10020);
    controller.text = controller.text.replaceRange(at, at, 'x');
    var (overlays, made) = cost();
    expect(overlays, 31); // from the edit to the end of the range
    expect(made, lessThan(70));

    controller.coloredLines = (first: 10001, last: 10051);
    (overlays, made) = cost();
    expect(overlays, 1);
    expect(made, lessThan(3));
  });

  testWidgets('language and theme changes restyle the range', (tester) async {
    final build = await _builder(tester);
    final text = List.filled(50, '# if (x) return 1;').join('\n');
    final windowed = _controller(text)..coloredLines = (first: 10, last: 20);
    final full = _controller(text);
    void same() {
      expect(build(windowed).toPlainText(), text);
      build(full);
      for (var i = 10; i <= 20; i++) {
        expect(windowed.cachedLineSpan(i), full.cachedLineSpan(i));
      }
    }

    same();
    for (final controller in [windowed, full]) {
      controller.setLanguage(language: pythonLanguage);
    }
    same();
    await tester.pumpAndSettle();
    for (final controller in [windowed, full]) {
      controller.theme = GlazeThemes.dark;
    }
    same();
  });

  testWidgets('an edit right after the range is cleared restyles below', (
    tester,
  ) async {
    final build = await _builder(tester);
    const text = 'a;\nfinal b = 1;\nfinal c = 2;\nfinal d = 3;\n';
    final controller = _controller(text)..coloredLines = (first: 0, last: 4);
    build(controller);
    await tester.pumpAndSettle();
    build(controller);
    controller
      ..coloredLines = null
      ..text = '/*$text';
    build(controller);
    await tester.pumpAndSettle();
    final fresh = _controller('/*$text');
    expect(build(controller), build(fresh));
  });

  testWidgets('a language change finds the bracket depth anew', (
    tester,
  ) async {
    final build = await _builder(tester);
    // Python takes what follows `#` for a comment, Dart does not.
    final controller = _controller(
      ['# {', ...List.filled(1000, 'a'), '()'].join('\n'),
    )..coloredLines = (first: 1001, last: 1001);
    const palette = GlazeBracketPalette.dark;
    Future<Set<Color?>> colors() async {
      build(controller);
      await tester.pumpAndSettle();
      build(controller);
      return _colors(controller.cachedLineSpan(1001)!);
    }

    expect(await colors(), contains(palette.colorAt(1)));
    controller.setLanguage(language: pythonLanguage);
    expect(await colors(), contains(palette.colorAt(0)));
  });

  testWidgets('without a range again, every line is colored', (tester) async {
    final build = await _builder(tester);
    final text = ['/*', ...List.filled(3000, 'a;'), '*/ f() {}'].join('\n');
    final controller = _controller(text);
    build(controller);
    controller.coloredLines = (first: 2000, last: 2010);
    build(controller);
    // Edits while nothing is known about the lines outside the range.
    controller.text = 'b\n$text';
    build(controller);
    controller.coloredLines = null;
    // An edit at the far end, before any build.
    controller.text = '${controller.text}\n/* c';
    controller.text = 'd\n${controller.text}';
    build(controller);
    await tester.pumpAndSettle();
    final again = build(controller);
    final fresh = _controller(controller.text);
    build(fresh);
    await tester.pumpAndSettle();
    expect(again, build(fresh));
    expect(again.toPlainText(), controller.text);

    controller.text = controller.text.replaceFirst('/*', '');
    fresh.text = controller.text;
    build(controller);
    await tester.pumpAndSettle();
    expect(build(controller), build(fresh));
  });
}
