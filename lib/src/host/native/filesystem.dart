import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'directory.dart';
import 'posix_file.dart';
import 'stat.dart';
import 'windows_file.dart';
import '../filesystem.dart';

/// Opens the host directories granted to this guest.
Map<String, WASIFilesystemDirectory> nativePreopens(
  Map<String, String> preopens, {
  required bool canMutate,
}) {
  final filesystem = _NativeFilesystemState();
  final result = <String, WASIFilesystemDirectory>{};
  for (final entry in preopens.entries) {
    final path = preopenPath(entry.value);
    filesystem.addRoot(path);
    result[entry.key] = _nativeDirectory(
      path,
      canMutate: canMutate,
      filesystem: filesystem,
    );
  }
  return result;
}

WASIFilesystemDirectory _nativeDirectory(
  String hostPath, {
  required bool canMutate,
  required _NativeFilesystemState filesystem,
}) {
  final directory = filesystem.directory(io.Directory(hostPath).absolute.path);
  return WASIFilesystemDirectory.dynamic(
    canMutate: canMutate,
    createdFileCanMutate: canMutate,
    createdFileSupportsSync: true,
    createdFileSupportsSyncData: true,
    mutationContext: directory,
    metadata: () => _nativeMetadata(directory.path),
    entries: () => _listNativeDirectoryEntries(
      directory.path,
      canMutate: canMutate,
      filesystem: filesystem,
    ),
    resolveEntry: (name) => _resolveNativeDirectoryEntry(
      directory.path,
      name,
      canMutate: canMutate,
      filesystem: filesystem,
    ),
    createDirectory: canMutate
        ? (name) => _createNativeDirectoryChild(directory.path, name)
        : null,
    createFile: canMutate
        ? (name) => _createNativeFileChild(
            directory.path,
            name,
            canMutate: canMutate,
            filesystem: filesystem,
          )
        : null,
    link: canMutate
        ? (oldName, targetDirectory, newName) => _linkNativeChild(
            directory.path,
            oldName,
            targetDirectory,
            newName,
          )
        : null,
    rename: canMutate
        ? (oldName, targetDirectory, newName) => _renameNativeChild(
            directory.path,
            oldName,
            targetDirectory,
            newName,
            filesystem,
          )
        : null,
    symlink: canMutate
        ? (target, linkName) =>
              _symlinkNativeChild(directory.path, target, linkName)
        : null,
    readLink: (name) => _readNativeLinkChild(directory.path, name),
    setTimes: canMutate
        ? (update) => _setNativePathTimes(directory.path, update)
        : null,
    removeDirectory: canMutate
        ? (name) =>
              _removeNativeDirectoryChild(directory.path, name, filesystem)
        : null,
    unlinkFile: canMutate
        ? (name) => _unlinkNativeFileChild(directory.path, name, filesystem)
        : null,
  );
}

Iterable<WASIFilesystemDirectoryEntry> _listNativeDirectoryEntries(
  String directoryPath, {
  required bool canMutate,
  required _NativeFilesystemState filesystem,
}) sync* {
  final directory = io.Directory(directoryPath);
  if (!directory.existsSync()) {
    return;
  }
  for (final entity in directory.listSync(followLinks: false)) {
    final entry = _nativeEntryForPath(
      _basename(entity.path),
      entity.path,
      canMutate: canMutate,
      filesystem: filesystem,
    );
    if (entry != null) {
      yield entry;
    }
  }
}

WASIFilesystemDirectoryEntry? _resolveNativeDirectoryEntry(
  String directoryPath,
  String name, {
  required bool canMutate,
  required _NativeFilesystemState filesystem,
}) {
  if (!_isSafeNativeChildName(name)) {
    return null;
  }
  final path = _joinNative(directoryPath, name);
  return _nativeEntryForPath(
    name,
    path,
    canMutate: canMutate,
    filesystem: filesystem,
  );
}

WASIFilesystemDirectoryEntry? _nativeEntryForPath(
  String name,
  String path, {
  required bool canMutate,
  required _NativeFilesystemState filesystem,
}) {
  switch (io.FileSystemEntity.typeSync(path, followLinks: false)) {
    case io.FileSystemEntityType.directory:
      final directory = _nativeDirectory(
        path,
        canMutate: canMutate,
        filesystem: filesystem,
      );
      final state = _nativeDirectoryContext(directory)!;
      return WASIFilesystemDirectoryEntry.directory(
        name,
        directory: directory,
        metadata: () => _nativeMetadata(state.path),
        openDescriptor: state.openDescriptor,
        closeDescriptor: state.closeDescriptor,
      );
    case io.FileSystemEntityType.file:
      final kind = _nativeFileKind(path);
      if (kind != WASIFilesystemDescriptorKind.regularFile) {
        return WASIFilesystemDirectoryEntry.special(
          name,
          kind: kind,
          metadata: () => _nativeMetadata(path),
        );
      }
      final file = filesystem.file(path);
      return WASIFilesystemDirectoryEntry.regularFile(
        name,
        canMutate: canMutate,
        currentSize: file.currentSize,
        metadata: file.metadata,
        readChunk: file.readChunk,
        writeBytes: canMutate ? file.writeAt : null,
        advise: (_, _, _) => const WASIFilesystemResult.ok(),
        setSize: canMutate ? file.setSize : null,
        syncData: file.sync,
        sync: file.sync,
        setTimes: canMutate ? file.setTimes : null,
        openDescriptor: file.openDescriptor,
        closeDescriptor: file.closeDescriptor,
      );
    case io.FileSystemEntityType.link:
      final target = io.Link(path).targetSync();
      return WASIFilesystemDirectoryEntry.symbolicLink(
        name,
        target: target,
        metadata: () => _nativeMetadata(
          path,
          symlinkFallbackSize: BigInt.from(utf8.encode(target).length),
        ),
      );
    case io.FileSystemEntityType.pipe:
      return WASIFilesystemDirectoryEntry.special(
        name,
        kind: WASIFilesystemDescriptorKind.fifo,
        metadata: () => _nativeMetadata(path),
      );
    case io.FileSystemEntityType.unixDomainSock:
      return WASIFilesystemDirectoryEntry.special(
        name,
        kind: WASIFilesystemDescriptorKind.socket,
        metadata: () => _nativeMetadata(path),
      );
    case io.FileSystemEntityType.notFound:
      return null;
  }
  return null;
}

WASIFilesystemDescriptorKind _nativeFileKind(String path) {
  if (io.Platform.isWindows) {
    return WASIFilesystemDescriptorKind.regularFile;
  }
  try {
    return switch (io.FileStat.statSync(path).mode & 0xf000) {
      0x1000 => WASIFilesystemDescriptorKind.fifo,
      0x2000 => WASIFilesystemDescriptorKind.characterDevice,
      0x6000 => WASIFilesystemDescriptorKind.blockDevice,
      0x8000 => WASIFilesystemDescriptorKind.regularFile,
      0xc000 => WASIFilesystemDescriptorKind.socket,
      _ => WASIFilesystemDescriptorKind.other,
    };
  } on io.FileSystemException {
    return WASIFilesystemDescriptorKind.other;
  }
}

WASIFilesystemMetadata _nativeMetadata(
  String path, {
  BigInt? symlinkFallbackSize,
}) {
  try {
    final metadata = symlinkFallbackSize != null && io.Platform.isWindows
        ? null
        : _hostLstatMetadata(path);
    if (metadata != null) {
      return metadata;
    }
    if (symlinkFallbackSize != null) {
      return WASIFilesystemMetadata(size: symlinkFallbackSize);
    }
    final stat = io.FileStat.statSync(path);
    return WASIFilesystemMetadata(
      size: stat.size < 0 ? null : BigInt.from(stat.size),
      accessTimeNanos: _dateTimeNanos(stat.accessed),
      modificationTimeNanos: _dateTimeNanos(stat.modified),
      statusChangeTimeNanos: _dateTimeNanos(stat.changed),
    );
  } on io.FileSystemException {
    return const WASIFilesystemMetadata();
  }
}

