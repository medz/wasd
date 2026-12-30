import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'src/wasi_contract.dart';

export 'src/wasi_contract.dart' show WasiTarget, expectedCases;

Map<String, dynamic> readContract(WasiTarget target, {File? file}) =>
    decodeContract(target, (file ?? File(target.path)).readAsBytesSync());

File _inputFile(Directory base, Object? path) {
  if (path is! String ||
      path.isEmpty ||
      path.startsWith('/') ||
      path.contains('\\') ||
      path.split('/').contains('..')) {
    throw StateError('Invalid relative WASI input path: $path.');
  }
  return File('${base.path}/$path');
}

Set<String> _verifyInputs(
  Directory directory,
  Object? inputs, {
  Map<String, int>? totals,
}) {
  if (inputs is! List || inputs.isEmpty) {
    throw StateError('Missing WASI input hashes.');
  }
  final counts = totals ?? <String, int>{};
  counts.addAll({
    'files_total': inputs.length,
    'files_verified': 0,
    'files_failed': 0,
  });
  final paths = <String>{};
  final failures = <String>[];
  for (final input in inputs) {
    try {
      if (input is! Map) throw StateError('Invalid WASI input record.');
      final path = input['path'];
      final file = _inputFile(directory, path);
      if (!paths.add(path as String)) {
        throw StateError('Duplicate WASI input path: $path.');
      }
      final bytes = file.readAsBytesSync();
      if (sha256.convert(bytes).toString() != input['sha256']) {
        throw StateError('SHA-256 mismatch: ${file.path}.');
      }
      final prefix = utf8.encode('blob ${bytes.length}\u0000');
      final object = Uint8List(prefix.length + bytes.length)
        ..setAll(0, prefix)
        ..setAll(prefix.length, bytes);
      if (sha1.convert(object).toString() != input['git_blob']) {
        throw StateError('Git blob mismatch: ${file.path}.');
      }
      counts['files_verified'] = counts['files_verified']! + 1;
    } catch (error) {
      counts['files_failed'] = counts['files_failed']! + 1;
      failures.add(error.toString());
    }
  }
  if (failures.isNotEmpty) throw StateError(failures.join('\n'));
  return paths;
}

/// Verifies every fixture, configuration and root file against the lock.
/// Added or removed inputs in the selected suites fail instead of shrinking
/// the official gate silently.
int verifyFixtures(
  Map<String, dynamic> contract,
  Directory directory, {
  Map<String, int>? totals,
}) {
  expectedCases(contract);
  final inventory = contract['testsuite'] as Map;
  final paths = _verifyInputs(directory, inventory['inputs'], totals: totals);
  final actual = <String>{};
  final expectedWasm = <String>{};
  for (final suite in inventory['suites'] as List) {
    final suitePath = suite['path'] as String;
    _inputFile(directory, suitePath);
    final root = Directory('${directory.path}/$suitePath');
    for (final entity in root.listSync(recursive: true, followLinks: false)) {
      if (entity is Directory) continue;
      if (entity is! File) {
        throw StateError('Unexpected fixture link: ${entity.path}.');
      }
      actual.add(
        entity.path.substring(directory.path.length + 1).replaceAll('\\', '/'),
      );
    }
    for (final name in suite['cases'] as List) {
      expectedWasm.add('$suitePath/$name.wasm');
    }
  }
  if (actual.length != paths.length || !actual.containsAll(paths)) {
    final extra = actual.difference(paths).length;
    if (totals != null && extra > 0) {
      totals['files_total'] = totals['files_total']! + extra;
      totals['files_failed'] = totals['files_failed']! + extra;
    }
    throw StateError('WASI fixture files differ from the frozen inventory.');
  }
  final wasm = paths.where((path) => path.endsWith('.wasm')).toSet();
  if (wasm.length != expectedWasm.length || !wasm.containsAll(expectedWasm)) {
    throw StateError('WASI guest cases differ from the frozen inventory.');
  }
  return paths.length;
}

int verifyRunner(List<dynamic> inputs, Directory directory) =>
    _verifyInputs(directory, inputs).length;

