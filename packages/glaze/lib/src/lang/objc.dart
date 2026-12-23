/// Objective-C and Objective-C++ language definition and lexer.
library;

import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/word_table.dart';
import 'c_family.dart';

/// Objective-C and Objective-C++: extends C/C++ with `@"..."` string literals,
/// `@` boxing/selector/directive tokens, Foundation types, and `YES`/`NO`/
/// `nil`/`Nil` constants.
const objcLanguage = Language(
  name: 'objc',
  aliases: ['objective-c', 'objectivec', 'obj-c', 'objc++'],
  extensions: ['m', 'mm'],
  editing: EditingData.cStyle,
  lexer: _ObjcLexer(),
);

final _words = WordTable.combine([
  (
    'auto break case catch class const constexpr continue default delete do '
            'else enum extern for goto if inline namespace new noexcept null '
            'operator private protected public register restrict return sizeof '
            'static struct switch template this throw try typedef typename '
            'union using virtual volatile while __block __strong __weak '
            '__unsafe_unretained __autoreleasing nonatomic atomic readonly '
            'readwrite strong weak assign copy retain nonnull nullable '
            'null_unspecified __bridge __bridge_transfer __bridge_retained '
            'IBAction IBOutlet oneway in out inout bycopy byref'
        .split(' '),
    wordKeyword,
  ),
  (
    'BOOL Class IMP NSArray NSDictionary NSError NSInteger NSNumber NSObject '
            'NSString NSUInteger CGFloat CGPoint CGRect CGSize SEL bool char '
            'double float id instancetype int long short signed unsigned void '
            'int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t '
            'size_t'
        .split(' '),
    wordType,
  ),
  (
    const ['YES', 'NO', 'nil', 'Nil', 'NULL', 'true', 'false', 'nullptr'],
    wordConstant,
  ),
  (const ['class', 'struct', 'enum', 'union'], wordIntroducer),
  (const ['L', 'u', 'U', 'u8'], wordStringPrefix),
  (const ['R', 'LR', 'uR', 'UR', 'u8R'], wordRawPrefix),
]);

final class _ObjcLexer extends CFamilyLexer {
  const _ObjcLexer()
    : super(
        preprocessor: true,
        includes: true,
        lineContinuation: true,
        digitSeparators: true,
        annotations: true,
        objcLiterals: true,
        scopes: true,
        cppRawStrings: true,
      );

  @override
  WordTable get words => _words;
}
