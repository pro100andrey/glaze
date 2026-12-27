import 'dart:convert';
import 'dart:math';

import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:test/test.dart';

String? _checkInvariants(Language lang, String source) {
  final doc = SourceDocument.fromString(source);
  final batch = lang.highlight(source);
  final states = StateTable();
  final sFull = TokenScanner('', states);
  final sSkip = TokenScanner('', states)..skipTokens = true;
  var state = StateId.root;
  for (var i = 0; i < doc.lineCount; i++) {
    doc
      ..feedScanner(sFull, i, first: i == 0)
      ..feedScanner(sSkip, i, first: i == 0);
    final nextFull = lang.lexer.lexLine(sFull, state);
    final nextSkip = lang.lexer.skipLine(sSkip, state);
    if (nextSkip != nextFull) {
      return 'line $i: skipLine $nextSkip != lexLine $nextFull';
    }
    final packed = sFull.packed;
    var pos = 0;
    var lastKind = -1;
    for (var t = 0; t < packed.count; t++) {
      final end = packed.tokenEnd(t);
      final kind = packed.tokenKindIndex(t);
      if (end <= pos || end > sFull.length || kind == lastKind) {
        return 'line $i: invalid token at $t (end=$end, kind=$kind)';
      }
      pos = end;
      lastKind = kind;
    }
    final bTok = batch.lineTokens(i);
    if (bTok.count != packed.count) {
      return 'line $i: batch count mismatch';
    }
    state = nextFull;
  }
  if (doc.isAscii) {
    final utf8Doc = SourceDocument.fromUtf8(utf8.encode(source));
    final h = Highlighter(lang, utf8Doc)..catchUp(1000);
    for (var i = 0; i < utf8Doc.lineCount; i++) {
      h.lineTokenCount(i);
    }
    if (utf8Doc.linesMade != 0 || h.linesSliced != 0) {
      return 'ASCII UTF-8 sliced strings: '
          '${utf8Doc.linesMade}/${h.linesSliced}';
    }
  }
  return null;
}

Map<String, TokenKind> _kinds(Language lang, String line) {
  final snap = lang.highlight(line);
  final out = <String, TokenKind>{};
  for (final run in snap.runsOf(0)) {
    out[line.substring(run.start, run.end)] = run.kind;
  }
  return out;
}

/// The runs of line [index] of [source] that are not plain, as `kind:text`.
List<String> _marked(Language lang, String source, [int index = 0]) {
  final h = lang.highlight(source);
  final line = h.lineText(index);
  return [
    for (final run in h.runsOf(index))
      if (run.kind != TokenKind.plain)
        '${run.kind.name}:${line.substring(run.start, run.end)}',
  ];
}

