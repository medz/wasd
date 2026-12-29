@JS()
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../wasi.dart' as wasi_iface;
import '../common/constants.dart' as wasi_common;
import '../common/host.dart';
import '../common/vfs.dart' as wasi_vfs;

final class Host extends Preview1Host {
  Host(wasi_vfs.Preview1VirtualFileSystem vfs, Map<String, String> preopens)
    : super(vfs, _buildHostPreopens(preopens));

  static const int _maxWebCryptoGetRandomValuesLength = 65536;
  late final _crypto = _requireWebCrypto();
  late final _fs = _requireNodeBuiltin('node:fs')!;

  @override
  String? resolvePath(String root, String relative) {
    final path = _nodeResolvePath(root, relative);
    return _nodePathWithinRoot(path, root) ? path : null;
  }

  bool isDirectory(String path) {
    final stat = _nodeLstat(_fs, path);
    return stat != null && _nodeStatMethod(stat, 'isDirectory');
  }

  void fillSecureRandom(
    Uint8List bytes, {
    required int start,
    required int length,
  }) {
    var offset = 0;
    while (offset < length) {
      final chunkLength = math.min(
        length - offset,
        _maxWebCryptoGetRandomValuesLength,
      );
      final chunk = Uint8List.sublistView(
        bytes,
        start + offset,
        start + offset + chunkLength,
      );
      _crypto.callMethodVarArgs<JSAny?>('getRandomValues'.toJS, [chunk.toJS]);
      offset += chunkLength;
    }
  }

  int applyFileFilestatTimes(
    HostOpenFile opened, {
    required int accessTimeNanos,
    required int modificationTimeNanos,
    required int flags,
  }) {
    final update = resolveFilestatTimeUpdate(
      accessTimeNanos: accessTimeNanos,
      modificationTimeNanos: modificationTimeNanos,
      flags: flags,
    );
    if (update.errno != wasi_common.errnoSuccess) {
      return update.errno;
    }
    return _applyHostResolvedFilestatTimes(
      fs: opened._fs,
      fd: opened._fd,
      metadata: opened.metadata,
      update: update,
    );
  }

  int applyPathFilestatTimes({
    required String hostPath,
    required String hostRoot,
    required bool followSymlinks,
    required int accessTimeNanos,
    required int modificationTimeNanos,
    required int flags,
  }) {
    final fs = _fs;
    final update = resolveFilestatTimeUpdate(
      accessTimeNanos: accessTimeNanos,
      modificationTimeNanos: modificationTimeNanos,
      flags: flags,
    );
    if (update.errno != wasi_common.errnoSuccess) {
      return update.errno;
    }

    var targetHostPath = hostPath;
    var stat = _nodeLstat(fs, targetHostPath);
    if (stat == null) {
      return wasi_common.errnoNoent;
    }
    if (_nodeStatMethod(stat, 'isSymbolicLink')) {
      if (!followSymlinks) {
        return _applyHostResolvedFilestatTimes(
          fs: fs,
          hostPath: targetHostPath,
          noFollowSymlink: true,
          update: update,
        );
      }
      final resolved = _resolveHostSymlinkTarget(
        fs: fs,
        linkHostPath: targetHostPath,
        hostRoot: hostRoot,
      );
      if (resolved.errno != wasi_common.errnoSuccess) {
        return resolved.errno;
      }
      targetHostPath = resolved.hostPath!;
      stat = _nodeLstat(fs, targetHostPath);
      if (stat == null) {
        return wasi_common.errnoNoent;
      }
    }
    if (!_nodeStatMethod(stat, 'isFile') &&
        !_nodeStatMethod(stat, 'isDirectory')) {
      return wasi_common.errnoNotsup;
    }
    return _applyHostResolvedFilestatTimes(
      fs: fs,
      hostPath: targetHostPath,
      update: update,
    );
  }

  int _applyHostResolvedFilestatTimes({
    required JSObject fs,
    int? fd,
    String? hostPath,
    wasi_vfs.Preview1VirtualNodeMetadata? metadata,
    bool noFollowSymlink = false,
    required ({int errno, int? accessTimeNanos, int? modificationTimeNanos})
    update,
  }) {
    assert(fd != null || hostPath != null);
    final stat = fd != null ? _nodeTryFstat(fs, fd) : _nodeLstat(fs, hostPath!);
    if (stat == null) {
      return fd != null ? wasi_common.errnoBadf : wasi_common.errnoNoent;
    }

    final accessTimeNanos =
        update.accessTimeNanos ?? _nodeStatTimeNanos(stat, 'atimeMs');
    final modificationTimeNanos =
        update.modificationTimeNanos ?? _nodeStatTimeNanos(stat, 'mtimeMs');
    if (accessTimeNanos == null || modificationTimeNanos == null) {
      return wasi_common.errnoInval;
    }

    try {
      if (fd != null) {
        fs.callMethodVarArgs<JSAny?>('futimesSync'.toJS, [
          fd.toJS,
          _nodeTimeSeconds(accessTimeNanos).toJS,
          _nodeTimeSeconds(modificationTimeNanos).toJS,
        ]);
      } else {
        fs.callMethodVarArgs<JSAny?>(
          (noFollowSymlink ? 'lutimesSync' : 'utimesSync').toJS,
          [
            hostPath!.toJS,
            _nodeTimeSeconds(accessTimeNanos).toJS,
            _nodeTimeSeconds(modificationTimeNanos).toJS,
          ],
        );
      }
      if (metadata != null) {
        final refreshed = fd != null
            ? _nodeTryFstat(fs, fd)
            : _nodeLstat(fs, hostPath!);
        if (refreshed != null) {
          _copyNodeStatToMetadata(metadata, refreshed);
        }
      }
      return wasi_common.errnoSuccess;
    } catch (_) {
      if (hostPath != null && _nodeLstat(fs, hostPath) == null) {
        return wasi_common.errnoNoent;
      }
      return wasi_common.errnoPerm;
    }
  }

  double _nodeTimeSeconds(int nanos) => nanos / 1000000000;

  int? _nodeStatTimeNanos(JSObject stat, String property) {
    final value = _nodeStatDouble(stat, property);
    return value == null ? null : (value * 1000000).toInt();
  }

  void _copyNodeStatToMetadata(
    wasi_vfs.Preview1VirtualNodeMetadata metadata,
    JSObject stat,
  ) {
    _copyNodeStatFieldsToMetadata(metadata, stat);
  }

