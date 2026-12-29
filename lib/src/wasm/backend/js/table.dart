@JS()
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../../table.dart' as wasm;
import '../../value.dart';
import 'value_codec.dart' as codec;

class Table<T extends Value<T, V>, V extends Object?>
    implements wasm.Table<T, V> {
  Table(wasm.TableDescriptor<T, V> descriptor, [V? value])
    : _kind = descriptor.element.value,
      _is64 = descriptor.is64,
      host = createHost(
        descriptor,
        value == null ? null : codec.encodeRef(descriptor.element.value, value),
      );

  Table.fromHost(this.host, this._kind)
    : _is64 = host.length.typeofEquals('bigint');

  final ValueKind<T, V> _kind;
  final bool _is64;
  final JSTable host;

  @override
  int get length => codec.addressCount(host.length);

  @override
  V? get(int index) =>
      decodeReference(host.get(codec.address(index, _is64))) as V?;

  @override
  void set(int index, V? value) {
    host.set(
      codec.address(index, _is64),
      value == null ? null : codec.encodeRef(_kind, value),
    );
  }

  @override
  int grow(int delta, [V? value]) {
    final count = codec.address(delta, _is64);
    return codec.addressCount(
      value == null
          ? host.grow(count)
          : host.grow(count, codec.encodeRef(_kind, value)),
    );
  }
}

Object? decodeReference(JSAny? value) {
  if (value == null) return null;
  if (value.typeofEquals('bigint')) {
    return BigInt.parse(codec.jsString(value).toDart);
  }
  if (value.typeofEquals('number') ||
      value.typeofEquals('boolean') ||
      value.typeofEquals('string')) {
    return value.dartify();
  }
  throw UnsupportedError(
    'JS table references support primitive externrefs only; '
    'object and function references cannot be decoded.',
  );
}

JSTable createHost<T extends Value<T, V>, V extends Object?>(
  wasm.TableDescriptor<T, V> descriptor,
  JSAny? value,
) {
  final tableDescriptor = _toHostTableDescriptor(descriptor);
  if (value == null) {
    return JSTable(tableDescriptor);
  }
  return JSTable(tableDescriptor, value);
}

@JS('WebAssembly.Table')
extension type JSTable._(JSObject _) implements JSObject {
  external factory JSTable(JSObject descriptor, [JSAny? value]);

  external JSAny get length;
  external JSAny? get(JSAny index);
  external void set(JSAny index, JSAny? value);
  external JSAny grow(JSAny delta, [JSAny? value]);
}

JSObject _toHostTableDescriptor<T extends Value<T, V>, V extends Object?>(
  wasm.TableDescriptor<T, V> descriptor,
) {
  final object = JSObject()
    ..['element'] = (descriptor.element.alias ?? descriptor.element.name).toJS
    ..['initial'] = codec.address(descriptor.initial, descriptor.is64);
  if (descriptor.is64) object['address'] = 'i64'.toJS;
  final maximum = descriptor.maximum;
  if (maximum != null) {
    object['maximum'] = codec.address(maximum, descriptor.is64);
  }
  return object;
}
