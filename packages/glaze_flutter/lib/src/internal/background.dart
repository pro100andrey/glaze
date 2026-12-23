/// Background work where there are no isolates: on the web.
library;

/// Whether [runInBackground] leaves the calling thread free.
const hasBackground = false;

/// Runs [work] right away.
Future<T> runInBackground<T>(T Function() work) => Future.value(work());
