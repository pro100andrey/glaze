import 'package:glaze/glaze.dart';
import 'package:test/test.dart';

void main() {
  test('registers zig, objc, scala, glsl, and wgsl', () {
    expect(LanguageRegistry.standard.forFile('build.zig'), same(zigLanguage));
    expect(LanguageRegistry.standard.forFile('App.mm'), same(objcLanguage));
    expect(
      LanguageRegistry.standard.forFile('Main.scala'),
      same(scalaLanguage),
    );
    expect(LanguageRegistry.standard.forFile('a.frag'), same(glslLanguage));
    expect(LanguageRegistry.standard.forFile('a.wgsl'), same(wgslLanguage));
  });

  test('highlights zig types, builtins, multiline strings, and docs', () {
    final snap = zigLanguage.highlight(
      '/// Doc\nconst x: u256 = @intCast(1);\nconst s = \\\\line\n',
    );
    expect(snap.runsOf(0).single.kind, TokenKind.docComment);
    expect(snap.runsOf(1).any((r) => r.kind == TokenKind.type), isTrue);
    expect(snap.runsOf(1).any((r) => r.kind == TokenKind.annotation), isTrue);
    expect(snap.runsOf(2).last.kind, TokenKind.string);
  });

  test('highlights objc @directives, @"..." strings, and constants', () {
    final snap = objcLanguage.highlight(
      '@interface Foo : NSObject\nNSString *s = @"hi";\nBOOL b = YES;\n@end\n',
    );
    expect(snap.runsOf(0).first.kind, TokenKind.keyword);
    expect(snap.runsOf(1).any((r) => r.kind == TokenKind.string), isTrue);
    expect(snap.runsOf(2).any((r) => r.kind == TokenKind.constant), isTrue);
    expect(snap.runsOf(3).single.kind, TokenKind.keyword);
  });

  test('highlights scala interpolation, glsl layout, and wgsl attributes', () {
    final scalaSnap = scalaLanguage.highlight('val s = s"hi \${name}"\n');
    expect(
      scalaSnap.runsOf(0).any((r) => r.kind == TokenKind.interpolation),
      isTrue,
    );
    final glslSnap = glslLanguage.highlight(
      'layout(location = 0) in vec4 p;\n',
    );
    expect(glslSnap.runsOf(0).any((r) => r.kind == TokenKind.type), isTrue);
    final wgslSnap = wgslLanguage.highlight('@compute fn main() { return; }\n');
    expect(
      wgslSnap.runsOf(0).any((r) => r.kind == TokenKind.annotation),
      isTrue,
    );
  });
}
