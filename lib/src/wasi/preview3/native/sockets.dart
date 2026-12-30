import '../../../host/native/network.dart';
import '../../../host/native/sockets.dart';
import '../../../host/sockets.dart';
import '../sockets.dart';

/// Dart VM-backed WASI 0.3 sockets host.
///
/// Synchronous WIT socket calls are exposed as pending Dart callbacks while
/// `dart:io` obtains the real OS endpoint. Explicit TCP bind uses POSIX sockets
/// on Linux and macOS, preserving the endpoint through `listen` or `connect`.
final class WASIPreview3NativeSocketsHost extends WASIPreview3SocketsHost {
  /// Creates a Preview3 sockets host backed by `dart:io`.
  WASIPreview3NativeSocketsHost({
    super.table,
    WASIAddressResolver? resolveAddresses,
  }) : super(
         resolveAddresses: resolveAddresses ?? resolveNativeAddresses,
         backend: NativeSocketsBackend(),
       );
}
