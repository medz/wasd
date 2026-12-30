import '../sockets.dart';
import 'network.dart';
import 'sockets.dart';

export 'filesystem.dart' show systemPreopens;

/// Resolves names and creates sockets for a host with a network grant.
({WASIAddressResolver resolve, WASISocketsBackend backend}) systemSockets() =>
    (resolve: resolveNativeAddresses, backend: NativeSocketsBackend());
