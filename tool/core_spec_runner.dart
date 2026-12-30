// Runs the frozen Core source inventory through WASD on the Dart VM.
// Original source paths avoid the testsuite mirror's basename collisions.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'spec_testsuite_runner.dart' hide main;
import 'src/spec_execution.dart' show specArgument;

const _inventoryPath = 'tool/core_spec_inventory.json';
const _revision = '957c932e7158c5a6891be68ca424aaa0aa505f97';

/// Checks each original source path and Git blob before any Wasm execution.
Map<String, File> verifyCoreSpecInputs(Map<String, dynamic> inventory) {
  final entries = (inventory['files'] as List).cast<Map<String, dynamic>>();
  final inputs = <String, File>{};
  for (final entry in entries) {
    final path = entry['path'] as String;
    if (inputs.containsKey(path)) {
      throw FormatException('Duplicate official path: $path');
    }
    if ((!path.startsWith('test/core/') && !path.startsWith('test/custom/')) ||
        !path.endsWith('.wast') ||
        path.split('/').contains('..')) {
      throw FormatException('Invalid official path: $path');
    }
    inputs[path] = File(entry['source'] as String).absolute;
  }
  for (final entry in entries) {
    final path = entry['path'] as String;
    _verifyBlob(inputs[path]!, entry['blob'] as String);
  }
  return inputs;
}

File _verifyBlob(File file, String blob) {
  final bytes = file.readAsBytesSync();
  final prefix = utf8.encode('blob ${bytes.length}\u0000');
  final object = Uint8List(prefix.length + bytes.length)
    ..setAll(0, prefix)
    ..setAll(prefix.length, bytes);
  if (sha1.convert(object).toString() != blob) {
    throw StateError('Git blob mismatch: ${file.path}');
  }
  return file;
}

// The pinned submodule identifies the complete source tree for each proposal.
Future<Map<String, File>> _proposalInputs(String suite, String revision) async {
  final result = await Process.run('git', [
    '-C',
    testsuite,
    'ls-tree',
    revision,
    'proposals/$suite/',
  ]);
  if (result.exitCode != 0) throw StateError(result.stderr.toString());
  final files = <String, File>{};
  for (final line in const LineSplitter().convert(result.stdout as String)) {
    if (!line.endsWith('.wast')) continue;
    final [metadata, path] = line.split('\t');
    files[path] = _verifyBlob(
      File('$testsuite/$path'),
      metadata.split(' ').last,
    );
  }
  if (files.isEmpty) throw StateError('Missing proposal scripts for $suite.');
  return files;
}

Future<Map<String, Object?>> preparePinned(
  String suite,
  Directory root,
  List<String> args,
) async {
  final inventory =
      jsonDecode(File(_inventoryPath).readAsStringSync())
          as Map<String, dynamic>;
  if (inventory['revision'] != _revision ||
      (inventory['files'] as List).length != 261) {
    throw StateError('Expected 261 official WAST inputs at $_revision.');
  }
  final revision = await Process.run('git', [
    '-C',
    testsuite,
    'rev-parse',
    'HEAD',
  ]);
  if (revision.exitCode != 0 ||
      '${revision.stdout}'.trim() != inventory['testsuite_revision']) {
    throw StateError(
      'Expected testsuite revision ${inventory['testsuite_revision']}.',
    );
  }
  final inputs = suite == 'core'
      ? verifyCoreSpecInputs(inventory)
      : await _proposalInputs(suite, inventory['testsuite_revision'] as String);
  final requested = args
      .where((arg) => arg.startsWith('--file='))
      .map((arg) => arg.substring('--file='.length))
      .toSet();
  for (final path in requested) {
    if (!inputs.containsKey(path)) {
      throw ArgumentError('Unknown official source path: $path');
    }
  }
  final selected = (requested.isEmpty ? inputs.keys : requested).toList()
    ..sort();
  stdout.writeln(
    '$suite inventory verified: ${inputs.length} files, ${selected.length} selected.',
  );
  if (args.contains('--check-only')) return {};
  final manifest = await prepareScripts(
    suite: suite,
    scripts: [
      for (final path in selected)
        (path: path, source: inputs[path]!, group: suite),
    ],
    root: root,
    converter: WastConverter(args),
    source: testsuite,
    revision: inventory['testsuite_revision'] as String,
  );
  if (suite == 'core') {
    manifest['core_specification'] = {
      'repository': inventory['repository'],
      'revision': _revision,
      'inventory': _inventoryPath,
      'testsuite_revision': inventory['testsuite_revision'],
      'files_verified': inputs.length,
      'files_selected': selected.length,
      'scope': selected.length == inputs.length ? 'full' : 'subset',
      'requires_zero_skips': true,
    };
  }
  return manifest;
}

Future<void> main(List<String> args) async {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.writeln(
      'Usage: dart run tool/core_spec_runner.dart [--check-only] '
      '[--file=test/core/path.wast] [--output-json=path] [--output-md=path] '
      '[--json-from-wast=path | --wast2json=path]',
    );
    return;
  }
  final root = await Directory.systemTemp.createTemp('wasd-core-spec-');
  try {
    for (final arg in args) {
      if (arg != '--check-only' &&
          ![
            '--file=',
            '--output-json=',
            '--output-md=',
            '--json-from-wast=',
            '--wast2json=',
          ].any(arg.startsWith)) {
        throw ArgumentError('Unknown argument: $arg');
      }
    }
    final manifest = await preparePinned('core', root, args);
    if (args.contains('--check-only')) return;
    final report = play(manifest);
    await writeReport(
      report,
      specArgument(args, '--output-json') ??
          '.dart_tool/spec_runner/core_spec_latest.json',
      specArgument(args, '--output-md') ??
          '.dart_tool/spec_runner/core_spec_latest.md',
    );
    stdout.writeln('Frozen Core: ${report['status']} ${report['totals']}');
    if (report['status'] != 'passed') exitCode = 1;
  } catch (error) {
    stderr.writeln(error);
    exitCode = 2;
  } finally {
    await root.delete(recursive: true);
  }
}
