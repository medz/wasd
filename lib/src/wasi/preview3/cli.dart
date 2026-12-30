import 'dart:async';
import 'dart:typed_data';

import '../../component/model.dart';
import '../../host/stdio.dart';
import '../component/cli.dart';
import '../exit.dart';
import '../../component/async_values.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';

/// WASI 0.3 `wasi:cli` host imports.
final class WASIPreview3CliHost {
  /// Creates a CLI host import provider.
  WASIPreview3CliHost({
    ComponentResourceTable? table,
    List<String> args = const <String>[],
    Map<String, String> env = const <String, String>{},
    this.initialCwd,
    List<int> stdinData = const <int>[],
    ComponentReadableStream<int>? stdin,
    WASIOutputSink? stdout,
    WASIOutputSink? stderr,
    bool terminalStdin = false,
    bool terminalStdout = false,
    bool terminalStderr = false,
  }) : table = table ?? ComponentResourceTable(),
       args = List<String>.unmodifiable(args),
       env = Map<String, String>.unmodifiable(env),
       stdinData = Uint8List.fromList(stdinData),
       _stdin = stdin,
       _stdoutHandler = stdout,
       _stderrHandler = stderr,
       _terminalStdin = terminalStdin,
       _terminalStdout = terminalStdout,
       _terminalStderr = terminalStderr;

  /// Shared component resource table backing terminal handles.
  final ComponentResourceTable table;

  /// Program arguments returned by `get-arguments`.
  final List<String> args;

  /// Environment pairs returned by `get-environment`.
  final Map<String, String> env;

  /// Initial current working directory returned by `get-initial-cwd`.
  final String? initialCwd;

  /// Bytes served by `stdin.read-via-stream`.
  final Uint8List stdinData;

  final ComponentReadableStream<int>? _stdin;
  final WASIOutputSink? _stdoutHandler;
  final WASIOutputSink? _stderrHandler;
  final bool _terminalStdin;
  final bool _terminalStdout;
  final bool _terminalStderr;
  var _stdinTaken = false;
  final BytesBuilder _stdoutBytes = BytesBuilder(copy: false);
  final BytesBuilder _stderrBytes = BytesBuilder(copy: false);

  late final _terminalInputType = table.defineType<WASITerminalInput>(
    'wasi:cli/terminal-input@0.3.0.terminal-input',
  );
  late final _terminalOutputType = table.defineType<WASITerminalOutput>(
    'wasi:cli/terminal-output@0.3.0.terminal-output',
  );

  /// Bytes written to stdout by the guest.
  Uint8List get stdoutBytes => _stdoutBytes.toBytes();

  /// Bytes written to stderr by the guest.
  Uint8List get stderrBytes => _stderrBytes.toBytes();

  /// Import callbacks keyed by canonical WIT adapter names.
  late final Map<String, WitAdapterCallback> imports =
      Map<String, WitAdapterCallback>.unmodifiable({
        ...CliEnvironment(args, env, initialCwd).imports('0.3.0'),
        'wasi:cli/exit@0.3.0.exit-with-code': (args) =>
            throw WASIExit(cliExitCode(args.single)),
        'wasi:cli/stdin@0.3.0.read-via-stream': (_) => _readStdinViaStream(),
        'wasi:cli/stdout@0.3.0.write-via-stream': (args) =>
            _writeViaStream(args.single, name: 'stdout', output: writeStdout),
        'wasi:cli/stderr@0.3.0.write-via-stream': (args) =>
            _writeViaStream(args.single, name: 'stderr', output: writeStderr),
        'wasi:cli/terminal-stdin@0.3.0.get-terminal-stdin': (_) =>
            optionalTerminalHandle(_newTerminalInputHandle()),
        'wasi:cli/terminal-stdout@0.3.0.get-terminal-stdout': (_) =>
            optionalTerminalHandle(_newTerminalOutputHandle(_terminalStdout)),
        'wasi:cli/terminal-stderr@0.3.0.get-terminal-stderr': (_) =>
            optionalTerminalHandle(_newTerminalOutputHandle(_terminalStderr)),
      });

  int? _newTerminalInputHandle() {
    return !_terminalStdin
        ? null
        : table.insert<WASITerminalInput>(
            _terminalInputType,
            const WASITerminalInput(),
          );
  }

