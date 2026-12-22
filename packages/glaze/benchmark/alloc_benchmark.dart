/// VM Service steady-state allocation verification benchmark for `glaze`.
///
/// Asserts zero `String`, zero `Uint32List`, and zero `_Map`/`_LinkedHashMap`
/// allocations during:
/// 1. Steady-state ping-pong slab scrolling across 4,000 Dart lines.
/// 2. Full 12,000-line pure-ASCII UTF-8 `skipLine` `catchUp` after an edit.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:isolate';

const _trackedClasses = [
  '_OneByteString',
  '_TwoByteString',
  '_ExternalOneByteString',
  'String',
  '_Uint32List',
  'Uint32List',
  '_Int32List',
  'Int32List',
  '_GrowableList',
  '_Closure',
  '_Map',
  '_LinkedHashMap',
  'LineTokens',
];

final class _RpcClient {
  _RpcClient(this._ws) {
    _ws.listen((raw) {
      final decoded = jsonDecode(raw as String) as Map<String, Object?>;
      final id = decoded['id'];
      if (id is int) {
        final completer = _pending.remove(id);
        if (completer == null) {
          return;
        }
        final error = decoded['error'];
        if (error != null) {
          completer.completeError(StateError('VM Service error: $error'));
        } else {
          completer.complete(decoded['result']! as Map<String, Object?>);
        }
      }
    });
  }

  final WebSocket _ws;
  final _pending = <int, Completer<Map<String, Object?>>>{};
  var _nextId = 1;

  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?> params = const {},
  ]) {
    final id = _nextId++;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    _ws.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    return completer.future;
  }

  Future<void> close() => _ws.close();
}

Map<String, int> _extractTracked(Map<String, Object?> profile) {
  final counts = <String, int>{for (final name in _trackedClasses) name: 0};
  final members = profile['members']! as List<Object?>;
  for (final raw in members) {
    final entry = raw! as Map<String, Object?>;
    final cls = entry['class']! as Map<String, Object?>;
    final name = cls['name']! as String;
    if (counts.containsKey(name)) {
      counts[name] = entry['instancesAccumulated']! as int;
    }
  }
  return counts;
}

void _printAndAssert(String label, Map<String, int> counts) {
  stdout.writeln('Allocation profile: $label');
  var failed = false;
  for (final name in _trackedClasses) {
    final count = counts[name]!;
    stdout.writeln('  ${name.padRight(24)} $count');
    if (count != 0) {
      failed = true;
    }
  }
  if (failed) {
    throw StateError('non-zero steady-state allocations in $label: $counts');
  }
}

Future<void> main() async {
  final info = await Service.controlWebServer(
    enable: true,
    silenceOutput: true,
  );
  final wsUri = info.serverWebSocketUri;
  if (wsUri == null) {
    throw StateError('VM Service unavailable; run under dart run (JIT).');
  }

  final ws = await WebSocket.connect(wsUri.toString());
  final rpc = _RpcClient(ws);
  final port = ReceivePort();
  final queue = <Object?>[];
  Completer<Object?>? waiter;
  port.listen((msg) {
    final w = waiter;
    if (w != null) {
      waiter = null;
      w.complete(msg);
    } else {
      queue.add(msg);
    }
  });

  Future<Object?> nextReply() {
    if (queue.isNotEmpty) {
      return Future.value(queue.removeAt(0));
    }
    final c = Completer<Object?>();
    waiter = c;
    return c.future;
  }

  final localWorker = File('benchmark/_alloc_worker.dart');
  final workerFile =
      (localWorker.existsSync()
              ? localWorker
              : File('packages/glaze/benchmark/_alloc_worker.dart'))
          .absolute;
  final worker = await Isolate.spawnUri(
    workerFile.uri,
    const [],
    port.sendPort,
  );

  try {
    final workerIsolateId = (await nextReply())! as String;
    final workerPort = ((await nextReply())! as SendPort)..send(0);

    // Warm up JIT and internal buffers.
    await nextReply();

    // Calibrate fixed VM Service getAllocationProfile RPC overhead using
    // empty no-op round-trips (skipping the first round).
    final overhead = <String, int>{};
    for (var round = 0; round < 5; round++) {
      final calBefore = _extractTracked(
        await rpc.call('getAllocationProfile', {
          'isolateId': workerIsolateId,
          'gc': true,
        }),
      );
      workerPort.send(9);
      await nextReply();
      final calAfter = _extractTracked(
        await rpc.call('getAllocationProfile', {
          'isolateId': workerIsolateId,
        }),
      );
      if (round == 0) {
        continue;
      }
      for (final name in _trackedClasses) {
        final delta = calAfter[name]! - calBefore[name]!;
        final prev = overhead[name];
        if (prev == null || delta < prev) {
          overhead[name] = delta < 0 ? 0 : delta;
        }
      }
    }
    stdout.writeln('Calibrated VM Service RPC overhead: $overhead');

    int net(int after, int before, String name) {
      final adjusted = after - before - (overhead[name] ?? 0);
      return adjusted < 0 ? 0 : adjusted;
    }

    // Measure 1: steady-state ping-pong slab scrolling.
    final scrollBefore = _extractTracked(
      await rpc.call('getAllocationProfile', {
        'isolateId': workerIsolateId,
        'gc': true,
      }),
    );
    workerPort.send(1);
    await nextReply();
    final scrollAfter = _extractTracked(
      await rpc.call('getAllocationProfile', {
        'isolateId': workerIsolateId,
      }),
    );
    _printAndAssert(
      'steady-state ping-pong slab scroll (4,000 lines)',
      {
        for (final name in _trackedClasses)
          name: net(scrollAfter[name]!, scrollBefore[name]!, name),
      },
    );

    // Measure 2: full 12,000-line pure-ASCII UTF-8 skipLine catchUp.
    final catchUpBefore = _extractTracked(
      await rpc.call('getAllocationProfile', {
        'isolateId': workerIsolateId,
        'gc': true,
      }),
    );
    workerPort.send(2);
    await nextReply();
    final catchUpAfter = _extractTracked(
      await rpc.call('getAllocationProfile', {
        'isolateId': workerIsolateId,
      }),
    );
    _printAndAssert(
      'pure-ASCII UTF-8 skipLine catchUp (12,000 lines)',
      {
        for (final name in _trackedClasses)
          name: net(catchUpAfter[name]!, catchUpBefore[name]!, name),
      },
    );

    // Measure 3: single-line edit + 60-line forEachLineRun viewport.
    final editBefore = _extractTracked(
      await rpc.call('getAllocationProfile', {
        'isolateId': workerIsolateId,
        'gc': true,
      }),
    );
    workerPort.send(4);
    await nextReply();
    final editAfter = _extractTracked(
      await rpc.call('getAllocationProfile', {
        'isolateId': workerIsolateId,
      }),
    );
    _printAndAssert(
      '50 Editable replaceRange + 3,000 visitLineRuns',
      {
        for (final name in _trackedClasses)
          name: net(editAfter[name]!, editBefore[name]!, name),
      },
    );

    workerPort.send(3);
    final materialized = (await nextReply())! as int;
    stdout.writeln('UTF-8 linesMade + linesSliced: $materialized');
    if (materialized != 0) {
      throw StateError(
        'expected 0 materialized/sliced lines, got $materialized',
      );
    }

    workerPort.send(99);
    await nextReply();
  } finally {
    worker.kill(priority: Isolate.immediate);
    port.close();
    await ws.close();
    await Service.controlWebServer(silenceOutput: true);
  }
}
