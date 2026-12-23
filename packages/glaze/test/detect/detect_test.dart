import 'package:glaze/detect.dart';
import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:glaze/src/detect/detector.dart' show detectionSample;
import 'package:glaze/src/detect/hints.dart';
import 'package:test/test.dart';

import 'corpus.dart';
import 'tuning.dart';

String? nameOf(String text, {Iterable<Language>? candidates}) =>
    detectLanguage(text, candidates: candidates)?.language.name;

const python = '''
import os

def main():
    for name in os.listdir("."):
        if name is None:
            continue
        print(name)
''';

const prose = <String, String>{
  'English':
      'The meeting was moved to Friday. Please bring the report from '
      'last week, and do not forget the slides for the new project.',
  'English with keywords':
      'When the class is over, we select a new time for '
      'the next one.\nImport of goods from abroad is not allowed.\n'
      'If you return the form, we will update our records.\n'
      'Then type your name and let us know.',
  'a letter':
      'Dear team:\n\nThe results are in: sales grew by 4% - a good '
      'sign.\nOur goals are: hire two people, ship the app, and rest.\n'
      'Best regards,\nAnn',
  'Russian':
      'Привет! Вчера мы обсуждали план на следующую неделю.\n'
      'Нужно подготовить отчёт, отправить письма и созвониться с командой.\n'
      'Если будут вопросы, напиши мне.',
  'a Russian list': 'Список покупок:\n- молоко\n- хлеб\n- сыр\n- яблоки',
  'a list of words': 'Shopping list:\nmilk\nbread\ncheese\napples',
  'numbers in lines': '1\n2\n3\n5\n8\n13\n21\n34\n55\n89\n144',
  'numbers in a row': '1, 2, 3, 4, 5, 6, 7, 8, 9, 10',
  'columns of numbers': '12.5 13.0 14.25\n15.5 16.0 17.75',
  'empty': '',
  'whitespace': '   \n\t\n   \r\n',
  'one word': 'hello',
  'a byte order mark alone': '\uFEFF',
};

/// A language with no hints: only its keywords speak for it.
final class _Forth extends Lexer {
  const _Forth();

  static final _words = WordSet(const [
    'variable',
    'constant',
    'create',
    'allot',
    'begin',
    'until',
  ]);

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    while (!s.atEnd) {
      final end = s.scanWord();
      if (end == s.pos) {
        s.advance();
      } else if (s.hasWord(_words, s.pos, end)) {
        s.emit(TokenKind.keyword, end);
      } else {
        s.emit(TokenKind.plain, end);
      }
    }
    return StateId.root;
  }
}

const forth = Language(name: 'forth', lexer: _Forth(), extensions: ['fs4th']);

const forthText = '''
variable count { }
constant limit { }
create buffer limit allot
begin count until
''';

