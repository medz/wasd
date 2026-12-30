part of '../filesystem.dart';

/// Checks whether a guest path may be resolved relative to a descriptor.
bool isRelativeWasiPath(String path) =>
    !path.startsWith('/') && !path.contains('\u0000');

/// Resolve paths relative to the directory granted to the guest.
extension DescriptorPaths on FilesystemDescriptor {
  /// Resolves an existing object without traversing above the granted directory.
  ({FilesystemDescriptor? descriptor, WASIFilesystemError? error}) resolve(
    String path, {
    bool followFinalSymlink = false,
  }) {
    if (directory == null) {
      return (descriptor: null, error: WASIFilesystemError.notDirectory);
    }
    if (!isRelativeWasiPath(path)) {
      return (descriptor: null, error: WASIFilesystemError.notPermitted);
    }
    if (path.isEmpty) {
      return (descriptor: null, error: WASIFilesystemError.noEntry);
    }
    if (path == '.') {
      return (descriptor: this, error: null);
    }
    final segments = path
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    return _resolveSegments(segments, followFinalSymlink: followFinalSymlink);
  }

  ({FilesystemDescriptor? descriptor, WASIFilesystemError? error})
  _resolveSegments(List<String> pending, {required bool followFinalSymlink}) {
    var depth = 0;
    var index = 0;
    var current = this;
    final directories = <FilesystemDescriptor>[this];
    while (index < pending.length) {
      final segment = pending[index++];
      if (segment.isEmpty || segment == '.') {
        continue;
      }
      if (segment == '..') {
        if (directories.length == 1) {
          return (descriptor: null, error: WASIFilesystemError.notPermitted);
        }
        directories.removeLast();
        current = directories.last;
        continue;
      }
      final directory = current.directory;
      if (directory == null) {
        return (descriptor: null, error: WASIFilesystemError.notDirectory);
      }
      final entry = directory._entryNamed(segment);
      if (entry == null) {
        return (descriptor: null, error: WASIFilesystemError.noEntry);
      }
      final next = current._child(entry);
      final isFinal = index == pending.length;
      if (entry.kind == WASIFilesystemDescriptorKind.symbolicLink &&
          (!isFinal || followFinalSymlink)) {
        final target = entry._linkTarget;
        if (target == null || !isRelativeWasiPath(target)) {
          return (descriptor: null, error: WASIFilesystemError.notPermitted);
        }
        depth++;
        if (depth > 40) {
          return (descriptor: null, error: WASIFilesystemError.loop);
        }
        final targetSegments = target
            .split('/')
            .where((part) => part.isNotEmpty)
            .toList();
        if (targetSegments.isEmpty) {
          return (descriptor: null, error: WASIFilesystemError.noEntry);
        }
        pending = <String>[...targetSegments, ...pending.skip(index)];
        index = 0;
        current = directories.last;
        continue;
      }
      if (!isFinal) {
        if (next.directory == null) {
          return (descriptor: null, error: WASIFilesystemError.notDirectory);
        }
        directories.add(next);
        current = next;
        continue;
      }
      return (descriptor: next, error: null);
    }
    return (descriptor: current, error: null);
  }

  /// Resolves the parent and name of a link source, optionally following it.
  ({FilesystemDescriptor? parent, String name, WASIFilesystemError? error})
  resolveExistingTarget(String path, {required bool followFinalSymlink}) {
    final resolved = resolve(path, followFinalSymlink: followFinalSymlink);
    final error = resolved.error;
    if (error != null) {
      return (parent: null, name: '', error: error);
    }
    final targetPath = resolved.descriptor!.guestPath;
    final prefix = guestPath == '/' ? '/' : '$guestPath/';
    if (targetPath == guestPath || !targetPath.startsWith(prefix)) {
      return (parent: null, name: '', error: WASIFilesystemError.notPermitted);
    }
    return resolveParent(targetPath.substring(prefix.length));
  }

  /// Resolves the directory containing a possibly absent final name.
  ({FilesystemDescriptor? parent, String name, WASIFilesystemError? error})
  resolveParent(String path) {
    if (directory == null) {
      return (parent: null, name: '', error: WASIFilesystemError.notDirectory);
    }
    if (!isRelativeWasiPath(path)) {
      return (parent: null, name: '', error: WASIFilesystemError.notPermitted);
    }
    if (path.isEmpty) {
      return (parent: null, name: '', error: WASIFilesystemError.noEntry);
    }
    final segments = path
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.last == '..') {
      return (parent: null, name: '', error: WASIFilesystemError.notPermitted);
    }
    if (!_isSimplePathSegment(segments.last)) {
      return (parent: null, name: '', error: WASIFilesystemError.invalid);
    }
    if (segments.length == 1) {
      return (parent: this, name: segments.single, error: null);
    }
    final name = segments.removeLast();
    final resolvedParent = _resolveSegments(segments, followFinalSymlink: true);
    final error = resolvedParent.error;
    if (error != null) {
      return (parent: null, name: '', error: error);
    }
    final parent = resolvedParent.descriptor!;
    if (parent.directory == null) {
      return (parent: null, name: '', error: WASIFilesystemError.notDirectory);
    }
    return (parent: parent, name: name, error: null);
  }
}

String _normalizePreopenPath(String path) {
  final parts = path.split('/').where((part) => part.isNotEmpty);
  return '/${parts.join('/')}';
}

bool _isSimplePathSegment(String name) {
  return name.isNotEmpty &&
      name != '.' &&
      name != '..' &&
      !name.contains('/') &&
      !name.contains('\\') &&
      !name.contains('\u0000');
}
