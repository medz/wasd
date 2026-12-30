import 'dart:ffi' as ffi;
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'windows_file.dart';

/// Metadata from one path or descriptor snapshot, before WASI version mapping.
final class NativeStat {
  /// Collects the fields supplied by a single native query.
  const NativeStat({
    required this.device,
    required this.inode,
    required this.linkCount,
    required this.size,
    required this.accessTimeNanos,
    required this.modificationTimeNanos,
    this.statusChangeTimeNanos,
  });

  /// Volume or device containing this file.
  final BigInt device;

  /// File index within [device].
  final BigInt inode;

  /// Number of names still pointing to this object.
  final BigInt linkCount;

  /// Length in bytes when the host reports a nonnegative size.
  final BigInt? size;

  /// Last access in nanoseconds since the Unix epoch.
  final BigInt accessTimeNanos;

  /// Last content modification in Unix nanoseconds.
  final BigInt modificationTimeNanos;

  /// Last metadata change if reported by the host.
  final BigInt? statusChangeTimeNanos;

  /// Identity shared by hard links across component filesystem operations.
  String get objectIdentity => '$device:$inode';

  /// Raw i64 bit pattern used by Preview1.
  int get inodeBits => inode.toSigned(64).toInt();
}

/// A verified 64-bit POSIX `struct stat` layout used by the native host.
final class NativeStatLayout {
  const NativeStatLayout._({
    required int minimumByteLength,
    required int deviceOffset,
    required _UnsignedWidth deviceWidth,
    required int inodeOffset,
    required _UnsignedWidth inodeWidth,
    required int linkCountOffset,
    required _UnsignedWidth linkCountWidth,
    required int sizeOffset,
    required int accessTimeOffset,
    required int modificationTimeOffset,
    required int statusChangeTimeOffset,
  }) : _minimumByteLength = minimumByteLength,
       _deviceOffset = deviceOffset,
       _deviceWidth = deviceWidth,
       _inodeOffset = inodeOffset,
       _inodeWidth = inodeWidth,
       _linkCountOffset = linkCountOffset,
       _linkCountWidth = linkCountWidth,
       _sizeOffset = sizeOffset,
       _accessTimeOffset = accessTimeOffset,
       _modificationTimeOffset = modificationTimeOffset,
       _statusChangeTimeOffset = statusChangeTimeOffset;

  final int _minimumByteLength;
  final int _deviceOffset;
  final _UnsignedWidth _deviceWidth;
  final int _inodeOffset;
  final _UnsignedWidth _inodeWidth;
  final int _linkCountOffset;
  final _UnsignedWidth _linkCountWidth;
  final int _sizeOffset;
  final int _accessTimeOffset;
  final int _modificationTimeOffset;
  final int _statusChangeTimeOffset;

  /// Returns the verified layout for [abi], or null for unknown and 32-bit ABIs.
  static NativeStatLayout? forAbi(ffi.Abi abi) {
    if (abi == ffi.Abi.macosX64 ||
        abi == ffi.Abi.macosArm64 ||
        abi == ffi.Abi.iosX64 ||
        abi == ffi.Abi.iosArm64) {
      return _darwin64;
    }
    if (abi == ffi.Abi.linuxX64 || abi == ffi.Abi.androidX64) {
      return _linuxX64;
    }
    if (abi == ffi.Abi.linuxArm64 || abi == ffi.Abi.androidArm64) {
      return _linuxArm64;
    }
    return null;
  }

  /// Returns the `lstat` symbol whose output matches [forAbi].
  static String lstatSymbolForAbi(ffi.Abi abi) =>
      abi == ffi.Abi.macosX64 ? r'lstat$INODE64' : 'lstat';

  /// Returns the `fstat` symbol whose output matches [forAbi].
  static String fstatSymbolForAbi(ffi.Abi abi) =>
      abi == ffi.Abi.macosX64 ? r'fstat$INODE64' : 'fstat';

  /// Decodes one native stat snapshot, or null when [bytes] is truncated.
  NativeStat? read(Uint8List bytes) {
    if (bytes.lengthInBytes < _minimumByteLength) {
      return null;
    }
    final data = ByteData.sublistView(bytes);
    final device = _readUnsigned(data, _deviceOffset, _deviceWidth);
    final inode = _readUnsigned(data, _inodeOffset, _inodeWidth);
    final linkCount = _readUnsigned(data, _linkCountOffset, _linkCountWidth);
    final size = data.getInt64(_sizeOffset, Endian.little);
    return NativeStat(
      linkCount: linkCount,
      size: size < 0 ? null : BigInt.from(size),
      device: device,
      inode: inode,
      accessTimeNanos: _readTimespecNanos(data, _accessTimeOffset),
      modificationTimeNanos: _readTimespecNanos(data, _modificationTimeOffset),
      statusChangeTimeNanos: _readTimespecNanos(data, _statusChangeTimeOffset),
    );
  }
}

enum _UnsignedWidth { uint16, uint32, uint64 }

