import 'dart:typed_data';

import '../../host_control_flow.dart';
import '../../value.dart';
import '../../module.dart' show WasmFunction;
import 'exception.dart' as native_exception;
import 'interpreter/module.dart';
import 'interpreter/value.dart';
import 'interpreter/vm.dart';

final class HostCallbackFailure implements WasmHostControlFlowException {
  HostCallbackFailure(this.error, this.stack);

  final Object error;
  final StackTrace stack;

  Never rethrowOriginal() => Error.throwWithStackTrace(error, stack);
}

final class _ExternalReference implements WasmReference {
  const _ExternalReference(this.value);
  final Object value;

  @override
  bool operator ==(Object other) =>
      other is _ExternalReference && identical(other.value, value);

  @override
  int get hashCode => identityHashCode(value);
}

/// The interpreter uses the i32 stack category for references and SIMD.
/// The wire signature distinguishes these carriers at every public boundary.
extension RuntimeValueKind on ValueKind {
  String get signature => switch (this) {
    ValueKind.i32 => '7f',
    ValueKind.i64 => '7e',
    ValueKind.f32 => '7d',
    ValueKind.f64 => '7c',
    ValueKind.v128 => '7b',
    ValueKind.externref => '6f',
    ValueKind.funcref => '70',
  };

  WasmValueType get carrier => switch (this) {
    ValueKind.i64 => WasmValueType.i64,
    ValueKind.f32 => WasmValueType.f32,
    ValueKind.f64 => WasmValueType.f64,
    _ => WasmValueType.i32,
  };
}

/// Converts embedding values without a process-wide table of guest objects.
abstract final class ReferenceValues {
  static final _targets = Expando<WasmFunctionReference>();
  static final _wrappers = Expando<WasmFunction>();

  static WasmFunctionReference? functionReference(Function function) =>
      _targets[function];

  static WasmFunctionReference? _checkedFunction(Object? value) {
    if (value == null) return null;
    final reference = value is Function ? _targets[value] : null;
    if (reference == null) {
      throw ArgumentError('funcref requires a function from this backend.');
    }
    return reference;
  }

  static bool isExtern(String? signature) =>
      signature == '6f' || signature == '636f';

  static bool isFunction(String? signature) =>
      signature == '70' || signature == '6370';

  static bool needsConversion(WasmFunctionType type) =>
      type.paramTypeSignatures.any(_needsConversion) ||
      type.resultTypeSignatures.any(_needsConversion);

  static bool _needsConversion(String signature) =>
      !const {'7f', '7e', '7d', '7c'}.contains(signature);

  static void checkFunctionSignature(WasmFunctionType type) {
    for (final signature in [
      ...type.paramTypeSignatures,
      ...type.resultTypeSignatures,
    ]) {
      if (_needsConversion(signature)) checkSignature(signature);
    }
  }

  static void checkSignature(String? signature) {
    if (signature == null ||
        const {'7f', '7e', '7d', '7c', '7b'}.contains(signature) ||
        isExtern(signature) ||
        isFunction(signature)) {
      return;
    }
    throw UnsupportedError(
      'Native public reference bindings support nullable externref and '
      'funcref only; unsupported signature `$signature`.',
    );
  }

  static Object? encode(String? signature, Object? value) {
    if (signature == '7b') {
      return WasmV128(Uint8List.sublistView(value as ByteData));
    }
    checkSignature(signature);
    if (isExtern(signature)) {
      return value == null ? -1 : _ExternalReference(value);
    }
    if (isFunction(signature)) return _checkedFunction(value) ?? -1;
    return value;
  }

  static Object? decode(String? signature, Object? value) {
    if (signature == '7b') {
      return ByteData.sublistView(
        Uint8List.fromList((value as WasmV128).bytes),
      );
    }
    checkSignature(signature);
    if (isExtern(signature)) {
      if (value == -1) return null;
      return (value as _ExternalReference).value;
    }
    if (isFunction(signature)) {
      if (value == -1) return null;
      return function(value as WasmFunctionReference);
    }
    return value;
  }

  static WasmFunction function(
    WasmFunctionReference reference, {
    bool alwaysAsync = false,
  }) {
    final existing = _wrappers[reference];
    if (existing != null) return existing;
    final type = reference.function.type;
    final convert = needsConversion(type);
    Object? invoke(List<Object?> args) {
      try {
        if (args.length != type.params.length) {
          throw ArgumentError(
            'Function expects ${type.params.length} arguments.',
          );
        }
        if (convert) checkFunctionSignature(type);
        final typed = [
          for (var i = 0; i < args.length; i++)
            WasmValue.fromExternal(
              type.params[i],
              convert ? encode(type.paramTypeSignatures[i], args[i]) : args[i],
            ),
        ];
        final result = reference.invoke(typed);
        if (result is Future<List<WasmValue>>) {
          return result.then(
            (values) => _publicResults(convert ? type : null, values),
            onError: rethrowPublicError,
          );
        }
        return _publicResults(convert ? type : null, result);
      } catch (error, stack) {
        rethrowPublicError(error, stack);
      }
    }

    final WasmFunction wrapper = alwaysAsync
        ? (args) async => invoke(args)
        : invoke;
    _targets[wrapper] = reference;
    _wrappers[reference] = wrapper;
    return wrapper;
  }

  static Object? _publicResults(
    WasmFunctionType? type,
    List<WasmValue> results,
  ) {
    if (results.isEmpty) return null;
    if (type == null) {
      return results.length == 1
          ? results.single.toExternal()
          : WasmValue.encodeResults(results);
    }
    Object? result(int i) =>
        decode(type.resultTypeSignatures[i], results[i].toExternal());
    return results.length == 1
        ? result(0)
        : List<Object?>.generate(results.length, result, growable: false);
  }

  static List<Object?> decodeArguments(
    WasmFunctionType type,
    List<Object?> args,
  ) => [
    for (var i = 0; i < args.length; i++)
      decode(type.paramTypeSignatures[i], args[i]),
  ];

  static Object? encodeResults(WasmFunctionType type, Object? value) {
    final signatures = type.resultTypeSignatures;
    if (signatures.isEmpty) return value;
    if (signatures.length == 1) return encode(signatures.single, value);
    if (value is! List || value.length != signatures.length) return value;
    return [
      for (var i = 0; i < signatures.length; i++)
        encode(signatures[i], value[i]),
    ];
  }

  static Never rethrowPublicError(Object error, StackTrace stack) {
    if (error is HostCallbackFailure) error.rethrowOriginal();
    if (error is WasmGuestException) {
      Error.throwWithStackTrace(
        native_exception.Exception.fromRuntime(error),
        stack,
      );
    }
    Error.throwWithStackTrace(error, stack);
  }
}
