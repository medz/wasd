import '../../../component/resource_table.dart';
import '../../../host/sockets.dart';
import '../filesystem.dart';
import '../http.dart';
import '../sockets.dart';
import 'filesystem.dart';
import 'http.dart';
import 'sockets.dart';

/// Creates the Dart VM-backed Preview3 filesystem host.
WASIPreview3FilesystemHost createDefaultPreview3FilesystemHost({
  required Map<String, String> preopens,
  required bool canMutate,
  required ComponentResourceTable table,
}) => WASIPreview3NativeFilesystemHost(
  preopens: preopens,
  canMutate: canMutate,
  table: table,
);

/// Creates the Dart VM-backed Preview3 sockets host.
WASIPreview3SocketsHost createDefaultPreview3SocketsHost({
  required ComponentResourceTable table,
  WASIAddressResolver? resolveAddresses,
}) => WASIPreview3NativeSocketsHost(
  table: table,
  resolveAddresses: resolveAddresses,
);

/// Creates the Dart VM-backed Preview3 HTTP host.
WASIPreview3HttpHost createDefaultPreview3HttpHost({
  required ComponentResourceTable table,
  WASIPreview3HttpBackend? handlerBackend,
}) => WASIPreview3NativeHttpHost(table: table, handlerBackend: handlerBackend);
