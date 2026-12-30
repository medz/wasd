import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/component.dart';
import 'package:wasd/wasi.dart';
import 'package:wasd/wasm.dart' show WasmLimitError;

import 'support/host_fs.dart';
import 'support/public_api_sentinels.dart';
import 'support/runtime_environment.dart';

void main() {
  group('public WASI component API', () {
    test('keeps the shared native executor internal', () {
      expect(const LinkedComponent(), isNotNull);
    });

    test('keeps the HTTP error-code table internal', () {
      expect(httpErrorCodeCases, isEmpty);
    });

    test('keeps native Preview2 socket helpers internal', () {
      expect(const NativeTcpListener(), isNotNull);
      expect(resolverErrorCode, isEmpty);
    });

    test('decodes components and prepares fixed Preview2/Preview3 hosts', () {
      final component = Component.decode(_emptyComponentBytes());
      final WASIComponentHost preview2 = WASI.preview2();
      final WASIComponentHost preview3 = WASI.preview3();

      expect(component.validate(), isEmpty);
      expect(preview2.profile, same(WASIComponentProfile.preview2));
      expect(preview3.profile, same(WASIComponentProfile.preview3));
      expect(preview2.prepareComponent(component).canBind, isTrue);
      expect(preview3.prepareComponent(component).canBind, isTrue);
    });

    test('creates Preview2 component hosts through the WASI facade', () {
      final host = WASI.preview2(
        args: const <String>['command.wasm', 'arg'],
        env: const <String, String>{'mode': 'test'},
        terminalStdout: true,
      );

      expect(host.profile, same(WASIComponentProfile.preview2));
      expect(host.cliHost.args, ['command.wasm', 'arg']);
      expect(host.cliHost.env, {'mode': 'test'});
      expect(host.cliHost.terminalStdoutHandle, isNotNull);
      expect(
        host.standardImports,
        contains('wasi:cli/stdout@0.2.0.get-stdout'),
      );
    });

    test('network access is opt-in across both component profiles', () {
      final preview3 = WASI.preview3(maxHandles: 1);
      addTearDown(preview3.close);
      expect(preview3.componentHost.table.maxHandles, 1);
      final preview2 = WASI.preview2();
      addTearDown(preview2.close);
      expect(preview2.socketsHost, isNot(isA<WASIPreview2NativeSocketsHost>()));
      expect(preview2.httpHost, isNot(isA<WASIPreview2NativeHttpHost>()));
      expect(preview2.socketsHost.table, same(preview2.componentHost.table));
      expect(preview2.httpHost.table, same(preview2.componentHost.table));
      expect(preview3.socketsHost, isNot(isA<WASIPreview3NativeSocketsHost>()));
      expect(preview3.httpHost, isNot(isA<WASIPreview3NativeHttpHost>()));
    });

    test('creates a complete Preview3 host through the WASI facade', () {
      final host = WASI.preview3(
        network: const {WASINetworkAccess.sockets, WASINetworkAccess.http},
        args: const <String>['command.wasm', 'arg'],
        env: const <String, String>{'mode': 'test'},
        terminalStdin: true,
        terminalStdout: true,
        terminalStderr: true,
      );

      expect(host.profile, same(WASIComponentProfile.preview3));
      expect(host.cliHost.args, ['command.wasm', 'arg']);
      expect(host.cliHost.env, {'mode': 'test'});
      expect(host.filesystemHost.table, same(host.componentHost.table));
      expect(host.socketsHost.table, same(host.componentHost.table));
      expect(host.httpHost.table, same(host.componentHost.table));
      if (hasDartIoRuntime) {
        expect(host.filesystemHost, isA<WASIPreview3NativeFilesystemHost>());
        expect(host.socketsHost, isA<WASIPreview3NativeSocketsHost>());
        expect(host.httpHost, isA<WASIPreview3NativeHttpHost>());
      } else {
        expect(
          host.filesystemHost,
          isNot(isA<WASIPreview3NativeFilesystemHost>()),
        );
        expect(host.socketsHost, isNot(isA<WASIPreview3NativeSocketsHost>()));
        expect(host.httpHost, isNot(isA<WASIPreview3NativeHttpHost>()));
      }
      addTearDown(host.close);
      expect(
        host.standardImports,
        contains('wasi:filesystem/preopens@0.3.0.get-directories'),
      );
      expect(
        host.standardImports,
        contains('wasi:sockets/types@0.3.0.tcp-socket.create'),
      );
      expect(host.standardImports, contains('wasi:http/client@0.3.0.send'));
      expect(host.standardImports.keys, isNot(contains(contains('@0.2.'))));
      for (final importName in const <String>[
        'wasi:cli/terminal-stdin@0.3.0.get-terminal-stdin',
        'wasi:cli/terminal-stdout@0.3.0.get-terminal-stdout',
        'wasi:cli/terminal-stderr@0.3.0.get-terminal-stderr',
      ]) {
        final terminal =
            host.standardImports[importName]!(const <Object?>[])
                as ComponentValueData;
        final handle = _optionHandle(terminal);
        expect(handle, isNotNull, reason: importName);
        expect(
          host.componentHost.table.contains(handle!),
          isTrue,
          reason: importName,
        );
      }
    });

    test('closes only resources owned by a Preview3 component host', () {
      final owned = WASIPreview3ComponentHost();
      owned.close(force: true);
      owned.close(force: true);

      final injectedHttp = _CloseTrackingPreview3HttpHost();
      final injected = WASIPreview3ComponentHost(httpHost: injectedHttp);
      injected.close(force: true);

      expect(injectedHttp.closeCalls, 0);
      injectedHttp.close(force: true);
      expect(injectedHttp.closeCalls, 1);
    });

    test('exports every stable Preview3 package host', () {
      expect(WASIRandomHost(), isA<WASIRandomHost>());
      expect(WASIPreview3ClocksHost(), isA<WASIPreview3ClocksHost>());
      expect(WASIPreview3FilesystemHost(), isA<WASIPreview3FilesystemHost>());
      expect(WASIPreview3SocketsHost(), isA<WASIPreview3SocketsHost>());
      expect(WASIPreview3CliHost(), isA<WASIPreview3CliHost>());
      expect(WASIPreview3HttpHost(), isA<WASIPreview3HttpHost>());
    });

    test('keeps the native Preview3 filesystem constructor portable', () {
      final table = ComponentResourceTable();
      if (hasDartIoRuntime) {
        final host = WASIPreview3NativeFilesystemHost(
          preopens: const <String, String>{},
          table: table,
        );

        expect(host.table, same(table));
        return;
      }

      expect(
        () => WASIPreview3NativeFilesystemHost(
          preopens: const <String, String>{},
          table: table,
        ),
        throwsUnsupportedError,
      );
    });

    test('preopen lists stay atomic when the handle budget is too small', () {
      final table = ComponentResourceTable(maxHandles: 1);
      final preopens = {
        for (final path in ['/one', '/two'])
          path: WASIFilesystemDirectory(entries: const []),
      };
      final profiles = [
        (
          '0.2.0',
          WASIPreview2FilesystemHost(table: table, preopens: preopens).imports,
        ),
        (
          '0.3.0',
          WASIPreview3FilesystemHost(table: table, preopens: preopens).imports,
        ),
      ];
      for (final (version, imports) in profiles) {
        expect(
          () =>
              imports['wasi:filesystem/preopens@$version.get-directories']!([]),
          throwsA(isA<WasmLimitError>()),
        );
        expect(table.activeCount, 0, reason: version);
      }
    });

    test('injected hosts keep the same handle budget on both profiles', () {
      final table = ComponentResourceTable(maxHandles: 3);
      final host = ComponentHost(table: table);
      for (final create in [
        (int limit) => WASI.preview2(componentHost: host, maxHandles: limit),
        (int limit) => WASI.preview3(componentHost: host, maxHandles: limit),
      ]) {
        expect(() => create(1), throwsArgumentError);
        final profile = create(3);
        addTearDown(profile.close);
        expect(profile.componentHost, same(host));
      }
    });

    test('rejects Preview3 hosts backed by different resource tables', () {
      final componentHost = ComponentHost();

      expect(
        () => WASIPreview3ComponentHost(
          componentHost: componentHost,
          cliHost: WASIPreview3CliHost(),
        ),
        throwsArgumentError,
      );
      expect(
        () => WASIPreview3ComponentHost(
          componentHost: componentHost,
          filesystemHost: WASIPreview3FilesystemHost(),
        ),
        throwsArgumentError,
      );
      expect(
        () => WASIPreview3ComponentHost(
          componentHost: componentHost,
          socketsHost: WASIPreview3SocketsHost(),
        ),
        throwsArgumentError,
      );
      expect(
        () => WASIPreview3ComponentHost(
          componentHost: componentHost,
          httpHost: WASIPreview3HttpHost(),
        ),
        throwsArgumentError,
      );
    });

    test(
      'exposes WIT world ingestion through versioned Preview2/3 profiles',
      () {
        const source = '''
package wasi:cli@0.3.0;

interface run {
  run: async func() -> result;
}

interface stdout {
  write-via-stream: func(data: stream<u8>) -> future<result>;
}

world command {
  import run;
  include wasi:filesystem/imports@0.3.0;
  export stdout;
}
''';
        final document = WitDocument.parse(source);

        final preview2 = WASIPreview2ComponentHost().prepareWitWorld(
          document,
          worldName: 'command',
        );
        final preview3 = WASIPreview3ComponentHost().prepareWitWorld(
          document,
          worldName: 'command',
        );

        expect(preview2.canIngest, isFalse);
        expect(
          preview2.versionErrors.map((error) => error.targetName),
          containsAll(<String>[
            'run.run',
            'stdout.write-via-stream',
            'wasi:filesystem/imports@0.3.0',
          ]),
        );
        expect(preview3.canIngest, isTrue);
        expect(preview3.versionErrors, isEmpty);
        expect(preview3.canBindAdapters, isTrue);
        expect(preview3.bindingErrors, isEmpty);
        expect(preview3.world.name, 'command');
      },
    );

    test('binds standard Preview2 random imports from public API', () {
      const source = '''
package wasi-testsuite:test;

world random-test {
  include wasi:random/imports@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview2ComponentHost();
      final program = host.bindWitWorld(document, worldName: 'random-test');
      final bytes =
          program.invokeImport('wasi:random/random@0.2.0.get-random-bytes', [
                BigInt.from(4),
              ])
              as ComponentValueData;

      expect(bytes.kind, ComponentValueDataKind.list);
      expect(bytes.items, hasLength(4));
      expect(
        host.standardImports,
        contains('wasi:random/insecure-seed@0.2.0.insecure-seed'),
      );
    });

    test('binds standard Preview3 random imports from public API', () {
      const source = '''
package wasi-testsuite:test;

world random-test {
  include wasi:random/imports@0.3.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview3ComponentHost();
      final program = host.bindWitWorld(document, worldName: 'random-test');
      final bytes =
          program.invokeImport('wasi:random/random@0.3.0.get-random-bytes', [
                BigInt.from(4),
              ])
              as ComponentValueData;

      expect(bytes.kind, ComponentValueDataKind.list);
      expect(bytes.items, hasLength(4));
      expect(
        host.standardImports,
        contains('wasi:random/insecure-seed@0.3.0.get-insecure-seed'),
      );
    });

    test('Preview3 bounds short reads and honors zero-length requests', () {
      final imports = WASI.preview3().standardImports;
      for (final name in [
        'wasi:random/random@0.3.2.get-random-bytes',
        'wasi:random/insecure@0.3.2.get-insecure-random-bytes',
      ]) {
        final read = imports[name]!;
        int length(Object size) =>
            (read([size]) as ComponentValueData).items.length;
        expect(length(BigInt.zero), 0);
        expect(length(BigInt.one << 63), 65536);
        expect(
          length(
            ComponentValueData(
              kind: ComponentValueDataKind.integer,
              rawBytes: Uint8List(0),
              integer: 1,
            ),
          ),
          1,
        );
        expect(() => read([-1]), throwsStateError);
        expect(() => read([BigInt.one << 64]), throwsStateError);
      }
    });

    test('binds standard Preview2 clocks imports from public API', () {
      const source = '''
package wasi-testsuite:test;

world clocks-test {
  include wasi:clocks/imports@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview2ComponentHost();
      final program = host.bindWitWorld(document, worldName: 'clocks-test');
      final now = program.invokeImport(
        'wasi:clocks/monotonic-clock@0.2.0.now',
        const [],
      );
      final wallNow =
          program.invokeImport('wasi:clocks/wall-clock@0.2.0.now', const [])
              as ComponentValueData;
      final handle =
          program.invokeImport(
                'wasi:clocks/monotonic-clock@0.2.0.subscribe-duration',
                [BigInt.zero],
              )
              as int;

      expect(now, isA<BigInt>());
      expect(wallNow.kind, ComponentValueDataKind.record);
      expect(wallNow.items, hasLength(2));
      expect(host.pollHost.table.contains(handle), isTrue);
      expect(host.clocksHost.pollHost, same(host.pollHost));
      expect(
        host.standardImports,
        contains('wasi:io/poll@0.2.0.pollable.ready'),
      );
    });

    test('binds standard Preview2 io streams imports from public API', () {
      const source = '''
package wasi-testsuite:test;

world io-test {
  include wasi:io/imports@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview2ComponentHost();
      final input = host.streamsHost.insertInputStream(
        WASIPreview2InputStream(bytes: const <int>[5, 6], closed: true),
      );
      final output = host.streamsHost.insertOutputStream();
      final program = host.bindWitWorld(document, worldName: 'io-test');
      final read =
          program.invokeImport('wasi:io/streams@0.2.0.input-stream.read', [
                input,
                BigInt.from(2),
              ])
              as ComponentValueData;

      program.invokeImport('wasi:io/streams@0.2.0.output-stream.check-write', [
        output,
      ]);
      final write = program.invokeImport(
        'wasi:io/streams@0.2.0.output-stream.write',
        [
          output,
          _u8ListValue([7, 8]),
        ],
      );

      expect(_u8List(_resultOk(read)), [5, 6]);
      _expectUnitOk(write as ComponentValueData);
      expect(host.streamsHost.outputStream(output).bytes, [7, 8]);
      expect(host.streamsHost.pollHost, same(host.pollHost));
      expect(host.streamsHost.errorHost, same(host.errorHost));
      expect(
        host.standardImports,
        contains('wasi:io/streams@0.2.0.input-stream.read'),
      );
    });

    test('binds standard Preview2 CLI imports from public API', () {
      const source = '''
package wasi-testsuite:test;

world cli-test {
  import wasi:cli/environment@0.2.0;
  import wasi:cli/stdin@0.2.0;
  import wasi:cli/stdout@0.2.0;
  import wasi:io/streams@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview2ComponentHost(
        args: const <String>['cli-env.wasm', 'a'],
        env: const <String, String>{'foo': 'bar'},
        stdinData: const <int>[65],
      );
      final program = host.bindWitWorld(document, worldName: 'cli-test');
      final args =
          program.invokeImport(
                'wasi:cli/environment@0.2.0.get-arguments',
                const [],
              )
              as ComponentValueData;
      final stdin =
          program.invokeImport('wasi:cli/stdin@0.2.0.get-stdin', const [])
              as int;
      final read =
          program.invokeImport('wasi:io/streams@0.2.0.input-stream.read', [
                stdin,
                BigInt.one,
              ])
              as ComponentValueData;
      final stdout =
          program.invokeImport('wasi:cli/stdout@0.2.0.get-stdout', const [])
              as int;

      program.invokeImport('wasi:io/streams@0.2.0.output-stream.check-write', [
        stdout,
      ]);
      final write = program.invokeImport(
        'wasi:io/streams@0.2.0.output-stream.write',
        [
          stdout,
          _u8ListValue([66]),
        ],
      );

      expect(args.kind, ComponentValueDataKind.list);
      expect(args.items.map((item) => item.string), ['cli-env.wasm', 'a']);
      expect(_u8List(_resultOk(read)), [65]);
      _expectUnitOk(write as ComponentValueData);
      expect(host.cliHost.stdoutBytes, [66]);
      expect(host.cliHost.streamsHost, same(host.streamsHost));
      expect(host.standardImports, contains('wasi:cli/stdin@0.2.0.get-stdin'));
    });

    test('binds stable WASI 0.2.12 exit-with-code from public API', () {
      const source = '''
package wasi-testsuite:test;

world cli-test {
  import wasi:cli/exit@0.2.12;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview2ComponentHost();
      final program = host.bindWitWorld(document, worldName: 'cli-test');

      expect(
        host.standardImports,
        contains('wasi:cli/exit@0.2.12.exit-with-code'),
      );
      expect(
        () => program.invokeImport(
          'wasi:cli/exit@0.2.12.exit-with-code',
          const [7],
        ),
        throwsA(
          isA<WASIExit>()
              .having((error) => error.statusCode, 'statusCode', 7)
              .having((error) => error.isSuccess, 'isSuccess', isFalse),
        ),
      );
    });

    test('binds standard Preview2 sockets imports from public API', () async {
      const source = '''
package wasi-testsuite:test;

world sockets-test {
  include wasi:sockets/imports@0.2.0;
  include wasi:io/imports@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview2ComponentHost();
      final program = host.bindWitWorld(document, worldName: 'sockets-test');
      final network =
          program.invokeImport(
                'wasi:sockets/instance-network@0.2.0.instance-network',
                const [],
              )
              as int;
      final tcpSocket =
          program.invokeImport(
                'wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket',
                [_enumValue('ipv4')],
              )
              as ComponentValueData;
      final lookupStream =
          program.invokeImport(
                'wasi:sockets/ip-name-lookup@0.2.0.resolve-addresses',
                [network, '127.0.0.1'],
              )
              as ComponentValueData;
      final stream = _resultHandle(_resultOk(lookupStream));
      final pollable =
          program.invokeImport(
                'wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.subscribe',
                [stream],
              )
              as int;
      await program.invokeImportAsync('wasi:io/poll@0.2.0.pollable.block', [
        pollable,
      ]);
      final firstAddress =
          program.invokeImport(
                'wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.resolve-next-address',
                [stream],
              )
              as ComponentValueData;
      final localAddress =
          program.invokeImport(
                'wasi:sockets/tcp@0.2.0.tcp-socket.local-address',
                [_resultHandle(_resultOk(tcpSocket))],
              )
              as ComponentValueData;

      expect(_resultHandle(_resultOk(tcpSocket)), isNonZero);
      expect(_optionIpAddressLabel(_resultOk(firstAddress)), 'ipv4');
      expect(_resultErrorLabel(localAddress), 'invalid-state');
      expect(
        program.invokeImport('wasi:io/poll@0.2.0.pollable.ready', [pollable]),
        isTrue,
      );
      expect(host.socketsHost.pollHost, same(host.pollHost));
      expect(
        host.standardImports,
        contains('wasi:sockets/ip-name-lookup@0.2.0.resolve-addresses'),
      );
    });

    test('binds standard Preview2 HTTP imports from public API', () {
      const source = '''
package wasi-testsuite:test;

world http-test {
  import wasi:http/types@0.2.0;
  import wasi:http/outgoing-handler@0.2.0;
  include wasi:io/imports@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview2ComponentHost();
      final program = host.bindWitWorld(document, worldName: 'http-test');
      final fields =
          program.invokeImport(
                'wasi:http/types@0.2.0.fields.constructor',
                const [],
              )
              as int;
      final request =
          program.invokeImport(
                'wasi:http/types@0.2.0.outgoing-request.constructor',
                [fields],
              )
              as int;
      final handled =
          program.invokeImport('wasi:http/outgoing-handler@0.2.0.handle', [
                request,
                _noneValue(),
              ])
              as ComponentValueData;

      expect(_resultErrorLabel(handled), 'HTTP-request-URI-invalid');
      expect(host.httpHost.streamsHost, same(host.streamsHost));
      expect(
        host.standardImports,
        contains('wasi:http/outgoing-handler@0.2.0.handle'),
      );
    });

    test('grants socket and HTTP access independently', () {
      final grants = {WASINetworkAccess.sockets};
      final host = WASI.preview2(network: grants, maxHandles: 2);
      grants.clear();
      expect(host.componentHost.table.maxHandles, 2);
      final preview3 = WASI.preview3(network: const {WASINetworkAccess.http});
      addTearDown(preview3.close);
      expect(host.httpHost, isNot(isA<WASIPreview2NativeHttpHost>()));
      expect(preview3.socketsHost, isNot(isA<WASIPreview3NativeSocketsHost>()));
      expect(
        host.socketsHost is WASIPreview2NativeSocketsHost,
        hasDartIoRuntime,
      );
      expect(preview3.httpHost is WASIPreview3NativeHttpHost, hasDartIoRuntime);
    });

    test('creates authorized Preview2 native backends on Dart VM', () {
      final host = WASIPreview2ComponentHost(
        network: const {WASINetworkAccess.sockets, WASINetworkAccess.http},
      );
      if (!hasDartIoRuntime) {
        expect(host.filesystemHost, isA<WASIPreview2FilesystemHost>());
        expect(host.socketsHost, isA<WASIPreview2SocketsHost>());
        expect(host.httpHost, isA<WASIPreview2HttpHost>());
        return;
      }

      expect(host.filesystemHost, isA<WASIPreview2NativeFilesystemHost>());
      expect(host.socketsHost, isA<WASIPreview2NativeSocketsHost>());
      expect(host.httpHost, isA<WASIPreview2NativeHttpHost>());
      expect(host.filesystemHost.streamsHost, same(host.streamsHost));
      expect(host.socketsHost.streamsHost, same(host.streamsHost));
      expect(host.httpHost.streamsHost, same(host.streamsHost));
    });

    test('creates a native Preview2 host with real Dart VM backends', () {
      if (!hasDartIoRuntime) {
        markTestSkipped('requires dart:io native backends');
        return;
      }
      final temp = createHostTemp('wasd_p2_native_host_');
      if (temp == null) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      addTearDown(temp.delete);
      temp.writeFile('native.txt', 'ok');

      const source = '''
package wasi-testsuite:test;

world native-host-test {
  import wasi:cli/environment@0.2.0;
  import wasi:cli/terminal-stdin@0.2.0;
  import wasi:cli/terminal-stdout@0.2.0;
  import wasi:cli/terminal-stderr@0.2.0;
  import wasi:filesystem/preopens@0.2.0;
  import wasi:http/outgoing-handler@0.2.0;
  import wasi:io/streams@0.2.0;
  import wasi:sockets/instance-network@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview2ComponentHost(
        network: const {WASINetworkAccess.sockets, WASINetworkAccess.http},
        args: const <String>['component.wasm'],
        env: const <String, String>{'mode': 'native'},
        preopens: {'/': temp.path},
        canMutatePreopens: true,
        terminalStdin: true,
        terminalStdout: true,
        terminalStderr: true,
      );
      final program = host.bindWitWorld(
        document,
        worldName: 'native-host-test',
      );
      final directories =
          program.invokeImport(
                'wasi:filesystem/preopens@0.2.0.get-directories',
                const [],
              )
              as ComponentValueData;
      final args =
          program.invokeImport(
                'wasi:cli/environment@0.2.0.get-arguments',
                const [],
              )
              as ComponentValueData;
      final terminalStdin =
          program.invokeImport(
                'wasi:cli/terminal-stdin@0.2.0.get-terminal-stdin',
                const [],
              )
              as ComponentValueData;
      final terminalStdout =
          program.invokeImport(
                'wasi:cli/terminal-stdout@0.2.0.get-terminal-stdout',
                const [],
              )
              as ComponentValueData;
      final terminalStderr =
          program.invokeImport(
                'wasi:cli/terminal-stderr@0.2.0.get-terminal-stderr',
                const [],
              )
              as ComponentValueData;

      expect(host.filesystemHost, isA<WASIPreview2NativeFilesystemHost>());
      expect(host.socketsHost, isA<WASIPreview2NativeSocketsHost>());
      expect(host.httpHost, isA<WASIPreview2NativeHttpHost>());
      expect(host.filesystemHost.streamsHost, same(host.streamsHost));
      expect(host.socketsHost.streamsHost, same(host.streamsHost));
      expect(host.httpHost.streamsHost, same(host.streamsHost));
      expect(host.cliHost.streamsHost, same(host.streamsHost));
      expect(host.streamsHost.pollHost, same(host.pollHost));
      expect(host.streamsHost.errorHost, same(host.errorHost));
      expect(_preopenHandle(directories, '/'), isNonNegative);
      expect(args.items.map((item) => item.string), ['component.wasm']);
      expect(
        _optionHandle(terminalStdin),
        isNot(host.cliHost.terminalStdinHandle),
      );
      expect(
        _optionHandle(terminalStdout),
        isNot(host.cliHost.terminalStdoutHandle),
      );
      expect(
        _optionHandle(terminalStderr),
        isNot(host.cliHost.terminalStderrHandle),
      );
      expect(
        host.streamsHost.table.contains(_optionHandle(terminalStdin)!),
        isTrue,
      );
      expect(
        host.streamsHost.table.contains(_optionHandle(terminalStdout)!),
        isTrue,
      );
      expect(
        host.streamsHost.table.contains(_optionHandle(terminalStderr)!),
        isTrue,
      );
      expect(
        host.standardImports,
        contains('wasi:http/outgoing-handler@0.2.0.handle'),
      );
    });

    test('reports unsupported Dart VM TCP bind without fake state', () {
      if (!hasDartIoRuntime) {
        markTestSkipped('requires dart:io sockets');
        return;
      }
      const source = '''
package wasi-testsuite:test;

world sockets-test {
  include wasi:sockets/imports@0.2.0;
  include wasi:io/imports@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final sockets = WASIPreview2NativeSocketsHost();
      final host = WASIPreview2ComponentHost(socketsHost: sockets);
      final program = host.bindWitWorld(document, worldName: 'sockets-test');
      final network =
          program.invokeImport(
                'wasi:sockets/instance-network@0.2.0.instance-network',
                const [],
              )
              as int;
      final socket = _resultHandle(
        _resultOk(
          program.invokeImport(
                'wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket',
                [_enumValue('ipv4')],
              )
              as ComponentValueData,
        ),
      );

      final bind =
          program.invokeImport('wasi:sockets/tcp@0.2.0.tcp-socket.start-bind', [
                socket,
                network,
                _ipv4SocketAddressValue(port: 0),
              ])
              as ComponentValueData;

      expect(_resultErrorLabel(bind), 'not-supported');
      expect(sockets.streamsHost, same(host.streamsHost));
    });

    test('binds Preview2 filesystem imports to real host files on Dart VM', () {
      if (!hasDartIoRuntime) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      final temp = createHostTemp('wasd_p2_host_fs_');
      if (temp == null) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      addTearDown(temp.delete);
      temp.writeFile('note.txt', 'hello');

      const source = '''
package wasi-testsuite:test;

world filesystem-test {
  include wasi:filesystem/imports@0.2.0;
  include wasi:io/imports@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final filesystem = WASIPreview2NativeFilesystemHost(
        preopens: {'/': temp.path},
        canMutate: true,
      );
      final host = WASIPreview2ComponentHost(filesystemHost: filesystem);
      final program = host.bindWitWorld(document, worldName: 'filesystem-test');
      final directories =
          program.invokeImport(
                'wasi:filesystem/preopens@0.2.0.get-directories',
                const [],
              )
              as ComponentValueData;
      final root = _preopenHandle(directories, '/');
      final opened =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'note.txt',
                  _flagsValue(const <String>[]),
                  _flagsValue(const <String>[
                    'read',
                    'write',
                    'file-integrity-sync',
                  ]),
                ],
              )
              as ComponentValueData;
      final file = _resultHandle(_resultOk(opened));
      final descriptorFlags =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.get-flags',
                [file],
              )
              as ComponentValueData;
      final read =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.read-via-stream',
                [file, BigInt.one],
              )
              as ComponentValueData;
      final input = _resultHandle(_resultOk(read));
      final inputBytes =
          program.invokeImport('wasi:io/streams@0.2.0.input-stream.read', [
                input,
                BigInt.from(8),
              ])
              as ComponentValueData;
      final write =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.write-via-stream',
                [file, BigInt.from(1)],
              )
              as ComponentValueData;
      final output = _resultHandle(_resultOk(write));

      program.invokeImport('wasi:io/streams@0.2.0.output-stream.check-write', [
        output,
      ]);
      _expectUnitOk(
        program.invokeImport('wasi:io/streams@0.2.0.output-stream.write', [
              output,
              _u8ListValue([88, 89]),
            ])
            as ComponentValueData,
      );
      _expectUnitOk(
        program.invokeImport(
              'wasi:filesystem/types@0.2.0.descriptor.sync-data',
              [file],
            )
            as ComponentValueData,
      );
      _expectUnitOk(
        program.invokeImport('wasi:filesystem/types@0.2.0.descriptor.sync', [
              file,
            ])
            as ComponentValueData,
      );

      expect(_u8List(_resultOk(inputBytes)), [101, 108, 108, 111]);
      expect(_resultOk(descriptorFlags).labels, [
        'read',
        'write',
        'file-integrity-sync',
      ]);
      expect(temp.readFile('note.txt'), 'hXYlo');
      filesystem.table.dropNamed('wasi:io/streams@0.2.0.input-stream', input);
      filesystem.table.dropNamed('wasi:io/streams@0.2.0.output-stream', output);
      filesystem.table.dropNamed(
        'wasi:filesystem/types@0.2.0.descriptor',
        file,
      );
      expect(host.filesystemHost, same(filesystem));
      expect(
        host.standardImports,
        contains('wasi:filesystem/types@0.2.0.descriptor.open-at'),
      );
    });

    test('mutates Preview2 filesystem real host files on Dart VM', () {
      if (!hasDartIoRuntime) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      final temp = createHostTemp('wasd_p2_host_mutate_');
      if (temp == null) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      addTearDown(temp.delete);
      temp.writeFile('note.txt', 'hello');

      const source = '''
package wasi-testsuite:test;

world filesystem-test {
  include wasi:filesystem/imports@0.2.0;
  include wasi:io/imports@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview2ComponentHost(
        filesystemHost: WASIPreview2NativeFilesystemHost(
          preopens: {'/': temp.path},
          canMutate: true,
        ),
      );
      final program = host.bindWitWorld(document, worldName: 'filesystem-test');
      final directories =
          program.invokeImport(
                'wasi:filesystem/preopens@0.2.0.get-directories',
                const [],
              )
              as ComponentValueData;
      final root = _preopenHandle(directories, '/');
      final opened =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'note.txt',
                  _flagsValue(const <String>[]),
                  _flagsValue(const <String>['read', 'write']),
                ],
              )
              as ComponentValueData;
      final file = _resultHandle(_resultOk(opened));

      final write =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.write-via-stream',
                [file, BigInt.from(1)],
              )
              as ComponentValueData;
      final output = _resultHandle(_resultOk(write));
      program.invokeImport('wasi:io/streams@0.2.0.output-stream.check-write', [
        output,
      ]);
      _expectUnitOk(
        program.invokeImport('wasi:io/streams@0.2.0.output-stream.write', [
              output,
              _u8ListValue([88, 89]),
            ])
            as ComponentValueData,
      );
      expect(temp.readFile('note.txt'), 'hXYlo');

      final append =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.append-via-stream',
                [file],
              )
              as ComponentValueData;
      final appendOutput = _resultHandle(_resultOk(append));
      program.invokeImport('wasi:io/streams@0.2.0.output-stream.check-write', [
        appendOutput,
      ]);
      _expectUnitOk(
        program.invokeImport('wasi:io/streams@0.2.0.output-stream.write', [
              appendOutput,
              _u8ListValue([33]),
            ])
            as ComponentValueData,
      );
      expect(temp.readFile('note.txt'), 'hXYlo!');

      _expectUnitOk(
        program.invokeImport(
              'wasi:filesystem/types@0.2.0.descriptor.set-size',
              [file, BigInt.from(3)],
            )
            as ComponentValueData,
      );
      expect(temp.readFile('note.txt'), 'hXY');

      _expectUnitOk(
        program.invokeImport(
              'wasi:filesystem/types@0.2.0.descriptor.create-directory-at',
              [root, 'created'],
            )
            as ComponentValueData,
      );
      expect(temp.directoryExists('created'), isTrue);

      final created =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'created.txt',
                  _flagsValue(const <String>['create']),
                  _flagsValue(const <String>['read', 'write']),
                ],
              )
              as ComponentValueData;
      final createdFile = _resultHandle(_resultOk(created));
      final createdWrite =
          program.invokeImport('wasi:filesystem/types@0.2.0.descriptor.write', [
                createdFile,
                _u8ListValue([110, 101, 119]),
                BigInt.zero,
              ])
              as ComponentValueData;
      expect(_integerBigInt(_resultOk(createdWrite).integer), BigInt.from(3));
      expect(temp.readFile('created.txt'), 'new');
      final table = host.filesystemHost.table;
      table.dropNamed('wasi:io/streams@0.2.0.output-stream', output);
      table.dropNamed('wasi:io/streams@0.2.0.output-stream', appendOutput);
      table.dropNamed('wasi:filesystem/types@0.2.0.descriptor', file);
      table.dropNamed('wasi:filesystem/types@0.2.0.descriptor', createdFile);

      _expectUnitOk(
        program.invokeImport(
              'wasi:filesystem/types@0.2.0.descriptor.unlink-file-at',
              [root, 'note.txt'],
            )
            as ComponentValueData,
      );
      expect(temp.fileExists('note.txt'), isFalse);

      _expectUnitOk(
        program.invokeImport(
              'wasi:filesystem/types@0.2.0.descriptor.unlink-file-at',
              [root, 'created.txt'],
            )
            as ComponentValueData,
      );
      expect(temp.fileExists('created.txt'), isFalse);

      _expectUnitOk(
        program.invokeImport(
              'wasi:filesystem/types@0.2.0.descriptor.remove-directory-at',
              [root, 'created'],
            )
            as ComponentValueData,
      );
      expect(temp.directoryExists('created'), isFalse);
    });

    test('sets Preview2 filesystem real host timestamps on Dart VM', () {
      if (!hasDartIoRuntime) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      final temp = createHostTemp('wasd_p2_host_times_');
      if (temp == null) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      addTearDown(temp.delete);
      temp.writeFile('timed.txt', 'time');
      temp.createDirectory('timed-dir');

      const source = '''
package wasi-testsuite:test;

world filesystem-test {
  include wasi:filesystem/imports@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview2ComponentHost(
        filesystemHost: WASIPreview2NativeFilesystemHost(
          preopens: {'/': temp.path},
          canMutate: true,
        ),
      );
      final program = host.bindWitWorld(document, worldName: 'filesystem-test');
      final directories =
          program.invokeImport(
                'wasi:filesystem/preopens@0.2.0.get-directories',
                const [],
              )
              as ComponentValueData;
      final root = _preopenHandle(directories, '/');
      final opened =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'timed.txt',
                  _flagsValue(const <String>[]),
                  _flagsValue(const <String>['read', 'write']),
                ],
              )
              as ComponentValueData;
      final file = _resultHandle(_resultOk(opened));
      addTearDown(
        () => host.filesystemHost.table.dropNamed(
          'wasi:filesystem/types@0.2.0.descriptor',
          file,
        ),
      );

      final fileAccess = _timestampNanos(1700000000, 123000000);
      final fileModification = _timestampNanos(1700000001, 456000000);
      _expectUnitOk(
        program.invokeImport(
              'wasi:filesystem/types@0.2.0.descriptor.set-times',
              [
                file,
                _timestampValue(1700000000, 123000000),
                _timestampValue(1700000001, 456000000),
              ],
            )
            as ComponentValueData,
      );
      expect(temp.fileTimes('timed.txt'), (
        accessTimeNanos: fileAccess,
        modificationTimeNanos: fileModification,
      ));
      final fileStat =
          program.invokeImport('wasi:filesystem/types@0.2.0.descriptor.stat', [
                file,
              ])
              as ComponentValueData;
      expect(_descriptorAccessTimeNanos(_resultOk(fileStat)), fileAccess);
      expect(
        _descriptorModificationTimeNanos(_resultOk(fileStat)),
        fileModification,
      );

      final directoryAccess = _timestampNanos(1700000002, 111000000);
      final directoryModification = _timestampNanos(1700000003, 333000000);
      _expectUnitOk(
        program.invokeImport(
              'wasi:filesystem/types@0.2.0.descriptor.set-times-at',
              [
                root,
                _flagsValue(const <String>[]),
                'timed-dir',
                _timestampValue(1700000002, 111000000),
                _timestampValue(1700000003, 333000000),
              ],
            )
            as ComponentValueData,
      );
      expect(temp.directoryTimes('timed-dir'), (
        accessTimeNanos: directoryAccess,
        modificationTimeNanos: directoryModification,
      ));
      final directoryStat =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.stat-at',
                [root, _flagsValue(const <String>[]), 'timed-dir'],
              )
              as ComponentValueData;
      expect(
        _descriptorAccessTimeNanos(_resultOk(directoryStat)),
        directoryAccess,
      );
      expect(
        _descriptorModificationTimeNanos(_resultOk(directoryStat)),
        directoryModification,
      );
    });

    test('links and renames Preview2 filesystem real host paths', () {
      if (!hasDartIoRuntime) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      final temp = createHostTemp('wasd_p2_host_links_');
      if (temp == null) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      addTearDown(temp.delete);
      temp.writeFile('source.txt', 'source');

      const source = '''
package wasi-testsuite:test;

world filesystem-test {
  include wasi:filesystem/imports@0.2.0;
  include wasi:io/imports@0.2.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview2ComponentHost(
        filesystemHost: WASIPreview2NativeFilesystemHost(
          preopens: {'/': temp.path},
          canMutate: true,
        ),
      );
      final program = host.bindWitWorld(document, worldName: 'filesystem-test');
      final directories =
          program.invokeImport(
                'wasi:filesystem/preopens@0.2.0.get-directories',
                const [],
              )
              as ComponentValueData;
      final root = _preopenHandle(directories, '/');

      _expectUnitOk(
        program.invokeImport('wasi:filesystem/types@0.2.0.descriptor.link-at', [
              root,
              _flagsValue(const <String>[]),
              'source.txt',
              root,
              'hard.txt',
            ])
            as ComponentValueData,
      );
      expect(temp.readFile('hard.txt'), 'source');

      final sourceFile =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'source.txt',
                  _flagsValue(const <String>[]),
                  _flagsValue(const <String>['read']),
                ],
              )
              as ComponentValueData;
      final hardFile =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'hard.txt',
                  _flagsValue(const <String>[]),
                  _flagsValue(const <String>['read', 'write']),
                ],
              )
              as ComponentValueData;
      expect(
        program.invokeImport(
          'wasi:filesystem/types@0.2.0.descriptor.is-same-object',
          [
            _resultHandle(_resultOk(sourceFile)),
            _resultHandle(_resultOk(hardFile)),
          ],
        ),
        isTrue,
      );

      temp.writeFile('source.txt', 'changed');
      expect(temp.readFile('hard.txt'), 'changed');

      const descriptorType = 'wasi:filesystem/types@0.2.0.descriptor';
      const streams = 'wasi:io/streams@0.2.0';
      final table = host.filesystemHost.table;
      final hardHandle = _resultHandle(_resultOk(hardFile));
      table.dropNamed(descriptorType, _resultHandle(_resultOk(sourceFile)));
      // Windows may disallow renaming a file that is still in use.
      final posix = temp.path.startsWith('/');
      if (!posix) table.dropNamed(descriptorType, hardHandle);

      _expectUnitOk(
        program.invokeImport(
              'wasi:filesystem/types@0.2.0.descriptor.rename-at',
              [root, 'hard.txt', root, 'renamed.txt'],
            )
            as ComponentValueData,
      );
      expect(temp.fileExists('hard.txt'), isFalse);
      expect(temp.readFile('renamed.txt'), 'changed');

      // Windows symlink creation may require elevated privileges, and link
      // sizes do not have the POSIX byte-length contract checked below.
      if (!posix) return;

      // The original descriptor and its streams must survive path reuse.
      temp.writeFile('hard.txt', 'replacement');
      ComponentValueData invoke(String name, List<Object?> args) =>
          _resultOk(program.invokeImport(name, args) as ComponentValueData);
      final read = invoke('$descriptorType.read', [
        hardHandle,
        BigInt.from(3),
        BigInt.one,
      ]);
      expect(_u8List(read.items.first), 'han'.codeUnits);
      final input = _resultHandle(
        invoke('$descriptorType.read-via-stream', [hardHandle, BigInt.zero]),
      );
      final output = _resultHandle(
        invoke('$descriptorType.write-via-stream', [hardHandle, BigInt.zero]),
      );
      table.dropNamed(descriptorType, hardHandle);
      invoke('$streams.output-stream.check-write', [output]);
      _expectUnitOk(
        program.invokeImport('$streams.output-stream.write', [
              output,
              _u8ListValue([88]),
            ])
            as ComponentValueData,
      );
      table.dropNamed('$streams.output-stream', output);
      expect(temp.readFile('renamed.txt'), 'Xhanged');
      expect(temp.readFile('hard.txt'), 'replacement');
      expect(
        _u8List(invoke('$streams.input-stream.read', [input, BigInt.from(2)])),
        'Xh'.codeUnits,
      );
      table.dropNamed('$streams.input-stream', input);

      _expectUnitOk(
        program.invokeImport(
              'wasi:filesystem/types@0.2.0.descriptor.symlink-at',
              [root, 'source.txt', 'link.txt'],
            )
            as ComponentValueData,
      );
      expect(temp.symlinkExists('link.txt'), isTrue);
      expect(temp.readLink('link.txt'), 'source.txt');
      temp.createSymlink('目标', 'dangling.txt');

      final readlink =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.readlink-at',
                [root, 'link.txt'],
              )
              as ComponentValueData;
      expect(_resultOk(readlink).string, 'source.txt');
      final danglingReadlink =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.readlink-at',
                [root, 'dangling.txt'],
              )
              as ComponentValueData;
      expect(_resultOk(danglingReadlink).string, '目标');

      final linkStat =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.stat-at',
                [root, _flagsValue(const <String>[]), 'link.txt'],
              )
              as ComponentValueData;
      final danglingStat =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.stat-at',
                [root, _flagsValue(const <String>[]), 'dangling.txt'],
              )
              as ComponentValueData;
      expect(_descriptorSize(_resultOk(linkStat)), BigInt.from(10));
      expect(_descriptorSize(_resultOk(danglingStat)), BigInt.from(6));

      final link = _resultHandle(
        _resultOk(
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'link.txt',
                  _flagsValue(const <String>[]),
                  _flagsValue(const <String>['read']),
                ],
              )
              as ComponentValueData,
        ),
      );
      final followed = _resultHandle(
        _resultOk(
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>['symlink-follow']),
                  'link.txt',
                  _flagsValue(const <String>[]),
                  _flagsValue(const <String>['read']),
                ],
              )
              as ComponentValueData,
        ),
      );
      final linkType =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.get-type',
                [link],
              )
              as ComponentValueData;
      final followedType =
          program.invokeImport(
                'wasi:filesystem/types@0.2.0.descriptor.get-type',
                [followed],
              )
              as ComponentValueData;
      final followedRead =
          program.invokeImport('wasi:filesystem/types@0.2.0.descriptor.read', [
                followed,
                BigInt.from(16),
                BigInt.zero,
              ])
              as ComponentValueData;

      expect(_caseLabel(_resultOk(linkType)), 'symbolic-link');
      expect(_caseLabel(_resultOk(followedType)), 'regular-file');
      expect(_u8List(_resultOk(followedRead).items[0]), 'Xhanged'.codeUnits);
      table.dropNamed(descriptorType, followed);
      table.dropNamed(descriptorType, link);
    });

    test('binds standard Preview3 clocks imports from public API', () {
      const source = '''
package wasi-testsuite:test;

world clocks-test {
  include wasi:clocks/imports@0.3.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview3ComponentHost();
      final program = host.bindWitWorld(document, worldName: 'clocks-test');
      final now = program.invokeImport(
        'wasi:clocks/monotonic-clock@0.3.0.now',
        const [],
      );

      expect(now, isA<BigInt>());
      expect(
        host.standardImports,
        contains('wasi:clocks/system-clock@0.3.0.now'),
      );
    });

    test('binds standard Preview3 CLI imports from public API', () {
      const source = '''
package wasi-testsuite:test;

world cli-test {
  include wasi:cli/imports@0.3.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview3ComponentHost(
        args: const <String>['cli-env.wasm', 'a'],
        env: const <String, String>{'foo': 'bar'},
        stdinData: const <int>[65],
      );
      final program = host.bindWitWorld(document, worldName: 'cli-test');
      final args =
          program.invokeImport(
                'wasi:cli/environment@0.3.0.get-arguments',
                const [],
              )
              as ComponentValueData;

      expect(args.kind, ComponentValueDataKind.list);
      expect(args.items.map((item) => item.string), ['cli-env.wasm', 'a']);
      expect(
        host.standardImports,
        contains('wasi:cli/stdin@0.3.0.read-via-stream'),
      );
      expect(host.cliHost.stdinData, [65]);
    });

    test('binds standard Preview3 filesystem imports from public API', () {
      const source = '''
package wasi-testsuite:test;

world filesystem-test {
  import wasi:filesystem/preopens@0.3.0;
}
''';
      final document = WitDocument.parse(source);
      final filesystem = WASIPreview3FilesystemHost(
        preopens: {
          '/': WASIFilesystemDirectory(
            entries: [
              WASIFilesystemDirectoryEntry.regularFile(
                'config.json',
                bytes: const [123, 125],
              ),
            ],
          ),
        },
      );
      final host = WASIPreview3ComponentHost(filesystemHost: filesystem);
      final program = host.bindWitWorld(document, worldName: 'filesystem-test');
      final directories =
          program.invokeImport(
                'wasi:filesystem/preopens@0.3.0.get-directories',
                const [],
              )
              as ComponentValueData;

      expect(directories.kind, ComponentValueDataKind.list);
      expect(directories.items, hasLength(1));
      expect(directories.items.single.items[1].string, '/');
      expect(
        host.standardImports,
        contains('wasi:filesystem/types@0.3.0.descriptor.stat'),
      );
      expect(host.filesystemHost, same(filesystem));
    });

    test(
      'binds Preview3 filesystem imports to real host files on Dart VM',
      () async {
        if (!hasDartIoRuntime) {
          markTestSkipped('requires dart:io host filesystem access');
          return;
        }
        final temp = createHostTemp('wasd_p3_host_fs_');
        if (temp == null) {
          markTestSkipped('requires dart:io host filesystem access');
          return;
        }
        addTearDown(temp.delete);
        temp.writeFile('hello.txt', 'hello');
        temp.createDirectory('etc');
        temp.writeFile('etc/config.txt', 'cfg');

        const source = '''
package wasi-testsuite:test;

world filesystem-test {
  include wasi:filesystem/imports@0.3.0;
}
''';
        final document = WitDocument.parse(source);
        final host = WASIPreview3ComponentHost(
          filesystemHost: WASIPreview3NativeFilesystemHost(
            preopens: {'/': temp.path},
          ),
        );
        final program = host.bindWitWorld(
          document,
          worldName: 'filesystem-test',
        );
        final directories =
            program.invokeImport(
                  'wasi:filesystem/preopens@0.3.0.get-directories',
                  const [],
                )
                as ComponentValueData;
        final root = _preopenHandle(directories, '/');
        final directoryRead =
            program.invokeImport(
                  'wasi:filesystem/types@0.3.0.descriptor.read-directory',
                  [root],
                )
                as List<Object?>;
        final entries = directoryRead[0] as ComponentStream<ComponentValueData>;
        final opened =
            await program.invokeImportAsync(
                  'wasi:filesystem/types@0.3.0.descriptor.open-at',
                  [
                    root,
                    _flagsValue(const <String>[]),
                    'hello.txt',
                    _flagsValue(const <String>[]),
                    _flagsValue(const <String>['read']),
                  ],
                )
                as ComponentValueData;

        expect(
          entries.readable.read(8).map(_directoryEntryName),
          containsAll(<String>['hello.txt', 'etc']),
        );

        final file = _resultHandle(_resultOk(opened));
        final fileRead =
            program.invokeImport(
                  'wasi:filesystem/types@0.3.0.descriptor.read-via-stream',
                  [file, BigInt.from(1)],
                )
                as List<Object?>;
        final fileStream = fileRead[0] as ComponentStream<int>;

        expect(fileStream.readable.read(8), [101, 108, 108, 111]);
      },
    );

    test('mutates Preview3 filesystem real host files on Dart VM', () async {
      if (!hasDartIoRuntime) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      final temp = createHostTemp('wasd_p3_host_mutate_');
      if (temp == null) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      addTearDown(temp.delete);
      temp.writeFile('note.txt', 'hello');

      const source = '''
package wasi-testsuite:test;

world filesystem-test {
  include wasi:filesystem/imports@0.3.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview3ComponentHost(
        filesystemHost: WASIPreview3NativeFilesystemHost(
          preopens: {'/': temp.path},
          canMutate: true,
        ),
      );
      final program = host.bindWitWorld(document, worldName: 'filesystem-test');
      final directories =
          program.invokeImport(
                'wasi:filesystem/preopens@0.3.0.get-directories',
                const [],
              )
              as ComponentValueData;
      final root = _preopenHandle(directories, '/');
      final opened =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'note.txt',
                  _flagsValue(const <String>[]),
                  _flagsValue(const <String>['read', 'write']),
                ],
              )
              as ComponentValueData;
      final file = _resultHandle(_resultOk(opened));

      final patch = ComponentStream<int>('p3-file-write');
      patch.writable.writeAll(<int>[88, 89]);
      patch.writable.close();
      final writeResult =
          program.invokeImport(
                'wasi:filesystem/types@0.3.0.descriptor.write-via-stream',
                [file, patch, BigInt.from(1)],
              )
              as ComponentFuture<ComponentValueData>;
      _expectUnitOk(await writeResult.readable.readWhenReady());
      expect(temp.readFile('note.txt'), 'hXYlo');

      final append = ComponentStream<int>('p3-file-append');
      append.writable.write(33);
      append.writable.close();
      final appendResult =
          program.invokeImport(
                'wasi:filesystem/types@0.3.0.descriptor.append-via-stream',
                [file, append],
              )
              as ComponentFuture<ComponentValueData>;
      _expectUnitOk(await appendResult.readable.readWhenReady());
      expect(temp.readFile('note.txt'), 'hXYlo!');

      final resize =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.set-size',
                [file, BigInt.from(3)],
              )
              as ComponentValueData;
      _expectUnitOk(resize);
      expect(temp.readFile('note.txt'), 'hXY');

      final mkdir =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.create-directory-at',
                [root, 'created'],
              )
              as ComponentValueData;
      _expectUnitOk(mkdir);
      expect(temp.directoryExists('created'), isTrue);

      final created =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'created.txt',
                  _flagsValue(const <String>['create']),
                  _flagsValue(const <String>['read', 'write']),
                ],
              )
              as ComponentValueData;
      final createdFile = _resultHandle(_resultOk(created));
      final createdBytes = ComponentStream<int>('p3-created-file-write');
      createdBytes.writable.writeAll(<int>[110, 101, 119]);
      createdBytes.writable.close();
      final createWriteResult =
          program.invokeImport(
                'wasi:filesystem/types@0.3.0.descriptor.write-via-stream',
                [createdFile, createdBytes, BigInt.zero],
              )
              as ComponentFuture<ComponentValueData>;
      _expectUnitOk(await createWriteResult.readable.readWhenReady());
      expect(temp.readFile('created.txt'), 'new');

      const descriptor = 'wasi:filesystem/types@0.3.0.descriptor';
      host.componentHost.table.dropNamed(descriptor, file);
      host.componentHost.table.dropNamed(descriptor, createdFile);

      final unlink =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.unlink-file-at',
                [root, 'note.txt'],
              )
              as ComponentValueData;
      _expectUnitOk(unlink);
      expect(temp.fileExists('note.txt'), isFalse);

      final unlinkCreated =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.unlink-file-at',
                [root, 'created.txt'],
              )
              as ComponentValueData;
      _expectUnitOk(unlinkCreated);
      expect(temp.fileExists('created.txt'), isFalse);

      final rmdir =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.remove-directory-at',
                [root, 'created'],
              )
              as ComponentValueData;
      _expectUnitOk(rmdir);
      expect(temp.directoryExists('created'), isFalse);
    });

    test('sets Preview3 filesystem real host timestamps on Dart VM', () async {
      if (!hasDartIoRuntime) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      final temp = createHostTemp('wasd_p3_host_times_');
      if (temp == null) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      addTearDown(temp.delete);
      temp.writeFile('timed.txt', 'time');
      temp.createDirectory('timed-dir');

      const source = '''
package wasi-testsuite:test;

world filesystem-test {
  include wasi:filesystem/imports@0.3.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview3ComponentHost(
        filesystemHost: WASIPreview3NativeFilesystemHost(
          preopens: {'/': temp.path},
          canMutate: true,
        ),
      );
      final program = host.bindWitWorld(document, worldName: 'filesystem-test');
      final directories =
          program.invokeImport(
                'wasi:filesystem/preopens@0.3.0.get-directories',
                const [],
              )
              as ComponentValueData;
      final root = _preopenHandle(directories, '/');
      final opened =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'timed.txt',
                  _flagsValue(const <String>[]),
                  _flagsValue(const <String>['read', 'write']),
                ],
              )
              as ComponentValueData;
      final file = _resultHandle(_resultOk(opened));

      final fileAccess = _timestampNanos(1700000000, 123000000);
      final fileModification = _timestampNanos(1700000001, 456000000);
      final fileTimes =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.set-times',
                [
                  file,
                  _timestampValue(1700000000, 123000000),
                  _timestampValue(1700000001, 456000000),
                ],
              )
              as ComponentValueData;
      _expectUnitOk(fileTimes);
      expect(temp.fileTimes('timed.txt'), (
        accessTimeNanos: fileAccess,
        modificationTimeNanos: fileModification,
      ));
      final fileStat =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.stat',
                [file],
              )
              as ComponentValueData;
      expect(_descriptorAccessTimeNanos(_resultOk(fileStat)), fileAccess);
      expect(
        _descriptorModificationTimeNanos(_resultOk(fileStat)),
        fileModification,
      );

      final directoryAccess = _timestampNanos(1700000002, 111000000);
      final directoryModification = _timestampNanos(1700000003, 333000000);
      final directoryTimes =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.set-times-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'timed-dir',
                  _timestampValue(1700000002, 111000000),
                  _timestampValue(1700000003, 333000000),
                ],
              )
              as ComponentValueData;
      _expectUnitOk(directoryTimes);
      expect(temp.directoryTimes('timed-dir'), (
        accessTimeNanos: directoryAccess,
        modificationTimeNanos: directoryModification,
      ));
      final directoryStat =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.stat-at',
                [root, _flagsValue(const <String>[]), 'timed-dir'],
              )
              as ComponentValueData;
      expect(
        _descriptorAccessTimeNanos(_resultOk(directoryStat)),
        directoryAccess,
      );
      expect(
        _descriptorModificationTimeNanos(_resultOk(directoryStat)),
        directoryModification,
      );
    });

    test('links and renames Preview3 filesystem real host paths', () async {
      if (!hasDartIoRuntime) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      final temp = createHostTemp('wasd_p3_host_links_');
      if (temp == null) {
        markTestSkipped('requires dart:io host filesystem access');
        return;
      }
      addTearDown(temp.delete);
      temp.writeFile('source.txt', 'source');

      const source = '''
package wasi-testsuite:test;

world filesystem-test {
  include wasi:filesystem/imports@0.3.0;
}
''';
      final document = WitDocument.parse(source);
      final host = WASIPreview3ComponentHost(
        filesystemHost: WASIPreview3NativeFilesystemHost(
          preopens: {'/': temp.path},
          canMutate: true,
        ),
      );
      final program = host.bindWitWorld(document, worldName: 'filesystem-test');
      final directories =
          program.invokeImport(
                'wasi:filesystem/preopens@0.3.0.get-directories',
                const [],
              )
              as ComponentValueData;
      final root = _preopenHandle(directories, '/');

      final link =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.link-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'source.txt',
                  root,
                  'hard.txt',
                ],
              )
              as ComponentValueData;
      _expectUnitOk(link);
      expect(temp.readFile('hard.txt'), 'source');

      final sourceFile =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'source.txt',
                  _flagsValue(const <String>[]),
                  _flagsValue(const <String>['read']),
                ],
              )
              as ComponentValueData;
      final hardFile =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.open-at',
                [
                  root,
                  _flagsValue(const <String>[]),
                  'hard.txt',
                  _flagsValue(const <String>[]),
                  _flagsValue(const <String>['read']),
                ],
              )
              as ComponentValueData;
      expect(
        await program.invokeImportAsync(
          'wasi:filesystem/types@0.3.0.descriptor.is-same-object',
          [
            _resultHandle(_resultOk(sourceFile)),
            _resultHandle(_resultOk(hardFile)),
          ],
        ),
        isTrue,
      );

      temp.writeFile('source.txt', 'changed');
      expect(temp.readFile('hard.txt'), 'changed');

      final rename =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.rename-at',
                [root, 'hard.txt', root, 'renamed.txt'],
              )
              as ComponentValueData;
      _expectUnitOk(rename);
      expect(temp.fileExists('hard.txt'), isFalse);
      expect(temp.readFile('renamed.txt'), 'changed');

      final symlink =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.symlink-at',
                [root, 'source.txt', 'link.txt'],
              )
              as ComponentValueData;
      _expectUnitOk(symlink);
      expect(temp.symlinkExists('link.txt'), isTrue);
      expect(temp.readLink('link.txt'), 'source.txt');

      final readlink =
          await program.invokeImportAsync(
                'wasi:filesystem/types@0.3.0.descriptor.readlink-at',
                [root, 'link.txt'],
              )
              as ComponentValueData;
      expect(_resultOk(readlink).string, 'source.txt');

      final directoryRead =
          program.invokeImport(
                'wasi:filesystem/types@0.3.0.descriptor.read-directory',
                [root],
              )
              as List<Object?>;
      final entries = directoryRead[0] as ComponentStream<ComponentValueData>;
      expect(
        entries.readable.read(8).map(_directoryEntryName),
        containsAll(<String>['source.txt', 'renamed.txt', 'link.txt']),
      );
    });
  });
}

