// Converts WAST once. Every backend executes the same prepared inputs.
import 'dart:convert';
import 'dart:io';

import 'src/spec_execution.dart';

const wasmTools = '.toolchains/bin/wasm-tools';
const testsuite = 'third_party/wasm-spec-tests';

typedef Script = ({String path, File source, String group});

String _group(String relative) {
  final parts = relative.replaceAll('\\', '/').split('/');
  return switch (parts) {
    ['proposals', final group, ...] => group,
    ['legacy', ...] => 'legacy',
    _ => 'core',
  };
}

List<Script> _select(List<String> args, Directory dir, String suite) {
  final sources = args
      .where((a) => a.startsWith('--file='))
      .map((a) => a.substring(7))
      .toList();
  if (sources.isEmpty) {
    for (final file in dir.listSync(recursive: true, followLinks: false)) {
      if (file is! File || !file.path.endsWith('.wast')) continue;
      final path = file.path
          .substring(dir.path.length + 1)
          .replaceAll('\\', '/');
      final group = _group(path);
      if (suite == 'all' ||
          (suite == 'core' && group == 'core') ||
          (suite == 'proposal' && group != 'core' && group != 'legacy')) {
        sources.add(path);
      }
    }
  }
  sources.sort();
  return [
    for (final path in sources)
      (path: path, group: _group(path), source: File('${dir.path}/$path')),
  ];
}

final class WastConverter {
  WastConverter(List<String> args)
    : wabt = specArgument(args, '--wast2json') != null,
      binary =
          specArgument(args, '--wast2json') ??
          specArgument(args, '--json-from-wast') ??
          wasmTools {
    if (wabt && specArgument(args, '--json-from-wast') != null) {
      throw ArgumentError('Choose one WAST converter.');
    }
  }

  final bool wabt;
  final String binary;
  String get name => wabt ? 'wabt wast2json' : 'wasm-tools json-from-wast';

  Future<Map<String, Object?>> convert(Script input, Directory dir) async {
    final file = File('${dir.path}/script.json');
    final result = await Process.run(binary, [
      if (wabt) '--enable-all' else 'json-from-wast',
      input.source.path,
      '-o',
      file.path,
      if (!wabt) ...['--wasm-dir', dir.path],
    ]);
    final entry = <String, Object?>{
      'path': input.path,
      'group': input.group,
      'script_json_path': file.path,
      'wasm_dir': dir.path,
    };
    if (result.exitCode != 0) {
      if (result.exitCode < 0) {
        throw ProcessException(
          binary,
          [],
          'WAST converter interrupted',
          result.exitCode,
        );
      }
      entry['conversion_error'] = '${result.stderr}\n${result.stdout}'.trim();
      return entry;
    }
    final script = jsonDecode(await file.readAsString()) as Map;
    final commands = script['commands'] as List;
    var changed = false;
    for (final command in commands.whereType<Map>()) {
      if ((command['type'] != 'assert_malformed' &&
              command['type'] != 'assert_malformed_custom') ||
          command['module_type'] != 'text') {
        continue;
      }
      final text = File('${dir.path}/${command['filename']}');
      if (!text.existsSync()) {
        throw StateError('Missing text input: ${text.path}');
      }
      // The pinned threads grammar requires u32 memory limits. wasm-tools
      // accepts wider literals for memory64, so use WABT's text parser for
      // this suite. --no-check keeps binary validation in WASD.
      final useWabt = wabt || input.group == 'threads';
      final parser = useWabt ? '${File(binary).parent.path}/wat2wasm' : binary;
      final arguments = [
        if (useWabt) ...['--enable-all', '--no-check'] else 'parse',
        text.path,
        '-o',
        '${dir.path}/probe.wasm',
      ];
      final parse = await Process.run(
        parser,
        arguments,
        stdoutEncoding: latin1,
        stderrEncoding: latin1,
      );
      final diagnostic = parse.stderr as String;
      final rejection =
          parse.exitCode == 1 &&
          (useWabt
              ? diagnostic.contains(RegExp(r':\d+:\d+: error:'))
              : diagnostic.contains('--> ') ||
                    diagnostic.contains('(at offset 0x') ||
                    diagnostic.startsWith('error: failed to parse '));
      if (parse.exitCode != 0 && !rejection) {
        throw ProcessException(parser, arguments, diagnostic, parse.exitCode);
      }
      command['wasd_text_malformed_validated'] = rejection;
      changed = true;
    }
    if (changed) await file.writeAsString(jsonEncode(script));
    return entry;
  }
}

Future<Map<String, Object?>> prepareScripts({
  required String suite,
  required List<Script> scripts,
  required Directory root,
  required WastConverter converter,
  required String source,
  String? revision,
}) async {
  if (scripts.isEmpty) throw ArgumentError('No WAST files selected.');
  final entries = <Map<String, Object?>>[];
  for (final input in scripts) {
    if (!await input.source.exists()) {
      throw ArgumentError('Missing WAST source: ${input.source.path}');
    }
    final dir = Directory('${root.absolute.path}/${entries.length}');
    await dir.create();
    entries.add(await converter.convert(input, dir));
  }
  return {
    'suite': suite,
    'testsuite_dir': source,
    'testsuite_revision': revision,
    'wast_converter': converter.name,
    'wast_converter_binary': converter.binary,
    'entries': entries,
  };
}

