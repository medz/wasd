import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../native/open_file.dart';
import '../../native/posix_file.dart';
import '../../native/stat.dart';
import '../../native/windows_file.dart';
import '../filesystem.dart';

/// Dart VM-backed WASI 0.2 filesystem host.
final class WASIPreview2NativeFilesystemHost
    extends WASIPreview2FilesystemHost {
  /// Creates Preview2 filesystem preopens backed by real host directories.
  ///
  /// [preopens] maps guest paths such as `/` to host directory paths.
  WASIPreview2NativeFilesystemHost({
    required Map<String, String> preopens,
    bool canMutate = false,
    super.streamsHost,
  }) : super(
         preopens: <String, WASIPreview2FilesystemDirectory>{
           for (final entry in preopens.entries)
             entry.key: _nativeDirectory(entry.value, canMutate: canMutate),
         },
       );
}

WASIPreview2FilesystemDirectory _nativeDirectory(
  String hostPath, {
  required bool canMutate,
}) {
  final directory = io.Directory(hostPath).absolute;
  return WASIPreview2FilesystemDirectory.dynamic(
    canMutate: canMutate,
    createdFileCanMutate: canMutate,
    createdFileSupportsSync: true,
    createdFileSupportsSyncData: true,
    mutationContext: _NativeDirectoryContext(directory.path),
    metadata: () => _nativeMetadata(directory.path),
    entries: () =>
        _listNativeDirectoryEntries(directory.path, canMutate: canMutate),
    resolveEntry: (name) => _resolveNativeDirectoryEntry(
      directory.path,
      name,
      canMutate: canMutate,
    ),
    createDirectory: canMutate
        ? (name) => _createNativeDirectoryChild(directory.path, name)
        : null,
    createFile: canMutate
        ? (name) =>
              _createNativeFileChild(directory.path, name, canMutate: canMutate)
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
        ? (name) => _removeNativeDirectoryChild(directory.path, name)
        : null,
    unlinkFile: canMutate
        ? (name) => _unlinkNativeFileChild(directory.path, name)
        : null,
  );
}

Iterable<WASIPreview2FilesystemDirectoryEntry> _listNativeDirectoryEntries(
  String directoryPath, {
  required bool canMutate,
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
    );
    if (entry != null) {
      yield entry;
    }
  }
}

WASIPreview2FilesystemDirectoryEntry? _resolveNativeDirectoryEntry(
  String directoryPath,
  String name, {
  required bool canMutate,
}) {
  if (!_isSafeNativeChildName(name)) {
    return null;
  }
  return _nativeEntryForPath(
    name,
    _joinNative(directoryPath, name),
    canMutate: canMutate,
  );
}

WASIPreview2FilesystemDirectoryEntry? _nativeEntryForPath(
  String name,
  String path, {
  required bool canMutate,
}) {
  switch (io.FileSystemEntity.typeSync(path, followLinks: false)) {
    case io.FileSystemEntityType.directory:
      return WASIPreview2FilesystemDirectoryEntry.directory(
        name,
        directory: _nativeDirectory(path, canMutate: canMutate),
        metadata: () => _nativeMetadata(path),
      );
    case io.FileSystemEntityType.file:
      final stat = nativeLstat(path);
      return hostFileEntry(
        name,
        canMutate: canMutate,
        metadata: () => _nativeMetadata(path),
        setTimes: canMutate
            ? (update) => _setNativePathTimes(path, update)
            : null,
        open: (writable) => _openNativeFile(
          name,
          path,
          stat?.objectIdentity,
          writable: writable,
          canMutate: canMutate,
        ),
      );
    case io.FileSystemEntityType.link:
      final target = io.Link(path).targetSync();
      return WASIPreview2FilesystemDirectoryEntry.symbolicLink(
        name,
        target: target,
        metadata: () => _nativeMetadata(
          path,
          symlinkFallbackSize: BigInt.from(utf8.encode(target).length),
        ),
      );
    case io.FileSystemEntityType.notFound:
    case io.FileSystemEntityType.pipe:
    case io.FileSystemEntityType.unixDomainSock:
      return null;
  }
  return null;
}

WASIPreview2FilesystemMetadata _nativeMetadata(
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
      return WASIPreview2FilesystemMetadata(size: symlinkFallbackSize);
    }
    final stat = io.FileStat.statSync(path);
    return WASIPreview2FilesystemMetadata(
      size: stat.size < 0 ? null : BigInt.from(stat.size),
      accessTimeNanos: _dateTimeNanos(stat.accessed),
      modificationTimeNanos: _dateTimeNanos(stat.modified),
      statusChangeTimeNanos: _dateTimeNanos(stat.changed),
    );
  } on io.FileSystemException {
    return const WASIPreview2FilesystemMetadata();
  }
}

