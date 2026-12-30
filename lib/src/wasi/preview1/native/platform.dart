import 'dart:convert';
import 'dart:io' as io;
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../host/native/link.dart';
import '../../../host/native/open_file.dart';
import '../../../host/native/posix_file.dart';
import '../../../host/native/stat.dart';
import '../../../host/native/windows_file.dart';
import '../common/constants.dart' as wasi_common;
import '../common/host.dart';
import '../common/vfs.dart' as wasi_vfs;

final class Host extends Preview1Host {
  Host(wasi_vfs.Preview1VirtualFileSystem vfs, Map<String, String?> preopens)
    : super(vfs, _buildHostPreopens(preopens));

  @override
  (int, int)? identity(String path) {
    final stat = nativeLstat(path);
    return stat == null
        ? null
        : (stat.device.toSigned(64).toInt(), stat.inodeBits);
  }

  @override
  String? canonicalPath(String path) {
    try {
      return io.Directory(path).resolveSymbolicLinksSync();
    } on io.FileSystemException {
      return null;
    }
  }

  @override
  bool isWithinRoot(String path, String root) =>
      _isHostPathWithinRoot(path, root);

  @override
  String? childPath(String directory, String name) {
    if (io.Platform.isWindows && name.contains(':')) return null;
    return _joinNativeHostPath(
      directory,
      name.replaceAll('/', io.Platform.pathSeparator),
    );
  }

  bool isDirectory(String path) =>
      io.FileSystemEntity.typeSync(path, followLinks: false) ==
      io.FileSystemEntityType.directory;

  wasi_vfs.Preview1VirtualOpenResult openPreopenPath(
    String guestPath,
    HostPath hostPreopenPath, {
    required int rightsBase,
    required int rightsInheriting,
    required int descriptorFlags,
    required int oflags,
    required bool hasTrailingSeparator,
    required bool followSymlinks,
  }) {
    var hostPath = hostPreopenPath.hostPath;
    final create = (oflags & wasi_common.oflagCreat) != 0;
    final exclusive = (oflags & wasi_common.oflagExcl) != 0;
    final truncate = (oflags & wasi_common.oflagTrunc) != 0;

    var type = io.FileSystemEntity.typeSync(hostPath, followLinks: false);
    if (type == io.FileSystemEntityType.notFound) {
      if (create) {
        if (hasTrailingSeparator ||
            (oflags & wasi_common.oflagDirectory) != 0) {
          return const wasi_vfs.Preview1VirtualOpenResult.missing();
        }
        final parentType = io.FileSystemEntity.typeSync(
          io.File(hostPath).parent.path,
          followLinks: false,
        );
        if (parentType == io.FileSystemEntityType.notFound) {
          return const wasi_vfs.Preview1VirtualOpenResult.missing();
        }
        if (parentType != io.FileSystemEntityType.directory) {
          return const wasi_vfs.Preview1VirtualOpenResult.notDirectory();
        }
        return _openHostFile(
          hostPath: hostPath,
          rightsBase: rightsBase,
          rightsInheriting: rightsInheriting,
          descriptorFlags: descriptorFlags,
          create: true,
          exclusive: exclusive,
          truncate: truncate,
        );
      }
      return const wasi_vfs.Preview1VirtualOpenResult.missing();
    }
    if (type == io.FileSystemEntityType.link) {
      if (!followSymlinks) {
        return const wasi_vfs.Preview1VirtualOpenResult.symlinkLoop();
      }
      if (create && exclusive) {
        return const wasi_vfs.Preview1VirtualOpenResult.exists();
      }
      final resolved = _resolveHostSymlinkTarget(
        linkHostPath: hostPath,
        hostRoot: hostPreopenPath.hostRoot,
      );
      if (resolved.errno == wasi_common.errnoNotcapable) {
        return const wasi_vfs.Preview1VirtualOpenResult.notCapable();
      }
      if (resolved.errno == wasi_common.errnoLoop) {
        return const wasi_vfs.Preview1VirtualOpenResult.symlinkLoop();
      }
      if (resolved.errno == wasi_common.errnoNoent) {
        return const wasi_vfs.Preview1VirtualOpenResult.missing();
      }
      if (resolved.errno != wasi_common.errnoSuccess) {
        return const wasi_vfs.Preview1VirtualOpenResult.notSupported();
      }
      hostPath = resolved.hostPath!;
      type = io.FileSystemEntity.typeSync(hostPath, followLinks: false);
    }
    if (type == io.FileSystemEntityType.directory) {
      return _openHostDirectory(
        oflags: oflags,
        guestPath: guestPath,
        hostPath: hostPath,
        rightsBase: rightsBase,
        rightsInheriting: rightsInheriting,
        descriptorFlags: descriptorFlags,
      );
    }
    if (type != io.FileSystemEntityType.file) {
      return const wasi_vfs.Preview1VirtualOpenResult.missing();
    }
    if (hasTrailingSeparator || (oflags & wasi_common.oflagDirectory) != 0) {
      return const wasi_vfs.Preview1VirtualOpenResult.notDirectory();
    }
    if (create && exclusive) {
      return const wasi_vfs.Preview1VirtualOpenResult.exists();
    }

    return _openHostFile(
      hostPath: hostPath,
      rightsBase: rightsBase,
      rightsInheriting: rightsInheriting,
      descriptorFlags: descriptorFlags,
      create: false,
      truncate: truncate,
    );
  }

