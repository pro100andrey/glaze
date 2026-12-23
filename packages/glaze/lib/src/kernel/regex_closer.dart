/// Look-ahead for regular expression literals.
library;

import 'ascii.dart';
import 'scanner.dart';

/// Finds the `/` that closes a regular expression.
///
/// Takes time linear in the line, however many `/` on it open none: once a scan
/// has reached the end of the line in vain, it is known for how far the later
/// ones fail, too. Positions on one line must not decrease.
final class RegexCloser {
  var _failedLine = -1;
  var _failsTo = 0;

  /// Offset of the `/` that closes the expression whose text starts at [from],
  /// or `-1`. One within `[...]` or after a backslash does not close it.
  int find(TokenScanner s, int from) {
    final failed = _failedLine == s.lineId;
    if (failed && from < _failsTo) {
      return -1;
    }
    final len = s.length;
    var bracket = len;
    var inClass = false;
    for (var i = from; i < len; i++) {
      final u = s.unitAt(i);
      if (u == chBackslash) {
        i++;
      } else if (u == chOpenBracket || u == chCloseBracket) {
        if (bracket == len) {
          bracket = i;
        }
        if (failed) {
          // Whatever a scan started with, a bracket puts it into the state of
          // the one that failed.
          break;
        }
        inClass = u == chOpenBracket;
      } else if (u == chSlash && !inClass) {
        return i;
      }
    }
    _failedLine = s.lineId;
    _failsTo = bracket + 1;
    return -1;
  }
}