WASIFilesystemMetadata? _hostLstatMetadata(String path) =>
    _metadataFromStat(nativeLstat(path));

WASIFilesystemMetadata? _hostDescriptorMetadata(int fd) =>
    _metadataFromStat(nativeFstat(fd));

WASIFilesystemMetadata? _metadataFromStat(NativeStat? stat) {
  if (stat == null) return null;
  return WASIFilesystemMetadata(
    linkCount: stat.linkCount,
    objectIdentity: stat.objectIdentity,
    size: stat.size,
    accessTimeNanos: stat.accessTimeNanos,
    modificationTimeNanos: stat.modificationTimeNanos,
    statusChangeTimeNanos: stat.statusChangeTimeNanos,
  );
}

BigInt _dateTimeNanos(DateTime value) =>
    BigInt.from(value.toUtc().microsecondsSinceEpoch) * BigInt.from(1000);

Uint8List _readNativeFileChunk(String path, BigInt offset, int maxBytes) {
  if (offset < BigInt.zero || maxBytes <= 0) {
    return Uint8List(0);
  }
  final file = io.File(path).openSync(mode: io.FileMode.read);
  try {
    final length = file.lengthSync();
    final start = offset > BigInt.from(length) ? length : offset.toInt();
    file.setPositionSync(start);
    final remaining = length - start;
    return file.readSync(remaining < maxBytes ? remaining : maxBytes);
  } finally {
    file.closeSync();
  }
}

Uint8List _readNativeFileDescriptorChunk(
  int descriptor,
  int offset,
  int maxBytes,
) {
  final dataPointer = malloc<ffi.Uint8>(maxBytes);
  try {
    final bytesRead = preadPosixFile(
      descriptor,
      dataPointer.cast<ffi.Void>(),
      maxBytes,
      offset,
    );
    if (bytesRead > 0) {
      return Uint8List.fromList(dataPointer.asTypedList(bytesRead));
    }
    if (bytesRead == 0) return Uint8List(0);
    throw StateError('Unable to read native file descriptor.');
  } finally {
    malloc.free(dataPointer);
  }
}

WASIFilesystemResult _linkNativeChild(
  String directoryPath,
  String oldName,
  WASIFilesystemDirectory targetDirectory,
  String newName,
) {
  if (!_isSafeNativeChildName(oldName) || !_isSafeNativeChildName(newName)) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  final targetContext = _nativeDirectoryContext(targetDirectory);
  if (targetContext == null) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  final oldPath = _joinNative(directoryPath, oldName);
  final newPath = _joinNative(targetContext.path, newName);
  final oldType = io.FileSystemEntity.typeSync(oldPath, followLinks: false);
  if (oldType == io.FileSystemEntityType.notFound) {
    return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
  }
  if (oldType == io.FileSystemEntityType.directory) {
    return const WASIFilesystemResult.error(WASIFilesystemError.notPermitted);
  }
  if (io.FileSystemEntity.typeSync(newPath, followLinks: false) !=
      io.FileSystemEntityType.notFound) {
    return const WASIFilesystemResult.error(WASIFilesystemError.exist);
  }
  try {
    if (!_nativeHardLink(oldPath, newPath)) {
      return const WASIFilesystemResult.error(WASIFilesystemError.io);
    }
    return const WASIFilesystemResult.ok();
  } on io.FileSystemException catch (error) {
    return _nativeMutationFailure(newPath, error);
  }
}

WASIFilesystemResult _renameNativeChild(
  String directoryPath,
  String oldName,
  WASIFilesystemDirectory targetDirectory,
  String newName,
  _NativeFilesystemState filesystem,
) {
  if (!_isSafeNativeChildName(oldName) || !_isSafeNativeChildName(newName)) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  final targetContext = _nativeDirectoryContext(targetDirectory);
  if (targetContext == null) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  final oldPath = _joinNative(directoryPath, oldName);
  final newPath = _joinNative(targetContext.path, newName);
  final oldType = io.FileSystemEntity.typeSync(oldPath, followLinks: false);
  if (oldType == io.FileSystemEntityType.notFound) {
    return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
  }
  if (oldPath != newPath) {
    final prepared = filesystem.prepareRename(oldPath, newPath);
    if (!prepared.isOk) return prepared;
  }
  try {
    switch (oldType) {
      case io.FileSystemEntityType.directory:
        io.Directory(oldPath).renameSync(newPath);
      case io.FileSystemEntityType.link:
        io.Link(oldPath).renameSync(newPath);
      case io.FileSystemEntityType.file:
        io.File(oldPath).renameSync(newPath);
      case io.FileSystemEntityType.pipe:
      case io.FileSystemEntityType.unixDomainSock:
      case io.FileSystemEntityType.notFound:
        return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
    }
    filesystem.rename(oldPath, newPath);
    return const WASIFilesystemResult.ok();
  } on io.FileSystemException catch (error) {
    return _nativeMutationFailure(oldPath, error);
  }
}

WASIFilesystemResult _symlinkNativeChild(
  String directoryPath,
  String target,
  String linkName,
) {
  if (target.contains('\u0000') || !_isSafeNativeChildName(linkName)) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  final linkPath = _joinNative(directoryPath, linkName);
  if (io.FileSystemEntity.typeSync(linkPath, followLinks: false) !=
      io.FileSystemEntityType.notFound) {
    return const WASIFilesystemResult.error(WASIFilesystemError.exist);
  }
  try {
    io.Link(linkPath).createSync(target);
    return const WASIFilesystemResult.ok();
  } on io.FileSystemException catch (error) {
    return _nativeMutationFailure(linkPath, error);
  }
}

WASIFilesystemReadLinkResult _readNativeLinkChild(
  String directoryPath,
  String name,
) {
  if (!_isSafeNativeChildName(name)) {
    return const WASIFilesystemReadLinkResult.error(
      WASIFilesystemError.invalid,
    );
  }
  final path = _joinNative(directoryPath, name);
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  if (type == io.FileSystemEntityType.notFound) {
    return const WASIFilesystemReadLinkResult.error(
      WASIFilesystemError.noEntry,
    );
  }
  if (type != io.FileSystemEntityType.link) {
    return const WASIFilesystemReadLinkResult.error(
      WASIFilesystemError.invalid,
    );
  }
  try {
    return WASIFilesystemReadLinkResult.ok(io.Link(path).targetSync());
  } on io.FileSystemException {
    return const WASIFilesystemReadLinkResult.error(WASIFilesystemError.io);
  }
}

WASIFilesystemDirectoryEntry? _createNativeFileChild(
  String directoryPath,
  String name, {
  required bool canMutate,
  required _NativeFilesystemState filesystem,
}) {
  if (!_isSafeNativeChildName(name)) {
    return null;
  }
  final path = _joinNative(directoryPath, name);
  if (io.FileSystemEntity.typeSync(path, followLinks: false) !=
      io.FileSystemEntityType.notFound) {
    return null;
  }
  try {
    io.File(path).createSync(exclusive: true);
  } on io.FileSystemException {
    return null;
  }
  return _nativeEntryForPath(
    name,
    path,
    canMutate: canMutate,
    filesystem: filesystem,
  );
}

WASIFilesystemResult _createNativeDirectoryChild(
  String directoryPath,
  String name,
) {
  if (!_isSafeNativeChildName(name)) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  final path = _joinNative(directoryPath, name);
  if (io.FileSystemEntity.typeSync(path, followLinks: false) !=
      io.FileSystemEntityType.notFound) {
    return const WASIFilesystemResult.error(WASIFilesystemError.exist);
  }
  try {
    io.Directory(path).createSync();
    return const WASIFilesystemResult.ok();
  } on io.FileSystemException catch (error) {
    return _nativeMutationFailure(path, error);
  }
}

