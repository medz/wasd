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

String _canonicalSignature(String signature) =>
    ReferenceValues.isExtern(signature)
    ? '6f'
    : ReferenceValues.isFunction(signature)
    ? '70'
    : signature;

final class _UnexpectedAsyncHostResult extends UnsupportedError
    implements WasmHostControlFlowException {
  _UnexpectedAsyncHostResult(String key)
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
      _runtime = ir_instance.WasmInstance.fromModule(
        nativeModule.decoded,
        features: nativeModule.features,
        imports: _buildImports(module, imports),
        validate: false,
        profile: profile,
        store: store,
        predecodedFunctions: nativeModule.predecodedFunctions,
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
    final functions = <String, ir_imports.WasmHostFunction>{};
    final asyncFunctions = <String, ir_imports.WasmAsyncHostFunction>{};
    final functionReferences = <String, ir_vm.WasmFunctionReference>{};
    final memories = <String, ir_memory.WasmMemory>{};
    final tables = <String, ir_table.WasmTable>{};
    final globalBindings = <String, ir_global.RuntimeGlobal>{};
    final tags = <String, ir_imports.WasmTagImport>{};
    final decoded = (module as native_module.Module).decoded;
    final functionTypes = <(String, String), ir_module.WasmFunctionType>{};
    for (final import in decoded.imports) {
      if (import.kind != ir_module.WasmImportKind.function &&
          import.kind != ir_module.WasmImportKind.exactFunction) {
        continue;
      }
      final type = decoded.types[import.functionTypeIndex!];
      final key = (import.module, import.name);
      final previous = functionTypes[key];
      if (previous != null &&
          (ReferenceValues.needsConversion(previous) ||
              ReferenceValues.needsConversion(type)) &&
          (previous.paramTypeSignatures.map(_canonicalSignature).join(',') !=
                  type.paramTypeSignatures.map(_canonicalSignature).join(',') ||
              previous.resultTypeSignatures
                      .map(_canonicalSignature)
                      .join(',') !=
                  type.resultTypeSignatures
                      .map(_canonicalSignature)
                      .join(','))) {
        throw UnsupportedError(
          'Reference function imports with the same name require matching signatures.',
        );
      }
      functionTypes[key] = type;
    }
    final globalTypes = [
      for (final import in decoded.imports)
        if (import.kind == ir_module.WasmImportKind.global) import.globalType!,
      for (final global in decoded.globals) global.type,
    ];
    final tableTypes = [
      for (final import in decoded.imports)
        if (import.kind == ir_module.WasmImportKind.table) import.tableType!,
      ...decoded.tables,
    ];
    for (final import in decoded.imports) {
      if (import.kind == ir_module.WasmImportKind.global) {
        ReferenceValues.checkSignature(import.globalType!.valueTypeSignature);
      } else if (import.kind == ir_module.WasmImportKind.table) {
        native_table.checkSupportedType(import.tableType!);
      }
    }
    for (final export in decoded.exports) {
      if (export.kind == ir_module.WasmExportKind.global) {
        ReferenceValues.checkSignature(
          globalTypes[export.index].valueTypeSignature,
        );
      } else if (export.kind == ir_module.WasmExportKind.table) {
        native_table.checkSupportedType(tableTypes[export.index]);
      }
    }
    final tagTypes = [
      for (final import in decoded.imports)
        if (import.kind == ir_module.WasmImportKind.tag)
          decoded.types[import.tagType!.typeIndex],
      for (final tag in decoded.tags) decoded.types[tag.typeIndex],
    ];
    final declaredTags = <(String, String), List<ir_module.WasmFunctionType>>{};
    for (final import in decoded.imports) {
      if (import.kind == ir_module.WasmImportKind.tag) {
        final type = decoded.types[import.tagType!.typeIndex];
        native_tag.Tag.checkSupportedType(type);
        (declaredTags[(import.module, import.name)] ??= []).add(type);
      }
    }
    if (decoded.exports.any(
      (export) => export.kind == ir_module.WasmExportKind.tag,
    )) {
      for (final export in decoded.exports) {
        if (export.kind == ir_module.WasmExportKind.tag) {
          native_tag.Tag.checkSupportedType(tagTypes[export.index]);
        }
      }
    }
    final declaredGlobals = {
      for (final descriptor in wasm.Module.imports(module))
        if (descriptor.kind == wasm.ImportExportKind.global)
          (descriptor.module, descriptor.name),
    };
    final declaredTables = {
      for (final import in decoded.imports)
        if (import.kind == ir_module.WasmImportKind.table)
          (import.module, import.name),
    };

    for (final moduleEntry in imports.entries) {
      for (final importEntry in moduleEntry.value.entries) {
        final key = ir_imports.WasmImports.key(
          moduleEntry.key,
          importEntry.key,
        );
        final importValue = importEntry.value;
        switch (importValue) {
          case wasm.FunctionImportExportValue(:final ref):
            final reference = ReferenceValues.functionReference(ref);
            if (reference != null) {
              functionReferences[key] = reference;
              continue;
            }
            final declaredType =
                functionTypes[(moduleEntry.key, importEntry.key)];
            final type =
                declaredType != null &&
                    ReferenceValues.needsConversion(declaredType)
                ? declaredType
                : null;
            final isAsyncTyped =
                ref is Future<Object?> Function(List<Object?>) &&
                ref is! Never Function(List<Object?>);
            if (!isAsyncTyped) {
              Object? callback(List<Object?> args) {
                try {
                  final result = ref(
                    type == null
                        ? args
                        : ReferenceValues.decodeArguments(type, args),
                  );
                  if (result is Future) {
                    result.ignore();
                    throw _UnexpectedAsyncHostResult(key);
                  }
                  return type == null
                      ? result
                      : ReferenceValues.encodeResults(type, result);
                } on native_exception.Exception catch (error, stackTrace) {
                  Error.throwWithStackTrace(error.host, stackTrace);
                } catch (error, stack) {
                  if (error is WasmHostControlFlowException) rethrow;
                  throw HostCallbackFailure(error, stack);
                }
              }

              functions[key] = callback;
              continue;
            }
            asyncFunctions[key] = (List<Object?> args) async {
              try {
                final result = await Future<Object?>.sync(
                  () => ref(
                    type == null
                        ? args
                        : ReferenceValues.decodeArguments(type, args),
                  ),
                );
                return type == null
                    ? result
                    : ReferenceValues.encodeResults(type, result);
              } on native_exception.Exception catch (error, stackTrace) {
                Error.throwWithStackTrace(error.host, stackTrace);
              } catch (error, stack) {
                if (error is WasmHostControlFlowException) rethrow;
                throw HostCallbackFailure(error, stack);
              }
            };
          case wasm.MemoryImportExportValue(:final ref):
            if (ref is! native_memory.Memory) {
              throw LinkError(
                'Memory import `$key` must be created by native backend.',
              );
            }
            memories[key] = ref.host;
          case wasm.GlobalImportExportValue(:final ref):
            if (!declaredGlobals.contains((moduleEntry.key, importEntry.key))) {
              continue;
            }
            if (ref is! native_global.Global) {
              throw LinkError(
                'Global import `$key` must be created by native backend.',
              );
            }
            globalBindings[key] = ref.host;
          case wasm.TagImportExportValue(:final ref):
            final expected = declaredTags[(moduleEntry.key, importEntry.key)];
            if (expected == null) {
              continue;
            }
            if (ref is! native_tag.Tag) {
              throw LinkError(
                'Tag import `$key` must be created by native backend.',
              );
            }
            final binding = ref.host;
            final actual = binding.type.paramTypeSignatures
                .map(ir_module.WasmModule.canonicalTagSignature)
                .join(',');
            for (final type in expected) {
              if (type.paramTypeSignatures
                      .map(ir_module.WasmModule.canonicalTagSignature)
                      .join(',') !=
                  actual) {
                throw LinkError(
                  'Tag import `$key` has incompatible payload types.',
                );
              }
            }
            tags[key] = binding;
            (_tagBindings ??= {})[binding.nominalTypeKey] = ref;
          case wasm.TableImportExportValue(:final ref):
            if (!declaredTables.contains((moduleEntry.key, importEntry.key))) {
              continue;
            }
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
            throw LinkError(
              'Unsupported native import value `${importValue.runtimeType}` for `$key`.',
            );
        }
      }
    }

    return ir_imports.WasmImports(
      functions: functions,
      asyncFunctions: asyncFunctions,
      functionReferences: functionReferences,
      memories: memories,
      tables: tables,
      globalBindings: globalBindings,
      tags: tags,
    );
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
