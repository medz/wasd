import 'dart:js_interop';
import 'dart:typed_data';

import 'runtime_environment.dart';

Future<Uint8List> readFixture(String path) async {
  if (isNodeJsRuntime) {
    return _require('node:fs'.toJS).readFileSync(path.toJS).toDart;
  }
  final response = await _fetch(
    Uri.base.resolve('../$path').toString().toJS,
  ).toDart;
  if (!response.ok) {
    throw StateError('Could not read $path (HTTP ${response.status}).');
  }
  return (await response.arrayBuffer().toDart).toDart.asUint8List();
}

@JS('require')
external _FileSystem _require(JSString module);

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