WASIFilesystemResult _removeNativeDirectoryChild(
  String directoryPath,
  String name,
  _NativeFilesystemState filesystem,
) {
  if (!_isSafeNativeChildName(name)) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  final path = _joinNative(directoryPath, name);
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  if (type == io.FileSystemEntityType.notFound) {
    return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
  }
  if (type != io.FileSystemEntityType.directory) {
    return const WASIFilesystemResult.error(WASIFilesystemError.notDirectory);
  }
  final directory = io.Directory(path);
  try {
    if (directory.listSync(followLinks: false).isNotEmpty) {
      return const WASIFilesystemResult.error(WASIFilesystemError.notEmpty);
    }
    final prepared = filesystem.prepareUnlink(path);
    if (!prepared.isOk) return prepared;
    directory.deleteSync();
    filesystem.unlinkDirectory(path);
    return const WASIFilesystemResult.ok();
  } on io.FileSystemException catch (error) {
    return _nativeMutationFailure(path, error);
  }
}

WASIFilesystemResult _unlinkNativeFileChild(
  String directoryPath,
  String name,
  _NativeFilesystemState filesystem,
) {
  if (!_isSafeNativeChildName(name)) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  final path = _joinNative(directoryPath, name);
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  if (type == io.FileSystemEntityType.notFound) {
    return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
  }
  if (type == io.FileSystemEntityType.directory) {
    return const WASIFilesystemResult.error(WASIFilesystemError.isDirectory);
  }
  final prepared = filesystem.prepareUnlink(path);
  if (!prepared.isOk) return prepared;
  try {
    io.File(path).deleteSync();
    filesystem.unlink(path);
    return const WASIFilesystemResult.ok();
  } on io.FileSystemException catch (error) {
    return _nativeMutationFailure(path, error);
  }
}

WASIFilesystemResult _writeNativeFileAt(
  String path,
  BigInt offset,
  Uint8List bytes,
) {
  if (offset < BigInt.zero || offset > _maxI64) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  if (type == io.FileSystemEntityType.notFound) {
    return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
  }
  if (type == io.FileSystemEntityType.directory) {
    return const WASIFilesystemResult.error(WASIFilesystemError.isDirectory);
  }
  if (bytes.isEmpty) {
    return const WASIFilesystemResult.ok();
  }
  if (supportsPosixDescriptorIo) {
    return _posixWriteNativeFileAt(path, offset.toInt(), bytes);
  }
  return _dartWriteNativeFileAt(path, offset.toInt(), bytes);
}

WASIFilesystemResult _setNativeFileSize(String path, BigInt size) {
  if (size < BigInt.zero || size > _maxI64) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  if (type == io.FileSystemEntityType.notFound) {
    return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
  }
  if (type == io.FileSystemEntityType.directory) {
    return const WASIFilesystemResult.error(WASIFilesystemError.isDirectory);
  }
  if (supportsPosixDescriptorIo) {
    return _posixSetNativeFileSize(path, size.toInt());
  }
  return _dartSetNativeFileSize(path, size.toInt());
}

WASIFilesystemResult _syncNativeFile(String path) {
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  if (type == io.FileSystemEntityType.notFound) {
    return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
  }
  if (type != io.FileSystemEntityType.file) {
    return const WASIFilesystemResult.error(WASIFilesystemError.unsupported);
  }
  io.RandomAccessFile? file;
  try {
    file = io.File(path).openSync(mode: io.FileMode.append);
    file.flushSync();
    file.closeSync();
    file = null;
    return const WASIFilesystemResult.ok();
  } on io.FileSystemException catch (error) {
    return _nativeMutationFailure(path, error);
  } finally {
    try {
      file?.closeSync();
    } on io.FileSystemException {
      // Preserve the flush/open error result above.
    }
  }
}

