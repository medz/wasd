import 'dart:typed_data';

import '../component/async_values.dart';
import '../component/canonical_host.dart';
import '../component/host.dart';
import '../component/resource_table.dart';
import '../wasm/instance.dart';
import '../wasm/memory.dart';
import '../wasm/module.dart';
import 'network.dart';
import 'preview1/socket.dart';
import 'preview2/component_host.dart';
import 'preview2/sockets.dart';
import 'preview3/cli.dart';
import 'preview3/component_host.dart';
import 'preview3/http.dart';
import 'preview3/sockets.dart';
import 'version.dart';
import 'preview1/common/wasi.dart' as backend;

export 'preview1/socket.dart'
    show
        WASIPreview1Socket,
        WASIPreview1SocketReceiveDataProvider,
        WASIPreview1SocketReceiveMessageProvider,
        WASIPreview1SocketSendHandler,
        WASIPreview1SocketSendMessageHandler;
export 'version.dart';

/// Handles a WASI Preview1 `proc_raise` signal.
///
/// The handler takes precedence over system delivery. Returning normally
/// reports success to the guest.
typedef WASIProcRaiseHandler = void Function(WASIProcessSignal signal);

/// Receives a byte chunk written by a WASI Preview1 stdout or stderr stream.
///
/// Output sinks run synchronously as part of `fd_write`. Each invocation
/// receives bytes detached from the guest's linear memory.
typedef WASIOutputSink = void Function(Uint8List bytes);

/// WASI Preview1 process signal values.
enum WASIProcessSignal {
  /// Reserved no-signal value.
  none(0),

  /// Hangup signal.
  hup(1),

  /// Interrupt signal.
  interrupt(2),

  /// Terminal quit signal.
  quit(3),

  /// Illegal instruction signal.
  ill(4),

  /// Trace or breakpoint trap signal.
  trap(5),

  /// Process abort signal.
  abrt(6),

  /// Bus error signal.
  bus(7),

  /// Floating point exception signal.
  fpe(8),

  /// Kill signal.
  kill(9),

  /// User-defined signal 1.
  usr1(10),

  /// Invalid memory reference signal.
  segv(11),

  /// User-defined signal 2.
  usr2(12),

  /// Broken pipe signal.
  pipe(13),

  /// Alarm clock signal.
  alrm(14),

  /// Termination signal.
  term(15),

  /// Child process state-change signal.
  chld(16),

  /// Continue signal.
  cont(17),

  /// Stop signal.
  stop(18),

  /// Terminal stop signal.
  tstp(19),

  /// Background read attempted signal.
  ttin(20),

  /// Background write attempted signal.
  ttou(21),

  /// Urgent socket data signal.
  urg(22),

  /// CPU time limit exceeded signal.
  xcpu(23),

  /// File size limit exceeded signal.
  xfsz(24),

  /// Virtual timer expired signal.
  vtalrm(25),

  /// Profiling timer expired signal.
  prof(26),

  /// Window size changed signal.
  winch(27),

  /// Pollable event signal.
  poll(28),

  /// Power failure signal.
  pwr(29),

  /// Bad system call signal.
  sys(30);

  const WASIProcessSignal(this.code);

  /// The WASI Preview1 integer code for this signal.
  final int code;

  /// Returns the signal for a WASI Preview1 integer [code].
  static WASIProcessSignal? fromPreview1Code(int code) {
    if (code < 0 || code >= values.length) {
      return null;
    }
    final signal = values[code];
    return signal.code == code ? signal : null;
  }
}

/// Minimal WASI runtime interface.
abstract interface class WASI {
  /// Creates a WASI runtime with the given options.
  ///
  /// Map a guest directory in [preopens] to `null` to keep it entirely
  /// in memory, even when a parent path maps to a host directory. Seed
  /// virtual files with [files] using their guest paths.
  ///
  /// Set [canMutatePreopens] to false to restrict all preopened directories
  /// and descriptors opened through them to read-only rights. The default
  /// preserves write access for existing Preview1 callers.
  ///
  /// [maxDescriptors] limits all live Preview1 descriptors, including stdio,
  /// preopens and supplied sockets. When full, path_open and sock_accept
  /// return MFILE without creating a file or consuming a queued connection.
  /// Omit it for no additional limit.
  ///
  /// `proc_raise` reports NOTCAPABLE by default. Supply [procRaiseHandler]
  /// to handle guest signals, or set [allowProcessSignals] to let the guest
  /// signal the host process directly on supported platforms.
  factory WASI({
    List<String> args = const [],
    Map<String, String> env = const {},
    Map<String, String?> preopens = const {},
    Map<String, Uint8List> files = const {},
    bool returnOnExit = true,
    int? maxDescriptors,
    bool canMutatePreopens = true,
    int stdin = 0,
    List<int> stdinData = const <int>[],
    int stdout = 1,
    int stderr = 2,
    Map<int, WASIPreview1Socket> sockets = const <int, WASIPreview1Socket>{},
    WASIOutputSink? stdoutSink,
    WASIOutputSink? stderrSink,
    WASIProcRaiseHandler? procRaiseHandler,
    bool allowProcessSignals = false,
    WASIVersion version = WASIVersion.preview1,
  }) {
    _requireSupportedVersion(version);
    return backend.WASI(
      args: args,
      env: env,
      preopens: preopens,
      files: files,
      returnOnExit: returnOnExit,
      stdin: stdin,
      stdinData: stdinData,
      stdout: stdout,
      stderr: stderr,
      sockets: sockets,
      stdoutSink: stdoutSink,
      stderrSink: stderrSink,
      procRaiseHandler: procRaiseHandler,
      allowProcessSignals: allowProcessSignals,
      maxDescriptors: maxDescriptors,
      canMutatePreopens: canMutatePreopens,
    );
  }

