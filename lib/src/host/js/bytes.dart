import 'dart:js_interop';
import 'dart:typed_data';

/// dart2wasm can clone Dart-owned buffers when exposing them to JavaScript.
/// For a short read, only the reported prefix belongs to the host.
void copyBack(Uint8List target, JSUint8Array bytes, int count) {
  final filled = bytes.toDart;
  if (!identical(filled, target)) target.setRange(0, count, filled);
}