void main() {
  group('content', () {
    test('the corpus covers 20 languages with ten lines each', () {
      expect(corpus.length, greaterThanOrEqualTo(20));
      for (final MapEntry(:key, :value) in corpus.entries) {
        expect(
          value.trimRight().split('\n').length,
          greaterThanOrEqualTo(10),
          reason: key,
        );
        expect(value, isNot(tuning[key]), reason: key);
      }
    });

    for (final (set, samples) in [('corpus', corpus), ('tuning', tuning)]) {
      for (final MapEntry(:key, :value) in samples.entries) {
        test('$set: $key', () {
          final found = detectLanguage(value);
          expect(found?.language.name, key);
          expect(found?.method, DetectionMethod.content);
        });
      }
    }

    for (final MapEntry(:key, :value) in prose.entries) {
      test('gives no answer for $key', () {
        expect(detectLanguage(value), isNull);
      });
    }

    test('reads one line', () {
      expect(nameOf('SELECT id, name FROM users WHERE id = 1;'), 'sql');
      expect(nameOf('{"a": 1, "b": [true, null]}'), 'json');
    });

    test('takes a text with fenced code for Markdown', () {
      const text = '# Title\n\nRun it:\n\n```python\n$python```\n';
      expect(nameOf(text), 'markdown');
      expect(nameOf(text.replaceAll('\n', '\r\n')), 'markdown');
      expect(nameOf('```\n$python'), 'python', reason: 'never closed');
    });

    test('does not take a base language for the one extending it', () {
      expect(
        nameOf(
          '<div>\n  <p>x</p>\n</div>\n<script type="module">\n'
          'import x from "y";\n</script>\n',
        ),
        'html',
      );
    });

    test('reads CRLF text as LF text', () {
      final texts = [
        ...corpus.values,
        ...tuning.values,
        'a:\n  b: 1\n  c: two\n',
        '.a {\n  color: red;\n}\n',
        'node_modules/\ndist/\n*.log\n.env\n',
      ];
      for (final text in texts) {
        expect(
          nameOf(text.replaceAll('\n', '\r\n')),
          nameOf(text),
          reason: text,
        );
      }
    });

    test('does not find a string inside a longer word', () {
      expect(nameOf('ANNULLED NULLABLE NULLS my_sizeof(a);\n'), isNull);
    });

    test('skips a byte order mark', () {
      expect(nameOf('\uFEFF${corpus['json']}'), 'json');
      expect(nameOf('\uFEFFSELECT id FROM users;'), 'sql');
    });
  });

  group('the first 4096 code units', () {
    final filler = 'word word word\n' * 300;

    test('are all that is judged', () {
      expect(filler.length, greaterThan(4096));
      expect(nameOf('$filler$python'), isNull);
      expect(nameOf('$python$filler'), 'python');
    });

    test('are cut after a line end', () {
      final sample = detectionSample(filler);
      expect(sample.length, 4095);
      expect(sample, endsWith('word\n'));
    });

    test('are cut inside a long line, but not inside a pair', () {
      expect(detectionSample('a' * 5000).length, 4096);
      final paired = '${'a' * 4095}\u{1F600}tail';
      expect(detectionSample(paired), 'a' * 4095);
    });

    test('count a byte order mark', () {
      expect(detectionSample('\uFEFF${'a' * 5000}').length, 4095);
    });
  });

  test('the hints name built-in languages and are ASCII', () {
    for (final MapEntry(:key, :value) in languageHints.entries) {
      expect(LanguageRegistry.standard.byName(key)?.name, key);
      if (value.base != null) {
        expect(languageHints, contains(value.base), reason: key);
      }
      for (final hint in [
        ...value.sure,
        ...value.likely,
        ...value.weak,
        ...value.never,
      ]) {
        expect(hint, isNotEmpty, reason: key);
        expect(hint.codeUnits.every((c) => c < 128), isTrue, reason: hint);
      }
    }
  });

  group('file name and first line', () {
    test('the file name is asked first', () {
      final found = detectLanguage(python, fileName: 'src/a.rb');
      expect(found?.language, rubyLanguage);
      expect(found?.method, DetectionMethod.fileName);
    });

    test('then the first line', () {
      final found = detectLanguage(
        '#!/usr/bin/env python3\r\nputs "x"\r\n',
        fileName: 'unknown.zzz',
      );
      expect(found?.language, pythonLanguage);
      expect(found?.method, DetectionMethod.firstLine);
    });

    test('then the content', () {
      final found = detectLanguage(python, fileName: 'notes.txt');
      expect(found?.language, pythonLanguage);
      expect(found?.method, DetectionMethod.content);
    });

    test('a first line after a byte order mark counts', () {
      expect(
        detectLanguage('\uFEFF#!/bin/sh\n')?.method,
        DetectionMethod.firstLine,
      );
    });
  });

  group('candidates', () {
    test('are the only possible answers', () {
      expect(
        nameOf(corpus['typescript']!, candidates: [javascriptLanguage]),
        'javascript',
      );
      expect(nameOf(python, candidates: [sqlLanguage]), isNull);
      expect(nameOf(python, candidates: []), isNull);
    });

    test('narrow the file name and the first line', () {
      final found = detectLanguage(
        '#!/usr/bin/env ruby\n$python',
        fileName: 'a.rb',
        candidates: [pythonLanguage],
      );
      expect(found?.language, pythonLanguage);
      expect(found?.method, DetectionMethod.content);
    });

    test('never answer with plain or generic', () {
      const generic = Language(name: 'generic', lexer: _Forth());
      for (final language in [Language.plain, generic]) {
        expect(nameOf(forthText, candidates: [language]), isNull);
      }
      expect(detectLanguage('x', fileName: 'a.txt'), isNull);
    });

    test('without hints compete by their keywords', () {
      expect(nameOf(forthText, candidates: [sqlLanguage, forth]), 'forth');
      expect(nameOf(prose['English']!, candidates: [forth]), isNull);
      expect(nameOf(python, candidates: [pythonLanguage, forth]), 'python');
    });

    test('come from the registry when not given', () {
      final registry = LanguageRegistry.standard.fork()..register(forth);
      expect(
        detectLanguage(forthText, registry: registry)?.language,
        forth,
      );
      expect(
        detectLanguage('', fileName: 'a.fs4th', registry: registry)?.method,
        DetectionMethod.fileName,
      );
    });
  });
}
