/// The numbers and names in the published texts are those of the code.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

// Paths are relative to `packages/glaze_flutter`, where the tests run.
String _read(String path) => File(path).readAsStringSync();

/// The part of the changelog at [path] about [version].
String _release(String path, String version) {
  final text = _read(path);
  final start = text.indexOf('## $version\n');
  expect(start, isNonNegative, reason: '$path has no entry $version');
  final end = text.indexOf('\n## ', start + 3);
  return text.substring(start, end < 0 ? text.length : end);
}

const _words = [
  'one',
  'two',
  'three',
  'four',
  'five',
  'six',
  'seven',
  'eight',
  'nine',
  'ten',
  'eleven',
  'twelve',
];

/// Every number that [text] puts before [noun].
List<int> _numbers(String text, String noun) {
  // In a text "in four languages" says what a picture shows, so only digits
  // count languages.
  final number = noun == 'languages' ? r'\d+' : '\\d+|${_words.join('|')}';
  final pattern = RegExp(
    '\\b($number)\\s+(?:built-in\\s+)?$noun\\b',
    caseSensitive: false,
  );
  return [
    for (final match in pattern.allMatches(text))
      int.tryParse(match[1]!) ?? _words.indexOf(match[1]!.toLowerCase()) + 1,
  ];
}

/// The names in backticks in `[from, to)` of the text at [path].
Set<String> _names(String path, String from, String to) {
  final text = _read(path);
  final start = text.indexOf(from);
  final end = text.indexOf(to, start + from.length);
  expect(start, isNonNegative, reason: '$path lacks "$from"');
  expect(end, isNonNegative, reason: '$path lacks "$to"');
  return {
    for (final match in RegExp(
      '`([^`\n]+)`',
    ).allMatches(text.substring(start + from.length, end)))
      match[1]!,
  };
}

void main() {
  test('the texts name the number of languages', () {
    final texts = {
      for (final path in [
        '../../README.md',
        '../glaze/README.md',
        '../glaze/pubspec.yaml',
        '../glaze/doc/architecture.md',
        '../glaze/lib/src/languages.dart',
        'README.md',
      ])
        path: _read(path),
    };
    for (final MapEntry(key: path, value: text) in texts.entries) {
      expect(
        _numbers(text, 'languages'),
        allOf(isNotEmpty, everyElement(languages.length)),
        reason: path,
      );
    }
  });

  test('the texts name the number of presets', () {
    final texts = {
      'README.md': _read('README.md'),
      'CHANGELOG.md': _release('CHANGELOG.md', '0.2.0'),
    };
    for (final MapEntry(key: path, value: text) in texts.entries) {
      expect(
        _numbers(text, 'presets'),
        allOf(isNotEmpty, everyElement(GlazeThemes.byName.length)),
        reason: path,
      );
    }
  });

  test('the entries of 0.1.0 and 0.2.0 keep their historical numbers', () {
    expect(
      _numbers(_release('../glaze/CHANGELOG.md', '0.1.0'), 'languages'),
      [59],
    );
    expect(
      _numbers(_release('../glaze/CHANGELOG.md', '0.2.0'), 'languages'),
      [67],
    );
    expect(
      _numbers(_release('../glaze/CHANGELOG.md', '0.3.0'), 'languages'),
      [languages.length],
    );
    expect(_numbers(_release('CHANGELOG.md', '0.1.0'), 'presets'), [5]);
  });

  test('the READMEs list every language and preset', () {
    final listed = _names(
      '../glaze/README.md',
      'text without highlighting:',
      'Each one also says',
      // Aliases and file names in parentheses or descriptions are not
      // languages.
    )..removeAll(const {'.gitattributes', 'CODEOWNERS'});
    expect(listed, {for (final language in languages) language.name});
    expect(
      _names('README.md', 'Eight presets:', '`dark` and'),
      GlazeThemes.byName.keys.toSet(),
    );
  });

  test('the guide names the number of token kinds', () {
    expect(_numbers(_read('doc/guide.md'), 'token kinds'), [
      TokenKind.values.length,
    ]);
  });

  test(
    'the images of the READMEs and of the pubspec are in the repository',
    () {
      const raw = 'https://raw.githubusercontent.com/pro100andrey/glaze/main/';
      // `![alt](url)`, or `[name]: url` at the start of a line.
      final image = RegExp(
        r'(?:!\[[^\]]*\]\(|^\[\w+\]: )(\S+?\.png)',
        multiLine: true,
      );
      for (final path in [
        '../../README.md',
        '../glaze/README.md',
        'README.md',
      ]) {
        for (final match in image.allMatches(_read(path))) {
          var file = match[1]!;
          if (path != '../../README.md') {
            expect(file, startsWith(raw), reason: path);
          }
          file = file.replaceFirst(raw, '');
          expect(File('../../$file').existsSync(), isTrue, reason: match[1]);
        }
      }
      for (final match in RegExp(
        r'path: (\S+\.png)',
      ).allMatches(_read('pubspec.yaml'))) {
        expect(File(match[1]!).existsSync(), isTrue, reason: match[1]);
      }
    },
  );
}
