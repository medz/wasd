import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../host/files.dart';
import '../../../host/filesystem.dart';
import '../../../host/native/system_files.dart'
    if (dart.library.js_interop) '../../../host/js/system_files.dart'
    as fs;
import 'constants.dart';
import 'vfs.dart';

typedef HostPath = ({String hostRoot, String hostPath});
typedef HostResolution = ({int errno, HostPath? path});

typedef _Kind = WASIFilesystemDescriptorKind;
typedef _Error = WASIFilesystemError;
typedef _Mutation = Preview1PathMutationResult;
typedef _Opened = Preview1VirtualOpenResult;

/// Resolves grants once, then translates Preview1 flags and descriptor rights
/// for the same host operations on both Node and the VM.
final class Preview1Host {
  Preview1Host(this.vfs, Map<String, String?> mounts) {
    for (final entry in mounts.entries) {
      final guest = normalizeGuestPath(entry.key);
      final path = entry.value;
      // A mount always shadows its parent, even when no host directory
      // is available (for example on a browser).
      preopens[guest] = null;
      if (path == null) continue;
      try {
        final root = fs.canonicalPath(path);
        if (fs.kind(root) == _Kind.directory) {
          preopens[guest] = root;
          _roots[root] = _identity(root);
        }
      } on FileFailure {
        continue;
      }
    }
  }

  final Preview1VirtualFileSystem vfs;
  final preopens = <String, String?>{};
  final _roots = <String, (int, int)?>{};

  (int, int)? _identity(String path) {
    final info = fs.stat(path);
    return info == null
        ? null
        : (info.device.toSigned(64).toInt(), info.inodeBits);
  }

  bool isDirectory(String path) => fs.kind(path) == _Kind.directory;

  HostResolution resolveGuestPath(
    String guestPath, {
    required String base,
    required int fd,
  }) {
    try {
      return _resolve(guestPath, base, fd);
    } on FileFailure catch (e) {
      return (errno: _errno(e.error), path: null);
    }
  }

  HostResolution _resolve(String guestPath, String base, int fd) {
    final opened = vfs.openDirectoryHostPathForFd(fd);
    const virtual = (errno: errnoSuccess, path: null);
    const denied = (errno: errnoNotcapable, path: null);
    if (preopens.isEmpty) return virtual;
    final normalized = normalizeGuestPath(guestPath);
    String? matchedGuestRoot;
    if (opened != null) {
      // Follow an opened directory's checked target even if the guest
      // originally reached it through a symlink that now points elsewhere.
      matchedGuestRoot = base;
    } else {
      for (final root in preopens.keys) {
        if ((root == '/' ||
                normalized == root ||
                normalized.startsWith('$root/')) &&
            (matchedGuestRoot == null ||
                root.length > matchedGuestRoot.length)) {
          matchedGuestRoot = root;
        }
      }
    }
    if (matchedGuestRoot == null) return virtual;
    final hostRoot = opened ?? preopens[matchedGuestRoot];
    if (hostRoot == null) return virtual;

    // A name reused between syscalls must not redirect an existing grant.
    final expected = opened == null
        ? _roots[hostRoot]
        : vfs.metadataForFd(fd)?.hostIdentity;
    if (vfs.isDetachedOpenDirectoryFd(fd) ||
        expected != null && _identity(hostRoot) != expected) {
      return (errno: errnoNoent, path: null);
    }

    // The leaf may itself be the object of a no-follow operation. Resolve
    // its parent, then use that checked directory for the actual host call.
    final isRoot = normalized == matchedGuestRoot;
    final slash = normalized.lastIndexOf('/');
    final parent = isRoot || slash <= matchedGuestRoot.length
        ? hostRoot
        : fs.childPath(
            hostRoot,
            normalized.substring(
              matchedGuestRoot == '/' ? 1 : matchedGuestRoot.length + 1,
              slash,
            ),
          );
    if (parent == null) return denied;
    final String directory;
    try {
      directory = fs.canonicalPath(parent);
    } on FileFailure catch (error) {
      if (error.error != _Error.noEntry) rethrow;
      // A virtual directory may overlay a directory absent on the host.
      if (opened == null &&
          !isRoot &&
          vfs.pathEntry(dirnameOfGuestPath(normalized)) != null) {
        return virtual;
      }
      return (errno: errnoNoent, path: null);
    }
    if (!fs.isWithinRoot(directory, hostRoot)) return denied;
    final path = isRoot
        ? directory
        : fs.childPath(directory, normalized.substring(slash + 1));
    if (path == null) return denied;
    return (errno: errnoSuccess, path: (hostRoot: hostRoot, hostPath: path));
  }

