import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

void main() {
  for (final header in [true, false]) {
    testWidgets('shows the border on every edge, header: $header', (
      tester,
    ) async {
      final boundary = GlobalKey();
      await tester.pumpWidget(
        app(
          Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: boundary,
              child: GlazeCodeBlock(
                code: 'a\nb\nc',
                theme: GlazeThemes.githubLight,
                showHeader: header,
                showLineNumbers: true,
              ),
            ),
          ),
        ),
      );

      final render = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundary),
      );
      late final int width;
      late final int height;
      late final List<int> bytes;
      await tester.runAsync(() async {
        final image = await render.toImage();
        width = image.width;
        height = image.height;
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        bytes = data!.buffer.asUint8List();
        image.dispose();
      });
      Color pixel(int x, int y) {
        final at = (y * width + x) * 4;
        return Color.fromARGB(
          bytes[at + 3],
          bytes[at],
          bytes[at + 1],
          bytes[at + 2],
        );
      }

      final border = GlazeThemes.githubLight.block.borderColor;
      expect(pixel(0, height ~/ 2), border, reason: 'left, code');
      expect(pixel(width - 1, height ~/ 2), border, reason: 'right, code');
      expect(pixel(width ~/ 2, 0), border, reason: 'top');
      // In the header where there is one.
      expect(pixel(0, 12), border, reason: 'left, top');
      expect(pixel(width - 1, 12), border, reason: 'right, top');
      // The corner stays round.
      expect(pixel(0, 0).a, 0);
    });
  }
}
