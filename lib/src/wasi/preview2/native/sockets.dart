import '../../../host/native/network.dart';
import '../../../host/native/sockets.dart';
import '../../../host/sockets.dart';
import '../sockets.dart';

/// Dart VM-backed WASI 0.2 sockets host.
final class WASIPreview2NativeSocketsHost extends WASIPreview2SocketsHost {
  /// Creates a Preview2 sockets host backed by `dart:io`.
  WASIPreview2NativeSocketsHost({
    super.table,
    super.pollHost,
    super.streamsHost,
    WASIAddressResolver? resolveAddresses,
  }) : super(
         resolveAddresses: resolveAddresses ?? resolveNativeAddresses,
         backend: NativeSocketsBackend.client(),
       );
}
