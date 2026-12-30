import 'dart:typed_data';

import '../component/cli.dart';
import '../component/versions.dart';
import '../exit.dart';
import 'poll.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import 'io.dart';

/// WASI 0.2 `wasi:cli` host imports.
final class WASIPreview2CliHost {
  /// Creates a CLI host import provider.
  WASIPreview2CliHost({
    WASIPreview2StreamsHost? streamsHost,
    List<String> args = const <String>[],
    Map<String, String> env = const <String, String>{},
    this.initialCwd,
    List<int> stdinData = const <int>[],
    WASIPreview2InputStream? stdin,
    WASIPreview2OutputStream? stdout,
    WASIPreview2OutputStream? stderr,
    bool terminalStdin = false,
    bool terminalStdout = false,
    bool terminalStderr = false,
  }) : streamsHost = streamsHost ?? WASIPreview2StreamsHost(),
       args = List<String>.unmodifiable(args),
       env = Map<String, String>.unmodifiable(env),
       stdinData = Uint8List.fromList(stdinData),
       _stdin = stdin,
       _stdout = stdout,
       _stderr = stderr,
       _terminalStdin = terminalStdin,
       _terminalStdout = terminalStdout,
       _terminalStderr = terminalStderr;

  /// Shared Preview2 streams host backing stdin, stdout, and stderr handles.
  final WASIPreview2StreamsHost streamsHost;

  /// Program arguments returned by `get-arguments`.
  final List<String> args;

  /// Environment pairs returned by `get-environment`.
  final Map<String, String> env;

  /// Initial current working directory returned by `initial-cwd`.
  final String? initialCwd;

  /// Bytes served by `stdin.get-stdin` when no custom stdin stream is passed.
  final Uint8List stdinData;

  final WASIPreview2InputStream? _stdin;
  final WASIPreview2OutputStream? _stdout;
  final WASIPreview2OutputStream? _stderr;
  final bool _terminalStdin;
  final bool _terminalStdout;
  final bool _terminalStderr;

  /// Whether stdin is configured as a terminal.
  bool get isStdinTerminal => _terminalStdin;

  /// Whether stdout is configured as a terminal.
  bool get isStdoutTerminal => _terminalStdout;

  /// Whether stderr is configured as a terminal.
  bool get isStderrTerminal => _terminalStderr;

  late final WASIPreview2InputStream _stdinStream =
      _stdin ?? WASIPreview2InputStream(bytes: stdinData, closed: true);
  late final WASIPreview2OutputStream _stdoutStream =
      _stdout ?? WASIPreview2OutputStream();
  late final WASIPreview2OutputStream _stderrStream =
      _stderr ?? WASIPreview2OutputStream();

  late final _terminalInputType = streamsHost.table
      .defineType<WASITerminalInput>(
        'wasi:cli/terminal-input@0.2.0.terminal-input',
      );
  late final _terminalOutputType = streamsHost.table
      .defineType<WASITerminalOutput>(
        'wasi:cli/terminal-output@0.2.0.terminal-output',
      );

  /// Host-owned `input-stream` anchor used for stdin diagnostics.
  late final int stdinHandle = streamsHost.insertPersistentInputStream(
    _stdinStream,
  );

  /// Host-owned `output-stream` anchor used for stdout diagnostics.
  late final int stdoutHandle = streamsHost.insertPersistentOutputStream(
    _stdoutStream,
  );

  /// Host-owned `output-stream` anchor used for stderr diagnostics.
  late final int stderrHandle = streamsHost.insertPersistentOutputStream(
    _stderrStream,
  );

  /// Owned `terminal-input` handle returned when stdin is a terminal.
  late final int? terminalStdinHandle = _terminalStdin
      ? streamsHost.table.insertPersistent<WASITerminalInput>(
          _terminalInputType,
          const WASITerminalInput(),
        )
      : null;

  /// Owned `terminal-output` handle returned when stdout is a terminal.
  late final int? terminalStdoutHandle = _terminalStdout
      ? streamsHost.table.insertPersistent<WASITerminalOutput>(
          _terminalOutputType,
          const WASITerminalOutput(),
        )
      : null;

  /// Owned `terminal-output` handle returned when stderr is a terminal.
  late final int? terminalStderrHandle = _terminalStderr
      ? streamsHost.table.insertPersistent<WASITerminalOutput>(
          _terminalOutputType,
          const WASITerminalOutput(),
        )
      : null;

