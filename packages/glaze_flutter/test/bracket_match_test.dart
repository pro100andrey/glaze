import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze/lexer.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:glaze_flutter/src/editing/bracket_match.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

const _style = TextStyle(fontSize: 13);
const _mark = Color(0x4461AFEF);

/// [text] highlighted as [language], and the offset of the `|` in it.
(Highlighter, int) _at(String text, [Language? language]) {
  final caret = text.indexOf('|');
  final highlighter = Highlighter.fromString(
    language ?? dartLanguage,
    text.substring(0, caret) + text.substring(caret + 1),
  );
  return (highlighter, caret);
}

/// The offsets of the pair at the `|` of [text].
List<int>? _pair(String text, [Language? language]) {
  final (highlighter, caret) = _at(text, language);
  final lines = text.substring(0, caret).split('\n');
  final found = findGlazeBrackets(
    highlighter,
    lines.length - 1,
    lines.last.length,
  );
  if (found == null) {
    return null;
  }
  final all = text.replaceFirst('|', '').split('\n');
  int offset(GlazeBracketPosition at) =>
      all.take(at.line).fold(at.column, (sum, line) => sum + line.length + 1);
  return [offset(found.open), offset(found.close)];
}

/// Lines that note the lowest and the highest one read.
final class _Lines implements LineSource {
  _Lines(this.text);

  final SourceDocument text;
  final read = <int>{};

  @override
  int get lineCount => text.lineCount;

  @override
  String line(int index) {
    read.add(index);
    return text.line(index);
  }

  @override
  String readLine(int index) => line(index);

  @override
  int lineLength(int index) {
    read.add(index);
    return text.lineLength(index);
  }

  @override
  int codeUnitAt(int index, int offset) => text.codeUnitAt(index, offset);

  @override
  bool isAsciiLine(int index) => text.isAsciiLine(index);

  @override
  void feedScanner(TokenScanner scanner, int index, {bool first = false}) =>
      text.feedScanner(scanner, index, first: first);
}

/// Parts of random texts.
const _parts = [
  'a',
  ' ',
  '(',
  ')',
  '(',
  ')',
  '{',
  '}',
  '[',
  ']',
  '"',
  r'${',
  '/*',
  '*/',
  '//',
  '\n',
  '\n',
  '\r\n',
  '😀',
];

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

/// The match of the bracket at [column] of [line], found unit by unit.
GlazeBracketPosition? _slowMatch(Highlighter h, int line, int column) {
  if (!isGlazeBracket(h, line, column)) {
    return null;
  }
  const brackets = '()[]{}';
  final unit = h.line(line)[column];
  final at = brackets.indexOf(unit);
  final step = at.isEven ? 1 : -1;
  final other = brackets[at + step];
  var depth = 0;
  for (var i = line; i >= 0 && i < h.lineCount; i += step) {
    final text = h.line(i);
    var j = i == line ? column + step : (step > 0 ? 0 : text.length - 1);
    for (; j >= 0 && j < text.length; j += step) {
      if (text[j] != unit && text[j] != other || !isGlazeBracket(h, i, j)) {
        continue;
      }
      if (text[j] == unit) {
        depth++;
      } else if (depth-- == 0) {
        return (line: i, column: j);
      }
    }
  }
  return null;
}

Future<TextSpan Function(GlazeEditingController)> _builder(
  WidgetTester tester, {
  bool composing = true,
}) async {
  await tester.pumpWidget(app(const SizedBox()));
  final context = tester.element(find.byType(SizedBox).last);
  TextSpan build(GlazeEditingController controller) => controller.buildTextSpan(
    context: context,
    withComposing: composing,
    style: _style,
  );
  return build;
}

GlazeEditingController _controller(
  String text, {
  int? caret,
  Language? language,
  GlazeThemeData? theme,
  bool matchBrackets = true,
}) {
  final controller = GlazeEditingController(
    text: text,
    language: language ?? dartLanguage,
    theme: theme ?? GlazeThemes.oneDark,
    matchBrackets: matchBrackets,
  );
  if (caret != null) {
    controller.selection = TextSelection.collapsed(offset: caret);
  }
  addTearDown(controller.dispose);
  return controller;
}

void _move(GlazeEditingController controller, int caret) =>
    controller.selection = TextSelection.collapsed(offset: caret);

