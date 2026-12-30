import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import 'node.dart';

final _crypto =
    nodeBuiltin('node:crypto')?.getProperty<JSObject?>('webcrypto'.toJS) ??
    globalContext.getProperty<JSObject?>('crypto'.toJS) ??
    (throw UnsupportedError('Web Crypto is unavailable in this runtime.'));

/// Fills the requested range without exceeding the Web Crypto quota.
void fillSecureRandom(Uint8List bytes) {
  const quota = 65536;
  for (var offset = 0; offset < bytes.length; offset += quota) {
    final end = math.min(offset + quota, bytes.length);
    final chunk = Uint8List.sublistView(bytes, offset, end);
    final array = chunk.toJS;
    _crypto.callMethod<JSAny?>('getRandomValues'.toJS, array);
    // dart2wasm clones Dart-owned typed arrays when crossing into JS.
    final filled = array.toDart;
    if (!identical(chunk, filled)) chunk.setAll(0, filled);
  }
}
