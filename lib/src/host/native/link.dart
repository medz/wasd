import 'dart:ffi' as ffi;
import 'dart:io' as io;

import 'package:ffi/ffi.dart';

import 'stat.dart' show posixLibC;
import 'windows_file.dart';

/// Link the named object itself, including when it is a symbolic link.
bool nativeHardLink(String existingPath, String newPath) {
  if (io.Platform.isWindows) {
    return windowsHardLink(existingPath, newPath);
  }
  return _posixCreateHardLink(existingPath, newPath);
}

bool _posixCreateHardLink(String source, String target) => using((arena) {
  final from = source.toNativeUtf8(allocator: arena);
  final to = target.toNativeUtf8(allocator: arena);
  final at = io.Platform.isMacOS || io.Platform.isIOS ? -2 : -100;
  return _linkAt(at, from, at, to, 0) == 0;
});

final _linkAt = posixLibC
    .lookupFunction<
      ffi.Int32 Function(
        ffi.Int32,
        ffi.Pointer<Utf8>,
        ffi.Int32,
        ffi.Pointer<Utf8>,
        ffi.Int32,
      ),
      int Function(int, ffi.Pointer<Utf8>, int, ffi.Pointer<Utf8>, int)
    >('linkat');
