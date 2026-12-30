import '../../component/async_values.dart';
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
import 'sockets.dart';
import 'http.dart'
    if (dart.library.io) 'native/http.dart'
    as transport
    show systemHttpHost;

/// WASI 0.3 host for component commands and HTTP services.
final class WASIPreview3ComponentHost extends WASIComponentHost {
  /// Creates a Preview3 host with a shared handle budget.
  ///
  /// [maxHandles] limits all live guest handles. An injected resource table
  /// already owns its limit, so any explicit budget must match that table.
  ///
  /// The built-in socket and outbound HTTP transports require [network]
  /// access. Explicit hosts,
  /// address resolvers and handler callbacks retain their own policies.
  factory WASIPreview3ComponentHost({
    ComponentHost? componentHost,
    int? maxHandles,
    Set<WASINetworkAccess> network = const {},
    WASIPreview3CliHost? cliHost,
    WASIPreview3ClocksHost? clocksHost,
    WASIPreview3FilesystemHost? filesystemHost,
    WASIPreview3HttpHost? httpHost,
    WASIRandomHost? randomHost,
    WASIPreview3SocketsHost? socketsHost,
    List<String> args = const <String>[],
    Map<String, String> env = const <String, String>{},
    String? initialCwd,
    List<int> stdinData = const <int>[],
    ComponentReadableStream<int>? stdin,
    WASIOutputSink? stdout,
    WASIOutputSink? stderr,
    Map<String, String> preopens = const <String, String>{},
    bool canMutatePreopens = false,
    bool? terminalStdin,
    bool? terminalStdout,
    bool? terminalStderr,
    WASIAddressResolver? resolveAddresses,
    WASIPreview3HttpBackend? handlerBackend,
  }) {
    final host = resolveComponentHost(componentHost, maxHandles, {
      if (cliHost != null) 'cliHost': cliHost.table,
      if (filesystemHost != null) 'filesystemHost': filesystemHost.table,
      if (httpHost != null) 'httpHost': httpHost.table,
      if (socketsHost != null) 'socketsHost': socketsHost.table,
    });
    final sockets =
        socketsHost == null && network.contains(WASINetworkAccess.sockets)
        ? systemSockets(allowListen: true)
        : null;
    return WASIPreview3ComponentHost._(
      componentHost: host,
      randomHost: randomHost ?? WASIRandomHost(),
      clocksHost: clocksHost ?? WASIPreview3ClocksHost(),
      cliHost:
          cliHost ??
          WASIPreview3CliHost(
            table: host.table,
            args: args,
            env: env,
            initialCwd: initialCwd,
            stdinData: stdinData,
            stdin: stdin,
            stdout: stdout,
            stderr: stderr,
            terminalStdin: terminalStdin ?? isNativeStdinTerminal(),
            terminalStdout: terminalStdout ?? isNativeStdoutTerminal(),
            terminalStderr: terminalStderr ?? isNativeStderrTerminal(),
          ),
      filesystemHost:
          filesystemHost ??
          WASIPreview3FilesystemHost(
            table: host.table,
            preopens: systemPreopens(preopens, canMutate: canMutatePreopens),
          ),
      socketsHost:
          socketsHost ??
          WASIPreview3SocketsHost(
            table: host.table,
            resolveAddresses: resolveAddresses ?? sockets?.resolve,
            backend: sockets?.backend,
          ),
      httpHost:
          httpHost ??
          (network.contains(WASINetworkAccess.http)
              ? transport.systemHttpHost
              : WASIPreview3HttpHost.new)(
            table: host.table,
            handlerBackend: handlerBackend,
          ),
      ownsHttpHost: httpHost == null,
    );
  }

  WASIPreview3ComponentHost._({
    required ComponentHost componentHost,
    required this.randomHost,
    required this.clocksHost,
    required this.cliHost,
    required this.filesystemHost,
    required this.socketsHost,
    required this.httpHost,
    required bool ownsHttpHost,
  }) : _ownsHttpHost = ownsHttpHost,
       super(WASIComponentProfile.preview3, componentHost);

  final bool _ownsHttpHost;

  /// Standard randomness provider.
  final WASIRandomHost randomHost;

  /// System and monotonic clocks.
  final WASIPreview3ClocksHost clocksHost;

  /// Process arguments, environment and stdio.
  final WASIPreview3CliHost cliHost;

  /// Guest filesystem and preopens.
  final WASIPreview3FilesystemHost filesystemHost;

  /// Resolver and socket operations.
  final WASIPreview3SocketsHost socketsHost;

  /// HTTP types and client operations.
  final WASIPreview3HttpHost httpHost;

  /// Releases resources created and owned by this component host.
  ///
  /// Hosts supplied through constructor parameters remain caller-owned.
  @override
  void close({bool force = false}) {
    if (_ownsHttpHost) httpHost.close(force: force);
  }

  /// Standard Preview3 callbacks.
  @override
  late final Map<String, WitAdapterCallback> standardImports =
      versionedImports(preview3Versions, {
        ...randomHost.imports(preview3Versions.last),
        ...clocksHost.imports,
        ...cliHost.imports,
        ...filesystemHost.imports,
        ...socketsHost.imports,
        ...httpHost.imports,
      });
}

/// Internal standard-contract access to this host's resource identities.
extension WASIPreview3ComponentResourceTypes on WASIPreview3ComponentHost {
  /// Resolves a standard WIT contract to its actual host-owned nominal type.
  ComponentResourceType<Object>? canonicalResourceType(
    String interfaceName,
    String resourceName,
  ) {
    final separator = interfaceName.lastIndexOf('@');
    if (separator < 0) return null;
    final version = interfaceName.substring(separator + 1);
    if (!preview3Versions.contains(version)) return null;
    return switch ((interfaceName.substring(0, separator), resourceName)) {
      ('wasi:cli/terminal-input', 'terminal-input') =>
        cliHost.canonicalResourceType(resourceName),
      ('wasi:cli/terminal-output', 'terminal-output') =>
        cliHost.canonicalResourceType(resourceName),
      ('wasi:filesystem/types', 'descriptor') =>
        filesystemHost.canonicalResourceType(resourceName),
      ('wasi:http/types', _) => httpHost.canonicalResourceType(resourceName),
      ('wasi:sockets/types', _) => socketsHost.canonicalResourceType(
        resourceName,
      ),
      _ => null,
    };
  }
}