/// The offsets of the units of [span] whose style satisfies [test].
List<int> _where(TextSpan span, bool Function(TextStyle style) test) {
  final out = <int>[];
  var offset = 0;
  void walk(TextSpan span, bool above) {
    final style = span.style;
    final here = above || style != null && test(style);
    final length = span.text?.length ?? 0;
    if (here) {
      out.addAll(List.generate(length, (i) => offset + i));
    }
    offset += length;
    for (final child in span.children ?? const <InlineSpan>[]) {
      walk(child as TextSpan, here);
    }
  }

  walk(span, false);
  return out;
}

List<int> _marked(TextSpan span) =>
    _where(span, (style) => style.backgroundColor == _mark);

List<int> _underlined(TextSpan span) =>
    _where(span, (style) => style.decoration == TextDecoration.underline);

/// Compares a controller after many edits, moves and undos with a fresh one.
Future<void> _compare(
  WidgetTester tester, {
  required int seed,
  required String text,
  required int rounds,
}) async {
  final random = Random(seed);
  final build = await _builder(tester);
  final controller = _controller(text);
  final history = <TextEditingValue>[controller.value];
  var python = false;
  ({int first, int last})? range;

  for (var round = 0; round < rounds; round++) {
    final reason = 'seed $seed, round $round';
    var value = controller.value;
    final action = random.nextInt(16);
    if (action >= 14) {
      // An edit behind the caret, which stays where it is.
      final caret = max(value.selection.end, 0);
      final old = value.text;
      final from = min(old.length, caret + 1 + random.nextInt(40));
      if (from < old.length && (old.codeUnitAt(from) & 0xFC00) != 0xDC00) {
        value = value.copyWith(
          text: old.replaceRange(from, from, _random(random, 2)),
        );
      }
    } else if (action < 4) {
      final old = value.text;
      final from = _offset(random, old);
      var to = min(old.length, from + (action == 3 ? random.nextInt(20) : 0));
      if (to < old.length && (old.codeUnitAt(to) & 0xFC00) == 0xDC00) {
        to++;
      }
      final inserted = _random(random, random.nextInt(3));
      value = TextEditingValue(
        text: old.replaceRange(from, to, inserted),
        selection: TextSelection.collapsed(offset: from + inserted.length),
      );
    } else if (action < 9) {
      // Next to a bracket, on either side of it.
      var at = _offset(random, value.text);
      final found = value.text.indexOf(RegExp(r'[(){}\[\]]'), at);
      if (found >= 0) {
        at = found + random.nextInt(2);
      }
      value = value.copyWith(selection: TextSelection.collapsed(offset: at));
    } else if (action == 9) {
      value = history[random.nextInt(history.length)];
    } else if (action == 10) {
      python = !python;
      controller.setLanguage(language: python ? pythonLanguage : dartLanguage);
    } else if (action == 11) {
      final first = random.nextInt(controller.document.lineCount);
      range = random.nextBool()
          ? null
          : (first: first, last: first + random.nextInt(20));
      controller.coloredLines = range;
    } else if (action == 12) {
      controller.matchBrackets = !controller.matchBrackets;
    } else if (value.text.isNotEmpty) {
      value = value.copyWith(
        selection: TextSelection(
          baseOffset: 0,
          extentOffset: _offset(random, value.text),
        ),
      );
    }
    controller.value = value;
    history.add(value);
    // Sometimes the next changes come before anything is built again.
    if (random.nextInt(5) == 0 && round != rounds - 1) {
      continue;
    }
    var root = build(controller);
    expect(root.toPlainText(), value.text, reason: reason);
    if (random.nextInt(3) == 0 && round != rounds - 1) {
      continue;
    }
    await tester.pumpAndSettle();
    root = build(controller);
    final fresh =
        _controller(
            value.text,
            language: python ? pythonLanguage : dartLanguage,
            matchBrackets: controller.matchBrackets,
          )
          ..value = value
          ..coloredLines = range;
    build(fresh);
    await tester.pumpAndSettle();
    final expected = build(fresh);
    expect(_marked(root), _marked(expected), reason: reason);
    expect(root, expected, reason: reason);
  }
}