Map<String, dynamic> readOfficialResults(File file) {
  final raw = jsonDecode(file.readAsStringSync());
  if (raw is! Map<String, dynamic> || raw['results'] is! List) {
    throw const FormatException('Expected an official WASI results array.');
  }
  return raw;
}

/// Accepts only the complete official case inventory, executed with WASD.
/// Expected failures are checked independently because the upstream summary's
/// passed count includes xfail outcomes.
Map<String, Object?> validateResults(
  Map<String, dynamic> raw,
  Map<String, dynamic> contract, {
  int runnerExitCode = 0,
}) {
  final expected = expectedCases(contract);
  final failures = <String>[];
  final seenSuites = <String>{};
  final totals = <String, int>{
    'expected': expected.values.fold(0, (n, cases) => n + cases.length),
    'total': 0,
    'executed': 0,
    'passed': 0,
    'failed': 0,
    'skipped': 0,
    'xfailed': 0,
    'xpassed': 0,
  };
  if (runnerExitCode != 0) {
    failures.add('Official runner exited $runnerExitCode.');
  }
  final results = raw['results'];
  if (results is! List || results.isEmpty) {
    failures.add('Missing or empty official WASI results.');
  } else {
    for (final suite in results) {
      if (suite is! Map) {
        failures.add('Official suite result must be an object.');
        continue;
      }
      final name = suite['name'];
      final validSuite =
          name is String && expected.containsKey(name) && seenSuites.add(name);
      if (!validSuite) {
        failures.add('Unexpected or duplicate official suite: $name.');
      }
      if (suite['runtime'] is! Map || suite['runtime']['name'] != 'wasd') {
        failures.add('Suite $name was not executed by WASD.');
      }
      final cases = suite['tests'];
      if (cases is! List || cases.isEmpty) {
        failures.add('Missing or empty official cases: $name.');
        continue;
      }
      final seen = <String>{};
      for (final test in cases) {
        totals['total'] = totals['total']! + 1;
        if (test is! Map) {
          failures.add('Invalid case result in $name.');
          totals['failed'] = totals['failed']! + 1;
          continue;
        }
        final caseName = test['name'];
        final validCase =
            validSuite &&
            caseName is String &&
            expected[name]!.contains(caseName) &&
            seen.add(caseName);
        if (!validCase) {
          failures.add('Unexpected or duplicate case: $name / $caseName.');
        }
        if (test['executed'] == true) {
          totals['executed'] = totals['executed']! + 1;
        } else {
          failures.add('Case was not executed: $name / $caseName.');
        }
        final outcome = test['outcome'];
        final cleanPass =
            validCase &&
            test['executed'] == true &&
            outcome == 'pass' &&
            test['failures'] is List &&
            (test['failures'] as List).isEmpty;
        final counter = cleanPass
            ? 'passed'
            : switch (outcome) {
                'skip' => 'skipped',
                'xfail' => 'xfailed',
                'xpass' => 'xpassed',
                _ => 'failed',
              };
        totals[counter] = totals[counter]! + 1;
        if (!cleanPass) {
          failures.add('Case did not pass cleanly: $name / $caseName.');
        }
      }
      if (validSuite &&
          (seen.length != expected[name]!.length ||
              !seen.containsAll(expected[name]!))) {
        failures.add('Official cases are missing from $name.');
      }
      if (suite['passed'] != cases.length ||
          [
            'failed',
            'skipped',
            'xfailed',
            'xpassed',
          ].any((key) => suite[key] != 0)) {
        failures.add(
          'Official suite summary does not show complete passes: $name.',
        );
      }
    }
  }
  if (seenSuites.length != expected.length ||
      totals['total'] != totals['expected'] ||
      totals['passed'] != totals['expected'] ||
      totals['executed'] != totals['expected']) {
    failures.add('The complete frozen WASI inventory was not accepted.');
  }
  return {
    'status': failures.isEmpty ? 'passed' : 'failed',
    'totals': totals,
    'failures': failures,
  };
}

