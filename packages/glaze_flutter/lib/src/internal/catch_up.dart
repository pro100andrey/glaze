/// Time-boxed checkpoint catch-up shared by widgets and controllers.
library;

import 'package:glaze/glaze.dart';

/// Catches [highlighter] up by at most [maxCheckpoints] checkpoints, stopping
/// early after about four milliseconds, and returns whether it is caught up.
/// At least one checkpoint is lexed, so repeated calls always finish.
bool catchUpWithinBudget(Highlighter highlighter, int maxCheckpoints) {
  final watch = Stopwatch()..start();
  var done = 0;
  while (!highlighter.catchUp(1)) {
    done++;
    if (done >= maxCheckpoints || watch.elapsedMicroseconds >= 4000) {
      return false;
    }
  }
  return true;
}
