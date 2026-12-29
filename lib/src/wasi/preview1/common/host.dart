import 'constants.dart' as wasi_common;
import 'vfs.dart' as wasi_vfs;

typedef HostPath = ({String hostRoot, String hostPath});
typedef HostResolution = ({int errno, HostPath? path});

/// Filesystem state shared by all Preview1 adapters.
abstract base class Preview1Host {
  Preview1Host(this.vfs, this.preopens) {
    for (final path in preopens.values.nonNulls) {
      _roots[path] = identity(path);
    }
  }

  final _roots = <String, (int, int)?>{};
  (int, int)? identity(String path);

  final wasi_vfs.Preview1VirtualFileSystem vfs;
  final Map<String, String?> preopens;

  String? canonicalPath(String path);
  bool isWithinRoot(String path, String root);
  String? childPath(String directory, String name);

  HostResolution resolveGuestPath(
    String guestPath, {
    required String base,
    required int fd,
  }) {
    final opened = vfs.openDirectoryHostPathForFd(fd);
    const virtual = (errno: wasi_common.errnoSuccess, path: null);
    const denied = (errno: wasi_common.errnoNotcapable, path: null);
    if (preopens.isEmpty) return virtual;
    final normalized = wasi_vfs.normalizeGuestPath(guestPath);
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
        expected != null && identity(hostRoot) != expected) {
      return (errno: wasi_common.errnoNoent, path: null);
    }

    // The leaf may itself be the object of a no-follow operation. Resolve
    // its parent, then use that checked directory for the actual host call.
    final isRoot = normalized == matchedGuestRoot;
    final slash = normalized.lastIndexOf('/');
    final parent = isRoot || slash <= matchedGuestRoot.length
        ? hostRoot
        : childPath(
            hostRoot,
            normalized.substring(
              matchedGuestRoot == '/' ? 1 : matchedGuestRoot.length + 1,
              slash,
            ),
          );
    if (parent == null) return denied;
    final directory = canonicalPath(parent);
    if (directory == null) {
      // A virtual directory may overlay a directory absent on the host.
      if (opened == null &&
          !isRoot &&
          vfs.pathEntry(wasi_vfs.dirnameOfGuestPath(normalized)) != null) {
        return virtual;
      }
      return (errno: wasi_common.errnoNoent, path: null);
    }
    if (!isWithinRoot(directory, hostRoot)) return denied;
    final path = isRoot
        ? directory
        : childPath(directory, normalized.substring(slash + 1));
    if (path == null) return denied;
    return (
      errno: wasi_common.errnoSuccess,
      path: (hostRoot: hostRoot, hostPath: path),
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