int _preopenHandle(ComponentValueData value, String path) {
  for (final item in value.items) {
    if (item.items.length == 2 && item.items[1].string == path) {
      return _resultHandle(item.items[0]);
    }
  }
  throw StateError('missing preopen $path');
}

ComponentValueData _resultOk(ComponentValueData value) {
  final associated = value.associatedValue;
  if (value.kind != ComponentValueDataKind.result ||
      !(value.isOk ?? value.index == 0 || value.label == 'ok') ||
      associated == null) {
    throw StateError('expected ok result');
  }
  return associated;
}

int _resultHandle(ComponentValueData value) {
  final integer = value.integer;
  if (integer is int) {
    return integer;
  }
  if (integer is BigInt) {
    return integer.toInt();
  }
  throw StateError('expected resource handle');
}

int? _optionHandle(ComponentValueData value) {
  if (value.kind != ComponentValueDataKind.option) {
    throw StateError('expected option<resource>');
  }
  final isSome = value.isSome ?? value.index == 1 || value.label == 'some';
  if (!isSome) {
    return null;
  }
  final associated = value.associatedValue;
  if (associated == null) {
    throw StateError('expected option resource payload');
  }
  return _resultHandle(associated);
}

String _resultErrorLabel(ComponentValueData value) {
  if (value.kind != ComponentValueDataKind.result ||
      (value.isOk ?? value.index == 0 || value.label == 'ok') ||
      value.associatedValue == null) {
    throw StateError('expected error result');
  }
  return _caseLabel(value.associatedValue!);
}

