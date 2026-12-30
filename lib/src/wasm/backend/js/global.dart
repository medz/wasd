@JS()
library;

import 'dart:js_interop';

import '../../global.dart' as wasm;
import '../../module.dart' show WasmFunction;
import '../../value.dart';
import 'value_codec.dart' as codec;

wasm.Global fromHost(JSGlobal host, String signature) => switch (signature) {
  '7f' => Global<Int32, int>.fromHost(host, ValueKind.i32),
  '7e' => Global<Int64, BigInt>.fromHost(host, ValueKind.i64),
  '7d' => Global<Float32, double>.fromHost(host, ValueKind.f32),
  '7c' => Global<Float64, double>.fromHost(host, ValueKind.f64),
  '70' => Global<FuncRef, WasmFunction?>.fromHost(host, ValueKind.funcref),
  _ => Global<ExternRef, Object?>.fromHost(host, ValueKind.externref),
};

class Global<T extends Value<T, V>, V extends Object?>
    implements wasm.Global<T, V> {
  Global(wasm.GlobalDescriptor<T, V> descriptor, V value)
    : _kind = descriptor.value,
      host = JSGlobal(
        JSGlobalDescriptor(
          value: (descriptor.value.alias ?? descriptor.value.name).toJS,
          mutable: descriptor.mutable,
        ),
        codec.encodeRef(descriptor.value, value),
      );

  Global.fromHost(this.host, this._kind);

  final JSGlobal host;
  final ValueKind<T, V> _kind;

  @override
  V get value => codec.decodeRef(_kind, host.value);

  @override
  set value(V value) {
    host.value = codec.encodeRef(_kind, value);
  }
}

extension type JSGlobalDescriptor._(JSObject _) implements JSObject {
  external factory JSGlobalDescriptor({required JSString value, bool mutable});
}

@JS('WebAssembly.Global')
extension type JSGlobal._(JSObject _) implements JSObject {
  external factory JSGlobal(JSGlobalDescriptor descriptor, [JSAny? value]);

  external JSAny? get value;
  external set value(JSAny? value);
}
