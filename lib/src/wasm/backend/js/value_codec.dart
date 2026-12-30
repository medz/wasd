@JS()
library;

import 'dart:js_interop';

import '../../module.dart' show WasmFunction;
import '../../value.dart';
import 'instance.dart' as instance;

@JS('WeakMap')
extension type ObjectCache._(JSObject _) implements JSObject {
  external factory ObjectCache();
  external JSBoxedDartObject? get(JSObject key);
  external void set(JSObject key, JSBoxedDartObject value);
}

JSAny? encodeAnyRef(ValueKind kind, Object? ref) => switch (kind) {
  ValueKind<ExternRef, Object?>() => encodeValue(ref, '6f'),
  ValueKind<FuncRef, WasmFunction>() =>
    ref == null
        ? null
        : (ref is Function ? instance.functionReference(ref) : null) ??
              (throw ArgumentError.value(
                ref,
                'ref',
                'Expected a WebAssembly function.',
              )),
  ValueKind<Int32, int>() => (ref as int).toJS,
  ValueKind<Int64, BigInt>() => jsBigInt((ref as BigInt).toString().toJS),
  ValueKind<Float32, double>() => (ref as double).toJS,
  ValueKind<Float64, double>() => (ref as double).toJS,
  ValueKind<ReferenceValue, Object?>() => throw UnsupportedError(
    'Use Module.interpreted for GC and exception references.',
  ),
  ValueKind<Vector128, dynamic>() => throw UnsupportedError(
    'JS backend does not support v128 ref encoding yet.',
  ),
};

Object? decodeAnyRef(ValueKind kind, JSAny? encoded) => switch (kind) {
  ValueKind<ExternRef, Object?>() ||
  ValueKind<FuncRef, WasmFunction>() => decodeValue(encoded),
  ValueKind<Int32, int>() => (encoded as JSNumber).toDartDouble.toInt(),
  ValueKind<Int64, BigInt>() => BigInt.parse(jsString(encoded).toDart),
  ValueKind<Float32, double>() => (encoded as JSNumber).toDartDouble,
  ValueKind<Float64, double>() => (encoded as JSNumber).toDartDouble,
  ValueKind<ReferenceValue, Object?>() => throw UnsupportedError(
    'Use Module.interpreted for GC and exception references.',
  ),
  ValueKind<Vector128, dynamic>() => throw UnsupportedError(
    'JS backend does not support v128 ref decoding yet.',
  ),
};

JSAny? encodeRef<T extends Value<T, V>, V extends Object?>(
  ValueKind<T, V> kind,
  V ref,
) => encodeAnyRef(kind, ref);

V decodeRef<T extends Value<T, V>, V extends Object?>(
  ValueKind<T, V> kind,
  JSAny? encoded,
) => decodeAnyRef(kind, encoded) as V;

// An externref is opaque. Copying a collection or a closure to JavaScript
// would change its identity and could recursively traverse a cyclic graph.
// On dart2js even a Dart list may be a native JS array. Box a Dart carrier
// so that these arrays never masquerade as a multiple-value result.
final class _ExternalValue {
  const _ExternalValue(this.value);
  final Object value;
}

final _boxes = Expando<JSBoxedDartObject>();

JSAny? encodeValue(Object? value, [String? signature]) => switch (value) {
  int() when signature == '6f' && !identical(1, 1.0) => _ExternalValue(
    value,
  ).toJSBox,
  null => null,
  num() => value.toJS,
  bool() => value.toJS,
  String() => value.toJS,
  BigInt() => jsBigInt(value.toString().toJS),
  Record() => _ExternalValue(value).toJSBox,
  Function() => instance.functionReference(value) ?? _box(value),
  _ => _box(value),
};

JSBoxedDartObject _box(Object value) =>
    _boxes[value] ??= _ExternalValue(value).toJSBox;

Object? decodeValue(JSAny? value, [String? signature]) {
  if (value == null) return null;
  if (value.typeofEquals('number')) {
    final number = value as JSNumber;
    if (signature == '7f') return number.toDartInt;
    return number.toDartDouble;
  }
  if (value.typeofEquals('bigint')) return BigInt.parse(jsString(value).toDart);
  if (value.typeofEquals('function')) {
    return instance.wrapFunction(value as JSFunction);
  }
  if (value.isA<JSBoxedDartObject>()) {
    return ((value as JSBoxedDartObject).toDart as _ExternalValue).value;
  }
  return value.dartify();
}

List<JSAny?> encodeArguments(List<Object?> values, List<String> signatures) => [
  for (var i = 0; i < values.length; i++)
    encodeValue(values[i], i < signatures.length ? signatures[i] : null),
];

List<Object?> decodeArguments(JSArray<JSAny?> values, List<String> signatures) {
  final args = values.toDart;
  return List<Object?>.generate(
    args.length,
    (i) => decodeValue(args[i], i < signatures.length ? signatures[i] : null),
    growable: false,
  );
}

Object? decodeResult(JSAny? result, List<String> signatures) {
  if (result != null && result.isA<JSArray<JSAny?>>()) {
    return decodeArguments(result as JSArray<JSAny?>, signatures);
  }
  return decodeValue(result, signatures.firstOrNull);
}

JSAny? encodeResult(Object? result, List<String> signatures) {
  if (result is List && signatures.length != 1) {
    return encodeArguments(result, signatures).toJS;
  }
  return encodeValue(result, signatures.firstOrNull);
}

JSAny address(int value, bool is64) =>
    is64 ? jsBigInt(value.toString().toJS) : value.toJS;

int addressCount(JSAny value) => value.typeofEquals('bigint')
    ? int.parse(jsString(value).toDart)
    : (value as JSNumber).toDartInt;

@JS('BigInt')
external JSAny jsBigInt(JSString value);

@JS('String')
external JSString jsString(JSAny? value);