String _caseLabel(ComponentValueData value) {
  if (value.kind != ComponentValueDataKind.variant &&
      value.kind != ComponentValueDataKind.enumeration) {
    throw StateError('expected case value');
  }
  return value.label ?? 'case-${value.index}';
}

String? _optionIpAddressLabel(ComponentValueData value) {
  if (value.kind != ComponentValueDataKind.option) {
    throw StateError('expected option<ip-address>');
  }
  if (!(value.isSome ?? value.index == 1 || value.label == 'some')) {
    return null;
  }
  final associated = value.associatedValue;
  if (associated == null) {
    throw StateError('expected ip-address payload');
  }
  return _caseLabel(associated);
}

List<int> _u8List(ComponentValueData value) {
  if (value.kind != ComponentValueDataKind.list) {
    throw StateError('expected list<u8>');
  }
  return [
    for (final item in value.items)
      if (item.kind == ComponentValueDataKind.integer)
        item.integer as int
      else
        throw StateError('expected u8 item'),
  ];
}

ComponentValueData _u8ListValue(List<int> bytes) {
  return ComponentValueData(
    kind: ComponentValueDataKind.list,
    rawBytes: Uint8List(0),
    items: [
      for (final byte in bytes)
        ComponentValueData(
          kind: ComponentValueDataKind.integer,
          rawBytes: Uint8List(0),
          integer: byte,
        ),
    ],
  );
}

