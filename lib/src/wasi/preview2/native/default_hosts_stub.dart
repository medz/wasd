import '../filesystem.dart';
import '../http.dart';
import '../io.dart';
import '../poll.dart';
import '../sockets.dart';

/// Creates the default portable Preview2 filesystem host.
WASIPreview2FilesystemHost createDefaultPreview2FilesystemHost({
  required Map<String, String> preopens,
  required bool canMutate,
  required WASIPreview2StreamsHost streamsHost,
}) {
  if (preopens.isNotEmpty || canMutate) {
    throw UnsupportedError(
      'Default Preview2 filesystem preopens and mutation support require dart:io.',
    );
  }
  return WASIPreview2FilesystemHost(streamsHost: streamsHost);
}

/// Creates the default portable Preview2 sockets host.
WASIPreview2SocketsHost createDefaultPreview2SocketsHost({
  required WASIPreview2PollHost pollHost,
  required WASIPreview2StreamsHost streamsHost,
  WASIPreview2AddressResolver? resolveAddresses,
}) => WASIPreview2SocketsHost(
  pollHost: pollHost,
  streamsHost: streamsHost,
  resolveAddresses: resolveAddresses,
);

/// Creates the default portable Preview2 HTTP host.
WASIPreview2HttpHost createDefaultPreview2HttpHost({
  required WASIPreview2PollHost pollHost,
  required WASIPreview2StreamsHost streamsHost,
}) => WASIPreview2HttpHost(pollHost: pollHost, streamsHost: streamsHost);

/// Non-native platforms do not expose a native stdin terminal.
bool isNativeStdinTerminal() => false;

/// Non-native platforms do not expose a native stdout terminal.
bool isNativeStdoutTerminal() => false;

/// Non-native platforms do not expose a native stderr terminal.
bool isNativeStderrTerminal() => false;
