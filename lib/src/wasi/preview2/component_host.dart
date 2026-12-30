import '../../component/host.dart';
import '../../component/resource_table.dart';
import '../component/host.dart';
import '../component/versions.dart';
import '../../component/wit_adapter.dart';
import '../network.dart';
import '../../component/model.dart';
import 'cli.dart';
import 'clocks.dart';
import 'filesystem.dart';
import 'http.dart';
import 'io.dart';
import 'poll.dart';
import 'random.dart';
import 'sockets.dart';
import 'native/default_hosts_stub.dart'
    if (dart.library.io) 'native/default_hosts.dart'
    as native_defaults;

/// WASI 0.2 host for component commands and HTTP proxies.
final class WASIPreview2ComponentHost extends WASIComponentHost {
  /// Creates a Preview2 host with a shared handle budget.
  ///
  /// [maxHandles] limits all live guest handles. An injected resource table
  /// already owns its limit, so any explicit budget must match that table.
  ///
  /// Grant [network] access explicitly. Injected hosts and [resolveAddresses]
  /// are independent capabilities supplied by the embedder.
  WASIPreview2ComponentHost({
    ComponentHost? componentHost,
    int? maxHandles,
    Set<WASINetworkAccess> network = const {},
    WASIPreview2CliHost? cliHost,
    WASIPreview2ClocksHost? clocksHost,
    WASIPreview2IoErrorHost? errorHost,
    WASIPreview2FilesystemHost? filesystemHost,
    WASIPreview2HttpHost? httpHost,
    WASIPreview2PollHost? pollHost,
    WASIPreview2RandomHost? randomHost,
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
    WASIPreview2AddressResolver? resolveAddresses,
  }) : _cliHostOverride = cliHost,
       _cliArgs = List<String>.unmodifiable(args),
       _cliEnv = Map<String, String>.unmodifiable(env),
       _cliInitialCwd = initialCwd,
       _cliStdinData = List<int>.unmodifiable(stdinData),
       _cliStdout = stdout,
       _cliStderr = stderr,
       _cliTerminalStdin = terminalStdin,
       _cliTerminalStdout = terminalStdout,
       _cliTerminalStderr = terminalStderr,
       _filesystemPreopens = Map<String, String>.unmodifiable(preopens),
       _filesystemCanMutatePreopens = canMutatePreopens,
       _network = Set.unmodifiable(network),
       _resolveAddresses = resolveAddresses,
       _clocksHostOverride = clocksHost,
       _errorHostOverride = errorHost,
       _filesystemHostOverride = filesystemHost,
       _httpHostOverride = httpHost,
       _pollHostOverride = pollHost,
       _randomHost = randomHost ?? WASIPreview2RandomHost(),
       _socketsHostOverride = socketsHost,
       _streamsHostOverride =
           streamsHost ??
           cliHost?.streamsHost ??
           filesystemHost?.streamsHost ??
           socketsHost?.streamsHost ??
           httpHost?.streamsHost,
       super(
         WASIComponentProfile.preview2,
         _resolvePreview2ComponentHost(
           maxHandles: maxHandles,
           componentHost: componentHost,
           cliHost: cliHost,
           clocksHost: clocksHost,
           errorHost: errorHost,
           filesystemHost: filesystemHost,
           httpHost: httpHost,
           pollHost: pollHost,
           socketsHost: socketsHost,
           streamsHost: streamsHost,
         ),
       );