ComponentValueData _enumValue(String label) {
  return ComponentValueData(
    kind: ComponentValueDataKind.enumeration,
    rawBytes: Uint8List(0),
    label: label,
  );
}

ComponentValueData _noneValue() {
  return ComponentValueData(
    kind: ComponentValueDataKind.option,
    rawBytes: Uint8List(0),
    index: 0,
    label: 'none',
  );
}

void _expectUnitOk(ComponentValueData value) {
  if (value.kind != ComponentValueDataKind.result ||
      !(value.isOk ?? value.index == 0 || value.label == 'ok')) {
    throw StateError('expected ok result');
  }
}

ComponentValueData _ipv4SocketAddressValue({
  required int port,
  int a = 127,
  int b = 0,
  int c = 0,
  int d = 1,
}) {
  return _variantValue(
    'ipv4',
    _recordValue([
      _integerValue(port),
      _tupleValue([
        _integerValue(a),
        _integerValue(b),
        _integerValue(c),
        _integerValue(d),
      ]),
    ]),
  );
}

ComponentValueData _variantValue(
  String label, [
  ComponentValueData? associatedValue,
]) {
  return ComponentValueData(
    kind: ComponentValueDataKind.variant,
    rawBytes: Uint8List(0),
    index: label == 'ipv6' ? 1 : 0,
    label: label,
    associatedValue: associatedValue,
  );
}

