import '../sockets.dart';
import 'network.dart';
import 'sockets.dart';

export 'filesystem.dart' show systemPreopens;

/// System DNS and the transport permitted by this interface's socket ABI.
({WASIAddressResolver resolve, WASISocketsBackend backend}) systemSockets({
  required bool allowListen,
}) => (
  resolve: resolveNativeAddresses,
  backend: allowListen ? NativeSocketsBackend() : NativeSocketsBackend.client(),
);
