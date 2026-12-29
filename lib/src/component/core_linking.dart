part of 'model.dart';

typedef _WasmComponentCoreFunctionType = ({
  List<int> params,
  List<int> results,
});

// Module types close over their declaration environment. In particular, an
// outer function type referenced from a module type belongs to the defining
// component, not the component that later aliases it.
final class _CoreTypeScope {
  final types = <WasmComponentCoreType>[];
  final modules = <WasmComponentCoreType, _CoreModuleType>{};

  void define(WasmComponentCoreType type) {
    if (type.kind == WasmComponentCoreTypeKind.recursive) {
      types.addAll(type.types);
      return;
    }
    if (type.kind == WasmComponentCoreTypeKind.module) {
      modules[type] = _moduleType(type, types);
    }
    types.add(type);
  }

  void alias(_CoreTypeScope source, int index) {
    final type = source.types[index];
    types.add(type);
    final exports = source.modules[type];
    if (exports != null) modules[type] = exports;
  }

  _CoreTypeScope snapshot() => _CoreTypeScope()
    ..types.addAll(types)
    ..modules.addAll(modules);

  _WasmComponentCoreFunctionType? _coreFunctionType(
    WasmComponentCoreType? type,
  ) {
    if (type == null) return null;
    if (type.kind == WasmComponentCoreTypeKind.subtype) {
      return _coreFunctionType(_entryAt(type.types, 0));
    }
    return type.kind == WasmComponentCoreTypeKind.function
        ? (params: type.parameterTypeCodes, results: type.resultTypeCodes)
        : null;
  }

  _CoreModuleType _moduleType(
    WasmComponentCoreType type,
    List<WasmComponentCoreType> outerCoreTypes,
  ) {
    final types = <WasmComponentCoreType?>[];
    final module = _CoreModuleType();
    for (final declaration in type.declarations) {
      switch (declaration.kind) {
        case WasmComponentCoreTypeDeclarationKind.type:
          final type = declaration.coreType;
          if (type?.kind == WasmComponentCoreTypeKind.recursive) {
            types.addAll(type!.types);
          } else {
            types.add(type);
          }
        case WasmComponentCoreTypeDeclarationKind.alias:
          final target = declaration.alias?.target;
          types.add(switch (target?.componentDepth) {
            0 => _entryAt(types, target?.index),
            1 => _entryAt(outerCoreTypes, target?.index),
            _ => null,
          });
        case WasmComponentCoreTypeDeclarationKind.export:
        case WasmComponentCoreTypeDeclarationKind.import:
          final descriptor = declaration.descriptor!;
          final item = _CoreItem(
            descriptor.kind,
            signature: _coreFunctionType(_entryAt(types, descriptor.typeIndex)),
            limits: descriptor.limits,
            value: descriptor.valueTypeSignature,
            mutable: descriptor.mutable ?? false,
          );
          if (declaration.kind == WasmComponentCoreTypeDeclarationKind.import) {
            module.imports[(declaration.module!, declaration.name!)] = item;
          } else {
            module.exports[declaration.name!] = item;
          }
      }
    }
    return module;
  }

  _CoreModuleType? module(int? index) => modules[_entryAt(types, index)];
}

typedef _CoreExports = Map<String, _CoreItem>;

String _coreKind(WasmComponentCoreSortKind kind) =>
    kind == WasmComponentCoreSortKind.function ? 'func' : kind.name;

String _coreTypeName(String? code) => switch (code) {
  '7f' => 'i32',
  '7e' => 'i64',
  '7d' => 'f32',
  '7c' => 'f64',
  '7b' => 'v128',
  '70' => 'funcref',
  '6f' => 'externref',
  _ => code ?? 'unknown',
};

String _coreFunctionName(_WasmComponentCoreFunctionType signature) {
  String segment(String name, List<int> types) => types.isEmpty
      ? ''
      : ' ($name ${types.map((v) => _coreTypeName(v.toRadixString(16))).join(' ')})';
  return '(func${segment('param', signature.params)}${segment('result', signature.results)})';
}

// Preserve the source type universe for typed references and recursive groups.
// Synthesized canonical functions have only the structural ABI signature.
final class _CoreItem {
  const _CoreItem(
    this.kind, {
    this.signature,
    this.limits,
    this.value,
    this.mutable = false,
    this.types = const [],
    this.typeIndex,
    this.exact = false,
  });

