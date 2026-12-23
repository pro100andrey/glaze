/// Java, Kotlin, and Groovy language definitions and lexers.
library;

import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/word_table.dart';
import 'c_family.dart';

/// Java: keywords, built-in types, annotations, `/** */` and `///` doc
/// comments, and `"""` text blocks.
const javaLanguage = Language(
  name: 'java',
  extensions: ['java'],
  editing: EditingData.cStyle,
  lexer: _JavaLexer(),
);

/// Kotlin: nested block comments, soft keywords, raw triple-quoted strings,
/// `$name`/`${code}` string templates, and the `#!` first line of a script.
const kotlinLanguage = Language(
  name: 'kotlin',
  aliases: ['kt', 'kts'],
  extensions: ['kt', 'kts'],
  interpreters: ['kotlin'],
  editing: EditingData.cStyle,
  lexer: _KotlinLexer(),
);

/// Groovy: single- and double-quoted strings, triple quotes, `$a.b`/`${code}`
/// templates, slashy and dollar-slashy strings, annotations, and shebangs.
const groovyLanguage = Language(
  name: 'groovy',
  aliases: ['gradle', 'gvy'],
  extensions: ['groovy', 'gradle', 'gvy'],
  interpreters: ['groovy'],
  editing: EditingData.cStyle,
  lexer: _GroovyLexer(),
);

final _javaWords = WordTable.combine([
  (
    'abstract assert break case catch class const continue default do else '
            'enum extends final finally for goto if implements import '
            'instanceof interface native new package private protected public '
            'return static strictfp super switch synchronized this throw '
            'throws transient try volatile while record sealed permits '
            'non-sealed yield var'
        .split(' '),
    wordKeyword,
  ),
  (
    'boolean byte char double float int long short void String Object'.split(
      ' ',
    ),
    wordType,
  ),
  (const ['true', 'false', 'null'], wordConstant),
  (
    const [
      'class',
      'interface',
      'enum',
      'record',
      'extends',
      'implements',
      'new',
    ],
    wordIntroducer,
  ),
]);

final _kotlinWords = WordTable.combine([
  (
    'as break class continue do else for fun if in interface is object '
            'package return super this throw try typealias typeof val var when '
            'while'
        .split(' '),
    wordKeyword,
  ),
  (
    'by catch constructor delegate dynamic field file finally get import init '
            'param property receiver set setparam value where abstract actual '
            'annotation companion const crossinline data enum expect external '
            'final infix inline inner internal lateinit noinline open operator '
            'out override private protected public reified sealed suspend '
            'tailrec vararg'
        .split(' '),
    wordSoftKeyword,
  ),
  (
    'Any Boolean Byte Char Double Float Int Long Nothing Number Short String '
            'Unit Array List Map Set'
        .split(' '),
    wordType,
  ),
  (const ['true', 'false', 'null'], wordConstant),
  (const ['class', 'interface', 'object', 'typealias'], wordIntroducer),
]);

final _groovyWords = WordTable.combine([
  (
    'abstract as assert break case catch class const continue def default do '
            'else enum extends final finally for goto if implements import in '
            'instanceof interface native new package private protected public '
            'return static strictfp super switch synchronized this threadsafe '
            'throw throws trait transient try volatile while var'
        .split(' '),
    wordKeyword,
  ),
  (
    'boolean byte char double float int long short void String Object List '
            'Map Set'
        .split(' '),
    wordType,
  ),
  (const ['true', 'false', 'null'], wordConstant),
  (
    const [
      'class',
      'interface',
      'enum',
      'record',
      'extends',
      'implements',
      'new',
    ],
    wordIntroducer,
  ),
]);

final class _JavaLexer extends CFamilyLexer {
  const _JavaLexer() : super(tripleQuotes: true, annotations: true);

  @override
  WordTable get words => _javaWords;
}

final class _KotlinLexer extends CFamilyLexer {
  const _KotlinLexer()
    : super(
        nestedComments: true,
        interpolation: Interpolation.dollar,
        tripleQuotes: true,
        rawTriples: true,
        annotations: true,
        firstLineShebang: true,
      );

  @override
  WordTable get words => _kotlinWords;
}

final class _GroovyLexer extends CFamilyLexer {
  const _GroovyLexer()
    : super(
        interpolation: Interpolation.dollar,
        tripleQuotes: true,
        singleQuoteIsString: true,
        annotations: true,
        shebang: true,
        dottedTemplates: true,
        slashyStrings: true,
      );

  @override
  WordTable get words => _groovyWords;
}
