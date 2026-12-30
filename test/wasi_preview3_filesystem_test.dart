import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/src/component/async_values.dart';
import 'package:wasd/src/host/filesystem.dart';
import 'package:wasd/src/component/resource_table.dart';
import 'package:wasd/src/wasi/preview3/filesystem.dart';
import 'package:wasd/src/wasi/preview3/native/default_hosts_stub.dart'
    as portable;
import 'package:wasd/src/component/model.dart';

void main() {
  group('WASIPreview3FilesystemHost', () {
    test('reports portable preopen and mutation requirements', () {
      expect(
        () => portable.createDefaultPreview3FilesystemHost(
          preopens: const <String, String>{},
          canMutate: true,
          table: WASIComponentResourceTable(),
        ),
        throwsA(
          isA<UnsupportedError>().having(
            (error) => error.toString(),
            'message',
            contains('preopens and mutation support require dart:io'),
          ),
        ),
      );
    });

    test('enforces descriptor flags and official symlink resolution', () async {
      final directory = WASIFilesystemDirectory(
        canMutate: true,
        entries: [
          WASIFilesystemDirectoryEntry.regularFile(
            'file.txt',
            bytes: const <int>[1, 2, 3],
            canMutate: true,
          ),
          WASIFilesystemDirectoryEntry.symbolicLink(
            'link.txt',
            target: 'file.txt',
          ),
        ],
      );
      final host = WASIPreview3FilesystemHost(preopens: {'/': directory});
      final root = await _preopen(host);

      final openedWithDefaultRead = await _open(host, root, 'file.txt');
      final file = _okHandle(openedWithDefaultRead);
      final read =
          await _invoke(host, 'descriptor.read-via-stream', [file, BigInt.zero])
              as List<Object?>;
      final readStream = read[0] as WASIComponentStream<int>;
      final readResult = read[1] as WASIComponentFuture<WasmComponentValueData>;
      expect(await readStream.readable.readWhenAvailable(3), [1, 2, 3]);
      expect((await readResult.readable.readWhenReady()).isOk, isTrue);
      expect(readResult.writable.isDropped, isTrue);

      final noFollow =
          await _invoke(host, 'descriptor.stat-at', [
                root,
                _flags(),
                'link.txt',
              ])
              as WasmComponentValueData;
      final follow =
          await _invoke(host, 'descriptor.stat-at', [
                root,
                _flags('symlink-follow'),
                'link.txt',
              ])
              as WasmComponentValueData;
      expect(_statType(noFollow), 'symbolic-link');
      expect(_statType(follow), 'regular-file');

      final invalidTruncate = await _open(
        host,
        root,
        'file.txt',
        openFlags: _flags('truncate'),
      );
      expect(_errorLabel(invalidTruncate), 'invalid');

      final absoluteSymlink =
          await _invoke(host, 'descriptor.symlink-at', [
                root,
                '/outside',
                'absolute-link',
              ])
              as WasmComponentValueData;
      expect(_errorLabel(absoluteSymlink), 'not-permitted');
    });

    test('rejects moving a directory into its own subtree', () async {
      final folder = WASIFilesystemDirectory(canMutate: true);
      final directory = WASIFilesystemDirectory(
        canMutate: true,
        entries: [
          WASIFilesystemDirectoryEntry.directory('parent', directory: folder),
          WASIFilesystemDirectoryEntry.symbolicLink('alias', target: 'parent'),
        ],
      );
      final host = WASIPreview3FilesystemHost(preopens: {'/': directory});
      final root = await _preopen(host);
      final result =
          await _invoke(host, 'descriptor.rename-at', [
                root,
                'parent',
                root,
                'alias/nested',
              ])
              as WasmComponentValueData;
      expect(_errorLabel(result), 'invalid');
      expect(directory.entries.first.directory, same(folder));
      expect(folder.entries, isEmpty);
    });

    test('rename preserves one mutable regular-file backing', () async {
      final source = WASIFilesystemDirectoryEntry.regularFile(
        'source.txt',
        bytes: const <int>[1, 2, 3],
        canMutate: true,
      );
      final directory = WASIFilesystemDirectory(
        canMutate: true,
        entries: [source],
      );
      final host = WASIPreview3FilesystemHost(preopens: {'/': directory});
      final root = await _preopen(host);
      final openedBeforeRename = _okHandle(
        await _open(host, root, 'source.txt', flags: _flags('read', 'write')),
      );

      final rename =
          await _invoke(host, 'descriptor.rename-at', [
                root,
                'source.txt',
                root,
                'renamed.txt',
              ])
              as WasmComponentValueData;
      expect(rename.isOk, isTrue);
      final renamed = directory.entries.single;

      await _writeDescriptor(host, openedBeforeRename, const <int>[9], 3);
      expect(renamed.bytes, <int>[1, 2, 3, 9]);

      final openedAfterRename = _okHandle(
        await _open(host, root, 'renamed.txt', flags: _flags('read', 'write')),
      );
      expect(
        await _invoke(host, 'descriptor.is-same-object', [
          openedBeforeRename,
          openedAfterRename,
        ]),
        isTrue,
      );
      expect(
        (await _invoke(host, 'descriptor.set-size', [
                  openedAfterRename,
                  BigInt.from(2),
                ])
                as WasmComponentValueData)
            .isOk,
        isTrue,
      );
      await _writeDescriptor(host, openedAfterRename, const <int>[8], 1);
      expect(source.bytes, <int>[1, 8]);

      final first = WASIComponentStream<int>('before-rename-append');
      final second = WASIComponentStream<int>('after-rename-append');
      final firstResult =
          await _invoke(host, 'descriptor.append-via-stream', [
                openedBeforeRename,
                first,
              ])
              as WASIComponentFuture<WasmComponentValueData>;
      final secondResult =
          await _invoke(host, 'descriptor.append-via-stream', [
                openedAfterRename,
                second,
              ])
              as WASIComponentFuture<WasmComponentValueData>;
      await Future<void>.delayed(Duration.zero);
      first.writable
        ..write(4)
        ..close();
      second.writable
        ..write(5)
        ..close();
      expect((await firstResult.readable.readWhenReady()).isOk, isTrue);
      expect((await secondResult.readable.readWhenReady()).isOk, isTrue);
      expect(
        renamed.bytes,
        anyOf(equals(<int>[1, 8, 4, 5]), equals(<int>[1, 8, 5, 4])),
      );
    });

    test('unlink and recreate gives the path a new object identity', () async {
      final directory = WASIFilesystemDirectory(
        canMutate: true,
        entries: [
          WASIFilesystemDirectoryEntry.regularFile(
            'recreated.txt',
            bytes: const <int>[1],
            canMutate: true,
          ),
        ],
      );
      final host = WASIPreview3FilesystemHost(preopens: {'/': directory});
      final root = await _preopen(host);
      final original = _okHandle(
        await _open(host, root, 'recreated.txt', flags: _flags('read')),
      );

      final unlink =
          await _invoke(host, 'descriptor.unlink-file-at', [
                root,
                'recreated.txt',
              ])
              as WasmComponentValueData;
      expect(unlink.isOk, isTrue);
      final replacement = _okHandle(
        await _open(
          host,
          root,
          'recreated.txt',
          openFlags: _flags('create', 'exclusive'),
          flags: _flags('read', 'write'),
        ),
      );

      expect(
        await _invoke(host, 'descriptor.is-same-object', [
          original,
          replacement,
        ]),
        isFalse,
      );
    });

    test(
      'bounds file producers and completes after stream consumption',
      () async {
        final bytes = List<int>.generate(100000, (index) => index & 0xff);
        final host = WASIPreview3FilesystemHost(
          preopens: {
            '/': WASIFilesystemDirectory(
              entries: [
                WASIFilesystemDirectoryEntry.regularFile(
                  'large.bin',
                  bytes: bytes,
                ),
              ],
            ),
          },
        );
        final root = await _preopen(host);
        final file = _okHandle(
          await _open(host, root, 'large.bin', flags: _flags('read')),
        );
        final read =
            await _invoke(host, 'descriptor.read-via-stream', [
                  file,
                  BigInt.zero,
                ])
                as List<Object?>;
        final stream = read[0] as WASIComponentStream<int>;
        final result = read[1] as WASIComponentFuture<WasmComponentValueData>;

        expect(stream.maxBufferedElements, 65536);
        expect(stream.queuedLength, lessThanOrEqualTo(65536));
        expect(result.readable.isReady, isFalse);

        final received = <int>[];
        while (true) {
          final chunk = await stream.readable.readWhenAvailable(8192);
          if (chunk.isEmpty) {
            break;
          }
          received.addAll(chunk);
        }
        expect(received, bytes);
        expect((await result.readable.readWhenReady()).isOk, isTrue);
      },
    );

    test('metadata hashes track timestamps without reading the file', () async {
      var modification = BigInt.zero;
      final entry = WASIFilesystemDirectoryEntry.regularFile(
        'data',
        metadata: () =>
            WASIFilesystemMetadata(modificationTimeNanos: modification),
        currentSize: () => BigInt.one,
        readChunk: (_, _) => fail('hashing metadata must not read contents'),
      );
      final host = WASIPreview3FilesystemHost(
        preopens: {
          '/': WASIFilesystemDirectory(entries: [entry]),
        },
      );
      final root = await _preopen(host);
      final file = _okHandle(
        await _open(host, root, 'data', flags: _flags('read')),
      );
      Future<List<Object?>> hash(String method, List<Object?> args) async {
        final result =
            await _invoke(host, 'descriptor.$method', args)
                as WasmComponentValueData;
        return [for (final half in result.associatedValue!.items) half.integer];
      }

      final before = await hash('metadata-hash', [file]);
      expect(await hash('metadata-hash-at', [root, _flags(), 'data']), before);
      modification = BigInt.one;
      expect(await hash('metadata-hash', [file]), isNot(before));
    });

    test('reports unsupported durability instead of fake success', () async {
      final data = Uint8List.fromList(<int>[1]);
      final entry = WASIFilesystemDirectoryEntry.regularFile(
        'dynamic.bin',
        canMutate: true,
        currentSize: () => BigInt.from(data.length),
        readChunk: (offset, limit) => Uint8List.sublistView(
          data,
          offset.toInt(),
          (offset.toInt() + limit).clamp(0, data.length),
        ),
        writeBytes: (offset, bytes) {
          data.setRange(offset.toInt(), offset.toInt() + bytes.length, bytes);
          return const WASIFilesystemResult.ok();
        },
      );
      final host = WASIPreview3FilesystemHost(
        preopens: {
          '/': WASIFilesystemDirectory(canMutate: true, entries: [entry]),
        },
      );
      final root = await _preopen(host);
      final file = _okHandle(
        await _open(host, root, 'dynamic.bin', flags: _flags('read', 'write')),
      );

      final sync = await _invoke(host, 'descriptor.sync', [file]);
      final syncData = await _invoke(host, 'descriptor.sync-data', [file]);
      final advise = await _invoke(host, 'descriptor.advise', [
        file,
        BigInt.zero,
        BigInt.one,
        _enum('normal'),
      ]);

      expect(_errorLabel(sync as WasmComponentValueData), 'unsupported');
      expect(_errorLabel(syncData as WasmComponentValueData), 'unsupported');
      expect(_errorLabel(advise as WasmComponentValueData), 'unsupported');
    });

    test('accepts pre-epoch system-clock instants', () async {
      WASIFilesystemTimestampUpdate? seen;
      final host = WASIPreview3FilesystemHost(
        preopens: {
          '/': WASIFilesystemDirectory(
            canMutate: true,
            entries: [
              WASIFilesystemDirectoryEntry.regularFile(
                'old.txt',
                canMutate: true,
                setTimes: (update) {
                  seen = update;
                  return const WASIFilesystemResult.ok();
                },
              ),
            ],
          ),
        },
      );
      final root = await _preopen(host);
      final file = _okHandle(
        await _open(host, root, 'old.txt', flags: _flags('write')),
      );
      final result =
          await _invoke(host, 'descriptor.set-times', [
                file,
                _timestamp(-1, 999999999),
                _variant('no-change'),
              ])
              as WasmComponentValueData;

      expect(result.isOk, isTrue);
      expect(seen?.accessTimeNanos, BigInt.from(-1));
    });

    test(
      'owns descriptors and holds async write borrows until completion',
      () async {
        final host = WASIPreview3FilesystemHost(
          preopens: {
            '/': WASIFilesystemDirectory(
              canMutate: true,
              entries: [
                WASIFilesystemDirectoryEntry.regularFile(
                  'file.bin',
                  canMutate: true,
                ),
              ],
            ),
          },
        );
        final firstRoot = await _preopen(host);
        final secondRoot = await _preopen(host);
        expect(secondRoot, isNot(firstRoot));
        expect(host.table.activeCount, 2);

        host.table.dropNamed(
          'wasi:filesystem/types@0.3.0.descriptor',
          firstRoot,
        );
        final droppedType =
            await _invoke(host, 'descriptor.get-type', [firstRoot])
                as WasmComponentValueData;
        expect(_errorLabel(droppedType), 'bad-descriptor');

        final file = _okHandle(
          await _open(host, secondRoot, 'file.bin', flags: _flags('write')),
        );
        final source = WASIComponentStream<int>('pending-write');
        final result =
            await _invoke(host, 'descriptor.write-via-stream', [
                  file,
                  source,
                  BigInt.zero,
                ])
                as WASIComponentFuture<WasmComponentValueData>;

        expect(
          () => host.table.dropNamed(
            'wasi:filesystem/types@0.3.0.descriptor',
            file,
          ),
          throwsStateError,
        );
        source.writable.close();
        expect((await result.readable.readWhenReady()).isOk, isTrue);
        host.table.dropNamed('wasi:filesystem/types@0.3.0.descriptor', file);
        expect(host.table.activeCount, 1);
      },
    );

    test('releases descriptor-backed host resources on drop', () async {
      final opened = <Set<String>>[];
      final closed = <Set<String>>[];
      final host = WASIPreview3FilesystemHost(
        preopens: {
          '/': WASIFilesystemDirectory(
            canMutate: true,
            entries: [
              WASIFilesystemDirectoryEntry.regularFile(
                'owned.bin',
                canMutate: true,
                openDescriptor: (flags) {
                  opened.add(Set<String>.of(flags));
                  return const WASIFilesystemResult.ok();
                },
                closeDescriptor: (flags) {
                  closed.add(Set<String>.of(flags));
                },
              ),
            ],
          ),
        },
      );
      final root = await _preopen(host);
      final file = _okHandle(
        await _open(host, root, 'owned.bin', flags: _flags('read', 'write')),
      );

      expect(opened, [
        <String>{'read', 'write'},
      ]);
      expect(closed, isEmpty);
      host.table.dropNamed('wasi:filesystem/types@0.3.0.descriptor', file);
      expect(closed, [
        <String>{'read', 'write'},
      ]);
    });

    test('serializes concurrent append streams at the current end', () async {
      final entry = WASIFilesystemDirectoryEntry.regularFile(
        'append.bin',
        bytes: const <int>[0],
        canMutate: true,
      );
      final host = WASIPreview3FilesystemHost(
        preopens: {
          '/': WASIFilesystemDirectory(canMutate: true, entries: [entry]),
        },
      );
      final root = await _preopen(host);
      final file = _okHandle(
        await _open(host, root, 'append.bin', flags: _flags('write')),
      );
      final first = WASIComponentStream<int>('first-append');
      final second = WASIComponentStream<int>('second-append');
      final firstResult =
          await _invoke(host, 'descriptor.append-via-stream', [file, first])
              as WASIComponentFuture<WasmComponentValueData>;
      final secondResult =
          await _invoke(host, 'descriptor.append-via-stream', [file, second])
              as WASIComponentFuture<WasmComponentValueData>;

      await Future<void>.delayed(Duration.zero);
      first.writable
        ..write(1)
        ..close();
      second.writable
        ..write(2)
        ..close();

      expect((await firstResult.readable.readWhenReady()).isOk, isTrue);
      expect((await secondResult.readable.readWhenReady()).isOk, isTrue);
      expect(
        entry.bytes,
        anyOf(equals(<int>[0, 1, 2]), equals(<int>[0, 2, 1])),
      );
    });

    test('treats a pending write or append writer drop as EOF', () async {
      final entry = WASIFilesystemDirectoryEntry.regularFile(
        'drop.bin',
        bytes: const <int>[0],
        canMutate: true,
      );
      final host = WASIPreview3FilesystemHost(
        preopens: {
          '/': WASIFilesystemDirectory(canMutate: true, entries: [entry]),
        },
      );
      final root = await _preopen(host);
      final file = _okHandle(
        await _open(host, root, 'drop.bin', flags: _flags('write')),
      );

      for (final (function, arguments) in <(String, List<Object?>)>[
        ('descriptor.write-via-stream', <Object?>[file, BigInt.zero]),
        ('descriptor.append-via-stream', <Object?>[file]),
      ]) {
        final source = WASIComponentStream<int>(function);
        final result =
            await _invoke(host, function, <Object?>[
                  arguments.first,
                  source,
                  ...arguments.skip(1),
                ])
                as WASIComponentFuture<WasmComponentValueData>;
        await Future<void>.delayed(Duration.zero);
        expect(result.readable.isReady, isFalse);

        source.writable.drop();

        expect((await result.readable.readWhenReady()).isOk, isTrue);
        expect(entry.bytes, <int>[0]);
      }
    });

    test('bounds directory producers', () async {
      final host = WASIPreview3FilesystemHost(
        preopens: {
          '/': WASIFilesystemDirectory(
            entries: [
              for (var index = 0; index < 100; index++)
                WASIFilesystemDirectoryEntry.regularFile('file-$index'),
            ],
          ),
        },
      );
      final root = await _preopen(host);
      final read =
          await _invoke(host, 'descriptor.read-directory', [root])
              as List<Object?>;
      final stream = read[0] as WASIComponentStream<WasmComponentValueData>;
      final result = read[1] as WASIComponentFuture<WasmComponentValueData>;

      expect(stream.maxBufferedElements, 64);
      expect(stream.queuedLength, lessThanOrEqualTo(64));
      expect(result.readable.isReady, isFalse);

      var count = 0;
      while (true) {
        final entries = await stream.readable.readWhenAvailable(16);
        if (entries.isEmpty) {
          break;
        }
        count += entries.length;
      }
      expect(count, 100);
      expect((await result.readable.readWhenReady()).isOk, isTrue);
    });

    test(
      'encodes error-code.other separately from descriptor-type.other',
      () async {
        final host = WASIPreview3FilesystemHost(
          preopens: {
            '/': WASIFilesystemDirectory(
              canMutate: true,
              createDirectory: (_) =>
                  const WASIFilesystemResult.other('quota policy'),
            ),
          },
        );
        final result =
            await _invoke(host, 'descriptor.create-directory-at', [
                  await _preopen(host),
                  'child',
                ])
                as WasmComponentValueData;
        final error = result.associatedValue!;
        expect(error.label, 'other');
        expect(error.index, 36);
        expect(error.associatedValue!.associatedValue!.string, 'quota policy');
      },
    );

    test('reports every Preview3 descriptor type shape', () async {
      final host = WASIPreview3FilesystemHost(
        preopens: {
          '/': WASIFilesystemDirectory(
            entries: [
              WASIFilesystemDirectoryEntry.special(
                'block',
                kind: WASIFilesystemDescriptorKind.blockDevice,
              ),
              WASIFilesystemDirectoryEntry.special(
                'character',
                kind: WASIFilesystemDescriptorKind.characterDevice,
              ),
              WASIFilesystemDirectoryEntry.special(
                'fifo',
                kind: WASIFilesystemDescriptorKind.fifo,
              ),
              WASIFilesystemDirectoryEntry.special(
                'socket',
                kind: WASIFilesystemDescriptorKind.socket,
              ),
              WASIFilesystemDirectoryEntry.special(
                'other',
                kind: WASIFilesystemDescriptorKind.other,
              ),
            ],
          ),
        },
      );
      final root = await _preopen(host);

      for (final (name, label) in const <(String, String)>[
        ('block', 'block-device'),
        ('character', 'character-device'),
        ('fifo', 'fifo'),
        ('socket', 'socket'),
        ('other', 'other'),
      ]) {
        final result =
            await _invoke(host, 'descriptor.stat-at', [root, _flags(), name])
                as WasmComponentValueData;
        expect(_statType(result), label);
        if (label == 'other') {
          final descriptorType = result.associatedValue!.items.first;
          expect(descriptorType.index, 7);
          expect(descriptorType.associatedValue?.label, 'none');
        }
      }
    });
  });
}

