# Custom languages

The API for lexers is in `package:glaze/lexer.dart`.

## A language of the C family

`CFamilyLexer` knows comments, strings, numbers, and operators. Give it words
and turn on what your language has:

```dart
import 'package:glaze/lexer.dart';

final _words = WordTable.combine([
  (const ['let', 'fn', 'return', 'if', 'else'], wordKeyword),
  (const ['int', 'text', 'bool'], wordType),
  (const ['true', 'false', 'none'], wordConstant),
]);

final class _DemoLexer extends CFamilyLexer {
  const _DemoLexer() : super(nestedComments: true, tripleQuotes: true);

  @override
  WordTable get words => _words;
}

const demoLanguage = Language(
  name: 'demo',
  aliases: ['dm'],
  extensions: ['demo'],
  lexer: _DemoLexer(),
);

void main() {
  final code = demoLanguage.highlight('let x = "hi"; /* a /* b */ c */');
  print(code.runsOf(0).map((run) => run.kind.name));
}
```

## A lexer from scratch

Extend `Lexer`. `lexLine` gets a `TokenScanner` over one line and the state the
line starts in. It emits tokens from left to right and returns the state the
line ends in.

This one has `#` comments, `key: value` pairs, and text between `"""` that may
span lines:

```dart
import 'package:glaze/lexer.dart';

const _text = 0; // the mode of an open """

final class _NotesLexer extends Lexer {
  const _NotesLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    if (!state.isRoot) {
      return _closeText(s, 0);
    }
    final start = s.skipBlanks(0);
    if (s.unitAt(start) == chHash) {
      s.put(TokenKind.comment, start, s.length);
      return StateId.root;
    }
    final colon = s.indexOfChar(chColon, start);
    if (colon >= 0) {
      s
        ..put(TokenKind.key, start, colon)
        ..emitLength(TokenKind.punctuation, 1);
    }
    final value = s.skipBlanks();
    if (s.startsWithAt('"""', value)) {
      return _closeText(s, value + 3);
    }
    s.emitRest(TokenKind.plain);
    return StateId.root;
  }

  /// Emits text up to its closing quotes, looking for them from [from].
  StateId _closeText(TokenScanner s, int from) {
    final close = s.indexFrom('"""', from);
    if (close < 0) {
      s.emitRest(TokenKind.string);
      return s.states.state(_text);
    }
    s
      ..emit(TokenKind.string, close + 3)
      ..emitRest(TokenKind.plain);
    return StateId.root;
  }
}

const notesLanguage = Language(
  name: 'notes',
  extensions: ['notes'],
  lexer: _NotesLexer(),
);

void main() {
  final code = notesLanguage.highlight('# todo\ntitle: """a\nb"""\nx: 1');
  for (var line = 0; line < code.lineCount; line++) {
    print(code.runsOf(line).map((run) => run.kind.name));
  }
}
```

Rules to keep:

- **No mutable fields.** One `const` instance serves many sources at once.
- **Always return the state.** If a line leaves something open, intern a frame
  with `s.states`; otherwise return `StateId.root`.
- **Always move forward.** Each step of a loop has to emit at least one
  character.
- **`skipLine` is optional.** It calls `lexLine` by default. Override it when
  files are large, and make sure that both end in the same state.

To put another language inside yours, call `TokenScanner.embed` with a
`BalancedEmbedExit` or your own `RawEmbedExit`.

## Registering

Fork the standard registry, so your language is found by name, by extension, and
in Markdown fences:

<!-- skip: uses notesLanguage from above -->
```dart
final languages = LanguageRegistry.standard.fork()..register(notesLanguage);

final code = markdownLanguage.highlight(source, registry: languages);
final notes = languages.forFile('today.notes').highlight(text);
```