WASIFilesystemResult _setNativePathTimes(
  String path,
  WASIFilesystemTimestampUpdate update,
) {
  if (!update.hasChanges) {
    return const WASIFilesystemResult.ok();
  }
  final accessTime = _dateTimeFromWasiNanos(update.accessTimeNanos);
  final modificationTime = _dateTimeFromWasiNanos(update.modificationTimeNanos);
  if ((update.accessTimeNanos != null && accessTime == null) ||
      (update.modificationTimeNanos != null && modificationTime == null)) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  try {
    switch (type) {
      case io.FileSystemEntityType.file:
      case io.FileSystemEntityType.directory:
        if (!io.Platform.isWindows) {
          return _posixSetNativePathTimes(path, accessTime, modificationTime);
        }
        if (!windowsSetTimes(
          path,
          update.accessTimeNanos,
          update.modificationTimeNanos,
        )) {
          return _nativeMutationFailure(path);
        }
      case io.FileSystemEntityType.link:
        return const WASIFilesystemResult.error(
          WASIFilesystemError.unsupported,
        );
      case io.FileSystemEntityType.notFound:
        return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
      case io.FileSystemEntityType.pipe:
      case io.FileSystemEntityType.unixDomainSock:
        return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
    }
    return const WASIFilesystemResult.ok();
  } on io.FileSystemException catch (error) {
    return _nativeMutationFailure(path, error);
  } on ArgumentError {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
}

WASIFilesystemResult _posixSetNativePathTimes(
  String path,
  DateTime? accessTime,
  DateTime? modificationTime,
) {
  final stat = io.FileStat.statSync(path);
  final effectiveAccessTime = accessTime ?? stat.accessed;
  final effectiveModificationTime = modificationTime ?? stat.modified;
  final pathPointer = path.toNativeUtf8();
  final times = calloc<_PosixTimeval>(2);
  try {
    _writePosixTimeval(times, 0, effectiveAccessTime);
    _writePosixTimeval(times, 1, effectiveModificationTime);
    if (_posixUtimesFunction()(pathPointer, times) != 0) {
      if (io.FileSystemEntity.typeSync(path, followLinks: false) ==
          io.FileSystemEntityType.notFound) {
        return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
      }
      return const WASIFilesystemResult.error(WASIFilesystemError.io);
    }
    return const WASIFilesystemResult.ok();
  } catch (_) {
    return const WASIFilesystemResult.error(WASIFilesystemError.io);
  } finally {
    calloc.free(times);
    malloc.free(pathPointer);
  }
}

void _writePosixTimeval(
  ffi.Pointer<_PosixTimeval> times,
  int index,
  DateTime value,
) {
  final parts = _posixTimeParts(value);
  times[index].tvSec = parts.seconds;
  times[index].tvUsec = parts.microseconds;
}

({int seconds, int microseconds}) _posixTimeParts(DateTime value) {
  final totalMicroseconds = value.toUtc().microsecondsSinceEpoch;
  var seconds = totalMicroseconds ~/ 1000000;
  var microseconds = totalMicroseconds.remainder(1000000);
  if (microseconds < 0) {
    seconds--;
    microseconds += 1000000;
  }
  return (seconds: seconds, microseconds: microseconds);
}

WASIFilesystemResult _posixSetNativeDescriptorTimes(
  int fd,
  WASIFilesystemTimestampUpdate update,
) {
  if (!update.hasChanges) {
    return const WASIFilesystemResult.ok();
  }
  final accessTime = _dateTimeFromWasiNanos(update.accessTimeNanos);
  final modificationTime = _dateTimeFromWasiNanos(update.modificationTimeNanos);
  if ((update.accessTimeNanos != null && accessTime == null) ||
      (update.modificationTimeNanos != null && modificationTime == null)) {
    return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
  }
  try {
    final code = setPosixFileTimes(
      fd,
      update.accessTimeNanos,
      update.modificationTimeNanos,
    );
    return code == 0
        ? const WASIFilesystemResult.ok()
        : WASIFilesystemResult.error(
            _nativeMutationError(code) ?? WASIFilesystemError.io,
          );
  } on ArgumentError {
    return const WASIFilesystemResult.error(WASIFilesystemError.unsupported);
  }
}

DateTime? _dateTimeFromWasiNanos(BigInt? nanos) {
  if (nanos == null) {
    return null;
  }
  final microseconds = nanos ~/ BigInt.from(1000);
  if (!microseconds.isValidInt) {
    return null;
  }
  try {
    return DateTime.fromMicrosecondsSinceEpoch(
      microseconds.toInt(),
      isUtc: true,
    );
  } on ArgumentError {
    return null;
  } on UnsupportedError {
    return null;
  }
}

WASIFilesystemResult _posixWriteNativeFileAt(
  String path,
  int offset,
  Uint8List bytes,
) {
  final pathPointer = path.toNativeUtf8();
  final dataPointer = malloc<ffi.Uint8>(bytes.length);
  try {
    dataPointer.asTypedList(bytes.length).setAll(0, bytes);
    final fd = openPosixFile(pathPointer, _posixOpenWriteOnly);
    if (fd < 0) {
      return _nativeMutationFailure(path);
    }
    try {
      var writtenTotal = 0;
      while (writtenTotal < bytes.length) {
        final written = pwritePosixFile(
          fd,
          (dataPointer + writtenTotal).cast<ffi.Void>(),
          bytes.length - writtenTotal,
          offset + writtenTotal,
        );
        if (written <= 0) {
          return const WASIFilesystemResult.error(WASIFilesystemError.io);
        }
        writtenTotal += written;
      }
      return const WASIFilesystemResult.ok();
    } finally {
      closePosixFile(fd);
    }
  } catch (_) {
    return const WASIFilesystemResult.error(WASIFilesystemError.io);
  } finally {
    malloc.free(dataPointer);
    malloc.free(pathPointer);
  }
}

WASIFilesystemResult _posixSetNativeFileSize(String path, int size) {
  final pathPointer = path.toNativeUtf8();
  try {
    final fd = openPosixFile(pathPointer, _posixOpenWriteOnly);
    if (fd < 0) {
      return _nativeMutationFailure(path);
    }
    try {
      if (truncatePosixFile(fd, size) != 0) {
        return const WASIFilesystemResult.error(WASIFilesystemError.io);
      }
      return const WASIFilesystemResult.ok();
    } finally {
      closePosixFile(fd);
    }
  } catch (_) {
    return const WASIFilesystemResult.error(WASIFilesystemError.io);
  } finally {
    malloc.free(pathPointer);
  }
}

WASIFilesystemResult _dartWriteNativeFileAt(
  String path,
  int offset,
  Uint8List bytes,
) {
  io.RandomAccessFile? file;
  try {
    file = io.File(path).openSync(mode: io.FileMode.writeOnlyAppend);
    file.setPositionSync(offset);
    file.writeFromSync(bytes);
    file.closeSync();
    file = null;
    return const WASIFilesystemResult.ok();
  } on io.FileSystemException catch (error) {
    return _nativeMutationFailure(path, error);
  } finally {
    try {
      file?.closeSync();
    } on io.FileSystemException {
      // Preserve the open, seek, or write result above.
    }
  }
}

WASIFilesystemResult _dartSetNativeFileSize(String path, int size) {
  io.RandomAccessFile? file;
  try {
    file = io.File(path).openSync(mode: io.FileMode.writeOnlyAppend);
    file.truncateSync(size);
    file.closeSync();
    file = null;
    return const WASIFilesystemResult.ok();
  } on io.FileSystemException catch (error) {
    return _nativeMutationFailure(path, error);
  } finally {
    try {
      file?.closeSync();
    } on io.FileSystemException {
      // Preserve the open or truncate result above.
    }
  }
}

WASIFilesystemResult _nativeMutationFailure(
  String path, [
  io.FileSystemException? exception,
]) {
  final mapped = _nativeMutationError(exception?.osError?.errorCode);
  if (mapped != null) {
    return WASIFilesystemResult.error(mapped);
  }
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  return switch (type) {
    io.FileSystemEntityType.notFound => const WASIFilesystemResult.error(
      WASIFilesystemError.noEntry,
    ),
    io.FileSystemEntityType.directory => const WASIFilesystemResult.error(
      WASIFilesystemError.isDirectory,
    ),
    _ => const WASIFilesystemResult.error(WASIFilesystemError.io),
  };
}

WASIFilesystemError? _nativeMutationError(int? errorCode) {
  if (errorCode == null) {
    return null;
  }
  if (io.Platform.isWindows) {
    return switch (errorCode) {
      2 || 3 => WASIFilesystemError.noEntry,
      5 => WASIFilesystemError.access,
      32 => WASIFilesystemError.busy,
      80 || 183 => WASIFilesystemError.exist,
      112 => WASIFilesystemError.insufficientSpace,
      206 => WASIFilesystemError.nameTooLong,
      267 => WASIFilesystemError.notDirectory,
      _ => null,
    };
  }
  final darwin = io.Platform.isMacOS || io.Platform.isIOS;
  if (darwin) {
    return switch (errorCode) {
      1 => WASIFilesystemError.notPermitted,
      2 => WASIFilesystemError.noEntry,
      4 => WASIFilesystemError.interrupted,
      5 => WASIFilesystemError.io,
      6 => WASIFilesystemError.noSuchDevice,
      9 => WASIFilesystemError.badDescriptor,
      11 => WASIFilesystemError.deadlock,
      12 => WASIFilesystemError.insufficientMemory,
      13 => WASIFilesystemError.access,
      16 => WASIFilesystemError.busy,
      17 => WASIFilesystemError.exist,
      18 => WASIFilesystemError.crossDevice,
      19 => WASIFilesystemError.noDevice,
      20 => WASIFilesystemError.notDirectory,
      21 => WASIFilesystemError.isDirectory,
      22 => WASIFilesystemError.invalid,
      25 => WASIFilesystemError.noTty,
      26 => WASIFilesystemError.textFileBusy,
      27 => WASIFilesystemError.fileTooLarge,
      28 => WASIFilesystemError.insufficientSpace,
      29 => WASIFilesystemError.invalidSeek,
      30 => WASIFilesystemError.readOnly,
      31 => WASIFilesystemError.tooManyLinks,
      32 => WASIFilesystemError.pipe,
      36 => WASIFilesystemError.inProgress,
      37 => WASIFilesystemError.already,
      40 => WASIFilesystemError.messageSize,
      62 => WASIFilesystemError.loop,
      63 => WASIFilesystemError.nameTooLong,
      66 => WASIFilesystemError.notEmpty,
      69 => WASIFilesystemError.quota,
      77 => WASIFilesystemError.noLock,
      84 => WASIFilesystemError.overflow,
      102 => WASIFilesystemError.unsupported,
      104 => WASIFilesystemError.notRecoverable,
      _ => null,
    };
  }
  return switch (errorCode) {
    1 => WASIFilesystemError.notPermitted,
    2 => WASIFilesystemError.noEntry,
    4 => WASIFilesystemError.interrupted,
    5 => WASIFilesystemError.io,
    6 => WASIFilesystemError.noSuchDevice,
    9 => WASIFilesystemError.badDescriptor,
    12 => WASIFilesystemError.insufficientMemory,
    13 => WASIFilesystemError.access,
    16 => WASIFilesystemError.busy,
    17 => WASIFilesystemError.exist,
    18 => WASIFilesystemError.crossDevice,
    19 => WASIFilesystemError.noDevice,
    20 => WASIFilesystemError.notDirectory,
    21 => WASIFilesystemError.isDirectory,
    22 => WASIFilesystemError.invalid,
    25 => WASIFilesystemError.noTty,
    26 => WASIFilesystemError.textFileBusy,
    27 => WASIFilesystemError.fileTooLarge,
    28 => WASIFilesystemError.insufficientSpace,
    29 => WASIFilesystemError.invalidSeek,
    30 => WASIFilesystemError.readOnly,
    31 => WASIFilesystemError.tooManyLinks,
    32 => WASIFilesystemError.pipe,
    35 => WASIFilesystemError.deadlock,
    36 => WASIFilesystemError.nameTooLong,
    37 => WASIFilesystemError.noLock,
    39 => WASIFilesystemError.notEmpty,
    40 => WASIFilesystemError.loop,
    75 => WASIFilesystemError.overflow,
    90 => WASIFilesystemError.messageSize,
    95 => WASIFilesystemError.unsupported,
    114 => WASIFilesystemError.already,
    115 => WASIFilesystemError.inProgress,
    122 => WASIFilesystemError.quota,
    131 => WASIFilesystemError.notRecoverable,
    _ => null,
  };
}

bool _isSafeNativeChildName(String name) {
  if (name.isEmpty || name == '.' || name == '..') {
    return false;
  }
  return !name.contains('/') && !name.contains('\\');
}

String _joinNative(String directoryPath, String name) {
  final separator = io.Platform.pathSeparator;
  if (directoryPath.endsWith(separator)) {
    return '$directoryPath$name';
  }
  return '$directoryPath$separator$name';
}

String _basename(String path) {
  final normalized = path.endsWith(io.Platform.pathSeparator)
      ? path.substring(0, path.length - io.Platform.pathSeparator.length)
      : path;
  final slash = normalized.lastIndexOf('/');
  final backslash = normalized.lastIndexOf('\\');
  final index = slash > backslash ? slash : backslash;
  return index < 0 ? normalized : normalized.substring(index + 1);
}

_NativeDirectoryState? _nativeDirectoryContext(
  WASIFilesystemDirectory directory,
) {
  final context = directory.mutationContext;
  return context is _NativeDirectoryState ? context : null;
}

bool _nativeHardLink(String existingPath, String newPath) {
  if (io.Platform.isWindows) {
    return windowsHardLink(existingPath, newPath);
  }
  return _posixCreateHardLink(existingPath, newPath);
}

bool _posixCreateHardLink(String existingPath, String newPath) {
  final existingPathPointer = existingPath.toNativeUtf8();
  final newPathPointer = newPath.toNativeUtf8();
  try {
    return _posixLinkFunction()(existingPathPointer, newPathPointer) == 0;
  } finally {
    malloc.free(existingPathPointer);
    malloc.free(newPathPointer);
  }
}

_PosixLinkDart? _cachedPosixLink;
_PosixUtimesDart? _cachedPosixUtimes;

_PosixLinkDart _posixLinkFunction() => _cachedPosixLink ??= posixLibC
    .lookupFunction<_PosixLinkNative, _PosixLinkDart>('link');

_PosixUtimesDart _posixUtimesFunction() => _cachedPosixUtimes ??= posixLibC
    .lookupFunction<_PosixUtimesNative, _PosixUtimesDart>('utimes');

typedef _PosixLinkNative =
    ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Pointer<Utf8>);
