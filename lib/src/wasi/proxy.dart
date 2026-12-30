import '../component/native_runtime.dart';
import '../component/model.dart';
import '../wasm/store.dart';
import 'component/versions.dart';
import 'component_runner.dart';
import 'preview2/component_host.dart';
import 'preview2/http.dart';

/// Executes WASI Preview2 `wasi:http/proxy` components in the interpreter.
final class WASIPreview2ProxyRunner {
  /// Creates a proxy runner over [host].
  const WASIPreview2ProxyRunner(this.host, {this.store});

  /// Preview2 host used for standard WASI imports and canonical state.
  final WASIPreview2ComponentHost host;

  /// Budget shared by all Core modules and executions of this runner.
  final WasmStore? store;

  /// Instantiates [component] and invokes its synchronous incoming handler.
  Future<WASIPreview2HttpResponseOutparam> handle(
    Component component,
    WASIPreview2HttpIncomingRequest request,
  ) async {
    final runtime = linkComponent(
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
          preview2Versions,
          [requestHandle, responseOutparamHandle],
        );
        if (result != null) {
          throw ComponentExecutionException(
            'wasi:http/incoming-handler.handle returned an unexpected value.',
          );
        }
        if (responseOutparam.response == null) {
          throw const ComponentExecutionException(
            'wasi:http/incoming-handler.handle did not set the response outparam.',
          );
        }
        return responseOutparam;
      });
    } finally {
      await runtime.dispose();
    }
  }
}
