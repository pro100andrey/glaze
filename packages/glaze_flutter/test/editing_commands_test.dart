import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
import 'package:material_ui/material_ui.dart';

/// [marked] with `|` as the caret, or `[` as the base of the selection and `]`
/// as its extent.
TextEditingValue value(String marked) {
  final caret = marked.indexOf('|');
  if (caret >= 0) {
    return TextEditingValue(
      text: marked.replaceAll('|', ''),
      selection: TextSelection.collapsed(offset: caret),
    );
  }
  final base = marked.indexOf('[');
  final extent = marked.indexOf(']');
  return TextEditingValue(
    text: marked.replaceAll('[', '').replaceAll(']', ''),
    selection: TextSelection(
      baseOffset: extent < base ? base - 1 : base,
      extentOffset: base < extent ? extent - 1 : extent,
    ),
  );
}

/// The inverse of [value].
String show(TextEditingValue? value) {
  final TextEditingValue(:text, :selection) = value!;
  if (selection.isCollapsed) {
    return text.replaceRange(selection.start, selection.start, '|');
  }
  final forward = selection.baseOffset < selection.extentOffset;
  return text
      .replaceRange(selection.end, selection.end, forward ? ']' : '[')
      .replaceRange(selection.start, selection.start, forward ? '[' : ']');
}

String indented(String marked, {String indent = '  '}) =>
    show(indentSelection(value(marked), indent: indent));

String outdented(String marked, {String indent = '  '}) =>
    show(outdentSelection(value(marked), indent: indent));

String toggled(String marked, [Language language = dartLanguage]) =>
    show(toggleComment(value(marked), language));

/// [toggled] with the highlighter of a controller that holds the value.
String highlighted(String marked, [Language language = dartLanguage]) {
  final before = value(marked);
  final controller = GlazeEditingController(
    text: before.text,
    language: language,
  );
  addTearDown(controller.dispose);
  return show(
    toggleComment(before, language, highlighter: controller.highlighter),
  );
}

/// Values of random lines made of [pieces], with random selections that split
/// no surrogate pair.
Iterable<TextEditingValue> randomValues(List<String> pieces) sync* {
  final random = Random(7);
  for (var run = 0; run < 3000; run++) {
    final buffer = StringBuffer();
    final lines = 1 + random.nextInt(5);
    for (var line = 0; line < lines; line++) {
      for (var i = random.nextInt(4); i > 0; i--) {
        buffer.write(pieces[random.nextInt(pieces.length)]);
      }
      if (line + 1 < lines) {
        buffer.write(random.nextBool() ? '\n' : '\r\n');
      }
    }
    final text = buffer.toString();
    int offset() {
      final at = random.nextInt(text.length + 1);
      final splits =
          at > 0 &&
          at < text.length &&
          (text.codeUnitAt(at) & 0xFC00) == 0xDC00;
      return splits ? at - 1 : at;
    }

    final base = offset();
    yield TextEditingValue(
      text: text,
      selection: TextSelection(
        baseOffset: base,
        extentOffset: random.nextInt(4) == 0 ? base : offset(),
      ),
    );
  }
}