typedef _PosixLinkDart = int Function(ffi.Pointer<Utf8>, ffi.Pointer<Utf8>);

typedef _PosixUtimesNative =
    ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Pointer<_PosixTimeval>);
typedef _PosixUtimesDart =
    int Function(ffi.Pointer<Utf8>, ffi.Pointer<_PosixTimeval>);

const int _posixOpenReadOnly = 0;
const int _posixOpenWriteOnly = 1;
final int _posixOpenMetadata = io.Platform.isLinux || io.Platform.isAndroid
    ? 0x00200000
    : io.Platform.isMacOS || io.Platform.isIOS
    ? 0x00008000
    : _posixOpenReadOnly;
final BigInt _maxI64 = (BigInt.one << 63) - BigInt.one;

final Finalizer<_NativeFileRegistration> _nativeFileStateFinalizer =
    Finalizer<_NativeFileRegistration>((registration) {
      registration.filesystem._release(
        registration.path,
        registration.generation,
      );
    });

final Finalizer<_NativeDirectoryRegistration> _nativeDirectoryStateFinalizer =
    Finalizer<_NativeDirectoryRegistration>((registration) {
      registration.filesystem._releaseDirectory(
        registration.path,
        registration.generation,
      );
    });

final Finalizer<_NativeFileHandles> _nativeFileHandleFinalizer =
    Finalizer<_NativeFileHandles>((handles) => handles.close());

final class _PosixTimeval extends ffi.Struct {
  @ffi.IntPtr()
  external int tvSec;

  @ffi.IntPtr()
  external int tvUsec;
}

final class _NativeFilesystemState {
  final List<_NativePathKeyRoot> _roots = <_NativePathKeyRoot>[];
  final Map<String, _NativeDirectoryReference> _directories =
      <String, _NativeDirectoryReference>{};
  final Map<String, _NativeFileReference> _files =
      <String, _NativeFileReference>{};
  int _nextGeneration = 0;

  void addRoot(String path) {
    _roots.add(
      _NativePathKeyRoot(
        _normalizeNativeSeparators(path),
        _detectCaseInsensitiveDirectory(path),
      ),
    );
    _roots.sort((left, right) => right.path.length.compareTo(left.path.length));
  }

  _NativeDirectoryState directory(String path) {
    final key = _key(path);
    final existing = _directories[key]?.directory.target;
    if (existing != null && existing.isCurrent) return existing;
    _removeDirectory(path);
    final directory = _NativeDirectoryState(path);
    _trackDirectory(path, directory);
    return directory;
  }

  _NativeFileState file(String path) {
    final key = _key(path);
    final existing = _files[key]?.file.target;
    if (existing != null) {
      if (existing.matchesPath(path)) return existing;
      _remove(path);
      existing.unlink();
    } else {
      _files.remove(key);
    }
    final file = _NativeFileState(path);
    _track(path, file);
    return file;
  }

  WASIFilesystemResult prepareUnlink(String path) {
    final key = _key(path);
    final directoryReference = _directories[key];
    final directory = directoryReference?.directory.target;
    if (directory != null && directory.isCurrent) {
      return directory.prepareRemove();
    }
    if (directoryReference != null) _removeDirectory(path);
    final reference = _files[key];
    final file = reference?.file.target;
    if (file != null) return file.prepareUnlink();
    if (reference != null) _files.remove(key);
    return const WASIFilesystemResult.ok();
  }

  WASIFilesystemResult prepareRename(String oldPath, String newPath) =>
      _key(oldPath) == _key(newPath)
      ? const WASIFilesystemResult.ok()
      : prepareUnlink(newPath);

  void rename(String oldPath, String newPath) {
    if (oldPath == newPath) return;
    final oldKey = _key(oldPath);
    final newKey = _key(newPath);
    if (oldKey == newKey) {
      _renameCaseOnly(oldPath, newPath, oldKey);
      return;
    }
    _remapDirectories(oldPath, newPath);
    _remove(newPath)?.unlink();
    final separator = io.Platform.pathSeparator;
    final prefix = '$oldKey$separator';
    final moved = <(String, _NativeFileState)>[];
    for (final entry in List<MapEntry<String, _NativeFileReference>>.of(
      _files.entries,
    )) {
      if (entry.key != oldKey && !entry.key.startsWith(prefix)) continue;
      final file = _remove(entry.key);
      if (file != null) moved.add((file._path, file));
    }
    for (final (path, file) in moved) {
      final nextPath = path == oldPath
          ? newPath
          : '$newPath${path.substring(oldPath.length)}';
      _remove(nextPath)?.unlink();
      file.rename(nextPath);
      _track(nextPath, file);
    }
  }

  void unlink(String path) {
    _remove(path)?.unlink();
  }

  void unlinkDirectory(String path) {
    _removeDirectory(path);
  }

  void _track(String path, _NativeFileState file) {
    final generation = _nextGeneration++;
    _files[_key(path)] = _NativeFileReference(generation, WeakReference(file));
    _nativeFileStateFinalizer.attach(
      file,
      _NativeFileRegistration(this, path, generation),
      detach: file._cacheDetachToken,
    );
  }

