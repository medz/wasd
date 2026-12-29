import 'dart:io' as io;

import '../component/directory.dart';
import 'stat.dart';

/// Resolve configured symlinks once, before accepting guest paths.
String preopenPath(String path) {
  final directory = io.Directory(path).absolute;
  return directory.existsSync()
      ? directory.resolveSymbolicLinksSync()
      : directory.path;
}

/// Checks directory replacement between guest calls. This does not protect a
/// path-based system call against a concurrent change during that call.
base class NativeDirectory implements DirectoryIdentity {
  /// Captures the device and inode before exposing a directory to a guest.
  NativeDirectory(this.path) : _identity = nativeLstat(path)?.objectIdentity;

  /// The path may change on a successful guest rename.
  String path;
  final String? _identity;

  @override
  bool get isCurrent {
    if (_identity == null) {
      return !supportsPosixDescriptorIo &&
          !io.Platform.isWindows &&
          io.FileSystemEntity.typeSync(path, followLinks: false) ==
              io.FileSystemEntityType.directory;
    }
    return nativeLstat(path)?.objectIdentity == _identity;
  }
}