Future<Object?> _invoke(
  WASIPreview3FilesystemHost host,
  String function,
  List<Object?> args,
) async {
  return await host.imports['wasi:filesystem/types@0.3.0.$function']!(args);
}

Future<void> _writeDescriptor(
  WASIPreview3FilesystemHost host,
  int descriptor,
  List<int> bytes,
  int offset,
) async {
  final source = WASIComponentStream<int>('filesystem-test-write');
  source.writable
    ..writeAll(bytes)
    ..close();
  final result =
      await _invoke(host, 'descriptor.write-via-stream', [
            descriptor,
            source,
            BigInt.from(offset),
          ])
          as WASIComponentFuture<WasmComponentValueData>;
  expect((await result.readable.readWhenReady()).isOk, isTrue);
}

Future<int> _preopen(WASIPreview3FilesystemHost host) async {
  final value =
      await host.imports['wasi:filesystem/preopens@0.3.0.get-directories']!(
            const <Object?>[],
          )
          as WasmComponentValueData;
  return (value.items.single.items.first.integer as int);
}

Future<WasmComponentValueData> _open(
  WASIPreview3FilesystemHost host,
  int root,
  String path, {
  WasmComponentValueData? openFlags,
  WasmComponentValueData? flags,
}) async {
  return await _invoke(host, 'descriptor.open-at', [
        root,
        _flags(),
        path,
        openFlags ?? _flags(),
        flags ?? _flags(),
      ])
      as WasmComponentValueData;
}