  // Only the binding knows which grant owns a path. An adapter never
  // translates host paths back into guest paths.
  static String _follow(HostPath path) {
    final target = fs.canonicalPath(path.hostPath);
    if (!fs.isWithinRoot(target, path.hostRoot)) {
      throw const FileFailure(_Error.access);
    }
    return target;
  }

  Preview1VirtualOpenResult openPreopenPath(
    String guestPath,
    HostPath path, {
    required int rightsBase,
    required int rightsInheriting,
    required int descriptorFlags,
    required int oflags,
    required bool hasTrailingSeparator,
    required bool followSymlinks,
  }) {
    try {
      final create = oflags & oflagCreat != 0;
      final exclusive = create && oflags & oflagExcl != 0;
      final truncate = oflags & oflagTrunc != 0;
      final needsDirectory =
          hasTrailingSeparator || oflags & oflagDirectory != 0;
      var name = path.hostPath;
      var kind = fs.kind(name);
      if (kind == _Kind.symbolicLink) {
        if (!followSymlinks) return const _Opened.symlinkLoop();
        if (exclusive) return const _Opened.exists();
        name = _follow(path);
        kind = fs.kind(name);
      }
      if (kind == _Kind.directory) {
        return vfs.openDirectoryHandle(
          guestPath,
          oflags: oflags,
          entries: _directoryEntries(name),
          metadata: _metadata(fs.stat(name)),
          hostPath: name,
          rightsBase: rightsBase,
          rightsInheriting: rightsInheriting,
          descriptorFlags: descriptorFlags,
        );
      }

      if (kind == null) {
        if (!create || needsDirectory) return const _Opened.missing();
      } else {
        if (kind != _Kind.regularFile) return const _Opened.missing();
        if (needsDirectory) return const _Opened.notDirectory();
        if (exclusive) return const _Opened.exists();
      }

      const writes = rightFdWrite | rightFdAllocate | rightFdFilestatSetSize;
      final file = fs.systemCall(
        () => fs.open(
          name,
          writable: create || truncate || rightsBase & writes != 0,
          create: kind == null,
          exclusive: exclusive,
        ),
      );
      try {
        final stat = fs.systemCall(() {
          if (truncate) file.truncate(0);
          return file.stat;
        });
        return vfs.openFileHandle(
          HostOpenFile(
            file,
            metadata: _metadata(stat),
            rights: Preview1DescriptorRights.file(
              base: rightsBase,
              inheriting: rightsInheriting,
            ),
            descriptorFlags: descriptorFlags,
          ),
        );
      } on FileFailure {
        _close(file);
        rethrow;
      }
    } on FileFailure catch (e) {
      return switch (e.error) {
        _Error.exist => const _Opened.exists(),
        _Error.loop => const _Opened.symlinkLoop(),
        _Error.notDirectory => const _Opened.notDirectory(),
        _Error.access => const _Opened.notCapable(),
        _Error.unsupported => const _Opened.notSupported(),
        _ => const _Opened.missing(),
      };
    }
  }

  Preview1PathMutationResult createDirectory(String path) =>
      _mutation(() => fs.createDirectory(path));

  Preview1PathMutationResult removeDirectory(String path) => _mutation(() {
    final kind = fs.kind(path);
    if (kind == null) throw const FileFailure(_Error.noEntry);
    if (kind != _Kind.directory) throw const FileFailure(_Error.notDirectory);
    fs.removeDirectory(path);
  });

  Preview1PathMutationResult unlinkFile(
    String path, {
    required bool hasTrailingSeparator,
  }) => _mutation(() {
    final kind = fs.kind(path);
    if (kind == _Kind.directory) throw const FileFailure(_Error.isDirectory);
    if (kind != _Kind.regularFile && kind != _Kind.symbolicLink) {
      throw const FileFailure(_Error.noEntry);
    }
    if (hasTrailingSeparator) throw const FileFailure(_Error.notDirectory);
    fs.unlink(path, symlink: kind == _Kind.symbolicLink);
  });

