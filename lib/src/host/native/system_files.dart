import 'dart:io' as io;

import '../filesystem.dart';
import '../files.dart';
import 'link.dart';
import 'open_file.dart';
import 'posix_file.dart';
import 'stat.dart';
import 'windows_file.dart';

/// Resolves host configuration and paths before the caller checks containment.
String canonicalPath(String path) =>
    systemCall(() => io.File(path).resolveSymbolicLinksSync());

/// Returns the parent even if the child does not yet exist.
String parentPath(String path) => io.File(path).parent.path;

/// Joins a normalized relative path from a guest to its checked directory.
String? childPath(String directory, String name) {
  if (io.Platform.isWindows && name.contains(':')) return null;
  return joinNative(directory, name.replaceAll('/', io.Platform.pathSeparator));
}

/// Both arguments must already be absolute and resolved.
bool isWithinRoot(String path, String root) {
  if (io.Platform.isWindows) {
    path = path.toLowerCase();
    root = root.toLowerCase();
  }
  final sep = io.Platform.pathSeparator;
  return path == root ||
      path.startsWith(root.endsWith(sep) ? root : '$root$sep');
}

/// Reads the identity of a grant without following a replacement symlink.
HostStat? stat(String path) => nativeLstat(path);

/// Returns the kind of the named object without following the final link.
WASIFilesystemDescriptorKind? kind(String path) =>
    switch (io.FileSystemEntity.typeSync(path, followLinks: false)) {
      io.FileSystemEntityType.notFound => null,
      io.FileSystemEntityType.file => WASIFilesystemDescriptorKind.regularFile,
      io.FileSystemEntityType.directory =>
        WASIFilesystemDescriptorKind.directory,
      io.FileSystemEntityType.link => WASIFilesystemDescriptorKind.symbolicLink,
      _ => WASIFilesystemDescriptorKind.other,
    };

/// Opens an existing file or creates one using the requested access.
HostFile open(
  String path, {
  required bool writable,
  required bool create,
  required bool exclusive,
}) => openNativeFile(
  path,
  writable: writable,
  create: create,
  exclusive: exclusive,
);

/// Returns immediate children without descending into symbolic links.
Iterable<String> children(String path) => io.Directory(
  path,
).listSync(followLinks: false).map((entity) => nativeBasename(entity.path));

/// Creates one directory without creating missing parents.
void createDirectory(String path) {
  if (kind(path) != null) throw const FileFailure(WASIFilesystemError.exist);
  io.Directory(path).createSync();
}

/// Removes an empty directory.
void removeDirectory(String path) => io.Directory(path).deleteSync();

/// Deletes a file or link without following the target.
void unlink(String path, {required bool symlink}) {
  if (symlink) {
    io.Link(path).deleteSync();
  } else {
    io.File(path).deleteSync();
  }
}

/// Creates a hard link to the named object.
void hardLink(String from, String to, {required bool symlink}) {
  if (!nativeHardLink(from, to)) {
    throw const FileFailure(WASIFilesystemError.notPermitted);
  }
}

/// Creates a link whose target is stored verbatim.
void symlink(String target, String path) => io.Link(path).createSync(target);

/// Returns the link text.
String readLink(String path) => io.Link(path).targetSync();

/// Sets path timestamps without following a link substituted by another writer.
void setTimes(String path, BigInt? access, BigInt? modification) {
  if (io.Platform.isWindows) {
    if (!windowsSetTimes(path, access, modification)) {
      throw const FileFailure(WASIFilesystemError.notPermitted);
    }
    return;
  }
  if (!supportsPosixDescriptorIo) {
    throw const FileFailure(WASIFilesystemError.unsupported);
  }
  final code = setPosixPathTimes(path, access, modification);
  if (code != 0) {
    throw FileFailure(nativeFileError(code) ?? WASIFilesystemError.io);
  }
}

/// Renames an already checked path, retaining both names on failure.
void rename(String from, String to, WASIFilesystemDescriptorKind kind) {
  final type = switch (kind) {
    WASIFilesystemDescriptorKind.directory => io.FileSystemEntityType.directory,
    WASIFilesystemDescriptorKind.symbolicLink => io.FileSystemEntityType.link,
    _ => io.FileSystemEntityType.file,
  };
  renameEntry(from, to, type);
}

/// Native rename shared by directory and descriptor based hosts.
bool renameEntry(
  String oldPath,
  String newPath,
  io.FileSystemEntityType oldType,
) {
  switch (oldType) {
    case io.FileSystemEntityType.directory:
      _renameDirectory(oldPath, newPath);
    case io.FileSystemEntityType.link:
      io.Link(oldPath).renameSync(newPath);
    case io.FileSystemEntityType.file:
      io.File(oldPath).renameSync(newPath);
    case io.FileSystemEntityType.pipe:
    case io.FileSystemEntityType.unixDomainSock:
    case io.FileSystemEntityType.notFound:
      return false;
  }

  return true;
}

void _renameDirectory(String from, String to) {
  final source = io.Directory(from);
  if (!io.Platform.isWindows ||
      from.toLowerCase() == to.toLowerCase() ||
      kind(to) != WASIFilesystemDescriptorKind.directory) {
    source.renameSync(to);
    return;
  }

  // Windows cannot replace an existing directory. Keep the original object
  // until the source has moved so failed moves can restore it, including its ACL.
  final target = io.Directory(to);
  if (target.listSync(followLinks: false).isNotEmpty) {
    throw io.FileSystemException(
      'Destination is not empty',
      to,
      const io.OSError('Directory not empty', 145),
    );
  }
  final staging = target.parent.createTempSync('.wasd-');
  try {
    final saved = target.renameSync(joinNative(staging.path, 'previous'));
    try {
      source.renameSync(to);
    } on io.FileSystemException {
      saved.renameSync(to);
      rethrow;
    }
    saved.deleteSync();
  } finally {
    if (staging.listSync(followLinks: false).isEmpty) staging.deleteSync();
  }
}

/// Converts only platform filesystem failures. Programming errors propagate.
T systemCall<T>(T Function() action) {
  try {
    return action();
  } on io.FileSystemException catch (e) {
    throw FileFailure(
      nativeFileError(e.osError?.errorCode) ??
          (e is io.PathExistsException
              ? WASIFilesystemError.exist
              : WASIFilesystemError.io),
    );
  }
}

/// Maps the active operating system's filesystem error codes.
WASIFilesystemError? nativeFileError(int? errorCode) {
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
      145 => WASIFilesystemError.notEmpty,
      206 => WASIFilesystemError.nameTooLong,
      267 => WASIFilesystemError.notDirectory,
      1921 => WASIFilesystemError.loop, // ERROR_CANT_RESOLVE_FILENAME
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

/// Joins a checked host path and relative name.
String joinNative(String directoryPath, String name) {
  final separator = io.Platform.pathSeparator;
  if (directoryPath.endsWith(separator)) {
    return '$directoryPath$name';
  }
  return '$directoryPath$separator$name';
}

/// Gets just the final name of a directory entry.
String nativeBasename(String path) {
  final normalized = path.endsWith(io.Platform.pathSeparator)
      ? path.substring(0, path.length - io.Platform.pathSeparator.length)
      : path;
  final slash = normalized.lastIndexOf('/');
  final backslash = normalized.lastIndexOf('\\');
  final index = slash > backslash ? slash : backslash;
  return index < 0 ? normalized : normalized.substring(index + 1);
}

/// Length fallback for systems without native inode metadata.
int fileLength(String path) => systemCall(() => io.File(path).lengthSync());
