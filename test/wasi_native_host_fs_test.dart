@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/component.dart';
import 'package:wasd/wasm.dart';
import 'package:wasd/wasi.dart';

import 'support/wasm_fixtures.dart';

const int _rightFdRead = 1 << 1;
const int _rightFdSeek = 1 << 2;
const int _rightFdTell = 1 << 5;
const int _rightFdWrite = 1 << 6;
const int _rightFdAllocate = 1 << 8;
const int _rightPathOpen = 1 << 13;
const int _rightFdReaddir = 1 << 14;
const int _rightFdFilestatGet = 1 << 21;
const int _rightFdFilestatSetSize = 1 << 22;
const int _rightFdFilestatSetTimes = 1 << 23;
const int _errnoExist = 20;
const int _errnoInval = 28;
const int _errnoIsdir = 31;
const int _errnoLoop = 32;
const int _errnoNoent = 44;
const int _errnoNotdir = 54;
const int _errnoNotempty = 55;
const int _errnoNotcapable = 76;
const int _errnoPerm = 63;
const int _filestatFiletypeOffset = 16;
const int _filestatLinkCountOffset = 24;
const int _filestatSizeOffset = 32;
const int _filetypeDirectory = 3;
const int _filetypeRegularFile = 4;
const int _filetypeSymbolicLink = 7;
const int _lookupflagSymlinkFollow = 1;
const int _fdflagAppend = 1;
const int _oflagCreat = 1;
const int _oflagDirectory = 2;
const int _oflagExcl = 4;
const int _oflagTrunc = 8;
const int _direntSize = 24;
const int _direntNextOffset = 0;
const int _direntNameLengthOffset = 16;
const int _direntTypeOffset = 20;

int _getUint64Le(ByteData data, int offset) {
  final low = data.getUint32(offset, Endian.little);
  final high = data.getUint32(offset + 4, Endian.little);
  return low | (high << 32);
}

int _hostTimeNanos(DateTime value) => value.microsecondsSinceEpoch * 1000;

List<({String name, int next, int type})> _readDirents(
  Uint8List bytes,
  ByteData data,
  int ptr,
  int length,
) {
  final entries = <({String name, int next, int type})>[];
  var offset = ptr;
  final end = ptr + length;
  while (offset + _direntSize <= end) {
    final next = _getUint64Le(data, offset + _direntNextOffset);
    final nameLength = data.getUint32(
      offset + _direntNameLengthOffset,
      Endian.little,
    );
    final type = bytes[offset + _direntTypeOffset];
    final namePtr = offset + _direntSize;
    final nameEnd = namePtr + nameLength;
    if (nameEnd > end) {
      break;
    }
    entries.add((
      name: utf8.decode(bytes.sublist(namePtr, nameEnd)),
      next: next,
      type: type,
    ));
    offset = nameEnd;
  }
  return entries;
}

void _writeSingleIov({
  required Uint8List bytes,
  required ByteData data,
  required int iovPtr,
  required int bufferPtr,
  required String value,
}) {
  final encoded = utf8.encode(value);
  bytes.setAll(bufferPtr, encoded);
  data.setUint32(iovPtr, bufferPtr, Endian.little);
  data.setUint32(iovPtr + 4, encoded.length, Endian.little);
}