void main() {
  group('the search', () {
    test('tries the bracket before the caret, then the one after', () {
      expect(_pair('a(b)|[c]'), [1, 3]);
      expect(_pair('a(b)[|c]'), [4, 6]);
      expect(_pair('a|(b)'), [1, 3]);
      expect(_pair('a)|(b)'), [2, 4]);
      expect(_pair('a|b'), null);
      expect(_pair('|'), null);
    });

    test('counts the brackets of one pair alone', () {
      expect(_pair('|([)]'), [0, 2]);
      expect(_pair('([|)]'), [1, 3]);
      expect(_pair('|{(}'), [0, 2]);
    });

    test('passes over strings, comments, escapes and regexes', () {
      expect(_pair('f(|")")'), [1, 5]);
      expect(_pair('f(|/*)*/)'), [1, 7]);
      expect(_pair('f(|// )\n)'), [1, 7]);
      expect(_pair('/// )|'), null);
      expect(_pair(r'f(|"\)")'), [1, 6]);
      expect(_pair('f(|/)/)', javascriptLanguage), [1, 5]);
      expect(_pair('"(|)"'), null);
      expect(_pair('|{"a}": 1}', jsonLanguage), [0, 8]);
    });

    test('matches the delimiters of an interpolation', () {
      expect(_pair(r'"${|a}"'), [2, 4]);
      expect(_pair(r'"${f(x)}|"'), [2, 7]);
      expect(_pair(r'"${f(|x)}"'), [4, 6]);
      expect(_pair(r'{ "${ {} }" |}'), [0, 12]);
      expect(_pair(r'"\(|f(x))"', swiftLanguage), [2, 7]);
    });

    test('goes over lines, CRLF and surrogate pairs', () {
      expect(_pair('{\r\n  😀(\r\n)\r\n}|'), [0, 13]);
      expect(_pair('(\n(\n)\n|)'), [0, 6]);
      expect(_pair('((\n)()\n(())\n|)'), [0, 12]);
      expect(_pair('(\n)()\n(())\n|)'), null);
    });

    test('finds what a unit by unit search finds', () {
      for (var seed = 0; seed < 200; seed++) {
        final highlighter = Highlighter.fromString(
          dartLanguage,
          _random(Random(seed), 120),
        );
        for (var line = 0; line < highlighter.lineCount; line++) {
          for (var at = 0; at < highlighter.lineLength(line); at++) {
            expect(
              matchGlazeBracket(highlighter, line, at),
              _slowMatch(highlighter, line, at),
              reason: 'seed $seed, line $line, column $at',
            );
          }
        }
      }
    });

    test('reads 2,000 lines at most, with the line of the bracket', () {
      Highlighter lines(int between, _Lines Function(_Lines) keep) =>
          Highlighter(
            dartLanguage,
            keep(_Lines(SourceDocument.fromString('{\n${'x\n' * between}}'))),
          );
      late _Lines source;
      _Lines keep(_Lines lines) => source = lines;

      var h = lines(1998, keep);
      expect(matchGlazeBracket(h, 0, 0), (line: 1999, column: 0));
      expect(matchGlazeBracket(h, 1999, 0), (line: 0, column: 0));

      h = lines(1999, keep);
      expect(matchGlazeBracket(h, 0, 0), null);
      expect(matchGlazeBracket(h, 2000, 0), null);

      h = lines(5000, keep);
      source.read.clear();
      expect(matchGlazeBracket(h, 0, 0), null);
      expect(source.read.reduce(max), 1999);
      source.read.clear();
      expect(matchGlazeBracket(h, 5001, 0), null);
      expect(source.read.reduce(min), 3002);

      expect(matchGlazeBracket(h, 0, 0, maxLines: 1), null);
      expect(matchGlazeBracket(h, 0, 5), null);
      expect(matchGlazeBracket(h, 0, -1), null);
    });
  });

  group('the controller', () {
    testWidgets('marks nothing unless asked to', (tester) async {
      final build = await _builder(tester);
      final controller = _controller('f(x)', caret: 2, matchBrackets: false);
      expect(controller.matchBrackets, isFalse);
      final root = build(controller);
      expect(_marked(root), isEmpty);
      _move(controller, 4);
      expect(build(controller), same(root));
    });

    testWidgets('marks both brackets and follows the caret', (tester) async {
      final build = await _builder(tester);
      final controller = _controller('a(b)\nc[\nd]\ne', caret: 2);
      var root = build(controller);
      expect(_marked(root), [1, 3]);

      // The same pair, from other places next to it.
      for (final caret in [1, 3, 4]) {
        _move(controller, caret);
        expect(build(controller), same(root), reason: 'caret $caret');
      }

      final lines = [for (var i = 0; i < 4; i++) controller.cachedLineSpan(i)];
      _move(controller, 7);
      root = build(controller);
      expect(_marked(root), [6, 9]);
      expect(controller.cachedLineSpan(0), isNot(same(lines[0])));
      expect(controller.cachedLineSpan(1), isNot(same(lines[1])));
      expect(controller.cachedLineSpan(2), isNot(same(lines[2])));
      expect(controller.cachedLineSpan(3), same(lines[3]));

      // No pair, then no pair again.
      _move(controller, 12);
      root = build(controller);
      expect(_marked(root), isEmpty);
      _move(controller, 11);
      expect(build(controller), same(root));

      _move(controller, 2);
      expect(_marked(build(controller)), [1, 3]);
      controller.selection = const TextSelection(
        baseOffset: 2,
        extentOffset: 3,
      );
      expect(_marked(build(controller)), isEmpty);
      controller.selection = const TextSelection.collapsed(offset: -1);
      expect(_marked(build(controller)), isEmpty);
    });

    testWidgets('searches again after an edit away from the caret', (
      tester,
    ) async {
      final build = await _builder(tester);
      final controller = _controller('(a) b)', caret: 1);
      expect(_marked(build(controller)), [0, 2]);
      controller.value = const TextEditingValue(
        text: '(a  b)',
        selection: TextSelection.collapsed(offset: 1),
      );
      expect(_marked(build(controller)), [0, 5]);
    });

    testWidgets('searches again in another language', (tester) async {
      final build = await _builder(tester);
      final controller = _controller('(#)\n)', caret: 1);
      expect(_marked(build(controller)), [0, 2]);
      controller.setLanguage(language: pythonLanguage);
      expect(_marked(build(controller)), [0, 4]);
    });

    testWidgets('searches again when a second bracket is at the caret', (
      tester,
    ) async {
      final build = await _builder(tester);
      final controller = _controller(')()', caret: 0);
      expect(_marked(build(controller)), isEmpty);
      _move(controller, 1);
      expect(_marked(build(controller)), [1, 2]);
    });

    testWidgets('keeps the mark with its lines as lines come in above', (
      tester,
    ) async {
      final build = await _builder(tester);
      final controller = _controller('x\n(\n)', caret: 3);
      build(controller);
      final kept = controller.cachedLineSpan(2);
      controller.value = const TextEditingValue(
        text: 'x\ny\n(\n)',
        selection: TextSelection.collapsed(offset: 5),
      );
      expect(_marked(build(controller)), [4, 6]);
      expect(controller.cachedLineSpan(3), same(kept));
    });

    testWidgets('can be turned on and off', (tester) async {
      final build = await _builder(tester);
      final controller = _controller('f(x)', caret: 2, matchBrackets: false);
      build(controller);
      var told = 0;
      controller
        ..addListener(() => told++)
        ..matchBrackets = true;
      expect(_marked(build(controller)), [1, 3]);
      controller
        ..matchBrackets = true
        ..matchBrackets = false;
      expect(_marked(build(controller)), isEmpty);
      expect(told, 2);
    });

    testWidgets('leaves a bracket outside the colored lines plain', (
      tester,
    ) async {
      final build = await _builder(tester);
      final controller = _controller('(\nx\n)', caret: 5)
        ..coloredLines = (first: 1, last: 2);
      expect(_marked(build(controller)), [4]);
      controller.coloredLines = (first: 0, last: 2);
      expect(_marked(build(controller)), [0, 4]);
    });

    testWidgets('lies over search matches and overlays, under composing', (
      tester,
    ) async {
      final build = await _builder(tester);
      final theme = GlazeThemes.oneDark.copyWith(
        overlays: GlazeThemes.oneDark.overlays.copyWith(
          matchingBracketStyle: const TextStyle(
            backgroundColor: _mark,
            decoration: TextDecoration.lineThrough,
          ),
        ),
      );
      final controller = _controller('f(x)', theme: theme as GlazeThemeData);
      final search = GlazeSearchController()..attachSource(controller.document);
      addTearDown(search.dispose);
      controller
        ..searchController = search
        ..value = const TextEditingValue(
          text: 'f(x)',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 1, end: 3),
        );
      search.setQuery('(x');
      final root = build(controller);
      expect(_marked(root), [1, 3]);
      expect(_underlined(root), [1, 2]);
    });

    testWidgets('a bold mark style does not move the text', (tester) async {
      // The futures of the fonts must be made outside the fake time.
      await tester.runAsync(() async {
        final fonts =
            '${Platform.environment['FLUTTER_ROOT']}'
            '/bin/cache/artifacts/material_fonts';
        final loader = FontLoader('Proportional');
        for (final weight in ['Regular', 'Medium', 'Bold']) {
          final bytes = File('$fonts/Roboto-$weight.ttf').readAsBytesSync();
          loader.addFont(Future.value(ByteData.sublistView(bytes)));
        }
        await loader.load();
      });

      final base = GlazeThemes.oneDark.overlays.matchingBracketStyle;
      expect(base.fontWeight, isNotNull);
      const style = TextStyle(fontFamily: 'Proportional', fontSize: 100);
      double width(InlineSpan span) {
        final painter = TextPainter(
          text: span,
          textDirection: TextDirection.ltr,
        )..layout();
        addTearDown(painter.dispose);
        return painter.width;
      }

      // The font tells a bold bracket from a plain one.
      expect(
        width(TextSpan(text: '()' * 8, style: style.merge(base))),
        isNot(width(TextSpan(text: '()' * 8, style: style))),
      );

      await tester.pumpWidget(app(const SizedBox()));
      final context = tester.element(find.byType(SizedBox).last);
      final controller = _controller('((((((((x))))))))', caret: 0);
      TextSpan build() => controller.buildTextSpan(
        context: context,
        withComposing: true,
        style: style,
      );
      controller.matchBrackets = false;
      final plain = width(build());
      controller.matchBrackets = true;
      for (var caret = 1; caret <= 8; caret++) {
        _move(controller, caret);
        final root = build();
        expect(_marked(root), hasLength(2));
        expect(width(root), plain);
      }
    });

    for (final ranged in [false, true]) {
      testWidgets(
        'corrects a mark read from a guess, ranged: $ranged',
        (tester) async {
          final build = await _builder(tester);
          final text = '/*\n${'x\n' * 2000}f(y)\n*/';
          final caret = text.indexOf('y');
          final controller = _controller(text, caret: caret);
          if (ranged) {
            controller.coloredLines = (first: 1990, last: 2010);
          }
          final first = build(controller);
          if (ranged) {
            expect(_marked(first), [caret - 1, caret + 1]);
          }
          await tester.pumpAndSettle();
          expect(_marked(build(controller)), isEmpty);
        },
      );
    }

    testWidgets('corrects a match read from a guess', (tester) async {
      final build = await _builder(tester);
      // The `{` in the long comment is taken for code until catch-up.
      final text = '{\n/*\n${'x\n' * 1000}{\n${'x\n' * 100}*/\n${'x\n' * 400}}';
      final lines = '\n'.allMatches(text).length;
      final controller = _controller(text, caret: text.length)
        ..coloredLines = (first: 1000, last: lines);
      final guessed = text.lastIndexOf('{');
      expect(_marked(build(controller)), [guessed, text.length - 1]);
      await tester.pumpAndSettle();
      expect(_marked(build(controller)), [text.length - 1]);
    });

    testWidgets('a random run marks as a fresh controller does', (
      tester,
    ) async {
      for (var seed = 0; seed < 12; seed++) {
        await _compare(
          tester,
          seed: seed,
          text: _random(Random(seed), 120),
          rounds: 120,
        );
      }
    });

    testWidgets('a random run over a long text does too', (tester) async {
      for (var seed = 0; seed < 3; seed++) {
        final random = Random(seed);
        final text = List.generate(
          800,
          (i) => i % 7 == 0 ? _random(random, 6) : 'f($i) { a[$i]; }',
        ).join(seed.isEven ? '\n' : '\r\n');
        await _compare(tester, seed: seed, text: text, rounds: 60);
      }
    });
  });
}
