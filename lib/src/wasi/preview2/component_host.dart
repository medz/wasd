import '../../component/host.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/portable.dart'
    if (dart.library.io) '../../host/native/capabilities.dart';
import '../../host/random.dart';
import '../../host/sockets.dart';
import '../../host/stdio.dart';
import '../component/host.dart';
import '../component/random.dart';
import '../component/versions.dart';
import 'cli.dart';
import 'clocks.dart';
import 'filesystem.dart';
import 'http.dart';
import 'io.dart';
import 'poll.dart';
import 'sockets.dart';
import 'http.dart'
    if (dart.library.io) 'native/http.dart'
    as transport
    show systemHttpHost;

/// WASI 0.2 host for component commands and HTTP proxies.
final class WASIPreview2ComponentHost extends WASIComponentHost {
  /// Creates a Preview2 host with a shared handle budget.
  ///
  /// [maxHandles] limits all live guest handles. An injected resource table
  /// already owns its limit, so any explicit budget must match that table.
  ///
  /// Grant [network] access explicitly. Injected hosts and [resolveAddresses]
  /// are independent capabilities supplied by the embedder.
  factory WASIPreview2ComponentHost({
    ComponentHost? componentHost,
    int? maxHandles,
    Set<WASINetworkAccess> network = const {},
    WASIPreview2CliHost? cliHost,
    WASIPreview2ClocksHost? clocksHost,
    WASIPreview2IoErrorHost? errorHost,
    WASIPreview2FilesystemHost? filesystemHost,
    WASIPreview2HttpHost? httpHost,
    WASIPreview2PollHost? pollHost,
    WASIRandomHost? randomHost,
    WASIPreview2SocketsHost? socketsHost,
    WASIPreview2StreamsHost? streamsHost,
    List<String> args = const <String>[],
    Map<String, String> env = const <String, String>{},
    String? initialCwd,
    List<int> stdinData = const <int>[],
    WASIPreview2OutputStream? stdout,
    WASIPreview2OutputStream? stderr,
    Map<String, String> preopens = const <String, String>{},
    bool canMutatePreopens = false,
    bool? terminalStdin,
    bool? terminalStdout,
    bool? terminalStderr,
    WASIAddressResolver? resolveAddresses,
  }) {
    final shared = _shared({
      'streamsHost': streamsHost,
      'cliHost': cliHost?.streamsHost,
      'filesystemHost': filesystemHost?.streamsHost,
      'socketsHost': socketsHost?.streamsHost,
      'httpHost': httpHost?.streamsHost,
    });
    final poll = _shared({
      'pollHost': pollHost,
      'clocksHost': clocksHost?.pollHost,
      'streamsHost': shared?.pollHost,
    });
    final host = resolveComponentHost(componentHost, maxHandles, {
      if (shared != null) 'streamsHost': shared.table,
      if (poll != null) 'pollHost': poll.table,
      if (errorHost != null) 'errorHost': errorHost.table,
    });
    final streams = resolveStreamsHost(shared, host.table, poll, errorHost);
    final sockets =
        socketsHost == null && network.contains(WASINetworkAccess.sockets)
        ? systemSockets(allowListen: false)
        : null;
    return WASIPreview2ComponentHost._(
      host,
      streamsHost: streams,
      randomHost: randomHost ?? WASIRandomHost(),
      clocksHost:
          clocksHost ?? WASIPreview2ClocksHost(pollHost: streams.pollHost),
      cliHost:
          cliHost ??
          WASIPreview2CliHost(
            streamsHost: streams,
            args: args,
            env: env,
            initialCwd: initialCwd,
            stdinData: stdinData,
            stdout: stdout,
            stderr: stderr,
            terminalStdin: terminalStdin ?? isNativeStdinTerminal(),
            terminalStdout: terminalStdout ?? isNativeStdoutTerminal(),
            terminalStderr: terminalStderr ?? isNativeStderrTerminal(),
          ),
      filesystemHost:
          filesystemHost ??
          WASIPreview2FilesystemHost(
            streamsHost: streams,
            preopens: systemPreopens(preopens, canMutate: canMutatePreopens),
          ),
      socketsHost:
          socketsHost ??
          WASIPreview2SocketsHost(
            streamsHost: streams,
            resolveAddresses: resolveAddresses ?? sockets?.resolve,
            backend: sockets?.backend,
          ),
      httpHost:
          httpHost ??
          (network.contains(WASINetworkAccess.http)
              ? transport.systemHttpHost
              : WASIPreview2HttpHost.new)(streamsHost: streams),
      ownsHttpHost: httpHost == null,
    );
  }