ComponentValueData _recordValue(List<ComponentValueData> items) {
  return ComponentValueData(
    kind: ComponentValueDataKind.record,
    rawBytes: Uint8List(0),
    items: items,
  );
}

ComponentValueData _tupleValue(List<ComponentValueData> items) {
  return ComponentValueData(
    kind: ComponentValueDataKind.tuple,
    rawBytes: Uint8List(0),
    items: items,
  );
}

ComponentValueData _integerValue(Object value) {
  return ComponentValueData(
    kind: ComponentValueDataKind.integer,
    rawBytes: Uint8List(0),
    integer: value,
  );
}

int _descriptorAccessTimeNanos(ComponentValueData value) {
  return _descriptorTimestampNanos(value, 3);
}

BigInt _descriptorSize(ComponentValueData value) {
  if (value.kind != ComponentValueDataKind.record || value.items.length != 6) {
    throw StateError('expected descriptor-stat');
  }
  final size = _integerBigInt(value.items[2].integer);
  if (size == null) {
    throw StateError('expected descriptor size');
  }
  return size;
}

int _descriptorModificationTimeNanos(ComponentValueData value) {
  return _descriptorTimestampNanos(value, 4);
}

int _descriptorTimestampNanos(ComponentValueData value, int index) {
  if (value.kind != ComponentValueDataKind.record || value.items.length != 6) {
    throw StateError('expected descriptor-stat');
  }
  final option = value.items[index];
  if (option.kind != ComponentValueDataKind.option ||
      !(option.isSome ?? option.index == 1 || option.label == 'some') ||
      option.associatedValue == null) {
    throw StateError('expected descriptor timestamp');
  }
  final instant = option.associatedValue!;
  if (instant.kind != ComponentValueDataKind.record ||
      instant.items.length != 2) {
    throw StateError('expected instant');
  }
  final seconds = _integerBigInt(instant.items[0].integer);
  final nanoseconds = _integerBigInt(instant.items[1].integer);
  if (seconds == null || nanoseconds == null) {
    throw StateError('expected instant integers');
  }
  return (seconds * BigInt.from(1000000000) + nanoseconds).toInt();
}

