/// Pure Dart, zero-allocation syntax highlighting.
library;

export 'src/engine/highlighted.dart' show Highlighted;
export 'src/engine/highlighter.dart' show Highlighter;
export 'src/kernel/editing.dart' show EditingData;
export 'src/kernel/language.dart' show Language;
export 'src/kernel/registry.dart' show LanguageRegistry;
export 'src/kernel/token.dart'
    show
        LineRunVisitor,
        LineTokens,
        PackedToken,
        Token,
        TokenKind,
        TokenRun,
        TokenTable,
        maxTokenizedLineLength;
export 'src/languages.dart';
export 'src/source/source.dart';
