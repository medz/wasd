import 'filesystem.dart';
import 'sockets.dart';

/// A portable component host accepts virtual files through its bindings.
Map<String, WASIFilesystemDirectory> systemPreopens(
  Map<String, String> preopens, {
  required bool canMutate,
}) {
  if (preopens.isNotEmpty || canMutate) {
    throw UnsupportedError(
      'System preopens and mutation support require dart:io.',
    );
  }
  return const {};
}

/// No built-in DNS resolver or socket transport on JavaScript targets.
({WASIAddressResolver? resolve, WASISocketsBackend? backend}) systemSockets({
  required bool allowListen,
}) => (resolve: null, backend: null);
