import 'dart:ffi' as ffi;
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'posix_file.dart';
import 'stat.dart';
import 'windows_file.dart';

/// A file opened once. Guest offsets are managed separately from host cursors.
sealed class NativeOpenFile {
  NativeOpenFile._();

  /// Opens an already resolved path using the rights required by the guest.
  static NativeOpenFile open(
    String path, {
    required bool writable,
    bool create = false,
    bool exclusive = false,
  }) {
    if (supportsPosixDescriptorIo) {
      final name = path.toNativeUtf8();
      try {
        final fd = openPosixFile(
          name,
          writable ? 2 : 0,
          create: create,
          exclusive: exclusive,
        );
        if (fd < 0) {
          throw io.FileSystemException(
            'open',
            path,
            io.OSError('open', posixErrno),
          );
        }
        return _PosixFile(fd);
      } finally {
        malloc.free(name);
      }
    }
    final file = io.File(path);
    if (create && exclusive) file.createSync(exclusive: true);
    final opened = file.openSync(
      mode: writable ? io.FileMode.append : io.FileMode.read,
    );
    return _DartFile(opened, path, nativeLstat(path)?.objectIdentity);
  }

  /// Reads the latest metadata of the open object.
  NativeStat? get stat;

  /// Size in bytes.
  int get length;

  /// Reads into [target] at the given file offset.
  int read(Uint8List target, int start, int end, int offset);

  /// Writes from [source] at the given file offset.
  int write(Uint8List source, int start, int end, int offset);

  /// Changes the length of the open file.
  void truncate(int size);

  /// Updates the timestamps of the open file, preserving omitted fields.
  bool setTimes(BigInt? access, BigInt? modification);

  /// Flushes changes before returning.
  void flush();

  /// Releases the file descriptor.
  void close();
}

final class _PosixFile extends NativeOpenFile {
  _PosixFile(this._fd) : super._() {
    _finalizer.attach(this, _fd, detach: this);
  }
  static final _finalizer = Finalizer<int>(closePosixFile);
  final int _fd;

  @override
  NativeStat? get stat => nativeFstat(_fd);

  @override
  int get length =>
      stat?.size?.toInt() ?? (throw const io.FileSystemException('fstat'));

  @override
  int read(Uint8List target, int start, int end, int offset) {
    final bytes = malloc<ffi.Uint8>(end - start);
    try {
      final count = preadPosixFile(_fd, bytes.cast(), end - start, offset);
      if (count < 0) throw const io.FileSystemException('pread');
      target.setRange(start, start + count, bytes.asTypedList(count));
      return count;
    } finally {
      malloc.free(bytes);
    }
  }

  @override
  int write(Uint8List source, int start, int end, int offset) {
    final length = end - start;
    final bytes = malloc<ffi.Uint8>(length);
    try {
      bytes.asTypedList(length).setRange(0, length, source, start);
      final count = pwritePosixFile(_fd, bytes.cast(), length, offset);
      if (count < 0) throw const io.FileSystemException('pwrite');
      return count;
    } finally {
      malloc.free(bytes);
    }
  }

  @override
  void truncate(int size) {
    if (truncatePosixFile(_fd, size) != 0) {
      throw const io.FileSystemException('ftruncate');
    }
  }

  @override
  bool setTimes(BigInt? access, BigInt? modification) =>
      setPosixFileTimes(_fd, access, modification) == 0;

  @override
  void flush() {
    if (syncPosixFile(_fd) != 0) throw const io.FileSystemException('fsync');
  }

  @override
  void close() {
    _finalizer.detach(this);
    closePosixFile(_fd);
  }
}

final class _DartFile extends NativeOpenFile {
  _DartFile(this._file, this._path, this._identity) : super._();

  final io.RandomAccessFile _file;
  final String _path;
  final String? _identity;

  @override
  NativeStat? get stat {
    final current = nativeLstat(_path);
    return current?.objectIdentity == _identity ? current : null;
  }

  @override
  int get length => _file.lengthSync();

  @override
  int read(Uint8List target, int start, int end, int offset) {
    _file.setPositionSync(offset);
    return _file.readIntoSync(target, start, end);
  }

  @override
  int write(Uint8List source, int start, int end, int offset) {
    _file.setPositionSync(offset);
    _file.writeFromSync(source, start, end);
    return end - start;
  }

  @override
  void truncate(int size) => _file.truncateSync(size);

  @override
  bool setTimes(BigInt? access, BigInt? modification) =>
      io.Platform.isWindows &&
      _identity != null &&
      windowsSetTimes(_path, access, modification, expectedIdentity: _identity);

  @override
  void flush() => _file.flushSync();

  @override
  void close() => _file.closeSync();
}