  final WasmComponentCoreSortKind kind;
  final _WasmComponentCoreFunctionType? signature;
  final WasmLimits? limits;
  final String? value;
  final bool mutable;
  final List<WasmFunctionType> types;
  final int? typeIndex;
  final bool exact;

  String? mismatch(_CoreItem actual) {
    final name = _coreKind(kind);
    if (kind != actual.kind) {
      return 'expected $name, found ${_coreKind(actual.kind)}';
    }
    final relation = TypeRelation(actual.types, types);
    final required = signature;
    final provided = actual.signature;
    if (required != null && provided != null) {
      final compatible = typeIndex != null && actual.typeIndex != null
          ? relation.subtype(
              actual.typeIndex!,
              typeIndex!,
              exact: exact || kind == WasmComponentCoreSortKind.tag,
            )
          : _sameCoreCodes(provided.params, required.params) &&
                _sameCoreCodes(provided.results, required.results);
      if (!compatible) {
        return 'expected: ${_coreFunctionName(required)}, found: ${_coreFunctionName(provided)}';
      }
    }
    if (mutable != actual.mutable) return 'mismatch in global mutability';
    final expectedValue = value;
    if (expectedValue != null &&
        actual.value != null &&
        !relation.matchesValue(
          actual.value!,
          expectedValue,
          invariant: mutable || kind == WasmComponentCoreSortKind.table,
        )) {
      final description = kind == WasmComponentCoreSortKind.table
          ? 'table element'
          : name;
      return 'expected $description type ${_coreTypeName(value)}, found ${_coreTypeName(actual.value)}';
    }
    final want = limits;
    final have = actual.limits;
    if (want != null && have != null) {
      if (want.shared != have.shared) {
        return 'mismatch in the shared flag for memories';
      }
      if (want.memory64 != have.memory64) {
        return 'mismatch in $name address type';
      }
      if (want.pageSizeLog2 != have.pageSizeLog2) {
        return 'mismatch in memory page size';
      }
      if (have.min < want.min ||
          (want.max != null && (have.max == null || have.max! > want.max!))) {
        return 'mismatch in $name limits';
      }
    }
    return null;
  }
}

bool _sameCoreCodes(List<int> a, List<int> b) =>
    a.length == b.length && a.indexed.every((entry) => entry.$2 == b[entry.$1]);

final class _CoreModuleType {
  final imports = <(String, String), _CoreItem>{};
  final exports = <String, _CoreItem>{};

  _CoreModuleType();

  // Import types are contravariant. Only the imports used by the supplied
  // module have to exist. The export side uses the opposite direction.
  String? mismatch(_CoreModuleType supplied) {
    for (final entry in supplied.imports.entries) {
      final (namespace, field) = entry.key;
      final item = imports[entry.key];
      if (item == null) return 'missing expected import `$namespace::$field`';
      if (entry.value.mismatch(item) != null) {
        return 'type mismatch in import `$namespace::$field`';
      }
    }
    for (final entry in exports.entries) {
      final item = supplied.exports[entry.key];
      if (item == null) return 'missing expected export `${entry.key}`';
      if (entry.value.mismatch(item) != null) {
        return 'type mismatch in export `${entry.key}`';
      }
    }
    return null;
  }

