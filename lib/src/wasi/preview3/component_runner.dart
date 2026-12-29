import '../../component/native_runtime.dart';
import '../../component/model.dart';
import '../../wasm/store.dart';
import '../component/versions.dart';
import '../component_runner.dart';
import 'component_host.dart';
import 'http.dart';

/// Binds the standard Preview3 imports and resource identities.
ComponentRuntime preview3Runtime({
  required WasmComponent component,
  WasmStore? store,
  required WASIPreview3ComponentHost host,
}) => versionedRuntime(
  component: component,
  host: host.versionedHost,
  store: store,
  imports: host.standardImports,
  resourceType: host.canonicalResourceType,
  mode: ComponentImportMode.synchronousStart,
);

/// Result returned after executing a WASI Preview3 command component.
final class WASIPreview3CommandResult {
  /// Creates a command execution result.
  const WASIPreview3CommandResult({required this.exitCode});

  /// Process-style exit code. `0` means success.
  final int exitCode;
}

/// Executes WASI Preview3 `wasi:cli/command` components on the native backend.
final class WASIPreview3CommandRunner {
  /// Creates a command runner over [host].
  const WASIPreview3CommandRunner(this.host, {this.store});

  /// Preview3 host used for standard WASI imports and canonical state.
  final WASIPreview3ComponentHost host;

  /// Budget shared by all Core modules and executions of this runner.
  final WasmStore? store;

  /// Instantiates [component] and invokes its exported async `wasi:cli/run`.
  Future<WASIPreview3CommandResult> run(WasmComponent component) async {
    final runtime = preview3Runtime(
      component: component,
      host: host,
      store: store,
    );
    try {
      final exitCode = await runComponentCommand(runtime, preview3Versions);
      return WASIPreview3CommandResult(exitCode: exitCode);
    } on WasmComponentExecutionException catch (error, stack) {
      Error.throwWithStackTrace(
        WASIPreview3ComponentExecutionException(error.message),
        stack,
      );
    }
  }
}

/// Executes WASI Preview3 `wasi:http/service` components on the native backend.
final class WASIPreview3ServiceRunner {
  /// Creates an HTTP service runner over [host].
  WASIPreview3ServiceRunner(this.host, {this.store});

  /// Preview3 host used for standard WASI imports and canonical state.
  final WASIPreview3ComponentHost host;

  /// Budget shared by all Core modules and executions of this runner.
  final WasmStore? store;

  WasmComponent? _component;
  ComponentRuntime? _runtime;
  final _runtimes = <ComponentRuntime>[];
  bool _disposed = false;

  /// Instantiates [component] and invokes its exported async HTTP handler for
  /// [request].
  Future<WASIPreview3HttpResult<WASIPreview3HttpResponse>> handle(
    WasmComponent component,
    WASIPreview3HttpRequest request,
  ) async {
    if (_disposed) throw StateError('Preview3 service runner is disposed.');
    try {
      if (!identical(_component, component)) {
        _component = component;
        _runtime = preview3Runtime(
          component: component,
          host: host,
          store: store,
        );
        _runtimes.add(_runtime!);
      }
      final runtime = _runtime!;
      return await host.componentHost.table.runScoped(() async {
        await runtime.initialize();
        final requestHandle = host.httpHost.insertRequest(request);
        final result = await invokeWorld(
          runtime,
          'wasi:http/handler',
          'handle',
          preview3Versions,
          [requestHandle],
        );
        if (result is! WasmComponentValueData ||
            result.kind != WasmComponentValueDataKind.result) {
          throw WasmComponentExecutionException(
            'wasi:http/handler.handle returned an invalid result.',
          );
        }
        if (!componentResultIsOk(result)) {
          return WASIPreview3HttpResult<WASIPreview3HttpResponse>.error(
            _preview3HttpErrorCode(result.payload),
          );
        }
        return WASIPreview3HttpResult<WASIPreview3HttpResponse>.ok(
          host.httpHost.takeResponse(
            _componentResourceHandle(result.payload),
            retainResourceScope: true,
          ),
        );
      });
    } on ComponentCommandExit {
      return const WASIPreview3HttpResult<WASIPreview3HttpResponse>.error(
        'internal-error',
      );
    } on WasmComponentExecutionException catch (error, stack) {
      Error.throwWithStackTrace(
        WASIPreview3ComponentExecutionException(error.message),
        stack,
      );
    }
  }

  /// Observes guest bodies after response streams have been consumed.
  Future<void> settle() async {
    final snapshot = _runtimes.toList(growable: false);
    await Future.wait(
      snapshot.map((runtime) async {
        await runtime.settle();
        if (!identical(runtime, _runtime)) {
          await runtime.dispose();
          _runtimes.remove(runtime);
        }
      }),
      eagerError: true,
    );
  }

  /// Aborts all retained component instances, including replaced handlers.
  Future<void> dispose() async {
    _disposed = true;
    try {
      await Future.wait(_runtimes.map((runtime) => runtime.dispose()));
    } finally {
      _runtimes.clear();
      _runtime = null;
      _component = null;
    }
  }
}

int _componentResourceHandle(Object? value) {
  return switch (value) {
    int() when value >= 0 && value <= 0xffffffff => value,
    BigInt() when value >= BigInt.zero && value <= BigInt.from(0xffffffff) =>
      value.toInt(),
    WasmComponentValueData(kind: WasmComponentValueDataKind.integer) =>
      _componentResourceHandle(value.integer),
    _ => throw WasmComponentExecutionException(
      'wasi:http/handler.handle returned an invalid response resource.',
    ),
  };
}

String _preview3HttpErrorCode(Object? value) {
  if (value is WasmComponentValueData &&
      value.kind == WasmComponentValueDataKind.variant) {
    return value.label ?? 'internal-error';
  }
  throw const WasmComponentExecutionException(
    'wasi:http/handler.handle returned an invalid error-code.',
  );
}

/// Thrown when a Preview3 component cannot be linked or executed.
final class WASIPreview3ComponentExecutionException
    extends WasmComponentExecutionException {
  /// Creates an execution exception with [message].
  const WASIPreview3ComponentExecutionException(super.message);
}
