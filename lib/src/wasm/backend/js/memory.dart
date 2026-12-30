@JS()
library;

import 'dart:typed_data';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../../bindings.dart' as wasm;
import 'value_codec.dart' as codec;

class Memory implements wasm.Memory {
  Memory(wasm.MemoryDescriptor descriptor)
    : this.fromHost(
        JSMemory(_toHostMemoryDescriptor(descriptor)),
        descriptor.is64,
      );

  Memory.fromHost(this.host, this._is64);

  final bool _is64;

  final JSMemory host;

  @override
  ByteBuffer get buffer => host.buffer.toDart;

  @override
  int grow(int delta) =>
      codec.addressCount(host.grow(codec.address(delta, _is64)));
}

@JS('WebAssembly.Memory')
extension type JSMemory._(JSObject _) implements JSObject {
  external factory JSMemory(JSObject descriptor);

  external JSAny grow(JSAny delta);
  external JSArrayBuffer get buffer;
}

JSObject _toHostMemoryDescriptor(wasm.MemoryDescriptor descriptor) {
  final object = JSObject()
    ..['initial'] = codec.address(descriptor.initial, descriptor.is64);
  if (descriptor.is64) object['address'] = 'i64'.toJS;
  final maximum = descriptor.maximum;
  if (maximum != null) {
    object['maximum'] = codec.address(maximum, descriptor.is64);
  }
  final shared = descriptor.shared;
  if (shared != null) {
    object['shared'] = shared.toJS;
  }
  return object;
}
