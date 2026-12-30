import 'dart:async';

import '../../store.dart';
import '../../errors.dart';
import '../../host_control_flow.dart';
import '../../instance.dart' as wasm;
import '../../module.dart' as wasm;
import 'interpreter/imports.dart' as ir_imports;
import 'interpreter/instance.dart' as ir_instance;
import 'interpreter/memory.dart' as ir_memory;
import 'interpreter/runtime_global.dart' as ir_global;
import 'interpreter/table.dart' as ir_table;
import 'interpreter/module.dart' as ir_module;
import 'interpreter/vm.dart' as ir_vm;
import 'exception.dart' as native_exception;
import 'global.dart' as native_global;
import 'memory.dart' as native_memory;
import 'module.dart' as native_module;
import 'tag.dart' as native_tag;
import 'table.dart' as native_table;
import 'reference_values.dart';

final class _UnexpectedAsyncHostResult extends UnsupportedError
    implements WasmHostControlFlowException {
  _UnexpectedAsyncHostResult((String, String) key)
    : super(
        'Host import `$key` returned a Future without declaring a Future '
        'return type. Adapt it with (_) async => await callback(...).',
      );
}

class Instance implements wasm.Instance {
  Instance(
    wasm.Module module, [
    wasm.Imports imports = const {},
    ir_instance.WasmInstantiationPhaseMeasure? profile,
    WasmStore? store,
  ]) : _module = module {
    try {
      final nativeModule = module as native_module.Module;
      _runtime = ir_instance.WasmInstance.fromValidated(
        nativeModule.compiled,
        imports: _buildImports(module, imports),
        profile: profile,
        store: store,
        onImportsValidated: _bindTableImports,
      );
    } on HostCallbackFailure catch (failure) {
      failure.rethrowOriginal();
    } on WasmHostControlFlowException {
      rethrow;
    } on ir_vm.WasmGuestException catch (error, stackTrace) {
      Error.throwWithStackTrace(
        native_exception.Exception.fromRuntime(error),
        stackTrace,
      );
    } on WasmError {
      rethrow;
    } catch (e) {
      throw LinkError(e.toString(), cause: e);
    }
    try {
      _exports = _buildExports();
    } on WasmError {
      rethrow;
    } catch (e) {
      throw LinkError(e.toString(), cause: e);
    }
  }

  final wasm.Module _module;
  late final ir_instance.WasmInstance _runtime;
  late final wasm.Exports _exports;
  Map<String, native_tag.Tag>? _tagBindings;
  Map<ir_table.WasmTable, native_table.Table>? _tableBindings;
  Map<native_table.Table, ir_table.WasmTable>? _tableImports;

  @override
  wasm.Exports get exports => _exports;

  ir_imports.WasmImports _buildImports(
    wasm.Module module,
    wasm.Imports imports,
  ) {
    final functionReferences =
        <(String, String), ir_vm.WasmFunctionReference>{};
    final memories = <(String, String), ir_memory.WasmMemory>{};
    final tables = <(String, String), ir_table.WasmTable>{};
    final globals = <(String, String), ir_global.RuntimeGlobal>{};
    final tags = <(String, String), ir_imports.WasmTagImport>{};
    final decoded = (module as native_module.Module).decoded;
    final callbacks = <(String, String), wasm.WasmFunction>{};
    for (final import in decoded.imports) {
      final key = import.key;
      final importValue = imports[import.module]?[import.name];
      if (importValue == null) continue;
      switch ((import.kind, importValue)) {
        case (
          ir_module.WasmImportKind.function ||
              ir_module.WasmImportKind.exactFunction,
          wasm.FunctionImportExportValue(:final ref),
        ):
          final reference = ReferenceValues.functionReference(ref);
          if (reference == null) {
            callbacks[key] = ref;
          } else {
            functionReferences[key] = reference;
          }
        case (
          ir_module.WasmImportKind.memory,
          wasm.MemoryImportExportValue(:final ref),
        ):
          if (ref is! native_memory.Memory) {
            throw LinkError(
              'Memory import `$key` must be created by native backend.',
            );
          }
          memories[key] = ref.host;
        case (
          ir_module.WasmImportKind.global,
          wasm.GlobalImportExportValue(:final ref),
        ):
          if (ref is! native_global.Global) {
            throw LinkError(
              'Global import `$key` must be created by native backend.',
            );
          }
          globals[key] = ref.host;
        case (
          ir_module.WasmImportKind.tag,
          wasm.TagImportExportValue(:final ref),
        ):
          if (ref is! native_tag.Tag) {
            throw LinkError(
              'Tag import `$key` must be created by native backend.',
            );
          }
          final binding = ref.host;
          tags[key] = binding;
          (_tagBindings ??= {})[binding.nominalTypeKey] = ref;
        case (
          ir_module.WasmImportKind.table,
          wasm.TableImportExportValue(:final ref),
        ):
          if (ref is! native_table.Table) {
            throw LinkError(
              'Table import `$key` must be created by native backend.',
            );
          }
          final binding = (_tableImports ??= {}).putIfAbsent(
            ref,
            ref.prepareBinding,
          );
          tables[key] = binding;
          (_tableBindings ??= {})[binding] = ref;
        default:
          throw LinkError('Incompatible import `$key`.');
      }
    }

    return ir_imports.WasmImports(
      bindHost: (import) {
        final callback = callbacks[import.key];
        if (callback == null) return null;
        return _bindHost(callback, import, decoded.types);
      },
      functionReferences: functionReferences,
      memories: memories,
      tables: tables,
      globals: globals,
      tags: tags,
    );
  }

