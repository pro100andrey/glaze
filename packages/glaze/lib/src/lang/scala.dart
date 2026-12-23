/// Scala 2/3 language definition and lexer.
library;

import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/word_table.dart';
import 'c_family.dart';

/// Scala (and `.sbt`/`.sc` scripts): Scala 2/3 keywords, built-in types,
/// annotations, nested block comments, triple-quoted strings, and `s`/`f`/
/// `raw` interpolated strings.
const scalaLanguage = Language(
  name: 'scala',
  aliases: ['sbt', 'sc'],
  extensions: ['scala', 'sbt', 'sc'],
  interpreters: ['scala', 'amm', 'scala-cli'],
  editing: EditingData.cStyle,
  lexer: _ScalaLexer(),
);

final _words = WordTable.combine([
  (
    'abstract case catch class def do else enum export extends final finally '
            'for forSome given if implicit import lazy match new object '
            'override package private protected return sealed super then this '
            'throw trait try type val var while with yield'
        .split(' '),
    wordKeyword,
  ),
  (
    'as derives end extension infix inline into opaque open transparent using'
        .split(' '),
    wordSoftKeyword,
  ),
  (
    'Any AnyRef AnyVal Boolean Byte Char Double Float Int List Long Map '
            'Nothing Null Option Seq Set Short String Unit Vector'
        .split(' '),
    wordType,
  ),
  (const ['true', 'false', 'null', 'None'], wordConstant),
  (
    const ['class', 'trait', 'object', 'enum', 'extends', 'new'],
    wordIntroducer,
  ),
  (const ['s', 'f', 'raw'], wordStringPrefix),
]);

final class _ScalaLexer extends CFamilyLexer {
  const _ScalaLexer()
    : super(
        nestedComments: true,
        interpolation: Interpolation.dollar,
        tripleQuotes: true,
        rawTriples: true,
        annotations: true,
        shebang: true,
        dottedTemplates: true,
      );

  @override
  WordTable get words => _words;
}
