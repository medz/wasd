import 'dart:ffi' as ffi;
import 'dart:io' as io;

import 'package:ffi/ffi.dart';

import 'stat.dart';

final _darwin = io.Platform.isMacOS || io.Platform.isIOS;
final _arm64 =
    ffi.Abi.current() == ffi.Abi.linuxArm64 ||
    ffi.Abi.current() == ffi.Abi.androidArm64;
final _noFollow = _darwin
    ? 0x100
    : _arm64
    ? 1 << 15
    : 1 << 17;
final _closeOnExec = _darwin ? 0x01000000 : 1 << 19;
final _create = _darwin ? 0x200 : 1 << 6;
final _exclusive = _darwin ? 0x800 : 1 << 7;
const _interrupted = 4;

// open(2) is variadic. On Apple Silicon a fixed third argument is passed in
// the wrong location for the creation mode.
final _open = posixLibC
    .lookupFunction<
      ffi.Int32 Function(
        ffi.Pointer<Utf8>,
        ffi.Int32,
        ffi.VarArgs<(ffi.Uint32,)>,
      ),
      int Function(ffi.Pointer<Utf8>, int, int)
    >('open');

/// Opens a resolved file without inheriting it in a child or following a new link.
int openPosixFile(
  ffi.Pointer<Utf8> path,
  int flags, {
  bool create = false,
  bool exclusive = false,
}) => _open(
  path,
  flags |
      _closeOnExec |
      _noFollow |
      (create ? _create : 0) |
      (exclusive ? _exclusive : 0),
  0x1b6,
); // 0666 subject to umask.

/// Releases one owned POSIX descriptor.
final closePosixFile = posixLibC
    .lookupFunction<ffi.Int32 Function(ffi.Int32), int Function(int)>('close');

/// Flushes buffered changes on the open object.
final syncPosixFile = posixLibC
    .lookupFunction<ffi.Int32 Function(ffi.Int32), int Function(int)>('fsync');

final _truncate = posixLibC
    .lookupFunction<
      ffi.Int32 Function(ffi.Int32, ffi.Int64),
      int Function(int, int)
    >('ftruncate');

typedef _Transfer =
    ffi.IntPtr Function(
      ffi.Int32,
      ffi.Pointer<ffi.Void>,
      ffi.Uint64,
      ffi.Int64,
    );
typedef _DartTransfer = int Function(int, ffi.Pointer<ffi.Void>, int, int);
final _pread = posixLibC.lookupFunction<_Transfer, _DartTransfer>('pread');
final _pwrite = posixLibC.lookupFunction<_Transfer, _DartTransfer>('pwrite');

final _errno = posixLibC
    .lookupFunction<
      ffi.Pointer<ffi.Int32> Function(),
      ffi.Pointer<ffi.Int32> Function()
    >(
      _darwin
          ? '__error'
          : io.Platform.isAndroid
          ? '__errno'
          : '__errno_location',
    );

/// Last libc error on the calling thread.
int get posixErrno => _errno().value;

/// Resizes a file, retrying an interrupted operation on the same descriptor.
int truncatePosixFile(int fd, int size) {
  int result;
  do {
    result = _truncate(fd, size);
  } while (result != 0 && posixErrno == _interrupted);
  return result;
}

/// Reads without modifying the current file position.
int preadPosixFile(int fd, ffi.Pointer<ffi.Void> data, int length, int offset) {
  int result;
  do {
    result = _pread(fd, data, length, offset);
  } while (result < 0 && posixErrno == _interrupted);
  return result;
}

/// Writes without modifying the current file position.
int pwritePosixFile(
  int fd,
  ffi.Pointer<ffi.Void> data,
  int length,
  int offset,
) {
  int result;
  do {
    result = _pwrite(fd, data, length, offset);
  } while (result < 0 && posixErrno == _interrupted);
  return result;
}

final class _Timespec extends ffi.Struct {
  @ffi.IntPtr()
  external int seconds;

  @ffi.IntPtr()
  external int nanoseconds;
}

final _futimens = posixLibC
    .lookupFunction<
      ffi.Int32 Function(ffi.Int32, ffi.Pointer<_Timespec>),
      int Function(int, ffi.Pointer<_Timespec>)
    >('futimens');
final _utimensat = posixLibC
    .lookupFunction<
      ffi.Int32 Function(
        ffi.Int32,
        ffi.Pointer<Utf8>,
        ffi.Pointer<_Timespec>,
        ffi.Int32,
      ),
      int Function(int, ffi.Pointer<Utf8>, ffi.Pointer<_Timespec>, int)
    >('utimensat');

final _billion = BigInt.from(1000000000);

void _timestamp(_Timespec time, BigInt? value) {
  if (value == null) {
    time.seconds = 0;
    time.nanoseconds = _darwin ? -2 : (1 << 30) - 2; // UTIME_OMIT
    return;
  }
  // POSIX requires the fractional part to be positive even before the epoch.
  final fraction = value % _billion;
  time.seconds = ((value - fraction) ~/ _billion).toInt();
  time.nanoseconds = fraction.toInt();
}

int _setTimes(
  BigInt? access,
  BigInt? modification,
  int Function(ffi.Pointer<_Timespec>) set,
) {
  final times = malloc<_Timespec>(2);
  try {
    _timestamp(times[0], access);
    _timestamp(times[1], modification);
    return set(times) == 0 ? 0 : posixErrno;
  } finally {
    malloc.free(times);
  }
}

/// Sets the timestamps of the open file, returning zero or the native errno.
int setPosixFileTimes(int fd, BigInt? access, BigInt? modification) =>
    _setTimes(access, modification, (times) => _futimens(fd, times));

/// Sets the timestamps of the resolved entry without following another link.
int setPosixPathTimes(String path, BigInt? access, BigInt? modification) {
  final name = path.toNativeUtf8();
  try {
    return _setTimes(
      access,
      modification,
      (times) =>
          _utimensat(_darwin ? -2 : -100, name, times, _darwin ? 0x20 : 0x100),
    );
  } finally {
    malloc.free(name);
  }
}
