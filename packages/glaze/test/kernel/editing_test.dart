import 'package:glaze/glaze.dart';
import 'package:test/test.dart';

/// Languages whose format has no comment.
const _noComments = {
  'json': 'JSON has none; jsonc and json5 share the descriptor',
  'diff': 'every line is part of the patch',
  'log': 'a log line is data',
  'csv': 'tabular data has no comments',
  'tsv': 'tabular data has no comments',
};

/// Text a language needs before a comment means one.
const _preludes = {'php': '<?php\n'};

void _expectComment(Language language, String source) {
  final highlighted = language.highlight(source);
  final line = highlighted.lineCount - 1;
  final text = highlighted.lineText(line);
  final kinds = <TokenKind>{};
  highlighted.forEachRun(
    line,
    (start, end, kind) {
      if (text.substring(start, end).trim().isNotEmpty) {
        kinds.add(kind);
      }
    },
    includePlain: true,
  );
  expect(kinds, {TokenKind.comment}, reason: '${language.name}: "$text"');
}

void main() {
  group('built-in languages', () {
    for (final language in languages) {
      final name = language.name;
      final editing = language.editing;
      final prelude = _preludes[name] ?? '';

      test('$name declares comment markers', () {
        final line = editing.lineComment;
        final block = editing.blockComment;
        if (_noComments.containsKey(name)) {
          expect(line, isNull, reason: '$name: ${_noComments[name]}');
          expect(block, isNull, reason: '$name: ${_noComments[name]}');
          return;
        }
        expect(
          line != null || block != null,
          isTrue,
          reason: '$name has no comment marker: set Language.editing',
        );
        if (line != null) {
          _expectComment(language, '$prelude$line word');
        }
        if (block != null) {
          _expectComment(language, '$prelude${block.open} word ${block.close}');
        }
      });

      test('$name pairs brackets and quotes by single units', () {
        final brackets = editing.brackets;
        expect(brackets.length.isEven, isTrue, reason: name);
        final units = [...brackets.codeUnits, ...editing.quotes.codeUnits];
        expect(units.toSet(), hasLength(units.length), reason: name);
      });
    }

    test('the single quote is no quote where it means something else', () {
      const names = [
        'assembly',
        'fsharp',
        'haskell',
        'ld',
        'nix',
        'ocaml',
        'reason',
        'rust',
        'swift',
      ];
      for (final name in names) {
        final language = languages.singleWhere((l) => l.name == name);
        expect(language.editing.isQuote(0x27), isFalse, reason: name);
      }
    });

    test('every exception names a built-in language', () {
      final names = {for (final language in languages) language.name};
      expect(names, containsAll([..._noComments.keys, ..._preludes.keys]));
    });
  });

  group('EditingData', () {
    test('has brackets and nothing else by default', () {
      const editing = EditingData();
      expect(editing.brackets, '()[]{}');
      expect(editing.quotes, isEmpty);
      expect(editing.lineComment, isNull);
      expect(editing.blockComment, isNull);
      expect(Language.plain.editing, editing);
    });

    test('finds the other bracket of a pair', () {
      const editing = EditingData();
      for (final (open, close) in [('(', ')'), ('[', ']'), ('{', '}')]) {
        final o = open.codeUnitAt(0);
        final c = close.codeUnitAt(0);
        expect(editing.closingBracket(o), c);
        expect(editing.openingBracket(c), o);
        expect(editing.closingBracket(c), -1);
        expect(editing.openingBracket(o), -1);
      }
      for (final unit in [-1, 0x3C, 0x27, 0xD83D]) {
        expect(editing.closingBracket(unit), -1);
        expect(editing.openingBracket(unit), -1);
      }
    });

    test('knows its quotes', () {
      const editing = EditingData.cStyle;
      expect(editing.isQuote(0x22), isTrue);
      expect(editing.isQuote(0x27), isTrue);
      expect(editing.isQuote(0x60), isFalse);
      expect(editing.isQuote(-1), isFalse);
    });

    test('compares by value', () {
      // Not constants, so that equal values are not identical.
      EditingData make(String line, String open, String quotes) => EditingData(
        lineComment: line,
        blockComment: (open: open, close: '*/'),
        quotes: quotes,
      );
      final a = make('//', '/*', '"\'');
      expect(a, EditingData.cStyle);
      expect(a.hashCode, EditingData.cStyle.hashCode);
      expect(a, isNot(make('#', '/*', '"\'')));
      expect(a, isNot(make('//', '{-', '"\'')));
      expect(a, isNot(make('//', '/*', '"')));
      expect(const EditingData(), isNot(const EditingData(brackets: '()')));
    });
  });
}
