import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no file under src of another package is imported', () {
    final foreign = RegExp(r'''['"]package:(?!glaze_material/)\w+/src/''');
    final files = [
      for (final directory in const ['lib', 'test', 'benchmark', 'example'])
        ...Directory(directory).listSync(recursive: true).whereType<File>(),
    ].where((file) => file.path.endsWith('.dart'));
    expect(files, isNotEmpty);
    for (final file in files) {
      expect(
        file.readAsStringSync(),
        isNot(contains(foreign)),
        reason: '$file',
      );
    }
  });
}
