import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/glaze_flutter.dart';
// The export hides the state once the formatter is exported.
// ignore: unnecessary_import
import 'package:glaze_flutter/src/controller/glaze_editing_controller.dart'
    show typingStateOf;
import 'package:glaze_flutter/src/editing/typing_formatter.dart';
import 'package:glaze_flutter/src/internal/typing_state.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// Long enough for the history of a field to take a value.
const _pause = Duration(milliseconds: 600);

/// A field with a controller and the formatter, driven as a keyboard does.
final class _Editor {
  _Editor(this.tester, this.controller, this.history);

  final WidgetTester tester;
  final GlazeEditingController controller;
  final UndoHistoryController history;

  String get text => controller.text;
  TextSelection get selection => controller.selection;

  /// The text with `|` at the caret, or around the selection.
  String get marked {
    final s = controller.selection;
    return s.isCollapsed
        ? '${s.textBefore(text)}|${s.textAfter(text)}'
        : '${s.textBefore(text)}|${s.textInside(text)}|${s.textAfter(text)}';
  }

  Future<void> send(
    String text,
    int caret, {
    TextRange composing = TextRange.empty,
  }) async {
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: caret),
        composing: composing,
      ),
    );
    await tester.pump();
  }

  /// Types [typed] over the selection.
  Future<void> insert(String typed, {TextRange composing = TextRange.empty}) {
    final s = controller.selection;
    return send(
      text.replaceRange(s.start, s.end, typed),
      s.start + typed.length,
      composing: composing,
    );
  }

  /// Types [typed] unit by unit.
  Future<void> type(String typed) async {
    for (var i = 0; i < typed.length; i++) {
      await insert(typed[i]);
    }
  }

  Future<void> backspace() {
    final s = controller.selection;
    if (!s.isCollapsed) {
      return insert('');
    }
    var from = s.start - 1;
    if (from > 0 && (text.codeUnitAt(from) & 0xFC00) == 0xDC00) {
      from--;
    }
    return send(text.replaceRange(from, s.start, ''), from);
  }

  Future<void> select(int base, [int? extent]) async {
    controller.selection = TextSelection(
      baseOffset: base,
      extentOffset: extent ?? base,
    );
    await tester.pump();
  }
}

/// An editor whose text and caret are given by [marked].
Future<_Editor> _editor(
  WidgetTester tester, [
  String marked = '|',
  Language? language,
  GlazeTypingFormatter Function(GlazeEditingController)? formatter,
  int? maxLines,
]) async {
  final from = marked.indexOf('|');
  var to = marked.lastIndexOf('|');
  if (to != from) {
    to--;
  }
  final controller = GlazeEditingController(
    text: marked.replaceAll('|', ''),
    language: language ?? dartLanguage,
  );
  final history = UndoHistoryController();
  addTearDown(controller.dispose);
  addTearDown(history.dispose);
  await tester.pumpWidget(
    app(
      TextField(
        key: UniqueKey(),
        controller: controller,
        undoController: history,
        maxLines: maxLines,
        autofocus: true,
        inputFormatters: [
          formatter?.call(controller) ?? GlazeTypingFormatter(controller),
        ],
      ),
    ),
  );
  await tester.pump();
  final editor = _Editor(tester, controller, history);
  await editor.select(from, to);
  return editor;
}

/// What is typed at [marked] and what it gives.
Future<void> _expectTyped(
  WidgetTester tester,
  String marked,
  String typed,
  String result, [
  Language? language,
]) async {
  final editor = await _editor(tester, marked, language);
  await editor.insert(typed);
  expect(editor.marked, result, reason: '$typed at $marked');
}