Map<String, Object?> play(Map<String, Object?> manifest) => executeSpecManifest(
  manifest,
  readText: (path) => File(path).readAsStringSync(),
  readBytes: (path) => File(path).readAsBytesSync(),
);

Future<void> writeJson(String path, Map payload) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsString(
    '${const JsonEncoder.withIndent('  ').convert(payload)}\n',
  );
}

Future<void> writeReport(
  Map<String, Object?> report,
  String jsonPath,
  String markdownPath,
) async {
  await writeJson(jsonPath, report);
  final totals = report['totals'] as Map;
  final text = StringBuffer('# ${report['suite']} conformance\n\n')
    ..writeln('- Status: ${report['status']}')
    ..writeln('- Revision: ${report['testsuite_revision'] ?? 'local'}')
    ..writeln('- Passed files: ${totals['files_passed']}')
    ..writeln('- Failed files: ${totals['files_failed']}')
    ..writeln('- Passed commands: ${totals['commands_passed']}')
    ..writeln('- Failed commands: ${totals['commands_failed']}')
    ..writeln('- Skipped commands: ${totals['commands_skipped']}')
    ..writeln('- Commands not run: ${totals['commands_not_run']}')
    ..writeln(
      '- External text assertions: ${totals['external_text_assertions']}',
    )
    ..writeln()
    ..writeln(
      '| Script | Passed | Failed | Skipped | Not run | First failure |',
    )
    ..writeln('| --- | ---: | ---: | ---: | ---: | --- |');
  for (final row in report['files'] as List) {
    text.writeln(
      '| `${row['path']}` | ${row['commands_passed']} | ${row['commands_failed']} | ${row['commands_skipped']} | ${row['commands_not_run']} | ${row['first_failure_reason'] ?? ''} |',
    );
  }
  final file = File(markdownPath);
  await file.parent.create(recursive: true);
  await file.writeAsString('$text');
}

Future<void> main(List<String> args) async {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.writeln(
      'Usage: dart run tool/spec_testsuite_runner.dart '
      '[--suite=core|proposal|all] [--testsuite-dir=path] [--file=relative.wast] '
      '[--json-from-wast=path | --wast2json=path] '
      '[--prepare-manifest=path [--prepare-root=dir] | --player-manifest=path] '
      '[--output-json=path] [--output-md=path]',
    );
    return;
  }
  try {
    final prepare = specArgument(args, '--prepare-manifest');
    final replay = specArgument(args, '--player-manifest');
    final json = specArgument(args, '--output-json');
    if (replay != null) {
      if (prepare != null) {
        throw ArgumentError('Choose preparation or playback.');
      }
      final report = play(
        jsonDecode(await File(replay).readAsString()) as Map<String, Object?>,
      );
      if (json == null) {
        stdout.writeln(jsonEncode(report));
      } else {
        await writeJson(json, report);
      }
      if (report['status'] != 'passed') exitCode = 1;
      return;
    }
    final suite = specArgument(args, '--suite') ?? 'core';
    if (!const {'core', 'proposal', 'all'}.contains(suite)) {
      throw ArgumentError('Unknown suite: $suite');
    }
    final source = Directory(
      specArgument(args, '--testsuite-dir') ?? testsuite,
    );
    final inputs = _select(args, source, suite);
    if (inputs.isEmpty) throw ArgumentError('No WAST files selected.');
    final parent = prepare == null
        ? Directory.systemTemp
        : Directory(
            specArgument(args, '--prepare-root') ?? File(prepare).parent.path,
          );
    await parent.create(recursive: true);
    final root = await parent.createTemp('wasd-wast-');
    var retain = false;
    try {
      final manifest = await prepareScripts(
        suite: suite,
        scripts: inputs,
        root: root,
        converter: WastConverter(args),
        source: source.path,
      );
      if (prepare != null) {
        for (final entry in manifest['entries'] as List) {
          if (entry['conversion_error'] != null) {
            stderr.writeln('${entry['path']}: ${entry['conversion_error']}');
            exitCode = 1;
            return;
          }
        }
        await writeJson(prepare, manifest);
        retain = true;
        return;
      }
      final report = play(manifest);
      await writeReport(
        report,
        json ?? '.dart_tool/spec_runner/$suite.json',
        specArgument(args, '--output-md') ?? '.dart_tool/spec_runner/$suite.md',
      );
      stdout.writeln('$suite: ${report['status']} ${report['totals']}');
      if (report['status'] != 'passed') exitCode = 1;
    } finally {
      if (!retain) await root.delete(recursive: true);
    }
  } catch (error) {
    stderr.writeln(error);
    exitCode = 2;
  }
}