  wasi_vfs.Preview1VirtualOpenResult openPreopenPath(
    String guestPath, {
    required int rightsBase,
    required int rightsInheriting,
    required int descriptorFlags,
    required int oflags,
    required bool hasTrailingSeparator,
    required bool followSymlinks,
  }) {
    final hostPreopenPath = preopenForGuestPath(guestPath);
    if (hostPreopenPath == null) {
      return const wasi_vfs.Preview1VirtualOpenResult.missing();
    }
    final fs = _requireNodeBuiltin('node:fs');
    if (fs == null) {
      return const wasi_vfs.Preview1VirtualOpenResult.missing();
    }
    var hostPath = hostPreopenPath.hostPath;
    final create = (oflags & wasi_common.oflagCreat) != 0;
    final exclusive = (oflags & wasi_common.oflagExcl) != 0;
    final truncate = (oflags & wasi_common.oflagTrunc) != 0;

    var stat = _nodeLstat(fs, hostPath);
    if (stat == null) {
      if (!create) {
        return const wasi_vfs.Preview1VirtualOpenResult.missing();
      }
      if (hasTrailingSeparator || (oflags & wasi_common.oflagDirectory) != 0) {
        return const wasi_vfs.Preview1VirtualOpenResult.missing();
      }
      final parent = _nodePathDirname(hostPath);
      final parentStat = parent == null ? null : _nodeLstat(fs, parent);
      if (parentStat == null) {
        return const wasi_vfs.Preview1VirtualOpenResult.missing();
      }
      if (!_nodeStatMethod(parentStat, 'isDirectory')) {
        return const wasi_vfs.Preview1VirtualOpenResult.notDirectory();
      }
      return _openHostFile(
        fs: fs,
        hostPath: hostPath,
        rightsBase: rightsBase,
        rightsInheriting: rightsInheriting,
        descriptorFlags: descriptorFlags,
        create: true,
        exclusive: exclusive,
        truncate: truncate,
      );
    }

    if (_nodeStatMethod(stat, 'isSymbolicLink')) {
      if (!followSymlinks) {
        return const wasi_vfs.Preview1VirtualOpenResult.symlinkLoop();
      }
      if (create && exclusive) {
        return const wasi_vfs.Preview1VirtualOpenResult.exists();
      }
      final resolved = _resolveHostSymlinkTarget(
        fs: fs,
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
      stat = _nodeLstat(fs, hostPath);
      if (stat == null) {
        return const wasi_vfs.Preview1VirtualOpenResult.missing();
      }
    }
    if (_nodeStatMethod(stat, 'isDirectory')) {
      return _openHostDirectory(
        oflags: oflags,
        fs: fs,
        guestPath: guestPath,
        hostPath: hostPath,
        stat: stat,
        rightsBase: rightsBase,
        rightsInheriting: rightsInheriting,
        descriptorFlags: descriptorFlags,
      );
    }
    if (!_nodeStatMethod(stat, 'isFile')) {
      return const wasi_vfs.Preview1VirtualOpenResult.missing();
    }
    if (hasTrailingSeparator || (oflags & wasi_common.oflagDirectory) != 0) {
      return const wasi_vfs.Preview1VirtualOpenResult.notDirectory();
    }
    if (create && exclusive) {
      return const wasi_vfs.Preview1VirtualOpenResult.exists();
    }
    return _openHostFile(
      fs: fs,
      hostPath: hostPath,
      rightsBase: rightsBase,
      rightsInheriting: rightsInheriting,
      descriptorFlags: descriptorFlags,
      create: false,
      exclusive: false,
      truncate: truncate,
    );
  }

  wasi_vfs.Preview1PathMutationResult createDirectory(String hostPath) {
    final fs = _fs;
    if (_nodeLstat(fs, hostPath) != null) {
      return wasi_vfs.Preview1PathMutationResult.exists;
    }
    final parent = _nodePathDirname(hostPath);
    final parentStat = parent == null ? null : _nodeLstat(fs, parent);
    if (parentStat == null) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (!_nodeStatMethod(parentStat, 'isDirectory')) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }

    try {
      fs.callMethodVarArgs<JSAny?>('mkdirSync'.toJS, [hostPath.toJS]);
      return wasi_vfs.Preview1PathMutationResult.success;
    } catch (_) {
      return _hostCreatePathFailure(fs, hostPath);
    }
  }

  wasi_vfs.Preview1PathMutationResult removeDirectory(String hostPath) {
    final fs = _fs;
    final stat = _nodeLstat(fs, hostPath);
    if (stat == null) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (!_nodeStatMethod(stat, 'isDirectory')) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }

    final names = _nodeReadDirectoryNames(fs, hostPath);
    if (names == null) {
      return _hostPathMutationError(fs, hostPath);
    }
    if (names.isNotEmpty) {
      return wasi_vfs.Preview1PathMutationResult.notEmpty;
    }

