/// CSV and TSV delimited table language definitions and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';

/// Comma-separated values (`.csv`): RFC 4180 multi-line quoted fields with
/// `""` escapes and repeating non-keyword column colors.
const csvLanguage = Language(
  name: 'csv',
  extensions: ['csv'],
  editing: EditingData(brackets: '', quotes: '"'),
  lexer: _DelimitedLexer(chComma),
);

/// Tab-separated values (`.tsv`, `.tab`): RFC 4180 multi-line quoted fields
/// with `""` escapes and repeating non-keyword column colors.
const tsvLanguage = Language(
  name: 'tsv',
  aliases: ['tab'],
  extensions: ['tsv', 'tab'],
  editing: EditingData(brackets: '', quotes: '"'),
  lexer: _DelimitedLexer(chTab),
);

// Eight non-keyword kinds so content detection never mistakes prose for CSV.
const List<TokenKind> _columnKinds = [
  TokenKind.key,
  TokenKind.string,
  TokenKind.number,
  TokenKind.type,
  TokenKind.function,
  TokenKind.constant,
  TokenKind.property,
  TokenKind.variable,
];

final class _DelimitedLexer extends Lexer {
  const _DelimitedLexer(this.delimiter);

  final int delimiter;

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && s.indexOfChar(chDoubleQuote) < 0) {
      return StateId.root;
    }
    var inQuote = !state.isRoot;
    var atStart = state.isRoot;
    var col = state.isRoot ? 0 : ((s.states[state]!.flags >> 1) & 7);
    final len = s.length;
    var i = 0;
    while (i < len) {
      if (inQuote) {
        final at = s.indexOfChar(chDoubleQuote, i);
        if (at < 0) {
          return s.states.state(0, flags: 1 | ((col & 7) << 1));
        }
        if (s.unitAt(at + 1) == chDoubleQuote) {
          i = at + 2;
        } else {
          inQuote = false;
          i = at + 1;
        }
      } else {
        if (atStart && s.unitAt(i) == chDoubleQuote) {
          atStart = false;
          inQuote = true;
          i++;
          continue;
        }
        final at = s.indexOfChar(delimiter, i);
        if (at < 0) {
          break;
        }
        col = (col + 1) & 7;
        atStart = true;
        i = at + 1;
      }
    }
    return inQuote
        ? s.states.state(0, flags: 1 | ((col & 7) << 1))
        : StateId.root;
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var inQuote = !state.isRoot;
    // A quote opens a quoted field only as its first character.
    var atStart = state.isRoot;
    var col = state.isRoot ? 0 : ((s.states[state]!.flags >> 1) & 7);
    final len = s.length;
    while (!s.atEnd) {
      final kind = _columnKinds[col];
      if (inQuote) {
        final at = s.indexOfChar(chDoubleQuote);
        if (at < 0) {
          s.emitRest(kind);
          return s.states.state(0, flags: 1 | ((col & 7) << 1));
        }
        s.emit(kind, at);
        if (s.peek(1) == chDoubleQuote) {
          s.emitLength(TokenKind.escape, 2);
        } else {
          s.emitLength(kind, 1);
          inQuote = false;
        }
      } else {
        if (atStart && s.current == chDoubleQuote) {
          s.emitLength(kind, 1);
          atStart = false;
          inQuote = true;
          continue;
        }
        final at = s.indexOfChar(delimiter);
        if (at < 0) {
          s.emitRest(kind);
          break;
        }
        s
          ..emit(kind, at)
          ..emitLength(TokenKind.punctuation, 1);
        col = (col + 1) & 7;
        atStart = true;
      }
    }
    // Keep quote state accurate on empty lines and end of line.
    if (len == 0 && !inQuote) {
      return StateId.root;
    }
    return inQuote
        ? s.states.state(0, flags: 1 | ((col & 7) << 1))
        : StateId.root;
  }
}
