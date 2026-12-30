@JS()
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../../errors.dart' as wasm;
import '../../global.dart' as wasm;
import '../../instance.dart' as wasm;
import '../../module.dart' as wasm;
import '../../value.dart';
import 'errors.dart' as js_errors;
import 'exception.dart' as js_exception;
import 'global.dart' as js_global;
import 'memory.dart' as js_memory;
import 'module.dart' as js_module;
import 'table.dart' as js_table;
import 'tag.dart' as js_tag;
import 'value_codec.dart' as codec;

class Instance implements wasm.Instance {
  factory Instance(wasm.Module module, [wasm.Imports imports = const {}]) {
    final bindings = linkImports(module, imports);
    return Instance.fromHost(
      module,
      _instantiate((module as js_module.Module).host, bindings.object),
      asynchronous: bindings.asynchronous,
    );
  }

  Instance.fromHost(this._module, this.host, {bool asynchronous = false})
    : _asynchronous = asynchronous;

  final wasm.Module _module;
  final bool _asynchronous;
  final JSImportInstance host;

  @override
  late final wasm.Exports exports = _createExports(
    _module,
    host.exports,
    _asynchronous,
  );

  static JSImportInstance _instantiate(
    js_module.JSImportModule jsModule,
    JSObject imports,
  ) {
    try {
      return JSImportInstance(jsModule, imports);
    } catch (e, st) {
      translateAsyncError(e, st);
    }
  }
}

wasm.Exports _createExports(
  wasm.Module module,
  JSObject exportObject,
  bool asynchronous,
) {
  final result = <String, wasm.ExportValue>{};
  for (final descriptor in wasm.Module.exports(module)) {
    final name = descriptor.name;
    final raw = exportObject[name];
    if (raw == null) continue;
    result[name] = switch (descriptor.kind) {
      wasm.ImportExportKind.function => wasm.ImportExportKind.function(
        asynchronous
            ? _wrapAsyncFunction(raw as JSFunction)
            : _wrapFunction(raw as JSFunction),
      ),
      wasm.ImportExportKind.global => wasm.ImportExportKind.global(
        _ExportGlobal(raw as js_global.JSGlobal),
      ),
      wasm.ImportExportKind.memory => wasm.ImportExportKind.memory(
        js_memory.Memory.fromHost(
          raw as js_memory.JSMemory,
          (module as js_module.Module).memory64(name),
        ),
      ),
      wasm.ImportExportKind.table => wasm.ImportExportKind.table(
        js_table.Table<ExternRef, Object?>.fromHost(
          raw as js_table.JSTable,
          ValueKind.externref,
        ),
      ),
      wasm.ImportExportKind.tag => wasm.ImportExportKind.tag(
        js_tag.Tag.fromHost(
          raw as js_tag.JSTag,
          () => (module as js_module.Module).exportedTagType(name),
        ),
      ),
    };
  }
  return result;
}

// A synchronous function inferred as Never is also a subtype of Future<...>.
bool _isAsync(wasm.WasmFunction function) =>
    function is Future<Object?> Function(List<Object?>) &&
    function is! Never Function(List<Object?>);

/// Select bindings before converting them. Unused entries may belong to a
/// different backend, and cannot turn a synchronous module into an async one.
({JSObject object, bool asynchronous}) linkImports(
  wasm.Module module,
  wasm.Imports imports,
) {
  final selected = <String, wasm.ModuleImports>{};
  var asynchronous = false;
  for (final descriptor in wasm.Module.imports(module)) {
    final binding = imports[descriptor.module]?[descriptor.name];
    if (binding == null) {
      throw wasm.LinkError(
        'Missing import "${descriptor.module}"."${descriptor.name}".',
      );
    }
    (selected[descriptor.module] ??= {})[descriptor.name] = binding;
    if (descriptor.kind == wasm.ImportExportKind.function &&
        binding is wasm.FunctionImportExportValue &&
        _isAsync(binding.ref)) {
      asynchronous = true;
    }
  }
  if (asynchronous &&
      (_suspendingConstructor == null ||
          _promisingConstructor == null ||
          !js_exception.supportsHostThrow)) {
    throw UnsupportedError(
      'Asynchronous host imports require WebAssembly.Suspending, '
      'WebAssembly.promising and WebAssembly.JSTag.',
    );
  }
  // Module and field names are literal strings, including Object properties.
  final root = _dictionary(null);
  for (final entry in selected.entries) {
    final namespace = _dictionary(null);
    for (final field in entry.value.entries) {
      namespace[field.key] = _encodeImport(field.value, asynchronous);
    }
    root[entry.key] = namespace;
  }
  return (object: root, asynchronous: asynchronous);
}

@JS('Object.create')
external JSObject _dictionary(JSAny? prototype);

JSAny? _encodeImport(wasm.ImportValue value, bool asynchronous) =>
    switch (value) {
      wasm.IntImportValue(:final ref) => ref.toJS,
      wasm.FunctionImportExportValue(:final ref) => _hostFuncToJS(
        ref,
        asynchronous,
      ),
      wasm.GlobalImportExportValue(:final ref) =>
        ref is _ExportGlobal ? ref._host : (ref as js_global.Global).host,
      wasm.MemoryImportExportValue(:final ref) =>
        (ref as js_memory.Memory).host,
      wasm.TableImportExportValue(:final ref) => (ref as js_table.Table).host,
      wasm.TagImportExportValue(:final ref) => (ref as js_tag.Tag).host,
    };

