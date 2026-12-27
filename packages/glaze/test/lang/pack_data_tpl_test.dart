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
  group('csvLanguage and tsvLanguage', () {
    const csv = 'id,name,note\n1,"Ada ""L""",ok\n2,"line1\nline2",42\n';
    const tsv = 'id\tname\tscore\n1\tAda\t99\n';

    test('cycles non-keyword column colors and handles quoted newlines', () {
      expect(_checkInvariants(csvLanguage, csv), isNull);
      expect(_checkInvariants(tsvLanguage, tsv), isNull);
      final k = _kinds(csvLanguage, 'id,name,note');
      expect(k['id'], TokenKind.key);
      expect(k['name'], TokenKind.string);
      expect(k['note'], TokenKind.number);
      expect(
        csvLanguage
            .highlight(csv)
            .runsOf(1)
            .any((r) => r.kind == TokenKind.escape),
        isTrue,
      );
      final snap = csvLanguage.highlight(csv);
      // Line 3 starts inside column 1's multi-line quoted string.
      expect(snap.runsOf(3).first.kind, TokenKind.string);
      expect(snap.runsOf(3).last.kind, TokenKind.number);
    });
  });

  group('prismaLanguage', () {
    const sample = '''
/// User record
model User {
  id    Int     @id @default(autoincrement())
  email String  @unique
  meta  Json?
  @@map("users")
}
''';

    test('takes a quote inside an unquoted field for text', () {
      const csv = 'vinyl,12" record,x\nnext,1';
      expect(_marked(csvLanguage, csv), [
        'key:vinyl',
        'punctuation:,',
        'string:12" record',
        'punctuation:,',
        'number:x',
      ]);
      expect(_marked(csvLanguage, csv, 1), [
        'key:next',
        'punctuation:,',
        'string:1',
      ]);
      expect(_marked(tsvLanguage, 'a\t5" pipe\t3\nb\tc', 1), [
        'key:b',
        'punctuation:\t',
        'string:c',
      ]);
      // Text after a closing quote does not open the field again.
      expect(_marked(csvLanguage, '"a"b"c,d\ne', 1), ['key:e']);
      expect(_checkInvariants(csvLanguage, csv), isNull);
      expect(_checkInvariants(csvLanguage, '"a"b"c,"d\n"",e",f"\ng'), isNull);
    });

    test('highlights Prisma models, types, doc comments, and attributes', () {
      expect(_checkInvariants(prismaLanguage, sample), isNull);
      final snap = prismaLanguage.highlight(sample);
      expect(snap.runsOf(0).first.kind, TokenKind.docComment);
      final k = _kinds(
        prismaLanguage,
        '  id Int @id @default(autoincrement())',
      );
      expect(k['Int'], TokenKind.type);
      expect(k['@id'], TokenKind.annotation);
      expect(k['@default'], TokenKind.annotation);
      expect(k['autoincrement'], TokenKind.function);
    });
  });

  group('kdlLanguage', () {
    const sample = '''
// config
/- disabled true
server host="localhost" port=8080 {
  /* outer /* inner */ end */
  timeout (u32)30
  raw #"hello "world""#
  flag #true
}
''';

    test('highlights KDL nodes, properties, types, and raw strings', () {
      expect(_checkInvariants(kdlLanguage, sample), isNull);
      final k = _kinds(kdlLanguage, 'server host="localhost" port=8080 {');
      expect(k['server'], TokenKind.tag);
      expect(k['host'], TokenKind.attribute);
      expect(k['port'], TokenKind.attribute);
      expect(k['8080'], TokenKind.number);
      expect(_kinds(kdlLanguage, 'flag #true')['#true'], TokenKind.constant);
      expect(_kinds(kdlLanguage, 'timeout (u32)30')['u32'], TokenKind.type);
    });
  });

  group('starlarkLanguage', () {
    test('goes on with a string whose line ends in a backslash', () {
      const source = 'a = "one \\\ndef two" + b\ndef f():\n  pass\n';
      expect(_checkInvariants(starlarkLanguage, source), isNull);
      expect(_marked(starlarkLanguage, source, 1), [
        'string:def two"',
        'operator:+',
      ]);
      expect(_marked(starlarkLanguage, source, 2).first, 'keyword:def');
      const cut = 'a = "one \\\n\ndef f():\n  pass\n';
      expect(_checkInvariants(starlarkLanguage, cut), isNull);
      expect(_marked(starlarkLanguage, cut, 2).first, 'keyword:def');
    });

    const sample = '''
# BUILD.bazel
load("@rules_cc//cc:defs.bzl", "cc_library")
bazel_dep(name = "rules_go", version = "0.50.0")
def helper(x):
    return glob(["**/*.cc"])
''';

    test('highlights Starlark keywords, Bazel built-ins, and kwargs', () {
      expect(_checkInvariants(starlarkLanguage, sample), isNull);
      expect(
        _kinds(starlarkLanguage, 'load("@a", "b")')['load'],
        TokenKind.keyword,
      );
      final k = _kinds(starlarkLanguage, 'bazel_dep(name = "rules_go")');
      expect(k['bazel_dep'], TokenKind.function);
      expect(k['name'], TokenKind.key);
    });
  });

  group('metalLanguage', () {
    const sample = '''
#include <metal_stdlib>
using namespace metal;
kernel void add(device const float4* a [[buffer(0)]],
                uint id [[thread_position_in_grid]]) {
  half4 v = half4(a[id]);
}
''';

    test('takes a continued KDL line for the rest of its node', () {
      const kdl =
          'node 1 \\\n  extra\nnext\nb \\ // why\n  c \\\n  d; e\n'
          'f \\\n\ng\nh """\nx\n""" i\n\\\nj\n';
      List<String> tags(int line) => [
        for (final run in _marked(kdlLanguage, kdl, line))
          if (run.startsWith('tag:')) run,
      ];
      expect(
        [for (var i = 0; i < 14; i++) tags(i)],
        [
          ['tag:node'],
          isEmpty,
          ['tag:next'],
          ['tag:b'],
          isEmpty,
          ['tag:e'],
          ['tag:f'],
          isEmpty,
          ['tag:g'],
          ['tag:h'],
          isEmpty,
          isEmpty,
          isEmpty,
          ['tag:j'],
        ],
      );
      expect(_checkInvariants(kdlLanguage, kdl), isNull);
    });

    test('closes a multi-line raw KDL string at three quotes only', () {
      const kdl = 'a #"""\nsay "hi"# or ""# now\n""""# 1\nb ##"x"# y"## 2\n';
      expect(_marked(kdlLanguage, kdl, 1), ['string:say "hi"# or ""# now']);
      expect(_marked(kdlLanguage, kdl, 2), ['string:""""#', 'number:1']);
      expect(_marked(kdlLanguage, kdl, 3), [
        'tag:b',
        'string:##"x"# y"##',
        'number:2',
      ]);
      expect(_marked(kdlLanguage, 'a r"x" 1 #""# 2 r#"""# 3'), [
        'tag:a',
        'string:r"x"',
        'number:1',
        'string:#""#',
        'number:2',
        'string:r#"""#',
        'number:3',
      ]);
      expect(_checkInvariants(kdlLanguage, kdl), isNull);
    });

    test('reads both orders of the raw bytes prefix of Starlark', () {
      for (final prefix in ['rb', 'br', 'Rb', 'BR']) {
        expect(_marked(starlarkLanguage, '$prefix"\\d+" + 1'), [
          'string:$prefix"\\d+"',
          'operator:+',
          'number:1',
        ]);
      }
      expect(_marked(starlarkLanguage, 'rb = 1').first, 'key:rb');
      expect(_marked(starlarkLanguage, r'b"\n"'), contains(r'escape:\n'));
    });

    test('keeps an escaped quote inside a raw Starlark string', () {
      expect(_marked(starlarkLanguage, r'x = r"a\"b" + y'), [
        'key:x',
        'operator:=',
        r'string:r"a\"b"',
        'operator:+',
      ]);
      const triple = "x = r'''a\\''''\ny";
      expect(_marked(starlarkLanguage, triple, 1), isEmpty);
      expect(_checkInvariants(starlarkLanguage, triple), isNull);
    });

    test('highlights Metal qualifiers, types, and attributes', () {
      expect(_checkInvariants(metalLanguage, sample), isNull);
      final k = _kinds(
        metalLanguage,
        'kernel void add(device const float4* a [[buffer(0)]]) {',
      );
      expect(k['kernel'], TokenKind.keyword);
      expect(k['device'], TokenKind.keyword);
      expect(k['float4'], TokenKind.type);
    });
  });

  group('jinjaLanguage and handlebarsLanguage', () {
    const jinja = '''
{# layout comment #}
<div class="card">
  {% if user.active %}
    <p>{{ user.name | upper }}</p>
  {% endif %}
</div>
''';
    const hbs = r'''
{{!-- block comment --}}
\{{ escaped }}
<section>
  {{#each items as |item|}}
    <span data-i="{{@index}}">{{item.title}}</span>
  {{/each}}
</section>
''';

    test('embeds HTML across Jinja tags and Handlebars blocks', () {
      expect(_checkInvariants(jinjaLanguage, jinja), isNull);
      expect(_checkInvariants(handlebarsLanguage, hbs), isNull);
      final jSnap = jinjaLanguage.highlight(jinja);
      expect(jSnap.runsOf(0).first.kind, TokenKind.comment);
      expect(
        jSnap.runsOf(1).any((r) => r.kind == TokenKind.tag),
        isTrue,
        reason: 'HTML markup should be highlighted',
      );
      final jExpr = _kinds(jinjaLanguage, '  {{ user.name | upper }}');
      expect(jExpr['{{'], TokenKind.interpolation);
      expect(jExpr['upper'], TokenKind.function);
      expect(jExpr['}}'], TokenKind.interpolation);

      final hSnap = handlebarsLanguage.highlight(hbs);
      expect(hSnap.runsOf(0).first.kind, TokenKind.comment);
      expect(hSnap.runsOf(1).first.kind, TokenKind.escape);
      expect(
        _kinds(handlebarsLanguage, '  {{@index}}')['@index'],
        TokenKind.variable,
      );
    });

    test('closes a Jinja expression behind its nested dicts', () {
      // Where the marks of an expression begin.
      List<int> marks(String source, [int line = 0]) => [
        for (final run in jinjaLanguage.highlight(source).runsOf(line))
          if (run.kind == TokenKind.interpolation) run.start,
      ];
      expect(marks('{{ {"a": {"b": 1}} }}<p>'), [0, 19]);
      expect(marks('{{ {"a": {"b": 1}}}}<p>{{ x }}'), [0, 18, 23, 28]);
      expect(marks('{{ f({\n"a": {"b": 1}}) }}', 1), [16]);
      // A brace left open does not take the rest of the file.
      expect(marks('{{ { }}<p>{{ x }}'), [0, 5, 10, 15]);
      expect(
        _checkInvariants(jinjaLanguage, '{{ {\n"a": {"b": 1}} }}\n<p>}}</p>'),
        isNull,
      );
    });

    test('treats Jinja raw and trimmed raw blocks as plain text', () {
      const rawDoc = '''
{% raw %}{{ x }} {% if y %} {# z #}{% endraw %}
{%- raw -%}
  {{ untouched }}
{%- endraw -%}
<p>{{ active }}</p>
''';
      expect(_checkInvariants(jinjaLanguage, rawDoc), isNull);
      final snap = jinjaLanguage.highlight(rawDoc);
      expect(
        snap.runsOf(0).any((r) => r.kind == TokenKind.comment),
        isFalse,
      );
      expect(
        snap.runsOf(0).where((r) => r.kind == TokenKind.interpolation),
        hasLength(4),
      );
      expect(snap.runsOf(2), isEmpty, reason: 'body inside raw stays plain');
      expect(
        snap.runsOf(4).any((r) => r.kind == TokenKind.interpolation),
        isTrue,
      );
    });
  });

  group('fuzz invariants', () {
    const alphabet = 'aZ09 ,\t\n"\'{}[]()<>=-+*/#|@!%#:.;r\\';
    for (final lang in [
      csvLanguage,
      tsvLanguage,
      prismaLanguage,
      kdlLanguage,
      starlarkLanguage,
      metalLanguage,
      jinjaLanguage,
      handlebarsLanguage,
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
