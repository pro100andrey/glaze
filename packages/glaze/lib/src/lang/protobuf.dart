/// Protocol Buffers (`.proto`, `.textproto`, `.pbtxt`) language definition
/// and lexer.
library;

import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/word_table.dart';
import 'c_family.dart';

/// Protocol Buffers (proto2, proto3, Editions, and textproto): keywords,
/// scalar types, messages/services/enums, comments, and single/double-quoted
/// strings.
const protobufLanguage = Language(
  name: 'protobuf',
  aliases: ['proto', 'proto3', 'proto2'],
  extensions: ['proto', 'textproto', 'pbtxt'],
  editing: EditingData.cStyle,
  lexer: _ProtobufLexer(),
);

final _words = WordTable.combine([
  (
    'syntax edition package import public weak option message enum service '
            'rpc returns stream oneof map repeated optional required reserved '
            'extensions extend to max group export local'
        .split(' '),
    wordKeyword,
  ),
  (
    'double float int32 int64 uint32 uint64 sint32 sint64 fixed32 fixed64 '
            'sfixed32 sfixed64 bool string bytes'
        .split(' '),
    wordType,
  ),
  (const ['true', 'false'], wordConstant),
  (const ['message', 'enum', 'service', 'extend'], wordIntroducer),
]);

final class _ProtobufLexer extends CFamilyLexer {
  const _ProtobufLexer()
    : super(
        singleQuoteIsString: true,
        charLiterals: false,
        hashComments: true,
      );

  @override
  WordTable get words => _words;
}
