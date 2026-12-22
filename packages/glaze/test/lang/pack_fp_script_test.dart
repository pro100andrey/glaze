import 'package:glaze/glaze.dart';
import 'package:test/test.dart';

void main() {
  test('registers elixir, haskell, ocaml, powershell, perl, and r', () {
    expect(LanguageRegistry.standard.forFile('mix.exs'), same(elixirLanguage));
    expect(LanguageRegistry.standard.forFile('Main.hs'), same(haskellLanguage));
    expect(LanguageRegistry.standard.forFile('app.ml'), same(ocamlLanguage));
    expect(LanguageRegistry.standard.forFile('app.fs'), same(fsharpLanguage));
    expect(LanguageRegistry.standard.forFile('app.re'), same(reasonLanguage));
    expect(
      LanguageRegistry.standard.forFile('run.ps1'),
      same(powershellLanguage),
    );
    expect(LanguageRegistry.standard.forFile('mod.pm'), same(perlLanguage));
    expect(LanguageRegistry.standard.forFile('plot.r'), same(rLanguage));
  });

  test('highlights key constructs across all 6 FP/scripting languages', () {
    final ex = elixirLanguage.highlight(
      '@moduledoc """\ndoc\n"""\n"hi #{x}" :ok\n',
    );
    expect(ex.runsOf(1).single.kind, TokenKind.docComment);
    expect(ex.runsOf(3).any((r) => r.kind == TokenKind.interpolation), isTrue);
    expect(ex.runsOf(3).any((r) => r.kind == TokenKind.constant), isTrue);

    final hs = haskellLanguage.highlight('-- | Haddock\n{- {-# x #-} -}\n');
    expect(hs.runsOf(0).single.kind, TokenKind.docComment);
    expect(hs.runsOf(1).single.kind, TokenKind.comment);

    final ml = ocamlLanguage.highlight('let s = {id|raw\nline|id}\n');
    expect(ml.runsOf(1).single.kind, TokenKind.string);

    final ps = powershellLanguage.highlight(
      'if (\$a -eq \$true) { Write-Host "\$(1)" }\n',
    );
    expect(ps.runsOf(0).any((r) => r.kind == TokenKind.operator), isTrue);
    expect(ps.runsOf(0).any((r) => r.kind == TokenKind.constant), isTrue);
    expect(ps.runsOf(0).any((r) => r.kind == TokenKind.function), isTrue);

    final pl = perlLanguage.highlight('=head1 H\n=cut\nmy \$x = 1;\n');
    expect(pl.runsOf(0).single.kind, TokenKind.docComment);
    expect(pl.runsOf(2).any((r) => r.kind == TokenKind.variable), isTrue);

    final r = rLanguage.highlight("#' doc\nx <- r\"(hi)\"\n");
    expect(r.runsOf(0).single.kind, TokenKind.docComment);
    expect(r.runsOf(1).any((r) => r.kind == TokenKind.string), isTrue);
  });
}
