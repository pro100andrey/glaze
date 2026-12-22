/// Regression and differential tests for successive edits: whatever order
/// edits, reads and catch-up come in, [Highlighter] must agree with a fresh
/// batch highlight of the same text.
library;

import 'dart:math';

import 'package:glaze/glaze.dart';
import 'package:test/test.dart';

/// Speculation distance no document in these tests reaches.
const int _never = 1 << 30;

bool _same(LineTokens a, LineTokens b) {
  if (a.count != b.count) {
    return false;
  }
  for (var i = 0; i < a.count; i++) {
    if (a.arena[a.offset + i] != b.arena[b.offset + i]) {
      return false;
    }
  }
  return true;
}

/// Lines of [h] in `[from, to)` that differ from a fresh highlight of [text].
List<int> _wrongLines(Highlighter h, String text, [int from = 0, int? to]) {
  final truth = h.language.highlight(text);
  return [
    for (var i = from; i < (to ?? truth.lineCount); i++)
      if (!_same(h.lineTokens(i), truth.lineTokens(i))) i,
  ];
}

const _fragments = [
  '/*', '*/', '"""', "'''", '`', '```\n', '```dart\n', '{', '}', '"', "'",
  '\n', '\n', '\n', '\n', 'x', 'ab ', ' ', '  ', '#', '--[[', ']]', //
  '<script>', '</script>', '<style>', '</style>', '<!--', '-->', r'${',
  '<<EOF\n', 'EOF\n', '=begin\n', '=end\n', '---\n', 'k: |\n', 'R"x(', ')x"',
  '<?php ', '?>', r'$$', 'define a\n', 'endef\n', '(', ')', '<div>', r'\',
  'é', '🚀', '#!', '=cut\n', '{-', '-}', '(*', '*)', "''", '@"\n', '"@\n',
];

String _text(Random r, int parts) => [
  for (var i = 0; i < parts; i++) _fragments[r.nextInt(_fragments.length)],
].join();

/// Applies random edits, reads, walks and catch-ups to one highlighter and
/// returns a description of the first disagreement, or `null`.
String? _fuzz(int seed, Language language, int scale) {
  final r = Random(seed);
  final kind = r.nextInt(3);
  final speculate = r.nextBool() ? _never : 1 + r.nextInt(3);
  var text = _text(r, r.nextInt(scale));
  // Lines handed out wrong while speculating: each must be reported corrected.
  final shownWrong = <int>{};
  final editable = kind == 0 ? EditableSourceDocument(text) : null;
  final h = Highlighter(
    language,
    editable ?? SourceDocument.fromString(text),
    checkpointInterval: const [1, 3, 8, 64][r.nextInt(4)],
    cachedLines: const [4, 16, 512][r.nextInt(3)],
    speculateAfter: speculate,
    onCorrected: (from, to) =>
        shownWrong.removeWhere((line) => line >= from && line < to),
  );
  var truth = language.highlight(text);

  for (var step = 0; step < 24; step++) {
    final action = r.nextInt(10);
    if (action < 4) {
      if (editable != null) {
        final from = r.nextInt(text.length + 1);
        final to = r.nextInt(6) == 0
            ? from + r.nextInt(text.length - from + 1)
            : min(text.length, from + r.nextInt(4));
        final parts = r.nextInt(5) == 0 ? r.nextInt(scale) : r.nextInt(3);
        final added = _text(r, parts);
        editable
          ..replaceRange(from, to, added)
          ..checkInvariants();
        text = text.replaceRange(from, to, added);
        if (editable.text != text) {
          return 'step $step: document text diverged';
        }
      } else if (kind == 1) {
        final lines = text.split('\n');
        final from = r.nextInt(lines.length + 1);
        final to = min(lines.length, from + r.nextInt(3));
        final added = _text(r, r.nextInt(4)).split('\n').sublist(r.nextInt(2));
        h.replaceLines(from, to, added);
        lines.replaceRange(from, to, added);
        text = lines.join('\n');
      } else {
        final from = r.nextInt(text.length + 1);
        final to = min(text.length, from + r.nextInt(8));
        text = text.replaceRange(from, to, _text(r, r.nextInt(5)));
        h.update(text);
      }
      shownWrong.clear();
      truth = language.highlight(text);
      if (h.lineCount != truth.lineCount) {
        return 'step $step: ${h.lineCount} lines, want ${truth.lineCount}';
      }
    } else if (action < 8) {
      final line = r.nextInt(truth.lineCount);
      final settled = speculate == _never || h.isCaughtUp;
      if (!_same(h.lineTokens(line), truth.lineTokens(line))) {
        if (settled) {
          return 'step $step: line $line wrong with nothing left to correct';
        }
        shownWrong.add(line);
      }
    } else if (action == 8) {
      h.catchUp(1 + r.nextInt(3));
    } else {
      final from = r.nextInt(truth.lineCount + 1);
      final to = from + r.nextInt(truth.lineCount - from + 1);
      int? bad;
      h.walk(from, to, (line, tokens) {
        if (!_same(tokens, truth.lineTokens(line))) {
          bad ??= line;
        }
      });
      if (bad != null) {
        return 'step $step: walk($from, $to) line $bad wrong';
      }
    }
  }

  h.catchUp(_never);
  if (shownWrong.isNotEmpty) {
    return 'lines $shownWrong were shown wrong and never corrected';
  }
  final wrong = _wrongLines(h, text);
  return wrong.isEmpty ? null : 'after catching up: lines $wrong wrong';
}