  /// Host stdout stream state.
  WASIPreview2OutputStream get stdoutStream => _stdoutStream;

  /// Host stderr stream state.
  WASIPreview2OutputStream get stderrStream => _stderrStream;

  /// Bytes written to stdout through the returned output-stream.
  Uint8List get stdoutBytes => Uint8List.fromList(stdoutStream.bytes);

  /// Bytes written to stderr through the returned output-stream.
  Uint8List get stderrBytes => Uint8List.fromList(stderrStream.bytes);

  /// Import callbacks keyed by canonical WIT adapter names.
  late final Map<String, WitAdapterCallback> imports =
      Map<String, WitAdapterCallback>.unmodifiable({
        ...CliEnvironment(args, env, initialCwd).imports('0.2.0'),
        'wasi:cli/exit@0.2.12.exit-with-code': (args) =>
            throw WASIExit(cliExitCode(args.single)),
        'wasi:cli/stdin@0.2.0.get-stdin': (_) =>
            streamsHost.insertInputStream(_stdinStream),
        'wasi:cli/stdout@0.2.0.get-stdout': (_) =>
            streamsHost.insertOutputStream(_stdoutStream),
        'wasi:cli/stderr@0.2.0.get-stderr': (_) =>
            streamsHost.insertOutputStream(_stderrStream),
        'wasi:cli/terminal-stdin@0.2.0.get-terminal-stdin': (_) =>
            optionalTerminalHandle(_newTerminalInputHandle()),
        'wasi:cli/terminal-stdout@0.2.0.get-terminal-stdout': (_) =>
            optionalTerminalHandle(_newTerminalOutputHandle(_terminalStdout)),
        'wasi:cli/terminal-stderr@0.2.0.get-terminal-stderr': (_) =>
            optionalTerminalHandle(_newTerminalOutputHandle(_terminalStderr)),
      });

  int? _newTerminalInputHandle() {
    return !_terminalStdin
        ? null
        : streamsHost.table.insert<WASITerminalInput>(
            _terminalInputType,
            const WASITerminalInput(),
          );
  }

  int? _newTerminalOutputHandle(bool enabled) {
    return !enabled
        ? null
        : streamsHost.table.insert<WASITerminalOutput>(
            _terminalOutputType,
            const WASITerminalOutput(),
          );
  }
}

/// The synchronous process imports used by CLI adapters in mixed components.
extension Preview2Stdio on WASIPreview2CliHost {
  /// Includes the three I/O interfaces referenced by the CLI package.
  Map<String, WitAdapterCallback> get stdioImports => {
    ...streamsHost.errorHost.imports,
    ...streamsHost.pollHost.imports,
    ...streamsHost.imports,
    ...imports,
  };

  /// Resolves only CLI and I/O resource names at supported versions.
  ComponentResourceType<Object>? stdioResourceType(
    String interfaceName,
    String resourceName,
  ) {
    final separator = interfaceName.lastIndexOf('@');
    if (separator < 0 ||
        !preview2Versions.contains(interfaceName.substring(separator + 1))) {
      return null;
    }
    return switch ((interfaceName.substring(0, separator), resourceName)) {
      ('wasi:cli/terminal-input', 'terminal-input') => canonicalResourceType(
        resourceName,
      ),
      ('wasi:cli/terminal-output', 'terminal-output') => canonicalResourceType(
        resourceName,
      ),
      ('wasi:io/error', 'error') => streamsHost.errorHost.canonicalResourceType(
        resourceName,
      ),
      ('wasi:io/poll', 'pollable') =>
        streamsHost.pollHost.canonicalResourceType(resourceName),
      ('wasi:io/streams', _) => streamsHost.canonicalResourceType(resourceName),
      _ => null,
    };
  }
}

/// Internal canonical ABI access to this host's resource identities.
extension WASIPreview2CliResourceTypes on WASIPreview2CliHost {
  /// Returns the actual nominal type owned by this host.
  ComponentResourceType<Object>? canonicalResourceType(String resourceName) =>
      switch (resourceName) {
        'terminal-input' => _terminalInputType,
        'terminal-output' => _terminalOutputType,
        _ => null,
      };
}