/// Records the requested runner profile without treating a bad opt-in as JIT.
Map<String, Object?> runnerMetadata(WasiTarget target, {String? nativeRunner}) {
  final entrypoint = File(target.entrypoint).absolute;
  final metadata = <String, Object?>{
    'profile': nativeRunner == null ? 'jit' : 'native-aot',
    'entrypoint': entrypoint.path,
    'entrypoint_sha256': sha256
        .convert(entrypoint.readAsBytesSync())
        .toString(),
  };
  if (nativeRunner != null) {
    final executable = File(nativeRunner).absolute;
    if (!executable.existsSync() || (executable.statSync().mode & 0x49) == 0) {
      throw StateError(
        '${target.runnerVariable} must name an executable file.',
      );
    }
    metadata['executable'] = executable.path;
    metadata['executable_sha256'] = sha256
        .convert(executable.readAsBytesSync())
        .toString();
  }
  return metadata;
}

/// Runs the upstream Python harness in its own process group. Even a
/// successful runner can leave children holding a pipe open.
Future<int> runOfficialRunner({
  required String python,
  required Directory runnerDir,
  required List<String> suiteDirs,
  required File rawJson,
  required Duration timeout,
}) async {
  if (await rawJson.exists()) await rawJson.delete();
  if (!runnerDir.existsSync()) {
    throw StateError('Official wasi-testsuite runner not found: $runnerDir');
  }
  final runnerArgs = [
    '--test-suite',
    ...suiteDirs,
    '--runtime-adapter',
    File('tool/wasi_testsuite_wasd_adapter.py').absolute.path,
    '--json-output-location',
    rawJson.absolute.path,
    '--disable-colors',
  ];
  final process = await Process.start(
    python,
    Platform.isWindows
        ? <String>['-m', 'wasi_test_runner', ...runnerArgs]
        : <String>['-c', _posixRunnerBootstrap, ...runnerArgs],
    environment: {
      'PYTHONPATH': runnerDir.absolute.path,
      'DART': jsonEncode(Platform.resolvedExecutable),
    },
  );
  final outputStream = _ProcessOutputCollector(process.stdout);
  final errorStream = _ProcessOutputCollector(process.stderr);
  late final int exitCode;
  try {
    exitCode = await process.exitCode.timeout(timeout);
  } on TimeoutException {
    try {
      await _terminateRunnerTree(process);
      await _writeRunnerOutput(outputStream, errorStream);
    } on Object catch (cleanupError) {
      await Future.wait(<Future<void>>[
        outputStream.cancel(),
        errorStream.cancel(),
      ]);
      throw TimeoutException(
        'Official wasi-testsuite runner timed out after '
        '${timeout.inSeconds} seconds; cleanup failed: '
        '$cleanupError',
        timeout,
      );
    }
    throw TimeoutException(
      'Official wasi-testsuite runner timed out after '
      '${timeout.inSeconds} seconds.',
      timeout,
    );
  }
  try {
    try {
      await _writeRunnerOutput(outputStream, errorStream);
    } on TimeoutException {
      if (!await _signalRunnerTree(process, ProcessSignal.sigkill)) {
        throw StateError(
          'Official runner exited with open output pipes and its process tree could not be killed.',
        );
      }
      await _writeRunnerOutput(outputStream, errorStream);
    }
    return exitCode;
  } on Object {
    await Future.wait([outputStream.cancel(), errorStream.cancel()]);
    rethrow;
  }
}

Future<void> _terminateRunnerTree(Process process) async {
  final termSent = await _signalRunnerTree(process, ProcessSignal.sigterm);
  if (!termSent && !process.kill()) {
    try {
      await process.exitCode.timeout(Duration.zero);
    } on TimeoutException {
      throw StateError('Unable to terminate official runner process tree.');
    }
  }
  var exited = false;
  try {
    await process.exitCode.timeout(_runnerTerminationGrace);
    exited = true;
  } on TimeoutException {
    // Escalate below.
  }
  // A reaped group leader does not imply its descendants exited. POSIX keeps
  // the process-group id allocated while any member survives, so the group
  // escalation remains necessary for children that ignored SIGTERM.
  final killSent = await _signalRunnerTree(process, ProcessSignal.sigkill);
  if (!exited && !killSent && !process.kill(ProcessSignal.sigkill)) {
    throw StateError('Unable to kill official runner process tree.');
  }
  if (!exited) {
    await process.exitCode.timeout(_runnerTerminationGrace);
  }
}