void main() {
  group('successive edits', () {
    test('typing inside a comment just opened keeps later lines comments', () {
      for (final language in [cssLanguage, javascriptLanguage, dartLanguage]) {
        final doc = EditableSourceDocument('.a { b: 1; }\n' * 1000);
        final h = Highlighter(language, doc)..catchUp(_never);
        void readViewport() {
          for (var i = 0; i < 100; i++) {
            h.lineTokens(i);
          }
        }

        readViewport();
        doc.insert(doc.lineStart(10), '/*');
        readViewport();
        doc.insert(doc.lineStart(20), 'x');
        readViewport();
        h.catchUp(_never);

        expect(h.isCaughtUp, isTrue);
        // Read far from the viewport first, as a scroll jump does.
        expect(_wrongLines(h, doc.text, 500, 560), isEmpty);
        expect(_wrongLines(h, doc.text), isEmpty);
      }
    });

    test('a pending edit further down survives an edit above it', () {
      final lines = List.filled(40, 'a', growable: true);
      final h = Highlighter(
        cssLanguage,
        SourceDocument.fromString(lines.join('\n')),
        checkpointInterval: 1,
        speculateAfter: _never,
      )..catchUp(_never);
      void replace(int at, int end, List<String> by) {
        h.replaceLines(at, end, by);
        lines.replaceRange(at, end, by);
      }

      h.lineTokens(3);
      replace(20, 20, ['b']);
      replace(30, 30, ['/*']);
      h.lineTokens(3);
      replace(3, 4, ['c']);
      h
        ..lineTokens(3)
        ..catchUp(_never);
      expect(_wrongLines(h, lines.join('\n'), 35), isEmpty);
    });

    test('an edit drops the lines guessed after it', () {
      final lines = List.filled(40, 'a')..[10] = '/*';
      final h = Highlighter(
        cssLanguage,
        SourceDocument.fromString(lines.join('\n')),
        checkpointInterval: 1,
        speculateAfter: 1,
      )..catchUp(6);
      // Line 5 is verified and cached, line 30 is a guess.
      [5, 30].forEach(h.lineTokens);
      expect(
        _wrongLines(h, lines.join('\n'), 30, 31),
        isNotEmpty,
        reason: 'line 30 is guessed as code',
      );
      expect(h.corrections, 0);
      lines[5] = 'b';
      h
        ..replaceLines(5, 6, ['b'])
        ..lineTokens(5)
        ..catchUp(_never);
      expect(_wrongLines(h, lines.join('\n'), 30), isEmpty);
    });

    test('an edit of nothing changes nothing', () {
      final h = Highlighter.fromString(cssLanguage, 'a\n/*\nb\nc')
        ..catchUp(_never)
        ..replaceLines(2, 2, const []);
      expect(h.isCaughtUp, isTrue);
      final doc = EditableSourceDocument('a\nb');
      var edits = 0;
      doc
        ..addEditListener((_) => edits++)
        ..replaceRange(1, 1, '');
      expect((edits, doc.version), (0, 0));
    });

    test('version counts the edits from every source', () {
      final h = Highlighter.fromString(cssLanguage, 'a\nb');
      expect(h.version, 0);
      h
        ..catchUp(_never)
        ..lineTokens(1)
        ..replaceLines(1, 1, const [])
        ..update('a\nb');
      expect(h.version, 0);
      h.replaceLines(1, 2, ['c']);
      expect(h.version, 1);
      h.update('a\nd');
      expect(h.version, 2);
      final doc = EditableSourceDocument('a\nb');
      final attached = Highlighter(cssLanguage, doc);
      doc.insert(0, 'x');
      expect(attached.version, 1);
      attached.updateSource(EditableSourceDocument('b'));
      expect(attached.version, 2);
      attached.updateSource(SourceDocument.fromString('b'));
      expect(attached.version, 3);
    });

    test('cached lines survive collecting unreachable states', () {
      final text = [
        for (var i = 0; i < 70000; i++) 'auto a = R"t$i(\nint x = 1;\n)t$i";\n',
      ].join();
      final h = Highlighter(
        cppLanguage,
        SourceDocument.fromString(text),
        speculateAfter: _never,
      );
      // Line 0 is cached with the state it ends in; line 200 then moves the
      // cursor away from it.
      [0, 200].forEach(h.lineTokens);
      h.catchUp(_never);
      final truth = cppLanguage.highlight(text);
      for (var i = 1; i < 6; i++) {
        expect(_same(h.lineTokens(i), truth.lineTokens(i)), isTrue);
      }
    });
  });

  group('differential fuzz', () {
    for (final scale in [12, 60, 500]) {
      test('documents of up to $scale fragments', () {
        final runs = scale == 500 ? 550 : 1100;
        for (var seed = 0; seed < runs; seed++) {
          final language = languages[seed % languages.length];
          expect(
            _fuzz(scale * 100000 + seed, language, scale),
            isNull,
            reason: '${language.name}, seed $seed',
          );
        }
      });
    }
  });
}