int _okHandle(WasmComponentValueData result) {
  expect(result.isOk, isTrue);
  return (result.associatedValue!.integer as int);
}

String _errorLabel(WasmComponentValueData result) {
  expect(result.isOk, isFalse);
  return result.associatedValue!.label!;
}

String _statType(WasmComponentValueData result) {
  expect(result.isOk, isTrue);
  return result.associatedValue!.items.first.label!;
}

WasmComponentValueData _flags([String? first, String? second]) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.flags,
    rawBytes: Uint8List(0),
    labels: [?first, ?second],
  );
}

WasmComponentValueData _enum(String label) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.enumeration,
    rawBytes: Uint8List(0),
    label: label,
  );
}

WasmComponentValueData _timestamp(int seconds, int nanoseconds) {
  return _variant(
    'timestamp',
    WasmComponentValueData(
      kind: WasmComponentValueDataKind.record,
      rawBytes: Uint8List(0),
      items: [_integer(BigInt.from(seconds)), _integer(nanoseconds)],
    ),
  );
}

WasmComponentValueData _variant(
  String label, [
  WasmComponentValueData? associatedValue,
]) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.variant,
    rawBytes: Uint8List(0),
    label: label,
    associatedValue: associatedValue,
  );
}

WasmComponentValueData _integer(Object value) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.integer,
    rawBytes: Uint8List(0),
    integer: value,
  );
}