Future<bool> _signalRunnerTree(Process process, ProcessSignal signal) async {
  if (!Platform.isWindows) {
    return Process.killPid(-process.pid, signal);
  }
  // `taskkill /T` can walk a live runner tree. If the runner already exited,
  // the caller bounds pipe draining and reports cleanup failure instead.
  try {
    final result = await Process.run('taskkill', <String>[
      '/PID',
      '${process.pid}',
      '/T',
      if (signal == ProcessSignal.sigkill) '/F',
    ]);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

Future<void> _writeRunnerOutput(
  _ProcessOutputCollector output,
  _ProcessOutputCollector error,
) async {
  final values = await Future.wait([
    output.done,
    error.done,
  ]).timeout(_runnerOutputDrainTimeout);
  stdout.write(values[0]);
  stderr.write(values[1]);
}

final class _ProcessOutputCollector {
  _ProcessOutputCollector(Stream<List<int>> stream) {
    _subscription = stream.listen(
      _bytes.add,
      onError: _completeError,
      onDone: _complete,
      cancelOnError: true,
    );
  }

  final _bytes = BytesBuilder(copy: false);
  final _completer = Completer<String>();
  late final StreamSubscription<List<int>> _subscription;

  Future<String> get done => _completer.future;

  Future<void> cancel() async {
    await _subscription.cancel();
    _complete();
  }

  void _complete() {
    if (!_completer.isCompleted) {
      _completer.complete(
        utf8.decode(_bytes.takeBytes(), allowMalformed: true),
      );
    }
  }

  void _completeError(Object error, StackTrace stackTrace) {
    if (!_completer.isCompleted) {
      _completer.completeError(error, stackTrace);
    }
  }
}

const Duration _runnerTerminationGrace = Duration(seconds: 2);
const Duration _runnerOutputDrainTimeout = Duration(seconds: 2);

const String _posixRunnerBootstrap = r'''
import os
import runpy
import sys

os.setsid()
sys.argv = ["wasi_test_runner", *sys.argv[1:]]
runpy.run_module("wasi_test_runner", run_name="__main__")
''';

const _usage = '''
Usage: dart run tool/wasi_testsuite_gate.dart <preview1|preview3> [options]
  --testsuite-dir DIR   Checkout of the pinned guest fixtures.
  --runner-dir DIR      Directory containing the pinned Python runner.
  --python PATH         Python executable with runner dependencies.
  --json PATH           Write the acceptance report and raw upstream results.
  --markdown PATH       Also write a Markdown summary.
  --runner-timeout-seconds N
                        Stop the process group after N seconds.

The pinned suite includes no wasm32-wasip2 guests. Run these project tests
for the WASI 0.2.12 command and proxy worlds.
  dart test test/wasi_preview2_conformance_test.dart test/wasi_preview2_http_proxy_conformance_test.dart
''';

Future<void> main(List<String> args) async {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.writeln(_usage);
    return;
  }
  if (args.isEmpty || !WasiTarget.values.any((v) => v.name == args.first)) {
    stderr.writeln(_usage);
    exitCode = 2;
    return;
  }
  final target = WasiTarget.values.byName(args.first);
  final options = <String, String>{
    '--testsuite-dir': 'third_party/wasi-testsuite-fixtures',
    '--runner-dir': 'third_party/wasi-testsuite-source/test-runner',
    '--python': Platform.environment['PYTHON'] ?? 'python3',
    '--json': 'build/wasi-${target.name}.json',
    '--markdown': '',
    '--runner-timeout-seconds': '600',
  };
  for (var i = 1; i < args.length; i++) {
    final equal = args[i].indexOf('=');
    final key = equal < 0 ? args[i] : args[i].substring(0, equal);
    if (!options.containsKey(key) || (equal < 0 && i + 1 == args.length)) {
      stderr.writeln('Unknown or incomplete WASI gate option: ${args[i]}');
      exitCode = 2;
      return;
    }
    options[key] = equal < 0 ? args[++i] : args[i].substring(equal + 1);
  }
  final seconds = int.tryParse(options['--runner-timeout-seconds']!);
  if (seconds == null || seconds <= 0) {
    stderr.writeln('--runner-timeout-seconds must be positive.');
    exitCode = 2;
    return;
  }
  final output = File(options['--json']!);
  await output.parent.create(recursive: true);
  final rawPath = File('${output.path}.raw-official.json');
  if (await rawPath.exists()) await rawPath.delete();
  final native = Platform.environment[target.runnerVariable];
  final report = <String, dynamic>{
    'suite': 'official-wasi-testsuite-${target.name}',
    'engine': 'wasd',
    'runtime': 'dart-vm',
    'execution_profile': native == null ? 'jit' : 'native-aot',
    'status': 'failed',
    'input_verification': <String, int>{
      'files_total': target.files,
      'files_verified': 0,
      'files_failed': target.files,
    },
    'platform': Platform.operatingSystem,
    'started_at': DateTime.now().toUtc().toIso8601String(),
  };
  try {
    final identity = runnerMetadata(target, nativeRunner: native);
    report['runner'] = identity;
    final contract = readContract(target);
    final suite = contract['testsuite'];
    report['contract_sha256'] = target.digest;
    report['abi'] = contract['abi'] ?? contract['wasi'];
    report['testsuite'] = {
      for (final key in [
        'repository',
        'source_commit',
        'fixture_commit',
        'target',
        'fixture_count',
      ])
        key: suite[key],
    };
    if (contract.containsKey('coverage_limits')) {
      report['coverage_limits'] = contract['coverage_limits'];
    }
    final fixtures = Directory(options['--testsuite-dir']!).absolute;
    final runner = Directory(options['--runner-dir']!).absolute;
    report['verified_fixture_files'] = verifyFixtures(
      contract,
      fixtures,
      totals: report['input_verification'] as Map<String, int>,
    );
    final runnerContract = decodeLock(
      File(runnerLock).readAsBytesSync(),
      runnerDigest,
    );
    if (suite['source_commit'] != runnerContract['source_commit']) {
      throw StateError(
        'Runner and fixture contracts disagree about the source revision.',
      );
    }
    report['verified_runner_files'] = verifyRunner(
      runnerContract['inputs'] as List,
      runner,
    );
    report['dart_version'] = Platform.version;
    try {
      final head = await Process.run('git', ['rev-parse', 'HEAD']);
      if (head.exitCode == 0) {
        report['wasd_commit'] = head.stdout.toString().trim();
      }
    } on ProcessException {
      // The content locks also support an archive without Git.
    }
    final code = await runOfficialRunner(
      python: options['--python']!,
      runnerDir: runner,
      suiteDirs: [
        for (final item in suite['suites'] as List)
          '${fixtures.path}/${item['path']}',
      ],
      rawJson: rawPath,
      timeout: Duration(seconds: seconds),
    );
    report['runner_exit_code'] = code;
    if (native != null &&
        sha256.convert(File(native).readAsBytesSync()).toString() !=
            identity['executable_sha256']) {
      throw StateError('Runner executable changed during the gate.');
    }
    report.addAll(
      validateResults(
        readOfficialResults(rawPath),
        contract,
        runnerExitCode: code,
      ),
    );
  } catch (error) {
    report['error'] = error.toString();
  }
  report['finished_at'] = DateTime.now().toUtc().toIso8601String();
  await output.writeAsString(
    '${const JsonEncoder.withIndent('  ').convert(report)}\n',
  );
  final markdown = options['--markdown']!;
  if (markdown.isNotEmpty) {
    final file = File(markdown);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      [
        '# Official WASI Preview${target.number} results',
        '',
        'Status: ${report['status']}',
        '',
        'Fixtures: ${report['testsuite']?['fixture_commit']}',
        '',
        'Runtime: ${report['execution_profile']} on ${report['platform']}',
        '',
        if (report['totals'] != null)
          for (final item in (report['totals'] as Map).entries)
            '- ${item.key}: ${item.value}',
        if (report['error'] != null) report['error'],
        ...?report['failures'] as List?,
        '',
      ].join('\n'),
    );
  }
  stdout.writeln(
    'Official WASI Preview${target.number} gate: ${report['status']}',
  );
  if (report['status'] != 'passed') {
    stderr.writeln(report['error'] ?? report['failures']);
    exitCode = 1;
  }
}
