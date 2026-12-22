/// Core lexer contract and embedded-language exit protocol.
library;

import 'scanner.dart';
import 'state_table.dart';

/// Stateless line-by-line lexer for one language.
///
/// Implementations hold no mutable fields: a single `const` instance lexes any
/// number of sources concurrently across isolates.
abstract class Lexer {
  /// Creates a stateless lexer.
  const Lexer();

  /// Lexes the line currently bound to [s] starting in [state] and returns the
  /// [StateId] in which the line ends.
  StateId lexLine(TokenScanner s, StateId state);

  /// Advances state across the line in [s] without emitting tokens, returning
  /// the same ending [StateId] as [lexLine].
  ///
  /// Languages override this with a fast state-only scan so checkpoint catch-up
  /// avoids word classification, number parsing, and token buffer writes.
  StateId skipLine(TokenScanner s, StateId state) => lexLine(s, state);
}

/// Specifies how a guest language embedded inside a host language terminates.
sealed class EmbedExit {
  const EmbedExit();
}

/// A host delimiter that ends an embedded guest regardless of guest syntax
/// (for example `</script>`, Markdown closing fences, or heredoc labels).
abstract base class RawEmbedExit extends EmbedExit {
  /// Creates a raw delimiter exit.
  const RawEmbedExit();

  /// Finds the offset in `[from, limit)` where the host delimiter starts, or
  /// returns [limit] when the guest continues past this line.
  int findExit(
    TokenScanner s,
    int from,
    int limit,
    LexStateNode hostFrame,
  );
}

/// A bracket-balanced exit where an unmatched [closeChar] in guest code returns
/// control to the host (for example `${...}`, `$(...)`, or JSX `{...}`).
final class BalancedEmbedExit extends EmbedExit {
  /// Creates a balanced exit counting [openChar] against [closeChar].
  const BalancedEmbedExit({required this.openChar, required this.closeChar});

  /// Code unit of the opening bracket.
  final int openChar;

  /// Code unit of the unmatched closing bracket that exits the guest.
  final int closeChar;
}
