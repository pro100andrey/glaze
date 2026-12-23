/// Solidity language definition and lexer.
library;

import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/word_table.dart';
import 'c_family.dart';

/// Solidity: keywords, sized types such as `uint256` and `bytes32`, `///` and
/// `/** */` documentation, `hex"..."` and `unicode"..."` literals, and units
/// such as `ether`.
const solidityLanguage = Language(
  name: 'solidity',
  aliases: ['sol'],
  extensions: ['sol'],
  editing: EditingData.cStyle,
  lexer: _SolidityLexer(),
);

final _words = WordTable.combine([
  (
    'abstract anonymous as assembly break calldata catch constant constructor '
            'continue contract delete do else emit enum event external '
            'fallback for function if immutable import indexed interface '
            'internal is let library mapping memory modifier new override '
            'payable pragma private public pure receive return returns '
            'storage struct super switch case default this throw try type '
            'unchecked using view virtual while'
        .split(' '),
    wordKeyword,
  ),
  (
    'days ether from global gwei hours leave minutes seconds solidity '
            'transient weeks wei years'
        .split(' '),
    wordSoftKeyword,
  ),
  (const ['address', 'bool', 'byte', 'bytes', 'string'], wordType),
  (const ['int', 'uint', 'fixed', 'ufixed'], wordType),
  ([for (var bits = 8; bits <= 256; bits += 8) 'int$bits'], wordType),
  ([for (var bits = 8; bits <= 256; bits += 8) 'uint$bits'], wordType),
  ([for (var size = 1; size <= 32; size++) 'bytes$size'], wordType),
  (const ['true', 'false'], wordConstant),
  (
    const [
      'contract',
      'enum',
      'interface',
      'is',
      'library',
      'new',
      'struct',
    ],
    wordIntroducer,
  ),
  (const ['hex', 'unicode'], wordStringPrefix),
]);

final class _SolidityLexer extends CFamilyLexer {
  const _SolidityLexer() : super(singleQuoteIsString: true);

  @override
  WordTable get words => _words;
}
