import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:wasd/src/wasi/component/standard_wit.dart';
import 'package:wasd/src/component/wit_adapter.dart';
import 'package:wasd/src/component/wit_document.dart';

void main() {
  group('official WASI Preview3 WIT', () {
    for (final version in const ['0.3.1', '0.3.2']) {
      test('resolves and caches the Preview3 $version contract', () {
        var worldCount = 0;
        for (final package in const [
          'random',
          'clocks',
          'filesystem',
          'sockets',
          'cli',
          'http',
        ]) {
          final world = package == 'http' ? 'service' : 'imports';
          final old = resolveWASIComponentStandardWitTarget(
            'wasi:$package/$world@0.3.0',
          )!.document;
          final current = resolveWASIComponentStandardWitTarget(
            'wasi:$package/$world@$version',
          );
          expect(current, isNotNull, reason: package);
          final document = current!.document;
          expect(document.package!.text, 'wasi:$package@$version');
          expect(document, isNot(same(old)));
          expect(
            resolveWASIComponentStandardWitTarget(
              'wasi:$package/${document.interfaces.first.name}@$version',
            )!.document,
            same(document),
          );
          expect(
            document.interfaces.map((item) => item.name),
            old.interfaces.map((item) => item.name),
          );
          expect(
            document.worlds.map((item) => item.name),
            old.worlds.map((item) => item.name),
          );
          worldCount += document.worlds.length;
          for (var index = 0; index < document.interfaces.length; index++) {
            final interface = document.interfaces[index];
            expect(
              interface.functions.map(
                (function) => (function.name, function.signature),
              ),
              old.interfaces[index].functions.map(
                (function) => (function.name, function.signature),
              ),
            );
          }
          for (final target in <WASIComponentWitTarget>[
            for (final interface in document.interfaces)
              for (final use in interface.uses) use.target,
            for (final world in document.worlds)
              for (final item in world.items) item.target,
          ]) {
            if (!target.isQualified) continue;
            expect(target.text, endsWith('@$version'));
            final resolved = resolveWASIComponentStandardWitTarget(target.text);
            expect(resolved, isNotNull);
            expect(
              resolved!.document.interfaceNamed(resolved.memberName) != null ||
                  resolved.document.worldNamed(resolved.memberName) != null,
              isTrue,
              reason: target.text,
            );
          }
        }
        expect(worldCount, 8);
        expect(
          _document('wasi:clocks/types@$version').interfaceNamed('timezone'),
          isNull,
        );
      });
    }

    test('keeps unsupported Preview3 version keys unresolved', () {
      for (final suffix in const [
        '',
        '@0.3',
        '@0.3.3',
        '@0.3.10',
        '@0.3.01',
        '@0.3.1-rc.1',
        '@0.3.1+build',
      ]) {
        for (final package in const [
          'random',
          'clocks',
          'filesystem',
          'sockets',
          'cli',
          'http',
        ]) {
          expect(
            resolveWASIComponentStandardWitTarget(
              'wasi:$package/imports$suffix',
            ),
            isNull,
            reason: '$package$suffix',
          );
        }
      }
      expect(
        resolveWASIComponentStandardWitTarget('acme:random/imports@0.3.1'),
        isNull,
      );
    });

    test('pins the separate 0.3.1 input and normalized contract digests', () {
      final manifest =
          jsonDecode(
                File(
                  'tool/wasi_preview3_contract.lock.json',
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      final adoption = manifest['wasi_0_3_1'] as Map<String, Object?>;
      expect(adoption['commit'], '59e48bfe3fae9bf2480eb15abd8f55999eb3b395');
      expect(adoption['version'], '0.3.1');
      expect(adoption['scope'], 'versioned-contract-and-linking');
      expect(adoption['compatible_versions'], ['0.3.0', '0.3.1']);
      expect(adoption['adopted_features'], [
        'map',
        'implements',
        'external-id',
      ]);
      expect(adoption['excluded'], ['wasi:clocks/timezone@0.3.1']);
      final delta = adoption['source_delta'] as Map<String, Object?>;
      expect(delta['base_commit'], '3ee2a590c766594ae44a54730fc74fc27da5c609');
      expect((delta['changed_wit'] as List<Object?>), hasLength(18));
      expect(delta['signature_changes'], 0);
      final gates = adoption['gate_results'] as Map<String, Object?>;
      expect(gates['contract_packages'], {'passed': 6, 'total': 6});
      expect(gates['contract_worlds'], {'passed': 8, 'total': 8});
      expect(gates['wit_host_packages'], {'passed': 6, 'total': 6});
      final digests = adoption['normalized_sha256'] as Map<String, Object?>;
      final source = File(
        'lib/src/wasi/component/standard_wit_preview3.dart',
      ).readAsStringSync().replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      final matches = RegExp(
        r"const String _wasi([A-Za-z]+)030Source = r'''([\s\S]*?)''';",
      ).allMatches(source).toList();
      expect(matches, hasLength(6));
      for (final match in matches) {
        final normalized = match.group(2)!.replaceAll('@0.3.0', '@0.3.1');
        expect(
          sha256.convert(utf8.encode(normalized)).toString(),
          digests['wasi:${match.group(1)!.toLowerCase()}'],
        );
        expect(normalized, isNot(contains('@0.3.0')));
        expect(normalized, contains('@since(version = 0.3.0)'));
        expect(normalized, isNot(contains('@since(version = 0.3.1)')));
      }
    });

    test('pins the frozen Preview3 contract inputs', () {
      final manifest =
          jsonDecode(
                File(
                  'tool/wasi_preview3_contract.lock.json',
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      final wasi = manifest['wasi']! as Map<String, Object?>;
      final componentModel =
          manifest['component_model']! as Map<String, Object?>;
      final testsuite = manifest['wasi_testsuite']! as Map<String, Object?>;
      final gateResults = manifest['gate_results']! as Map<String, Object?>;

      expect(wasi['version'], '0.3.0');
      expect(wasi['commit'], '3ee2a590c766594ae44a54730fc74fc27da5c609');
      expect((wasi['packages']! as List<Object?>).length, 6);
      expect((wasi['worlds']! as List<Object?>).length, 8);
      expect(wasi['excluded'], ['wasi:clocks/timezone@0.3.0']);
      expect(
        componentModel['commit'],
        '73b7ad51d3b5d6f1ef53c923d8c585e28b242bcc',
      );
      expect(componentModel['gate'], 'async');
      expect(
        testsuite['source_commit'],
        '6600796756adce3632409d7e207a9834c9d99ff8',
      );
      expect(
        testsuite['fixture_commit'],
        'c63d52e69316d1aa2c9e7db6251892775204e7e0',
      );
      expect(testsuite['target'], 'wasm32-wasip3');
      expect(testsuite['fixture_count'], 45);
      final official = gateResults['wasi_testsuite']! as Map<String, Object?>;
      expect(official['total'], testsuite['fixture_count']);
      expect(official['passed'], 45);
      expect(official['failed'], 0);
      expect(official['skipped'], 0);
      expect(official['xfailed'], 0);
      expect(official['xpassed'], 0);
      expect(official['failed_fixtures'], isEmpty);
    });

    test('pins all normalized Preview3 WIT source digests', () {
      const expected = <String, String>{
        'Random':
            'b09b09818eec54f15dff7c1954ae99ee775fa60e14dfd50df33482de773379a0',
        'Clocks':
            '6f439837cf69feb5013e958e662e37dbf5a25ed59af7f0496292d19dae808ab5',
        'Filesystem':
            'a0b860ab1712cb0efbe85349447437d0f17db9095c99d62bf10bd3238c2b4421',
        'Sockets':
            'b40e61db61ad0055fc2e75f0ba3c73e1979645a12a5014df28d5250b9236c350',
        'Cli':
            '4c88aa3c1abb19864150a35c0d0d4742fc281099eaf3bf46cc939927dc2dc74d',
        'Http':
            '245048008576712e5af4d7b09d91e16c4f7cf6736e2458c4f9f9b4598f3c4400',
      };
      final source = File(
        'lib/src/wasi/component/standard_wit_preview3.dart',
      ).readAsStringSync().replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      final matches = RegExp(
        r"const String _wasi([A-Za-z]+)030Source = r'''([\s\S]*?)''';",
      ).allMatches(source).toList();
      final documented = <String, String>{
        for (final match in RegExp(
          r'^//   wasi:([a-z]+): ([0-9a-f]{64})$',
          multiLine: true,
        ).allMatches(source))
          match.group(1)!: match.group(2)!,
      };

      expect(matches.map((match) => match.group(1)), expected.keys);
      expect(documented, {
        for (final entry in expected.entries)
          entry.key.toLowerCase(): entry.value,
      });
      for (final match in matches) {
        final name = match.group(1)!;
        final digest = sha256.convert(utf8.encode(match.group(2)!)).toString();
        expect(digest, expected[name], reason: '_wasi${name}030Source');
      }
    });

    test('keeps release claims aligned with recorded gate results', () {
      final manifest =
          jsonDecode(
                File(
                  'tool/wasi_preview3_contract.lock.json',
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      final gateResults = manifest['gate_results']! as Map<String, Object?>;
      final strictDecode =
          gateResults['wasd_strict_decode']! as Map<String, Object?>;
      final wasmTools =
          gateResults['wasm_tools_validation']! as Map<String, Object?>;
      final wasmtime =
          gateResults['wasmtime_reference']! as Map<String, Object?>;
      final official = gateResults['wasi_testsuite']! as Map<String, Object?>;
      expect(
        wasmTools['version'],
        '1.254.0',
        reason:
            'This frozen draft gate records its original validator; the '
            'current Core converter may reject removed Component syntax.',
      );

      final pubspec = File('pubspec.yaml').readAsStringSync();
      final version = RegExp(
        r'^version:\s*(\S+)',
        multiLine: true,
      ).firstMatch(pubspec)!.group(1)!;
      final changelog = File('CHANGELOG.md').readAsStringSync();
      final readme = File('README.md').readAsStringSync();
      final support = File('doc/standards.md').readAsStringSync();
      final changelogVersions = RegExp(
        r'^## (.+)$',
        multiLine: true,
      ).allMatches(changelog).map((match) => match.group(1)!).toList();
      if (changelogVersions.first == 'Unreleased') {
        changelogVersions.removeAt(0);
      }
      expect(changelogVersions.first, version);
      expect(changelogVersions, isNot(contains('Unreleased')));
      final releaseVersions = RegExp(
        r'This release is `([^`]+)`\.',
      ).allMatches(readme).map((match) => match.group(1)!).toList();
      expect(releaseVersions, <String>[version]);
      final installation = RegExp(
        r'## Installation\s+([\s\S]*?)\n## Quick Start',
      ).firstMatch(readme)!.group(1)!;
      expect(installation, contains('wasd: ^$version'));
      expect(installation, contains('dart pub add wasd:^$version'));

      final strictClaim = '${strictDecode['passed']}/${strictDecode['total']}';
      final wasmToolsClaim = '${wasmTools['passed']}/${wasmTools['total']}';
      final wasmtimeClaim = '${wasmtime['passed']}/${wasmtime['total']}';
      final officialClaim = '${official['passed']}/${official['total']}';
      final failedFixtures = official['failed_fixtures']! as List<Object?>;
      final inventory =
          jsonDecode(File('tool/component_spec.lock.json').readAsStringSync())
              as Map<String, Object?>;
      final count = inventory.values
          .cast<Map<String, Object?>>()
          .expand(
            (file) =>
                (file['counts']! as Map<String, Object?>).values.cast<int>(),
          )
          .reduce((total, n) => total + n);
      for (final document in [readme, support]) {
        expect(document, contains('${inventory.length} files'));
        expect(document.replaceAll(',', ''), contains('$count commands'));
      }

      for (final document in [changelog, support]) {
        expect(document, contains(strictClaim));
        expect(
          RegExp(RegExp.escape(wasmToolsClaim)).allMatches(document).length,
          greaterThanOrEqualTo(2),
          reason: 'wasm-tools and Wasmtime must remain separate claims',
        );
      }
      for (final document in [changelog, readme, support]) {
        expect(document, contains(officialClaim));
        for (final fixture in failedFixtures) {
          expect(document, contains(fixture));
        }
      }
      expect(wasmToolsClaim, wasmtimeClaim);
      expect(support, contains('`wasm-tools` ${wasmTools['version']}'));
      final wasmtimeToolchain =
          '${wasmtime['version']} (${wasmtime['revision']})';
      expect(support, contains(wasmtimeToolchain));
    });

    test('resolves all six packages and eight stable worlds', () {
      const expectedPackages =
          <String, ({List<String> interfaces, List<String> worlds})>{
            'wasi:random': (
              interfaces: ['insecure', 'insecure-seed', 'random'],
              worlds: ['imports'],
            ),
            'wasi:clocks': (
              interfaces: ['monotonic-clock', 'system-clock', 'types'],
              worlds: ['imports'],
            ),
            'wasi:filesystem': (
              interfaces: ['preopens', 'types'],
              worlds: ['imports'],
            ),
            'wasi:sockets': (
              interfaces: ['ip-name-lookup', 'types'],
              worlds: ['imports'],
            ),
            'wasi:cli': (
              interfaces: [
                'environment',
                'exit',
                'run',
                'stderr',
                'stdin',
                'stdout',
                'terminal-input',
                'terminal-output',
                'terminal-stderr',
                'terminal-stdin',
                'terminal-stdout',
                'types',
              ],
              worlds: ['command', 'imports'],
            ),
            'wasi:http': (
              interfaces: ['client', 'handler', 'types'],
              worlds: ['middleware', 'service'],
            ),
          };

      var worldCount = 0;
      for (final MapEntry(key: package, value: expected)
          in expectedPackages.entries) {
        final member = expected.interfaces.first;
        final resolved = resolveWASIComponentStandardWitTarget(
          '$package/$member@0.3.0',
        );

        expect(resolved, isNotNull, reason: package);
        final document = resolved!.document;
        expect(document.package?.text, '$package@0.3.0');
        expect(
          document.interfaces.map((interface) => interface.name).toList()
            ..sort(),
          expected.interfaces,
          reason: package,
        );
        expect(
          document.worlds.map((world) => world.name).toList()..sort(),
          expected.worlds,
          reason: package,
        );
        for (final world in expected.worlds) {
          expect(
            resolveWASIComponentStandardWitTarget(
              '$package/$world@0.3.0',
            )?.document.worldNamed(world),
            isNotNull,
            reason: '$package/$world',
          );
        }
        worldCount += document.worlds.length;
      }

      expect(worldCount, 8);
      final clocks = _document('wasi:clocks/types@0.3.0');
      expect(clocks.interfaceNamed('timezone'), isNull);
    });

    test(
      'preserves the official CLI include graph and resolves every target',
      () {
        final cli = _document('wasi:cli/command@0.3.0');
        final imports = cli.worldNamed('imports')!;
        final command = cli.worldNamed('command')!;

        expect(imports.includes.map((item) => item.target.text), [
          'wasi:clocks/imports@0.3.0',
          'wasi:filesystem/imports@0.3.0',
          'wasi:sockets/imports@0.3.0',
          'wasi:random/imports@0.3.0',
        ]);
        expect(imports.imports.map((item) => item.target.text), [
          'environment',
          'exit',
          'stdin',
          'stdout',
          'stderr',
          'terminal-input',
          'terminal-output',
          'terminal-stdin',
          'terminal-stdout',
          'terminal-stderr',
        ]);
        expect(command.includes.single.target.text, 'imports');
        expect(command.exports.single.target.text, 'run');

        for (final target in imports.includes.map((item) => item.target.text)) {
          final resolved = resolveWASIComponentStandardWitTarget(target);
          expect(resolved, isNotNull, reason: target);
          expect(
            resolved!.document.worldNamed(resolved.memberName),
            isNotNull,
            reason: target,
          );
        }

        expect(
          () => wasiComponentWitWorldFunctions(
            cli,
            command,
            resolveTarget: resolveWASIComponentStandardWitTarget,
          ),
          returnsNormally,
        );
      },
    );

    test('matches stable world shapes and Preview3 async signatures', () {
      final random = _document('wasi:random/imports@0.3.0');
      expect(
        random.worldNamed('imports')!.imports.map((item) => item.target.text),
        ['random', 'insecure', 'insecure-seed'],
      );

      final clocks = _document('wasi:clocks/imports@0.3.0');
      expect(
        clocks.worldNamed('imports')!.imports.map((item) => item.target.text),
        ['monotonic-clock', 'system-clock'],
      );
      expect(
        _function(clocks, 'monotonic-clock', 'wait-until').signature,
        'asyncfunc(when:mark,)',
      );

      final filesystem = _document('wasi:filesystem/types@0.3.0');
      expect(
        filesystem
            .worldNamed('imports')!
            .imports
            .map((item) => item.target.text),
        ['types', 'preopens'],
      );
      expect(
        _function(filesystem, 'types', 'descriptor.read-via-stream').signature,
        'func(self:borrow<descriptor>,offset:filesize,)->tuple<stream<u8>,future<result<_,error-code>>>',
      );

      final sockets = _document('wasi:sockets/types@0.3.0');
      expect(
        sockets.worldNamed('imports')!.imports.map((item) => item.target.text),
        ['types', 'ip-name-lookup'],
      );
      expect(
        _function(sockets, 'types', 'tcp-socket.connect').signature,
        'asyncfunc(self:borrow<tcp-socket>,remote-address:ip-socket-address)->result<_,error-code>',
      );
      expect(
        _function(sockets, 'types', 'tcp-socket.receive').signature,
        'func(self:borrow<tcp-socket>)->tuple<stream<u8>,future<result<_,error-code>>>',
      );

      final cli = _document('wasi:cli/stdin@0.3.0');
      expect(
        _function(cli, 'stdin', 'read-via-stream').signature,
        'func()->tuple<stream<u8>,future<result<_,error-code>>>',
      );
      expect(_function(cli, 'run', 'run').signature, 'asyncfunc()->result');

      final http = _document('wasi:http/types@0.3.0');
      expect(
        http.worldNamed('service')!.includes.map((item) => item.target.text),
        ['wasi:clocks/imports@0.3.0', 'wasi:random/imports@0.3.0'],
      );
      expect(
        http.worldNamed('service')!.imports.map((item) => item.target.text),
        [
          'wasi:cli/stdout@0.3.0',
          'wasi:cli/stderr@0.3.0',
          'wasi:cli/stdin@0.3.0',
          'client',
        ],
      );
      expect(http.worldNamed('service')!.exports.single.target.text, 'handler');
      expect(
        http.worldNamed('middleware')!.includes.single.target.text,
        'service',
      );
      expect(
        http.worldNamed('middleware')!.imports.single.target.text,
        'handler',
      );
      expect(
        _function(http, 'handler', 'handle').signature,
        'asyncfunc(request:request,)->result<response,error-code>',
      );
      expect(
        _function(http, 'client', 'send').signature,
        'asyncfunc(request:request,)->result<response,error-code>',
      );
      expect(
        _function(http, 'types', 'request.new').signature,
        'func(headers:headers,contents:option<stream<u8>>,trailers:future<result<option<trailers>,error-code>>,options:option<request-options>)->tuple<request,future<result<_,error-code>>>',
      );
      expect(
        () => wasiComponentWitWorldFunctions(
          http,
          http.worldNamed('middleware')!,
          resolveTarget: resolveWASIComponentStandardWitTarget,
        ),
        returnsNormally,
      );
    });
  });
}

WASIComponentWitDocument _document(String target) {
  final resolved = resolveWASIComponentStandardWitTarget(target);
  expect(resolved, isNotNull, reason: target);
  return resolved!.document;
}

WASIComponentWitFunction _function(
  WASIComponentWitDocument document,
  String interfaceName,
  String functionName,
) {
  return document
      .interfaceNamed(interfaceName)!
      .functions
      .singleWhere((function) => function.name == functionName);
}