  final WASIPreview2CliHost? _cliHostOverride;
  final List<String> _cliArgs;
  final Map<String, String> _cliEnv;
  final String? _cliInitialCwd;
  final List<int> _cliStdinData;
  final WASIPreview2OutputStream? _cliStdout;
  final WASIPreview2OutputStream? _cliStderr;
  final bool? _cliTerminalStdin;
  final bool? _cliTerminalStdout;
  final bool? _cliTerminalStderr;
  final Map<String, String> _filesystemPreopens;
  final bool _filesystemCanMutatePreopens;
  final Set<WASINetworkAccess> _network;
  final WASIPreview2AddressResolver? _resolveAddresses;
  final WASIPreview2ClocksHost? _clocksHostOverride;
  final WASIPreview2IoErrorHost? _errorHostOverride;
  final WASIPreview2FilesystemHost? _filesystemHostOverride;
  final WASIPreview2HttpHost? _httpHostOverride;
  final WASIPreview2PollHost? _pollHostOverride;
  final WASIPreview2RandomHost _randomHost;
  final WASIPreview2SocketsHost? _socketsHostOverride;
  final WASIPreview2StreamsHost? _streamsHostOverride;
  late final WASIPreview2PollHost _pollHost =
      _clocksHostOverride?.pollHost ??
      _streamsHostOverride?.pollHost ??
      _socketsHostOverride?.pollHost ??
      _httpHostOverride?.pollHost ??
      _pollHostOverride ??
      WASIPreview2PollHost(table: componentHost.table);
  late final WASIPreview2IoErrorHost _errorHost =
      _streamsHostOverride?.errorHost ??
      _socketsHostOverride?.streamsHost.errorHost ??
      _httpHostOverride?.streamsHost.errorHost ??
      _errorHostOverride ??
      WASIPreview2IoErrorHost(table: componentHost.table);
  late final WASIPreview2StreamsHost _streamsHost =
      _streamsHostOverride ??
      WASIPreview2StreamsHost(
        table: componentHost.table,
        pollHost: _pollHost,
        errorHost: _errorHost,
      );
  late final WASIPreview2ClocksHost _clocksHost =
      _clocksHostOverride ?? WASIPreview2ClocksHost(pollHost: _pollHost);
  late final WASIPreview2CliHost _cliHost =
      _cliHostOverride ??
      WASIPreview2CliHost(
        streamsHost: _streamsHost,
        args: _cliArgs,
        env: _cliEnv,
        initialCwd: _cliInitialCwd,
        stdinData: _cliStdinData,
        stdout: _cliStdout,
        stderr: _cliStderr,
        terminalStdin:
            _cliTerminalStdin ?? native_defaults.isNativeStdinTerminal(),
        terminalStdout:
            _cliTerminalStdout ?? native_defaults.isNativeStdoutTerminal(),
        terminalStderr:
            _cliTerminalStderr ?? native_defaults.isNativeStderrTerminal(),
      );
  late final WASIPreview2FilesystemHost _filesystemHost =
      _filesystemHostOverride ??
      native_defaults.createDefaultPreview2FilesystemHost(
        preopens: _filesystemPreopens,
        canMutate: _filesystemCanMutatePreopens,
        streamsHost: _streamsHost,
      );
  late final WASIPreview2SocketsHost _socketsHost =
      _socketsHostOverride ??
      (_network.contains(WASINetworkAccess.sockets)
          ? native_defaults.createDefaultPreview2SocketsHost
          : WASIPreview2SocketsHost.new)(
        pollHost: _pollHost,
        streamsHost: _streamsHost,
        resolveAddresses: _resolveAddresses,
      );
  WASIPreview2HttpHost? _ownedHttpHost;
  WASIPreview2HttpHost get _httpHost =>
      _httpHostOverride ??
      (_ownedHttpHost ??= (_network.contains(WASINetworkAccess.http)
          ? native_defaults.createDefaultPreview2HttpHost
          : WASIPreview2HttpHost
                .new)(pollHost: _pollHost, streamsHost: _streamsHost));

  /// Closes the built-in HTTP client, leaving injected hosts caller-owned.
  @override
  void close({bool force = false}) => _ownedHttpHost?.close(force: force);

  /// Random host state for standard `wasi:random` imports.
  WASIPreview2RandomHost get randomHost => _randomHost;

  /// Clocks host state for standard `wasi:clocks` imports.
  WASIPreview2ClocksHost get clocksHost => _clocksHost;

  /// Error host state for standard `wasi:io/error` imports.
  WASIPreview2IoErrorHost get errorHost => _errorHost;

  /// Poll host state for standard `wasi:io/poll` imports.
  WASIPreview2PollHost get pollHost => _pollHost;

  /// Streams host state for standard `wasi:io/streams` imports.
  WASIPreview2StreamsHost get streamsHost => _streamsHost;

  /// CLI host state and stdio resources for standard `wasi:cli` imports.
  WASIPreview2CliHost get cliHost => _cliHost;

  /// Filesystem host state for standard `wasi:filesystem` imports.
  WASIPreview2FilesystemHost get filesystemHost => _filesystemHost;

  /// Sockets host state for standard `wasi:sockets` imports.
  WASIPreview2SocketsHost get socketsHost => _socketsHost;

  /// HTTP host state for standard `wasi:http` imports.
  WASIPreview2HttpHost get httpHost => _httpHost;

