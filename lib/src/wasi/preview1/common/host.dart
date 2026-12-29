import 'constants.dart' as wasi_common;
import 'vfs.dart' as wasi_vfs;

/// Filesystem state shared by all Preview1 adapters.
abstract base class Preview1Host {
  Preview1Host(this.vfs, this.preopens);

  final wasi_vfs.Preview1VirtualFileSystem vfs;
  final Map<String, String?> preopens;

  String? resolvePath(String root, String relative);
  String? pathForGuestPath(String guestPath) =>
      preopenForGuestPath(guestPath)?.hostPath;

  ({String guestRoot, String hostRoot, String hostPath})? preopenForGuestPath(
    String guestPath,
  ) {
    final normalized = wasi_vfs.normalizeGuestPath(guestPath);
    String? matchedGuestRoot;
    for (final guestRoot in preopens.keys) {
      final matches = guestRoot == '/'
          ? normalized.startsWith('/')
          : normalized == guestRoot || normalized.startsWith('$guestRoot/');
      if (matches) {
        if (matchedGuestRoot == null ||
            guestRoot.length > matchedGuestRoot.length) {
          matchedGuestRoot = guestRoot;
        }
      }
    }
    if (matchedGuestRoot == null) {
      return null;
    }

    final hostRoot = preopens[matchedGuestRoot];
    if (hostRoot == null) return null;
    final relative = matchedGuestRoot == '/'
        ? normalized.substring(1)
        : normalized == matchedGuestRoot
        ? ''
        : normalized.substring(matchedGuestRoot.length + 1);
    final hostPath = resolvePath(hostRoot, relative);
    if (hostPath == null) return null;
    return (
      guestRoot: matchedGuestRoot,
      hostRoot: hostRoot,
      hostPath: hostPath,
    );
  }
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
  late final now = wasi_vfs.currentTimestampNanos();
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

wasi_vfs.Preview1PathMutationResult pathMutationResultFromErrno(
  int errno,
) => switch (errno) {
  wasi_common.errnoSuccess => wasi_vfs.Preview1PathMutationResult.success,
  wasi_common.errnoNoent => wasi_vfs.Preview1PathMutationResult.noEntry,
  wasi_common.errnoNotcapable => wasi_vfs.Preview1PathMutationResult.notCapable,
  wasi_common.errnoLoop => wasi_vfs.Preview1PathMutationResult.symlinkLoop,
  wasi_common.errnoNotdir => wasi_vfs.Preview1PathMutationResult.notDirectory,
  wasi_common.errnoIsdir => wasi_vfs.Preview1PathMutationResult.isDirectory,
  _ => wasi_vfs.Preview1PathMutationResult.permissionDenied,
};

bool isChildGuestPath(String path, String parent) {
  final normalizedPath = wasi_vfs.normalizeGuestPath(path);
  final normalizedParent = wasi_vfs.normalizeGuestPath(parent);
  if (normalizedParent == '/') {
    return normalizedPath != '/';
  }
  return normalizedPath.startsWith('$normalizedParent/');
}
