/// Task runner entry point: `dart run tool/xtask.dart <gate|task>`.
library;

import 'dart:io';

import 'package:xtask/xtask.dart';
import 'package:xtask_kit/xtask_kit.dart';

import 'compare.dart';

Future<void> main(List<String> args) async {
  exitCode = await runXtask(
    args,
    verbs: {
      'bench': _bench,
      'compare': compare,
      'publish-glaze': pubPublish(
        const PubPackage('packages/glaze', alreadyServed: AlreadyServed.skip),
      ),
      'publish-flutter': pubPublish(
        const PubPackage(
          'packages/glaze_flutter',
          alreadyServed: AlreadyServed.skip,
        ),
      ),
      'publish-material': pubPublish(
        const PubPackage(
          'packages/glaze_material',
          alreadyServed: AlreadyServed.skip,
        ),
      ),
    },
  );
}

Future<int> _bench(VerbContext c) async {
  final tmpDir = Directory.systemTemp.createTempSync('glaze_bench_');
  final exePath = '${tmpDir.path}/glaze_benchmark';
  try {
    final compileCode = await c.run([
      'dart',
      'compile',
      'exe',
      'packages/glaze/benchmark/glaze_benchmark.dart',
      '-o',
      exePath,
    ]);
    if (compileCode != 0) {
      return ExitCode.taskFailed;
    }
    final runCode = await c.run([exePath]);
    if (runCode != 0) {
      return ExitCode.taskFailed;
    }
    final allocFile = File(
      '${c.root}/packages/glaze/benchmark/alloc_benchmark.dart',
    );
    if (allocFile.existsSync()) {
      final allocCode = await c.run([
        'dart',
        'run',
        'packages/glaze/benchmark/alloc_benchmark.dart',
      ]);
      if (allocCode != 0) {
        return ExitCode.taskFailed;
      }
    }
    for (final (package, file) in const [
      ('glaze_flutter', 'benchmark/flutter_benchmark.dart'),
      ('glaze_material', 'benchmark/field_benchmark.dart'),
    ]) {
      final code = await c.run(
        ['flutter', 'test', file],
        workingDirectory: '${c.root}/packages/$package',
      );
      if (code != 0) {
        return ExitCode.taskFailed;
      }
    }
    return ExitCode.success;
  } finally {
    if (tmpDir.existsSync()) {
      tmpDir.deleteSync(recursive: true);
    }
  }
}
