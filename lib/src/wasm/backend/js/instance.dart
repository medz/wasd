@JS()
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import '../../errors.dart' as wasm;
import '../../instance.dart' as wasm;
import '../../module.dart' as wasm;
import '../../value.dart';
import '../native/interpreter/module.dart' show FunctionBinding;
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
    _module as js_module.Module,
    host.exports,
    _asynchronous,
  );

  static JSImportInstance _instantiate(
    js_module.JSImportModule jsModule,
    JSObject imports,
  ) {
    if (_dart2wasm && _tryCall != null) {
      return _invoke(_construct, [
            _instance,
            <JSAny?>[jsModule, imports].toJS,
          ])
          as JSImportInstance;
    }
    try {
      return JSImportInstance(jsModule, imports);
    } catch (e, st) {
      translateCallError(e, st);
    }
  }
}

wasm.Exports _createExports(
  js_module.Module module,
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
        wrapFunction(
          raw as JSFunction,
          type: module.function(name),
          asynchronous: asynchronous,
        ),
      ),
      wasm.ImportExportKind.global => wasm.ImportExportKind.global(
        js_global.fromHost(raw as js_global.JSGlobal, module.global(name)),
      ),
      wasm.ImportExportKind.memory => wasm.ImportExportKind.memory(
        js_memory.Memory.fromHost(
          raw as js_memory.JSMemory,
          module.memory64(name),
        ),
      ),
      wasm.ImportExportKind.table => wasm.ImportExportKind.table(
        module.functionTable(name)
            ? js_table.Table<FuncRef, wasm.WasmFunction?>.fromHost(
                raw as js_table.JSTable,
                ValueKind.funcref,
              )
            : js_table.Table<ExternRef, Object?>.fromHost(
                raw as js_table.JSTable,
                ValueKind.externref,
              ),
      ),
      wasm.ImportExportKind.tag => wasm.ImportExportKind.tag(
        js_tag.Tag.fromHost(
          raw as js_tag.JSTag,
          () => module.exportedTagType(name),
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
      final binding = field.value;
      if (binding is! wasm.FunctionImportExportValue) {
        namespace[field.key] = _encodeImport(binding);
        continue;
      }
      final raw = functionReference(binding.ref);
      if (raw != null) {
        namespace[field.key] = raw;
        continue;
      }
      final types = (module as js_module.Module).hostFunctions(
        entry.key,
        field.key,
      );
      if (types.isEmpty) {
        throw wasm.LinkError(
          'Expected a non-function binding for ${field.key}.',
        );
      }
      if (types.length == 1) {
        namespace[field.key] = _hostFuncToJS(
          binding.ref,
          asynchronous,
          types.single,
        );
      } else {
        // The JS API performs one property lookup per import declaration.
        final functions = [
          for (final type in types)
            _hostFuncToJS(binding.ref, asynchronous, type),
        ];
        var next = 0;
        _defineProperty(
          namespace,
          field.key.toJS,
          JSObject()..['get'] = (() => functions[next++]).toJS,
        );
      }
    }
    root[entry.key] = namespace;
  }
  return (object: root, asynchronous: asynchronous);
}

@JS('Object.create')
external JSObject _dictionary(JSAny? prototype);

@JS('Object.defineProperty')
external JSObject _defineProperty(
  JSObject target,
  JSString name,
  JSObject descriptor,
);

JSAny? _encodeImport(wasm.ImportValue value) => switch (value) {
  wasm.IntImportValue(:final ref) => ref.toJS,
  wasm.FunctionImportExportValue() => throw StateError(
    'Expected a data import.',
  ),
  wasm.GlobalImportExportValue(:final ref) => (ref as js_global.Global).host,
  wasm.MemoryImportExportValue(:final ref) => (ref as js_memory.Memory).host,
  wasm.TableImportExportValue(:final ref) => (ref as js_table.Table).host,
  wasm.TagImportExportValue(:final ref) => (ref as js_tag.Tag).host,
};

// Keep the original WebAssembly function for re-import and call_indirect.
// Neither direction should keep an otherwise unreachable instance alive.
final _functions = codec.ObjectCache();
final _origins = Expando<JSFunction>();

JSFunction? functionReference(Function value) => _origins[value];

wasm.WasmFunction wrapFunction(
  JSFunction raw, {
  FunctionBinding type = const (params: <String>[], results: <String>[]),
  bool asynchronous = false,
}) {
  final known = _functions.get(raw);
  if (known != null) return known.toDart as wasm.WasmFunction;
  final wrapper = asynchronous
      ? _wrapAsyncFunction(raw, type)
      : _wrapFunction(raw, type);
  _origins[wrapper] = raw;
  _functions.set(raw, wrapper.toJSBox);
  return wrapper;
}

