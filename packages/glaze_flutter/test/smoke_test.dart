import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';

void main() {
  test('re-exports glaze core symbols', () {
    final snapshot = dartLanguage.highlight('final x = 1;');
    expect(snapshot.lineCount, 1);
    expect(snapshot.runCount, greaterThan(0));
  });
}