  wasi_vfs.Preview1VirtualOpenResult _openHostDirectory({
    required int oflags,
    required String guestPath,
    required String hostPath,
    required int rightsBase,
    required int rightsInheriting,
    required int descriptorFlags,
  }) {
    try {
      final entries = _hostDirectoryEntries(hostPath);
      return vfs.openDirectoryHandle(
        guestPath,
        oflags: oflags,
        entries: entries,
        metadata: _metadataFromHostPath(hostPath),
        hostPath: hostPath,
        rightsBase: rightsBase,
        rightsInheriting: rightsInheriting,
        descriptorFlags: descriptorFlags,
      );
    } on io.FileSystemException {
      return const wasi_vfs.Preview1VirtualOpenResult.missing();
    }
  }

  wasi_vfs.Preview1VirtualOpenResult _openHostFile({
    required String hostPath,
    required int rightsBase,
    required int rightsInheriting,
    required int descriptorFlags,
    required bool create,
    bool exclusive = false,
    required bool truncate,
  }) {
    NativeOpenFile? opened;
    try {
      final requiresWriteHandle =
          create ||
          truncate ||
          (rightsBase &
                  (wasi_common.rightFdWrite |
                      wasi_common.rightFdAllocate |
                      wasi_common.rightFdFilestatSetSize)) !=
              0;
      opened = NativeOpenFile.open(
        hostPath,
        writable: requiresWriteHandle,
        create: create,
        exclusive: exclusive,
      );
      if (truncate) opened.truncate(0);
      final info = opened.stat;
      return vfs.openFileHandle(
        HostOpenFile(
          opened,
          metadata: info == null
              ? _metadataFromHostPath(hostPath)
              : _metadataFromHostStatInfo(info),
          rights: wasi_vfs.Preview1DescriptorRights.file(
            base: rightsBase,
            inheriting: rightsInheriting,
          ),
          descriptorFlags: descriptorFlags,
        ),
      );
    } on io.FileSystemException catch (error) {
      try {
        opened?.close();
      } on io.FileSystemException {
        // Preserve the open failure as the syscall result.
      }
      if (exclusive &&
          (error is io.PathExistsException || error.osError?.errorCode == 17)) {
        return const wasi_vfs.Preview1VirtualOpenResult.exists();
      }
      return const wasi_vfs.Preview1VirtualOpenResult.missing();
    }
  }

  wasi_vfs.Preview1PathMutationResult createDirectory(String hostPath) {
    final type = io.FileSystemEntity.typeSync(hostPath, followLinks: false);
    if (type != io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.exists;
    }
    final parentType = io.FileSystemEntity.typeSync(
      io.Directory(hostPath).parent.path,
      followLinks: false,
    );
    if (parentType == io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (parentType != io.FileSystemEntityType.directory) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }

    try {
      io.Directory(hostPath).createSync();
      return wasi_vfs.Preview1PathMutationResult.success;
    } on io.FileSystemException {
      return _hostPathMutationError(hostPath);
    }
  }

  wasi_vfs.Preview1PathMutationResult removeDirectory(String hostPath) {
    final type = io.FileSystemEntity.typeSync(hostPath, followLinks: false);
    if (type == io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (type != io.FileSystemEntityType.directory) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }

    final directory = io.Directory(hostPath);
    try {
      if (directory.listSync(followLinks: false).isNotEmpty) {
        return wasi_vfs.Preview1PathMutationResult.notEmpty;
      }
      directory.deleteSync();
      return wasi_vfs.Preview1PathMutationResult.success;
    } on io.FileSystemException {
      return _hostPathMutationError(hostPath);
    }
  }

