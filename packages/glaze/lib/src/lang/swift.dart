/// Swift language definition and lexer.
library;

import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/word_table.dart';
import 'c_family.dart';

/// Swift: nested block comments, `@attributes`, `#if` directives, triple-quoted
/// strings, extended `#"..."#` delimiters, and balanced `\(...)` string
/// interpolation.
const swiftLanguage = Language(
  name: 'swift',
  extensions: ['swift'],
  interpreters: ['swift'],
  editing: doubleQuotedCEditing,
  lexer: _SwiftLexer(),
);

final _words = WordTable.combine([
  (
    'actor any as associatedtype async await break case catch class continue '
            'default defer deinit do else enum extension fallthrough '
            'fileprivate for func guard if import in indirect infix init inout '
            'internal is lazy let macro mutating nonisolated nonmutating open '
            'operator optional override postfix precedencegroup prefix private '
            'protocol public repeat required rethrows return static struct '
            'subscript super switch throw throws try typealias unowned var '
            'weak where while willSet didSet get set some'
        .split(' '),
    wordKeyword,
  ),
  (
    'Any AnyObject Bool Character Double Float Int Int8 Int16 Int32 Int64 '
            'Never Self String UInt UInt8 UInt16 UInt32 UInt64 Void Array '
            'Dictionary Set Optional'
        .split(' '),
    wordType,
  ),
  (const ['true', 'false', 'nil', 'self'], wordConstant),
  (
    const [
      'class',
      'struct',
      'enum',
      'protocol',
      'extension',
      'typealias',
      'actor',
      'associatedtype',
    ],
    wordIntroducer,
  ),
]);

final class _SwiftLexer extends CFamilyLexer {
  const _SwiftLexer()
    : super(
        nestedComments: true,
        interpolation: Interpolation.paren,
        tripleQuotes: true,
        charLiterals: false,
        hashStrings: true,
        hashMacros: true,
        annotations: true,
      );

  @override
  WordTable get words => _words;
}
