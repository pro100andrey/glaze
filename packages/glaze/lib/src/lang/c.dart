/// C and C++ language definitions and lexers.
library;

import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/word_table.dart';
import 'c_family.dart';

/// C: keywords, built-in types, preprocessor directives, `#include <header>`,
/// `///`/`/** */` doc comments, block comments, line continuations, and
/// `L`/`u`/`U`/`u8` string prefixes.
const cLanguage = Language(
  name: 'c',
  extensions: ['c'],
  editing: EditingData.cStyle,
  lexer: _CLexer(),
);

/// C++: extends C with C++20/23 keywords, module directives and extensions,
/// `::` scopes, `[[attributes]]`, and `R"delim(...)delim"` multiline raw
/// strings.
const cppLanguage = Language(
  name: 'cpp',
  aliases: ['c++', 'cxx', 'cc', 'hpp'],
  extensions: [
    'cpp',
    'cc',
    'cxx',
    'c++',
    'hpp',
    'hh',
    'hxx',
    'h',
    'ipp',
    'inl',
    'cppm',
    'ixx',
    'mpp',
    'ccm',
    'cxxm',
    'c++m',
  ],
  editing: EditingData.cStyle,
  lexer: _CppLexer(),
);

const _cKeywords = [
  'auto', 'break', 'case', 'const', 'continue', 'default', 'do', 'else', //
  'enum', 'extern', 'for', 'goto', 'if', 'inline', 'register', 'restrict',
  'return', 'sizeof', 'static', 'struct', 'switch', 'typedef', 'union',
  'volatile', 'while', 'alignas', 'alignof', 'asm', 'constexpr',
  'static_assert', 'thread_local', 'typeof', 'typeof_unqual', '_Alignas',
  '_Alignof', '_Atomic', '_Generic', '_Noreturn', '_Static_assert',
  '_Thread_local', '__asm__', '__attribute__', '__extension__', '__inline',
  '__inline__', '__restrict', '__restrict__', '__volatile__',
];

const _cppKeywords = [
  'and', 'and_eq', 'bitand', 'bitor', 'catch', 'class', 'compl', 'concept', //
  'consteval', 'constinit', 'const_cast', 'co_await', 'co_return', 'co_yield',
  'decltype', 'delete', 'dynamic_cast', 'explicit', 'export', 'final',
  'friend', 'mutable', 'namespace', 'new', 'noexcept', 'not', 'not_eq',
  'operator', 'or', 'or_eq', 'override', 'private', 'protected', 'public',
  'reinterpret_cast', 'requires', 'static_cast', 'template', 'this', 'throw',
  'try', 'typeid', 'typename', 'using', 'virtual', 'xor', 'xor_eq',
];

const _types = [
  'void', 'char', 'short', 'int', 'long', 'float', 'double', 'signed', //
  'unsigned', 'bool', '_Bool', '_Complex', '_Imaginary', '__int128', 'wchar_t',
  'char8_t', 'char16_t', 'char32_t', 'size_t', 'ssize_t', 'ptrdiff_t',
  'intptr_t', 'uintptr_t', 'int8_t', 'int16_t', 'int32_t', 'int64_t',
  'uint8_t', 'uint16_t', 'uint32_t', 'uint64_t', 'FILE',
];

const _constants = ['true', 'false', 'NULL', 'nullptr'];
const _introducers = ['struct', 'union', 'enum', 'class', 'typename'];
const _stringPrefixes = ['L', 'u', 'U', 'u8'];
const _rawPrefixes = ['R', 'LR', 'uR', 'UR', 'u8R'];

final _cWords = WordTable.combine([
  (_cKeywords, wordKeyword),
  (_types, wordType),
  (_constants, wordConstant),
  (_introducers, wordIntroducer),
  (_stringPrefixes, wordStringPrefix),
]);

final _cppWords = WordTable.combine([
  (_cKeywords, wordKeyword),
  (_cppKeywords, wordKeyword),
  (_types, wordType),
  (_constants, wordConstant),
  (_introducers, wordIntroducer),
  (_stringPrefixes, wordStringPrefix),
  (_rawPrefixes, wordRawPrefix),
]);

final class _CLexer extends CFamilyLexer {
  const _CLexer()
    : super(
        preprocessor: true,
        includes: true,
        lineContinuation: true,
        digitSeparators: true,
      );

  @override
  WordTable get words => _cWords;
}

final class _CppLexer extends CFamilyLexer {
  const _CppLexer()
    : super(
        preprocessor: true,
        includes: true,
        lineContinuation: true,
        digitSeparators: true,
        cppRawStrings: true,
        cppAttributes: true,
        scopes: true,
        modules: true,
      );

  @override
  WordTable get words => _cppWords;
}