  void _trackDirectory(String path, _NativeDirectoryState directory) {
    final generation = _nextGeneration++;
    _directories[_key(path)] = _NativeDirectoryReference(
      generation,
      WeakReference(directory),
    );
    _nativeDirectoryStateFinalizer.attach(
      directory,
      _NativeDirectoryRegistration(this, path, generation),
      detach: directory._cacheDetachToken,
    );
  }

  void _remapDirectories(String oldPath, String newPath) {
    final separator = io.Platform.pathSeparator;
    final oldKey = _key(oldPath);
    final prefix = '$oldKey$separator';
    final moved = <(String, _NativeDirectoryState)>[];
    for (final entry in List<MapEntry<String, _NativeDirectoryReference>>.of(
      _directories.entries,
    )) {
      if (entry.key != oldKey && !entry.key.startsWith(prefix)) continue;
      final directory = _removeDirectory(entry.key);
      if (directory != null) moved.add((directory.path, directory));
    }
    for (final (path, directory) in moved) {
      final nextPath = path == oldPath
          ? newPath
          : '$newPath${path.substring(oldPath.length)}';
      _removeDirectory(nextPath);
      directory.rename(nextPath);
      _trackDirectory(nextPath, directory);
    }
  }

  _NativeFileState? _remove(String path) {
    final file = _files.remove(_key(path))?.file.target;
    if (file != null) {
      _nativeFileStateFinalizer.detach(file._cacheDetachToken);
    }
    return file;
  }

  _NativeDirectoryState? _removeDirectory(String path) {
    final directory = _directories.remove(_key(path))?.directory.target;
    if (directory != null) {
      _nativeDirectoryStateFinalizer.detach(directory._cacheDetachToken);
    }
    return directory;
  }

  void _release(String path, int generation) {
    final key = _key(path);
    if (_files[key]?.generation == generation) {
      _files.remove(key);
    }
  }

  void _releaseDirectory(String path, int generation) {
    final key = _key(path);
    if (_directories[key]?.generation == generation) {
      _directories.remove(key);
    }
  }

  void _renameCaseOnly(String oldPath, String newPath, String oldKey) {
    final separator = io.Platform.pathSeparator;
    final prefix = '$oldKey$separator';
    for (final entry in _directories.entries) {
      if (entry.key != oldKey && !entry.key.startsWith(prefix)) continue;
      final directory = entry.value.directory.target;
      if (directory == null) continue;
      directory.rename(
        directory.path == oldPath
            ? newPath
            : '$newPath${directory.path.substring(oldPath.length)}',
      );
    }
    for (final entry in _files.entries) {
      if (entry.key != oldKey && !entry.key.startsWith(prefix)) continue;
      final file = entry.value.file.target;
      if (file == null) continue;
      file.rename(
        file._path == oldPath
            ? newPath
            : '$newPath${file._path.substring(oldPath.length)}',
      );
    }
  }

  String _key(String path) {
    final normalized = _normalizeNativeSeparators(path);
    final separator = io.Platform.pathSeparator;
    for (final root in _roots) {
      if (normalized != root.path &&
          !normalized.startsWith('${root.path}$separator')) {
        continue;
      }
      return root.caseInsensitive ? normalized.toLowerCase() : normalized;
    }
    return normalized;
  }
}

final class _NativePathKeyRoot {
  const _NativePathKeyRoot(this.path, this.caseInsensitive);

  final String path;
  final bool caseInsensitive;
}

String _normalizeNativeSeparators(String path) => io.Platform.isWindows
    ? path.replaceAll('/', io.Platform.pathSeparator)
    : path;

bool _detectCaseInsensitiveDirectory(String path) {
  try {
    final entities = io.Directory(path).listSync(followLinks: false);
    final names = <String>{
      for (final entity in entities) _basename(entity.path),
    };
    for (final entity in entities) {
      final name = _basename(entity.path);
      final variant = _asciiCaseVariant(name);
      if (variant == null) continue;
      if (names.contains(variant)) return false;
      final candidate = _joinNative(path, variant);
      if (io.FileSystemEntity.typeSync(candidate, followLinks: false) ==
          io.FileSystemEntityType.notFound) {
        return false;
      }
      return io.FileSystemEntity.identicalSync(entity.path, candidate);
    }

    final rootDevice = _nativeDevice(path);
    var current = io.Directory(path).absolute;
    while (rootDevice != null) {
      final parent = current.parent;
      if (parent.path == current.path ||
          _nativeDevice(parent.path) != rootDevice) {
        break;
      }
      final variant = _asciiCaseVariant(_basename(current.path));
      if (variant != null) {
        final currentName = _basename(current.path);
        final parentNames = <String>{
          for (final entity in parent.listSync(followLinks: false))
            _basename(entity.path),
        };
        if (parentNames.contains(currentName) &&
            parentNames.contains(variant)) {
          return false;
        }
        final candidate = _joinNative(parent.path, variant);
        if (io.FileSystemEntity.typeSync(candidate, followLinks: false) ==
            io.FileSystemEntityType.notFound) {
          return false;
        }
        return io.FileSystemEntity.identicalSync(current.path, candidate);
      }
      current = parent;
    }
  } on io.FileSystemException {
    // Fall through to the conservative platform default.
  }
  return io.Platform.isWindows;
}

String? _nativeDevice(String path) {
  final identity = _hostLstatMetadata(path)?.objectIdentity;
  if (identity == null) return null;
  final separator = identity.indexOf(':');
  return separator < 0 ? null : identity.substring(0, separator);
}

String? _asciiCaseVariant(String value) {
  for (var index = 0; index < value.length; index++) {
    final code = value.codeUnitAt(index);
    if (code >= 0x41 && code <= 0x5a) {
      return '${value.substring(0, index)}${String.fromCharCode(code + 0x20)}'
          '${value.substring(index + 1)}';
    }
    if (code >= 0x61 && code <= 0x7a) {
      return '${value.substring(0, index)}${String.fromCharCode(code - 0x20)}'
          '${value.substring(index + 1)}';
    }
  }
  return null;
}

final class _NativeDirectoryState extends NativeDirectory {
  _NativeDirectoryState(super.path);

  final Object _cacheDetachToken = Object();
  int _liveDescriptors = 0;

  WASIFilesystemResult openDescriptor(Set<String> flags) {
    _liveDescriptors++;
    return const WASIFilesystemResult.ok();
  }

  void closeDescriptor(Set<String> flags) {
    if (_liveDescriptors > 0) _liveDescriptors--;
  }

  WASIFilesystemResult prepareRemove() => _liveDescriptors > 0
      ? const WASIFilesystemResult.error(WASIFilesystemError.unsupported)
      : const WASIFilesystemResult.ok();

  void rename(String nextPath) {
    path = nextPath;
  }
}

final class _NativeDirectoryReference {
  const _NativeDirectoryReference(this.generation, this.directory);

  final int generation;
  final WeakReference<_NativeDirectoryState> directory;
}

final class _NativeDirectoryRegistration {
  const _NativeDirectoryRegistration(
    this.filesystem,
    this.path,
    this.generation,
  );

  final _NativeFilesystemState filesystem;
  final String path;
  final int generation;
}

final class _NativeFileReference {
  const _NativeFileReference(this.generation, this.file);

  final int generation;
  final WeakReference<_NativeFileState> file;
}

final class _NativeFileRegistration {
  const _NativeFileRegistration(this.filesystem, this.path, this.generation);

  final _NativeFilesystemState filesystem;
  final String path;
  final int generation;
}

final class _NativeFileHandles {
  int metadata = -1;
  int reader = -1;
  int writer = -1;

  void closeMetadata() {
    final fd = metadata;
    metadata = -1;
    if (fd < 0) return;
    try {
      closePosixFile(fd);
    } catch (_) {
      // The descriptor was already closed by the host platform.
    }
  }