  Preview1PathMutationResult renamePath({
    required String oldGuestPath,
    required String newGuestPath,
    required String oldHostPath,
    required String newHostPath,
  }) {
    if (preopens.containsKey(oldGuestPath)) return _Mutation.invalid;
    return _mutation(() {
      final from = fs.kind(oldHostPath);
      if (from == null) throw const FileFailure(_Error.noEntry);
      if (oldHostPath == newHostPath) return;
      final to = fs.kind(newHostPath);
      if (from == _Kind.directory) {
        // Guest paths may look unrelated when two preopens overlap.
        if (fs.isWithinRoot(fs.parentPath(newHostPath), oldHostPath) ||
            isChildGuestPath(newGuestPath, oldGuestPath)) {
          throw const FileFailure(_Error.invalid);
        }
        if (to != null && to != _Kind.directory) {
          throw const FileFailure(_Error.notDirectory);
        }
      } else if (to == _Kind.directory) {
        throw const FileFailure(_Error.isDirectory);
      }
      fs.rename(oldHostPath, newHostPath, from);
      if (to == _Kind.directory) {
        vfs.detachOpenDirectoryFdsForPath(newGuestPath);
      }
    });
  }

  Preview1PathMutationResult linkPath({
    required String oldHostPath,
    required String oldHostRoot,
    required bool oldPathFollowSymlinks,
    required String newHostPath,
    required bool newPathHasTrailingSeparator,
  }) => _mutation(() {
    _checkLinkTarget(newHostPath, newPathHasTrailingSeparator);
    final source = oldPathFollowSymlinks
        ? _follow((hostPath: oldHostPath, hostRoot: oldHostRoot))
        : oldHostPath;
    final kind = fs.kind(source);
    if (kind == null) throw const FileFailure(_Error.noEntry);
    if (kind != _Kind.regularFile && kind != _Kind.symbolicLink) {
      throw const FileFailure(_Error.notPermitted);
    }
    fs.hardLink(source, newHostPath, symlink: kind == _Kind.symbolicLink);
  });

  Preview1PathMutationResult createSymlink({
    required String target,
    required String linkHostPath,
    required bool hasTrailingSeparator,
  }) {
    if (isAbsoluteGuestPath(target)) return _Mutation.notCapable;
    return _mutation(() {
      _checkLinkTarget(linkHostPath, hasTrailingSeparator);
      fs.symlink(target, linkHostPath);
    });
  }

  static void _checkLinkTarget(String path, bool trailing) {
    final kind = fs.kind(path);
    if (trailing && kind != _Kind.directory) {
      throw FileFailure(kind == null ? _Error.noEntry : _Error.notDirectory);
    }
    if (kind != null) throw const FileFailure(_Error.exist);
  }

  ({int errno, Uint8List? targetBytes}) readSymlink(String path) {
    try {
      final kind = fs.kind(path);
      if (kind == null) return (errno: errnoNoent, targetBytes: null);
      if (kind != _Kind.symbolicLink) {
        return (errno: errnoInval, targetBytes: null);
      }
      final link = fs.systemCall(() => fs.readLink(path));
      return (errno: errnoSuccess, targetBytes: utf8.encode(link));
    } on FileFailure catch (e) {
      return (errno: _errno(e.error), targetBytes: null);
    }
  }

  ({int errno, Preview1VirtualPathEntry? entry}) pathEntry(
    HostPath path, {
    required bool followSymlinks,
  }) {
    try {
      final name = followSymlinks ? _follow(path) : path.hostPath;
      final type = fs.kind(name);
      if (type == null) return (errno: errnoNoent, entry: null);
      final kind = switch (type) {
        _Kind.regularFile => Preview1VirtualPathEntryKind.file,
        _Kind.directory => Preview1VirtualPathEntryKind.directory,
        _Kind.symbolicLink => Preview1VirtualPathEntryKind.symlink,
        _ => null,
      };
      if (kind == null) return (errno: errnoNotsup, entry: null);
      final stat = fs.stat(name);
      final size = switch (type) {
        _Kind.regularFile => stat?.size?.toInt() ?? fs.fileLength(name),
        _Kind.symbolicLink =>
          utf8.encode(fs.systemCall(() => fs.readLink(name))).length,
        _ => 0,
      };
      return (
        errno: errnoSuccess,
        entry: Preview1VirtualPathEntry(
          kind: kind,
          metadata: _metadata(stat),
          size: size,
        ),
      );
    } on FileFailure catch (e) {
      return (errno: _errno(e.error), entry: null);
    }
  }