    try {
      fs.callMethodVarArgs<JSAny?>('rmdirSync'.toJS, [hostPath.toJS]);
      return wasi_vfs.Preview1PathMutationResult.success;
    } catch (_) {
      return _hostPathMutationError(fs, hostPath);
    }
  }

  wasi_vfs.Preview1PathMutationResult unlinkFile(
    String hostPath, {
    required bool hasTrailingSeparator,
  }) {
    final fs = _fs;
    final stat = _nodeLstat(fs, hostPath);
    final isDirectory = stat != null && _nodeStatMethod(stat, 'isDirectory');
    final isFile = stat != null && _nodeStatMethod(stat, 'isFile');
    final isSymlink = stat != null && _nodeStatMethod(stat, 'isSymbolicLink');
    if (hasTrailingSeparator) {
      if (isDirectory) {
        return wasi_vfs.Preview1PathMutationResult.isDirectory;
      }
      if (isFile || isSymlink) {
        return wasi_vfs.Preview1PathMutationResult.notDirectory;
      }
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (stat == null) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (isDirectory) {
      return wasi_vfs.Preview1PathMutationResult.isDirectory;
    }
    if (!isFile && !isSymlink) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }

    try {
      fs.callMethodVarArgs<JSAny?>('unlinkSync'.toJS, [hostPath.toJS]);
      return wasi_vfs.Preview1PathMutationResult.success;
    } catch (_) {
      return _hostPathMutationError(fs, hostPath);
    }
  }

  wasi_vfs.Preview1PathMutationResult renamePath({
    required String oldGuestPath,
    required String newGuestPath,
    required String oldHostPath,
    required String newHostPath,
  }) {
    final fs = _fs;
    if (preopens.containsKey(oldGuestPath)) {
      return wasi_vfs.Preview1PathMutationResult.invalid;
    }

    final oldStat = _nodeLstat(fs, oldHostPath);
    if (oldStat == null) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (oldHostPath == newHostPath) {
      return wasi_vfs.Preview1PathMutationResult.success;
    }

    final newParent = _nodePathDirname(newHostPath);
    final newParentStat = newParent == null ? null : _nodeLstat(fs, newParent);
    if (newParentStat == null) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (!_nodeStatMethod(newParentStat, 'isDirectory')) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }

    final oldIsDirectory = _nodeStatMethod(oldStat, 'isDirectory');
    final newStat = _nodeLstat(fs, newHostPath);
    final newIsDirectory =
        newStat != null && _nodeStatMethod(newStat, 'isDirectory');
    if (oldIsDirectory) {
      if (isChildGuestPath(newGuestPath, oldGuestPath)) {
        return wasi_vfs.Preview1PathMutationResult.invalid;
      }
      final newIsFile = newStat != null && _nodeStatMethod(newStat, 'isFile');
      final newIsSymlink =
          newStat != null && _nodeStatMethod(newStat, 'isSymbolicLink');
      if (newIsFile || newIsSymlink) {
        return wasi_vfs.Preview1PathMutationResult.notDirectory;
      }
      if (newIsDirectory) {
        final names = _nodeReadDirectoryNames(fs, newHostPath);
        if (names == null) {
          return _hostPathMutationError(fs, newHostPath);
        }
        if (names.isNotEmpty) {
          return wasi_vfs.Preview1PathMutationResult.notEmpty;
        }
        try {
          vfs.detachOpenDirectoryFdsForPath(newGuestPath);
          fs.callMethodVarArgs<JSAny?>('rmdirSync'.toJS, [newHostPath.toJS]);
        } catch (_) {
          return _hostPathMutationError(fs, newHostPath);
        }
      }
      return _renameHostEntity(fs, oldHostPath, newHostPath);
    }

    if (newIsDirectory) {
      return wasi_vfs.Preview1PathMutationResult.isDirectory;
    }
    return _renameHostEntity(fs, oldHostPath, newHostPath);
  }

  wasi_vfs.Preview1PathMutationResult _renameHostEntity(
    JSObject fs,
    String oldHostPath,
    String newHostPath,
  ) {
    try {
      fs.callMethodVarArgs<JSAny?>('renameSync'.toJS, [
        oldHostPath.toJS,
        newHostPath.toJS,
      ]);
      return wasi_vfs.Preview1PathMutationResult.success;
    } catch (_) {
      return _hostPathMutationError(fs, oldHostPath);
    }
  }

  wasi_vfs.Preview1PathMutationResult linkPath({
    required String oldHostPath,
    required String oldHostRoot,
    required bool oldPathFollowSymlinks,
    required String newHostPath,
    required bool newPathHasTrailingSeparator,
  }) {
    final fs = _fs;
    final newStat = _nodeLstat(fs, newHostPath);
    final newIsDirectory =
        newStat != null && _nodeStatMethod(newStat, 'isDirectory');
    final newIsFile = newStat != null && _nodeStatMethod(newStat, 'isFile');
    final newIsSymlink =
        newStat != null && _nodeStatMethod(newStat, 'isSymbolicLink');
    if (newPathHasTrailingSeparator) {
      if (newIsDirectory) {
        return wasi_vfs.Preview1PathMutationResult.exists;
      }
      if (newIsFile || newIsSymlink) {
        return wasi_vfs.Preview1PathMutationResult.notDirectory;
      }
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }

    final newParent = _nodePathDirname(newHostPath);
    final newParentStat = newParent == null ? null : _nodeLstat(fs, newParent);
    if (newParentStat == null) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (!_nodeStatMethod(newParentStat, 'isDirectory')) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }
    if (newStat != null) {
      return wasi_vfs.Preview1PathMutationResult.exists;
    }

    var sourceHostPath = oldHostPath;
    var oldStat = _nodeLstat(fs, sourceHostPath);
    if (oldStat == null) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (_nodeStatMethod(oldStat, 'isSymbolicLink')) {
      if (!oldPathFollowSymlinks) {
        final target = _readHostSymlinkTarget(fs, sourceHostPath);
        if (target.errno != wasi_common.errnoSuccess) {
          return pathMutationResultFromErrno(target.errno);
        }
        try {
          fs.callMethodVarArgs<JSAny?>('symlinkSync'.toJS, [
            target.target!.toJS,
            newHostPath.toJS,
          ]);
          return wasi_vfs.Preview1PathMutationResult.success;
        } catch (_) {
          return _hostCreatePathFailure(fs, newHostPath);
        }
      }
      final resolved = _resolveHostSymlinkTarget(
        fs: fs,
        linkHostPath: sourceHostPath,
        hostRoot: oldHostRoot,
      );
      if (resolved.errno != wasi_common.errnoSuccess) {
        return pathMutationResultFromErrno(resolved.errno);
      }
      sourceHostPath = resolved.hostPath!;
      oldStat = _nodeLstat(fs, sourceHostPath);
      if (oldStat == null) {
        return wasi_vfs.Preview1PathMutationResult.noEntry;
      }
    }
    if (_nodeStatMethod(oldStat, 'isDirectory')) {
      return wasi_vfs.Preview1PathMutationResult.permissionDenied;
    }
    if (!_nodeStatMethod(oldStat, 'isFile')) {
      return wasi_vfs.Preview1PathMutationResult.permissionDenied;
    }

    try {
      fs.callMethodVarArgs<JSAny?>('linkSync'.toJS, [
        sourceHostPath.toJS,
        newHostPath.toJS,
      ]);
      return wasi_vfs.Preview1PathMutationResult.success;
    } catch (_) {
      return _hostLinkFailure(
        fs: fs,
        oldHostPath: oldHostPath,
        newHostPath: newHostPath,
      );
    }
  }

  wasi_vfs.Preview1PathMutationResult createSymlink({
    required String target,
    required String linkHostPath,
    required bool hasTrailingSeparator,
  }) {
    final fs = _fs;
    if (wasi_vfs.isAbsoluteGuestPath(target)) {
      return wasi_vfs.Preview1PathMutationResult.notCapable;
    }

    final linkStat = _nodeLstat(fs, linkHostPath);
    final linkIsDirectory =
        linkStat != null && _nodeStatMethod(linkStat, 'isDirectory');
    final linkIsFile = linkStat != null && _nodeStatMethod(linkStat, 'isFile');
    final linkIsSymlink =
        linkStat != null && _nodeStatMethod(linkStat, 'isSymbolicLink');
    if (hasTrailingSeparator) {
      if (linkIsDirectory) {
        return wasi_vfs.Preview1PathMutationResult.exists;
      }
      if (linkIsFile || linkIsSymlink) {
        return wasi_vfs.Preview1PathMutationResult.notDirectory;
      }
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (linkStat != null) {
      return wasi_vfs.Preview1PathMutationResult.exists;
    }

    final parent = _nodePathDirname(linkHostPath);
    final parentStat = parent == null ? null : _nodeLstat(fs, parent);
    if (parentStat == null) {
      return wasi_vfs.Preview1PathMutationResult.noEntry;
    }
    if (!_nodeStatMethod(parentStat, 'isDirectory')) {
      return wasi_vfs.Preview1PathMutationResult.notDirectory;
    }

    try {
      fs.callMethodVarArgs<JSAny?>('symlinkSync'.toJS, [
        target.toJS,
        linkHostPath.toJS,
      ]);
      return wasi_vfs.Preview1PathMutationResult.success;
    } catch (_) {
      return _hostCreatePathFailure(fs, linkHostPath);
    }
  }

  ({int errno, Uint8List? targetBytes}) readSymlink(String hostPath) {
    final fs = _fs;
    final target = _readHostSymlinkTarget(fs, hostPath);
    if (target.errno != wasi_common.errnoSuccess) {
      return (errno: target.errno, targetBytes: null);
    }
    return (
      errno: wasi_common.errnoSuccess,
      targetBytes: Uint8List.fromList(utf8.encode(target.target!)),
    );
  }

  ({int errno, String? target}) _readHostSymlinkTarget(
    JSObject fs,
    String hostPath,
  ) {
    final stat = _nodeLstat(fs, hostPath);
    if (stat == null) {
      return (errno: wasi_common.errnoNoent, target: null);
    }
    if (!_nodeStatMethod(stat, 'isSymbolicLink')) {
      return (errno: wasi_common.errnoInval, target: null);
    }

    try {
      final target = fs.callMethodVarArgs<JSAny?>('readlinkSync'.toJS, [
        hostPath.toJS,
        'utf8'.toJS,
      ]);
      return (
        errno: wasi_common.errnoSuccess,
        target: _jsString(target).toDart,
      );
    } catch (_) {
      return (
        errno: _nodeLstat(fs, hostPath) == null
            ? wasi_common.errnoNoent
            : wasi_common.errnoPerm,
        target: null,
      );
    }
  }

  ({int errno, String? hostPath}) _resolveHostSymlinkTarget({
    required JSObject fs,
    required String linkHostPath,
    required String hostRoot,
  }) {
    final target = _readHostSymlinkTarget(fs, linkHostPath);
    if (target.errno != wasi_common.errnoSuccess) {
      return (errno: target.errno, hostPath: null);
    }
    final path = _requireNodeBuiltin('node:path');
    if (path == null) {
      return (errno: wasi_common.errnoNotsup, hostPath: null);
    }
    final targetHostPath = _nodePathIsAbsoluteWith(path, target.target!)
        ? target.target!
        : _nodeResolvePathWith(
            path,
            _nodePathDirname(linkHostPath) ?? hostRoot,
            [target.target!],
          );
    final targetStat = _nodeLstat(fs, targetHostPath);
    if (targetStat == null) {
      return (errno: wasi_common.errnoNoent, hostPath: null);
    }

    final resolvedTarget = _nodeRealpathSync(fs, targetHostPath);
    final resolvedRoot = _nodeRealpathSync(fs, hostRoot);
    if (resolvedTarget == null || resolvedRoot == null) {
      final currentStat = _nodeLstat(fs, targetHostPath);
      if (currentStat == null) {
        return (errno: wasi_common.errnoNoent, hostPath: null);
      }
      if (_nodeStatMethod(currentStat, 'isSymbolicLink')) {
        return (errno: wasi_common.errnoLoop, hostPath: null);
      }
      return (errno: wasi_common.errnoPerm, hostPath: null);
    }
    if (!_nodePathWithinRoot(resolvedTarget, resolvedRoot)) {
      return (errno: wasi_common.errnoNotcapable, hostPath: null);
    }
    return (errno: wasi_common.errnoSuccess, hostPath: resolvedTarget);
  }

  ({int errno, wasi_vfs.Preview1VirtualPathEntry? entry}) pathEntry(
    String guestPath, {
    required bool followSymlinks,
  }) {
    final fs = _requireNodeBuiltin('node:fs');
    if (fs == null) {
      return (errno: wasi_common.errnoNoent, entry: null);
    }
    final hostPreopenPath = preopenForGuestPath(guestPath);
    if (hostPreopenPath == null) {
      return (errno: wasi_common.errnoNoent, entry: null);
    }
    return _hostPathEntryForHostPath(
      fs: fs,
      hostPath: hostPreopenPath.hostPath,
      hostRoot: hostPreopenPath.hostRoot,
      followSymlinks: followSymlinks,
    );
  }

  ({int errno, wasi_vfs.Preview1VirtualPathEntry? entry})
  _hostPathEntryForHostPath({
    required JSObject fs,
    required String hostPath,
    required String hostRoot,
    required bool followSymlinks,
  }) {
    final stat = _nodeLstat(fs, hostPath);
    if (stat == null) {
      return (errno: wasi_common.errnoNoent, entry: null);
    }

    if (_nodeStatMethod(stat, 'isSymbolicLink')) {
      if (!followSymlinks) {
        return _hostSymlinkPathEntry(fs, hostPath);
      }
      final resolved = _resolveHostSymlinkTarget(
        fs: fs,
        linkHostPath: hostPath,
        hostRoot: hostRoot,
      );
      if (resolved.errno != wasi_common.errnoSuccess) {
        return (errno: resolved.errno, entry: null);
      }
      return _hostPathEntryForHostPath(
        fs: fs,
        hostPath: resolved.hostPath!,
        hostRoot: hostRoot,
        followSymlinks: false,
      );
    }

    if (_nodeStatMethod(stat, 'isFile')) {
      return (
        errno: wasi_common.errnoSuccess,
        entry: wasi_vfs.Preview1VirtualPathEntry(
          kind: wasi_vfs.Preview1VirtualPathEntryKind.file,
          metadata: _metadataFromNodeStat(stat),
          size: _nodeStatInt(stat, 'size') ?? 0,
        ),
      );
    }
    if (_nodeStatMethod(stat, 'isDirectory')) {
      return (
        errno: wasi_common.errnoSuccess,
        entry: wasi_vfs.Preview1VirtualPathEntry(
          kind: wasi_vfs.Preview1VirtualPathEntryKind.directory,
          metadata: _metadataFromNodeStat(stat),
        ),
      );
    }
    if (_nodeStatMethod(stat, 'isFIFO') || _nodeStatMethod(stat, 'isSocket')) {
      return (errno: wasi_common.errnoNotsup, entry: null);
    }
    return (errno: wasi_common.errnoNoent, entry: null);
  }

  ({int errno, wasi_vfs.Preview1VirtualPathEntry? entry}) _hostSymlinkPathEntry(
    JSObject fs,
    String hostPath,
  ) {
    final stat = _nodeLstat(fs, hostPath);
    final target = readSymlink(hostPath);
    if (target.errno != wasi_common.errnoSuccess) {
      return (errno: target.errno, entry: null);
    }
    return (
      errno: wasi_common.errnoSuccess,
      entry: wasi_vfs.Preview1VirtualPathEntry(
        kind: wasi_vfs.Preview1VirtualPathEntryKind.symlink,
        metadata: _metadataFromNodeStat(stat),
        size: target.targetBytes!.length,
      ),
    );
  }

  ({int errno, List<wasi_vfs.Preview1DirectoryEntry>? entries})
  readDirectoryEntries(String hostPath, {required bool followSymlinks}) {
    final fs = _fs;
    final stat = followSymlinks
        ? _nodeStat(fs, hostPath)
        : _nodeLstat(fs, hostPath);
    if (stat == null) {
      return (errno: wasi_common.errnoNoent, entries: null);
    }
    if (!_nodeStatMethod(stat, 'isDirectory')) {
      return (errno: wasi_common.errnoNotdir, entries: null);
    }
    final entries = _hostDirectoryEntries(fs, hostPath);
    if (entries != null) {
      return (errno: wasi_common.errnoSuccess, entries: entries);
    }
    final currentStat = followSymlinks
        ? _nodeStat(fs, hostPath)
        : _nodeLstat(fs, hostPath);
    if (currentStat == null) {
      return (errno: wasi_common.errnoNoent, entries: null);
    }
    if (!_nodeStatMethod(currentStat, 'isDirectory')) {
      return (errno: wasi_common.errnoNotdir, entries: null);
    }
    return (errno: wasi_common.errnoPerm, entries: null);
  }

  wasi_vfs.Preview1VirtualOpenResult _openHostDirectory({
    required int oflags,
    required JSObject fs,
    required String guestPath,
    required String hostPath,
    required JSObject stat,
    required int rightsBase,
    required int rightsInheriting,
    required int descriptorFlags,
  }) {
    final entries = _hostDirectoryEntries(fs, hostPath);
    if (entries == null) {
      return const wasi_vfs.Preview1VirtualOpenResult.missing();
    }
    return vfs.openDirectoryHandle(
      guestPath,
      oflags: oflags,
      entries: entries,
      metadata: _metadataFromNodeStat(stat),
      hostPath: hostPath,
      rightsBase: rightsBase,
      rightsInheriting: rightsInheriting,
      descriptorFlags: descriptorFlags,
    );
  }

  wasi_vfs.Preview1VirtualOpenResult _openHostFile({
    required JSObject fs,
    required String hostPath,
    required int rightsBase,
    required int rightsInheriting,
    required int descriptorFlags,
    required bool create,
    required bool exclusive,
    required bool truncate,
  }) {
    final requiresWriteHandle =
        create ||
        truncate ||
        (rightsBase &
                (wasi_common.rightFdWrite |
                    wasi_common.rightFdAllocate |
                    wasi_common.rightFdFilestatSetSize)) !=
            0;
    final flags = create
        ? exclusive
              ? 'wx+'
              : 'w+'
        : requiresWriteHandle
        ? 'r+'
        : 'r';
    final fd = _nodeOpenSync(fs, hostPath, flags);
    if (fd == null) {
      return const wasi_vfs.Preview1VirtualOpenResult.missing();
    }
    try {
      if (truncate) {
        _nodeTruncateSync(fs, fd, 0);
      }
      final stat = _nodeFstat(fs, fd);
      return vfs.openFileHandle(
        HostOpenFile(
          fs,
          fd,
          metadata: _metadataFromNodeStat(stat),
          rights: wasi_vfs.Preview1DescriptorRights.file(
            base: rightsBase,
            inheriting: rightsInheriting,
          ),
          descriptorFlags: descriptorFlags,
        ),
      );
    } catch (_) {
      _nodeCloseSync(fs, fd);
      return const wasi_vfs.Preview1VirtualOpenResult.missing();
    }
  }
}