wasm.WasmFunction _wrapAsyncFunction(JSFunction raw) {
  // promising only accepts a raw Wasm function. Cache one wrapper per export.
  final promising = _jsPromising(raw);
  return (List<Object?> args) async {
    try {
      final jsArgs = <JSAny?>[for (final arg in args) _encodeHostValue(arg)];
      final promise = (promising as JSObject)
          .callMethodVarArgs<JSPromise<JSAny?>>('call'.toJS, [null, ...jsArgs]);
      return _decodeHostArg(await promise.toDart);
    } catch (error, stack) {
      translateAsyncError(error, stack);
    }
  };
}

Never translateAsyncError(Object error, StackTrace stack) {
  // ignore: invalid_runtime_check_with_js_interop_types
  if (error is JSObject) {
    final original = _hostErrors.get(error);
    if (original != null) {
      final (cause, sourceStack) = original.toDart as (Object, StackTrace);
      Error.throwWithStackTrace(cause, sourceStack);
    }
  }
  js_errors.translateJsError(error, stack);
}

wasm.WasmFunction _wrapFunction(JSFunction jsFunc) => (List<Object?> args) {
  try {
    final jsArgs = <JSAny?>[for (final arg in args) _encodeHostValue(arg)];
    return _decodeHostArg(
      (jsFunc as JSObject).callMethodVarArgs<JSAny?>('call'.toJS, [
        null,
        ...jsArgs,
      ]),
    );
  } catch (e, st) {
    js_errors.translateJsError(e, st);
  }
};

// The apply trap receives the exact argument list, including trailing null
// references. Dart's fixed-arity JS callbacks cannot distinguish omitted
// arguments from explicit nulls.
JSAny _hostFuncToJS(wasm.WasmFunction hostFn, bool asynchronous) {
  final suspending = asynchronous && _isAsync(hostFn);
  JSAny? apply(JSFunction target, JSAny? receiver, JSArray<JSAny?> values) {
    final args = values.toDart.map(_decodeHostArg).toList(growable: false);
    try {
      final result = hostFn(args);
      if (result is Future) {
        if (suspending) return _hostPromise(result);
        result.ignore();
        throw UnsupportedError(
          'A host callback returning a Future must declare a Future return '
          'type. Adapt it with (_) async => await callback(...).',
        );
      }
      return _encodeHostValue(result);
    } on js_exception.Exception catch (error) {
      js_exception.throwToHost(error);
    } catch (error, stack) {
      if (asynchronous) js_exception.throwValueToHost(_hostError(error, stack));
      rethrow;
    }
  }

  final trap = apply.toJS;
  final bridge = _Callable(trap, JSObject()..['apply'] = trap);
  return suspending ? _JSSuspending(bridge) : bridge;
}

@JS('Proxy')
extension type _Callable._(JSFunction _) implements JSFunction {
  external factory _Callable(JSFunction target, JSObject handler);
}

JSPromise<JSAny?> _hostPromise(Future<Object?> future) => JSPromise<JSAny?>(
  (JSFunction resolve, JSFunction reject) {
    future.then<void>(
      (value) {
        try {
          resolve.callAsFunction(null, _encodeHostValue(value));
        } catch (error, stack) {
          reject.callAsFunction(null, _hostError(error, stack));
        }
      },
      onError: (Object error, StackTrace stack) {
        reject.callAsFunction(null, _hostError(error, stack));
      },
    );
  }.toJS,
);

JSObject _hostError(Object error, StackTrace stack) {
  if (error is js_exception.Exception) return error.host;
  final carrier = JSObject();
  _hostErrors.set(carrier, (error, stack).toJSBox);
  return carrier;
}

final _hostErrors = _HostErrors();

@JS('WeakMap')
extension type _HostErrors._(JSObject _) implements JSObject {
  external factory _HostErrors();

  external JSBoxedDartObject? get(JSObject carrier);
  external void set(JSObject carrier, JSBoxedDartObject error);
}

@JS('WebAssembly.Suspending')
external JSFunction? get _suspendingConstructor;

@JS('WebAssembly.promising')
external JSFunction? get _promisingConstructor;

@JS('WebAssembly.promising')
external JSFunction _jsPromising(JSFunction function);

@JS('WebAssembly.Suspending')
extension type _JSSuspending._(JSObject _) implements JSObject {
  external factory _JSSuspending(JSFunction function);
}

JSAny? _encodeHostValue(Object? value) => switch (value) {
  BigInt() => codec.jsBigInt(value.toString().toJS),
  List() => value.map(_encodeHostValue).toList(growable: false).toJS,
  _ => value.jsify(),
};

Object? _decodeHostArg(JSAny? value) {
  if (value == null) {
    return null;
  }
  if (value.typeofEquals('bigint')) {
    return BigInt.parse(_jsString(value).toDart);
  }
  if (value.isA<JSArray<JSAny?>>()) {
    return (value as JSArray<JSAny?>).toDart
        .map(_decodeHostArg)
        .toList(growable: false);
  }
  return value.dartify();
}

@JS('String')
external JSString _jsString(JSAny? value);

class _ExportGlobal implements wasm.Global<ExternRef, Object?> {
  _ExportGlobal(this._host);

  final js_global.JSGlobal _host;

  @override
  Object? get value => _host.value?.dartify();

  @override
  set value(Object? value) {
    _host.value = value.jsify();
  }
}

@JS('WebAssembly.Instance')
extension type JSImportInstance._(JSObject _) implements JSObject {
  external factory JSImportInstance(
    js_module.JSImportModule module, [
    JSObject? imports,
  ]);

  external JSObject get exports;
}
