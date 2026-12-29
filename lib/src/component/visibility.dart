part of 'model.dart';

// Naming is a property of a particular index, not of the underlying definition.
// Two aliases can refer to the same record while only one is externally visible.
enum _Exposure { imported, exported }

final class _ExternVisibility {
  _ExternVisibility(this.scope);
  final WasmComponentTypeScope scope;
  final types = <int, _Exposure>{};
  final instances = <int, _Exposure>{};
  final nested = <WasmComponentTypeDefinition, _Exposure>{};

  void expose(
    int index,
    _Exposure origin,
    _WasmComponentInstanceExportMap? entries,
  ) {
    instances[index] = origin;
    void visit(_WasmComponentInstanceExportMap entries) {
      for (final entry in entries.values) {
        if (entry.typeDefinition case final type?) {
          nested.putIfAbsent(type, () => origin);
        }
        if (entry.instanceExports case final children?) visit(children);
      }
    }

    if (entries != null) visit(entries);
  }

  void alias(WasmComponentAlias alias, int typeIndex, int instanceIndex) {
    if (alias.target.kind == WasmComponentAliasTargetKind.outer &&
        alias.target.componentDepth == 0) {
      final source = types[alias.target.index];
      if (source != null) types[typeIndex] = source;
      return;
    }
    final origin = instances[alias.target.instanceIndex];
    if (origin == null) return;
    if (alias.sort.kind == WasmComponentSortKind.instance) {
      instances[instanceIndex] = origin;
    } else if (alias.sort.kind == WasmComponentSortKind.componentType) {
      types[typeIndex] = origin;
    }
  }

  void check(
    _Exposure origin,
    String path,
    List<WasmComponentValidationError> errors, {
    WasmComponentTypeDefinitionContext? type,
    WasmComponentFunctionTypeContext? function,
    _WasmComponentInstanceExportMap? instance,
  }) {
    if (errors.isNotEmpty) return;
    final check = _VisibleSignature(this, origin);
    final String kind;
    if (function != null && !check.function(function)) {
      kind = 'func';
    } else if (type != null && !check.definition(type)) {
      kind = 'type';
    } else if (instance != null && !check.instance(instance)) {
      kind = 'instance';
    } else {
      return;
    }
    final use = origin == _Exposure.imported ? 'import' : 'export';
    errors.add(
      WasmComponentValidationError(
        path: path,
        message: 'Wasm component $kind not valid to be used as $use.',
      ),
    );
  }
}

final class _VisibleSignature {
  _VisibleSignature(this.names, this.origin);
  final _ExternVisibility names;
  final _Exposure origin;
  final _seen = <WasmComponentTypeDefinitionContext>{};

  bool function(WasmComponentFunctionTypeContext context) {
    final scope = context.typeScope ?? names.scope;
    return _signature(context.functionType, scope);
  }

  bool _signature(WasmComponentFunctionType f, WasmComponentTypeScope scope) =>
      f.params.every((p) => value(p.type, scope)) && value(f.result, scope);

  final _instanceTypes = <WasmComponentTypeDefinition>{};

  bool instance(_WasmComponentInstanceExportMap entries) {
    for (final entry in entries.values) {
      if (entry.typeDefinition case final type?) _instanceTypes.add(type);
    }
    for (final entry in entries.values) {
      final f = entry.functionContext;
      if (f != null && !function(f)) return false;
      final type = entry.typeDefinitionContext;
      if (type != null && !definition(type)) return false;
      final nested = entry.instanceExports;
      if (nested != null && !instance(nested)) return false;
    }
    return true;
  }

  bool value(WasmComponentValueType? value, WasmComponentTypeScope scope) {
    final index = value?.typeIndex;
    final context = scope.definitionContextAt(index);
    if (context == null) return true;
    switch (context.definition.definedValue?.kind) {
      case WasmComponentDefinedValueTypeKind.record:
      case WasmComponentDefinedValueTypeKind.variant:
      case WasmComponentDefinedValueTypeKind.enumeration:
      case WasmComponentDefinedValueTypeKind.flags:
        return _named(scope, index);
      default:
        return definition(context);
    }
  }

  bool _named(WasmComponentTypeScope scope, int? index) {
    if (scope == names.scope) {
      final visibility = names.types[index];
      return visibility == _Exposure.imported || visibility == origin;
    }
    if (scope._instanceNames.contains(index)) return true;
    final target = scope._instanceAliases[index];
    if (target != null) return _named(target.$1, target.$2);
    final definition = scope.definitionAt(index);
    if (_instanceTypes.contains(definition)) return true;
    final visibility = names.nested[definition];
    if (visibility == _Exposure.imported || visibility == origin) return true;
    return names.types.entries.any(
      (entry) =>
          (entry.value == _Exposure.imported || entry.value == origin) &&
          names.scope.definitionAt(entry.key) == definition,
    );
  }

  bool definition(WasmComponentTypeDefinitionContext context) {
    if (!_seen.add(context)) return true;
    final type = context.definition;
    final scope = context.typeScope;
    if (type.instance case final instanceType?) {
      return instance(
        _componentInstanceTypeExportTypeMap(
          instanceType,
          scope.definitions,
          outerTypeScope: scope,
        ),
      );
    }
    if (type.function case final function?) return _signature(function, scope);
    final v = type.definedValue;
    if (v == null) return true;
    if (v.kind == WasmComponentDefinedValueTypeKind.borrow ||
        v.kind == WasmComponentDefinedValueTypeKind.own) {
      return _named(scope, v.typeIndex);
    }
    return v.fields.every((f) => value(f.type, scope)) &&
        v.cases.every((c) => value(c.type, scope)) &&
        v.types.every((t) => value(t, scope)) &&
        value(v.elementType, scope) &&
        value(v.keyType, scope) &&
        value(v.valueType, scope) &&
        value(v.okType, scope) &&
        value(v.errorType, scope);
  }
}