void main() {
  group('indentSelection', () {
    test('inserts at a caret', () {
      expect(indented('ab|c'), 'ab  |c');
      expect(indented('|'), '  |');
      expect(indented('a|', indent: '\t'), 'a\t|');
    });

    test('inserts spaces up to the next tab stop only', () {
      expect(indented('a|'), 'a |');
      expect(indented('x\nabc|', indent: '    '), 'x\nabc |');
      expect(indented('abcd|', indent: '    '), 'abcd    |');
      // A tab advances to a stop of its own.
      expect(indented('a\tb|', indent: '    '), 'a\tb   |');
    });

    test('replaces a selection inside one line', () {
      expect(indented('a[bc]d\ne'), 'a |d\ne');
      expect(indented('a]bc[d'), 'a |d');
    });

    test('indents each line of a selection that is not empty', () {
      expect(indented('a[a\n\nb]b\nc'), '  a[a\n\n  b]b\nc');
      expect(indented('a]a\r\n\r\nb[b'), '  a]a\r\n\r\n  b[b');
      expect(indented('[a\n  \nb]'), '  [a\n    \n  b]');
    });

    test('leaves out the line at whose start the selection ends', () {
      expect(indented('[a\nb\n]c'), '  [a\n  b\n]c');
      expect(indented('[a\n]b'), '  [a\n]b');
    });

    test('puts nothing between a carriage return and its line feed', () {
      expect(
        indentSelection(
          const TextEditingValue(
            text: 'a\r\nb',
            selection: TextSelection.collapsed(offset: 2),
          ),
        ).text,
        'a \r\nb',
      );
    });
  });

  group('outdentSelection', () {
    test('takes one level from the line of a caret', () {
      expect(outdented('    a|b'), '  a|b');
      expect(outdented('x\n  a|\ny'), 'x\na|\ny');
      expect(outdented(' | a'), '|a');
      expect(outdented('a|'), 'a|');
    });

    test('understands tabs, fewer spaces, and mixes', () {
      expect(outdented('\t\ta|'), '\ta|');
      expect(outdented(' a|'), 'a|');
      expect(outdented(' \ta|'), 'a|');
      expect(outdented('  \ta|'), '\ta|');
      expect(outdented('      a|', indent: '\t'), '  a|');
      expect(outdented(' \t a|', indent: '    '), ' a|');
    });

    test('takes one level from each line of a selection', () {
      expect(outdented('  [a\n\n\tb\n c]\n  d'), '[a\n\nb\nc]\n  d');
      expect(outdented('  ]a\r\n  b\r\n[  c'), ']a\r\nb\r\n[  c');
    });

    test('gives the same value when there is nothing to take', () {
      final before = value('[a\nb]').copyWith(
        composing: const TextRange(start: 0, end: 1),
      );
      expect(outdentSelection(before), same(before));
    });
  });

  group('toggleComment with a line marker', () {
    test('comments and restores the line of a caret', () {
      expect(toggled('  a|b'), '  // a|b');
      expect(toggled('  // a|b'), '  a|b');
      expect(toggled('//a|'), 'a|');
      expect(toggled('//  a|'), ' a|');
    });

    test('puts markers at the smallest indentation', () {
      const code = '    [a\n\n  b]\nc';
      const commented = '  //   [a\n\n  // b]\nc';
      expect(toggled(code), commented);
      expect(toggled(commented), code);
    });

    test('comments all lines unless each is commented out', () {
      expect(toggled('[// a\nb]'), '// [// a\n// b]');
    });

    test('keeps the direction and the covered text', () {
      expect(toggled(']a\r\nb[c'), '// ]a\r\n// b[c');
      expect(toggled('// ]a\r\n// b[c'), ']a\r\nb[c');
    });

    test('leaves out the line at whose start the selection ends', () {
      expect(toggled('[a\n]b'), '// [a\n]b');
    });

    test('comments blank lines when there is nothing else', () {
      expect(toggled('|'), '// |');
      expect(toggled('// |'), '|');
      expect(toggled('  |\nx'), '  // |\nx');
      expect(toggled('[\n  ]'), '// [\n//   ]');
    });

    test('takes doc comments and a shebang for content', () {
      expect(toggled('/// a|'), '// /// a|');
      expect(toggled('//! a|'), '// //! a|');
      expect(toggled('//// a|'), '// a|');
      expect(toggled('#!/bin/sh|', bashLanguage), '# #!/bin/sh|');
      expect(toggled('# #!/bin/sh|', bashLanguage), '#!/bin/sh|');
      expect(toggled('x\n#!a|', bashLanguage), 'x\n!a|');
      expect(toggled('--[[ a ]]|', luaLanguage), '-- --[[ a ]]|');
      expect(toggled('a = t[t[1]]|', luaLanguage), '-- a = t[t[1]]|');
    });

    test('uses the first column in .gitignore', () {
      expect(toggled('  a|', gitignoreLanguage), '#   a|');
      expect(toggled('  # a|', gitignoreLanguage), '#   # a|');
      expect(toggled('# a|', gitignoreLanguage), 'a|');
    });
  });

  group('toggleComment with block markers', () {
    String css(String marked) => toggled(marked, cssLanguage);

    test('wraps and restores a line', () {
      expect(css('  a {|}  '), '  /* a {|} */  ');
      expect(css('  /* a {|} */  '), '  a {|}  ');
      expect(css('a|'), '/* a| */');
      expect(css('|a'), '/* |a */');
    });

    test('wraps several lines once', () {
      const code = ' [a\r\n\r\n b]\r\nc';
      const commented = ' /* [a\r\n\r\n b] */\r\nc';
      expect(css(code), commented);
      expect(css(commented), code);
    });

    test('restores a comment written by hand', () {
      expect(css('[/*\n  a\n*/]'), '[\n  a\n]');
      expect(css('[/* a */\n\n  /*b*/]'), '[a\n\n  b]');
      expect(css('/*|*/'), '|');
    });

    test('leaves text that holds a marker', () {
      for (final marked in [
        'a; /* b */|',
        '/* a */ b /* c */|',
        '/* a|',
        'a */|',
        '/*/|',
        '[/* a */\nb]',
      ]) {
        final before = value(marked);
        expect(
          toggleComment(before, cssLanguage),
          same(before),
          reason: marked,
        );
      }
    });

    test('comments blank lines when there is nothing else', () {
      expect(css('|'), '/* | */');
      expect(css('/* | */'), '|');
      expect(css('  [\n ]'), '  /* [\n ] */');
      expect(css('  /* [\n ] */'), '  [\n ]');
    });

    test('works in markup', () {
      expect(toggled('<p>|', htmlLanguage), '<!-- <p>| -->');
      expect(toggled('<!-- <p>| -->', htmlLanguage), '<p>|');
    });
  });

  group('toggleComment with a highlighter', () {
    test('comments a marker in a multiline string', () {
      const code = "var s = '''\n// a|\n''';";
      expect(highlighted(code), "var s = '''\n// // a|\n''';");
      expect(toggled(code), "var s = '''\na|\n''';");
      expect(
        highlighted("var s = '''\r\n// a|\r\n''';"),
        "var s = '''\r\n// // a|\r\n''';",
      );
    });

    test('restores a comment', () {
      expect(highlighted('x;\n  // a|'), 'x;\n  a|');
      expect(highlighted('/* x\n  // y|\n */'), '/* x\n  y|\n */');
    });

    test('takes a marker inside a doc block for text', () {
      expect(highlighted('/**\n  // a|\n */'), '/**\n  // // a|\n */');
      expect(highlighted('-- ^ a|', haskellLanguage), '^ a|');
    });

    test('looks at block markers too', () {
      // In a string, the line is no comment and holds markers.
      const inString = '<a title="\n<!-- b -->|';
      expect(highlighted(inString, htmlLanguage), inString);
      expect(toggled(inString, htmlLanguage), '<a title="\nb|');
      // Inside a comment, another one would end it early.
      expect(highlighted('/*\n a|\n*/', cssLanguage), '/*\n a|\n*/');
    });

    test('is ignored when it holds other lines', () {
      final controller = GlazeEditingController(
        text: "'''\n// a\n'''",
        language: dartLanguage,
      );
      addTearDown(controller.dispose);
      expect(
        show(
          toggleComment(
            value('// a|'),
            dartLanguage,
            highlighter: controller.highlighter,
          ),
        ),
        'a|',
      );
    });
  });

  group('composing and selection', () {
    final composing = value('  a|').copyWith(
      composing: const TextRange(start: 2, end: 3),
    );

    test('a change clears the composing range', () {
      for (final result in [
        indentSelection(composing),
        outdentSelection(composing),
        toggleComment(composing, dartLanguage)!,
        toggleComment(composing, cssLanguage)!,
      ]) {
        expect(result.composing, TextRange.empty);
      }
    });

    test('an invalid selection changes nothing', () {
      for (final selection in const [
        TextSelection.collapsed(offset: -1),
        TextSelection(baseOffset: 0, extentOffset: 9),
      ]) {
        final before = TextEditingValue(text: 'a', selection: selection);
        expect(indentSelection(before), same(before));
        expect(outdentSelection(before), same(before));
        expect(toggleComment(before, dartLanguage), same(before));
        expect(toggleComment(before, cssLanguage), same(before));
      }
    });

    test('a language without comments answers null', () {
      expect(toggleComment(value('a|'), Language.plain), isNull);
      expect(toggleComment(value('a|'), jsonLanguage), isNull);
    });
  });

  const pieces = [
    ' ',
    '  ',
    '\t',
    'a',
    'bc ',
    '😀',
    '//',
    '#',
    '--',
    '/*',
    '*/',
    '[[',
    '!',
  ];

  test('Tab and then Shift+Tab change nothing over several lines', () {
    var checked = 0;
    for (final indent in const ['  ', '    ', '\t']) {
      for (final before in randomValues(pieces)) {
        final inside = before.selection.textInside(before.text);
        if (!inside.contains('\n')) {
          continue;
        }
        final after = outdentSelection(
          indentSelection(before, indent: indent),
          indent: indent,
        );
        expect(show(after), show(before), reason: show(before));
        checked++;
      }
    }
    expect(checked, greaterThan(3000));
  });

  test('a double toggle changes nothing', () {
    for (final language in [
      dartLanguage,
      bashLanguage,
      luaLanguage,
      gitignoreLanguage,
      cssLanguage,
      htmlLanguage,
    ]) {
      var checked = 0;
      for (final before in randomValues(pieces)) {
        final once = toggleComment(before, language)!;
        if (once.text.length <= before.text.length) {
          continue;
        }
        expect(
          show(toggleComment(once, language)),
          show(before),
          reason: '${language.name}: ${show(before)}',
        );
        checked++;
      }
      expect(checked, greaterThan(500), reason: language.name);
    }
  });

  testWidgets('the intents reach their actions', (tester) async {
    final controller = TextEditingController.fromValue(value('a|'));
    addTearDown(controller.dispose);
    late BuildContext context;
    await tester.pumpWidget(
      Actions(
        actions: {
          GlazeIndentIntent: CallbackAction<GlazeIndentIntent>(
            onInvoke: (_) => controller.value = indentSelection(
              controller.value,
            ),
          ),
          GlazeOutdentIntent: CallbackAction<GlazeOutdentIntent>(
            onInvoke: (_) => controller.value = outdentSelection(
              controller.value,
            ),
          ),
          GlazeToggleCommentIntent: CallbackAction<GlazeToggleCommentIntent>(
            onInvoke: (_) => controller.value = toggleComment(
              controller.value,
              dartLanguage,
            )!,
          ),
        },
        child: Builder(
          builder: (inner) {
            context = inner;
            return const SizedBox();
          },
        ),
      ),
    );
    Actions.invoke(context, const GlazeToggleCommentIntent());
    Actions.invoke(context, const GlazeIndentIntent());
    expect(show(controller.value), '// a  |');
    Actions.invoke(context, const GlazeOutdentIntent());
    expect(show(controller.value), '// a  |');
  });
}
