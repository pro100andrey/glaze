import 'package:glaze/glaze.dart';
import 'package:test/test.dart';

void main() {
  test('registers protobuf, graphql, hcl, nix, and just', () {
    expect(
      LanguageRegistry.standard.forFile('api.proto'),
      same(protobufLanguage),
    );
    expect(
      LanguageRegistry.standard.forFile('schema.graphql'),
      same(graphqlLanguage),
    );
    expect(LanguageRegistry.standard.forFile('main.tf'), same(hclLanguage));
    expect(LanguageRegistry.standard.forFile('flake.nix'), same(nixLanguage));
    expect(LanguageRegistry.standard.forFile('justfile'), same(justLanguage));
  });

  test('highlights protobuf, graphql, hcl, nix, and just constructs', () {
    final proto = protobufLanguage.highlight('message User { string id = 1; }');
    expect(proto.runsOf(0).first.kind, TokenKind.keyword);
    expect(proto.runsOf(0).any((r) => r.kind == TokenKind.type), isTrue);

    final gql = graphqlLanguage.highlight(
      'query Get(\$id: ID!) @cached { id }\n',
    );
    expect(gql.runsOf(0).any((r) => r.kind == TokenKind.variable), isTrue);
    expect(gql.runsOf(0).any((r) => r.kind == TokenKind.annotation), isTrue);

    final hcl = hclLanguage.highlight(
      'name = "a-\${var.x}"\nbody = <<-EOF\nhi\nEOF\n',
    );
    expect(hcl.runsOf(0).first.kind, TokenKind.key);
    expect(hcl.runsOf(0).any((r) => r.kind == TokenKind.interpolation), isTrue);
    expect(hcl.runsOf(2).single.kind, TokenKind.string);

    final nix = nixLanguage.highlight(
      "pkgs = import <nixpkgs> {}\nmsg = ''\n\${pkgs.x}\n''\n",
    );
    expect(nix.runsOf(0).any((r) => r.kind == TokenKind.string), isTrue);
    expect(nix.runsOf(2).any((r) => r.kind == TokenKind.interpolation), isTrue);

    final just = justLanguage.highlight(
      'build name="app":\n  @echo {{name}}\n',
    );
    expect(just.runsOf(0).first.kind, TokenKind.function);
    expect(
      just.runsOf(1).any((r) => r.kind == TokenKind.interpolation),
      isTrue,
    );
  });
}
