// Runs the same verified inputs through the Dart interpreter on each target.
import 'dart:convert';
import 'dart:io';

import 'core_spec_runner.dart' show preparePinned;
import 'spec_testsuite_runner.dart' show play, writeJson, writeReport;
import 'src/spec_execution.dart' show specArgument;

Future<int> _run(
  String binary,
  List<String> args, {
  bool reportFailure = false,
}) async {
  final run = await Process.run(binary, args);
  stdout.write(run.stdout);
  stderr.write(run.stderr);
  if (run.exitCode != 0 && !(reportFailure && run.exitCode == 1)) {
    throw ProcessException(binary, args, 'Failed to run $binary', run.exitCode);
  }
  return run.exitCode;
}

Future<void> main(List<String> args) async {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.writeln(
      'Usage: dart run tool/spec_runner.dart '
      '[--target=vm|js|wasm|all] [--suite=core|threads|custom-descriptors|custom-page-sizes|wide-arithmetic|all] '
      '[--output-dir=path] [--file=test/core/path.wast]',
    );
    return;
  }
  final work = await Directory.systemTemp.createTemp('wasd-matrix-');
  try {
    for (final arg in args) {
      if (![
        '--target=',
        '--suite=',
        '--output-dir=',
        '--file=',
      ].any(arg.startsWith)) {
        throw ArgumentError('Unknown argument: $arg');
      }
    }
    List<String> selection(String key, List<String> values) {
      final value = specArgument(args, key) ?? 'all';
      if (value == 'all') return values;
      if (!values.contains(value)) throw ArgumentError('Invalid $key=$value');
      return [value];
    }

    final targets = selection('--target', ['vm', 'js', 'wasm']);
    final suites = selection('--suite', [
      'core',
      'threads',
      'custom-descriptors',
      'custom-page-sizes',
      'wide-arithmetic',
    ]);
    if (suites.length > 1 && specArgument(args, '--file') != null) {
      throw ArgumentError('--file needs a single suite.');
    }
    final output = specArgument(args, '--output-dir') ?? 'build/conformance';
    final player = '${work.path}/player';
    for (final target in targets.where((t) => t != 'vm')) {
      await _run(Platform.resolvedExecutable, [
        'compile',
        target,
        'tool/spec_testsuite_player.dart',
        '-o',
        '$player.$target',
      ]);
    }
    for (final suite in suites) {
      final root = await Directory('${work.path}/$suite').create();
      final manifest = await preparePinned(suite, root, args);
      final manifestFile = '${root.path}/manifest.json';
      await writeJson(manifestFile, manifest);
      String? baseline;
      for (final target in targets) {
        final reportPath = '$output/$suite-$target';
        final Map<String, Object?> report;
        if (target == 'vm') {
          report = play(manifest);
        } else {
          final raw = '${root.path}/$target.json';
          final status = await _run('node', [
            if (target == 'js') ...[
              '--import',
              'data:text/javascript,globalThis.WebAssembly=undefined',
            ],
            'tool/run_spec_player.mjs',
            '$player.$target',
            manifestFile,
            raw,
          ], reportFailure: true);
          report =
              jsonDecode(await File(raw).readAsString())
                  as Map<String, Object?>;
          if (status != 0) exitCode = 1;
        }
        report['target'] = target;
        await writeReport(report, '$reportPath.json', '$reportPath.md');
        stdout.writeln(
          '$suite / $target: ${report['status']} ${report['totals']}',
        );
        if (report['status'] != 'passed') exitCode = 1;

        // Compare every script in source order, excluding runtime and error stacks.
        final summary = jsonEncode([
          for (final row in (report['files'] as List).cast<Map>())
            Map.of(row)
              ..remove('duration_ms')
              ..remove('first_failure_details'),
        ]);
        baseline ??= summary;
        if (baseline != summary) {
          stderr.writeln(
            '$suite results differ on ${targets.first} and $target. See $output.',
          );
          exitCode = 1;
        }
      }
    }
  } catch (error) {
    stderr.writeln(error);
    exitCode = 2;
  } finally {
    await work.delete(recursive: true);
  }
}
