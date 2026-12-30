import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import '../files.dart';
import '../filesystem.dart';
import 'node.dart';

final _fs = nodeBuiltin('node:fs');
final _path = nodeBuiltin('node:path');

/// Resolves configured symlinks and lookup paths on Node.
String canonicalPath(String path) {
  if (_fs == null) throw const FileFailure(WASIFilesystemError.unsupported);
  return systemCall(
    () => _fs!.callMethod<JSString>('realpathSync'.toJS, path.toJS).toDart,
  );
}

/// Returns the parent even if the child does not exist.
String parentPath(String path) =>
    _path!.callMethod<JSString>('dirname'.toJS, path.toJS).toDart;

/// Joins normalized guest segments without allowing drive changes.
String? childPath(String directory, String name) {
  if (name.contains(':') &&
      _path!.getProperty<JSString>('sep'.toJS).toDart != '/') {
    return null;
  }
  final path = _path!
      .callMethod<JSString>('resolve'.toJS, directory.toJS, name.toJS)
      .toDart;
  return isWithinRoot(path, directory) ? path : null;
}

/// Both arguments must already be absolute and resolved.
bool isWithinRoot(String path, String root) {
  final relative = _path!.callMethod<JSString>(
    'relative'.toJS,
    root.toJS,
    path.toJS,
  );
  final name = relative.toDart;
  return name != '..' &&
      !name.startsWith('../') &&
      !name.startsWith(r'..\') &&
      !_path!.callMethod<JSBoolean>('isAbsolute'.toJS, relative).toDart;
}

final _lookup = JSObject()..['throwIfNoEntry'] = false.toJS;
JSObject? _lstat(String path) => systemCall(
  () => _fs!.callMethod<JSObject?>('lstatSync'.toJS, path.toJS, _lookup),
);

/// Reads the identity of a grant without following a replacement symlink.
HostStat? stat(String path) {
  final value = _lstat(path);
  return value == null ? null : _stat(value);
}

HostStat _stat(JSObject value) {
  double number(String field) =>
      value.getProperty<JSNumber>(field.toJS).toDartDouble;
  return HostStat(
    device: BigInt.from(number('dev')),
    inode: BigInt.from(number('ino')),
    size: BigInt.from(number('size')),
    linkCount: BigInt.from(number('nlink')),
    accessTimeNanos: BigInt.from(number('atimeMs') * 1000000),
    modificationTimeNanos: BigInt.from(number('mtimeMs') * 1000000),
    statusChangeTimeNanos: BigInt.from(number('ctimeMs') * 1000000),
  );
}

/// Looks up the final path entry without following links.
WASIFilesystemDescriptorKind? kind(String path) {
  final s = _lstat(path);
  if (s == null) return null;
  if (s.callMethod<JSBoolean>('isFile'.toJS).toDart) {
    return WASIFilesystemDescriptorKind.regularFile;
  }
  if (s.callMethod<JSBoolean>('isDirectory'.toJS).toDart) {
    return WASIFilesystemDescriptorKind.directory;
  }
  if (s.callMethod<JSBoolean>('isSymbolicLink'.toJS).toDart) {
    return WASIFilesystemDescriptorKind.symbolicLink;
  }
  return WASIFilesystemDescriptorKind.other;
}

/// Reads an entire directory's immediate child names.
Iterable<String> children(String path) => _fs!
    .callMethod<JSArray<JSString>>('readdirSync'.toJS, path.toJS)
    .toDart
    .map((n) => n.toDart);

/// Creates one directory without creating missing parents.
void createDirectory(String path) =>
    _fs!.callMethod<JSAny?>('mkdirSync'.toJS, path.toJS);

/// Removes an empty directory.
void removeDirectory(String path) =>
    _fs!.callMethod<JSAny?>('rmdirSync'.toJS, path.toJS);

/// Deletes a file or link without following the target.
void unlink(String path, {required bool symlink}) =>
    _fs!.callMethod<JSAny?>('unlinkSync'.toJS, path.toJS);

/// Renames a file, directory or symlink.
void rename(String from, String to, WASIFilesystemDescriptorKind kind) =>
    _fs!.callMethod<JSAny?>('renameSync'.toJS, from.toJS, to.toJS);

/// Creates a link to the original object, including a symlink itself.
void hardLink(String from, String to, {required bool symlink}) {
  // libuv uses link(2), which can follow a source symlink on macOS.
  // Enable no-follow links only on the verified Node platform.
  if (symlink &&
      nodeProcess!.getProperty<JSString>('platform'.toJS).toDart != 'linux') {
    throw const FileFailure(WASIFilesystemError.unsupported);
  }
  _fs!.callMethod<JSAny?>('linkSync'.toJS, from.toJS, to.toJS);
}

/// Creates a symbolic link.
void symlink(String target, String path) =>
    _fs!.callMethod<JSAny?>('symlinkSync'.toJS, target.toJS, path.toJS);

/// Returns the link text.
String readLink(String path) =>
    _fs!.callMethod<JSString>('readlinkSync'.toJS, path.toJS).toDart;

/// Updates path timestamps without following a substituted link.
void setTimes(String path, BigInt? access, BigInt? modification) {
  final info = stat(path);
  if (info == null) throw const FileFailure(WASIFilesystemError.noEntry);
  _times('lutimesSync', path.toJS, info, access, modification);
}

void _times(
  String method,
  JSAny file,
  HostStat info,
  BigInt? access,
  BigInt? modification,
) {
  JSNumber seconds(BigInt n) => (n.toDouble() / 1000000000).toJS;
  _fs!.callMethod<JSAny?>(
    method.toJS,
    file,
    seconds(access ?? info.accessTimeNanos),
    seconds(modification ?? info.modificationTimeNanos),
  );
}

/// Opens a resolved file with independent read, create and exclusivity flags.
HostFile open(
  String path, {
  required bool writable,
  required bool create,
  required bool exclusive,
}) {
  final constants = _fs!.getProperty<JSObject>('constants'.toJS);
  int flag(String name) =>
      constants.getProperty<JSNumber?>(name.toJS)?.toDartDouble.toInt() ?? 0;
  var flags = flag(writable ? 'O_RDWR' : 'O_RDONLY') | flag('O_NOFOLLOW');
  if (create) flags |= flag('O_CREAT');
  if (exclusive) flags |= flag('O_EXCL');
  final fd = _fs!.callMethod<JSNumber>('openSync'.toJS, path.toJS, flags.toJS);
  return _NodeFile(fd.toDartDouble.toInt());
}

final class _NodeFile implements HostFile {
  _NodeFile(this._fd);
  final int _fd;

  @override
  HostStat get stat =>
      _stat(_fs!.callMethod<JSObject>('fstatSync'.toJS, _fd.toJS));

  @override
  int get length => stat.size!.toInt();

  @override
  int read(Uint8List target, int start, int end, int offset) =>
      nodeRead(_fs!, _fd, Uint8List.sublistView(target, start, end), offset);

  @override
  int write(Uint8List source, int start, int end, int offset) =>
      nodeWrite(_fs!, _fd, Uint8List.sublistView(source, start, end), offset);

  @override
  void truncate(int size) =>
      _fs!.callMethod<JSAny?>('ftruncateSync'.toJS, _fd.toJS, size.toJS);

  @override
  bool setTimes(BigInt? access, BigInt? modification) {
    _times('futimesSync', _fd.toJS, stat, access, modification);
    return true;
  }

  @override
  void flush({bool dataOnly = false}) => _fs!.callMethod<JSAny?>(
    (dataOnly ? 'fdatasyncSync' : 'fsyncSync').toJS,
    _fd.toJS,
  );

  @override
  void close() => _fs!.callMethod<JSAny?>('closeSync'.toJS, _fd.toJS);
}

/// Maps filesystem failures thrown by Node at the JS interop boundary.
T systemCall<T>(T Function() action) {
  try {
    return action();
  } on Error {
    rethrow;
  } on Exception {
    rethrow;
  } catch (error) {
    final code = (error as JSObject)
        .getProperty<JSString?>('code'.toJS)
        ?.toDart;
    if (code == null) rethrow;
    throw FileFailure(switch (code) {
      'ENOENT' => WASIFilesystemError.noEntry,
      'ENOTDIR' => WASIFilesystemError.notDirectory,
      'EEXIST' => WASIFilesystemError.exist,
      'ELOOP' => WASIFilesystemError.loop,
      'ENOTEMPTY' => WASIFilesystemError.notEmpty,
      'EISDIR' => WASIFilesystemError.isDirectory,
      'EINVAL' => WASIFilesystemError.invalid,
      'EPERM' || 'EACCES' => WASIFilesystemError.notPermitted,
      _ => WASIFilesystemError.io,
    });
  }
}

/// Length fallback for systems without native inode metadata.
int fileLength(String path) => stat(path)!.size!.toInt();
