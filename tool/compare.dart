/// The `compare` verb: instructions per highlighted line, checkout against
/// the published `glaze`.
library;

import 'dart:io';

import 'package:xtask/xtask.dart';

const _baseline = '0.1.0';
const _limit = 1.02;

// The count at the lower number of iterations holds the start-up and the
// corpus, so the difference of the two is highlighting alone.
const _few = 10;
const _many = 110;

/// Fails when a case of `compare_workload.dart` costs more than [_limit] times
/// the instructions it costs with the published [_baseline].
Future<int> compare(VerbContext c) async {
  final reason = await _cannotCount();
  if (reason != null) {
    c.out.writeln('compare: cannot measure: $reason');
    return ExitCode.taskFailed;
  }
  final checkoutPath = '${c.root}/packages/glaze'.replaceAll("'", "''");
  final tmp = Directory.systemTemp.createTempSync('glaze_compare_');
  try {
    final built = await Future.wait([
      _build(c, '${tmp.path}/published', 'glaze: $_baseline'),
      _build(c, '${tmp.path}/checkout', "glaze:\n    path: '$checkoutPath'"),
    ]);
    final [published, checkout] = built;
    if (published == null || checkout == null) {
      return ExitCode.taskFailed;
    }
    return await _measure(c, published, checkout);
  } on ProcessException catch (e) {
    c.out.writeln('compare: ${e.executable}: ${e.message}');
    return ExitCode.taskFailed;
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

/// Why `perf` cannot count instructions here, or null when it can.
Future<String?> _cannotCount() async {
  if (!Platform.isLinux) {
    return 'perf exists only on Linux';
  }
  try {
    await _count(['true']);
    return null;
  } on ProcessException catch (e) {
    return 'perf stat -e instructions:u: ${e.message.trim()}';
  }
}

/// Compiles the workload in a project of its own at [dir] that depends on
/// [dependency]. Returns the executable, or null after printing the failure.
Future<String?> _build(VerbContext c, String dir, String dependency) async {
  Directory('$dir/bin').createSync(recursive: true);
  for (final name in ['compare_workload.dart', 'corpus.dart']) {
    File('${c.root}/packages/glaze/benchmark/$name').copySync('$dir/bin/$name');
  }
  File('$dir/pubspec.yaml').writeAsStringSync('''
name: glaze_compare
publish_to: none
environment:
  sdk: ^3.13.0
dependencies:
  $dependency
''');
  const get = ['pub', 'get'];
  var result = await Process.run('dart', [
    ...get,
    '--offline',
  ], workingDirectory: dir);
  // The pub cache may not have the published version yet.
  if (result.exitCode != 0) {
    result = await Process.run('dart', get, workingDirectory: dir);
  }
  if (result.exitCode == 0) {
    result = await Process.run('dart', [
      'compile',
      'exe',
      'bin/compare_workload.dart',
      '-o',
      'workload',
    ], workingDirectory: dir);
  }
  if (result.exitCode != 0) {
    c.out.writeln('compare: build failed for $dependency');
    c.out.writeln('${result.stdout}${result.stderr}');
    return null;
  }
  return '$dir/workload';
}

Future<int> _measure(VerbContext c, String published, String checkout) async {
  final list = await Process.run(checkout, ['list']);
  final cases = (list.stdout as String).trim().split('\n');
  c.out.writeln(
    '${'instructions per line'.padRight(28)}'
    '${_baseline.padLeft(10)}${'checkout'.padLeft(10)}   ratio',
  );
  final slower = <String>[];
  for (final name in cases) {
    final [before, after] = await Future.wait([
      _perLine(published, name),
      _perLine(checkout, name),
    ]);
    final ratio = after / before;
    // A ratio that is not a number fails too.
    final over = !(ratio <= _limit);
    if (over) {
      slower.add(name);
    }
    c.out.writeln(
      '${name.padRight(28)}'
      '${before.toStringAsFixed(1).padLeft(10)}'
      '${after.toStringAsFixed(1).padLeft(10)}'
      '   ${ratio.toStringAsFixed(3)}${over ? '  FAIL' : ''}',
    );
  }
  if (slower.isNotEmpty) {
    c.out.writeln(
      'compare: above $_limit times $_baseline: ${slower.join(', ')}',
    );
    return ExitCode.taskFailed;
  }
  c.out.writeln('compare: no case is above $_limit times $_baseline');
  return ExitCode.success;
}

/// Instructions that [exe] spends on one line of the case [name].
Future<double> _perLine(String exe, String name) async {
  final [few, many] = await Future.wait([
    _count([exe, name, '$_few']),
    _count([exe, name, '$_many']),
  ]);
  return (many - few) / ((_many - _few) * 12000);
}

/// User-space instructions of one run of [command].
///
/// Throws a [ProcessException] when the run fails or `perf` counts nothing.
Future<int> _count(List<String> command) async {
  final result = await Process.run(
    'perf',
    ['stat', '-x,', '-e', 'instructions:u', '--', ...command],
    environment: {'LC_ALL': 'C'},
  );
  // A hybrid CPU reports one line for each kind of core.
  var total = 0;
  for (final line in (result.stderr as String).split('\n')) {
    final fields = line.split(',');
    if (fields.length > 2 && fields[2].contains('instructions')) {
      total += int.tryParse(fields[0]) ?? 0;
    }
  }
  if (result.exitCode != 0 || total == 0) {
    throw ProcessException(
      command.first,
      command.sublist(1),
      '${result.stderr}',
      result.exitCode,
    );
  }
  return total;
}