  wasi_vfs.Preview1PathMutationResult unlinkFile(
    String hostPath, {
    required bool hasTrailingSeparator,
  }) {
    final type = io.FileSystemEntity.typeSync(hostPath, followLinks: false);
    if (hasTrailingSeparator) {
      if (type == io.FileSystemEntityType.directory) {
        return wasi_vfs.Preview1PathMutationResult.isDirectory;
      }
      if (type == io.FileSystemEntityType.file ||
          type == io.FileSystemEntityType.link) {
        return wasi_vfs.Preview1PathMutationResult.notDirectory;
      }
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (type == io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (type == io.FileSystemEntityType.directory) {
      return wasi_vfs.Preview1PathMutationResult.isDirectory;
    }
    if (type != io.FileSystemEntityType.file &&
        type != io.FileSystemEntityType.link) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }

    try {
      if (type == io.FileSystemEntityType.link) {
        io.Link(hostPath).deleteSync();
      } else {
        io.File(hostPath).deleteSync();
      }
      return wasi_vfs.Preview1PathMutationResult.success;
    } on io.FileSystemException {
      return _hostPathMutationError(hostPath);
    }
  }

  wasi_vfs.Preview1PathMutationResult renamePath({
    required String oldGuestPath,
    required String newGuestPath,
    required String oldHostPath,
    required String newHostPath,
  }) {
    if (preopens.containsKey(oldGuestPath)) {
      return wasi_vfs.Preview1PathMutationResult.invalid;
    }

    final oldType = io.FileSystemEntity.typeSync(
      oldHostPath,
      followLinks: false,
    );
    if (oldType == io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (_sameHostPath(oldHostPath, newHostPath)) {
      return wasi_vfs.Preview1PathMutationResult.success;
    }

    final newParentType = io.FileSystemEntity.typeSync(
      io.File(newHostPath).parent.path,
      followLinks: false,
    );
    if (newParentType == io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (newParentType != io.FileSystemEntityType.directory) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }

    final newType = io.FileSystemEntity.typeSync(
      newHostPath,
      followLinks: false,
    );
    if (oldType == io.FileSystemEntityType.directory) {
      if (isChildGuestPath(newGuestPath, oldGuestPath)) {
        return wasi_vfs.Preview1PathMutationResult.invalid;
      }
      if (newType == io.FileSystemEntityType.file ||
          newType == io.FileSystemEntityType.link) {
        return wasi_vfs.Preview1PathMutationResult.notDirectory;
      }
      if (newType == io.FileSystemEntityType.directory &&
          !_sameHostPath(oldHostPath, newHostPath)) {
        final target = io.Directory(newHostPath);
        try {
          if (target.listSync(followLinks: false).isNotEmpty) {
            return wasi_vfs.Preview1PathMutationResult.notEmpty;
          }
          vfs.detachOpenDirectoryFdsForPath(newGuestPath);
          target.deleteSync();
        } on io.FileSystemException {
          return _hostPathMutationError(newHostPath);
        }
      }
      return _renameHostEntity(
        type: oldType,
        oldHostPath: oldHostPath,
        newHostPath: newHostPath,
      );
    }

    if (newType == io.FileSystemEntityType.directory) {
      return wasi_vfs.Preview1PathMutationResult.isDirectory;
    }
    return _renameHostEntity(
      type: oldType,
      oldHostPath: oldHostPath,
      newHostPath: newHostPath,
    );
  }

  wasi_vfs.Preview1PathMutationResult _renameHostEntity({
    required io.FileSystemEntityType type,
    required String oldHostPath,
    required String newHostPath,
  }) {
    try {
      if (type == io.FileSystemEntityType.directory) {
        io.Directory(oldHostPath).renameSync(newHostPath);
      } else if (type == io.FileSystemEntityType.link) {
        io.Link(oldHostPath).renameSync(newHostPath);
      } else {
        io.File(oldHostPath).renameSync(newHostPath);
      }
      return wasi_vfs.Preview1PathMutationResult.success;
    } on io.FileSystemException {
      return _hostPathMutationError(oldHostPath);
    }
  }

  wasi_vfs.Preview1PathMutationResult linkPath({
    required String oldHostPath,
    required String oldHostRoot,
    required bool oldPathFollowSymlinks,
    required String newHostPath,
    required bool newPathHasTrailingSeparator,
  }) {
    final newType = io.FileSystemEntity.typeSync(
      newHostPath,
      followLinks: false,
    );
    if (newPathHasTrailingSeparator) {
      if (newType == io.FileSystemEntityType.directory) {
        return wasi_vfs.Preview1PathMutationResult.exists;
      }
      if (newType == io.FileSystemEntityType.file ||
          newType == io.FileSystemEntityType.link) {
        return wasi_vfs.Preview1PathMutationResult.notDirectory;
      }
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }

    final newParentType = io.FileSystemEntity.typeSync(
      io.File(newHostPath).parent.path,
      followLinks: false,
    );
    if (newParentType == io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (newParentType != io.FileSystemEntityType.directory) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }
    if (newType != io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.exists;
    }

    var sourceHostPath = oldHostPath;
    var oldType = io.FileSystemEntity.typeSync(
      sourceHostPath,
      followLinks: false,
    );
    if (oldType == io.FileSystemEntityType.link && oldPathFollowSymlinks) {
      final resolved = _resolveHostSymlinkTarget(
        linkHostPath: sourceHostPath,
        hostRoot: oldHostRoot,
      );
      if (resolved.errno != wasi_common.errnoSuccess) {
        return pathMutationResultFromErrno(resolved.errno);
      }
      sourceHostPath = resolved.hostPath!;
      oldType = io.FileSystemEntity.typeSync(
        sourceHostPath,
        followLinks: false,
      );
    }
    if (oldType == io.FileSystemEntityType.directory) {
      return wasi_vfs.Preview1PathMutationResult.permissionDenied;
    }
    if (oldType != io.FileSystemEntityType.file &&
        oldType != io.FileSystemEntityType.link) {
      return oldType == io.FileSystemEntityType.notFound
          ? wasi_vfs.Preview1PathMutationResult.noEntry
          : wasi_vfs.Preview1PathMutationResult.permissionDenied;
    }

    return _createHostHardLink(
      oldHostPath: sourceHostPath,
      newHostPath: newHostPath,
    );
  }

  wasi_vfs.Preview1PathMutationResult _createHostHardLink({
    required String oldHostPath,
    required String newHostPath,
  }) {
    try {
      if (nativeHardLink(oldHostPath, newHostPath)) {
        return wasi_vfs.Preview1PathMutationResult.success;
      }
    } on ArgumentError {
      return wasi_vfs.Preview1PathMutationResult.permissionDenied;
    } on UnsupportedError {
      return wasi_vfs.Preview1PathMutationResult.permissionDenied;
    }
    return _hostLinkFailure(oldHostPath: oldHostPath, newHostPath: newHostPath);
  }

  wasi_vfs.Preview1PathMutationResult createSymlink({
    required String target,
    required String linkHostPath,
    required bool hasTrailingSeparator,
  }) {
    if (wasi_vfs.isAbsoluteGuestPath(target)) {
      return wasi_vfs.Preview1PathMutationResult.notCapable;
    }

    final linkType = io.FileSystemEntity.typeSync(
      linkHostPath,
      followLinks: false,
    );
    if (hasTrailingSeparator) {
      if (linkType == io.FileSystemEntityType.directory) {
        return wasi_vfs.Preview1PathMutationResult.exists;
      }
      if (linkType == io.FileSystemEntityType.file ||
          linkType == io.FileSystemEntityType.link) {
        return wasi_vfs.Preview1PathMutationResult.notDirectory;
      }
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (linkType != io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.exists;
    }

    final parentType = io.FileSystemEntity.typeSync(
      io.Link(linkHostPath).parent.path,
      followLinks: false,
    );
    if (parentType == io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (parentType != io.FileSystemEntityType.directory) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }

    try {
      io.Link(linkHostPath).createSync(target);
      return wasi_vfs.Preview1PathMutationResult.success;
    } on io.FileSystemException {
      return _hostCreatePathFailure(linkHostPath);
    }
  }

  ({int errno, Uint8List? targetBytes}) readSymlink(String hostPath) {
    final type = io.FileSystemEntity.typeSync(hostPath, followLinks: false);
    if (type == io.FileSystemEntityType.notFound) {
      return (errno: wasi_common.errnoNoent, targetBytes: null);
    }
    if (type != io.FileSystemEntityType.link) {
      return (errno: wasi_common.errnoInval, targetBytes: null);
    }

    try {
      return (
        errno: wasi_common.errnoSuccess,
        targetBytes: Uint8List.fromList(
          utf8.encode(io.Link(hostPath).targetSync()),
        ),
      );
    } on io.FileSystemException {
      final currentType = io.FileSystemEntity.typeSync(
        hostPath,
        followLinks: false,
      );
      return (
        errno: currentType == io.FileSystemEntityType.notFound
            ? wasi_common.errnoNoent
            : wasi_common.errnoPerm,
        targetBytes: null,
      );
    }
  }

  ({int errno, String? hostPath}) _resolveHostSymlinkTarget({
    required String linkHostPath,
    required String hostRoot,
  }) {
    late final String target;
    try {
      target = io.Link(linkHostPath).targetSync();
    } on io.FileSystemException {
      final type = io.FileSystemEntity.typeSync(
        linkHostPath,
        followLinks: false,
      );
      return (
        errno: type == io.FileSystemEntityType.notFound
            ? wasi_common.errnoNoent
            : wasi_common.errnoPerm,
        hostPath: null,
      );
    }

    final targetHostPath = io.File(target).isAbsolute
        ? target
        : _joinNativeHostPath(io.Link(linkHostPath).parent.path, target);
    final targetType = io.FileSystemEntity.typeSync(
      targetHostPath,
      followLinks: false,
    );
    if (targetType == io.FileSystemEntityType.notFound) {
      return (errno: wasi_common.errnoNoent, hostPath: null);
    }

    try {
      final resolvedTarget = io.File(targetHostPath).resolveSymbolicLinksSync();
      if (!_isHostPathWithinRoot(resolvedTarget, hostRoot)) {
        return (errno: wasi_common.errnoNotcapable, hostPath: null);
      }
      return (errno: wasi_common.errnoSuccess, hostPath: resolvedTarget);
    } on io.FileSystemException catch (error) {
      final errno = _errnoFromHostResolveError(error);
      if (errno != null) {
        return (errno: errno, hostPath: null);
      }
      final currentType = io.FileSystemEntity.typeSync(
        targetHostPath,
        followLinks: false,
      );
      if (currentType == io.FileSystemEntityType.notFound) {
        return (errno: wasi_common.errnoNoent, hostPath: null);
      }
      if (currentType == io.FileSystemEntityType.link) {
        return (errno: wasi_common.errnoLoop, hostPath: null);
      }
      return (errno: wasi_common.errnoPerm, hostPath: null);
    }
  }

  int? _errnoFromHostResolveError(io.FileSystemException error) {
    return switch (error.osError?.errorCode) {
      2 => wasi_common.errnoNoent,
      40 || 62 => wasi_common.errnoLoop,
      _ => null,
    };
  }

  wasi_vfs.Preview1PathMutationResult _hostLinkFailure({
    required String oldHostPath,
    required String newHostPath,
  }) {
    final newType = io.FileSystemEntity.typeSync(
      newHostPath,
      followLinks: false,
    );
    if (newType != io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.exists;
    }
    final newParentType = io.FileSystemEntity.typeSync(
      io.File(newHostPath).parent.path,
      followLinks: false,
    );
    if (newParentType == io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (newParentType != io.FileSystemEntityType.directory) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }
    final oldType = io.FileSystemEntity.typeSync(
      oldHostPath,
      followLinks: false,
    );
    if (oldType == io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (oldType == io.FileSystemEntityType.directory) {
      return wasi_vfs.Preview1PathMutationResult.permissionDenied;
    }
    return wasi_vfs.Preview1PathMutationResult.permissionDenied;
  }

  wasi_vfs.Preview1PathMutationResult _hostCreatePathFailure(String hostPath) {
    final type = io.FileSystemEntity.typeSync(hostPath, followLinks: false);
    if (type != io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.exists;
    }
    final parentType = io.FileSystemEntity.typeSync(
      io.File(hostPath).parent.path,
      followLinks: false,
    );
    if (parentType == io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (parentType != io.FileSystemEntityType.directory) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }
    return wasi_vfs.Preview1PathMutationResult.permissionDenied;
  }

  wasi_vfs.Preview1PathMutationResult _hostPathMutationError(String hostPath) {
    if (io.FileSystemEntity.typeSync(hostPath, followLinks: false) ==
        io.FileSystemEntityType.notFound) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    return wasi_vfs.Preview1PathMutationResult.permissionDenied;
  }

  ({int errno, List<wasi_vfs.Preview1DirectoryEntry>? entries})
  readDirectoryEntries(String hostPath, {required bool followSymlinks}) {
    try {
      final type = io.FileSystemEntity.typeSync(
        hostPath,
        followLinks: followSymlinks,
      );
      if (type == io.FileSystemEntityType.notFound) {
        return (errno: wasi_common.errnoNoent, entries: null);
      }
      if (type != io.FileSystemEntityType.directory) {
        return (errno: wasi_common.errnoNotdir, entries: null);
      }
      return (
        errno: wasi_common.errnoSuccess,
        entries: _hostDirectoryEntries(hostPath),
      );
    } on io.FileSystemException {
      final type = io.FileSystemEntity.typeSync(
        hostPath,
        followLinks: followSymlinks,
      );
      if (type == io.FileSystemEntityType.notFound) {
        return (errno: wasi_common.errnoNoent, entries: null);
      }
      if (type != io.FileSystemEntityType.directory) {
        return (errno: wasi_common.errnoNotdir, entries: null);
      }
      return (errno: wasi_common.errnoPerm, entries: null);
    }
  }

  List<wasi_vfs.Preview1DirectoryEntry> _hostDirectoryEntries(String hostPath) {
    final entities = io.Directory(
      hostPath,
    ).listSync(recursive: false, followLinks: false);
    final entries = <wasi_vfs.Preview1DirectoryEntry>[
      wasi_vfs.Preview1DirectoryEntry(
        name: '.',
        fileType: wasi_common.filetypeDirectory,
        inode: _hostPathInode(hostPath),
      ),
      wasi_vfs.Preview1DirectoryEntry(
        name: '..',
        fileType: wasi_common.filetypeDirectory,
        inode: _hostPathInode(io.Directory(hostPath).parent.path),
      ),
    ];
    for (final entity in entities) {
      final name = _hostEntityName(entity.path);
      if (name.isEmpty) {
        continue;
      }
      final type = io.FileSystemEntity.typeSync(
        entity.path,
        followLinks: false,
      );
      final fileType = _hostDirectoryEntryFileType(type);
      if (fileType == null) {
        continue;
      }
      entries.add(
        wasi_vfs.Preview1DirectoryEntry(
          name: name,
          fileType: fileType,
          inode: _hostEntityInode(entity),
        ),
      );
    }
    entries.sort((a, b) => a.name.compareTo(b.name));
    return entries;
  }

  int? _hostDirectoryEntryFileType(io.FileSystemEntityType type) {
    if (type == io.FileSystemEntityType.file) {
      return wasi_common.filetypeRegularFile;
    }
    if (type == io.FileSystemEntityType.directory) {
      return wasi_common.filetypeDirectory;
    }
    if (type == io.FileSystemEntityType.link) {
      return wasi_common.filetypeSymbolicLink;
    }
    return null;
  }

  int _hostEntityInode(io.FileSystemEntity entity) =>
      _hostPathInode(entity.path);

  String _hostEntityName(String path) {
    final sanitized = path.replaceAll('\\', '/');
    final slash = sanitized.lastIndexOf('/');
    return slash == -1 ? sanitized : sanitized.substring(slash + 1);
  }

  ({int errno, wasi_vfs.Preview1VirtualPathEntry? entry}) pathEntry(
    HostPath hostPreopenPath, {
    required bool followSymlinks,
  }) {
    return _hostPathEntryForHostPath(
      hostPath: hostPreopenPath.hostPath,
      hostRoot: hostPreopenPath.hostRoot,
      followSymlinks: followSymlinks,
    );
  }

  ({int errno, wasi_vfs.Preview1VirtualPathEntry? entry})
  _hostPathEntryForHostPath({
    required String hostPath,
    required String hostRoot,
    required bool followSymlinks,
  }) {
    final type = io.FileSystemEntity.typeSync(hostPath, followLinks: false);
    if (type == io.FileSystemEntityType.notFound) {
      return (errno: wasi_common.errnoNoent, entry: null);
    }
    if (type == io.FileSystemEntityType.link) {
      if (!followSymlinks) {
        return _hostSymlinkPathEntry(hostPath);
      }
      final resolved = _resolveHostSymlinkTarget(
        linkHostPath: hostPath,
        hostRoot: hostRoot,
      );
      if (resolved.errno != wasi_common.errnoSuccess) {
        return (errno: resolved.errno, entry: null);
      }
      return _hostPathEntryForHostPath(
        hostPath: resolved.hostPath!,
        hostRoot: hostRoot,
        followSymlinks: false,
      );
    }

    try {
      switch (type) {
        case io.FileSystemEntityType.file:
          final stat = io.File(hostPath).statSync();
          return (
            errno: wasi_common.errnoSuccess,
            entry: wasi_vfs.Preview1VirtualPathEntry(
              kind: wasi_vfs.Preview1VirtualPathEntryKind.file,
              metadata: _metadataFromHostPath(hostPath),
              size: stat.size,
            ),
          );
        case io.FileSystemEntityType.directory:
          return (
            errno: wasi_common.errnoSuccess,
            entry: wasi_vfs.Preview1VirtualPathEntry(
              kind: wasi_vfs.Preview1VirtualPathEntryKind.directory,
              metadata: _metadataFromHostPath(hostPath),
            ),
          );
        case io.FileSystemEntityType.link:
        case io.FileSystemEntityType.notFound:
          return (errno: wasi_common.errnoNoent, entry: null);
        case io.FileSystemEntityType.pipe:
        case io.FileSystemEntityType.unixDomainSock:
          return (errno: wasi_common.errnoNotsup, entry: null);
      }
      return (errno: wasi_common.errnoNotsup, entry: null);
    } on io.FileSystemException {
      return (errno: wasi_common.errnoNoent, entry: null);
    }
  }

  ({int errno, wasi_vfs.Preview1VirtualPathEntry? entry}) _hostSymlinkPathEntry(
    String hostPath,
  ) {
    final target = readSymlink(hostPath);
    if (target.errno != wasi_common.errnoSuccess) {
      return (errno: target.errno, entry: null);
    }
    return (
      errno: wasi_common.errnoSuccess,
      entry: wasi_vfs.Preview1VirtualPathEntry(
        kind: wasi_vfs.Preview1VirtualPathEntryKind.symlink,
        metadata: _metadataFromHostLstat(hostPath),
        size: target.targetBytes!.length,
      ),
    );
  }

  int applyFileFilestatTimes(
    HostOpenFile opened, {
    required FilestatTimes update,
  }) {
    if (!opened._file.setTimes(
      update.accessTimeNanos,
      update.modificationTimeNanos,
    )) {
      return wasi_common.errnoPerm;
    }
    opened.refreshMetadata();
    return wasi_common.errnoSuccess;
  }

  int applyPathFilestatTimes({
    required String hostPath,
    required String hostRoot,
    required bool followSymlinks,
    required FilestatTimes update,
  }) {
    var targetHostPath = hostPath;
    var type = io.FileSystemEntity.typeSync(targetHostPath, followLinks: false);
    if (type == io.FileSystemEntityType.link) {
      if (!followSymlinks) {
        return _applyHostPathResolvedFilestatTimes(
          hostPath: targetHostPath,
          type: type,
          update: update,
        );
      }
      final resolved = _resolveHostSymlinkTarget(
        linkHostPath: targetHostPath,
        hostRoot: hostRoot,
      );
      if (resolved.errno != wasi_common.errnoSuccess) {
        return resolved.errno;
      }
      targetHostPath = resolved.hostPath!;
      type = io.FileSystemEntity.typeSync(targetHostPath, followLinks: false);
    }
    if (type == io.FileSystemEntityType.notFound) {
      return wasi_common.errnoNoent;
    }
    return _applyHostPathResolvedFilestatTimes(
      hostPath: targetHostPath,
      type: type,
      update: update,
    );
  }

  int _applyHostPathResolvedFilestatTimes({
    required String hostPath,
    required io.FileSystemEntityType type,
    required FilestatTimes update,
  }) {
    if (type != io.FileSystemEntityType.file &&
        type != io.FileSystemEntityType.directory &&
        type != io.FileSystemEntityType.link) {
      return wasi_common.errnoNotsup;
    }
    final access = update.accessTimeNanos;
    final modification = update.modificationTimeNanos;
    if (io.Platform.isWindows) {
      return windowsSetTimes(hostPath, access, modification)
          ? wasi_common.errnoSuccess
          : wasi_common.errnoPerm;
    }
    if (!supportsPosixDescriptorIo) return wasi_common.errnoNotsup;
    return switch (setPosixPathTimes(hostPath, access, modification)) {
      0 => wasi_common.errnoSuccess,
      2 => wasi_common.errnoNoent,
      22 => wasi_common.errnoInval,
      _ => wasi_common.errnoPerm,
    };
  }
}

Map<String, String?> _buildHostPreopens(Map<String, String?> preopens) {
  final hostPreopens = <String, String?>{};
  for (final entry in preopens.entries) {
    final pathValue = entry.value;
    if (pathValue == null) {
      hostPreopens[wasi_vfs.normalizeGuestPath(entry.key)] = null;
      continue;
    }
    final directory = io.Directory(pathValue).absolute;
    if (directory.existsSync()) {
      hostPreopens[wasi_vfs.normalizeGuestPath(entry.key)] = directory
          .resolveSymbolicLinksSync();
    }
  }
  return hostPreopens;
}

String _joinNativeHostPath(String root, String relative) {
  if (relative.isEmpty) {
    return root;
  }
  final separator = io.Platform.pathSeparator;
  return root.endsWith(separator)
      ? '$root$relative'
      : '$root$separator$relative';
}

bool _isHostPathWithinRoot(String path, String root) {
  final normalizedPath = io.File(path).absolute.path;
  final normalizedRoot = io.Directory(root).absolute.path;
  final separator = io.Platform.pathSeparator;
  if (normalizedRoot.endsWith(separator)) {
    return normalizedPath == normalizedRoot ||
        normalizedPath.startsWith(normalizedRoot);
  }
  return normalizedPath == normalizedRoot ||
      normalizedPath.startsWith('$normalizedRoot$separator');
}

bool _sameHostPath(String left, String right) =>
    io.File(left).absolute.path == io.File(right).absolute.path;

wasi_vfs.Preview1VirtualNodeMetadata _metadataFromHostStat(io.FileStat stat) {
  final metadata = wasi_vfs.Preview1VirtualNodeMetadata();
  final accessed = stat.accessed.microsecondsSinceEpoch * 1000;
  final modified = stat.modified.microsecondsSinceEpoch * 1000;
  if (accessed > 0) {
    metadata.accessTimeNanos = BigInt.from(accessed);
  }
  if (modified > 0) {
    metadata.modificationTimeNanos = BigInt.from(modified);
  }
  return metadata;
}

wasi_vfs.Preview1VirtualNodeMetadata _metadataFromHostPath(String hostPath) {
  final info = nativeLstat(hostPath);
  if (info == null) {
    return _metadataFromHostStat(io.File(hostPath).statSync());
  }
  return _metadataFromHostStatInfo(info);
}

wasi_vfs.Preview1VirtualNodeMetadata _metadataFromHostLstat(String hostPath) {
  final info = nativeLstat(hostPath);
  return info == null
      ? wasi_vfs.Preview1VirtualNodeMetadata()
      : _metadataFromHostStatInfo(info);
}

wasi_vfs.Preview1VirtualNodeMetadata _metadataFromHostStatInfo(
  NativeStat info,
) {
  final metadata = wasi_vfs.Preview1VirtualNodeMetadata(
    inode: info.inodeBits,
    device: info.device.toSigned(64).toInt(),
  );
  _copyHostStatInfoToMetadata(metadata, info);
  return metadata;
}

void _copyHostStatInfoToMetadata(
  wasi_vfs.Preview1VirtualNodeMetadata metadata,
  NativeStat info,
) {
  metadata.linkCount = info.linkCount.toInt();
  metadata.accessTimeNanos = info.accessTimeNanos;
  metadata.modificationTimeNanos = info.modificationTimeNanos;
}

int _hostPathInode(String hostPath) =>
    nativeLstat(hostPath)?.inodeBits ??
    wasi_vfs.Preview1VirtualNodeMetadata().inode;

final class HostOpenFile implements wasi_vfs.Preview1OpenFile {
  HostOpenFile(
    this._file, {
    required this.metadata,
    required this.rights,
    required this.descriptorFlags,
  });

  final NativeOpenFile _file;

  @override
  final wasi_vfs.Preview1VirtualNodeMetadata metadata;

  void refreshMetadata() {
    final info = _file.stat;
    if (info != null) _copyHostStatInfoToMetadata(metadata, info);
  }

  @override
  final wasi_vfs.Preview1DescriptorRights rights;

  @override
  int descriptorFlags;

  @override
  int offset = 0;

  @override
  int get length => _file.length;

  @override
  wasi_vfs.Preview1OpenFileIoResult readInto(
    Uint8List target,
    int start,
    int length,
  ) {
    final count = readAtInto(target, start, length, offset);
    offset += count.count;
    return count;
  }

  @override
  wasi_vfs.Preview1OpenFileIoResult readAtInto(
    Uint8List target,
    int start,
    int length,
    int fileOffset,
  ) {
    if (length <= 0 || fileOffset < 0 || start < 0 || start >= target.length) {
      return (errno: wasi_common.errnoSuccess, count: 0);
    }
    final end = math.min(target.length, start + length);
    try {
      return (
        errno: wasi_common.errnoSuccess,
        count: _file.read(target, start, end, fileOffset),
      );
    } on io.FileSystemException {
      return (errno: wasi_common.errnoIo, count: 0);
    }
  }

  @override
  wasi_vfs.Preview1OpenFileIoResult writeFrom(
    Uint8List source,
    int start,
    int length,
  ) {
    final fileOffset = (descriptorFlags & wasi_common.fdflagAppend) == 0
        ? offset
        : this.length;
    final written = writeAtFrom(source, start, length, fileOffset);
    offset = fileOffset + written.count;
    return written;
  }

  @override
  wasi_vfs.Preview1OpenFileIoResult writeAtFrom(
    Uint8List source,
    int start,
    int length,
    int fileOffset,
  ) {
    if (length <= 0 || fileOffset < 0 || start < 0 || start >= source.length) {
      return (errno: wasi_common.errnoSuccess, count: 0);
    }
    final end = math.min(source.length, start + length);
    try {
      return (
        errno: wasi_common.errnoSuccess,
        count: _file.write(source, start, end, fileOffset),
      );
    } on io.FileSystemException {
      return (errno: wasi_common.errnoIo, count: 0);
    }
  }

  @override
  int setLength(int length) {
    if (length < 0) {
      return wasi_common.errnoInval;
    }
    try {
      _file.truncate(length);
      return wasi_common.errnoSuccess;
    } on io.FileSystemException {
      return wasi_common.errnoIo;
    }
  }

  @override
  int allocate(int offset, int length) {
    if (offset < 0 || length < 0 || offset + length < offset) {
      return wasi_common.errnoInval;
    }
    final requiredLength = offset + length;
    final currentLength = this.length;
    if (requiredLength > currentLength) {
      return setLength(requiredLength);
    }
    return wasi_common.errnoSuccess;
  }

  @override
  int dataSync() => _flush();

  @override
  int sync() => _flush();

  int _flush() {
    try {
      _file.flush();
      return wasi_common.errnoSuccess;
    } on io.FileSystemException {
      return wasi_common.errnoIo;
    }
  }

  @override
  void close() {
    try {
      _file.close();
    } on io.FileSystemException {
      // WASI close is idempotent at this boundary.
    }
  }
}
