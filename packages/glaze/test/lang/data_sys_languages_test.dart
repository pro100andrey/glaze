import 'package:glaze/glaze.dart';
import 'package:glaze/lexer.dart';
import 'package:test/test.dart';

void _assertSkipMatches(Language lang, String source) {
  final lines = source.split('\n');
  final states = StateTable();
  final sFull = TokenScanner('', states);
  final sSkip = TokenScanner('', states)..skipTokens = true;
  var stFull = StateId.root;
  var stSkip = StateId.root;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].endsWith('\r')
        ? lines[i].substring(0, lines[i].length - 1)
        : lines[i];
    sFull.reset(line, first: i == 0);
    sSkip.reset(line, first: i == 0);
    stFull = lang.lexer.lexLine(sFull, stFull);
    stSkip = lang.lexer.skipLine(sSkip, stSkip);
    expect(stSkip, stFull, reason: '${lang.name} line $i: $line');
  }
}

void main() {
  test('registers 12 data/sys languages with lockfiles and .env prefixes', () {
    const dataSys = [
      jsonLanguage,
      yamlLanguage,
      tomlLanguage,
      iniLanguage,
      dotenvLanguage,
      sqlLanguage,
      bashLanguage,
      rubyLanguage,
      luaLanguage,
      assemblyLanguage,
      linkerScriptLanguage,
      diffLanguage,
    ];
    expect(languages.length, greaterThanOrEqualTo(26));
    for (final lang in dataSys) {
      expect(LanguageRegistry.standard.byName(lang.name), same(lang));
    }
    expect(LanguageRegistry.standard.forFile('app.arb'), same(jsonLanguage));
    expect(LanguageRegistry.standard.forFile('log.jsonl'), same(jsonLanguage));
    expect(
      LanguageRegistry.standard.forFile('package-lock.json'),
      same(jsonLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('pubspec.lock'),
      same(yamlLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('Cargo.lock'),
      same(tomlLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('.env.production'),
      same(dotenvLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('boot.S'),
      same(assemblyLanguage),
    );
  });

  test('lexes JSON, YAML, TOML, SQL, Lua, Assembly, and Diff accurately', () {
    final jsonSnap = jsonLanguage.highlight(
      '{"k": -1.5e+2, "h": 0xFF, "b": true} // note\n',
    );
    expect(
      jsonSnap.runsOf(0).any((r) => r.kind == TokenKind.key),
      isTrue,
    );
    expect(
      jsonSnap.runsOf(0).where((r) => r.kind == TokenKind.number).length,
      2,
    );

    final yamlSnap = yamlLanguage.highlight(
      'a: 1_000\nb: .Inf\nc: 0x1A\nd: false\n',
    );
    expect(yamlSnap.runsOf(0).last.kind, TokenKind.number);
    expect(yamlSnap.runsOf(1).last.kind, TokenKind.number);
    expect(yamlSnap.runsOf(2).last.kind, TokenKind.number);
    expect(yamlSnap.runsOf(3).last.kind, TokenKind.constant);

    final tomlSnap = tomlLanguage.highlight(
      '[pkg]\nver = 0x10_20\ndate = 2026-01-02T03:04:05Z\n',
    );
    expect(tomlSnap.runsOf(0).single.kind, TokenKind.heading);
    expect(tomlSnap.runsOf(1).last.kind, TokenKind.number);
    expect(tomlSnap.runsOf(2).last.kind, TokenKind.number);

    final sqlSnap = sqlLanguage.highlight(
      'CREATE TABLE t (id INT PRIMARY KEY, key TEXT);\n',
    );
    final sqlLine = sqlSnap.lineText(0);
    final sqlRuns = sqlSnap.runsOf(0);
    final pkKeyAt = sqlLine.indexOf('KEY');
    final colKeyAt = sqlLine.indexOf('key');
    expect(
      sqlRuns.any(
        (r) =>
            r.start == pkKeyAt &&
            r.end == pkKeyAt + 3 &&
            r.kind == TokenKind.keyword,
      ),
      isTrue,
    );
    expect(
      sqlRuns.any((r) => r.start <= colKeyAt && r.end > colKeyAt),
      isFalse,
    );

    final luaSnap = luaLanguage.highlight(
      'local s = [==[\nstill ]] string\n]==]\n',
    );
    expect(luaSnap.runsOf(1).single.kind, TokenKind.string);
    expect(luaSnap.runsOf(2).single.kind, TokenKind.string);

    final asmSnap = assemblyLanguage.highlight(
      'main:\n  mov rax, xmm7\n  add r8d, #42\n',
    );
    expect(asmSnap.runsOf(0).single.kind, TokenKind.function);
    expect(
      asmSnap.runsOf(1).where((r) => r.kind == TokenKind.variable).length,
      2,
    );
    expect(
      asmSnap.runsOf(2).any((r) => r.kind == TokenKind.variable),
      isTrue,
    );

    final diffSnap = diffLanguage.highlight(
      'diff --git a/x b/x\n@@ -1,2 +1,2 @@ ctx\n--- old\n+++ new\n- gone\n',
    );
    expect(diffSnap.runsOf(0).single.kind, TokenKind.heading);
    expect(diffSnap.runsOf(1).first.kind, TokenKind.heading);
    // Inside hunk counts, `--- old` and `+++ new` are deleted/inserted lines.
    expect(diffSnap.runsOf(2).single.kind, TokenKind.deleted);
    expect(diffSnap.runsOf(3).single.kind, TokenKind.inserted);
    expect(diffSnap.runsOf(4).single.kind, TokenKind.deleted);
  });

  test('embeds JSON inside quoted bash heredocs and skips cleanly', () {
    final script = [
      "cat <<'JSON'",
      '{"ok": true, "n": 42}',
      'JSON',
      'echo "done"',
    ].join('\n');
    final snap = bashLanguage.highlight(script);
    expect(
      snap.runsOf(1).any((r) => r.kind == TokenKind.key),
      isTrue,
    );
    expect(
      snap.runsOf(1).any((r) => r.kind == TokenKind.number),
      isTrue,
    );
    expect(snap.runsOf(2).single.kind, TokenKind.string);
    _assertSkipMatches(bashLanguage, script);
  });

  test('skipLine matches lexLine across all 12 data/sys languages', () {
    const samples = [
      (jsonLanguage, '/* open\ncomment */ {"a": "/*"} // end\n'),
      (yamlLanguage, 'k: |\n  line1\n  line2\nflow: [1,\n  2]\n'),
      (tomlLanguage, 's = """\nmulti\n"""\narr = [\n  1, 2\n]\n'),
      (iniLanguage, 'a = 1 \\\n  2\n'),
      (dotenvLanguage, 'MSG="line1\nline2"\n'),
      (sqlLanguage, '/* a /* b */\nc */ SELECT \$\$hi\nthere\$\$;'),
      (bashLanguage, 'cat <<-EOF\n\tbody \$x\n\tEOF\necho ok\n'),
      (rubyLanguage, '=begin\ndoc\n=end\ns = "hi #{1 + 2}"\n'),
      (luaLanguage, '--[=[\ncomment ]]\n]=]\ns = [==[\nstr\n]==]\n'),
      (assemblyLanguage, '/* block\ncomment */\nmov rax, 1\n'),
      (linkerScriptLanguage, '/* block\n*/ SECTIONS { . = 0x1000; }\n'),
      (diffLanguage, '@@ -1,1 +1,1 @@\n-a\n+b\n'),
    ];
    for (final (lang, sample) in samples) {
      _assertSkipMatches(lang, sample);
    }
  });
}