  void closeReader() {
    final fd = reader;
    reader = -1;
    if (fd < 0) return;
    try {
      closePosixFile(fd);
    } catch (_) {
      // The descriptor was already closed by the host platform.
    }
  }

  void closeWriter() {
    final fd = writer;
    writer = -1;
    if (fd < 0) return;
    try {
      closePosixFile(fd);
    } catch (_) {
      // Finalization and resource drops are best-effort after ownership ends.
    }
  }

  void close() {
    closeMetadata();
    closeReader();
    closeWriter();
  }
}

final class _NativeFileState {
  _NativeFileState(this._path)
    : _knownMetadata = _nativeMetadata(_path),
      _knownSize = _nativeFileSize(_path) {
    _knownSize = _knownMetadata.size ?? _knownSize;
    _nativeFileHandleFinalizer.attach(
      this,
      _handles,
      detach: _handleDetachToken,
    );
  }

  final Object _cacheDetachToken = Object();
  final Object _handleDetachToken = Object();
  final _NativeFileHandles _handles = _NativeFileHandles();
  String _path;
  WASIFilesystemMetadata _knownMetadata;
  BigInt _knownSize;
  bool _linked = true;
  int _liveDescriptors = 0;
  int _metadataDescriptors = 0;
  int _readers = 0;
  int _writers = 0;

  bool matchesPath(String path) {
    if (!supportsPosixDescriptorIo) return true;
    final knownIdentity = _knownMetadata.objectIdentity;
    final currentIdentity = _hostLstatMetadata(path)?.objectIdentity;
    return knownIdentity == null || knownIdentity == currentIdentity;
  }

  WASIFilesystemResult openDescriptor(Set<String> flags) {
    if (!supportsPosixDescriptorIo) {
      _liveDescriptors++;
      return const WASIFilesystemResult.ok();
    }
    final metadataOnly = !flags.contains('read') && !flags.contains('write');
    var openedMetadata = -1;
    var openedReader = -1;
    var openedWriter = -1;
    WASIFilesystemMetadata? openedMetadataSnapshot;
    WASIFilesystemMetadata? openedReaderMetadata;
    WASIFilesystemMetadata? openedWriterMetadata;
    try {
      if (metadataOnly && _metadataDescriptors == 0) {
        final opened = _openNativeFileForMetadata(_path);
        openedMetadata = opened.descriptor;
        if (openedMetadata < 0) {
          return WASIFilesystemResult.error(
            _nativeMutationError(opened.errorCode) ?? WASIFilesystemError.io,
          );
        }
        openedMetadataSnapshot = _hostDescriptorMetadata(openedMetadata);
        if (!_matchesKnownObject(openedMetadataSnapshot)) {
          closePosixFile(openedMetadata);
          return const WASIFilesystemResult.error(WASIFilesystemError.io);
        }
      }
      if (flags.contains('read') && _readers == 0) {
        final opened = _openNativeFileForReading(_path);
        openedReader = opened.descriptor;
        if (openedReader < 0) {
          if (openedMetadata >= 0) closePosixFile(openedMetadata);
          return WASIFilesystemResult.error(
            _nativeMutationError(opened.errorCode) ?? WASIFilesystemError.io,
          );
        }
        openedReaderMetadata = _hostDescriptorMetadata(openedReader);
        if (!_matchesKnownObject(openedReaderMetadata)) {
          if (openedMetadata >= 0) closePosixFile(openedMetadata);
          closePosixFile(openedReader);
          return const WASIFilesystemResult.error(WASIFilesystemError.io);
        }
      }
      if (flags.contains('write') && _writers == 0) {
        final opened = _openNativeFileForWriting(_path);
        openedWriter = opened.descriptor;
        if (openedWriter < 0) {
          if (openedMetadata >= 0) closePosixFile(openedMetadata);
          if (openedReader >= 0) closePosixFile(openedReader);
          return WASIFilesystemResult.error(
            _nativeMutationError(opened.errorCode) ?? WASIFilesystemError.io,
          );
        }
        openedWriterMetadata = _hostDescriptorMetadata(openedWriter);
        if (!_matchesKnownObject(openedWriterMetadata) ||
            (openedReader >= 0 &&
                !_metadataIdentitiesMatch(
                  openedReaderMetadata,
                  openedWriterMetadata,
                ))) {
          if (openedMetadata >= 0) closePosixFile(openedMetadata);
          if (openedReader >= 0) closePosixFile(openedReader);
          closePosixFile(openedWriter);
          return const WASIFilesystemResult.error(WASIFilesystemError.io);
        }
      }
      if (openedMetadata >= 0) {
        _handles.metadata = openedMetadata;
        if (openedMetadataSnapshot != null) {
          _refreshKnownMetadata(openedMetadataSnapshot);
        }
      }
      if (openedReader >= 0) {
        _handles.reader = openedReader;
        if (openedReaderMetadata != null) {
          _refreshKnownMetadata(openedReaderMetadata);
        }
      }
      if (openedWriter >= 0) {
        _handles.writer = openedWriter;
        if (openedWriterMetadata != null) {
          _refreshKnownMetadata(openedWriterMetadata);
        }
      }
      if (flags.contains('read')) _readers++;
      if (flags.contains('write')) _writers++;
      if (metadataOnly) _metadataDescriptors++;
      _liveDescriptors++;
      return const WASIFilesystemResult.ok();
    } on io.FileSystemException catch (error) {
      if (openedMetadata >= 0) closePosixFile(openedMetadata);
      if (openedReader >= 0) closePosixFile(openedReader);
      if (openedWriter >= 0) closePosixFile(openedWriter);
      return _nativeMutationFailure(_path, error);
    } catch (_) {
      if (openedMetadata >= 0) closePosixFile(openedMetadata);
      if (openedReader >= 0) closePosixFile(openedReader);
      if (openedWriter >= 0) closePosixFile(openedWriter);
      return const WASIFilesystemResult.error(WASIFilesystemError.io);
    }
  }

  void closeDescriptor(Set<String> flags) {
    if (_liveDescriptors == 0) return;
    _liveDescriptors--;
    if (!supportsPosixDescriptorIo) return;
    if (!flags.contains('read') &&
        !flags.contains('write') &&
        _metadataDescriptors > 0 &&
        --_metadataDescriptors == 0) {
      _handles.closeMetadata();
    }
    if (flags.contains('read') && _readers > 0 && --_readers == 0) {
      _handles.closeReader();
    }
    if (flags.contains('write') && _writers > 0 && --_writers == 0) {
      _handles.closeWriter();
    }
  }

  WASIFilesystemResult prepareUnlink() {
    if (!supportsPosixDescriptorIo && _liveDescriptors != 0) {
      return const WASIFilesystemResult.error(WASIFilesystemError.unsupported);
    }
    final missingMetadata = _metadataDescriptors != 0 && _handles.metadata < 0;
    final missingReader = _readers != 0 && _handles.reader < 0;
    final missingWriter = _writers != 0 && _handles.writer < 0;
    if (missingMetadata || missingReader || missingWriter) {
      return const WASIFilesystemResult.error(WASIFilesystemError.io);
    }
    return const WASIFilesystemResult.ok();
  }

  BigInt currentSize() {
    if (supportsPosixDescriptorIo) {
      final metadata = _openDescriptorMetadata();
      if (metadata != null) {
        _refreshKnownMetadata(metadata);
        return _knownSize;
      }
    }
    if (_linked) {
      final metadata = _matchingPathMetadata();
      if (metadata != null) _refreshKnownMetadata(metadata);
    }
    return _knownSize;
  }