String _directoryEntryName(ComponentValueData value) {
  if (value.items.length != 2 ||
      value.items[1].kind != ComponentValueDataKind.string) {
    throw StateError('expected directory entry');
  }
  return value.items[1].string!;
}

ComponentValueData _flagsValue(List<String> labels) {
  return ComponentValueData(
    kind: ComponentValueDataKind.flags,
    rawBytes: Uint8List(0),
    labels: labels,
  );
}

ComponentValueData _timestampValue(int seconds, int nanoseconds) {
  return ComponentValueData(
    kind: ComponentValueDataKind.variant,
    rawBytes: Uint8List(0),
    index: 2,
    label: 'timestamp',
    associatedValue: ComponentValueData(
      kind: ComponentValueDataKind.record,
      rawBytes: Uint8List(0),
      items: [
        ComponentValueData(
          kind: ComponentValueDataKind.integer,
          rawBytes: Uint8List(0),
          integer: BigInt.from(seconds),
        ),
        ComponentValueData(
          kind: ComponentValueDataKind.integer,
          rawBytes: Uint8List(0),
          integer: nanoseconds,
        ),
      ],
    ),
  );
}

int _timestampNanos(int seconds, int nanoseconds) =>
    seconds * 1000000000 + nanoseconds;

final class _CloseTrackingPreview3HttpHost extends WASIPreview3HttpHost {
  int closeCalls = 0;

  @override
  void close({bool force = false}) {
    closeCalls++;
  }
}

BigInt? _integerBigInt(Object? integer) {
  return switch (integer) {
    BigInt() => integer,
    int() => BigInt.from(integer),
    _ => null,
  };
}

Uint8List _emptyComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
]);
