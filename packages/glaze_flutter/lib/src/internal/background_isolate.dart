/// Background work in isolates: everywhere but on the web.
library;

import 'dart:isolate';

/// Whether [runInBackground] leaves the calling thread free.
const hasBackground = true;

/// Runs [work] in another isolate, which copies what [work] captures.
Future<T> runInBackground<T>(T Function() work) => Isolate.run(work);