  int applyPathFilestatTimes({
    required String hostPath,
    required String hostRoot,
    required bool followSymlinks,
    required FilestatTimes update,
  }) => _status(() {
    final path = followSymlinks
        ? _follow((hostRoot: hostRoot, hostPath: hostPath))
        : hostPath;
    final kind = fs.kind(path);
    if (kind == null) throw const FileFailure(_Error.noEntry);
    if (kind == _Kind.other) throw const FileFailure(_Error.unsupported);
    fs.setTimes(path, update.accessTimeNanos, update.modificationTimeNanos);
  });

  ({int errno, List<Preview1DirectoryEntry>? entries}) readDirectoryEntries(
    String path,
  ) {
    try {
      final kind = fs.kind(path);
      if (kind == null) return (errno: errnoNoent, entries: null);
      if (kind != _Kind.directory) return (errno: errnoNotdir, entries: null);
      return (errno: errnoSuccess, entries: _directoryEntries(path));
    } on FileFailure catch (e) {
      return (errno: _errno(e.error), entries: null);
    }
  }

  List<Preview1DirectoryEntry> _directoryEntries(String path) {
    Preview1DirectoryEntry entry(String name, String child, int type) =>
        Preview1DirectoryEntry(
          name: name,
          fileType: type,
          inode: fs.stat(child)?.inodeBits ?? 0,
        );
    final names = fs.systemCall(() => fs.children(path));
    final entries = [
      entry('.', path, filetypeDirectory),
      entry('..', fs.parentPath(path), filetypeDirectory),
    ];
    for (final name in names) {
      final child = fs.childPath(path, name);
      if (child == null) continue;
      final type = switch (fs.kind(child)) {
        _Kind.regularFile => filetypeRegularFile,
        _Kind.directory => filetypeDirectory,
        _Kind.symbolicLink => filetypeSymbolicLink,
        _ => null,
      };
      if (type != null) entries.add(entry(name, child, type));
    }
    return entries..sort((a, b) => a.name.compareTo(b.name));
  }
}

Preview1PathMutationResult _mutation(void Function() operation) {
  try {
    fs.systemCall(operation);
    return _Mutation.success;
  } on FileFailure catch (e) {
    return switch (e.error) {
      _Error.noEntry => _Mutation.noEntry,
      _Error.exist => _Mutation.exists,
      _Error.access => _Mutation.notCapable,
      _Error.invalid => _Mutation.invalid,
      _Error.loop => _Mutation.symlinkLoop,
      _Error.notDirectory => _Mutation.notDirectory,
      _Error.isDirectory => _Mutation.isDirectory,
      _Error.notEmpty => _Mutation.notEmpty,
      _Error.unsupported => _Mutation.notSupported,
      _ => _Mutation.permissionDenied,
    };
  }
}

int _status(void Function() operation) {
  try {
    fs.systemCall(operation);
    return errnoSuccess;
  } on FileFailure catch (e) {
    return _errno(e.error);
  }
}

int _errno(_Error failure) => switch (failure) {
  _Error.noEntry => errnoNoent,
  _Error.exist => errnoExist,
  _Error.access => errnoNotcapable,
  _Error.loop => errnoLoop,
  _Error.notDirectory => errnoNotdir,
  _Error.isDirectory => errnoIsdir,
  _Error.notEmpty => errnoNotempty,
  _Error.badDescriptor => errnoBadf,
  _Error.invalid => errnoInval,
  _Error.unsupported => errnoNotsup,
  _Error.io => errnoIo,
  _ => errnoPerm,
};

Preview1VirtualNodeMetadata _metadata(HostStat? info) {
  final metadata = Preview1VirtualNodeMetadata(
    inode: info?.inodeBits,
    device: info?.device.toSigned(64).toInt(),
  );
  if (info != null) _copyMetadata(metadata, info);
  return metadata;
}

void _copyMetadata(Preview1VirtualNodeMetadata metadata, HostStat info) {
  metadata.linkCount = info.linkCount.toInt();
  metadata.accessTimeNanos = info.accessTimeNanos;
  metadata.modificationTimeNanos = info.modificationTimeNanos;
}

void _close(HostFile file) {
  // The VFS no longer owns a handle after close, even if the host reports I/O failure.
  _status(file.close);
}

typedef FilestatTimes = ({
  BigInt? accessTimeNanos,
  BigInt? modificationTimeNanos,
});

