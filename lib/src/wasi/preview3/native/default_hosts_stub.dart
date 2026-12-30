import '../../../component/resource_table.dart';
import '../../../host/sockets.dart';
import '../filesystem.dart';
import '../http.dart';
import '../sockets.dart';

/// Creates the default portable Preview3 filesystem host.
WASIPreview3FilesystemHost createDefaultPreview3FilesystemHost({
  required Map<String, String> preopens,
  required bool canMutate,
  required ComponentResourceTable table,
}) {
  if (preopens.isNotEmpty || canMutate) {
    throw UnsupportedError(
      'Default Preview3 filesystem preopens and mutation support require '
      'dart:io.',
    );
  }
  return WASIPreview3FilesystemHost(table: table);
}

/// Creates the default portable Preview3 sockets host.
WASIPreview3SocketsHost createDefaultPreview3SocketsHost({
  required ComponentResourceTable table,
  WASIAddressResolver? resolveAddresses,
}) => WASIPreview3SocketsHost(table: table, resolveAddresses: resolveAddresses);

/// Creates the default portable Preview3 HTTP host.
WASIPreview3HttpHost createDefaultPreview3HttpHost({
  required ComponentResourceTable table,
  WASIPreview3HttpBackend? handlerBackend,
}) => WASIPreview3HttpHost(table: table, handlerBackend: handlerBackend);
