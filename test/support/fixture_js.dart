import 'dart:js_interop';
import 'dart:typed_data';

import 'runtime_environment.dart';

Future<Uint8List> readFixture(String path) async {
  if (isNodeJsRuntime) {
    final bytes = _builtin('node:fs'.toJS).readFileSync(path.toJS).toDart;
    // Small Node Buffers may occupy a slice of a larger pooled allocation.
    return bytes.length == bytes.buffer.lengthInBytes
        ? bytes
        : Uint8List.fromList(bytes);
  }
  final response = await _fetch(
    Uri.base.resolve('../$path').toString().toJS,
  ).toDart;
  if (!response.ok) {
    throw StateError('Could not read $path (HTTP ${response.status}).');
  }
  return (await response.arrayBuffer().toDart).toDart.asUint8List();
}

@JS('process.getBuiltinModule')
external _FileSystem _builtin(JSString module);

extension type _FileSystem(JSObject _) implements JSObject {
  external JSUint8Array readFileSync(JSString path);
}

@JS('fetch')
external JSPromise<_Response> _fetch(JSString url);

extension type _Response(JSObject _) implements JSObject {
  external bool get ok;
  external int get status;
  external JSPromise<JSArrayBuffer> arrayBuffer();
}