WASIPreview2FilesystemMetadata? _hostLstatMetadata(String path) =>
    _metadataFromStat(nativeLstat(path));

WASIPreview2FilesystemMetadata? _metadataFromStat(NativeStat? stat) {
  if (stat == null) return null;
  return WASIPreview2FilesystemMetadata(
    linkCount: stat.linkCount == BigInt.zero ? null : stat.linkCount,
    objectIdentity: stat.objectIdentity,
    size: stat.size,
    accessTimeNanos: stat.accessTimeNanos,
    modificationTimeNanos: stat.modificationTimeNanos,
    statusChangeTimeNanos: stat.statusChangeTimeNanos,
  );
}

BigInt _dateTimeNanos(DateTime value) =>
    BigInt.from(value.toUtc().microsecondsSinceEpoch) * BigInt.from(1000);

Preview2OpenFile? _openNativeFile(
  String name,
  String path,
  String? identity, {
  required bool writable,
  required bool canMutate,
}) {
  final NativeOpenFile file;
  try {
    file = NativeOpenFile.open(path, writable: writable);
  } on io.FileSystemException {
    return null;
  }
  final original = file.stat;
  if (identity != null && original?.objectIdentity != identity) {
    file.close();
    return null;
  }
  final bound = _BoundFile(file);
  return Preview2OpenFile(
    WASIPreview2FilesystemDirectoryEntry.regularFile(
      name,
      canMutate: canMutate,
      size: original?.size,
      currentSize: () => BigInt.from(file.length),
      metadata: () =>
          _metadataFromStat(file.stat ?? original) ??
          WASIPreview2FilesystemMetadata(size: BigInt.from(file.length)),
      writeBytes: writable ? bound.write : null,
      setSize: writable ? bound.setSize : null,
      sync: bound.sync,
      syncData: bound.sync,
      setTimes: canMutate ? bound.setTimes : null,
    ),
    bound.read,
    file.close,
  );
}

final class _BoundFile {
  const _BoundFile(this.file);
  final NativeOpenFile file;

  static const ok = WASIPreview2FilesystemMutationResult.ok();
  static const invalid = WASIPreview2FilesystemMutationResult.error(
    WASIPreview2FilesystemMutationError.invalid,
  );
  static const ioError = WASIPreview2FilesystemMutationResult.error(
    WASIPreview2FilesystemMutationError.io,
  );

  Uint8List? read(BigInt offset, int length) {
    if (length == 0 || offset > _maxI64) return Uint8List(0);
    final target = Uint8List(length);
    try {
      final n = file.read(target, 0, length, offset.toInt());
      return Uint8List.sublistView(target, 0, n);
    } on io.FileSystemException {
      return null;
    }
  }

  WASIPreview2FilesystemMutationResult write(BigInt offset, Uint8List data) {
    if (offset > _maxI64 - BigInt.from(data.length)) return invalid;
    var start = 0;
    try {
      while (start < data.length) {
        final n = file.write(data, start, data.length, offset.toInt() + start);
        if (n == 0) return ioError;
        start += n;
      }
      return ok;
    } on io.FileSystemException {
      return ioError;
    }
  }

  WASIPreview2FilesystemMutationResult setSize(BigInt size) {
    if (size > _maxI64) return invalid;
    try {
      file.truncate(size.toInt());
      return ok;
    } on io.FileSystemException {
      return ioError;
    }
  }

  WASIPreview2FilesystemMutationResult sync() {
    try {
      file.flush();
      return ok;
    } on io.FileSystemException {
      return ioError;
    }
  }

  WASIPreview2FilesystemMutationResult setTimes(
    WASIPreview2FilesystemTimestampUpdate update,
  ) {
    if (!_validTimes(update)) return invalid;
    return file.setTimes(update.accessTimeNanos, update.modificationTimeNanos)
        ? ok
        : ioError;
  }
}

WASIPreview2FilesystemDirectoryEntry? _createNativeFileChild(
  String directoryPath,
  String name, {
  required bool canMutate,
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
  return _nativeEntryForPath(name, path, canMutate: canMutate);
}

WASIPreview2FilesystemMutationResult _createNativeDirectoryChild(
  String directoryPath,
  String name,
) {
  if (!_isSafeNativeChildName(name)) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
  final path = _joinNative(directoryPath, name);
  if (io.FileSystemEntity.typeSync(path, followLinks: false) !=
      io.FileSystemEntityType.notFound) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.exist,
    );
  }
  try {
    io.Directory(path).createSync();
    return const WASIPreview2FilesystemMutationResult.ok();
  } on io.FileSystemException {
    return _nativeMutationFailure(path);
  }
}