  /// Standard Preview2 WIT import callbacks implemented by this host.
  @override
  late final Map<String, WitAdapterCallback> standardImports =
      versionedImports(preview2Versions, {
        ..._randomHost.imports,
        ..._errorHost.imports,
        ..._clocksHost.imports,
        ..._pollHost.imports,
        ..._streamsHost.imports,
        ..._cliHost.imports,
        ..._filesystemHost.imports,
        ..._socketsHost.imports,
        ..._httpHost.imports,
        'wasi:cli/exit@0.2.12.exit-with-code': (args) =>
            throw WASIPreview2Exit(_preview2ExitCode(args.single)),
      });
}

ComponentHost _resolvePreview2ComponentHost({
  required ComponentHost? componentHost,
  required int? maxHandles,
  required WASIPreview2CliHost? cliHost,
  required WASIPreview2ClocksHost? clocksHost,
  required WASIPreview2IoErrorHost? errorHost,
  required WASIPreview2FilesystemHost? filesystemHost,
  required WASIPreview2HttpHost? httpHost,
  required WASIPreview2PollHost? pollHost,
  required WASIPreview2SocketsHost? socketsHost,
  required WASIPreview2StreamsHost? streamsHost,
}) {
  final streamHosts = <_NamedHost<WASIPreview2StreamsHost>>[
    if (streamsHost != null) (name: 'streamsHost', value: streamsHost),
    if (cliHost != null) (name: 'cliHost', value: cliHost.streamsHost),
    if (filesystemHost != null)
      (name: 'filesystemHost', value: filesystemHost.streamsHost),
    if (socketsHost != null)
      (name: 'socketsHost', value: socketsHost.streamsHost),
    if (httpHost != null) (name: 'httpHost', value: httpHost.streamsHost),
  ];
  _requireIdenticalHosts(streamHosts, 'Preview2 streams host');

  final pollHosts = <_NamedHost<WASIPreview2PollHost>>[
    if (pollHost != null) (name: 'pollHost', value: pollHost),
    if (clocksHost != null) (name: 'clocksHost', value: clocksHost.pollHost),
    for (final streamHost in streamHosts)
      (name: streamHost.name, value: streamHost.value.pollHost),
    if (socketsHost != null) (name: 'socketsHost', value: socketsHost.pollHost),
    if (httpHost != null) (name: 'httpHost', value: httpHost.pollHost),
  ];
  _requireIdenticalHosts(pollHosts, 'Preview2 poll host');

  final errorHosts = <_NamedHost<WASIPreview2IoErrorHost>>[
    if (errorHost != null) (name: 'errorHost', value: errorHost),
    for (final streamHost in streamHosts)
      (name: streamHost.name, value: streamHost.value.errorHost),
  ];
  _requireIdenticalHosts(errorHosts, 'Preview2 error host');

  return resolveComponentHost(componentHost, maxHandles, {
    for (final stream in streamHosts) stream.name: stream.value.table,
    for (final poll in pollHosts) poll.name: poll.value.table,
    for (final error in errorHosts) error.name: error.value.table,
    if (filesystemHost != null) 'filesystemHost': filesystemHost.table,
    if (socketsHost != null) 'socketsHost': socketsHost.table,
    if (httpHost != null) 'httpHost': httpHost.table,
  });
}

typedef _NamedHost<T extends Object> = ({String name, T value});

void _requireIdenticalHosts<T extends Object>(
  List<_NamedHost<T>> hosts,
  String description,
) {
  if (hosts.isEmpty) {
    return;
  }
  final expected = hosts.first.value;
  for (final host in hosts.skip(1)) {
    if (!identical(host.value, expected)) {
      throw ArgumentError.value(
        host.value,
        host.name,
        'must share the same $description as ${hosts.first.name}',
      );
    }
  }
}

int _preview2ExitCode(Object? value) {
  return switch (value) {
    int() when value >= 0 && value <= 0xff => value,
    BigInt() when value >= BigInt.zero && value <= BigInt.from(0xff) =>
      value.toInt(),
    ComponentValueData(kind: ComponentValueDataKind.integer) =>
      _preview2ExitCode(value.integer),
    _ => throw StateError('Expected WASI CLI u8 exit code, got $value.'),
  };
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
      ('wasi:cli/terminal-input', 'terminal-input') =>
        cliHost.canonicalResourceType(resourceName),
      ('wasi:cli/terminal-output', 'terminal-output') =>
        cliHost.canonicalResourceType(resourceName),
      ('wasi:io/error', 'error') => errorHost.canonicalResourceType(
        resourceName,
      ),
      ('wasi:io/poll', 'pollable') => pollHost.canonicalResourceType(
        resourceName,
      ),
      ('wasi:io/streams', _) => streamsHost.canonicalResourceType(resourceName),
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
      _ => null,
    };
  }
}
