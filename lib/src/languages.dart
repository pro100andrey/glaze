/// Built-in languages registered in [LanguageRegistry.standard].
library;

import 'kernel/language.dart';
import 'kernel/registry.dart';
import 'lang/c.dart';
import 'lang/csharp.dart';
import 'lang/dart.dart';
import 'lang/go.dart';
import 'lang/gomod.dart';
import 'lang/javascript.dart';
import 'lang/jvm.dart';
import 'lang/python.dart';
import 'lang/rust.dart';
import 'lang/swift.dart';

export 'lang/c.dart';
export 'lang/csharp.dart';
export 'lang/dart.dart';
export 'lang/go.dart';
export 'lang/gomod.dart';
export 'lang/javascript.dart';
export 'lang/jvm.dart';
export 'lang/python.dart';
export 'lang/rust.dart';
export 'lang/swift.dart';

/// All built-in languages installed in [LanguageRegistry.standard].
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
  rustLanguage,
  goLanguage,
  gomodLanguage,
  pythonLanguage,
];