/// Decode the guest values before crossing into a platform's time units.
/// A nanosecond timestamp cannot be represented exactly by a JS number.
FilestatTimes? resolveFilestatTimeUpdate(
  Object? access,
  Object? modified,
  int flags,
) {
  if ((flags & ~_filestatTimeKnownFlags) != 0 ||
      (flags & _filestatSetAccessTime) != 0 &&
          (flags & _filestatSetAccessTimeNow) != 0 ||
      (flags & _filestatSetModificationTime) != 0 &&
          (flags & _filestatSetModificationTimeNow) != 0) {
    return null;
  }
  late final now = currentTimestampNanos();
  BigInt? resolve(Object? value, int set, int setNow) {
    if ((flags & setNow) != 0) return now;
    if ((flags & set) == 0) return null;
    return (value is BigInt ? value : BigInt.from(value as int)).toUnsigned(64);
  }

  final atime = resolve(
    access,
    _filestatSetAccessTime,
    _filestatSetAccessTimeNow,
  );
  final mtime = resolve(
    modified,
    _filestatSetModificationTime,
    _filestatSetModificationTimeNow,
  );
  return (accessTimeNanos: atime, modificationTimeNanos: mtime);
}

const int _filestatSetAccessTime = 1;
const int _filestatSetAccessTimeNow = 2;
const int _filestatSetModificationTime = 4;
const int _filestatSetModificationTimeNow = 8;
const int _filestatTimeKnownFlags =
    _filestatSetAccessTime |
    _filestatSetAccessTimeNow |
    _filestatSetModificationTime |
    _filestatSetModificationTimeNow;

bool isChildGuestPath(String path, String parent) {
  final normalizedPath = normalizeGuestPath(path);
  final normalizedParent = normalizeGuestPath(parent);
  if (normalizedParent == '/') {
    return normalizedPath != '/';
  }
  return normalizedPath.startsWith('$normalizedParent/');
}

final class HostOpenFile implements Preview1OpenFile {
  HostOpenFile(
    this._file, {
    required this.metadata,
    required this.rights,
    required this.descriptorFlags,
  });

  final HostFile _file;

  @override
  final Preview1VirtualNodeMetadata metadata;

  void refreshMetadata() {
    final info = fs.systemCall(() => _file.stat);
    if (info != null) _copyMetadata(metadata, info);
  }

  @override
  final Preview1DescriptorRights rights;

  @override
  int descriptorFlags;

  @override
  int offset = 0;

  @override
  int get length => _file.length;

  @override
  Preview1OpenFileIoResult readInto(Uint8List target, int start, int length) {
    final count = readAtInto(target, start, length, offset);
    offset += count.count;
    return count;
  }

  @override
  Preview1OpenFileIoResult readAtInto(
    Uint8List target,
    int start,
    int length,
    int fileOffset,
  ) => _transfer(_file.read, target, start, length, fileOffset);

  @override
  Preview1OpenFileIoResult writeFrom(Uint8List source, int start, int length) {
    final fileOffset = (descriptorFlags & fdflagAppend) == 0
        ? offset
        : this.length;
    final written = writeAtFrom(source, start, length, fileOffset);
    offset = fileOffset + written.count;
    return written;
  }

  @override
  Preview1OpenFileIoResult writeAtFrom(
    Uint8List source,
    int start,
    int length,
    int fileOffset,
  ) => _transfer(_file.write, source, start, length, fileOffset);

  static Preview1OpenFileIoResult _transfer(
    int Function(Uint8List, int, int, int) transfer,
    Uint8List bytes,
    int start,
    int length,
    int offset,
  ) {
    if (length == 0) return (errno: errnoSuccess, count: 0);
    try {
      final count = fs.systemCall(
        () => transfer(
          bytes,
          start,
          math.min(start + length, bytes.length),
          offset,
        ),
      );
      return (errno: errnoSuccess, count: count);
    } on FileFailure catch (e) {
      return (errno: _errno(e.error), count: 0);
    }
  }

  int setTimes(FilestatTimes update) => _status(() {
    if (!_file.setTimes(update.accessTimeNanos, update.modificationTimeNanos)) {
      throw const FileFailure(_Error.notPermitted);
    }
    refreshMetadata();
  });

  @override
  int setLength(int length) =>
      length < 0 ? errnoInval : _status(() => _file.truncate(length));

  @override
  int allocate(int offset, int length) {
    final end = offset + length;
    if (offset < 0 || length < 0 || end < offset) return errnoInval;
    return end > this.length ? setLength(end) : errnoSuccess;
  }

  @override
  int dataSync() => _status(() => _file.flush(dataOnly: true));

  @override
  int sync() => _status(_file.flush);

  @override
  void close() => _close(_file);
}