  WASIFilesystemMetadata metadata() {
    if (supportsPosixDescriptorIo) {
      final metadata = _openDescriptorMetadata();
      if (metadata != null) {
        _refreshKnownMetadata(metadata);
        return metadata;
      }
    }
    if (_linked) {
      final metadata = _matchingPathMetadata();
      if (metadata != null) {
        _refreshKnownMetadata(metadata);
        return metadata;
      }
    }
    return _knownMetadataWithCurrentSize();
  }

  Uint8List readChunk(BigInt offset, int maxBytes) {
    final fd = _handles.reader;
    if (_linked && fd < 0) {
      return _readNativeFileChunk(_path, offset, maxBytes);
    }
    if (fd < 0 || offset < BigInt.zero || offset > _maxI64 || maxBytes <= 0) {
      return Uint8List(0);
    }
    return _readNativeFileDescriptorChunk(fd, offset.toInt(), maxBytes);
  }

  WASIFilesystemMetadata? _openDescriptorMetadata() {
    final descriptor = _handles.reader >= 0
        ? _handles.reader
        : _handles.writer >= 0
        ? _handles.writer
        : _handles.metadata;
    return _hostDescriptorMetadata(descriptor);
  }

  bool _matchesKnownObject(WASIFilesystemMetadata? metadata) {
    final knownIdentity = _knownMetadata.objectIdentity;
    final currentIdentity = metadata?.objectIdentity;
    return currentIdentity != null &&
        (knownIdentity == null || knownIdentity == currentIdentity);
  }

  bool _metadataIdentitiesMatch(
    WASIFilesystemMetadata? left,
    WASIFilesystemMetadata? right,
  ) {
    final leftIdentity = left?.objectIdentity;
    final rightIdentity = right?.objectIdentity;
    return leftIdentity != null && leftIdentity == rightIdentity;
  }

  WASIFilesystemMetadata? _matchingPathMetadata() {
    final metadata = _nativeMetadata(_path);
    final knownIdentity = _knownMetadata.objectIdentity;
    final currentIdentity = metadata.objectIdentity;
    if (knownIdentity != null && currentIdentity != knownIdentity) {
      _linked = false;
      return null;
    }
    return metadata;
  }

  void _refreshKnownMetadata(WASIFilesystemMetadata metadata) {
    final size = metadata.size;
    if (size != null) _knownSize = size;
    _knownMetadata = WASIFilesystemMetadata(
      linkCount: metadata.linkCount ?? _knownMetadata.linkCount,
      size: size ?? _knownSize,
      objectIdentity: metadata.objectIdentity ?? _knownMetadata.objectIdentity,
      accessTimeNanos:
          metadata.accessTimeNanos ?? _knownMetadata.accessTimeNanos,
      modificationTimeNanos:
          metadata.modificationTimeNanos ??
          _knownMetadata.modificationTimeNanos,
      statusChangeTimeNanos:
          metadata.statusChangeTimeNanos ??
          _knownMetadata.statusChangeTimeNanos,
    );
  }

  WASIFilesystemMetadata _knownMetadataWithCurrentSize() =>
      WASIFilesystemMetadata(
        linkCount: _knownMetadata.linkCount,
        size: _knownSize,
        objectIdentity: _knownMetadata.objectIdentity,
        accessTimeNanos: _knownMetadata.accessTimeNanos,
        modificationTimeNanos: _knownMetadata.modificationTimeNanos,
        statusChangeTimeNanos: _knownMetadata.statusChangeTimeNanos,
      );

  WASIFilesystemResult writeAt(BigInt offset, Uint8List bytes) {
    final fd = _handles.writer;
    if (!_linked || fd >= 0) {
      if (offset < BigInt.zero || offset > _maxI64) {
        return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
      }
      final end = offset + BigInt.from(bytes.length);
      if (end > _maxI64) {
        return const WASIFilesystemResult.error(
          WASIFilesystemError.fileTooLarge,
        );
      }
      if (fd < 0) {
        return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
      }
      final result = _writeNativeFileDescriptorAt(fd, offset.toInt(), bytes);
      if (result.isOk && end > _knownSize) {
        _knownSize = end;
      }
      return result;
    }
    final result = _writeNativeFileAt(_path, offset, bytes);
    if (result.isOk) {
      currentSize();
    }
    return result;
  }

  WASIFilesystemResult setSize(BigInt size) {
    final fd = _handles.writer;
    if (!_linked || fd >= 0) {
      if (size < BigInt.zero || size > _maxI64) {
        return const WASIFilesystemResult.error(WASIFilesystemError.invalid);
      }
      if (fd < 0) {
        return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
      }
      try {
        if (truncatePosixFile(fd, size.toInt()) != 0) {
          return const WASIFilesystemResult.error(WASIFilesystemError.io);
        }
        _knownSize = size;
        return const WASIFilesystemResult.ok();
      } catch (_) {
        return const WASIFilesystemResult.error(WASIFilesystemError.io);
      }
    }
    final result = _setNativeFileSize(_path, size);
    if (result.isOk) {
      _knownSize = size;
    }
    return result;
  }

  WASIFilesystemResult sync() {
    final fd = _handles.writer;
    if (fd < 0) {
      if (_handles.reader >= 0) {
        return const WASIFilesystemResult.ok();
      }
      if (_linked) return _syncNativeFile(_path);
      return const WASIFilesystemResult.error(WASIFilesystemError.noEntry);
    }
    try {
      return syncPosixFile(fd) == 0
          ? const WASIFilesystemResult.ok()
          : const WASIFilesystemResult.error(WASIFilesystemError.io);
    } catch (_) {
      return const WASIFilesystemResult.error(WASIFilesystemError.io);
    }
  }

  WASIFilesystemResult setTimes(WASIFilesystemTimestampUpdate update) {
    final fd = _handles.writer;
    if (!io.Platform.isWindows && fd >= 0) {
      return _posixSetNativeDescriptorTimes(fd, update);
    }
    return _setNativePathTimes(_path, update);
  }

  void rename(String path) {
    _path = path;
  }

  void unlink() {
    _linked = false;
    currentSize();
  }
}

({int descriptor, int? errorCode}) _openNativeFileForReading(String path) =>
    _openNativeFile(path, _posixOpenReadOnly);

({int descriptor, int? errorCode}) _openNativeFileForWriting(String path) =>
    _openNativeFile(path, _posixOpenWriteOnly);

({int descriptor, int? errorCode}) _openNativeFileForMetadata(String path) =>
    _openNativeFile(path, _posixOpenMetadata);

({int descriptor, int? errorCode}) _openNativeFile(String path, int flags) {
  final pathPointer = path.toNativeUtf8();
  try {
    final descriptor = openPosixFile(pathPointer, flags);
    return (
      descriptor: descriptor,
      errorCode: descriptor < 0 ? posixErrno : null,
    );
  } finally {
    malloc.free(pathPointer);
  }
}

WASIFilesystemResult _writeNativeFileDescriptorAt(
  int fd,
  int offset,
  Uint8List bytes,
) {
  if (bytes.isEmpty) {
    return const WASIFilesystemResult.ok();
  }
  final dataPointer = malloc<ffi.Uint8>(bytes.length);
  try {
    dataPointer.asTypedList(bytes.length).setAll(0, bytes);
    var writtenTotal = 0;
    while (writtenTotal < bytes.length) {
      final written = pwritePosixFile(
        fd,
        (dataPointer + writtenTotal).cast<ffi.Void>(),
        bytes.length - writtenTotal,
        offset + writtenTotal,
      );
      if (written <= 0) {
        return const WASIFilesystemResult.error(WASIFilesystemError.io);
      }
      writtenTotal += written;
    }
    return const WASIFilesystemResult.ok();
  } catch (_) {
    return const WASIFilesystemResult.error(WASIFilesystemError.io);
  } finally {
    malloc.free(dataPointer);
  }
}

BigInt _nativeFileSize(String path, {BigInt? fallback}) {
  try {
    return BigInt.from(io.File(path).lengthSync());
  } on io.FileSystemException {
    return fallback ?? BigInt.zero;
  }
}