  WASIPreview2ComponentHost._(
    ComponentHost host, {
    required this.streamsHost,
    required this.randomHost,
    required this.clocksHost,
    required this.cliHost,
    required this.filesystemHost,
    required this.socketsHost,
    required this.httpHost,
    required bool ownsHttpHost,
  }) : _ownsHttpHost = ownsHttpHost,
       super(WASIComponentProfile.preview2, host);

  final bool _ownsHttpHost;

  /// Randomness provider.
  final WASIRandomHost randomHost;

  /// System and monotonic clocks.
  final WASIPreview2ClocksHost clocksHost;

  /// Error resources shared by all streams.
  WASIPreview2IoErrorHost get errorHost => streamsHost.errorHost;

  /// Pollables shared by clocks, sockets and streams.
  WASIPreview2PollHost get pollHost => streamsHost.pollHost;

  /// Shared input and output resources.
  final WASIPreview2StreamsHost streamsHost;

  /// Process arguments, environment and stdio.
  final WASIPreview2CliHost cliHost;

  /// Guest filesystem and preopens.
  final WASIPreview2FilesystemHost filesystemHost;

  /// Resolver and socket operations.
  final WASIPreview2SocketsHost socketsHost;

  /// HTTP types and client operations.
  final WASIPreview2HttpHost httpHost;

  /// Closes the built-in HTTP client, leaving injected hosts caller-owned.
  @override
  void close({bool force = false}) {
    if (_ownsHttpHost) httpHost.close(force: force);
  }

  /// Standard Preview2 WIT import callbacks implemented by this host.
  @override
  late final Map<String, WitAdapterCallback> standardImports =
      versionedImports(preview2Versions, {
        ...randomHost.imports(preview2Versions.last),
        ...clocksHost.imports,
        ...cliHost.stdioImports,
        ...filesystemHost.imports,
        ...socketsHost.imports,
        ...httpHost.imports,
      });
}

T? _shared<T extends Object>(Map<String, T?> candidates) {
  T? shared;
  for (final entry in candidates.entries) {
    final value = entry.value;
    if (value == null) continue;
    shared ??= value;
    if (!identical(shared, value)) {
      throw ArgumentError.value(value, entry.key, 'must share the same $T');
    }
  }
  return shared;
}

/// Internal standard-contract access to this host's resource identities.
extension WASIPreview2ComponentResourceTypes on WASIPreview2ComponentHost {
  /// Resolves a standard WIT contract to its actual host-owned nominal type.
  ComponentResourceType<Object>? canonicalResourceType(
    String interfaceName,
    String resourceName,
  ) {
    final separator = interfaceName.lastIndexOf('@');
    if (separator < 0) return null;
    final version = interfaceName.substring(separator + 1);
    if (!preview2Versions.contains(version)) return null;
    return switch ((interfaceName.substring(0, separator), resourceName)) {
      ('wasi:filesystem/types', _) => filesystemHost.canonicalResourceType(
        resourceName,
      ),
      ('wasi:http/types', _) => httpHost.canonicalResourceType(resourceName),
      ('wasi:sockets/network', 'network') => socketsHost.canonicalResourceType(
        resourceName,
      ),
      ('wasi:sockets/ip-name-lookup', 'resolve-address-stream') =>
        socketsHost.canonicalResourceType(resourceName),
      ('wasi:sockets/tcp', 'tcp-socket') => socketsHost.canonicalResourceType(
        resourceName,
      ),
      (
        'wasi:sockets/udp',
        'udp-socket' ||
            'incoming-datagram-stream' ||
            'outgoing-datagram-stream',
      ) =>
        socketsHost.canonicalResourceType(resourceName),
      _ => cliHost.stdioResourceType(interfaceName, resourceName),
    };
  }
}
