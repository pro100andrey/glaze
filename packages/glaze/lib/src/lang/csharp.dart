/// C# language definition and lexer.
library;

import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/word_table.dart';
import 'c_family.dart';

/// C#: keywords, contextual keywords, built-in types, preprocessor directives,
/// `///` doc comments, verbatim `@"..."`, interpolated `$"..."` / `$@"..."` /
/// `@$"..."`, raw triple-quoted interpolated strings, and the `#!` first line
/// of a script.
const csharpLanguage = Language(
  name: 'csharp',
  aliases: ['cs', 'c#'],
  extensions: ['cs', 'csx'],
  interpreters: ['dotnet-script'],
  editing: EditingData.cStyle,
  lexer: _CSharpLexer(),
);

final _words = WordTable.combine([
  (
    'abstract as base break case catch checked class const continue default '
            'delegate do else enum event explicit extern finally fixed for '
            'foreach goto if implicit in interface internal is lock namespace '
            'new operator out override params private protected public '
            'readonly ref return sealed sizeof stackalloc static struct '
            'switch this throw try typeof unchecked unsafe using virtual '
            'volatile while record init required'
        .split(' '),
    wordKeyword,
  ),
  (
    'add alias and ascending async await by descending dynamic equals from '
            'get global group into join let managed nameof nint nuint not '
            'notnull on or orderby partial remove select set unmanaged value '
            'var when where with yield file scoped'
        .split(' '),
    wordSoftKeyword,
  ),
  (
    'bool byte char decimal double float int long object sbyte short string '
            'uint ulong ushort void'
        .split(' '),
    wordType,
  ),
  (const ['true', 'false', 'null'], wordConstant),
  (
    const ['class', 'struct', 'interface', 'enum', 'record', 'new'],
    wordIntroducer,
  ),
]);

final class _CSharpLexer extends CFamilyLexer {
  const _CSharpLexer()
    : super(
        interpolation: Interpolation.brace,
        tripleQuotes: true,
        rawTriples: true,
        csharpStrings: true,
        preprocessor: true,
        firstLineShebang: true,
      );

  @override
  WordTable get words => _words;
}
