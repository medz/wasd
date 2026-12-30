import 'dart:typed_data';

import '../../errors.dart';
import '../../module.dart' as wasm;
import '../../features.dart';
import 'interpreter/module.dart' as native_ir;
import 'interpreter/validator.dart' as native_validator;

class Module implements wasm.Module {
  Module.fromValidated(this.compiled, this._customSections);

  Module(ByteBuffer bytes, {Set<CoreFeature> features = const {}})
    : this.fromBytes(bytes.asUint8List(), features: features);

  Module.fromBytes(Uint8List bytes, {Set<CoreFeature> features = const {}})
    : _customSections = {} {
    try {
      final decoded = native_ir.WasmModule.decode(
        bytes,
        features: features,
        customSections: _customSections,
      );
      compiled = native_validator.WasmValidator.validateModule(decoded);
    } on FormatException catch (e) {
      throw CompileError(e.message, cause: e);
    } on UnsupportedError catch (e) {
      throw CompileError(e.message ?? e.toString(), cause: e);
    } on ArgumentError catch (e) {
      throw CompileError(e.message ?? e.toString(), cause: e);
    }
  }

  final Map<String, List<Uint8List>> _customSections;
  static final supportedFeatures = Set<CoreFeature>.unmodifiable(
    CoreFeature.values,
  );
  late final native_validator.ValidatedModule compiled;
  native_ir.WasmModule get decoded => compiled.module;
}

List<wasm.ModuleImportDescriptor> imports(wasm.Module module) => [
  for (final imp in (module as Module).decoded.imports)
    wasm.ModuleImportDescriptor(
      kind: _toImportKind(imp.kind),
      module: imp.module,
      name: imp.name,
    ),
];

List<wasm.ModuleExportDescriptor> exports(wasm.Module module) => [
  for (final exp in (module as Module).decoded.exports)
    wasm.ModuleExportDescriptor(kind: _toExportKind(exp.kind), name: exp.name),
];

List<ByteBuffer> customSections(wasm.Module module, String name) => [
  for (final payload
      in (module as Module)._customSections[name] ?? const <Uint8List>[])
    Uint8List.fromList(payload).buffer,
];

wasm.ImportExportKind _toImportKind(int kind) => switch (kind) {
  native_ir.WasmImportKind.function ||
  native_ir.WasmImportKind.exactFunction => wasm.ImportExportKind.function,
  native_ir.WasmImportKind.table => wasm.ImportExportKind.table,
  native_ir.WasmImportKind.memory => wasm.ImportExportKind.memory,
  native_ir.WasmImportKind.global => wasm.ImportExportKind.global,
  native_ir.WasmImportKind.tag => wasm.ImportExportKind.tag,
  _ => throw UnsupportedError('Unsupported import kind: $kind'),
};

wasm.ImportExportKind _toExportKind(int kind) => switch (kind) {
  native_ir.WasmExportKind.function => wasm.ImportExportKind.function,
  native_ir.WasmExportKind.table => wasm.ImportExportKind.table,
  native_ir.WasmExportKind.memory => wasm.ImportExportKind.memory,
  native_ir.WasmExportKind.global => wasm.ImportExportKind.global,
  native_ir.WasmExportKind.tag => wasm.ImportExportKind.tag,
  _ => throw UnsupportedError('Unsupported export kind: $kind'),
};
