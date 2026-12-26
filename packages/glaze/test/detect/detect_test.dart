import 'package:glaze/detect.dart';
import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:glaze/src/detect/detector.dart' show detectionSample;
import 'package:glaze/src/detect/hints.dart';
import 'package:test/test.dart';

import 'corpus.dart';
import 'kinds.dart';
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

    for (final (name, what, text) in kinds) {
      test('names $name: $what', () {
        expect(nameOf(text), name);
      });
    }

    test('does not judge a text by what its comments quote', () {
      const code =
          'int scale(int value);\nint main(void) {\n'
          '  printf("%d", scale(1));\n  return 0;\n}\n';
      expect(nameOf(code), 'c');
      expect(
        nameOf('// Unlike `[super init]` or `@selector(run)`.\n$code'),
        'c',
      );
      expect(nameOf('/*\nimport Foundation\nimport XCTest\n*/\n$code'), 'c');
      expect(
        nameOf('/*\n * As `[super init]` does it.\n$code'),
        isNull,
        reason: 'the comment goes on past the end',
      );
    });

    test('does not take a commented-out word for Typst', () {
      const texts = {
        'ini': '# Settings\n#set to true to enable\nenabled=false\nport=80\n',
        'ruby': 'class A\n#set up\n  def x; end\nend\n',
        'python':
            'import os\n#show the path\n#if x:\n#set y\n'
            'def f(a):\n    return a\n',
      };
      for (final MapEntry(key: name, value: text) in texts.entries) {
        expect(detectLanguage(text)?.language.name, name);
      }
      expect(detectLanguage('cd /tmp\n#set -x\nls\n'), isNull);
    });

    test('reads minified JSON, however long its line', () {
      final long = '{"a":"x",${'"key":"value",' * 600}"z":1}';
      expect(long.length, greaterThan(4096));
      expect(nameOf(long), 'json');
      expect(nameOf('[\n$long\n]'), 'json');
    });

    test('keeps silent when two languages are close', () {
      const twin = Language(name: 'twin', lexer: _Forth());
      expect(nameOf(forthText, candidates: [forth]), 'forth');
      expect(nameOf(forthText, candidates: [forth, twin]), isNull);
    });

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
      expect(nameOf('```\n$python'), 'markdown', reason: 'closed past the cut');
      expect(
        nameOf('def f():\n    """\n    ```\n    x\n    ```\n    """\n$python'),
        'python',
        reason: 'an indented fence',
      );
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

  test('the generic language is never the answer', () {
    const sources = [
      'if x then y end // z',
      '# a\nfoo("b")\n',
      'function f() { return true; }',
    ];
    for (final source in sources) {
      expect(detectLanguage(source)?.language, isNot(genericLanguage));
      expect(
        detectLanguage(source, candidates: [genericLanguage]),
        isNull,
      );
    }
    expect(languageHints, isNot(contains('generic')));
  });

  test('the hints name built-in languages and are ASCII', () {
    for (final MapEntry(:key, :value) in languageHints.entries) {
      expect(LanguageRegistry.standard.byName(key)?.name, key);
      if (value.base != null) {
        expect(languageHints, contains(value.base), reason: key);
      }
      for (final hint in [
        ...value.certain,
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