wasm.WasmFunction _wrapAsyncFunction(JSFunction raw, FunctionBinding type) {
  // promising only accepts a raw Wasm function. Cache one wrapper per export.
  final promising = _jsPromising(raw);
  return (List<Object?> args) async {
    try {
      final jsArgs = codec.encodeArguments(args, type.params);
      final promise = (promising as JSObject)
          .callMethodVarArgs<JSPromise<JSAny?>>('call'.toJS, [null, ...jsArgs]);
      return codec.decodeResult(await promise.toDart, type.results);
    } catch (error, stack) {
      translateCallError(error, stack);
    }
  };
}

Never translateCallError(Object error, StackTrace stack) {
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

wasm.WasmFunction _wrapFunction(JSFunction jsFunc, FunctionBinding type) =>
    (List<Object?> args) {
      final jsArgs = codec.encodeArguments(args, type.params);
      if (_dart2wasm && _tryCall != null) {
        return codec.decodeResult(_invoke(jsFunc, jsArgs), type.results);
      }
      try {
        return codec.decodeResult(
          (jsFunc as JSObject).callMethodVarArgs<JSAny?>('call'.toJS, [
            null,
            ...jsArgs,
          ]),
          type.results,
        );
      } catch (e, st) {
        translateCallError(e, st);
      }
    };

const _dart2wasm = bool.fromEnvironment('dart.tool.dart2wasm');

// Traps and guest tags can cross dart2wasm's catch blocks. Promise.try
// runs the callback synchronously and lets a custom constructor supply
// resolve/reject. This keeps synchronous exports synchronous without eval.
@JS('Promise.try')
external JSFunction? get _tryCall;

@JS('WebAssembly.Instance')
external JSFunction get _instance;

@JS('Reflect.construct')
external JSFunction get _construct;

@JS('Object')
external JSFunction get _object;

final _resultConstructor = _Callable(
  _object,
  JSObject()
    ..['construct'] = ((JSFunction target, JSArray<JSFunction> args) {
      final result = _dictionary(null);
      args.toDart.single.callAsFunction(
        null,
        ((JSAny? value) {
          result['value'] = value;
        }).toJS,
        ((JSAny error) {
          result['error'] = error;
        }).toJS,
      );
      return result;
    }).toJS,
);

JSAny? _invoke(JSFunction target, List<JSAny?> args) {
  final result = (_tryCall! as JSObject).callMethodVarArgs<JSObject>(
    'call'.toJS,
    [_resultConstructor, target, ...args],
  );
  final error = result['error'];
  if (error != null) translateCallError(error, StackTrace.current);
  return result['value'];
}

// The apply trap receives the exact argument list, including trailing null
// references. Dart's fixed-arity JS callbacks cannot distinguish omitted
// arguments from explicit nulls.
JSAny _hostFuncToJS(
  wasm.WasmFunction hostFn,
  bool asynchronous,
  FunctionBinding type,
) {
  final suspending = asynchronous && _isAsync(hostFn);
  JSAny? apply(JSFunction target, JSAny? receiver, JSArray<JSAny?> values) {
    final args = codec.decodeArguments(values, type.params);
    try {
      final result = hostFn(args);
      if (result is Future) {
        if (suspending) return _hostPromise(result, type.results);
        result.ignore();
        throw UnsupportedError(
          'A host callback returning a Future must declare a Future return '
          'type. Adapt it with (_) async => await callback(...).',
        );
      }
      return codec.encodeResult(result, type.results);
    } on js_exception.Exception catch (error) {
      js_exception.throwToHost(error);
    } catch (error, stack) {
      if (asynchronous || _dart2wasm) {
        js_exception.throwValueToHost(_hostError(error, stack));
      }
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

JSPromise<JSAny?> _hostPromise(Future<Object?> future, List<String> results) =>
    JSPromise<JSAny?>(
      (JSFunction resolve, JSFunction reject) {
        future.then<void>(
          (value) {
            try {
              resolve.callAsFunction(null, codec.encodeResult(value, results));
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

final _hostErrors = codec.ObjectCache();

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

@JS('WebAssembly.Instance')
extension type JSImportInstance._(JSObject _) implements JSObject {
  external factory JSImportInstance(
    js_module.JSImportModule module, [
    JSObject? imports,
  ]);

  external JSObject get exports;
}