WASIPreview2FilesystemMutationResult _linkNativeChild(
  String directoryPath,
  String oldName,
  WASIPreview2FilesystemDirectory targetDirectory,
  String newName,
) {
  if (!_isSafeNativeChildName(oldName) || !_isSafeNativeChildName(newName)) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
  final targetContext = _nativeDirectoryContext(targetDirectory);
  if (targetContext == null) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
  final oldPath = _joinNative(directoryPath, oldName);
  final newPath = _joinNative(targetContext.path, newName);
  final oldType = io.FileSystemEntity.typeSync(oldPath, followLinks: false);
  if (oldType == io.FileSystemEntityType.notFound) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.noEntry,
    );
  }
  if (oldType == io.FileSystemEntityType.directory) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.isDirectory,
    );
  }
  if (io.FileSystemEntity.typeSync(newPath, followLinks: false) !=
      io.FileSystemEntityType.notFound) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.exist,
    );
  }
  try {
    if (!_nativeHardLink(oldPath, newPath)) {
      return const WASIPreview2FilesystemMutationResult.error(
        WASIPreview2FilesystemMutationError.io,
      );
    }
    return const WASIPreview2FilesystemMutationResult.ok();
  } on io.FileSystemException {
    return _nativeMutationFailure(newPath);
  }
}

WASIPreview2FilesystemMutationResult _renameNativeChild(
  String directoryPath,
  String oldName,
  WASIPreview2FilesystemDirectory targetDirectory,
  String newName,
) {
  if (!_isSafeNativeChildName(oldName) || !_isSafeNativeChildName(newName)) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
  final targetContext = _nativeDirectoryContext(targetDirectory);
  if (targetContext == null) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
  final oldPath = _joinNative(directoryPath, oldName);
  final newPath = _joinNative(targetContext.path, newName);
  if (io.FileSystemEntity.typeSync(newPath, followLinks: false) !=
      io.FileSystemEntityType.notFound) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.exist,
    );
  }
  try {
    switch (io.FileSystemEntity.typeSync(oldPath, followLinks: false)) {
      case io.FileSystemEntityType.directory:
        io.Directory(oldPath).renameSync(newPath);
      case io.FileSystemEntityType.file:
        io.File(oldPath).renameSync(newPath);
      case io.FileSystemEntityType.link:
        io.Link(oldPath).renameSync(newPath);
      case io.FileSystemEntityType.notFound:
        return const WASIPreview2FilesystemMutationResult.error(
          WASIPreview2FilesystemMutationError.noEntry,
        );
      case io.FileSystemEntityType.pipe:
      case io.FileSystemEntityType.unixDomainSock:
        return const WASIPreview2FilesystemMutationResult.error(
          WASIPreview2FilesystemMutationError.invalid,
        );
    }
    return const WASIPreview2FilesystemMutationResult.ok();
  } on io.FileSystemException {
    return _nativeMutationFailure(oldPath);
  }
}

WASIPreview2FilesystemMutationResult _symlinkNativeChild(
  String directoryPath,
  String target,
  String linkName,
) {
  if (target.contains('\u0000') || !_isSafeNativeChildName(linkName)) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
  final linkPath = _joinNative(directoryPath, linkName);
  if (io.FileSystemEntity.typeSync(linkPath, followLinks: false) !=
      io.FileSystemEntityType.notFound) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.exist,
    );
  }
  try {
    io.Link(linkPath).createSync(target);
    return const WASIPreview2FilesystemMutationResult.ok();
  } on io.FileSystemException {
    return _nativeMutationFailure(linkPath);
  }
}

WASIPreview2FilesystemReadLinkResult _readNativeLinkChild(
  String directoryPath,
  String name,
) {
  if (!_isSafeNativeChildName(name)) {
    return const WASIPreview2FilesystemReadLinkResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
  final path = _joinNative(directoryPath, name);
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  if (type == io.FileSystemEntityType.notFound) {
    return const WASIPreview2FilesystemReadLinkResult.error(
      WASIPreview2FilesystemMutationError.noEntry,
    );
  }
  if (type != io.FileSystemEntityType.link) {
    return const WASIPreview2FilesystemReadLinkResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
  try {
    return WASIPreview2FilesystemReadLinkResult.ok(io.Link(path).targetSync());
  } on io.FileSystemException {
    return const WASIPreview2FilesystemReadLinkResult.error(
      WASIPreview2FilesystemMutationError.io,
    );
  }
}

WASIPreview2FilesystemMutationResult _removeNativeDirectoryChild(
  String directoryPath,
  String name,
) {
  if (!_isSafeNativeChildName(name)) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
  final path = _joinNative(directoryPath, name);
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  if (type == io.FileSystemEntityType.notFound) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.noEntry,
    );
  }
  if (type != io.FileSystemEntityType.directory) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.notDirectory,
    );
  }
  final directory = io.Directory(path);
  try {
    if (directory.listSync(followLinks: false).isNotEmpty) {
      return const WASIPreview2FilesystemMutationResult.error(
        WASIPreview2FilesystemMutationError.notEmpty,
      );
    }
    directory.deleteSync();
    return const WASIPreview2FilesystemMutationResult.ok();
  } on io.FileSystemException {
    return _nativeMutationFailure(path);
  }
}