const bool traceSyscalls = bool.fromEnvironment('WASI_TRACE');

void trace(String message) => print(message);

int? cpuClockResolution(int clockId) =>
    cpuClockNanos(clockId) == null ? null : 1000;

bool sleepForNanos(int nanos) {
  if (nanos <= 0) {
    return true;
  }
  final atomics = globalContext.getProperty<JSObject?>('Atomics'.toJS);
  final sharedArrayBufferConstructor = globalContext.getProperty<JSFunction?>(
    'SharedArrayBuffer'.toJS,
  );
  final int32ArrayConstructor = globalContext.getProperty<JSFunction?>(
    'Int32Array'.toJS,
  );
  if (atomics == null ||
      sharedArrayBufferConstructor == null ||
      int32ArrayConstructor == null) {
    return false;
  }

  final milliseconds = (nanos / 1000000).ceil();
  try {
    final buffer = sharedArrayBufferConstructor.callAsConstructor<JSObject>(
      4.toJS,
    );
    final array = int32ArrayConstructor.callAsConstructor<JSObject>(buffer);
    atomics.callMethodVarArgs<JSAny?>('wait'.toJS, [
      array,
      0.toJS,
      0.toJS,
      milliseconds.toJS,
    ]);
    return true;
  } catch (_) {
    return false;
  }
}

int asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is BigInt) {
    return value.toInt();
  }
  final jsNumeric = _decodeJsNumeric(value);
  if (jsNumeric != null) {
    return jsNumeric;
  }
  throw ArgumentError.value(
    value,
    'args',
    'WASI args expect i32-like integer values.',
  );
}

int asInt64(Object? value) {
  if (value is BigInt) {
    return value.toInt();
  }
  final jsNumeric = _decodeJsNumeric(value);
  if (jsNumeric != null) {
    return jsNumeric;
  }
  return asInt(value);
}

int? _decodeJsNumeric(Object? value) {
  // ignore: invalid_runtime_check_with_js_interop_types
  if (value is JSAny) {
    if (value.typeofEquals('bigint') ||
        value.typeofEquals('number') ||
        value.typeofEquals('string')) {
      final parsed = _tryParseJsInt(_jsString(value).toDart);
      if (parsed != null) {
        return parsed;
      }
    }
  }
  return _tryParseJsInt(value?.toString());
}

int? _tryParseJsInt(String? raw) {
  if (raw == null) {
    return null;
  }
  final normalized = raw.trim();
  if (normalized.isEmpty) {
    return null;
  }
  final candidate = normalized.endsWith('n')
      ? normalized.substring(0, normalized.length - 1)
      : normalized;
  return int.tryParse(candidate);
}

@JS('String')
external JSString _jsString(JSAny? value);

JSObject _requireWebCrypto() {
  if (_isNodeJs()) {
    final crypto = _requireNodeWebCrypto();
    if (crypto != null) {
      return crypto;
    }
  }

  final crypto = globalContext.getProperty<JSObject?>('crypto'.toJS);
  if (crypto != null) {
    return crypto;
  }

  final nodeCrypto = _requireNodeWebCrypto();
  if (nodeCrypto != null) {
    return nodeCrypto;
  }

  throw UnsupportedError('Web Crypto is unavailable in this runtime.');
}

bool _isNodeJs() {
  final process = globalContext.getProperty<JSAny?>('process'.toJS);
  if (process == null) {
    return false;
  }
  final versions = (process as JSObject).getProperty<JSAny?>('versions'.toJS);
  if (versions == null) {
    return false;
  }
  return (versions as JSObject).getProperty<JSAny?>('node'.toJS) != null;
}

JSObject? _requireNodeWebCrypto() {
  final require = globalContext.getProperty<JSAny?>('require'.toJS);
  if (require == null) {
    return null;
  }
  final cryptoModule = _jsRequire('node:crypto'.toJS);
  if (cryptoModule case final JSObject module) {
    final webcrypto = module.getProperty<JSObject?>('webcrypto'.toJS);
    if (webcrypto != null) {
      return webcrypto;
    }
  }
  return null;
}

JSObject? _requireNodeBuiltin(String name) {
  if (!_isNodeJs()) {
    return null;
  }
  final require = globalContext.getProperty<JSAny?>('require'.toJS);
  if (require == null) {
    return null;
  }
  final module = _jsRequire(name.toJS);
  if (module case final JSObject object) {
    return object;
  }
  return null;
}

BigInt? cpuClockNanos(int clockId) {
  try {
    if (!_isNodeJs()) return null;
    final process = globalContext.getProperty<JSObject?>('process'.toJS);
    if (process == null) return null;
    final name = clockId == wasi_common.clockProcessCpuTimeId
        ? 'cpuUsage'
        : 'threadCpuUsage';
    final callback = process.getProperty<JSAny?>(name.toJS);
    if (callback == null || !callback.typeofEquals('function')) return null;
    final result = process.callMethodVarArgs<JSAny?>(name.toJS, const []);
    if (result == null || !result.isA<JSObject>()) return null;
    final usage = result as JSObject;
    final user = usage.getProperty<JSAny?>('user'.toJS);
    final system = usage.getProperty<JSAny?>('system'.toJS);
    if (user == null ||
        !user.isA<JSNumber>() ||
        system == null ||
        !system.isA<JSNumber>()) {
      return null;
    }
    final userMicros = (user as JSNumber).toDartDouble;
    final systemMicros = (system as JSNumber).toDartDouble;
    if (!userMicros.isFinite ||
        !systemMicros.isFinite ||
        userMicros < 0 ||
        systemMicros < 0 ||
        userMicros != userMicros.truncateToDouble() ||
        systemMicros != systemMicros.truncateToDouble()) {
      return null;
    }
    final micros = userMicros + systemMicros;
    if (micros > 9007199254740991) return null;
    return BigInt.from(micros.toInt()) * BigInt.from(1000);
  } catch (_) {
    return null;
  }
}