  factory _CoreModuleType.fromModule(WasmModule module) {
    final result = _CoreModuleType();
    final types = module.types;
    int code(String encoded) => int.parse(encoded.substring(0, 2), radix: 16);
    _CoreItem function(int index, {bool tag = false, bool exact = false}) {
      final type = _entryAt(types, index);
      return _CoreItem(
        tag
            ? WasmComponentCoreSortKind.tag
            : WasmComponentCoreSortKind.function,
        types: types,
        typeIndex: index,
        exact: exact,
        signature: type == null
            ? null
            : (
                params: type.paramTypeSignatures
                    .map(code)
                    .toList(growable: false),
                results: type.resultTypeSignatures
                    .map(code)
                    .toList(growable: false),
              ),
      );
    }

    _CoreItem table(WasmTableType type) => _CoreItem(
      WasmComponentCoreSortKind.table,
      types: types,
      value: type.refTypeSignature,
      limits: WasmLimits(
        min: type.min,
        max: type.max,
        memory64: type.isTable64,
      ),
    );
    _CoreItem global(WasmGlobalType type) => _CoreItem(
      WasmComponentCoreSortKind.global,
      types: types,
      value: type.valueTypeSignature,
      mutable: type.mutable,
    );
    _CoreItem memory(WasmMemoryType type) => _CoreItem(
      WasmComponentCoreSortKind.memory,
      limits: WasmLimits(
        min: type.minPages,
        max: type.maxPages,
        memory64: type.isMemory64,
        shared: type.shared,
        pageSizeLog2: type.pageSizeLog2,
      ),
    );
    final imported = <int, List<_CoreItem>>{};
    for (final import in module.imports) {
      final item = switch (import.kind) {
        WasmImportKind.table => table(import.tableType!),
        WasmImportKind.memory => memory(import.memoryType!),
        WasmImportKind.global => global(import.globalType!),
        WasmImportKind.tag => function(import.tagType!.typeIndex, tag: true),
        _ => function(import.functionTypeIndex!, exact: import.isExactFunction),
      };
      result.imports[(import.module, import.name)] = item;
      final kind = import.kind == WasmImportKind.exactFunction
          ? WasmImportKind.function
          : import.kind;
      (imported[kind] ??= []).add(item);
    }
    for (final export in module.exports) {
      final prefix = imported[export.kind] ?? const [];
      final index = export.index - prefix.length;
      if (index < 0) {
        result.exports[export.name] = prefix[export.index];
        continue;
      }
      // Invalid module exports are reported by the Core validator.
      final item = switch (export.kind) {
        WasmExportKind.function
            when index < module.functionTypeIndices.length =>
          function(module.functionTypeIndices[index]),
        WasmExportKind.table when index < module.tables.length => table(
          module.tables[index],
        ),
        WasmExportKind.global when index < module.globals.length => global(
          module.globals[index].type,
        ),
        WasmExportKind.memory when index < module.memories.length => memory(
          module.memories[index],
        ),
        WasmExportKind.tag when index < module.tags.length => function(
          module.tags[index].typeIndex,
          tag: true,
        ),
        _ => null,
      };
      if (item != null) result.exports[export.name] = item;
    }
    return result;
  }
}

// A single source for both bounds checks and linking information. Index
// spaces grow in declaration order, including reexports and aliases.
final class _CoreIndexSpace {
  final types = _CoreTypeScope();
  final modules = <_CoreModuleType?>[];
  final instances = <_CoreExports?>[];
  final _items = <WasmComponentCoreSortKind, List<_CoreItem?>>{};

  int count(WasmComponentCoreSortKind kind) => switch (kind) {
    WasmComponentCoreSortKind.type => types.types.length,
    WasmComponentCoreSortKind.module => modules.length,
    WasmComponentCoreSortKind.instance => instances.length,
    _ => _items[kind]?.length ?? 0,
  };

  void add(WasmComponentCoreSortKind kind, _CoreItem? item) =>
      (_items[kind] ??= []).add(item);

  _CoreItem? item(WasmComponentCoreSortKind kind, int? index) =>
      _entryAt(_items[kind] ?? const [], index);

  _WasmComponentCoreFunctionType? function(int? index) =>
      item(WasmComponentCoreSortKind.function, index)?.signature;

  int? address(int? index) {
    final limits = item(WasmComponentCoreSortKind.memory, index)?.limits;
    return limits == null
        ? null
        : limits.memory64
        ? 0x7e
        : 0x7f;
  }

  void reexport(WasmComponentCoreSortKind kind, int index) {
    switch (kind) {
      case WasmComponentCoreSortKind.module:
        modules.add(_entryAt(modules, index));
      case WasmComponentCoreSortKind.instance:
        instances.add(_entryAt(instances, index));
      default:
        add(kind, item(kind, index));
    }
  }
}

_CoreModuleType? _exportedModule(
  List<_CoreModuleType?> modules,
  WasmComponentSortIndex sort,
) => sort.coreKind == WasmComponentCoreSortKind.module
    ? _entryAt(modules, sort.index)
    : null;