WASIPreview2FilesystemMutationResult _unlinkNativeFileChild(
  String directoryPath,
  String name,
) {
  if (!_isSafeNativeChildName(name)) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
  final path = _joinNative(directoryPath, name);
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  if (type == io.FileSystemEntityType.notFound) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.noEntry,
    );
  }
  if (type == io.FileSystemEntityType.directory) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.isDirectory,
    );
  }
  try {
    io.File(path).deleteSync();
    return const WASIPreview2FilesystemMutationResult.ok();
  } on io.FileSystemException {
    return _nativeMutationFailure(path);
  }
}

bool _validTimes(WASIPreview2FilesystemTimestampUpdate update) {
  bool valid(BigInt? value) =>
      value == null || value >= BigInt.zero && value <= _maxI64;
  return valid(update.accessTimeNanos) && valid(update.modificationTimeNanos);
}

WASIPreview2FilesystemMutationResult _setNativePathTimes(
  String path,
  WASIPreview2FilesystemTimestampUpdate update,
) {
  if (!update.hasChanges) {
    return const WASIPreview2FilesystemMutationResult.ok();
  }
  if (!_validTimes(update)) {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  try {
    switch (type) {
      case io.FileSystemEntityType.file:
      case io.FileSystemEntityType.directory:
        if (!io.Platform.isWindows) {
          return setPosixPathTimes(
                    path,
                    update.accessTimeNanos,
                    update.modificationTimeNanos,
                  ) ==
                  0
              ? const WASIPreview2FilesystemMutationResult.ok()
              : _nativeMutationFailure(path);
        }
        if (!windowsSetTimes(
          path,
          update.accessTimeNanos,
          update.modificationTimeNanos,
        )) {
          return _nativeMutationFailure(path);
        }
      case io.FileSystemEntityType.link:
        return const WASIPreview2FilesystemMutationResult.error(
          WASIPreview2FilesystemMutationError.unsupported,
        );
      case io.FileSystemEntityType.notFound:
        return const WASIPreview2FilesystemMutationResult.error(
          WASIPreview2FilesystemMutationError.noEntry,
        );
      case io.FileSystemEntityType.pipe:
      case io.FileSystemEntityType.unixDomainSock:
        return const WASIPreview2FilesystemMutationResult.error(
          WASIPreview2FilesystemMutationError.invalid,
        );
    }
    return const WASIPreview2FilesystemMutationResult.ok();
  } on io.FileSystemException {
    return _nativeMutationFailure(path);
  } on ArgumentError {
    return const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.invalid,
    );
  }
}

WASIPreview2FilesystemMutationResult _nativeMutationFailure(String path) {
  final type = io.FileSystemEntity.typeSync(path, followLinks: false);
  return switch (type) {
    io.FileSystemEntityType.notFound =>
      const WASIPreview2FilesystemMutationResult.error(
        WASIPreview2FilesystemMutationError.noEntry,
      ),
    io.FileSystemEntityType.directory =>
      const WASIPreview2FilesystemMutationResult.error(
        WASIPreview2FilesystemMutationError.isDirectory,
      ),
    _ => const WASIPreview2FilesystemMutationResult.error(
      WASIPreview2FilesystemMutationError.io,
    ),
  };
}

_NativeDirectoryContext? _nativeDirectoryContext(
  WASIPreview2FilesystemDirectory directory,
) {
  final context = directory.mutationContext;
  return context is _NativeDirectoryContext ? context : null;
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

_PosixLinkDart _posixLinkFunction() => _cachedPosixLink ??= posixLibC
    .lookupFunction<_PosixLinkNative, _PosixLinkDart>('link');

typedef _PosixLinkNative =
    ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Pointer<Utf8>);
typedef _PosixLinkDart = int Function(ffi.Pointer<Utf8>, ffi.Pointer<Utf8>);

String _joinNative(String directoryPath, String name) {
  if (directoryPath.endsWith(io.Platform.pathSeparator)) {
    return '$directoryPath$name';
  }
  return '$directoryPath${io.Platform.pathSeparator}$name';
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

bool _isSafeNativeChildName(String name) {
  return name.isNotEmpty &&
      name != '.' &&
      name != '..' &&
      !name.contains('/') &&
      !name.contains('\\') &&
      !name.contains('\u0000');
}

final class _NativeDirectoryContext {
  const _NativeDirectoryContext(this.path);

  final String path;
}

final BigInt _maxI64 = (BigInt.one << 63) - BigInt.one;