int raiseProcessSignal(wasi_iface.WASIProcessSignal signal) {
  final hostSignal = _nodeProcessSignalNameFor(signal);
  if (hostSignal == null) {
    return wasi_common.errnoNosys;
  }
  final process = _requireNodeBuiltin('node:process');
  final pid = process?.getProperty<JSNumber?>('pid'.toJS);
  if (process == null || pid == null) {
    return wasi_common.errnoNosys;
  }
  try {
    final raised = process.callMethodVarArgs<JSAny?>('kill'.toJS, [
      pid,
      hostSignal.toJS,
    ]);
    return _jsString(raised).toDart == 'true'
        ? wasi_common.errnoSuccess
        : wasi_common.errnoInval;
  } catch (_) {
    return wasi_common.errnoNosys;
  }
}

String? _nodeProcessSignalNameFor(wasi_iface.WASIProcessSignal signal) =>
    switch (signal) {
      wasi_iface.WASIProcessSignal.none => null,
      wasi_iface.WASIProcessSignal.hup => 'SIGHUP',
      wasi_iface.WASIProcessSignal.interrupt => 'SIGINT',
      wasi_iface.WASIProcessSignal.quit => 'SIGQUIT',
      wasi_iface.WASIProcessSignal.ill => 'SIGILL',
      wasi_iface.WASIProcessSignal.trap => 'SIGTRAP',
      wasi_iface.WASIProcessSignal.abrt => 'SIGABRT',
      wasi_iface.WASIProcessSignal.bus => 'SIGBUS',
      wasi_iface.WASIProcessSignal.fpe => 'SIGFPE',
      wasi_iface.WASIProcessSignal.kill => 'SIGKILL',
      wasi_iface.WASIProcessSignal.usr1 => 'SIGUSR1',
      wasi_iface.WASIProcessSignal.segv => 'SIGSEGV',
      wasi_iface.WASIProcessSignal.usr2 => 'SIGUSR2',
      wasi_iface.WASIProcessSignal.pipe => 'SIGPIPE',
      wasi_iface.WASIProcessSignal.alrm => 'SIGALRM',
      wasi_iface.WASIProcessSignal.term => 'SIGTERM',
      wasi_iface.WASIProcessSignal.chld => 'SIGCHLD',
      wasi_iface.WASIProcessSignal.cont => 'SIGCONT',
      wasi_iface.WASIProcessSignal.stop => 'SIGSTOP',
      wasi_iface.WASIProcessSignal.tstp => 'SIGTSTP',
      wasi_iface.WASIProcessSignal.ttin => 'SIGTTIN',
      wasi_iface.WASIProcessSignal.ttou => 'SIGTTOU',
      wasi_iface.WASIProcessSignal.urg => 'SIGURG',
      wasi_iface.WASIProcessSignal.xcpu => 'SIGXCPU',
      wasi_iface.WASIProcessSignal.xfsz => 'SIGXFSZ',
      wasi_iface.WASIProcessSignal.vtalrm => 'SIGVTALRM',
      wasi_iface.WASIProcessSignal.prof => 'SIGPROF',
      wasi_iface.WASIProcessSignal.winch => 'SIGWINCH',
      wasi_iface.WASIProcessSignal.poll => 'SIGPOLL',
      wasi_iface.WASIProcessSignal.pwr => null,
      wasi_iface.WASIProcessSignal.sys => 'SIGSYS',
    };

@JS('require')
external JSAny _jsRequire(JSString module);

void setUint64(ByteData data, int offset, int value) {
  if (value >= 0 && value <= _u32Max) {
    data.setUint32(offset, value, Endian.little);
    data.setUint32(offset + 4, 0, Endian.little);
    return;
  }
  setUint64BigInt(data, offset, BigInt.from(value).toUnsigned(64));
}

void setUint64BigInt(ByteData data, int offset, BigInt normalized) {
  data.setUint32(offset, (normalized & _u32Mask).toInt(), Endian.little);
  data.setUint32(
    offset + 4,
    ((normalized >> 32) & _u32Mask).toInt(),
    Endian.little,
  );
}

int getUint64(ByteData data, int offset) {
  final low = data.getUint32(offset, Endian.little);
  final high = data.getUint32(offset + 4, Endian.little);
  if (high == 0) {
    return low;
  }
  return ((BigInt.from(high) << 32) | BigInt.from(low)).toInt();
}

const int _u32Max = 0xffffffff;
final BigInt _u32Mask = BigInt.from(_u32Max);

String _decodeUtf8(List<int> bytes) => utf8.decode(bytes, allowMalformed: true);

void writeStdio(
  wasi_vfs.Preview1StdioDescriptorKind stdioKind,
  List<int> bytes,
) {
  if (_writeNodeStdio(stdioKind, bytes)) {
    return;
  }
  _writeConsoleStdio(stdioKind, bytes);
}

bool _writeNodeStdio(
  wasi_vfs.Preview1StdioDescriptorKind stdioKind,
  List<int> bytes,
) {
  final process = _requireNodeBuiltin('node:process');
  if (process == null) {
    return false;
  }
  final streamName = stdioKind == wasi_vfs.Preview1StdioDescriptorKind.stderr
      ? 'stderr'
      : 'stdout';
  final stream = process.getProperty<JSObject?>(streamName.toJS);
  if (stream == null) {
    return false;
  }

  try {
    final chunk = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    stream.callMethodVarArgs<JSAny?>('write'.toJS, [chunk.toJS]);
    return true;
  } catch (_) {
    try {
      stream.callMethodVarArgs<JSAny?>('write'.toJS, [_decodeUtf8(bytes).toJS]);
      return true;
    } catch (_) {
      return false;
    }
  }
}

void _writeConsoleStdio(
  wasi_vfs.Preview1StdioDescriptorKind stdioKind,
  List<int> bytes,
) {
  final console = globalContext.getProperty<JSObject?>('console'.toJS);
  if (console == null) {
    return;
  }
  final method = stdioKind == wasi_vfs.Preview1StdioDescriptorKind.stderr
      ? 'error'
      : 'log';
  try {
    console.callMethodVarArgs<JSAny?>(method.toJS, [_decodeUtf8(bytes).toJS]);
  } catch (_) {
    // Browsers without a console method should still report fd_write success.
  }
}

