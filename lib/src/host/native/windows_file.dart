import 'dart:ffi' as ffi;
import 'dart:io' as io;

import 'package:ffi/ffi.dart';

/// A single no-follow handle supplies identity, link count, length and both
/// timestamps. FileStat alone cannot distinguish hard links from copies.
typedef WindowsFileInfo = ({
  int volume,
  int inode,
  int linkCount,
  int size,
  int accessTimeNanos,
  int modificationTimeNanos,
});

const _readAttributes = 0x80;
const _writeAttributes = 0x100;
const _shareReadWriteDelete = 7;
const _openExisting = 3;
const _backupSemantics = 0x02000000;
const _openReparsePoint = 0x00200000;
const _unixEpochTicks = 116444736000000000;
const _fileLinkInformation = 11;

final _kernel = ffi.DynamicLibrary.open('kernel32.dll');
final _open = _kernel
    .lookupFunction<
      ffi.IntPtr Function(
        ffi.Pointer<Utf16>,
        ffi.Uint32,
        ffi.Uint32,
        ffi.Pointer<ffi.Void>,
        ffi.Uint32,
        ffi.Uint32,
        ffi.IntPtr,
      ),
      int Function(
        ffi.Pointer<Utf16>,
        int,
        int,
        ffi.Pointer<ffi.Void>,
        int,
        int,
        int,
      )
    >('CreateFileW');
final _close = _kernel
    .lookupFunction<ffi.Int32 Function(ffi.IntPtr), int Function(int)>(
      'CloseHandle',
    );
final _info = _kernel
    .lookupFunction<
      ffi.Int32 Function(ffi.IntPtr, ffi.Pointer<ffi.Uint32>),
      int Function(int, ffi.Pointer<ffi.Uint32>)
    >('GetFileInformationByHandle');
final _setTime = _kernel
    .lookupFunction<
      ffi.Int32 Function(
        ffi.IntPtr,
        ffi.Pointer<ffi.Uint64>,
        ffi.Pointer<ffi.Uint64>,
        ffi.Pointer<ffi.Uint64>,
      ),
      int Function(
        int,
        ffi.Pointer<ffi.Uint64>,
        ffi.Pointer<ffi.Uint64>,
        ffi.Pointer<ffi.Uint64>,
      )
    >('SetFileTime');

int _openPath(Arena arena, String path, int access) {
  final handle = _open(
    path.toNativeUtf16(allocator: arena),
    access,
    _shareReadWriteDelete,
    ffi.nullptr,
    _openExisting,
    _backupSemantics | _openReparsePoint,
    0,
  );
  if (handle != -1) arena.onReleaseAll(() => _close(handle));
  return handle;
}

/// Reads BY_HANDLE_FILE_INFORMATION, including the link itself for symlinks.
WindowsFileInfo? windowsLstat(String path) => using((arena) {
  final handle = _openPath(arena, path, _readAttributes);
  if (handle == -1) return null;
  final info = arena<ffi.Uint32>(13);
  if (_info(handle, info) == 0) return null;
  // FILETIME stores the low DWORD first. File size and index store it last.
  int nanos(int index) =>
      (((info[index + 1] << 32) | info[index]) - _unixEpochTicks) * 100;
  return (
    volume: info[7],
    inode: (info[11] << 32) | info[12],
    linkCount: info[10],
    size: (info[8] << 32) | info[9],
    accessTimeNanos: nanos(3),
    modificationTimeNanos: nanos(5),
  );
});

String _identity(ffi.Pointer<ffi.Uint32> info) =>
    '${info[7]}:${(info[11] << 32) | info[12]}';

/// Sets the requested timestamps in one call, including directory timestamps.
bool windowsSetTimes(
  String path,
  BigInt? access,
  BigInt? modification, {
  String? expectedIdentity,
}) => using((arena) {
  final accessFlags =
      _writeAttributes | (expectedIdentity == null ? 0 : _readAttributes);
  final handle = _openPath(arena, path, accessFlags);
  if (handle == -1) return false;
  if (expectedIdentity != null) {
    final info = arena<ffi.Uint32>(13);
    if (_info(handle, info) == 0 || _identity(info) != expectedIdentity) {
      return false;
    }
  }
  ffi.Pointer<ffi.Uint64> ticks(BigInt? nanos) => nanos == null
      ? ffi.nullptr
      : (arena<ffi.Uint64>()
          ..value = _unixEpochTicks + (nanos ~/ BigInt.from(100)).toInt());
  return _setTime(handle, ffi.nullptr, ticks(access), ticks(modification)) != 0;
});

// CreateHardLinkW follows a source symlink. FileLinkInformation operates on
// the opened source and takes a name relative to the destination directory.
final _setInformation = ffi.DynamicLibrary.open('ntdll.dll')
    .lookupFunction<
      ffi.Int32 Function(
        ffi.IntPtr,
        ffi.Pointer<ffi.IntPtr>,
        ffi.Pointer<ffi.Uint8>,
        ffi.Uint32,
        ffi.Uint32,
      ),
      int Function(
        int,
        ffi.Pointer<ffi.IntPtr>,
        ffi.Pointer<ffi.Uint8>,
        int,
        int,
      )
    >('NtSetInformationFile');

/// Links an existing file or reparse point without replacing a destination.
bool windowsHardLink(String source, String destination) => using((arena) {
  final file = _openPath(arena, source, _readAttributes);
  if (file == -1) return false;
  final path = destination.replaceAll('/', '\\');
  final directory = _openPath(
    arena,
    io.File(path).parent.path,
    _readAttributes,
  );
  if (directory == -1) return false;
  final name = path.substring(path.lastIndexOf('\\') + 1).codeUnits;
  // FILE_LINK_INFORMATION has a zero replacement flag, an aligned HANDLE,
  // a byte count and an inline UTF-16 name. Include trailing struct padding.
  final word = ffi.sizeOf<ffi.IntPtr>();
  final bytes = word * 2 + 8 + name.length * 2;
  final info = arena<ffi.Uint8>(bytes);
  info.cast<ffi.IntPtr>()[1] = directory;
  (info + word * 2).cast<ffi.Uint32>().value = name.length * 2;
  (info + word * 2 + 4)
      .cast<ffi.Uint16>()
      .asTypedList(name.length)
      .setAll(0, name);
  return _setInformation(
        file,
        arena<ffi.IntPtr>(2),
        info,
        bytes,
        _fileLinkInformation,
      ) ==
      0;
});
