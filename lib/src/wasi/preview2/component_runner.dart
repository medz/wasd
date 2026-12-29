import '../../component/native_runtime.dart';
import '../../component/model.dart';
import '../../wasm/store.dart';
import '../component_runner.dart';
import 'component_host.dart';
import 'http.dart';

final _versions = [for (var patch = 12; patch >= 0; patch--) '0.2.$patch'];

/// Binds the standard Preview2 imports and resource identities.
ComponentRuntime preview2Runtime({
  required WasmComponent component,
  WasmStore? store,
  required WASIPreview2ComponentHost host,
}) => versionedRuntime(
  component: component,
  host: host.versionedHost,
  store: store,
  imports: host.standardImports,
  resourceType: host.canonicalResourceType,
  mode: ComponentImportMode.synchronous,
);

/// Result returned after executing a WASI Preview2 command component.
final class WASIPreview2CommandResult {
  /// Creates a command execution result.
  const WASIPreview2CommandResult({required this.exitCode});

  /// Process-style exit code. `0` means success.
  final int exitCode;
}

/// Executes WASI Preview2 `wasi:cli/command` components on the native backend.
final class WASIPreview2CommandRunner {
  /// Creates a command runner over [host].
  const WASIPreview2CommandRunner(this.host, {this.store});

  /// Preview2 host used for standard WASI imports and canonical state.
  final WASIPreview2ComponentHost host;

  /// Budget shared by all Core modules and executions of this runner.
  final WasmStore? store;

  /// Instantiates [component] and invokes its exported `wasi:cli/run`.
  Future<WASIPreview2CommandResult> run(WasmComponent component) async {
    final runtime = preview2Runtime(
      component: component,
      host: host,
      store: store,
    );
    try {
      final exitCode = await runComponentCommand(runtime, _versions);
      return WASIPreview2CommandResult(exitCode: exitCode);
    } on WasmComponentExecutionException catch (error, stack) {
      Error.throwWithStackTrace(
        WASIPreview2ComponentExecutionException(error.message),
        stack,
      );
    }
  }
}

/// Executes WASI Preview2 `wasi:http/proxy` components on the native backend.
final class WASIPreview2ProxyRunner {
  /// Creates a proxy runner over [host].
  const WASIPreview2ProxyRunner(this.host, {this.store});

  /// Preview2 host used for standard WASI imports and canonical state.
  final WASIPreview2ComponentHost host;

  /// Budget shared by all Core modules and executions of this runner.
  final WasmStore? store;

  /// Instantiates [component] and invokes its synchronous incoming handler.
  Future<WASIPreview2HttpResponseOutparam> handle(
    WasmComponent component,
    WASIPreview2HttpIncomingRequest request,
  ) async {
    final runtime = preview2Runtime(
      component: component,
      host: host,
      store: store,
    );
    try {
      return await host.componentHost.table.runScoped(() async {
        await runtime.initialize();
        final responseOutparam = WASIPreview2HttpResponseOutparam();
        final requestHandle = host.httpHost.insertIncomingRequest(request);
        final responseOutparamHandle = host.httpHost.insertResponseOutparam(
          responseOutparam,
        );
        final result = await invokeWorld(
          runtime,
          'wasi:http/incoming-handler',
          'handle',
          _versions,
          [requestHandle, responseOutparamHandle],
        );
        if (result != null) {
          throw WasmComponentExecutionException(
            'wasi:http/incoming-handler.handle returned an unexpected value.',
          );
        }
        if (responseOutparam.response == null) {
          throw const WasmComponentExecutionException(
            'wasi:http/incoming-handler.handle did not set the response outparam.',
          );
        }
        return responseOutparam;
      });
    } on WasmComponentExecutionException catch (error, stack) {
      Error.throwWithStackTrace(
        WASIPreview2ComponentExecutionException(error.message),
        stack,
      );
    } finally {
      await runtime.dispose();
    }
  }
}

/// Thrown when a Preview2 component cannot be linked or executed.
final class WASIPreview2ComponentExecutionException
    extends WasmComponentExecutionException {
  /// Creates an execution exception with [message].
  const WASIPreview2ComponentExecutionException(super.message);
}
