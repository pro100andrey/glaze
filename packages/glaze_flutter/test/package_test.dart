import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lib imports no design library', () {
    final design = RegExp(
      '''^(?:import|export) ['"]package:'''
      r'(?:material_ui|cupertino_ui|flutter/material|flutter/cupertino)\b',
      multiLine: true,
    );
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    expect(files, isNotEmpty);
    for (final file in files) {
      expect(file.readAsStringSync(), isNot(contains(design)), reason: '$file');
    }
  });

  test('the package depends on no design library', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final from = pubspec.indexOf('\ndependencies:\n');
    final to = pubspec.indexOf('\ndev_dependencies:\n');
    expect(from, isNonNegative);
    expect(to, greaterThan(from));
    final names = [
      for (final match in RegExp(
        r'^  (\w+):',
        multiLine: true,
      ).allMatches(pubspec.substring(from, to)))
        match[1],
    ];
    expect(names, [
      'flutter',
      'glaze',
      'theme_extensions_builder_annotation',
    ]);
  });
}