Map<String, String> _buildHostPreopens(Map<String, String> preopens) {
  if (!_isNodeJs()) {
    return const <String, String>{};
  }
  final fs = _requireNodeBuiltin('node:fs');
  final path = _requireNodeBuiltin('node:path');
  if (fs == null || path == null) {
    return const <String, String>{};
  }
  final hostPreopens = <String, String>{};
  for (final entry in preopens.entries) {
    final resolved = _nodeResolvePathWith(path, entry.value);
    final stat = _nodeLstat(fs, resolved);
    if (stat != null && _nodeStatMethod(stat, 'isDirectory')) {
      hostPreopens[wasi_vfs.normalizeGuestPath(entry.key)] = resolved;
    }
  }
  return hostPreopens;
}

String _nodeResolvePath(String root, String relative) {
  final path = _requireNodeBuiltin('node:path');
  if (path == null) {
    return relative.isEmpty ? root : '$root/$relative';
  }
  final segments = relative
      .split('/')
      .where((segment) => segment.isNotEmpty && segment != '.');
  return _nodeResolvePathWith(path, root, segments);
}

String _nodeResolvePathWith(
  JSObject path,
  String root, [
  Iterable<String> segments = const <String>[],
]) {
  final args = <JSAny?>[
    root.toJS,
    for (final segment in segments) segment.toJS,
  ];
  final resolved = path.callMethodVarArgs<JSAny?>('resolve'.toJS, args);
  return _jsString(resolved).toDart;
}

String? _nodePathDirname(String hostPath) {
  final path = _requireNodeBuiltin('node:path');
  if (path == null) {
    return null;
  }
  final dirname = path.callMethodVarArgs<JSAny?>('dirname'.toJS, [
    hostPath.toJS,
  ]);
  return _jsString(dirname).toDart;
}

bool _nodePathWithinRoot(String hostPath, String hostRoot) {
  final path = _requireNodeBuiltin('node:path');
  if (path == null) {
    return false;
  }
  final relative = _jsString(
    path.callMethodVarArgs<JSAny?>('relative'.toJS, [
      hostRoot.toJS,
      hostPath.toJS,
    ]),
  ).toDart;
  if (relative.isEmpty) {
    return true;
  }
  if (relative == '..' ||
      relative.startsWith('../') ||
      relative.startsWith(r'..\')) {
    return false;
  }
  final isAbsolute = path.callMethodVarArgs<JSAny?>('isAbsolute'.toJS, [
    relative.toJS,
  ]);
  return _jsString(isAbsolute).toDart != 'true';
}

bool _nodePathIsAbsoluteWith(JSObject path, String hostPath) {
  final isAbsolute = path.callMethodVarArgs<JSAny?>('isAbsolute'.toJS, [
    hostPath.toJS,
  ]);
  return _jsString(isAbsolute).toDart == 'true';
}

String? _nodeRealpathSync(JSObject fs, String hostPath) {
  try {
    final resolved = fs.callMethodVarArgs<JSAny?>('realpathSync'.toJS, [
      hostPath.toJS,
    ]);
    return _jsString(resolved).toDart;
  } catch (_) {
    return null;
  }
}

JSObject? _nodeLstat(JSObject fs, String hostPath) {
  try {
    final stat = fs.callMethodVarArgs<JSAny?>('lstatSync'.toJS, [
      hostPath.toJS,
    ]);
    if (stat case final JSObject object) {
      return object;
    }
    return null;
  } catch (_) {
    return null;
  }
}

JSObject? _nodeStat(JSObject fs, String hostPath) {
  try {
    final stat = fs.callMethodVarArgs<JSAny?>('statSync'.toJS, [hostPath.toJS]);
    if (stat case final JSObject object) {
      return object;
    }
    return null;
  } catch (_) {
    return null;
  }
}

JSObject _nodeFstat(JSObject fs, int fd) {
  final stat = fs.callMethodVarArgs<JSAny?>('fstatSync'.toJS, [fd.toJS]);
  return stat as JSObject;
}

JSObject? _nodeTryFstat(JSObject fs, int fd) {
  try {
    return _nodeFstat(fs, fd);
  } catch (_) {
    return null;
  }
}

bool _nodeStatMethod(JSObject stat, String method) {
  final value = stat.callMethodVarArgs<JSAny?>(method.toJS, const []);
  return _jsString(value).toDart == 'true';
}

wasi_vfs.Preview1PathMutationResult _hostCreatePathFailure(
  JSObject fs,
  String hostPath,
) {
  if (_nodeLstat(fs, hostPath) != null) {
    return wasi_vfs.Preview1PathMutationResult.exists;
  }
  final parent = _nodePathDirname(hostPath);
  final parentStat = parent == null ? null : _nodeLstat(fs, parent);
  if (parentStat == null) {
    return wasi_vfs.Preview1PathMutationResult.noEntry;
  }
  if (!_nodeStatMethod(parentStat, 'isDirectory')) {
    return wasi_vfs.Preview1PathMutationResult.notDirectory;
  }
  return wasi_vfs.Preview1PathMutationResult.permissionDenied;
}

wasi_vfs.Preview1PathMutationResult _hostPathMutationError(
  JSObject fs,
  String hostPath,
) {
  if (_nodeLstat(fs, hostPath) == null) {
    return wasi_vfs.Preview1PathMutationResult.noEntry;
  }
  return wasi_vfs.Preview1PathMutationResult.permissionDenied;
}

wasi_vfs.Preview1PathMutationResult _hostLinkFailure({
  required JSObject fs,
  required String oldHostPath,
  required String newHostPath,
}) {
  if (_nodeLstat(fs, newHostPath) != null) {
    return wasi_vfs.Preview1PathMutationResult.exists;
  }
  final newParent = _nodePathDirname(newHostPath);
  final newParentStat = newParent == null ? null : _nodeLstat(fs, newParent);
  if (newParentStat == null) {
    return wasi_vfs.Preview1PathMutationResult.noEntry;
  }
  if (!_nodeStatMethod(newParentStat, 'isDirectory')) {
    return wasi_vfs.Preview1PathMutationResult.notDirectory;
  }
  final oldStat = _nodeLstat(fs, oldHostPath);
  if (oldStat == null) {
    return wasi_vfs.Preview1PathMutationResult.noEntry;
  }
  if (_nodeStatMethod(oldStat, 'isDirectory')) {
    return wasi_vfs.Preview1PathMutationResult.permissionDenied;
  }
  return wasi_vfs.Preview1PathMutationResult.permissionDenied;
}

List<wasi_vfs.Preview1DirectoryEntry>? _hostDirectoryEntries(
  JSObject fs,
  String hostPath,
) {
  final names = _nodeReadDirectoryNames(fs, hostPath);
  if (names == null) {
    return null;
  }
  final currentStat = _nodeLstat(fs, hostPath);
  final parentPath = _nodePathDirname(hostPath);
  final parentStat = parentPath == null ? null : _nodeLstat(fs, parentPath);
  final entries = <wasi_vfs.Preview1DirectoryEntry>[
    wasi_vfs.Preview1DirectoryEntry(
      name: '.',
      fileType: wasi_common.filetypeDirectory,
      inode: _metadataFromNodeStat(currentStat).inode,
    ),
    wasi_vfs.Preview1DirectoryEntry(
      name: '..',
      fileType: wasi_common.filetypeDirectory,
      inode: _metadataFromNodeStat(parentStat ?? currentStat).inode,
    ),
  ];
  for (final name in names) {
    if (name.isEmpty) {
      continue;
    }
    final childPath = _nodeResolvePath(hostPath, name);
    final stat = _nodeLstat(fs, childPath);
    if (stat == null) {
      continue;
    }
    final fileType = _nodeDirectoryEntryFileType(stat);
    if (fileType == null) {
      continue;
    }
    entries.add(
      wasi_vfs.Preview1DirectoryEntry(
        name: name,
        fileType: fileType,
        inode: _metadataFromNodeStat(stat).inode,
      ),
    );
  }
  entries.sort((a, b) => a.name.compareTo(b.name));
  return entries;
}

List<String>? _nodeReadDirectoryNames(JSObject fs, String hostPath) {
  try {
    final names = fs.callMethodVarArgs<JSArray<JSString>>('readdirSync'.toJS, [
      hostPath.toJS,
    ]);
    return names.toDart.map((name) => name.toDart).toList(growable: false);
  } catch (_) {
    return null;
  }
}

int? _nodeDirectoryEntryFileType(JSObject stat) {
  if (_nodeStatMethod(stat, 'isFile')) {
    return wasi_common.filetypeRegularFile;
  }
  if (_nodeStatMethod(stat, 'isDirectory')) {
    return wasi_common.filetypeDirectory;
  }
  if (_nodeStatMethod(stat, 'isSymbolicLink')) {
    return wasi_common.filetypeSymbolicLink;
  }
  return null;
}

int? _nodeOpenSync(JSObject fs, String hostPath, String flags) {
  try {
    final fd = fs.callMethodVarArgs<JSNumber>('openSync'.toJS, [
      hostPath.toJS,
      flags.toJS,
    ]);
    return fd.toDartDouble.toInt();
  } catch (_) {
    return null;
  }
}

wasi_vfs.Preview1OpenFileIoResult _nodeReadSync(
  JSObject fs,
  int fd,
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
    final read = fs.callMethodVarArgs<JSNumber>('readSync'.toJS, [
      fd.toJS,
      target.toJS,
      start.toJS,
      (end - start).toJS,
      fileOffset.toJS,
    ]);
    return (errno: wasi_common.errnoSuccess, count: read.toDartDouble.toInt());
  } catch (_) {
    return (errno: wasi_common.errnoIo, count: 0);
  }
}