void main() {
  for (final minor in [2, 3]) {
    test(
      'Preview$minor refuses to reuse a replaced directory descriptor',
      () async {
        final temp = Directory.systemTemp.createTempSync('wasd-stale-dir-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final grant = Directory('${temp.path}/grant')..createSync();
        final child = Directory('${grant.path}/child')..createSync();
        final preopens = {'/': grant.path};
        final imports = minor == 2
            ? WASI
                  .preview2(preopens: preopens, canMutatePreopens: true)
                  .filesystemHost
                  .imports
            : WASI
                  .preview3(preopens: preopens, canMutatePreopens: true)
                  .filesystemHost
                  .imports;
        final root =
            await imports['wasi:filesystem/preopens@0.$minor.0.get-directories']!(
                  const [],
                )
                as ComponentValueData;
        final rootFd = root.items.single.items.first.integer!;
        ComponentValueData flags(List<String> names) => ComponentValueData(
          kind: ComponentValueDataKind.flags,
          rawBytes: Uint8List(0),
          labels: names,
        );
        Future<ComponentValueData> invoke(
          String operation,
          List<Object?> args,
        ) async =>
            await imports['wasi:filesystem/types@0.$minor.0.descriptor.$operation']!(
                  args,
                )
                as ComponentValueData;
        Future<Object> openChild() async {
          final opened = await invoke('open-at', [
            rootFd,
            flags([]),
            'child',
            flags(['directory']),
            flags(['read', 'mutate-directory']),
          ]);
          expect(opened.isOk, isTrue);
          return opened.associatedValue!.integer!;
        }

        final stale = await openChild();
        child.renameSync('${temp.path}/old');
        child.createSync();
        final denied = await invoke('create-directory-at', [
          stale,
          'unauthorized',
        ]);
        expect(denied.isOk, isFalse);
        expect(Directory('${child.path}/unauthorized').existsSync(), isFalse);
        final fresh = await openChild();
        expect(
          (await invoke('create-directory-at', [fresh, 'allowed'])).isOk,
          isTrue,
        );
        expect(Directory('${child.path}/allowed').existsSync(), isTrue);
        grant.renameSync('${temp.path}/hidden');
        grant.createSync();
        expect(
          (await invoke('create-directory-at', [rootFd, 'new'])).isOk,
          isFalse,
        );
      },
    );
  }

  test('native preopens read files from the host filesystem', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_host_fs_');
    addTearDown(() => temp.delete(recursive: true));
    File('${temp.path}/hello.txt').writeAsStringSync('host-backed');
    Directory('${temp.path}/dir').createSync();

    final wasi = WASI.preview1(preopens: {'/host': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathOpen = preview1['path_open'] as FunctionImportExportValue;
    final fdRead = preview1['fd_read'] as FunctionImportExportValue;
    final fdPread = preview1['fd_pread'] as FunctionImportExportValue;
    final fdSeek = preview1['fd_seek'] as FunctionImportExportValue;
    final fdTell = preview1['fd_tell'] as FunctionImportExportValue;
    final fdFilestatGet =
        preview1['fd_filestat_get'] as FunctionImportExportValue;
    final fdClose = preview1['fd_close'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    final path = utf8.encode('hello.txt');
    const pathPtr = 1024;
    const openedFdPtr = 1056;
    const iovPtr = 1072;
    const bufferPtr = 1104;
    const nreadPtr = 1136;
    const filestatPtr = 1152;
    const newOffsetPtr = 1232;
    const preadBufferPtr = 1248;
    bytes.setAll(pathPtr, path);

    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        path.length,
        0,
        _rightFdRead | _rightFdSeek | _rightFdTell | _rightFdFilestatGet,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final fd = data.getUint32(openedFdPtr, Endian.little);
    expect(fd, greaterThanOrEqualTo(64));

    expect(fdFilestatGet.ref([fd, filestatPtr]), 0);
    expect(
      data.getUint64(filestatPtr + _filestatSizeOffset, Endian.little),
      'host-backed'.length,
    );

    data.setUint32(iovPtr, preadBufferPtr, Endian.little);
    data.setUint32(iovPtr + 4, 4, Endian.little);
    expect(fdPread.ref([fd, iovPtr, 1, 5, nreadPtr]), 0);
    var nread = data.getUint32(nreadPtr, Endian.little);
    expect(
      utf8.decode(bytes.sublist(preadBufferPtr, preadBufferPtr + nread)),
      'back',
    );
    expect(fdTell.ref([fd, newOffsetPtr]), 0);
    expect(data.getUint64(newOffsetPtr, Endian.little), 0);

    expect(fdSeek.ref([fd, -'backed'.length, 2, newOffsetPtr]), 0);
    expect(data.getUint64(newOffsetPtr, Endian.little), 5);

    data.setUint32(iovPtr, bufferPtr, Endian.little);
    data.setUint32(iovPtr + 4, 32, Endian.little);
    expect(fdRead.ref([fd, iovPtr, 1, nreadPtr]), 0);
    nread = data.getUint32(nreadPtr, Endian.little);
    expect(utf8.decode(bytes.sublist(bufferPtr, bufferPtr + nread)), 'backed');
    expect(fdTell.ref([fd, newOffsetPtr]), 0);
    expect(data.getUint64(newOffsetPtr, Endian.little), 'host-backed'.length);

    expect(fdClose.ref([fd]), 0);

    final directoryPath = utf8.encode('dir');
    bytes.setAll(pathPtr, directoryPath);
    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        directoryPath.length,
        _oflagDirectory,
        0,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    expect(fdClose.ref([data.getUint32(openedFdPtr, Endian.little)]), 0);
  });

  test('native host files persist writes, resize, and create', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_host_write_');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/mutable.txt')..writeAsStringSync('abcdef');
    final appendFile = File('${temp.path}/append.txt')
      ..writeAsStringSync('base');
    final truncateFile = File('${temp.path}/truncate.txt')
      ..writeAsStringSync('truncate-me');

    final wasi = WASI.preview1(preopens: {'/host': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathOpen = preview1['path_open'] as FunctionImportExportValue;
    final fdWrite = preview1['fd_write'] as FunctionImportExportValue;
    final fdPwrite = preview1['fd_pwrite'] as FunctionImportExportValue;
    final fdSeek = preview1['fd_seek'] as FunctionImportExportValue;
    final fdTell = preview1['fd_tell'] as FunctionImportExportValue;
    final fdFilestatSetSize =
        preview1['fd_filestat_set_size'] as FunctionImportExportValue;
    final fdAllocate = preview1['fd_allocate'] as FunctionImportExportValue;
    final fdClose = preview1['fd_close'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    final path = utf8.encode('mutable.txt');
    const pathPtr = 1024;
    const openedFdPtr = 1056;
    const iovPtr = 1072;
    const writeBufferPtr = 1104;
    const nwrittenPtr = 1152;
    const newOffsetPtr = 1168;
    bytes.setAll(pathPtr, path);

    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        path.length,
        0,
        _rightFdRead |
            _rightFdWrite |
            _rightFdSeek |
            _rightFdTell |
            _rightFdAllocate |
            _rightFdFilestatGet |
            _rightFdFilestatSetSize,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final fd = data.getUint32(openedFdPtr, Endian.little);

    expect(fdSeek.ref([fd, 0, 2, newOffsetPtr]), 0);
    _writeSingleIov(
      bytes: bytes,
      data: data,
      iovPtr: iovPtr,
      bufferPtr: writeBufferPtr,
      value: '++',
    );
    expect(fdWrite.ref([fd, iovPtr, 1, nwrittenPtr]), 0);
    expect(data.getUint32(nwrittenPtr, Endian.little), 2);
    expect(file.readAsStringSync(), 'abcdef++');
    expect(fdTell.ref([fd, newOffsetPtr]), 0);
    expect(data.getUint64(newOffsetPtr, Endian.little), 8);

    _writeSingleIov(
      bytes: bytes,
      data: data,
      iovPtr: iovPtr,
      bufferPtr: writeBufferPtr,
      value: 'XY',
    );
    expect(fdPwrite.ref([fd, iovPtr, 1, 2, nwrittenPtr]), 0);
    expect(data.getUint32(nwrittenPtr, Endian.little), 2);
    expect(file.readAsStringSync(), 'abXYef++');
    expect(fdTell.ref([fd, newOffsetPtr]), 0);
    expect(data.getUint64(newOffsetPtr, Endian.little), 8);

    expect(fdFilestatSetSize.ref([fd, 5]), 0);
    expect(file.readAsStringSync(), 'abXYe');

    expect(fdAllocate.ref([fd, 8, 3]), 0);
    expect(file.lengthSync(), 11);
    expect(file.readAsBytesSync().take(5), utf8.encode('abXYe'));

    expect(fdClose.ref([fd]), 0);

    final truncatePath = utf8.encode('truncate.txt');
    bytes.setAll(pathPtr, truncatePath);
    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        truncatePath.length,
        _oflagTrunc,
        _rightFdRead | _rightFdWrite,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final truncateFd = data.getUint32(openedFdPtr, Endian.little);
    expect(truncateFile.readAsStringSync(), isEmpty);
    expect(fdClose.ref([truncateFd]), 0);

    bytes.setAll(pathPtr, path);
    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        path.length,
        _oflagCreat | _oflagExcl,
        _rightFdRead,
        0,
        0,
        openedFdPtr,
      ]),
      _errnoExist,
    );

    final createdPath = utf8.encode('created.txt');
    bytes.setAll(pathPtr, createdPath);
    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        createdPath.length,
        _oflagCreat,
        _rightFdRead | _rightFdWrite,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final createdFd = data.getUint32(openedFdPtr, Endian.little);
    _writeSingleIov(
      bytes: bytes,
      data: data,
      iovPtr: iovPtr,
      bufferPtr: writeBufferPtr,
      value: 'created',
    );
    expect(fdWrite.ref([createdFd, iovPtr, 1, nwrittenPtr]), 0);
    expect(File('${temp.path}/created.txt').readAsStringSync(), 'created');
    expect(fdClose.ref([createdFd]), 0);

    final appendPath = utf8.encode('append.txt');
    bytes.setAll(pathPtr, appendPath);
    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        appendPath.length,
        0,
        _rightFdRead | _rightFdWrite | _rightFdSeek | _rightFdTell,
        0,
        _fdflagAppend,
        openedFdPtr,
      ]),
      0,
    );
    final appendFd = data.getUint32(openedFdPtr, Endian.little);
    _writeSingleIov(
      bytes: bytes,
      data: data,
      iovPtr: iovPtr,
      bufferPtr: writeBufferPtr,
      value: '++',
    );
    expect(fdPwrite.ref([appendFd, iovPtr, 1, 1, nwrittenPtr]), 0);
    expect(data.getUint32(nwrittenPtr, Endian.little), 2);
    expect(appendFile.readAsStringSync(), 'base++');
    expect(fdTell.ref([appendFd, newOffsetPtr]), 0);
    expect(data.getUint64(newOffsetPtr, Endian.little), 0);
    expect(fdClose.ref([appendFd]), 0);
  });

  test('native host read-write files remain readable', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_host_rw_');
    addTearDown(() => temp.delete(recursive: true));
    File('${temp.path}/rw.txt').writeAsStringSync('read-write');

    final wasi = WASI.preview1(preopens: {'/host': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathOpen = preview1['path_open'] as FunctionImportExportValue;
    final fdRead = preview1['fd_read'] as FunctionImportExportValue;
    final fdClose = preview1['fd_close'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    final path = utf8.encode('rw.txt');
    const pathPtr = 1024;
    const openedFdPtr = 1056;
    const iovPtr = 1072;
    const readBufferPtr = 1104;
    const nreadPtr = 1136;
    bytes.setAll(pathPtr, path);

    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        path.length,
        0,
        _rightFdRead | _rightFdWrite,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final fd = data.getUint32(openedFdPtr, Endian.little);

    data.setUint32(iovPtr, readBufferPtr, Endian.little);
    data.setUint32(iovPtr + 4, 32, Endian.little);
    expect(fdRead.ref([fd, iovPtr, 1, nreadPtr]), 0);
    final nread = data.getUint32(nreadPtr, Endian.little);
    expect(
      utf8.decode(bytes.sublist(readBufferPtr, readBufferPtr + nread)),
      'read-write',
    );

    expect(fdClose.ref([fd]), 0);
  });

  test(
    'native host path mutations create and remove real filesystem entries',
    () async {
      final temp = await Directory.systemTemp.createTemp('wasd_host_mutate_');
      addTearDown(() => temp.delete(recursive: true));
      File('${temp.path}/delete.txt').writeAsStringSync('delete');
      File('${temp.path}/slash.txt').writeAsStringSync('slash');
      File('${temp.path}/not-dir.txt').writeAsStringSync('file');
      Directory('${temp.path}/empty').createSync();
      final nonEmpty = Directory('${temp.path}/non-empty')..createSync();
      File('${nonEmpty.path}/child.txt').writeAsStringSync('child');

      final wasi = WASI.preview1(preopens: {'/host': temp.path});
      final result = await WebAssembly.instantiate(
        wasiStartModuleBytes().buffer,
        wasi.imports,
      );
      final instance = result.instance;
      final preview1 = wasi.imports['wasi_snapshot_preview1']!;
      final pathCreateDirectory =
          preview1['path_create_directory'] as FunctionImportExportValue;
      final pathUnlinkFile =
          preview1['path_unlink_file'] as FunctionImportExportValue;
      final pathRemoveDirectory =
          preview1['path_remove_directory'] as FunctionImportExportValue;
      final memory =
          (instance.exports['memory'] as MemoryImportExportValue).ref;
      wasi.finalizeBindings(instance, memory: memory);

      final bytes = Uint8List.view(memory.buffer);
      const pathPtr = 1024;

      var path = utf8.encode('created-dir');
      bytes.setAll(pathPtr, path);
      expect(pathCreateDirectory.ref([3, pathPtr, path.length]), 0);
      expect(Directory('${temp.path}/created-dir').existsSync(), isTrue);

      expect(pathCreateDirectory.ref([3, pathPtr, path.length]), _errnoExist);

      path = utf8.encode('delete.txt');
      bytes.setAll(pathPtr, path);
      expect(pathUnlinkFile.ref([3, pathPtr, path.length]), 0);
      expect(File('${temp.path}/delete.txt').existsSync(), isFalse);

      path = utf8.encode('slash.txt/');
      bytes.setAll(pathPtr, path);
      expect(pathUnlinkFile.ref([3, pathPtr, path.length]), _errnoNotdir);
      expect(File('${temp.path}/slash.txt').existsSync(), isTrue);

      path = utf8.encode('created-dir');
      bytes.setAll(pathPtr, path);
      expect(pathUnlinkFile.ref([3, pathPtr, path.length]), _errnoIsdir);
      expect(Directory('${temp.path}/created-dir').existsSync(), isTrue);

      path = utf8.encode('not-dir.txt');
      bytes.setAll(pathPtr, path);
      expect(pathRemoveDirectory.ref([3, pathPtr, path.length]), _errnoNotdir);
      expect(File('${temp.path}/not-dir.txt').existsSync(), isTrue);

      path = utf8.encode('non-empty');
      bytes.setAll(pathPtr, path);
      expect(
        pathRemoveDirectory.ref([3, pathPtr, path.length]),
        _errnoNotempty,
      );
      expect(Directory('${temp.path}/non-empty').existsSync(), isTrue);

      path = utf8.encode('empty');
      bytes.setAll(pathPtr, path);
      expect(pathRemoveDirectory.ref([3, pathPtr, path.length]), 0);
      expect(Directory('${temp.path}/empty').existsSync(), isFalse);

      path = utf8.encode('created-dir');
      bytes.setAll(pathPtr, path);
      expect(pathRemoveDirectory.ref([3, pathPtr, path.length]), 0);
      expect(Directory('${temp.path}/created-dir').existsSync(), isFalse);

      path = utf8.encode('.');
      bytes.setAll(pathPtr, path);
      expect(
        pathRemoveDirectory.ref([3, pathPtr, path.length]),
        _errnoNotempty,
      );
      expect(Directory(temp.path).existsSync(), isTrue);

      path = utf8.encode('missing');
      bytes.setAll(pathPtr, path);
      expect(pathRemoveDirectory.ref([3, pathPtr, path.length]), _errnoNoent);
    },
  );

  test('native host path_rename mutates real filesystem entries', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_host_rename_');
    addTearDown(() => temp.delete(recursive: true));
    File('${temp.path}/source.txt').writeAsStringSync('source');
    File('${temp.path}/replace.txt').writeAsStringSync('replace');
    final directory = Directory('${temp.path}/dir-source')..createSync();
    File('${directory.path}/child.txt').writeAsStringSync('child');
    Directory('${temp.path}/dir-target').createSync();
    final nonEmptyTarget = Directory('${temp.path}/non-empty-target')
      ..createSync();
    File('${nonEmptyTarget.path}/child.txt').writeAsStringSync('target-child');

    final wasi = WASI.preview1(preopens: {'/host': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathRename = preview1['path_rename'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    const oldPathPtr = 1024;
    const newPathPtr = 1088;

    var oldPath = utf8.encode('source.txt');
    var newPath = utf8.encode('renamed.txt');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathRename.ref([
        3,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      0,
    );
    expect(File('${temp.path}/source.txt').existsSync(), isFalse);
    expect(File('${temp.path}/renamed.txt').readAsStringSync(), 'source');

    oldPath = utf8.encode('renamed.txt');
    newPath = utf8.encode('replace.txt');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathRename.ref([
        3,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      0,
    );
    expect(File('${temp.path}/renamed.txt').existsSync(), isFalse);
    expect(File('${temp.path}/replace.txt').readAsStringSync(), 'source');

    oldPath = utf8.encode('dir-source');
    newPath = utf8.encode('dir-renamed');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathRename.ref([
        3,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      0,
    );
    expect(Directory('${temp.path}/dir-source').existsSync(), isFalse);
    expect(
      File('${temp.path}/dir-renamed/child.txt').readAsStringSync(),
      'child',
    );

    oldPath = utf8.encode('dir-renamed');
    newPath = utf8.encode('dir-target');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathRename.ref([
        3,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      0,
    );
    expect(Directory('${temp.path}/dir-renamed').existsSync(), isFalse);
    expect(
      File('${temp.path}/dir-target/child.txt').readAsStringSync(),
      'child',
    );

    oldPath = utf8.encode('dir-target');
    newPath = utf8.encode('non-empty-target');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathRename.ref([
        3,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      _errnoNotempty,
    );
    expect(Directory('${temp.path}/dir-target').existsSync(), isTrue);
    expect(Directory('${temp.path}/non-empty-target').existsSync(), isTrue);

    oldPath = utf8.encode('.');
    newPath = utf8.encode('moved-root');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathRename.ref([
        3,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      _errnoInval,
    );
    expect(Directory(temp.path).existsSync(), isTrue);

    oldPath = utf8.encode('missing.txt');
    newPath = utf8.encode('still-missing.txt');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathRename.ref([
        3,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      _errnoNoent,
    );
  });

  test('native host directory fds follow renamed host directories', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_host_rename_fd_');
    addTearDown(() => temp.delete(recursive: true));
    final source = Directory('${temp.path}/source')..createSync();
    File('${source.path}/child.txt').writeAsStringSync('child');

    final wasi = WASI.preview1(preopens: {'/host': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathOpen = preview1['path_open'] as FunctionImportExportValue;
    final pathRename = preview1['path_rename'] as FunctionImportExportValue;
    final fdPread = preview1['fd_pread'] as FunctionImportExportValue;
    final fdClose = preview1['fd_close'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    const pathPtr = 1024;
    const secondPathPtr = 1088;
    const openedFdPtr = 1152;
    const iovPtr = 1168;
    const bufferPtr = 1200;
    const nreadPtr = 1232;

    int writePath(int ptr, String path) {
      final encoded = utf8.encode(path);
      bytes.setAll(ptr, encoded);
      return encoded.length;
    }

    var pathLen = writePath(pathPtr, 'source');
    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        pathLen,
        _oflagDirectory,
        _rightPathOpen,
        _rightFdRead | _rightFdSeek,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final dirFd = data.getUint32(openedFdPtr, Endian.little);

    final oldPathLen = writePath(pathPtr, 'source');
    final newPathLen = writePath(secondPathPtr, 'renamed');
    expect(
      pathRename.ref([3, pathPtr, oldPathLen, 3, secondPathPtr, newPathLen]),
      0,
    );
    Directory('${temp.path}/source').createSync();
    File('${temp.path}/source/child.txt').writeAsStringSync('wrong');

    pathLen = writePath(pathPtr, 'child.txt');
    expect(
      pathOpen.ref([
        dirFd,
        0,
        pathPtr,
        pathLen,
        0,
        _rightFdRead | _rightFdSeek,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final childFd = data.getUint32(openedFdPtr, Endian.little);

    data.setUint32(iovPtr, bufferPtr, Endian.little);
    data.setUint32(iovPtr + 4, 8, Endian.little);
    expect(fdPread.ref([childFd, iovPtr, 1, 0, nreadPtr]), 0);
    final nread = data.getUint32(nreadPtr, Endian.little);
    expect(utf8.decode(bytes.sublist(bufferPtr, bufferPtr + nread)), 'child');

    expect(fdClose.ref([childFd]), 0);
    expect(fdClose.ref([dirFd]), 0);
  });

  test('native host path_link creates real hard links', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_host_link_');
    addTearDown(() => temp.delete(recursive: true));
    final source = File('${temp.path}/source.txt')..writeAsStringSync('source');
    final target = File('${temp.path}/target.txt')..writeAsStringSync('target');
    Link('${temp.path}/symlink.txt').createSync('target.txt');
    File('${temp.path}/exists.txt').writeAsStringSync('exists');
    Directory('${temp.path}/dir').createSync();

    final wasi = WASI.preview1(preopens: {'/host': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathOpen = preview1['path_open'] as FunctionImportExportValue;
    final fdClose = preview1['fd_close'] as FunctionImportExportValue;
    final pathLink = preview1['path_link'] as FunctionImportExportValue;
    final fdFilestatGet =
        preview1['fd_filestat_get'] as FunctionImportExportValue;
    final pathFilestatGet =
        preview1['path_filestat_get'] as FunctionImportExportValue;
    final pathUnlinkFile =
        preview1['path_unlink_file'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    const oldPathPtr = 1024;
    const newPathPtr = 1088;
    const filestatPtr = 1152;
    const openedFdPtr = 1232;

    var oldPath = utf8.encode('source.txt');
    var newPath = utf8.encode('linked.txt');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathOpen.ref([
        3,
        0,
        oldPathPtr,
        oldPath.length,
        0,
        _rightFdFilestatGet,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final sourceFd = data.getUint32(openedFdPtr, Endian.little);
    expect(
      pathLink.ref([
        3,
        0,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      0,
    );
    final linked = File('${temp.path}/linked.txt');
    expect(linked.readAsStringSync(), 'source');

    source.writeAsStringSync('changed');
    expect(linked.readAsStringSync(), 'changed');
    expect(
      pathFilestatGet.ref([3, 0, oldPathPtr, oldPath.length, filestatPtr]),
      0,
    );
    expect(_getUint64Le(data, filestatPtr + _filestatLinkCountOffset), 2);
    expect(fdFilestatGet.ref([sourceFd, filestatPtr]), 0);
    expect(_getUint64Le(data, filestatPtr + _filestatLinkCountOffset), 2);

    expect(fdClose.ref([sourceFd]), 0);
    expect(pathUnlinkFile.ref([3, oldPathPtr, oldPath.length]), 0);
    expect(source.existsSync(), isFalse);
    expect(linked.readAsStringSync(), 'changed');

    oldPath = utf8.encode('symlink.txt');
    newPath = utf8.encode('symlink-hard.txt');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathLink.ref([
        3,
        0,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      0,
    );
    final symlinkHard = '${temp.path}/symlink-hard.txt';
    expect(
      FileSystemEntity.typeSync(symlinkHard, followLinks: false),
      FileSystemEntityType.link,
    );
    expect(Link(symlinkHard).targetSync(), 'target.txt');

    oldPath = utf8.encode('symlink.txt');
    newPath = utf8.encode('target-hard.txt');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathLink.ref([
        3,
        _lookupflagSymlinkFollow,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      0,
    );
    final targetHard = File('${temp.path}/target-hard.txt');
    expect(
      FileSystemEntity.typeSync(targetHard.path, followLinks: false),
      FileSystemEntityType.file,
    );
    expect(targetHard.readAsStringSync(), 'target');
    oldPath = utf8.encode('target.txt');
    bytes.setAll(oldPathPtr, oldPath);
    expect(
      pathFilestatGet.ref([3, 0, oldPathPtr, oldPath.length, filestatPtr]),
      0,
    );
    expect(_getUint64Le(data, filestatPtr + _filestatLinkCountOffset), 2);
    target.writeAsStringSync('target changed');
    expect(targetHard.readAsStringSync(), 'target changed');

    oldPath = utf8.encode('linked.txt');
    newPath = utf8.encode('exists.txt');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathLink.ref([
        3,
        0,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      _errnoExist,
    );

    oldPath = utf8.encode('dir');
    newPath = utf8.encode('dir-link');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathLink.ref([
        3,
        0,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      _errnoPerm,
    );

    oldPath = utf8.encode('missing.txt');
    newPath = utf8.encode('missing-link.txt');
    bytes.setAll(oldPathPtr, oldPath);
    bytes.setAll(newPathPtr, newPath);
    expect(
      pathLink.ref([
        3,
        0,
        oldPathPtr,
        oldPath.length,
        3,
        newPathPtr,
        newPath.length,
      ]),
      _errnoNoent,
    );
  });

  test('native host path_symlink creates real symbolic links', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_host_symlink_');
    addTearDown(() => temp.delete(recursive: true));
    File('${temp.path}/target.txt').writeAsStringSync('target');
    File('${temp.path}/exists.txt').writeAsStringSync('exists');

    final wasi = WASI.preview1(preopens: {'/host': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathSymlink = preview1['path_symlink'] as FunctionImportExportValue;
    final pathReadlink = preview1['path_readlink'] as FunctionImportExportValue;
    final pathUnlinkFile =
        preview1['path_unlink_file'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    const targetPtr = 1024;
    const linkPathPtr = 1088;
    const readlinkBufferPtr = 1152;
    const readlinkUsedPtr = 1216;

    var target = utf8.encode('target.txt');
    var linkPath = utf8.encode('link.txt');
    bytes.setAll(targetPtr, target);
    bytes.setAll(linkPathPtr, linkPath);
    expect(
      pathSymlink.ref([
        targetPtr,
        target.length,
        3,
        linkPathPtr,
        linkPath.length,
      ]),
      0,
    );
    final link = Link('${temp.path}/link.txt');
    expect(
      FileSystemEntity.typeSync(link.path, followLinks: false),
      FileSystemEntityType.link,
    );
    expect(link.targetSync(), 'target.txt');

    expect(
      pathReadlink.ref([
        3,
        linkPathPtr,
        linkPath.length,
        readlinkBufferPtr,
        32,
        readlinkUsedPtr,
      ]),
      0,
    );
    final readlinkUsed = data.getUint32(readlinkUsedPtr, Endian.little);
    expect(
      utf8.decode(
        bytes.sublist(readlinkBufferPtr, readlinkBufferPtr + readlinkUsed),
      ),
      'target.txt',
    );

    expect(pathUnlinkFile.ref([3, linkPathPtr, linkPath.length]), 0);
    expect(
      FileSystemEntity.typeSync(link.path, followLinks: false),
      FileSystemEntityType.notFound,
    );
    expect(File('${temp.path}/target.txt').readAsStringSync(), 'target');

    linkPath = utf8.encode('exists.txt');
    bytes.setAll(linkPathPtr, linkPath);
    expect(
      pathSymlink.ref([
        targetPtr,
        target.length,
        3,
        linkPathPtr,
        linkPath.length,
      ]),
      _errnoExist,
    );
    expect(
      pathReadlink.ref([
        3,
        linkPathPtr,
        linkPath.length,
        readlinkBufferPtr,
        32,
        readlinkUsedPtr,
      ]),
      _errnoInval,
    );

    target = utf8.encode('/absolute.txt');
    linkPath = utf8.encode('absolute-link.txt');
    bytes.setAll(targetPtr, target);
    bytes.setAll(linkPathPtr, linkPath);
    expect(
      pathSymlink.ref([
        targetPtr,
        target.length,
        3,
        linkPathPtr,
        linkPath.length,
      ]),
      _errnoNotcapable,
    );
    expect(Link('${temp.path}/absolute-link.txt').existsSync(), isFalse);

    target = utf8.encode('target.txt');
    linkPath = utf8.encode('missing/link.txt');
    bytes.setAll(targetPtr, target);
    bytes.setAll(linkPathPtr, linkPath);
    expect(
      pathSymlink.ref([
        targetPtr,
        target.length,
        3,
        linkPathPtr,
        linkPath.length,
      ]),
      _errnoNoent,
    );
  });

  test('native host symlinks resolve only inside preopens', () async {
    final temp = await Directory.systemTemp.createTemp(
      'wasd_host_symlink_resolve_',
    );
    addTearDown(() => temp.delete(recursive: true));
    final outside = File('${temp.path}_outside.txt')
      ..writeAsStringSync('outside');
    final outsideDirectory = Directory('${temp.path}_outside_dir')
      ..createSync();
    File('${outsideDirectory.path}/escape.txt').writeAsStringSync('escape');
    addTearDown(() {
      if (outside.existsSync()) {
        outside.deleteSync();
      }
      if (outsideDirectory.existsSync()) {
        outsideDirectory.deleteSync(recursive: true);
      }
    });
    File('${temp.path}/target.txt').writeAsStringSync('target');
    Link('${temp.path}/link.txt').createSync('target.txt');
    Link('${temp.path}/escape.txt').createSync(outside.absolute.path);
    Link('${temp.path}/dangling.txt').createSync('missing.txt');
    Link('${temp.path}/chain.txt').createSync('dangling.txt');
    Link('${temp.path}/self.txt').createSync('self.txt');
    Link('${temp.path}/cycle-a').createSync('cycle-b');
    Link('${temp.path}/cycle-b').createSync('cycle-a');
    final directoryTarget = Directory('${temp.path}/dir')..createSync();
    File('${directoryTarget.path}/child.txt').writeAsStringSync('child');
    Link('${temp.path}/dir_link').createSync('dir');

    final wasi = WASI.preview1(preopens: {'/host': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathOpen = preview1['path_open'] as FunctionImportExportValue;
    final pathFilestatGet =
        preview1['path_filestat_get'] as FunctionImportExportValue;
    final fdRead = preview1['fd_read'] as FunctionImportExportValue;
    final fdReaddir = preview1['fd_readdir'] as FunctionImportExportValue;
    final fdClose = preview1['fd_close'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    const pathPtr = 1024;
    const filestatPtr = 1088;
    const openedFdPtr = 1160;
    const iovPtr = 1184;
    const readBufferPtr = 1216;
    const readCountPtr = 1248;
    const direntsPtr = 1280;
    const bufusedPtr = 1600;

    final linkPath = utf8.encode('link.txt');
    bytes.setAll(pathPtr, linkPath);
    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        linkPath.length,
        0,
        _rightFdRead,
        0,
        0,
        openedFdPtr,
      ]),
      _errnoLoop,
    );

    expect(
      pathFilestatGet.ref([3, 0, pathPtr, linkPath.length, filestatPtr]),
      0,
    );
    expect(bytes[filestatPtr + _filestatFiletypeOffset], _filetypeSymbolicLink);
    expect(
      data.getUint64(filestatPtr + _filestatSizeOffset, Endian.little),
      'target.txt'.length,
    );

    expect(
      pathFilestatGet.ref([3, 1, pathPtr, linkPath.length, filestatPtr]),
      0,
    );
    expect(bytes[filestatPtr + _filestatFiletypeOffset], _filetypeRegularFile);
    expect(
      data.getUint64(filestatPtr + _filestatSizeOffset, Endian.little),
      'target'.length,
    );

    expect(
      pathOpen.ref([
        3,
        1,
        pathPtr,
        linkPath.length,
        0,
        _rightFdRead,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final openedFd = data.getUint32(openedFdPtr, Endian.little);
    _writeSingleIov(
      bytes: bytes,
      data: data,
      iovPtr: iovPtr,
      bufferPtr: readBufferPtr,
      value: '------',
    );
    expect(fdRead.ref([openedFd, iovPtr, 1, readCountPtr]), 0);
    expect(data.getUint32(readCountPtr, Endian.little), 'target'.length);
    expect(
      utf8.decode(
        bytes.sublist(readBufferPtr, readBufferPtr + 'target'.length),
      ),
      'target',
    );
    expect(fdClose.ref([openedFd]), 0);

    final dirLinkPath = utf8.encode('dir_link');
    bytes.setAll(pathPtr, dirLinkPath);
    expect(
      pathFilestatGet.ref([3, 1, pathPtr, dirLinkPath.length, filestatPtr]),
      0,
    );
    expect(bytes[filestatPtr + _filestatFiletypeOffset], _filetypeDirectory);
    expect(
      pathOpen.ref([
        3,
        1,
        pathPtr,
        dirLinkPath.length,
        _oflagDirectory,
        _rightFdReaddir,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final dirFd = data.getUint32(openedFdPtr, Endian.little);
    expect(fdReaddir.ref([dirFd, direntsPtr, 256, 0, bufusedPtr]), 0);
    final bufused = data.getUint32(bufusedPtr, Endian.little);
    final entries = _readDirents(bytes, data, direntsPtr, bufused);
    expect(entries.map((entry) => entry.name).toList(), [
      '.',
      '..',
      'child.txt',
    ]);
    expect(entries.map((entry) => entry.type).toList(), [
      _filetypeDirectory,
      _filetypeDirectory,
      _filetypeRegularFile,
    ]);
    Link('${temp.path}/dir_link')
      ..deleteSync()
      ..createSync(outsideDirectory.absolute.path);
    bytes.fillRange(direntsPtr, direntsPtr + 256, 0);
    expect(fdReaddir.ref([dirFd, direntsPtr, 256, 0, bufusedPtr]), 0);
    final stableBufused = data.getUint32(bufusedPtr, Endian.little);
    final stableEntries = _readDirents(bytes, data, direntsPtr, stableBufused);
    expect(stableEntries.map((entry) => entry.name).toList(), [
      '.',
      '..',
      'child.txt',
    ]);
    expect(fdClose.ref([dirFd]), 0);

    final escapePath = utf8.encode('escape.txt');
    bytes.setAll(pathPtr, escapePath);
    expect(
      pathOpen.ref([
        3,
        1,
        pathPtr,
        escapePath.length,
        0,
        _rightFdRead,
        0,
        0,
        openedFdPtr,
      ]),
      _errnoNotcapable,
    );
    expect(
      pathFilestatGet.ref([3, 1, pathPtr, escapePath.length, filestatPtr]),
      _errnoNotcapable,
    );

    final chainPath = utf8.encode('chain.txt');
    bytes.setAll(pathPtr, chainPath);
    expect(
      pathOpen.ref([
        3,
        1,
        pathPtr,
        chainPath.length,
        0,
        _rightFdRead,
        0,
        0,
        openedFdPtr,
      ]),
      _errnoNoent,
    );
    expect(
      pathFilestatGet.ref([3, 1, pathPtr, chainPath.length, filestatPtr]),
      _errnoNoent,
    );

    for (final name in ['self.txt', 'cycle-a']) {
      final path = utf8.encode(name);
      bytes.setAll(pathPtr, path);
      expect(
        pathOpen.ref([
          3,
          1,
          pathPtr,
          path.length,
          0,
          _rightFdRead,
          0,
          0,
          openedFdPtr,
        ]),
        _errnoLoop,
        reason: name,
      );
      expect(
        pathFilestatGet.ref([3, 1, pathPtr, path.length, filestatPtr]),
        _errnoLoop,
        reason: name,
      );
    }
  });

  test('native root host preopens permit contained symlink targets', () async {
    final temp = await Directory.systemTemp.createTemp(
      'wasd_root_host_symlink_',
    );
    addTearDown(() => temp.delete(recursive: true));
    File('${temp.path}/target.txt').writeAsStringSync('root target');
    Link('${temp.path}/link.txt').createSync('target.txt');

    // On Windows the checkout and the temporary directory can be on
    // different drives. Mount the root of the volume that contains the link.
    var volume = temp.absolute;
    while (volume.parent.path != volume.path) {
      volume = volume.parent;
    }
    final rootPath = volume.path;
    final guestPath =
        '${temp.absolute.path.substring(rootPath.length)}/link.txt'.replaceAll(
          '\\',
          '/',
        );

    final wasi = WASI.preview1(preopens: {'/': rootPath});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathOpen = preview1['path_open'] as FunctionImportExportValue;
    final fdRead = preview1['fd_read'] as FunctionImportExportValue;
    final fdClose = preview1['fd_close'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    final path = utf8.encode(guestPath);
    const pathPtr = 1024;
    const openedFdPtr = 1160;
    const iovPtr = 1184;
    const readBufferPtr = 1216;
    const readCountPtr = 1248;
    bytes.setAll(pathPtr, path);

    expect(
      pathOpen.ref([
        3,
        1,
        pathPtr,
        path.length,
        0,
        _rightFdRead,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final openedFd = data.getUint32(openedFdPtr, Endian.little);
    _writeSingleIov(
      bytes: bytes,
      data: data,
      iovPtr: iovPtr,
      bufferPtr: readBufferPtr,
      value: '-----------',
    );
    expect(fdRead.ref([openedFd, iovPtr, 1, readCountPtr]), 0);
    expect(data.getUint32(readCountPtr, Endian.little), 'root target'.length);
    expect(
      utf8.decode(
        bytes.sublist(readBufferPtr, readBufferPtr + 'root target'.length),
      ),
      'root target',
    );
    expect(fdClose.ref([openedFd]), 0);
  });

  test('native root preopens map host filesystem children', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_root_host_fs_');
    addTearDown(() => temp.delete(recursive: true));
    File('${temp.path}/root.txt').writeAsStringSync('root-backed');

    final wasi = WASI.preview1(preopens: {'/': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathOpen = preview1['path_open'] as FunctionImportExportValue;
    final fdClose = preview1['fd_close'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    final path = utf8.encode('root.txt');
    const pathPtr = 1024;
    const openedFdPtr = 1056;
    bytes.setAll(pathPtr, path);

    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        path.length,
        0,
        _rightFdRead,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    expect(fdClose.ref([data.getUint32(openedFdPtr, Endian.little)]), 0);
  });

  test('native path_filestat_get reports host filesystem metadata', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_host_stat_');
    addTearDown(() => temp.delete(recursive: true));
    File('${temp.path}/data.txt').writeAsStringSync('metadata');
    Directory('${temp.path}/assets').createSync();

    final wasi = WASI.preview1(preopens: {'/host': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathFilestatGet =
        preview1['path_filestat_get'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    const pathPtr = 1024;
    const filestatPtr = 1088;

    final filePath = utf8.encode('data.txt');
    bytes.setAll(pathPtr, filePath);
    expect(
      pathFilestatGet.ref([3, 0, pathPtr, filePath.length, filestatPtr]),
      0,
    );
    expect(bytes[filestatPtr + _filestatFiletypeOffset], _filetypeRegularFile);
    expect(
      data.getUint64(filestatPtr + _filestatSizeOffset, Endian.little),
      'metadata'.length,
    );

    final directoryPath = utf8.encode('assets');
    bytes.setAll(pathPtr, directoryPath);
    expect(
      pathFilestatGet.ref([3, 0, pathPtr, directoryPath.length, filestatPtr]),
      0,
    );
    expect(bytes[filestatPtr + _filestatFiletypeOffset], _filetypeDirectory);

    final missingPath = utf8.encode('missing.txt');
    bytes.setAll(pathPtr, missingPath);
    expect(
      pathFilestatGet.ref([3, 0, pathPtr, missingPath.length, filestatPtr]),
      _errnoNoent,
    );
  });

  test('native filestat set times updates host files', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_host_times_');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/data.txt')..writeAsStringSync('metadata');

    final wasi = WASI.preview1(preopens: {'/host': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final fdClose = preview1['fd_close'] as FunctionImportExportValue;
    final pathOpen = preview1['path_open'] as FunctionImportExportValue;
    final fdFilestatGet =
        preview1['fd_filestat_get'] as FunctionImportExportValue;
    final fdFilestatSetTimes =
        preview1['fd_filestat_set_times'] as FunctionImportExportValue;
    final pathFilestatGet =
        preview1['path_filestat_get'] as FunctionImportExportValue;
    final pathFilestatSetTimes =
        preview1['path_filestat_set_times'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    final path = utf8.encode('data.txt');
    const pathPtr = 1024;
    const openedFdPtr = 1056;
    const filestatPtr = 1088;
    const timeFlags = 1 | 4;
    final fdAccessTime = _hostTimeNanos(DateTime.utc(2024, 1, 2, 3, 4, 5));
    final fdModificationTime = _hostTimeNanos(
      DateTime.utc(2024, 1, 2, 3, 4, 6),
    );
    final pathAccessTime = _hostTimeNanos(DateTime.utc(2025, 2, 3, 4, 5, 6));
    final pathModificationTime = _hostTimeNanos(
      DateTime.utc(2025, 2, 3, 4, 5, 7),
    );
    bytes.setAll(pathPtr, path);

    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        path.length,
        0,
        _rightFdFilestatGet | _rightFdFilestatSetTimes,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final fd = data.getUint32(openedFdPtr, Endian.little);

    expect(
      fdFilestatSetTimes.ref([fd, fdAccessTime, fdModificationTime, timeFlags]),
      0,
    );
    expect(_hostTimeNanos(file.lastAccessedSync()), fdAccessTime);
    expect(_hostTimeNanos(file.lastModifiedSync()), fdModificationTime);
    expect(fdFilestatGet.ref([fd, filestatPtr]), 0);
    expect(_getUint64Le(data, filestatPtr + 40), fdAccessTime);
    expect(_getUint64Le(data, filestatPtr + 48), fdModificationTime);

    expect(
      pathFilestatSetTimes.ref([
        3,
        0,
        pathPtr,
        path.length,
        pathAccessTime,
        pathModificationTime,
        timeFlags,
      ]),
      0,
    );
    expect(_hostTimeNanos(file.lastAccessedSync()), pathAccessTime);
    expect(_hostTimeNanos(file.lastModifiedSync()), pathModificationTime);
    expect(pathFilestatGet.ref([3, 0, pathPtr, path.length, filestatPtr]), 0);
    expect(_getUint64Le(data, filestatPtr + 40), pathAccessTime);
    expect(_getUint64Le(data, filestatPtr + 48), pathModificationTime);
    if (!Platform.isWindows) {
      // The host replaced the path after opening it. The new file must not
      // receive the descriptor's update.
      file.renameSync('${temp.path}/original.txt');
      file.writeAsStringSync('replacement');
      final before = file.lastModifiedSync();
      final status = fdFilestatSetTimes.ref([
        fd,
        fdAccessTime,
        fdModificationTime,
        timeFlags,
      ]);
      expect(status, 0);
      expect(file.lastModifiedSync(), before);
      expect(
        _hostTimeNanos(File('${temp.path}/original.txt').lastModifiedSync()),
        fdModificationTime,
      );
      expect(fdFilestatGet.ref([fd, filestatPtr]), 0);
      expect(_getUint64Le(data, filestatPtr + 48), fdModificationTime);
    }
    expect(fdClose.ref([fd]), 0);
  });

  test(
    'native host path_filestat_set_times updates directories and nofollow symlinks',
    () async {
      if (Platform.isWindows) {
        markTestSkipped('host symlink timestamp semantics are POSIX-specific');
        return;
      }

      final temp = await Directory.systemTemp.createTemp(
        'wasd_host_path_times_',
      );
      addTearDown(() => temp.delete(recursive: true));
      final directory = Directory('${temp.path}/assets')..createSync();
      final target = File('${temp.path}/target.txt')
        ..writeAsStringSync('target');
      Link('${temp.path}/link.txt').createSync('target.txt');
      final targetModifiedBefore = _hostTimeNanos(target.lastModifiedSync());

      final wasi = WASI.preview1(preopens: {'/host': temp.path});
      final result = await WebAssembly.instantiate(
        wasiStartModuleBytes().buffer,
        wasi.imports,
      );
      final instance = result.instance;
      final preview1 = wasi.imports['wasi_snapshot_preview1']!;
      final pathFilestatGet =
          preview1['path_filestat_get'] as FunctionImportExportValue;
      final pathFilestatSetTimes =
          preview1['path_filestat_set_times'] as FunctionImportExportValue;
      final memory =
          (instance.exports['memory'] as MemoryImportExportValue).ref;
      wasi.finalizeBindings(instance, memory: memory);

      final bytes = Uint8List.view(memory.buffer);
      final data = ByteData.view(memory.buffer);
      const pathPtr = 1024;
      const filestatPtr = 1088;
      const mtimeOnly = 4;
      final directoryMtime = _hostTimeNanos(DateTime.utc(2024, 6, 7, 8, 9, 10));
      final symlinkMtime = _hostTimeNanos(DateTime.utc(2025, 7, 8, 9, 10, 11));

      final directoryPath = utf8.encode('assets');
      bytes.setAll(pathPtr, directoryPath);
      expect(
        pathFilestatSetTimes.ref([
          3,
          0,
          pathPtr,
          directoryPath.length,
          0,
          directoryMtime,
          mtimeOnly,
        ]),
        0,
      );
      expect(_hostTimeNanos(directory.statSync().modified), directoryMtime);
      expect(
        pathFilestatGet.ref([3, 0, pathPtr, directoryPath.length, filestatPtr]),
        0,
      );
      expect(bytes[filestatPtr + _filestatFiletypeOffset], _filetypeDirectory);
      expect(_getUint64Le(data, filestatPtr + 48), directoryMtime);

      final symlinkPath = utf8.encode('link.txt');
      bytes.setAll(pathPtr, symlinkPath);
      expect(
        pathFilestatSetTimes.ref([
          3,
          0,
          pathPtr,
          symlinkPath.length,
          0,
          symlinkMtime,
          mtimeOnly,
        ]),
        0,
      );
      expect(_hostTimeNanos(target.lastModifiedSync()), targetModifiedBefore);
      expect(
        pathFilestatGet.ref([3, 0, pathPtr, symlinkPath.length, filestatPtr]),
        0,
      );
      expect(
        bytes[filestatPtr + _filestatFiletypeOffset],
        _filetypeSymbolicLink,
      );
      expect(_getUint64Le(data, filestatPtr + 48), symlinkMtime);
    },
  );

  test('native fd_readdir lists host directory entries', () async {
    final temp = await Directory.systemTemp.createTemp('wasd_host_readdir_');
    addTearDown(() => temp.delete(recursive: true));
    final assets = Directory('${temp.path}/assets')..createSync();
    File('${assets.path}/b.txt').writeAsStringSync('b');
    File('${assets.path}/a.txt').writeAsStringSync('a');
    Directory('${assets.path}/sub').createSync();

    final wasi = WASI.preview1(preopens: {'/host': temp.path});
    final result = await WebAssembly.instantiate(
      wasiStartModuleBytes().buffer,
      wasi.imports,
    );
    final instance = result.instance;
    final preview1 = wasi.imports['wasi_snapshot_preview1']!;
    final pathOpen = preview1['path_open'] as FunctionImportExportValue;
    final pathCreateDirectory =
        preview1['path_create_directory'] as FunctionImportExportValue;
    final pathRemoveDirectory =
        preview1['path_remove_directory'] as FunctionImportExportValue;
    final pathUnlinkFile =
        preview1['path_unlink_file'] as FunctionImportExportValue;
    final fdReaddir = preview1['fd_readdir'] as FunctionImportExportValue;
    final fdClose = preview1['fd_close'] as FunctionImportExportValue;
    final memory = (instance.exports['memory'] as MemoryImportExportValue).ref;
    wasi.finalizeBindings(instance, memory: memory);

    final bytes = Uint8List.view(memory.buffer);
    final data = ByteData.view(memory.buffer);
    final path = utf8.encode('assets');
    const pathPtr = 1024;
    const openedFdPtr = 1056;
    const direntsPtr = 1088;
    const bufusedPtr = 1408;
    const recreatedPathPtr = 1424;
    const childNamePtr = 1488;
    bytes.setAll(pathPtr, path);

    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        path.length,
        _oflagDirectory,
        _rightFdReaddir | _rightPathOpen,
        _rightFdRead,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final dirFd = data.getUint32(openedFdPtr, Endian.little);

    expect(fdReaddir.ref([dirFd, direntsPtr, 256, 0, bufusedPtr]), 0);
    final bufused = data.getUint32(bufusedPtr, Endian.little);
    final entries = _readDirents(bytes, data, direntsPtr, bufused);
    expect(entries.map((entry) => entry.name).toList(), [
      '.',
      '..',
      'a.txt',
      'b.txt',
      'sub',
    ]);
    expect(entries.map((entry) => entry.type).toList(), [
      _filetypeDirectory,
      _filetypeDirectory,
      _filetypeRegularFile,
      _filetypeRegularFile,
      _filetypeDirectory,
    ]);
    expect(entries.map((entry) => entry.next).toList(), [1, 2, 3, 4, 5]);

    File('${assets.path}/c.txt').writeAsStringSync('c');
    bytes.fillRange(direntsPtr, direntsPtr + 256, 0);
    expect(fdReaddir.ref([dirFd, direntsPtr, 256, 0, bufusedPtr]), 0);
    final refreshedBufused = data.getUint32(bufusedPtr, Endian.little);
    final refreshedEntries = _readDirents(
      bytes,
      data,
      direntsPtr,
      refreshedBufused,
    );
    expect(refreshedEntries.map((entry) => entry.name).toList(), [
      '.',
      '..',
      'a.txt',
      'b.txt',
      'c.txt',
      'sub',
    ]);

    for (final child in ['a.txt', 'b.txt', 'c.txt']) {
      final childPath = utf8.encode('assets/$child');
      bytes.setAll(recreatedPathPtr, childPath);
      expect(pathUnlinkFile.ref([3, recreatedPathPtr, childPath.length]), 0);
    }
    final subPath = utf8.encode('assets/sub');
    bytes.setAll(recreatedPathPtr, subPath);
    expect(pathRemoveDirectory.ref([3, recreatedPathPtr, subPath.length]), 0);
    bytes.setAll(pathPtr, path);
    expect(pathRemoveDirectory.ref([3, pathPtr, path.length]), 0);
    expect(assets.existsSync(), isFalse);

    bytes.fillRange(direntsPtr, direntsPtr + 256, 0);
    expect(fdReaddir.ref([dirFd, direntsPtr, 256, 0, bufusedPtr]), 0);
    final detachedBufused = data.getUint32(bufusedPtr, Endian.little);
    final detachedEntries = _readDirents(
      bytes,
      data,
      direntsPtr,
      detachedBufused,
    );
    expect(detachedEntries.map((entry) => entry.name).toList(), [
      '.',
      '..',
      'a.txt',
      'b.txt',
      'c.txt',
      'sub',
    ]);

    bytes.setAll(pathPtr, path);
    expect(pathCreateDirectory.ref([3, pathPtr, path.length]), 0);
    final recreatedPath = utf8.encode('assets/recreated.txt');
    bytes.setAll(recreatedPathPtr, recreatedPath);
    expect(
      pathOpen.ref([
        3,
        0,
        recreatedPathPtr,
        recreatedPath.length,
        _oflagCreat,
        _rightFdRead,
        0,
        0,
        openedFdPtr,
      ]),
      0,
    );
    expect(fdClose.ref([data.getUint32(openedFdPtr, Endian.little)]), 0);
    final childName = utf8.encode('recreated.txt');
    bytes.setAll(childNamePtr, childName);
    expect(
      pathOpen.ref([
        dirFd,
        0,
        childNamePtr,
        childName.length,
        0,
        _rightFdRead,
        0,
        0,
        openedFdPtr,
      ]),
      _errnoNoent,
    );

    data.setUint32(bufusedPtr, 0xfeedface, Endian.little);
    bytes.fillRange(direntsPtr, direntsPtr + 32, 0xcc);
    expect(fdReaddir.ref([dirFd, direntsPtr, 0, 0, bufusedPtr]), 0);
    expect(data.getUint32(bufusedPtr, Endian.little), 0);
    expect(bytes.sublist(direntsPtr, direntsPtr + 32), everyElement(0xcc));

    expect(fdClose.ref([dirFd]), 0);

    bytes.setAll(pathPtr, path);
    expect(
      pathOpen.ref([
        3,
        0,
        pathPtr,
        path.length,
        _oflagDirectory,
        _rightFdReaddir | _rightPathOpen,
        _rightFdRead,
        0,
        openedFdPtr,
      ]),
      0,
    );
    final stale = data.getUint32(openedFdPtr, Endian.little);
    assets.renameSync('${temp.path}/saved');
    assets.createSync();
    File('${assets.path}/private').writeAsStringSync('new');
    expect(fdReaddir.ref([stale, direntsPtr, 256, 0, bufusedPtr]), 0);
    final names = _readDirents(
      bytes,
      data,
      direntsPtr,
      data.getUint32(bufusedPtr, Endian.little),
    ).map((entry) => entry.name);
    expect(names, isNot(contains('private')));
    bytes.setAll(childNamePtr, 'private'.codeUnits);
    expect(
      pathOpen.ref([
        stale,
        0,
        childNamePtr,
        7,
        0,
        _rightFdRead,
        0,
        0,
        openedFdPtr,
      ]),
      _errnoNoent,
    );
    expect(fdClose.ref([stale]), 0);
  });
}
