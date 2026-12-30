import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../tool/core_spec_runner.dart' as core_spec;
import 'support/wasm_fixtures.dart';

void main() {
  test(
    'manifest playback checks every script and preserves f64 bits',
    () async {
      final root = await Directory.systemTemp.createTemp('wasd_player_');
      addTearDown(() => root.delete(recursive: true));
      final manifest = File('${root.path}/manifest.json');
      final output = File('${root.path}/report.json');
      // (func (export "id") (param f64) (result f64) local.get 0)
      await File('${root.path}/id.wasm').writeAsBytes(
        base64Decode('AGFzbQEAAAABBgFgAXwBfAMCAQAHBgECaWQAAAoGAQQAIAAL'),
      );
      const value = {'type': 'f64', 'value': '4607182418800017409'};
      final entries = <Map<String, Object>>[];
      for (final name in [
        'exact',
        'empty',
        'skipped',
        'missing',
        'invalid-definition',
        'wrong-action',
        'wrong-stage',
      ]) {
        final script = File('${root.path}/$name.json');
        await script.writeAsString(
          jsonEncode({
            'commands': switch (name) {
              'exact' => [
                {'type': 'module', 'filename': 'id.wasm'},
                {
                  'type': 'assert_return',
                  'action': {
                    'type': 'invoke',
                    'field': 'id',
                    'args': [value],
                  },
                  'expected': [value],
                },
              ],
              'skipped' => [
                {'type': 'unknown_command'},
              ],
              'missing' => [
                {'type': 'assert_invalid', 'filename': 'missing.wasm'},
              ],
              'invalid-definition' => [
                {'type': 'module_definition', 'filename': 'invalid-type.wasm'},
                {'type': 'module_instance'},
              ],
              'wrong-action' => [
                {'type': 'module', 'filename': 'id.wasm'},
                {
                  'type': 'assert_trap',
                  'action': {'type': 'invoke', 'field': 'absent'},
                },
              ],
              'wrong-stage' => [
                {'type': 'assert_unlinkable', 'filename': 'invalid.wasm'},
              ],
              _ => [],
            },
          }),
        );
        entries.add({
          'path': name,
          'script_json_path': script.path,
          'group': 'core',
          'wasm_dir': root.path,
        });
      }
      // Well-formed binary with ref.null as the data offset.
      await File(
        '${root.path}/invalid-type.wasm',
      ).writeAsBytes(base64Decode('AGFzbQEAAAAFAwEAAQsHAQDQcAsBYQ=='));
      await File('${root.path}/invalid.wasm').writeAsBytes([0]);
      await manifest.writeAsString(jsonEncode({'entries': entries}));
      final run = await Process.run(Platform.resolvedExecutable, [
        'tool/spec_testsuite_runner.dart',
        '--player-manifest=${manifest.path}',
        '--output-json=${output.path}',
      ]);
      expect(run.exitCode, 1, reason: '${run.stdout}\n${run.stderr}');
      final report = jsonDecode(await output.readAsString()) as Map;
      expect(report['totals']['commands_passed'], 3);
      expect(report['totals']['files_failed'], 6);
      expect(report['totals']['commands_not_run'], 1);
      expect(report['totals']['commands_skipped'], 1);
      expect(report['reason_counts'], {
        'no-wast-commands': 1,
        'commands-skipped': 1,
        'module-file-missing': 1,
        'unexpected-action-error': 1,
        'unexpected-module-error': 1,
        'invalid-module-definition': 1,
      });
    },
  );

  for (final mixed in [false, true]) {
    test('frozen Core runner rejects empty conversions mixed=$mixed', () async {
      final temp = await Directory.systemTemp.createTemp('wasd_core_empty_');
      addTearDown(() => temp.delete(recursive: true));
      final module = File('${temp.path}/empty.wasm');
      await module.writeAsBytes([0, 97, 115, 109, 1, 0, 0, 0]);
      final converter = File('${temp.path}/converter.sh');
      await converter.writeAsString('''
#!/bin/sh
if [ "\$1" = "--version" ]; then
  echo "inventory test converter"
  exit 0
fi
input=""
output=""
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    *.wast) input="\$1" ;;
    -o) shift; output="\$1" ;;
  esac
  shift
done
case "\$input" in
  ${mixed ? '*' : 'never-match-'}third_party/wasm-spec-tests/memory_grow.wast)
    cp '${module.path}' "\$output.module.wasm"
    printf '{"commands":[{"type":"module","filename":"%s"}]}' "\${output##*/}.module.wasm" > "\$output" ;;
  *) printf '{"commands":[]}' > "\$output" ;;
esac
''');
      await Process.run('chmod', ['+x', converter.path]);
      final jsonPath = '${temp.path}/result.json';
      final markdownPath = '${temp.path}/result.md';
      final result = await Process.run(Platform.resolvedExecutable, [
        'tool/core_spec_runner.dart',
        '--file=test/core/memory_grow.wast',
        '--file=test/core/multi-memory/memory_grow.wast',
        '--wast2json=${converter.path}',
        '--output-json=$jsonPath',
        '--output-md=$markdownPath',
      ]);
      expect(result.exitCode, 1, reason: '${result.stdout}\n${result.stderr}');
      final payload = jsonDecode(await File(jsonPath).readAsString()) as Map;
      final totals = payload['totals'] as Map;
      expect(payload['status'], 'failed');
      expect(totals['commands_seen'], mixed ? 1 : 0);
      expect(totals['files_passed'], mixed ? 1 : 0);
      expect(totals['files_failed'], mixed ? 1 : 2);
      final empty = (payload['files'] as List).where(
        (file) => file['commands_seen'] == 0,
      );
      expect(empty.every((file) => file['passed'] == false), isTrue);
      final groups = payload['group_stats'] as Map;
      expect((groups['core'] as Map)['failed'], mixed ? 1 : 2);
      final markdown = await File(markdownPath).readAsString();
      expect(markdown, contains('- Failed files: ${mixed ? 1 : 2}'));
    });
  }

  test('frozen Core inventory retains all 261 official source paths', () {
    final inventory =
        jsonDecode(File('tool/core_spec_inventory.json').readAsStringSync())
            as Map<String, dynamic>;
    expect(inventory['revision'], '957c932e7158c5a6891be68ca424aaa0aa505f97');
    expect(
      inventory['testsuite_revision'],
      '193e551ff22663995b1ac95dc62344133669e14b',
    );
    final inputs = core_spec.verifyCoreSpecInputs(inventory);
    expect(inputs, hasLength(261));
    expect(
      inputs.keys.where((path) => path.startsWith('test/core/')),
      hasLength(258),
    );
    expect(
      inputs.keys.where((path) => path.startsWith('test/custom/')),
      hasLength(3),
    );
    expect(
      inputs['test/core/memory_grow.wast']!.path,
      isNot(inputs['test/core/multi-memory/memory_grow.wast']!.path),
    );
    expect(
      inputs.values.where((file) => file.path.contains('/fixtures/')),
      hasLength(9),
    );
    expect(
      inputs['test/core/gc/type-subtyping.wast']!.readAsStringSync(),
      contains('(type \$child (sub \$parent1 \$parent2 (struct))))'),
      reason: 'The official invalid assertion must remain unchanged.',
    );
  });

  test('frozen Core inventory rejects duplicate source paths', () {
    final inventory = <String, dynamic>{
      'files': [
        {'path': 'test/core/memory_grow.wast', 'source': 'unused', 'blob': ''},
        {'path': 'test/core/memory_grow.wast', 'source': 'unused', 'blob': ''},
      ],
    };
    expect(
      () => core_spec.verifyCoreSpecInputs(inventory),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('Duplicate official path'),
        ),
      ),
    );
  });

  test('frozen Core inventory rejects changed source bytes before running', () {
    final inventory =
        jsonDecode(File('tool/core_spec_inventory.json').readAsStringSync())
            as Map<String, dynamic>;
    final entries = inventory['files'] as List<dynamic>;
    final entry = entries.first as Map<String, dynamic>;
    entry['blob'] = '0000000000000000000000000000000000000000';
    expect(
      () => core_spec.verifyCoreSpecInputs(inventory),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('Git blob mismatch'),
        ),
      ),
    );
  });

  test(
    'frozen Core runner preserves both memory_grow paths and fails skips',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'wasd_core_inventory_',
      );
      addTearDown(() => temp.delete(recursive: true));
      final converter = File('${temp.path}/converter.sh');
      await converter.writeAsString('''
#!/bin/sh
if [ "\$1" = "--version" ]; then
  echo "inventory test converter"
  exit 0
fi
output=""
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    -o) shift; output="\$1" ;;
  esac
  shift
done
printf '{"commands":[{"type":"inventory_skip_probe"}]}' > "\$output"
''');
      await Process.run('chmod', ['+x', converter.path]);
      final jsonPath = '${temp.path}/result.json';
      final result = await Process.run(Platform.resolvedExecutable, [
        'tool/core_spec_runner.dart',
        '--file=test/core/memory_grow.wast',
        '--file=test/core/multi-memory/memory_grow.wast',
        '--wast2json=${converter.path}',
        '--output-json=$jsonPath',
        '--output-md=${temp.path}/result.md',
      ]);
      expect(result.exitCode, 1, reason: '${result.stdout}\n${result.stderr}');
      final payload = jsonDecode(await File(jsonPath).readAsString()) as Map;
      final totals = payload['totals'] as Map;
      final specification = payload['core_specification'] as Map;
      expect(payload['status'], 'failed');
      expect(totals['files_total'], 2);
      expect(totals['commands_skipped'], 2);
      expect(specification['files_verified'], 261);
      expect(specification['files_selected'], 2);
      expect(specification['scope'], 'subset');
      expect(
        (payload['files'] as List).map((file) => file['path']),
        containsAll([
          'test/core/memory_grow.wast',
          'test/core/multi-memory/memory_grow.wast',
        ]),
      );
    },
  );

  test(
    'frozen Core runner keeps converter failures outside passed execution',
    () async {
      final temp = await Directory.systemTemp.createTemp('wasd_core_convert_');
      addTearDown(() => temp.delete(recursive: true));
      final converter = File('${temp.path}/converter.sh');
      await converter.writeAsString('''
#!/bin/sh
if [ "\$1" = "--version" ]; then
  echo "inventory test converter"
  exit 0
fi
echo 'official assertion could not be converted' >&2
exit 17
''');
      await Process.run('chmod', ['+x', converter.path]);
      final jsonPath = '${temp.path}/result.json';
      final result = await Process.run(Platform.resolvedExecutable, [
        'tool/core_spec_runner.dart',
        '--file=test/core/gc/type-subtyping.wast',
        '--wast2json=${converter.path}',
        '--output-json=$jsonPath',
        '--output-md=${temp.path}/result.md',
      ]);
      expect(result.exitCode, 1, reason: '${result.stdout}\n${result.stderr}');
      final payload = jsonDecode(await File(jsonPath).readAsString()) as Map;
      final totals = payload['totals'] as Map;
      expect(payload['status'], 'failed');
      expect(totals['files_failed'], 1);
      expect(totals['commands_passed'], 0);
      expect(totals['commands_skipped'], 0);
      expect(
        (payload['files'] as List).single['first_failure_reason'],
        'wast-convert-failed',
      );
    },
  );

  test(
    'core runner rejects an empty testsuite in execution and prepare modes',
    () async {
      final temp = await Directory.systemTemp.createTemp('wasd_empty_spec_');
      addTearDown(() => temp.delete(recursive: true));
      final converter = File('${temp.path}/converter.sh');
      await converter.writeAsString('#!/bin/sh\nexit 0\n');
      await Process.run('chmod', ['+x', converter.path]);

      for (final prepare in [false, true]) {
        final report = '${temp.path}/${prepare ? 'manifest' : 'result'}.json';
        final result = await Process.run(Platform.resolvedExecutable, [
          'run',
          'tool/spec_testsuite_runner.dart',
          '--suite=core',
          '--testsuite-dir=${temp.path}',
          '--wast2json=${converter.path}',
          if (prepare) '--prepare-manifest=$report',
          if (prepare) '--prepare-root=${temp.path}/bundle',
          if (!prepare) '--output-json=$report',
          if (!prepare) '--output-md=${temp.path}/result.md',
        ]);
        expect(
          result.exitCode,
          2,
          reason: '${result.stdout}\n${result.stderr}',
        );
        expect(result.stderr, contains('No WAST files selected'));
        expect(File(report).existsSync(), isFalse);
      }
    },
  );

  test(
    'component official runner reports wasm-tools validation-only non-execution coverage',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'wasd_component_official_',
      );
      addTearDown(() async {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      });

      final testsuite = Directory('${temp.path}/component-tests');
      await Directory('${testsuite.path}/values').create(recursive: true);
      await File(
        '${testsuite.path}/values/strings.wast',
      ).writeAsString('(component)');

      final fakeWasmTools = File('${temp.path}/fake_wasm_tools.sh');
      await fakeWasmTools.writeAsString('''
#!/bin/sh
if [ "\$1" = "--version" ]; then
  echo "wasm-tools 1.254.0"
  exit 0
fi

features=""
while [ "\$#" -gt 0 ]; do
  if [ "\$1" = "--features" ]; then
    shift
    features="\$1"
  fi
  shift
done

case "\$features" in
  *cm-async-builtins*)
    echo "old cm-async-builtins feature should not be used" >&2
    exit 2
    ;;
esac
case "\$features" in
  *cm-more-async-builtins*) ;;
  *)
    echo "missing cm-more-async-builtins" >&2
    exit 3
    ;;
esac
case "\$features" in
  *cm-error-context*) ;;
  *)
    echo "missing cm-error-context" >&2
    exit 4
    ;;
esac
exit 0
''');
      await Process.run('chmod', ['+x', fakeWasmTools.path]);

      final jsonPath = '${temp.path}/component.json';
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'tool/component_official_runner.dart',
        '--testsuite-dir=${testsuite.path}',
        '--wasm-tools-bin=${fakeWasmTools.path}',
        '--include-pattern=^values/strings\\.wast\$',
        '--json=$jsonPath',
        '--markdown=${temp.path}/component.md',
      ]);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final payload =
          json.decode(await File(jsonPath).readAsString())
              as Map<String, Object?>;
      expect(payload['status'], 'passed');
      expect(payload['engine'], 'wasm-tools');
      expect(payload['engine_mode'], 'validation-only');
      expect(payload['executes_wasm'], isFalse);
      expect(payload['executes_wasd'], isFalse);
      expect(payload['ignore_error_messages'], isTrue);
      expect(payload['engine_version'], contains('1.254.0'));
      expect(
        payload['features'],
        allOf(
          contains('cm-more-async-builtins'),
          contains('cm-error-context'),
          isNot(contains('cm-async-builtins,')),
        ),
      );
    },
  );

  test(
    'component official runner can use Wasmtime reference execution',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'wasd_component_official_reference_',
      );
      addTearDown(() async {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      });

      final testsuite = Directory('${temp.path}/component-tests');
      await Directory('${testsuite.path}/async').create(recursive: true);
      await File(
        '${testsuite.path}/async/cross-abi-calls.wast',
      ).writeAsString('(component)');

      final fakeWasmtime = File('${temp.path}/fake_wasmtime.sh');
      await fakeWasmtime.writeAsString('''
#!/bin/sh
if [ "\$1" = "--version" ]; then
  echo "wasmtime 48.0.0 (e8ac8c27f 2026-08-01)"
  exit 0
fi
test "\$1" = "wast" || exit 2
args=" \$* "
case "\$args" in
  *" --ignore-error-messages "*)
    echo "unsupported --ignore-error-messages" >&2
    exit 5
    ;;
esac
case "\$args" in
  *" -Wcomponent-model-async=y "*) ;;
  *) echo "missing component async flag" >&2; exit 3 ;;
esac
case "\$args" in
  *" -Wcomponent-model-threading=y "*) ;;
  *) echo "missing component threading flag" >&2; exit 4 ;;
esac
exit 0
''');
      await Process.run('chmod', ['+x', fakeWasmtime.path]);

      final jsonPath = '${temp.path}/component.json';
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'tool/component_official_runner.dart',
        '--testsuite-dir=${testsuite.path}',
        '--wasmtime-bin=${fakeWasmtime.path}',
        '--features=cm-async,cm-threading,unknown-preview-feature',
        '--include-pattern=^async/cross-abi-calls\\.wast\$',
        '--json=$jsonPath',
        '--markdown=${temp.path}/component.md',
      ]);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final payload =
          json.decode(await File(jsonPath).readAsString())
              as Map<String, Object?>;
      final totals = payload['totals'] as Map<String, Object?>;
      expect(payload['status'], 'passed');
      expect(payload['engine'], 'wasmtime');
      expect(payload['engine_mode'], 'reference-execution');
      expect(payload['executes_wasm'], isTrue);
      expect(payload['executes_wasd'], isFalse);
      expect(payload['ignore_error_messages'], isFalse);
      expect(payload['engine_version'], contains('e8ac8c27f'));
      expect(
        result.stderr,
        contains(
          'warning: ignoring unknown Wasmtime feature '
          '`unknown-preview-feature`',
        ),
      );
      expect(totals['files_failed'], 0);
      expect(totals['files_passed'], 1);
    },
  );

  test(
    'component official runner bounds each file and writes a report',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'wasd_component_official_timeout_',
      );
      addTearDown(() async {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      });

      final testsuite = Directory('${temp.path}/component-tests');
      await Directory('${testsuite.path}/async').create(recursive: true);
      await File(
        '${testsuite.path}/async/a-hang.wast',
      ).writeAsString('(component)');
      await File(
        '${testsuite.path}/async/b-pass.wast',
      ).writeAsString('(component)');
      final fakeWasmTools = File('${temp.path}/fake_wasm_tools.sh');
      await fakeWasmTools.writeAsString('''
#!/bin/sh
if [ "\$1" = "--version" ]; then
  echo "wasm-tools timeout test"
  exit 0
fi
case "\$2" in
  *a-hang.wast) sleep 30 ;;
esac
exit 0
''');
      await Process.run('chmod', ['+x', fakeWasmTools.path]);

      final jsonPath = '${temp.path}/component.json';
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'tool/component_official_runner.dart',
        '--testsuite-dir=${testsuite.path}',
        '--wasm-tools-bin=${fakeWasmTools.path}',
        '--groups=async',
        '--file-timeout-seconds=1',
        '--json=$jsonPath',
        '--markdown=${temp.path}/component.md',
      ]).timeout(const Duration(seconds: 10));

      expect(result.exitCode, 1, reason: '${result.stdout}\n${result.stderr}');
      final payload =
          json.decode(await File(jsonPath).readAsString())
              as Map<String, Object?>;
      final files = (payload['files'] as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(payload['status'], 'failed');
      expect(payload['file_timeout_seconds'], 1);
      expect(files, hasLength(2));
      expect(files[0]['path'], 'async/a-hang.wast');
      expect(files[0]['timed_out'], isTrue);
      expect(files[0]['exit_code'], 124);
      expect(files[1]['path'], 'async/b-pass.wast');
      expect(files[1]['passed'], isTrue);
    },
  );

  test(
    'component official runner reports argument conflicts as usage',
    () async {
      for (final conflictingArgs in <List<String>>[
        <String>['--all-groups', '--groups=async'],
        <String>[
          '--wasm-tools-bin=/tmp/wasm-tools',
          '--wasmtime-bin=/tmp/wasmtime',
        ],
      ]) {
        final result = await Process.run(Platform.resolvedExecutable, [
          'run',
          'tool/component_official_runner.dart',
          ...conflictingArgs,
        ]);

        expect(result.exitCode, 2);
        expect(result.stderr, contains('Usage:'));
        expect(result.stderr, isNot(contains('Unhandled exception')));
      }
    },
  );

  test('core suite collection excludes legacy proposal files', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_spec_runner_');
    addTearDown(() async {
      if (await temp.exists()) {
        await temp.delete(recursive: true);
      }
    });

    await File('${temp.path}/core.wast').writeAsString('(module)');
    await Directory('${temp.path}/legacy').create();
    await File('${temp.path}/legacy/try_catch.wast').writeAsString('(module)');
    await Directory('${temp.path}/proposals/example').create(recursive: true);
    await File(
      '${temp.path}/proposals/example/proposal.wast',
    ).writeAsString('(module)');

    final fakeWast2Json = File('${temp.path}/fake_wast2json.sh');
    await fakeWast2Json.writeAsString('''
#!/bin/sh
input=""
output=""
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    *.wast) input="\$1" ;;
    -o) shift; output="\$1" ;;
  esac
  shift
done
case "\$input" in
  */legacy/*)
    echo "legacy file should not be part of the default core suite" >&2
    exit 9
    ;;
esac
mkdir -p "\$(dirname "\$output")"
printf '\\000asm\\001\\000\\000\\000' > "\$(dirname "\$output")/core.wasm"
printf '{"commands":[{"type":"module","filename":"core.wasm"}]}' > "\$output"
''');
    await Process.run('chmod', ['+x', fakeWast2Json.path]);

    final jsonPath = '${temp.path}/result.json';
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'tool/spec_testsuite_runner.dart',
      '--suite=core',
      '--testsuite-dir=${temp.path}',
      '--wast2json=${fakeWast2Json.path}',
      '--output-json=$jsonPath',
      '--output-md=${temp.path}/result.md',
    ]);

    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    final payload =
        json.decode(await File(jsonPath).readAsString())
            as Map<String, Object?>;
    final totals = payload['totals'] as Map<String, Object?>;
    expect(totals['files_total'], 1);
    expect(totals['files_failed'], 0);
    expect(totals['commands_passed'], 1);
    final groups = payload['group_stats'] as Map<String, Object?>;
    expect(groups.keys, ['core']);
  });

  test('core runner validates custom malformed and invalid assertions', () async {
    final temp = await Directory.systemTemp.createTemp(
      'wasd_spec_custom_assertions_',
    );
    addTearDown(() async {
      if (await temp.exists()) {
        await temp.delete(recursive: true);
      }
    });

    await File('${temp.path}/custom.wast').writeAsString('(module)');

    final fakeWast2Json = File('${temp.path}/fake_wast2json.sh');
    await fakeWast2Json.writeAsString('''
#!/bin/sh
output=""
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    -o) shift; output="\$1" ;;
  esac
  shift
done
outdir="\$(dirname "\$output")"
mkdir -p "\$outdir"
printf '(module (@custom))' > "\$outdir/bad-custom.wat"
cp "${temp.path}/input.wasm" "\$outdir/bad-custom.wasm"
cat > "\$output" <<'JSON'
{
  "commands": [
    {
      "type": "assert_malformed_custom",
      "line": 1,
      "filename": "bad-custom.wat",
      "module_type": "text",
      "text": "@custom annotation: missing section name"
    },
    {
      "type": "assert_invalid_custom",
      "line": 2,
      "filename": "bad-custom.wasm",
      "module_type": "binary",
      "text": "@metadata.code.branch_hint annotation: invalid target"
    }
  ]
}
JSON
''');
    await Process.run('chmod', ['+x', fakeWast2Json.path]);

    final fakeWat2Wasm = File('${temp.path}/wat2wasm');
    await fakeWat2Wasm.writeAsString('#!/bin/sh\nexit 1\n');
    await Process.run('chmod', ['+x', fakeWat2Wasm.path]);

    final jsonPath = '${temp.path}/result.json';
    Future<ProcessResult> run() => Process.run(Platform.resolvedExecutable, [
      'run',
      'tool/spec_testsuite_runner.dart',
      '--suite=core',
      '--testsuite-dir=${temp.path}',
      '--wast2json=${fakeWast2Json.path}',
      '--output-json=$jsonPath',
      '--output-md=${temp.path}/result.md',
    ]);

    await File(
      '${temp.path}/input.wasm',
    ).writeAsBytes([0, 97, 115, 109, 1, 0, 0, 0, 1, 2, 1, 0]);
    final broken = await run();
    expect(
      broken.exitCode,
      2,
      reason:
          'A failed parser without a syntax diagnostic must not count as rejection.',
    );
    expect(File(jsonPath).existsSync(), isFalse);
    await fakeWat2Wasm.writeAsString('''
#!/bin/sh
echo "bad-custom.wat:1:1: error: missing section name" >&2
exit 1
''');
    final invalidCore = await run();
    expect(
      invalidCore.exitCode,
      1,
      reason: 'A broken Core module cannot prove that a hint is invalid.',
    );
    await File(
      '${temp.path}/input.wasm',
    ).writeAsBytes(invalidBranchHintModuleBytes());
    final result = await run();
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    final payload =
        json.decode(await File(jsonPath).readAsString())
            as Map<String, Object?>;
    final totals = payload['totals'] as Map<String, Object?>;
    expect(totals['files_total'], 1);
    expect(totals['files_failed'], 0);
    expect(totals['commands_skipped'], 0);
    expect(totals['commands_passed'], 2);
  });

  for (final (suite, files, commands, external) in const [
    ('threads', 4, 619, 22),
    ('custom-descriptors', 14, 876, 16),
    ('custom-page-sizes', 5, 207, 4),
    ('wide-arithmetic', 1, 109, 0),
  ]) {
    test(
      'the portable proposal matrix executes the pinned $suite scripts',
      () async {
        final root = await Directory.systemTemp.createTemp('wasd_proposal_');
        addTearDown(() => root.delete(recursive: true));
        final result = await Process.run(Platform.resolvedExecutable, [
          'tool/spec_runner.dart',
          '--target=vm',
          '--suite=$suite',
          '--output-dir=${root.path}',
        ]);
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
        final report =
            jsonDecode(await File('${root.path}/$suite-vm.json').readAsString())
                as Map;
        expect(report['totals']['files_passed'], files);
        expect(report['totals']['commands_passed'], commands);
        expect(report['totals']['external_text_assertions'], external);
        expect(report['totals']['commands_skipped'], 0);
      },
      skip: !File('.toolchains/bin/wasm-tools').existsSync(),
    );
  }
}