  /// Creates a WASI 0.2 / Preview2 component host.
  ///
  /// Command and HTTP proxy runners use the Dart interpreter on the VM,
  /// Node.js and browser JS. Host filesystem preopens require `dart:io`.
  ///
  /// [network] grants system sockets or outbound HTTP explicitly.
  /// [maxHandles] limits live handles across all imports and guest exports.
  static WASIPreview2ComponentHost preview2({
    Set<WASINetworkAccess> network = const {},
    int? maxHandles,
    List<String> args = const <String>[],
    Map<String, String> env = const <String, String>{},
    String? initialCwd,
    List<int> stdinData = const <int>[],
    Map<String, String> preopens = const <String, String>{},
    bool canMutatePreopens = false,
    bool? terminalStdin,
    bool? terminalStdout,
    bool? terminalStderr,
    WASIPreview2AddressResolver? resolveAddresses,
  }) {
    return WASIPreview2ComponentHost(
      componentHost: _componentHost(maxHandles),
      network: network,
      args: args,
      env: env,
      initialCwd: initialCwd,
      stdinData: stdinData,
      preopens: preopens,
      canMutatePreopens: canMutatePreopens,
      terminalStdin: terminalStdin,
      terminalStdout: terminalStdout,
      terminalStderr: terminalStderr,
      resolveAddresses: resolveAddresses,
    );
  }

  /// Creates a WASI 0.3 / Preview3 component host.
  ///
  /// Preview3 components use the async Component Model execution boundary.
  /// Standard Preview3 packages and the Preview2 adapter imports embedded by
  /// current toolchains share one component resource table.
  ///
  /// [network] grants system sockets or outbound HTTP explicitly.
  /// [maxHandles] limits live handles across all imports and guest exports.
  static WASIPreview3ComponentHost preview3({
    Set<WASINetworkAccess> network = const {},
    int? maxHandles,
    List<String> args = const <String>[],
    Map<String, String> env = const <String, String>{},
    String? initialCwd,
    List<int> stdinData = const <int>[],
    WASIComponentReadableStream<int>? stdin,
    WASIPreview3CliOutputHandler? stdout,
    WASIPreview3CliOutputHandler? stderr,
    Map<String, String> preopens = const <String, String>{},
    bool canMutatePreopens = false,
    bool? terminalStdin,
    bool? terminalStdout,
    bool? terminalStderr,
    WASIPreview3AddressResolver? resolveAddresses,
    WASIPreview3HttpBackend? handlerBackend,
  }) {
    return WASIPreview3ComponentHost(
      componentHost: _componentHost(maxHandles),
      network: network,
      args: args,
      env: env,
      initialCwd: initialCwd,
      stdinData: stdinData,
      stdin: stdin,
      stdout: stdout,
      stderr: stderr,
      preopens: preopens,
      canMutatePreopens: canMutatePreopens,
      terminalStdin: terminalStdin,
      terminalStdout: terminalStdout,
      terminalStderr: terminalStderr,
      resolveAddresses: resolveAddresses,
      handlerBackend: handlerBackend,
    );
  }

  /// The WASI import object to pass when instantiating a module.
  Imports get imports;

  /// Starts a WASI command module by invoking its `_start` export.
  ///
  /// Returns the exit code reported by the module.
  int start(Instance instance);

  /// Initializes a WASI reactor module by invoking its `_initialize` export.
  void initialize(Instance instance);

  /// Binds the WASI runtime to an instance's memory.
  ///
  /// Prefers the explicitly provided [memory]. Falls back to
  /// `instance.exports['memory']`. Throws if neither is available.
  ///
  /// [start] and [initialize] call this automatically when needed.
  void finalizeBindings(Instance instance, {Memory? memory});
}

void _requireSupportedVersion(WASIVersion version) {
  if (version == WASIVersion.preview1) {
    return;
  }
  throw UnsupportedError(
    '${_wasiVersionLabel(version)} requires a component-model WASI host. '
    'This runtime currently supports only WASI Preview1 host instantiation.',
  );
}

String _wasiVersionLabel(WASIVersion version) => switch (version) {
  WASIVersion.preview1 => 'WASI Preview1',
  WASIVersion.preview2 => 'WASI 0.2 / Preview2',
  WASIVersion.preview3 => 'WASI 0.3 / Preview3',
};

WASIComponentHost _componentHost(int? maxHandles) => WASIComponentHost(
  canonicalHost: WASIComponentCanonicalHost(
    table: WASIComponentResourceTable(maxHandles: maxHandles),
  ),
);
