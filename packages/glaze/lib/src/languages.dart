/// Built-in languages registered in [LanguageRegistry.standard].
library;

import 'kernel/language.dart';
import 'kernel/registry.dart';
import 'lang/assembly.dart';
import 'lang/bash.dart';
import 'lang/batch.dart';
import 'lang/c.dart';
import 'lang/clojure.dart';
import 'lang/cmake.dart';
import 'lang/csharp.dart';
import 'lang/css.dart';
import 'lang/csv.dart';
import 'lang/dart.dart';
import 'lang/diff.dart';
import 'lang/dockerfile.dart';
import 'lang/dot.dart';
import 'lang/elixir.dart';
import 'lang/erlang.dart';
import 'lang/generic.dart';
import 'lang/gitignore.dart';
import 'lang/go.dart';
import 'lang/gomod.dart';
import 'lang/graphql.dart';
import 'lang/haskell.dart';
import 'lang/hcl.dart';
import 'lang/html.dart';
import 'lang/http.dart';
import 'lang/ini.dart';
import 'lang/javascript.dart';
import 'lang/json.dart';
import 'lang/julia.dart';
import 'lang/justfile.dart';
import 'lang/jvm.dart';
import 'lang/kdl.dart';
import 'lang/latex.dart';
import 'lang/linker_script.dart';
import 'lang/log.dart';
import 'lang/lua.dart';
import 'lang/makefile.dart';
import 'lang/markdown.dart';
import 'lang/mermaid.dart';
import 'lang/meson.dart';
import 'lang/nginx.dart';
import 'lang/nix.dart';
import 'lang/objc.dart';
import 'lang/ocaml.dart';
import 'lang/perl.dart';
import 'lang/php.dart';
import 'lang/plantuml.dart';
import 'lang/powershell.dart';
import 'lang/prisma.dart';
import 'lang/protobuf.dart';
import 'lang/python.dart';
import 'lang/r.dart';
import 'lang/ruby.dart';
import 'lang/rust.dart';
import 'lang/scala.dart';
import 'lang/sfc.dart';
import 'lang/shaders.dart';
import 'lang/solidity.dart';
import 'lang/sql.dart';
import 'lang/starlark.dart';
import 'lang/swift.dart';
import 'lang/template.dart';
import 'lang/toml.dart';
import 'lang/typst.dart';
import 'lang/yaml.dart';
import 'lang/zig.dart';

export 'lang/assembly.dart';
export 'lang/bash.dart';
export 'lang/batch.dart';
export 'lang/c.dart';
export 'lang/clojure.dart';
export 'lang/cmake.dart';
export 'lang/csharp.dart';
export 'lang/css.dart';
export 'lang/csv.dart';
export 'lang/dart.dart';
export 'lang/diff.dart';
export 'lang/dockerfile.dart';
export 'lang/dot.dart';
export 'lang/elixir.dart';
export 'lang/erlang.dart';
export 'lang/generic.dart';
export 'lang/gitignore.dart';
export 'lang/go.dart';
export 'lang/gomod.dart';
export 'lang/graphql.dart';
export 'lang/haskell.dart';
export 'lang/hcl.dart';
export 'lang/html.dart';
export 'lang/http.dart';
export 'lang/ini.dart';
export 'lang/javascript.dart';
export 'lang/json.dart';
export 'lang/julia.dart';
export 'lang/justfile.dart';
export 'lang/jvm.dart';
export 'lang/kdl.dart';
export 'lang/latex.dart';
export 'lang/linker_script.dart';
export 'lang/log.dart';
export 'lang/lua.dart';
export 'lang/makefile.dart';
export 'lang/markdown.dart';
export 'lang/mermaid.dart';
export 'lang/meson.dart';
export 'lang/nginx.dart';
export 'lang/nix.dart';
export 'lang/objc.dart';
export 'lang/ocaml.dart';
export 'lang/perl.dart';
export 'lang/php.dart' hide phpCodeFrame;
export 'lang/plantuml.dart';
export 'lang/powershell.dart';
export 'lang/prisma.dart';
export 'lang/protobuf.dart';
export 'lang/python.dart';
export 'lang/r.dart';
export 'lang/ruby.dart';
export 'lang/rust.dart';
export 'lang/scala.dart';
export 'lang/sfc.dart';
export 'lang/shaders.dart';
export 'lang/solidity.dart';
export 'lang/sql.dart';
export 'lang/starlark.dart';
export 'lang/swift.dart';
export 'lang/template.dart';
export 'lang/toml.dart';
export 'lang/typst.dart';
export 'lang/yaml.dart';
export 'lang/zig.dart';

/// All 79 built-in languages installed in [LanguageRegistry.standard].
const List<Language> languages = [
  cLanguage,
  cppLanguage,
  csharpLanguage,
  javaLanguage,
  kotlinLanguage,
  groovyLanguage,
  swiftLanguage,
  dartLanguage,
  javascriptLanguage,
  typescriptLanguage,
  tsxLanguage,
  rustLanguage,
  goLanguage,
  gomodLanguage,
  pythonLanguage,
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
  cssLanguage,
  scssLanguage,
  htmlLanguage,
  phpLanguage,
  cmakeLanguage,
  dockerfileLanguage,
  makefileLanguage,
  markdownLanguage,
  zigLanguage,
  objcLanguage,
  scalaLanguage,
  glslLanguage,
  wgslLanguage,
  metalLanguage,
  protobufLanguage,
  graphqlLanguage,
  hclLanguage,
  nixLanguage,
  justLanguage,
  elixirLanguage,
  haskellLanguage,
  ocamlLanguage,
  fsharpLanguage,
  reasonLanguage,
  powershellLanguage,
  perlLanguage,
  rLanguage,
  vueLanguage,
  svelteLanguage,
  jinjaLanguage,
  handlebarsLanguage,
  mesonLanguage,
  httpLanguage,
  logLanguage,
  gitignoreLanguage,
  solidityLanguage,
  juliaLanguage,
  clojureLanguage,
  erlangLanguage,
  latexLanguage,
  nginxLanguage,
  batchLanguage,
  mermaidLanguage,
  dotLanguage,
  plantumlLanguage,
  typstLanguage,
  csvLanguage,
  tsvLanguage,
  prismaLanguage,
  kdlLanguage,
  starlarkLanguage,
  genericLanguage,
];
