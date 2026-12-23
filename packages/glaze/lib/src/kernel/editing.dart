/// Data an editor needs to type in a language: [EditingData].
library;

/// The comment markers, bracket pairs, and quotes of a language, as constant
/// data for editors. No lexer reads it.
///
/// `const EditingData()`, which a language gets when it names none, has the
/// brackets `()[]{}` and no comments and no quotes.
final class EditingData {
  /// Creates editing data.
  ///
  /// [brackets] holds the pairs side by side, each opening unit before its
  /// closing one. [quotes] holds one unit per quote.
  const EditingData({
    this.lineComment,
    this.blockComment,
    this.brackets = '()[]{}',
    this.quotes = '',
  }) : assert(brackets.length % 2 == 0, 'brackets come in pairs');

  /// `//` and `/* */` comments, `"` and `'` quotes.
  static const cStyle = EditingData(
    lineComment: '//',
    blockComment: (open: '/*', close: '*/'),
    quotes: '"\'',
  );

  /// `#` comments, `"` and `'` quotes.
  static const hashStyle = EditingData(lineComment: '#', quotes: '"\'');

  /// `<!-- -->` comments, `"` and `'` quotes.
  static const markupStyle = EditingData(
    blockComment: (open: '<!--', close: '-->'),
    quotes: '"\'',
  );

  /// The marker that comments out the rest of a line, or `null` if the
  /// language has none.
  final String? lineComment;

  /// The markers around a comment that may start and end inside a line, or
  /// `null` if the language has none.
  final ({String open, String close})? blockComment;

  /// The bracket pairs: `()[]{}` is three of them.
  final String brackets;

  /// The units that open and close a literal or a quoted name.
  final String quotes;

  /// The unit that closes the bracket opened by [unit], or `-1` if [unit]
  /// opens none.
  int closingBracket(int unit) {
    for (var i = 0; i < brackets.length; i += 2) {
      if (brackets.codeUnitAt(i) == unit) {
        return brackets.codeUnitAt(i + 1);
      }
    }
    return -1;
  }

  /// The unit that opens the bracket closed by [unit], or `-1` if [unit]
  /// closes none.
  int openingBracket(int unit) {
    for (var i = 1; i < brackets.length; i += 2) {
      if (brackets.codeUnitAt(i) == unit) {
        return brackets.codeUnitAt(i - 1);
      }
    }
    return -1;
  }

  /// Whether [unit] is one of the [quotes].
  bool isQuote(int unit) {
    for (var i = 0; i < quotes.length; i++) {
      if (quotes.codeUnitAt(i) == unit) {
        return true;
      }
    }
    return false;
  }

  @override
  bool operator ==(Object other) =>
      other is EditingData &&
      other.lineComment == lineComment &&
      other.blockComment == blockComment &&
      other.brackets == brackets &&
      other.quotes == quotes;

  @override
  int get hashCode => Object.hash(lineComment, blockComment, brackets, quotes);

  @override
  String toString() =>
      'EditingData(lineComment: $lineComment, blockComment: $blockComment, '
      'brackets: $brackets, quotes: $quotes)';
}

// Shared by several built-in languages. The public libraries export only
// [EditingData].

/// [EditingData.cStyle] where `'` is not a quote.
const doubleQuotedCEditing = EditingData(
  lineComment: '//',
  blockComment: (open: '/*', close: '*/'),
  quotes: '"',
);

/// [EditingData.cStyle] with `` ` `` quotes too.
const backtickCEditing = EditingData(
  lineComment: '//',
  blockComment: (open: '/*', close: '*/'),
  quotes: '"\'`',
);

/// [EditingData.hashStyle] with `` ` `` quotes too.
const backtickHashEditing = EditingData(lineComment: '#', quotes: '"\'`');
