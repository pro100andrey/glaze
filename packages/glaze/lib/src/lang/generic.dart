/// The language for code of an unknown language.
library;

import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import 'data_lexer.dart';

/// Code in an unknown language: strings, numbers, comments, calls, and the
/// words that many languages share, in any letter case.
///
/// It claims no file name and no extension, and `detectLanguage` never answers
/// it: ask for it by name. It is made to do little harm where it guesses
/// wrong:
///
/// * a string ends with its line, except `"""`, and `don't` opens none;
/// * `#` comments only before a blank, `#`, `!`, `-` or `=`, so that `#fff`
///   and `#12` are no comments;
/// * `--` and `;;` comment only before a blank or their own character, so that
///   `i--` and `for (;;)` are no comments, and a single `;` never does.
const genericLanguage = Language(
  name: 'generic',
  editing: EditingData.cStyle,
  lexer: _GenericLexer(),
);

/// A constant door to a [DataLexer], which is made on first use.
final class _GenericLexer extends Lexer {
  const _GenericLexer();

  static final _data = DataLexer(
    words: {
      TokenKind.keyword:
          'abstract async await begin break case catch class const continue '
                  'def default do elif else elseif elsif end endif enum '
                  'export extends finally fn for foreach func function goto '
                  'if implements import in instanceof interface lambda let '
                  'module namespace new package private procedure protected '
                  'public raise repeat return sizeof static struct switch '
                  'then throw throws try typedef typeof unless until var '
                  'virtual while yield'
              .split(' '),
      TokenKind.type:
          'bool boolean byte char double float int integer long short '
                  'signed unsigned void'
              .split(' '),
      TokenKind.constant: 'false nil null nullptr self this true undefined none'
          .split(' '),
    },
    caseless: true,
    // `https://` stays, by a rule of the lexer.
    lineComments: const [
      '//',
      '# ', '#\t', '##', '#!', '#-', '#=', //
      '-- ', '---',
      ';; ', ';;;',
    ],
    blockComments: const [
      (open: '/*', close: '*/'),
      (open: '<!--', close: '-->'),
    ],
    strings: const [
      StringDelimiter('"'),
      StringDelimiter("'"),
      StringDelimiter('"""', multiline: true),
      // The one quote of Ada, Pascal, or VHDL, which opens no `"""` string.
      StringDelimiter('""""'),
    ],
    // `don't` and `x'` are names; a `'` that starts a token opens a string.
    wordCharacters: "'",
  );

  @override
  StateId lexLine(TokenScanner s, StateId state) => _data.lexLine(s, state);

  @override
  StateId skipLine(TokenScanner s, StateId state) => _data.skipLine(s, state);
}