void main() {
  group('brackets', () {
    testWidgets('are completed before a boundary', (tester) async {
      await _expectTyped(tester, 'f|', '(', 'f(|)');
      await _expectTyped(tester, '| x', '[', '[|] x');
      await _expectTyped(tester, 'a|\nb', '{', 'a{|}\nb');
      await _expectTyped(tester, 'a|\r\nb', '{', 'a{|}\r\nb');
      await _expectTyped(tester, 'a|\t', '{', 'a{|}\t');
      await _expectTyped(tester, 'f(|)', '[', 'f([|])');
      await _expectTyped(tester, '// f|', '(', '// f(|)');
    });

    testWidgets('are alone before anything else', (tester) async {
      await _expectTyped(tester, '|x', '(', '(|x');
      await _expectTyped(tester, '|(', '(', '(|(');
      await _expectTyped(tester, '|"', '(', '(|"');
      await _expectTyped(tester, '|😀', '(', '(|😀');
      await _expectTyped(tester, 'a|,', '(', 'a(|,');
    });

    testWidgets('are those of the language', (tester) async {
      await _expectTyped(tester, 'a|', '<', 'a<|', dartLanguage);
      await _expectTyped(tester, 'a|', '(', 'a(|)', Language.plain);
      await _expectTyped(tester, 'a |', '"', 'a "|', Language.plain);
    });
  });

  group('quotes', () {
    testWidgets('are completed in code', (tester) async {
      await _expectTyped(tester, 'a = |', '"', 'a = "|"');
      await _expectTyped(tester, '|', "'", "'|'");
      await _expectTyped(tester, 'f(|)', '"', 'f("|")');
      await _expectTyped(tester, '"ab" |', '"', '"ab" "|"');
      await _expectTyped(tester, 'a /* b */ |', '"', 'a /* b */ "|"');
      await _expectTyped(tester, r"f('${|}')", '"', "f('\${\"|\"}')");
      await _expectTyped(tester, '// a\n|', '"', '// a\n"|"');
      await _expectTyped(tester, '/// a\n|', '"', '/// a\n"|"');
      await _expectTyped(tester, '/* a */\n\n|', '"', '/* a */\n\n"|"');
      await _expectTyped(tester, 'a();\n|', '"', 'a();\n"|"');
      await _expectTyped(tester, r'"a\"b" |', '"', r'"a\"b" "|"');
      await _expectTyped(tester, "r'a' |", "'", "r'a' '|'");
    });

    testWidgets('are completed right after a string or a comment', (
      tester,
    ) async {
      Future<void> check(String before, [Language? language]) => _expectTyped(
        tester,
        '$before|',
        '"',
        '$before"|"',
        language,
      );
      await check("'ab'");
      await check("''");
      await check("r'a'");
      await check(r"'a\n'");
      await check(r"'${a}'");
      await check("'''a'''");
      await check("'''\n'''");
      await check("'''\nx\n'''");
      await check("x = '''\n  x'''");
      await check('/* b */');
      await check('/*\n b */');
      await check("'''a'''", pythonLanguage);
      await check("'''\nabc'''", pythonLanguage);
      await check("x = '''\n'''", pythonLanguage);
      await check('`a\n`', javascriptLanguage);
      await check('a = /re/', javascriptLanguage);
    });

    testWidgets('are alone after a letter or a digit', (tester) async {
      await _expectTyped(tester, 'don|', "'", "don'|");
      await _expectTyped(tester, '1|', '"', '1"|');
      await _expectTyped(tester, 'a_|', '"', 'a_"|');
      await _expectTyped(tester, 'é|', '"', 'é"|');
      await _expectTyped(tester, 'f|', "'", "f'|", pythonLanguage);
    });

    testWidgets('are alone before a word', (tester) async {
      await _expectTyped(tester, '|x', '"', '"|x');
    });

    testWidgets('are alone inside a string or a comment', (tester) async {
      await _expectTyped(tester, '// don |', "'", "// don '|");
      await _expectTyped(tester, '// |', '"', '// "|');
      await _expectTyped(tester, '/// |', '"', '/// "|');
      await _expectTyped(tester, '/* a |', '"', '/* a "|');
      await _expectTyped(tester, '/* a | */', '"', '/* a "| */');
      await _expectTyped(tester, '/* a\n| */', '"', '/* a\n"| */');
      await _expectTyped(tester, '/* a\n|\n*/', '"', '/* a\n"|\n*/');
      await _expectTyped(tester, '/*\n\n|', '"', '/*\n\n"|');
      await _expectTyped(tester, '"a |', "'", "\"a '|");
      await _expectTyped(tester, '"a | b"', "'", "\"a '| b\"");
      await _expectTyped(tester, r'"a\n |', "'", "\"a\\n '|");
      await _expectTyped(tester, r'"a\"|', "'", "\"a\\\"'|");
      await _expectTyped(tester, r"'${a} |", '"', "'\${a} \"|");
      await _expectTyped(tester, r"'${a}|", '"', "'\${a}\"|");
      await _expectTyped(tester, "'''\n|\n'''", '"', "'''\n\"|\n'''");
      await _expectTyped(tester, "'''\na |", '"', "'''\na \"|");
    });

    testWidgets('are alone in Python strings and comments', (tester) async {
      Future<void> check(String marked, String result) =>
          _expectTyped(tester, marked, "'", result, pythonLanguage);
      await check('"""\n|', '"""\n\'|');
      await check('x = """\n\n|\n"""', 'x = """\n\n\'|\n"""');
      await check('# a |', "# a '|");
      await check('""" a |', '""" a \'|');
      await check('x = """\n"""\n|', 'x = """\n"""\n\'|\'');
      await check('"""a""" |', '"""a""" \'|\'');
    });

    testWidgets('are alone inside a quoted key', (tester) async {
      await _expectTyped(
        tester,
        '{"a |": 1}',
        "'",
        "{\"a '|\": 1}",
        jsonLanguage,
      );
      await _expectTyped(tester, '{"a": |}', '"', '{"a": "|"}', jsonLanguage);
    });

    testWidgets('typed three times give three', (tester) async {
      final editor = await _editor(tester);
      await editor.type('"');
      expect(editor.marked, '"|"');
      await editor.type('"');
      expect(editor.marked, '""|', reason: 'typed over');
      await editor.type('"');
      expect(editor.marked, '"""|');
    });
  });

  group('closers', () {
    testWidgets('that the editor inserted are typed over', (tester) async {
      final editor = await _editor(tester, 'f|');
      await editor.type('(');
      await editor.type(')');
      expect(editor.marked, 'f()|');
    });

    testWidgets('that were pasted are not', (tester) async {
      final editor = await _editor(tester, 'x |');
      await editor.insert('f()');
      await editor.select(4);
      await editor.type(')');
      expect(editor.marked, 'x f()|)');
    });

    testWidgets('are followed through edits inside', (tester) async {
      final editor = await _editor(tester);
      await editor.type('([a');
      await editor.backspace();
      await editor.insert('some words');
      await editor.type('{x');
      expect(editor.marked, '([some words{x|}])');
      await editor.type('}])');
      expect(editor.marked, '([some words{x}])|');
    });

    testWidgets('are followed through edits before', (tester) async {
      final editor = await _editor(tester);
      await editor.type('(');
      // A change that keeps the caret between the brackets.
      editor.controller.value = const TextEditingValue(
        text: 'abc ()',
        selection: TextSelection.collapsed(offset: 5),
      );
      await tester.pump();
      await editor.type(')');
      expect(editor.marked, 'abc ()|');
    });

    testWidgets('are forgotten when the caret leaves', (tester) async {
      final editor = await _editor(tester);
      await editor.type('(a');
      await editor.select(0);
      await editor.select(2);
      await editor.type(')');
      expect(editor.marked, '(a)|)');
    });

    testWidgets('are forgotten when the text is set', (tester) async {
      final editor = await _editor(tester);
      await editor.type('(');
      editor.controller.text = '()';
      await tester.pump();
      await editor.select(1);
      await editor.type(')');
      expect(editor.marked, '()|)');
    });

    testWidgets('are forgotten with the language', (tester) async {
      final editor = await _editor(tester);
      await editor.type('(');
      editor.controller.setLanguage(language: rustLanguage);
      await tester.pump();
      await editor.type(')');
      expect(editor.marked, '()|)');
    });

    testWidgets('are forgotten when pasted over', (tester) async {
      final editor = await _editor(tester);
      await editor.type('(');
      await editor.select(0, 2);
      await editor.insert('()');
      await editor.select(1);
      await editor.type(')');
      expect(editor.marked, '()|)');
    });

    testWidgets('are followed by the caret where units repeat', (tester) async {
      final editor = await _editor(
        tester,
        '|',
        null,
        (controller) =>
            GlazeTypingFormatter(controller, typeOverClosers: false),
      );
      await editor.type('(');
      await editor.type(')');
      expect(editor.marked, '()|)');
      await editor.backspace();
      await editor.backspace();
      expect(editor.marked, '|');
    });

    testWidgets('outlive a new formatter in each build', (tester) async {
      final editor = await _editor(tester);
      await editor.type('(');
      final formatter = GlazeTypingFormatter(editor.controller);
      final value = formatter.formatEditUpdate(
        editor.controller.value,
        const TextEditingValue(
          text: '())',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      expect(value.text, '()');
      expect(value.selection.start, 2);
    });
  });

  group('Backspace', () {
    testWidgets('deletes an empty pair', (tester) async {
      final editor = await _editor(tester, 'f|');
      await editor.type('(');
      await editor.backspace();
      expect(editor.marked, 'f|');
    });

    testWidgets('deletes an inner pair and keeps the outer', (tester) async {
      final editor = await _editor(tester);
      await editor.type('((');
      await editor.backspace();
      expect(editor.marked, '(|)');
      await editor.backspace();
      expect(editor.marked, '|');
    });

    testWidgets('deletes one unit of other pairs', (tester) async {
      final pasted = await _editor(tester, 'f(|)');
      await pasted.backspace();
      expect(pasted.marked, 'f|)');

      final filled = await _editor(tester);
      await filled.type('(a');
      await filled.backspace();
      await filled.select(0);
      await filled.select(1);
      await filled.backspace();
      expect(filled.marked, '|)');
    });

    testWidgets('leaves a forward delete alone', (tester) async {
      final editor = await _editor(tester);
      await editor.type('"');
      await editor.send('"', 1);
      expect(editor.marked, '"|');
    });

    testWidgets('deletes an empty pair from a hardware key', (tester) async {
      final editor = await _editor(tester, 'f|');
      await editor.type('(');
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(editor.marked, 'f|');
    });

    testWidgets('keeps the closers over a hardware Delete', (tester) async {
      final editor = await _editor(tester, '|x');
      await editor.select(1);
      await editor.type(' (ab');
      await editor.select(3);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(editor.marked, 'x (|b)');
      await editor.select(4);
      await editor.type(')');
      expect(editor.marked, 'x (b)|');
    });

    testWidgets('deletes a surrogate pair inside a pair', (tester) async {
      final editor = await _editor(tester);
      await editor.type('(');
      await editor.insert('😀');
      await editor.backspace();
      expect(editor.marked, '(|)');
      await editor.type(')');
      expect(editor.marked, '()|');
    });
  });

  group('a selection', () {
    testWidgets('is put into the pair', (tester) async {
      final editor = await _editor(tester, '|a + b|');
      await editor.insert('(');
      expect(editor.marked, '(|a + b|)');
      await editor.insert('"');
      expect(editor.marked, '("|a + b|")');
    });

    testWidgets('keeps its direction', (tester) async {
      final editor = await _editor(tester, 'x ab');
      await editor.select(4, 2);
      await editor.insert('[');
      expect(editor.text, 'x [ab]');
      expect(editor.selection.baseOffset, 5);
      expect(editor.selection.extentOffset, 3);
    });

    testWidgets('of emoji and lines is put into the pair', (tester) async {
      final editor = await _editor(tester, 'a|😀\r\n😀|b');
      await editor.insert('{');
      expect(editor.marked, 'a{|😀\r\n😀|}b');
    });

    testWidgets('is replaced by other characters', (tester) async {
      final editor = await _editor(tester, '|ab|');
      await editor.insert(')');
      expect(editor.marked, ')|');
    });
  });

  group('Enter', () {
    testWidgets('keeps the indentation', (tester) async {
      await _expectTyped(tester, '\t  a|', '\n', '\t  a\n\t  |');
      await _expectTyped(tester, '    |a', '\n', '    \n    |a');
      await _expectTyped(tester, '  |  a', '\n', '  \n  |  a');
      await _expectTyped(tester, 'a|', '\n', 'a\n|');
      await _expectTyped(tester, '|', '\n', '\n|');
    });

    testWidgets('indents after a bracket of code', (tester) async {
      await _expectTyped(tester, '  f(|', '\n', '  f(\n    |');
      await _expectTyped(tester, 'a { |', '\n', 'a { \n  |');
      await _expectTyped(tester, '"a {|', '\n', '"a {\n|');
      await _expectTyped(tester, '// {|', '\n', '// {\n|');
      await _expectTyped(tester, r"'${|", '\n', "'\${\n  |");
    });

    testWidgets('puts the closer on its own line', (tester) async {
      await _expectTyped(tester, '  {|}', '\n', '  {\n    |\n  }');
      await _expectTyped(tester, 'f([|])', '\n', 'f([\n  |\n])');
      await _expectTyped(tester, '{|x}', '\n', '{\n  |x}');
    });

    testWidgets('takes the line break of the line', (tester) async {
      await _expectTyped(tester, ' {|}\r\nb', '\n', ' {\r\n   |\r\n }\r\nb');
      await _expectTyped(tester, 'a\r\n  b|', '\n', 'a\r\n  b\r\n  |');
      await _expectTyped(tester, 'a\r\nb|\nc', '\n', 'a\r\nb\n|\nc');
      await _expectTyped(tester, 'a\nb|\r\nc', '\n', 'a\nb\r\n|\r\nc');
    });

    testWidgets('replaces a selection', (tester) async {
      await _expectTyped(tester, '  a|bc|d', '\n', '  a\n  |d');
    });

    testWidgets('takes one level as given', (tester) async {
      final editor = await _editor(
        tester,
        '{|}',
        null,
        (controller) => GlazeTypingFormatter(controller, indent: '\t'),
      );
      await editor.insert('\n');
      expect(editor.marked, '{\n\t|\n}');
    });

    testWidgets('keeps the closer the editor inserted', (tester) async {
      final editor = await _editor(tester);
      await editor.type('{');
      await editor.insert('\n');
      expect(editor.marked, '{\n  |\n}');
      await editor.select(5);
      await editor.type('}');
      expect(editor.marked, '{\n  \n}|');
    });
  });

  group('turned off', () {
    Future<void> check(
      WidgetTester tester,
      GlazeTypingFormatter Function(GlazeEditingController) formatter,
      String marked,
      String typed,
      String result,
    ) async {
      final editor = await _editor(tester, marked, null, formatter);
      await editor.insert(typed);
      expect(editor.marked, result);
    }

    testWidgets('each behavior leaves the text', (tester) async {
      GlazeTypingFormatter none(GlazeEditingController c) =>
          GlazeTypingFormatter(
            c,
            completeBrackets: false,
            completeQuotes: false,
            surroundSelection: false,
            indentNewLines: false,
          );
      await check(tester, none, '|', '(', '(|');
      await check(tester, none, '|', '"', '"|');
      await check(tester, none, '|a|', '(', '(|');
      await check(tester, none, '  {|}', '\n', '  {\n|}');

      final editor = await _editor(
        tester,
        '|',
        null,
        (c) => GlazeTypingFormatter(c, deleteEmptyPairs: false),
      );
      await editor.type('(');
      await editor.backspace();
      expect(editor.marked, '|)');
    });
  });

  group('composing text', () {
    testWidgets('is left alone', (tester) async {
      final editor = await _editor(tester);
      await editor.insert('(', composing: const TextRange(start: 0, end: 1));
      expect(editor.text, '(');
    });

    testWidgets('can be followed by a committed bracket', (tester) async {
      final editor = await _editor(tester);
      await editor.insert('ab', composing: const TextRange(start: 0, end: 2));
      await editor.insert('(');
      expect(editor.marked, 'ab(|)');
    });

    testWidgets('committed with other changes is left', (tester) async {
      final editor = await _editor(tester);
      await editor.insert('teh', composing: const TextRange(start: 0, end: 3));
      await editor.send('the(', 4);
      expect(editor.text, 'the(');
    });
  });

  group('undo', () {
    Future<void> undo(WidgetTester tester, _Editor editor) async {
      editor.history.undo();
      await tester.pump(_pause);
    }

    testWidgets('takes a completed pair back at once', (tester) async {
      final editor = await _editor(tester, 'f|');
      await tester.pump(_pause);
      await editor.type('(');
      await tester.pump(_pause);
      expect(editor.text, 'f()');
      await undo(tester, editor);
      expect(editor.marked, 'f|');
      editor.history.redo();
      await tester.pump(_pause);
      expect(editor.marked, 'f(|)');
      await editor.type(')');
      expect(editor.marked, 'f()|)', reason: 'no closer is kept over an undo');
    });

    testWidgets('takes back a pair around a selection', (tester) async {
      final editor = await _editor(tester, '|ab|');
      await tester.pump(_pause);
      await editor.insert('(');
      await tester.pump(_pause);
      await undo(tester, editor);
      // The selection is the one the history of any field kept.
      expect(editor.text, 'ab');
    });

    testWidgets('restores a deleted unit as it was', (tester) async {
      for (final unit in ['(', '"', '\n']) {
        final editor = await _editor(tester, '  {|');
        await tester.pump(_pause);
        // Typed without completion, to stand before the end of the line.
        await editor.send('  {$unit', 4);
        editor.controller.value = TextEditingValue(
          text: '  {$unit',
          selection: const TextSelection.collapsed(offset: 4),
        );
        await tester.pump(_pause);
        final full = editor.text;
        await editor.backspace();
        await tester.pump(_pause);
        await undo(tester, editor);
        expect(editor.text, full, reason: 'undo of $unit');
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('restores in a field of one line', (tester) async {
      for (final unit in ['(', '"', '[']) {
        final editor = await _editor(tester, 'a |', null, null, 1);
        await tester.pump(_pause);
        await editor.insert('b');
        await editor.insert(unit);
        await tester.pump(_pause);
        final full = editor.text;
        await editor.select(3);
        await editor.select(4);
        await editor.backspace();
        await tester.pump(_pause);
        await undo(tester, editor);
        expect(editor.text, full.substring(0, editor.text.length));
        expect(tester.takeException(), isNull, reason: 'undo of $unit');
      }
    });

    testWidgets('restores after the caret moved', (tester) async {
      final editor = await _editor(tester, 'a|b');
      await tester.pump(_pause);
      await editor.insert('\n');
      await tester.pump(_pause);
      await editor.select(0);
      await editor.select(2);
      await editor.backspace();
      await tester.pump(_pause);
      await undo(tester, editor);
      expect(editor.text, 'a\nb');
      expect(tester.takeException(), isNull);
    });
  });

  test('a value with a selection seen before is one that comes back', () {
    const first = TextEditingValue(text: 'ab');
    final value = first.copyWith(
      selection: TextSelection.collapsed(offset: first.text.length),
    );
    final state = TypingState(value);
    // What the web has to go by: the object of the selection.
    expect(state.isRestored(value.copyWith(text: 'other')), isTrue);
    expect(
      state.isRestored(
        value.copyWith(
          selection: TextSelection.collapsed(offset: value.text.length),
        ),
      ),
      isFalse,
    );
  });

  testWidgets('random edits keep what was typed', (tester) async {
    const typed = [
      'a',
      ' ',
      '(',
      '(',
      ')',
      ')',
      '[',
      ']',
      '{',
      '}',
      '"',
      '"',
      "'",
      '/',
      '*',
      '\n',
      '\n',
      '😀',
    ];
    var added = 0;
    for (var seed = 0; seed < 24; seed++) {
      final random = Random(seed);
      final crlf = seed.isOdd;
      final editor = await _editor(
        tester,
        crlf ? 'a\r\n  b|\r\n😀' : 'a\n  b|\n😀',
        seed % 3 == 0 ? pythonLanguage : dartLanguage,
        // With indentation, only what is not blank has to be what was typed.
        (c) => GlazeTypingFormatter(c, indentNewLines: seed % 4 >= 2),
      );
      // The text without the closers of the editor.
      var model = editor.text;
      for (var step = 0; step < 80; step++) {
        final state = typingStateOf(editor.controller);
        final before = editor.text;
        List<int> closers() => [
          for (var i = 0; i < editor.text.length; i++)
            if (state.isCloser(i)) i,
        ];
        final own = closers();
        // Where an offset of the text is in the model. The closers that were
        // forgotten are part of it.
        int inModel(int offset) => offset - own.where((i) => i < offset).length;
        String without(String text, List<int> at) {
          final out = StringBuffer();
          for (var i = 0; i < text.length; i++) {
            if (!at.contains(i)) {
              out.write(text[i]);
            }
          }
          return out.toString();
        }

        model = without(before, own);
        final s = editor.selection;
        final choice = random.nextInt(20);
        var description = '';
        if (choice < 11) {
          final unit = typed[random.nextInt(typed.length)];
          description = 'type ${Uri.encodeComponent(unit)}';
          final surrounds =
              !s.isCollapsed && '([{"\''.contains(unit) && unit.isNotEmpty;
          await editor.insert(unit);
          // Typing over a closer gives it to the typist.
          final expected = surrounds
              ? model.replaceRange(inModel(s.start), inModel(s.start), unit)
              : model.replaceRange(inModel(s.start), inModel(s.end), unit);
          String compared(String text) => unit == '\n' && seed % 4 >= 2
              ? without(text, [
                  for (var i = 0; i < text.length; i++)
                    if (' \t\r\n'.contains(text[i])) i,
                ])
              : text;
          if (editor.text.length > before.length + unit.length) {
            added++;
          }
          expect(
            compared(without(editor.text, closers())),
            compared(expected),
            reason: 'seed $seed step $step $description in $before $s',
          );
        } else if (choice < 14) {
          if (s.start == 0 && s.isCollapsed) {
            continue;
          }
          await editor.backspace();
        } else if (choice < 18) {
          var at = random.nextInt(editor.text.length + 1);
          if (random.nextBool()) {
            at = (s.start + random.nextInt(3) - 1).clamp(0, editor.text.length);
          }
          bool splits(int i) =>
              i > 0 &&
              i < editor.text.length &&
              (editor.text.codeUnitAt(i) & 0xFC00) == 0xDC00;
          if (splits(at)) {
            at--;
          }
          var to = at;
          if (choice == 17) {
            to = random.nextInt(editor.text.length + 1);
            if (splits(to)) {
              to--;
            }
          }
          await editor.select(at, to);
        } else if (choice == 18) {
          editor.controller.value = TextEditingValue(
            text: 'x(${editor.text}',
            selection: TextSelection.collapsed(offset: s.start + 2),
          );
          await tester.pump();
        } else {
          editor.history.undo();
          await tester.pump(_pause);
        }
        expect(tester.takeException(), isNull, reason: 'seed $seed');
        for (final at in closers()) {
          expect(
            ')]}"\'',
            contains(editor.text[at]),
            reason: 'seed $seed step $step in ${editor.text}',
          );
        }
      }
    }
    // The formatter did take part.
    expect(added, greaterThan(50));
  });
}
