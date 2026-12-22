import 'package:glaze/glaze.dart';
import 'package:test/test.dart';

void main() {
  test('registers vue, svelte/astro, meson, http, log, and gitignore', () {
    expect(LanguageRegistry.standard.forFile('App.vue'), same(vueLanguage));
    expect(
      LanguageRegistry.standard.forFile('Card.svelte'),
      same(svelteLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('index.astro'),
      same(svelteLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('meson.build'),
      same(mesonLanguage),
    );
    expect(LanguageRegistry.standard.forFile('api.http'), same(httpLanguage));
    expect(LanguageRegistry.standard.forFile('app.log'), same(logLanguage));
    expect(
      LanguageRegistry.standard.forFile('.gitignore'),
      same(gitignoreLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('.gitattributes'),
      same(gitignoreLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('.dockerignore'),
      same(gitignoreLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('.npmignore'),
      same(gitignoreLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('CODEOWNERS'),
      same(gitignoreLanguage),
    );
  });

  test('highlights vue, svelte, astro, meson, http, log, and gitignore', () {
    final vue = vueLanguage.highlight(
      '<template><MyCard @click="go">{{ msg }}</MyCard></template>\n'
      '<script lang="ts">\nconst msg: string = "hi";\n</script>\n'
      '<style>\n.card { color: red; }\n</style>\n',
    );
    expect(vue.runsOf(0).any((r) => r.kind == TokenKind.type), isTrue);
    expect(vue.runsOf(0).any((r) => r.kind == TokenKind.keyword), isTrue);
    expect(vue.runsOf(0).any((r) => r.kind == TokenKind.interpolation), isTrue);
    expect(vue.runsOf(2).any((r) => r.kind == TokenKind.keyword), isTrue);
    expect(vue.runsOf(5).any((r) => r.kind == TokenKind.number), isFalse);

    final astro = svelteLanguage.highlight(
      '---\nconst title: string = "hi";\n---\n{#if ok}<p>{title}</p>{/if}\n',
    );
    expect(astro.runsOf(1).first.kind, TokenKind.keyword);
    expect(astro.runsOf(3).any((r) => r.kind == TokenKind.keyword), isTrue);
    expect(
      astro.runsOf(3).any((r) => r.kind == TokenKind.interpolation),
      isTrue,
    );

    final meson = mesonLanguage.highlight(
      "project('demo', 'c')\nmsg = f'hi @name@'\n",
    );
    expect(meson.runsOf(0).first.kind, TokenKind.function);
    expect(
      meson.runsOf(1).any((r) => r.kind == TokenKind.interpolation),
      isTrue,
    );

    final http = httpLanguage.highlight(
      '### Get\nPOST {{host}}/users HTTP/1.1\n'
      'Content-Type: application/json\n\n'
      '{"ok": true}\n### Next\n',
    );
    expect(http.runsOf(0).single.kind, TokenKind.heading);
    expect(http.runsOf(1).first.kind, TokenKind.keyword);
    expect(
      http.runsOf(1).any((r) => r.kind == TokenKind.interpolation),
      isTrue,
    );
    expect(http.runsOf(4).any((r) => r.kind == TokenKind.key), isTrue);
    expect(http.runsOf(4).any((r) => r.kind == TokenKind.constant), isTrue);
    expect(http.runsOf(5).single.kind, TokenKind.heading);

    final log = logLanguage.highlight(
      '2026-12-22T01:02:03Z ERROR [auth] code=500\n'
      '2026-12-22T01:02:04Z WARN https://example.com\n',
    );
    expect(log.runsOf(0).first.kind, TokenKind.constant);
    expect(log.runsOf(0).any((r) => r.kind == TokenKind.deleted), isTrue);
    expect(log.runsOf(0).any((r) => r.kind == TokenKind.type), isTrue);
    expect(log.runsOf(0).any((r) => r.kind == TokenKind.key), isTrue);
    expect(log.runsOf(1).any((r) => r.kind == TokenKind.annotation), isTrue);
    expect(log.runsOf(1).any((r) => r.kind == TokenKind.string), isTrue);

    final ignore = gitignoreLanguage.highlight(
      '# note\n!keep.log\n**/*.dart\n*.sh text eol=lf\n*.dart @org/team\n',
    );
    expect(ignore.runsOf(0).single.kind, TokenKind.comment);
    expect(ignore.runsOf(1).first.kind, TokenKind.operator);
    expect(ignore.runsOf(2).first.kind, TokenKind.operator);
    expect(ignore.runsOf(3).any((r) => r.kind == TokenKind.key), isTrue);
    expect(ignore.runsOf(3).any((r) => r.kind == TokenKind.constant), isTrue);
    expect(ignore.runsOf(4).any((r) => r.kind == TokenKind.annotation), isTrue);
  });
}
