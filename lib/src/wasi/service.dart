import '../component/native_runtime.dart';
import '../component/model.dart';
import '../wasm/store.dart';
import 'component/versions.dart';
import 'component_runner.dart';
import 'exit.dart';
import 'component/cli.dart';
import 'preview3/component_host.dart';
import 'preview3/http.dart';

/// Executes WASI Preview3 `wasi:http/service` components in the interpreter.
final class WASIPreview3ServiceRunner {
  /// Creates an HTTP service runner over [host].
  WASIPreview3ServiceRunner(this.host, {this.store});

  /// Preview3 host used for standard WASI imports and canonical state.
  final WASIPreview3ComponentHost host;

  /// Budget shared by all Core modules and executions of this runner.
  final WasmStore? store;

  Component? _component;
  LinkedComponent? _runtime;
  final _runtimes = <LinkedComponent>[];
  bool _disposed = false;

  /// Instantiates [component] and invokes its exported async HTTP handler for
  /// [request].
  Future<WASIPreview3HttpResult<WASIPreview3HttpResponse>> handle(
    Component component,
    WASIPreview3HttpRequest request,
  ) async {
    if (_disposed) throw StateError('Preview3 service runner is disposed.');
    try {
      if (!identical(_component, component)) {
        _component = component;
        _runtime = linkComponent(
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
        if (result is! ComponentValueData ||
            result.kind != ComponentValueDataKind.result) {
          throw ComponentExecutionException(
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
    } on WASIExit {
      return const WASIPreview3HttpResult<WASIPreview3HttpResponse>.error(
        'internal-error',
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
    ComponentValueData(kind: ComponentValueDataKind.integer) =>
      _componentResourceHandle(value.integer),
    _ => throw ComponentExecutionException(
      'wasi:http/handler.handle returned an invalid response resource.',
    ),
  };
}

String _preview3HttpErrorCode(Object? value) {
  if (value is ComponentValueData &&
      value.kind == ComponentValueDataKind.variant) {
    return value.label ?? 'internal-error';
  }
  throw const ComponentExecutionException(
    'wasi:http/handler.handle returned an invalid error-code.',
  );
}