  int? _newTerminalOutputHandle(bool enabled) {
    return !enabled
        ? null
        : table.insert<WASITerminalOutput>(
            _terminalOutputType,
            const WASITerminalOutput(),
          );
  }

  List<Object?> _readStdinViaStream() {
    final provided = _stdinTaken ? null : _stdin;
    late final ComponentReadableStream<int> readable;
    if (provided != null) {
      _stdinTaken = true;
      readable = provided;
    } else {
      final stream = ComponentStream<int>('stdin');
      if (_stdin == null && stdinData.isNotEmpty) {
        stream.writable.writeAll(stdinData);
      }
      stream.writable.close();
      readable = stream.readable;
    }
    final result = ComponentFuture<ComponentValueData>('stdin-result');
    result.writable.complete(_unitOk());
    return <Object?>[readable, result];
  }

  ComponentFuture<ComponentValueData> _writeViaStream(
    Object? streamValue, {
    required String name,
    required WASIOutputSink output,
  }) {
    final stream = switch (streamValue) {
      ComponentReadableStream<Object?>() => streamValue,
      ComponentStream<Object?>() => streamValue.readable,
      _ => throw StateError(
        'Expected a readable WASI component byte stream, got $streamValue.',
      ),
    };
    final result = ComponentFuture<ComponentValueData>('$name-result');
    unawaited(_drainOutput(stream, output, result));
    return result;
  }

  Future<void> _drainOutput(
    ComponentReadableStream<Object?> stream,
    WASIOutputSink output,
    ComponentFuture<ComponentValueData> result,
  ) async {
    try {
      try {
        while (true) {
          final chunk = await stream.readWhenAvailable(8192);
          if (chunk.isEmpty) {
            break;
          }
          final bytes = Uint8List.fromList(chunk.cast<int>());
          output(bytes);
        }
      } on ComponentAsyncEndpointStateError catch (error) {
        if (error.failure != ComponentAsyncEndpointFailure.dropped) {
          rethrow;
        }
      }
      if (result.writable.canComplete) {
        result.writable.complete(_unitOk());
      }
    } catch (_) {
      if (result.writable.canComplete) {
        result.writable.complete(_errorCode('io'));
      }
    }
  }
}

ComponentValueData _unitOk() {
  return ComponentValueData(
    kind: ComponentValueDataKind.result,
    rawBytes: Uint8List(0),
    index: 0,
    label: 'ok',
    isOk: true,
  );
}

ComponentValueData _errorCode(String label) {
  return ComponentValueData(
    kind: ComponentValueDataKind.result,
    rawBytes: Uint8List(0),
    index: 1,
    label: 'error',
    isOk: false,
    associatedValue: ComponentValueData(
      kind: ComponentValueDataKind.enumeration,
      rawBytes: Uint8List(0),
      index: switch (label) {
        'illegal-byte-sequence' => 1,
        'pipe' => 2,
        _ => 0,
      },
      label: label,
    ),
  );
}

/// Internal canonical ABI access to this host's resource identities.
extension WASIPreview3CliResourceTypes on WASIPreview3CliHost {
  /// Returns the actual nominal type owned by this host.
  ComponentResourceType<Object>? canonicalResourceType(String resourceName) =>
      switch (resourceName) {
        'terminal-input' => _terminalInputType,
        'terminal-output' => _terminalOutputType,
        _ => null,
      };
}

/// Shares process state with other CLI adapters used by the same guest.
extension Preview3Process on WASIPreview3CliHost {
  /// Whether stdin is a terminal.
  bool get isStdinTerminal => _terminalStdin;

  /// Whether stdout is a terminal.
  bool get isStdoutTerminal => _terminalStdout;

  /// Whether stderr is a terminal.
  bool get isStderrTerminal => _terminalStderr;

  /// Records and forwards an output chunk once.
  void writeStdout(Uint8List bytes) {
    _stdoutBytes.add(bytes);
    _stdoutHandler?.call(bytes);
  }

  /// Records and forwards an error chunk once.
  void writeStderr(Uint8List bytes) {
    _stderrBytes.add(bytes);
    _stderrHandler?.call(bytes);
  }
}