wasi_vfs.Preview1OpenFileIoResult _nodeWriteSync(
  JSObject fs,
  int fd,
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
    final written = fs.callMethodVarArgs<JSNumber>('writeSync'.toJS, [
      fd.toJS,
      source.toJS,
      start.toJS,
      (end - start).toJS,
      fileOffset.toJS,
    ]);
    return (
      errno: wasi_common.errnoSuccess,
      count: written.toDartDouble.toInt(),
    );
  } catch (_) {
    return (errno: wasi_common.errnoIo, count: 0);
  }
}

int _nodeTruncateSync(JSObject fs, int fd, int length) {
  try {
    fs.callMethodVarArgs<JSAny?>('ftruncateSync'.toJS, [fd.toJS, length.toJS]);
    return wasi_common.errnoSuccess;
  } catch (_) {
    return wasi_common.errnoIo;
  }
}

int _nodeFdatasyncSync(JSObject fs, int fd) {
  try {
    fs.callMethodVarArgs<JSAny?>('fdatasyncSync'.toJS, [fd.toJS]);
    return wasi_common.errnoSuccess;
  } catch (_) {
    return wasi_common.errnoIo;
  }
}

int _nodeFsyncSync(JSObject fs, int fd) {
  try {
    fs.callMethodVarArgs<JSAny?>('fsyncSync'.toJS, [fd.toJS]);
    return wasi_common.errnoSuccess;
  } catch (_) {
    return wasi_common.errnoIo;
  }
}

void _nodeCloseSync(JSObject fs, int fd) {
  try {
    fs.callMethodVarArgs<JSAny?>('closeSync'.toJS, [fd.toJS]);
  } catch (_) {
    // WASI close is idempotent at this boundary.
  }
}

wasi_vfs.Preview1VirtualNodeMetadata _metadataFromNodeStat(JSObject? stat) {
  final inode = stat == null ? null : _nodeStatInt(stat, 'ino');
  final metadata = wasi_vfs.Preview1VirtualNodeMetadata(
    inode: inode == null || inode <= 0 ? null : inode,
  );
  if (stat == null) {
    return metadata;
  }
  _copyNodeStatFieldsToMetadata(metadata, stat);
  return metadata;
}

void _copyNodeStatFieldsToMetadata(
  wasi_vfs.Preview1VirtualNodeMetadata metadata,
  JSObject stat,
) {
  final linkCount = _nodeStatInt(stat, 'nlink');
  if (linkCount != null && linkCount > 0) {
    metadata.linkCount = linkCount;
  }
  final accessedMs = _nodeStatDouble(stat, 'atimeMs');
  if (accessedMs != null && accessedMs > 0) {
    metadata.accessTimeNanos = (accessedMs * 1000000).toInt();
  }
  final modifiedMs = _nodeStatDouble(stat, 'mtimeMs');
  if (modifiedMs != null && modifiedMs > 0) {
    metadata.modificationTimeNanos = (modifiedMs * 1000000).toInt();
  }
}

int? _nodeStatInt(JSObject stat, String property) =>
    stat.getProperty<JSNumber?>(property.toJS)?.toDartDouble.toInt();

double? _nodeStatDouble(JSObject stat, String property) =>
    stat.getProperty<JSNumber?>(property.toJS)?.toDartDouble;

final class HostOpenFile implements wasi_vfs.Preview1OpenFile {
  HostOpenFile(
    this._fs,
    this._fd, {
    required this.metadata,
    required this.rights,
    required this.descriptorFlags,
  });

  final JSObject _fs;
  final int _fd;

  @override
  final wasi_vfs.Preview1VirtualNodeMetadata metadata;

  void refreshMetadata() {
    final stat = _nodeTryFstat(_fs, _fd);
    if (stat != null) {
      _copyNodeStatFieldsToMetadata(metadata, stat);
    }
  }

  @override
  final wasi_vfs.Preview1DescriptorRights rights;

  @override
  int descriptorFlags;

  @override
  int offset = 0;

  @override
  int get length => _nodeStatInt(_nodeFstat(_fs, _fd), 'size') ?? 0;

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
  ) => _nodeReadSync(_fs, _fd, target, start, length, fileOffset);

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
  ) => _nodeWriteSync(_fs, _fd, source, start, length, fileOffset);

  @override
  int setLength(int length) {
    if (length < 0) {
      return wasi_common.errnoInval;
    }
    return _nodeTruncateSync(_fs, _fd, length);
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
  int dataSync() => _nodeFdatasyncSync(_fs, _fd);

  @override
  int sync() => _nodeFsyncSync(_fs, _fd);

  @override
  void close() {
    _nodeCloseSync(_fs, _fd);
  }
}

void writeCpuNanos(ByteData data, int offset, BigInt nanos) =>
    setUint64BigInt(data, offset, nanos);