const NativeStatLayout _darwin64 = NativeStatLayout._(
  minimumByteLength: 104,
  deviceOffset: 0,
  deviceWidth: _UnsignedWidth.uint32,
  inodeOffset: 8,
  inodeWidth: _UnsignedWidth.uint64,
  linkCountOffset: 6,
  linkCountWidth: _UnsignedWidth.uint16,
  sizeOffset: 96,
  accessTimeOffset: 32,
  modificationTimeOffset: 48,
  statusChangeTimeOffset: 64,
);

const NativeStatLayout _linuxX64 = NativeStatLayout._(
  minimumByteLength: 120,
  deviceOffset: 0,
  deviceWidth: _UnsignedWidth.uint64,
  inodeOffset: 8,
  inodeWidth: _UnsignedWidth.uint64,
  linkCountOffset: 16,
  linkCountWidth: _UnsignedWidth.uint64,
  sizeOffset: 48,
  accessTimeOffset: 72,
  modificationTimeOffset: 88,
  statusChangeTimeOffset: 104,
);

// glibc and bionic use a 32-bit nlink_t in the generic aarch64 LP64 layout.
const NativeStatLayout _linuxArm64 = NativeStatLayout._(
  minimumByteLength: 120,
  deviceOffset: 0,
  deviceWidth: _UnsignedWidth.uint64,
  inodeOffset: 8,
  inodeWidth: _UnsignedWidth.uint64,
  linkCountOffset: 20,
  linkCountWidth: _UnsignedWidth.uint32,
  sizeOffset: 48,
  accessTimeOffset: 72,
  modificationTimeOffset: 88,
  statusChangeTimeOffset: 104,
);

BigInt _readUnsigned(
  ByteData data,
  int offset,
  _UnsignedWidth width,
) => switch (width) {
  _UnsignedWidth.uint16 => BigInt.from(data.getUint16(offset, Endian.little)),
  _UnsignedWidth.uint32 => BigInt.from(data.getUint32(offset, Endian.little)),
  _UnsignedWidth.uint64 =>
    BigInt.from(data.getUint64(offset, Endian.little)) & _u64Mask,
};

BigInt _readTimespecNanos(ByteData data, int offset) {
  final seconds = BigInt.from(data.getInt64(offset, Endian.little));
  final nanos = BigInt.from(data.getInt64(offset + 8, Endian.little));
  return seconds * _nanosPerSecond + nanos;
}

final BigInt _nanosPerSecond = BigInt.from(1000000000);
final BigInt _u64Mask = (BigInt.one << 64) - BigInt.one;

/// C library used by the native WASI adapters.
final posixLibC = _openPosixCLibrary();

ffi.DynamicLibrary _openPosixCLibrary() {
  if (io.Platform.isLinux) {
    try {
      return ffi.DynamicLibrary.open('libc.so.6');
    } catch (_) {
      return ffi.DynamicLibrary.process();
    }
  }
  if (io.Platform.isAndroid) {
    return ffi.DynamicLibrary.open('libc.so');
  }
  return ffi.DynamicLibrary.process();
}

final _abi = ffi.Abi.current();
final _layout = NativeStatLayout.forAbi(_abi);

/// Whether this ABI has a verified POSIX stat layout.
bool get supportsPosixDescriptorIo => _layout != null;
final _lstat = posixLibC
    .lookupFunction<
      ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Pointer<ffi.Uint8>),
      int Function(ffi.Pointer<Utf8>, ffi.Pointer<ffi.Uint8>)
    >(NativeStatLayout.lstatSymbolForAbi(_abi));
final _fstat = posixLibC
    .lookupFunction<
      ffi.Int32 Function(ffi.Int32, ffi.Pointer<ffi.Uint8>),
      int Function(int, ffi.Pointer<ffi.Uint8>)
    >(NativeStatLayout.fstatSymbolForAbi(_abi));

/// Reads the final path entry without following a symlink.
NativeStat? nativeLstat(String path) {
  if (io.Platform.isWindows) {
    final info = windowsLstat(path);
    if (info == null) return null;
    return NativeStat(
      device: BigInt.from(info.volume),
      inode: BigInt.from(info.inode),
      linkCount: BigInt.from(info.linkCount),
      size: BigInt.from(info.size),
      accessTimeNanos: BigInt.from(info.accessTimeNanos),
      modificationTimeNanos: BigInt.from(info.modificationTimeNanos),
    );
  }
  if (_layout == null) return null;
  final name = path.toNativeUtf8();
  try {
    return _stat((out) => _lstat(name, out));
  } finally {
    malloc.free(name);
  }
}

/// Reads the file behind an open POSIX descriptor, even after unlink.
NativeStat? nativeFstat(int fd) => _stat((out) => _fstat(fd, out));

NativeStat? _stat(int Function(ffi.Pointer<ffi.Uint8>) read) {
  final layout = _layout;
  if (layout == null) return null;
  // libc writes the complete native struct, including fields past our last offset.
  const bufferSize = 256;
  final bytes = malloc<ffi.Uint8>(bufferSize);
  try {
    if (read(bytes) != 0) return null;
    return layout.read(bytes.asTypedList(bufferSize));
  } finally {
    malloc.free(bytes);
  }
}
