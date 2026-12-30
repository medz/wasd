import '../../bindings.dart' hide Tag;
import '../../bindings.dart' as wasm show Tag;

import 'interpreter/imports.dart';
import 'interpreter/module.dart' as ir;
import 'reference_values.dart';

class Tag implements wasm.Tag {
  Tag(TagDescriptor descriptor)
    : _parameters = List<ValueKind>.unmodifiable(descriptor.parameters);

  Tag.fromRuntime(WasmTagImport binding)
    : _parameters = _runtimeParameters(binding),
      _host = binding;

  static var _nextHostTagId = 0;
  final List<ValueKind> _parameters;
  WasmTagImport? _host;

  String? get nominalTypeKey => _host?.nominalTypeKey;

  WasmTagImport get host {
    final existing = _host;
    if (existing != null) return existing;
    final params = _parameters
        .map((kind) => kind.carrier)
        .toList(growable: false);
    return _host ??= WasmTagImport(
      types: [
        ir.WasmFunctionType(
          params: List.unmodifiable(params),
          results: const [],
          kind: ir.WasmCompositeTypeKind.function,
          paramTypeSignatures: List.unmodifiable(
            _parameters.map((kind) => kind.signature),
          ),
        ),
      ],
      typeIndex: 0,
      nominalTypeKey: 'host:tag:${_nextHostTagId++}',
    );
  }

  String parameterSignature(int index) => host.type.paramTypeSignatures[index];

  @override
  TagDescriptor type() =>
      TagDescriptor(parameters: List<ValueKind>.of(_parameters));

  static List<ValueKind> _runtimeParameters(WasmTagImport binding) =>
      List.unmodifiable([
        for (final signature in binding.type.paramTypeSignatures)
          ReferenceValues.kind(signature, binding.types),
      ]);
}