void main() {
  group('mermaidLanguage', () {
    const seq = '''
---
title: Checkout flow
---
%%{init: {'theme': 'dark'}}%%
sequenceDiagram
  autonumber
  actor User
  participant API as Checkout API
  participant DB@{ "type": "database" }
  box rgb(33, 66, 99) Backend
    create participant Pay as Payment
  end
  User->>+API: Don't wait! Send order<br/>#35;42
  API-->>-User: 200 OK %% inline comment
  API-xPay: Charge card
  Pay--)API: Ack
  API<<->>DB: Sync state
  Note left of User: Browser waits
  Note over API,DB: Transaction
  loop Retry 3 times
    API->>DB: Query
  end
  alt Success
    API->>User: Done
  else Failure
    destroy Pay
    API->>User: Error
  end
  opt Extra
    API->>DB: Audit
  end
  par Notify
    API->>User: Email
  and Analytics
    API->>DB: Track
  end
  critical Connect
    API->>DB: Open
  option Timeout
    API->>User: Retry
  end
  break Aborted
    API->>User: Stop
  end
  rect rgba(0, 255, 0, 0.1)
    API->>User: Receipt
  end
  link API: Docs @ https://example.com
  links API: {"Dashboard": "https://example.com/d"}
''';

    test('highlights full sequenceDiagram syntax', () {
      expect(_checkInvariants(mermaidLanguage, seq), isNull);
      final snap = mermaidLanguage.highlight(seq);
      expect(snap.lineText(0), '---');
      expect(snap.runsOf(1).first.kind, TokenKind.key); // YAML frontmatter
      expect(snap.runsOf(3).first.kind, TokenKind.annotation); // %%{init:...}%%
      expect(
        _kinds(mermaidLanguage, 'sequenceDiagram')['sequenceDiagram'],
        TokenKind.keyword,
      );
      expect(
        _kinds(mermaidLanguage, '  autonumber')['autonumber'],
        TokenKind.keyword,
      );
      expect(_kinds(mermaidLanguage, '  actor User')['User'], TokenKind.type);
      expect(
        _kinds(mermaidLanguage, '  participant API as Checkout API')['API'],
        TokenKind.type,
      );
      expect(
        _kinds(mermaidLanguage, '  participant DB@{ "type": "database" }')['@'],
        TokenKind.annotation,
      );
      final msg = _kinds(
        mermaidLanguage,
        "  User->>+API: Don't wait!<br/>#35;42",
      );
      expect(msg['User'], TokenKind.type);
      expect(msg['->>+'], TokenKind.operator);
      expect(msg['API'], TokenKind.type);
      expect(msg["Don't wait!"], TokenKind.string);
      expect(msg['<br/>'], TokenKind.tag);
      expect(msg['#35;'], TokenKind.escape);
      expect(
        _kinds(mermaidLanguage, '  API-->>-User: ok')['-->>-'],
        TokenKind.operator,
      );
      expect(
        _kinds(mermaidLanguage, '  API<<->>DB: sync')['<<->>'],
        TokenKind.operator,
      );
      expect(
        _kinds(mermaidLanguage, '  loop Retry loop end')['Retry loop end'],
        TokenKind.string,
      );
      expect(
        _kinds(mermaidLanguage, '  box rgb(33, 66, 99) Backend')['rgb'],
        TokenKind.function,
      );
    });

    test('closes a trapezoid node at either leaning side', () {
      for (final (open, close) in [
        ('[/', r'\]'),
        (r'[\', '/]'),
        ('[/', '/]'),
        (r'[\', r'\]'),
      ]) {
        final source = 'A${open}Text$close --> B';
        expect(_marked(mermaidLanguage, source), [
          'punctuation:$open',
          'string:Text',
          'punctuation:$close',
          'operator:-->',
          'type:B',
        ]);
        expect(_checkInvariants(mermaidLanguage, source), isNull);
      }
    });

    test('finds the cross arrow of a message without spaces', () {
      expect(_marked(mermaidLanguage, 'Alice-xJohn: Hi'), [
        'type:Alice',
        'operator:-x',
        'type:John',
        'punctuation::',
        'string:Hi',
      ]);
      // Hyphenated words stay whole.
      for (final (source, word) in [
        ('pre-xmas: 5', 'key:pre-xmas'),
        ('x-axis "a"', 'keyword:x-axis'),
      ]) {
        expect(_marked(mermaidLanguage, source).first, word);
      }
      for (final source in ['a-xB --> c', 'a-xB:::c']) {
        final marks = _marked(mermaidLanguage, source);
        expect(marks, isNot(contains('operator:-x')));
      }
    });

    test('highlights flowchart, class, state, er, and gantt diagrams', () {
      const others = '''
flowchart LR
  A[User's Start] -->|go| B((End))
  A:::hot --> B
  classDef hot fill:#f9f,stroke:#333
  C o--o D
stateDiagram-v2
  [*] --> Idle
classDiagram
  Animal <|-- Duck
  <<interface>> Flyable
erDiagram
  CUSTOMER ||--o{ ORDER : places
gantt
  title Roadmap
  dateFormat YYYY-MM-DD
  section Core
  Build :done, a1, 2026-01-01, 7d
''';
      expect(_checkInvariants(mermaidLanguage, others), isNull);
      expect(
        _kinds(mermaidLanguage, 'flowchart LR')['LR'],
        TokenKind.constant,
      );
      expect(
        _kinds(mermaidLanguage, 'stateDiagram-v2')['stateDiagram-v2'],
        TokenKind.keyword,
      );
      expect(
        _kinds(mermaidLanguage, '  CUSTOMER ||--o{ ORDER : places')['||--o{'],
        TokenKind.operator,
      );
      expect(
        _kinds(mermaidLanguage, '  A:::hot --> B')[':::hot'],
        TokenKind.annotation,
      );
      expect(
        _kinds(mermaidLanguage, '  C o--o D')['o--o'],
        TokenKind.operator,
      );
    });
  });

  group('dotLanguage', () {
    const sample = r'''
# file comment
strict digraph G {
  rankdir=LR;
  /* multi-line
     comment */
  a -> b [label="hi\n", color=#ff9900];
  a:ne -- c:sw;
  d [label=<
    <table><tr><td>cell</td></tr></table>
  >];
}
''';

    test('reads every relationship of an ER diagram as one operator', () {
      const ends = ['||', '|o', 'o|', '}|', '}o', '|{', 'o{'];
      for (final left in ['||', '|o', '}|', '}o']) {
        for (final line in ['--', '..']) {
          for (final right in ends) {
            final arrow = '$left$line$right';
            final source = 'erDiagram\n  A $arrow B : has';
            expect(
              _marked(mermaidLanguage, source, 1),
              contains('operator:$arrow'),
            );
            expect(_checkInvariants(mermaidLanguage, source), isNull);
          }
        }
      }
      // A closing brace of a shape stays one.
      expect(
        _marked(mermaidLanguage, 'flowchart LR\n  A{x} --> B', 1),
        containsAllInOrder(['punctuation:}', 'operator:-->']),
      );
    });

    test('highlights DOT graph, attributes, ports, and HTML labels', () {
      expect(_checkInvariants(dotLanguage, sample), isNull);
      final k = _kinds(dotLanguage, '  a -> b [label="hi", color=#ff9900];');
      expect(k['->'], TokenKind.operator);
      expect(k['label'], TokenKind.attribute);
      expect(k['#ff9900'], TokenKind.constant);
      expect(
        _kinds(dotLanguage, 'strict digraph G {')['digraph'],
        TokenKind.keyword,
      );
      expect(_kinds(dotLanguage, '  a:ne -- c:sw;')['ne'], TokenKind.constant);
      final html = _kinds(dotLanguage, '  d [label=<<table>hi</table>>];');
      expect(html['<table>'], TokenKind.tag);
      expect(html['hi'], TokenKind.string);
      expect(html['</table>'], TokenKind.tag);
    });
  });

  group('plantumlLanguage', () {
    const sample = '''
@startuml
!include theme.puml
' single-line comment
/' multi-line
   comment '/
actor User #lightblue
participant API <<service>>
User -[#red]-> API : Don't fail
loop Retry
  API --> User : ok
end
@enduml
''';

    test('highlights PlantUML directives, comments, arrows, and prose', () {
      expect(_checkInvariants(plantumlLanguage, sample), isNull);
      expect(
        _kinds(plantumlLanguage, '@startuml')['@startuml'],
        TokenKind.macro,
      );
      expect(
        _kinds(plantumlLanguage, '!include theme.puml')['!include theme.puml'],
        TokenKind.macro,
      );
      final msg = _kinds(plantumlLanguage, "User -[#red]-> API : Don't fail");
      expect(msg['User'], TokenKind.type);
      expect(msg['-[#red]->'], TokenKind.operator);
      expect(msg['API'], TokenKind.type);
      expect(msg["Don't fail"], TokenKind.string);
      expect(
        _kinds(plantumlLanguage, 'participant API <<service>>')['<<service>>'],
        TokenKind.annotation,
      );
    });

    test('reads floating and side by side notes of many lines', () {
      for (final head in [
        'floating note left',
        '/ note over A',
        ' / rnote left',
      ]) {
        final source = '$head\nit is "x\nend note\nclass B\n';
        expect(_marked(plantumlLanguage, source, 1), ['string:it is "x']);
        expect(_marked(plantumlLanguage, source, 2), [
          'keyword:end',
          'keyword:note',
        ]);
        expect(_marked(plantumlLanguage, source, 3).first, 'keyword:class');
        expect(_checkInvariants(plantumlLanguage, source), isNull);
      }
      expect(_marked(plantumlLanguage, 'floating note "x" as N\nclass B', 1), [
        'keyword:class',
      ]);
    });

    test('reads a multi-line note about a quoted name', () {
      const notes = '''
note over "Some Name", Bob
class text
end note
note "short" as N1
class A
note left of "Some Name" : one line
class B
''';
      final snap = plantumlLanguage.highlight(notes);
      List<TokenKind> kinds(int line) => [
        for (final run in snap.runsOf(line))
          if (run.kind != TokenKind.plain) run.kind,
      ];
      expect(kinds(1), [TokenKind.string]);
      expect(kinds(2).toSet(), {TokenKind.keyword});
      expect(kinds(4).first, TokenKind.keyword);
      expect(kinds(6).first, TokenKind.keyword);
      expect(_checkInvariants(plantumlLanguage, notes), isNull);
    });

    test('keeps apostrophes inside notes without starting comments', () {
      const notes = '''
@startuml
note left of Alice
  Alice's token doesn't expire
end note
note "floating's" as N1
Alice -> Bob : it's fine
@enduml
''';
      expect(_checkInvariants(plantumlLanguage, notes), isNull);
      final snap = plantumlLanguage.highlight(notes);
      expect(snap.runsOf(2).first.kind, TokenKind.string);
      expect(snap.runsOf(2).every((r) => r.kind != TokenKind.comment), isTrue);
      expect(snap.runsOf(3).first.kind, TokenKind.keyword);
      expect(
        snap.runsOf(4).any((r) => r.kind == TokenKind.string),
        isTrue,
      );
      expect(snap.runsOf(4).every((r) => r.kind != TokenKind.comment), isTrue);
    });
  });

  group('typstLanguage', () {
    const sample = r'''
= Heading // note
/* outer /* inner */ end */
#let name = "glaze"
#set text(size: 12pt)
*bold* _italic_ <intro> @knuth
Inline $a_1 + \alpha$ math.
```dart
final x = 1;
```
''';

    test('ends strings and comments inside the math of a statement', () {
      const source = r'''
#let f = $ "a" $
= One
#let x = $ /* c */ y $; #let y = $a$ + 1
#let z = $ "a
b" /* c
*/ y $
= Two
''';
      expect(_marked(typstLanguage, source), [
        'punctuation:#',
        'keyword:let',
        'variable:f',
        'operator:=',
        r'interpolation:$',
        'string:"a"',
        r'interpolation:$',
      ]);
      expect(_marked(typstLanguage, source, 1), ['markupHeading:= One']);
      expect(
        _marked(typstLanguage, source, 2),
        containsAllInOrder([
          'comment:/* c */',
          'variable:y',
          r'interpolation:$',
          'keyword:let',
          r'interpolation:$',
          'variable:a',
          r'interpolation:$',
          'number:1',
        ]),
      );
      expect(_marked(typstLanguage, source, 6), ['markupHeading:= Two']);
      expect(_checkInvariants(typstLanguage, source), isNull);
    });

    test('ends an empty raw text of Typst at its second backtick', () {
      const source = 'a `` b\n= Heading\n#f(``, 1)\n= Next\n';
      final snap = typstLanguage.highlight(source);
      for (final (line, start) in [(0, 2), (2, 3)]) {
        final code = snap
            .runsOf(line)
            .singleWhere((run) => run.kind == TokenKind.markupCode);
        expect((code.start, code.end), (start, start + 2));
      }
      expect(snap.runsOf(1).first.kind, TokenKind.markupHeading);
      expect(snap.runsOf(3).first.kind, TokenKind.markupHeading);
      expect(_checkInvariants(typstLanguage, source), isNull);
    });

    test('highlights Typst headings, math, code, and raw fences', () {
      expect(_checkInvariants(typstLanguage, sample), isNull);
      expect(
        _kinds(typstLanguage, '= Heading')['= Heading'],
        TokenKind.markupHeading,
      );
      expect(
        _kinds(typstLanguage, '#let name = "glaze"')['let'],
        TokenKind.keyword,
      );
      expect(_kinds(typstLanguage, '*bold*')['*bold*'], TokenKind.markupBold);
      expect(
        _kinds(typstLanguage, '_italic_')['_italic_'],
        TokenKind.markupItalic,
      );
      expect(_kinds(typstLanguage, '<intro>')['<intro>'], TokenKind.annotation);
      expect(_kinds(typstLanguage, '@knuth')['@knuth'], TokenKind.markupLink);
      final snap = typstLanguage.highlight(sample);
      expect(
        snap.runsOf(7).any((r) => r.kind == TokenKind.keyword),
        isTrue,
        reason: 'dart fenced raw block should embed Dart lexer',
      );
    });

    test('takes `_` and `*` inside a word for text', () {
      for (final text in [
        'see file_name and other_name here',
        'имя_файла и имя_папки',
        '3*4*5',
      ]) {
        expect(_marked(typstLanguage, text), isEmpty, reason: text);
      }
      expect(_marked(typstLanguage, r'_a_b\_ c_ (*d*) *e*'), [
        r'markupItalic:_a_b\_ c_',
        'markupBold:*d*',
        'markupBold:*e*',
      ]);
    });

    test('highlights URLs and multi-line #let code/content bodies', () {
      const doc = '''
Visit https://typst.app for docs.
= Docs https://typst.app // note
#let f(x) = {
  let y = x + 12pt
  [Value: *#y*]
}
''';
      expect(_checkInvariants(typstLanguage, doc), isNull);
      final snap = typstLanguage.highlight(doc);
      expect(
        _kinds(
          typstLanguage,
          'Visit https://typst.app for docs.',
        )['https://typst.app'],
        TokenKind.markupLink,
      );
      expect(snap.runsOf(1).first.kind, TokenKind.markupHeading);
      expect(
        snap.runsOf(1).any((r) => r.kind == TokenKind.comment),
        isTrue,
      );
      final headingRuns = snap.runsOf(1);
      expect(
        doc
            .split('\n')[1]
            .substring(headingRuns.first.start, headingRuns.first.end),
        '= Docs https://typst.app ',
      );
      // Multi-line #let body highlights keywords, unit numbers, and content.
      expect(
        snap.runsOf(3).any((r) => r.kind == TokenKind.keyword),
        isTrue,
      );
      expect(
        snap.runsOf(3).any((r) => r.kind == TokenKind.number),
        isTrue,
      );
      expect(
        snap.runsOf(4).any((r) => r.kind == TokenKind.markupBold),
        isTrue,
      );
      expect(
        snap.runsOf(5).any((r) => r.kind == TokenKind.punctuation),
        isTrue,
      );
    });

    test('highlights else keyword after content blocks', () {
      const cond = '''
#if ok [yes] else [no]
#if ok [
  yes
] else if alt [
  maybe
] else [
  no
]
''';
      expect(_checkInvariants(typstLanguage, cond), isNull);
      final single = _kinds(typstLanguage, '#if ok [yes] else [no]');
      expect(single['if'], TokenKind.keyword);
      expect(single['else'], TokenKind.keyword);
      final snap = typstLanguage.highlight(cond);
      final line3 = cond.split('\n')[3];
      expect(
        snap
            .runsOf(3)
            .where((r) => line3.substring(r.start, r.end) == 'else')
            .single
            .kind,
        TokenKind.keyword,
      );
      expect(
        snap
            .runsOf(3)
            .where((r) => line3.substring(r.start, r.end) == 'if')
            .single
            .kind,
        TokenKind.keyword,
      );
      final line5 = cond.split('\n')[5];
      expect(
        snap
            .runsOf(5)
            .where((r) => line5.substring(r.start, r.end) == 'else')
            .single
            .kind,
        TokenKind.keyword,
      );
    });
  });

  group('fuzz invariants', () {
    const alphabet = 'aZ09 \t\n"\'`\\/<>:|+-*={}[]()@#%!._-;\n%%{';
    for (final lang in [
      mermaidLanguage,
      dotLanguage,
      plantumlLanguage,
      typstLanguage,
    ]) {
      test('${lang.name} handles 300 random fuzz inputs', () {
        final rng = Random(lang.name.hashCode & 0xFFFF);
        for (var n = 0; n < 300; n++) {
          final len = rng.nextInt(100);
          final text = String.fromCharCodes([
            for (var i = 0; i < len; i++)
              alphabet.codeUnitAt(rng.nextInt(alphabet.length)),
          ]);
          expect(_checkInvariants(lang, text), isNull, reason: 'fuzz #$n');
        }
      });
    }
  });
}