  static ir_imports.WasmHostBinding _bindHost(
    wasm.WasmFunction ref,
    ir_module.WasmImport import,
    List<ir_module.WasmFunctionType> types,
  ) {
    final type = types[import.functionTypeIndex!];
    final convert = ReferenceValues.needsConversion(type);
    Object? invoke(List<Object?> args) =>
        ref(convert ? ReferenceValues.decodeArguments(type, args) : args);
    Object? encode(Object? value) =>
        convert ? ReferenceValues.encodeResults(type, value, types) : value;
    Never propagate(Object error, StackTrace stack) {
      if (error is native_exception.Exception) {
        Error.throwWithStackTrace(error.host, stack);
      }
      if (error is WasmHostControlFlowException) {
        Error.throwWithStackTrace(error, stack);
      }
      throw HostCallbackFailure(error, stack);
    }

    if (ref is Future<Object?> Function(List<Object?>) &&
        ref is! Never Function(List<Object?>)) {
      Future<Object?> callback(List<Object?> args) async {
        try {
          return encode(await Future<Object?>.sync(() => invoke(args)));
        } catch (error, stack) {
          propagate(error, stack);
        }
      }

      return (sync: null, async: callback);
    }

    Object? callback(List<Object?> args) {
      try {
        final result = invoke(args);
        if (result is Future) {
          result.ignore();
          throw _UnexpectedAsyncHostResult(import.key);
        }
        return encode(result);
      } catch (error, stack) {
        propagate(error, stack);
      }
    }

    return (sync: callback, async: null);
  }

  void _bindTableImports() {
    final tables = _tableImports;
    if (tables == null) return;
    for (final entry in tables.entries) {
      entry.key.bind(entry.value);
    }
    _tableImports = null;
  }

  wasm.Exports _buildExports() {
    final result = <String, wasm.ExportValue>{};
    for (final descriptor in wasm.Module.exports(_module)) {
      final name = descriptor.name;
      switch (descriptor.kind) {
        case wasm.ImportExportKind.function:
          final reference = _runtime.exportedFunctionReference(name);
          result[name] = wasm.ImportExportKind.function(
            ReferenceValues.function(
              reference,
              alwaysAsync: _runtime.hasAsyncOnlyHostImports,
            ),
          );
        case wasm.ImportExportKind.memory:
          final memory = _runtime.exportedMemory(name);
          result[name] = wasm.ImportExportKind.memory(
            native_memory.Memory.fromRuntime(memory),
          );
        case wasm.ImportExportKind.global:
          final binding = _runtime.exportedGlobalBinding(name);
          result[name] = wasm.ImportExportKind.global(
            native_global.fromRuntime(binding),
          );
        case wasm.ImportExportKind.tag:
          final binding = _runtime.exportedTagImport(name);
          final tag = (_tagBindings ??= {}).putIfAbsent(
            binding.nominalTypeKey,
            () => native_tag.Tag.fromRuntime(binding),
          );
          result[name] = wasm.ImportExportKind.tag(tag);
        case wasm.ImportExportKind.table:
          final binding = _runtime.exportedTable(name);
          final table = (_tableBindings ??= {}).putIfAbsent(
            binding,
            () => native_table.fromRuntime(binding),
          );
          result[name] = wasm.ImportExportKind.table(table);
      }
    }
    return result;
  }
}
