@JS()
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import '../native/module.dart' as interpreter;
import '../native/instance.dart' as interpreter;
import '../../instance.dart' as wasm;
import '../../module.dart' as wasm;
import 'errors.dart' as js_errors;
import 'instance.dart' as js_instance;
import 'module.dart' as js_module;
import 'export_metadata.dart';

Future<wasm.Module> compile(ByteBuffer bytes) async {
  try {
    final metadata = js_module.snapshotExportMetadata(bytes);
    return js_module.Module.fromHost(
      await _jsCompile(bytes.toJS).toDart,
      metadata,
    );
  } catch (e, st) {
    js_errors.translateJsError(e, st);
  }
}

Future<wasm.Module> compileStreaming(Stream<List<int>> source) async {
  final metadata = ExportMetadataCollector();
  late final StreamSubscription<Uint8List> subscription;
  AsyncError? failure;

  void start(_JSReadableStreamController controller) {
    subscription = source
        .map(Uint8List.fromList)
        .listen(
          (bytes) {
            metadata.add(bytes);
            controller.enqueue(bytes.toJS);
            if (controller.desiredSize <= 0) subscription.pause();
          },
          onError: (Object error, StackTrace stack) {
            // A browser may replace the original error with a network failure.
            failure = AsyncError(error, stack);
            controller.error();
          },
          cancelOnError: true,
          onDone: () => controller.close(),
        );
  }

  final stream = JSReadableStream(
    JSObject()
      ..['start'] = start.toJS
      ..['pull'] = ((JSAny? _) => subscription.resume()).toJS
      ..['cancel'] = ((JSAny? _) => subscription.cancel().toJS).toJS,
  );
  final headers = JSObject()..['Content-Type'] = 'application/wasm'.toJS;
  final response = JSResponse(stream, JSObject()..['headers'] = headers);
  try {
    final host = await _jsCompileStreaming(response).toDart;
    return js_module.Module.fromHost(host, metadata.finish());
  } catch (error, stack) {
    if (failure case AsyncError(:final error, :final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
    js_errors.translateJsError(error, stack);
  } finally {
    await subscription.cancel();
  }
}

Future<wasm.Instance> instantiateModule(
  wasm.Module module, [
  wasm.Imports imports = const {},
]) async {
  if (module is interpreter.Module) {
    return interpreter.Instance(module, imports);
  }
  try {
    final asynchronous = js_instance.hasAsyncHostImports(module, imports);
    final jsInstance = await _jsInstantiateModule(
      (module as js_module.Module).host,
      js_instance.createImportObject(imports, asynchronous: asynchronous),
    ).toDart;
    return js_instance.Instance.fromHost(
      module,
      jsInstance,
      asynchronous: asynchronous,
    );
  } catch (e, st) {
    js_instance.translateAsyncError(e, st);
  }
}

bool validate(ByteBuffer bytes) => _jsValidate(bytes.toJS);

@JS('WebAssembly.compile')
external JSPromise<js_module.JSImportModule> _jsCompile(JSArrayBuffer bytes);

@JS('WebAssembly.compileStreaming')
external JSPromise<js_module.JSImportModule> _jsCompileStreaming(
  JSObject response,
);

@JS('WebAssembly.validate')
external bool _jsValidate(JSArrayBuffer bytes);

@JS('WebAssembly.instantiate')
external JSPromise<js_instance.JSImportInstance> _jsInstantiateModule(
  js_module.JSImportModule module, [
  JSObject? importObject,
]);

@JS('ReadableStream')
extension type JSReadableStream._(JSObject _) implements JSObject {
  external factory JSReadableStream([JSObject? underlyingSource]);
}

@JS('Response')
extension type JSResponse._(JSObject _) implements JSObject {
  external factory JSResponse(JSAny? body, [JSObject? init]);
}

extension type _JSReadableStreamController._(JSObject _) implements JSObject {
  external double get desiredSize;
  external void enqueue(JSAny? chunk);
  external void close();
  external void error([JSAny? reason]);
}
