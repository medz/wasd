part of 'model.dart';

// Naming is a property of a particular index, not of the underlying definition.
// Two aliases can refer to the same record while only one is externally visible.
enum _Exposure { imported, exported }

final class _ExternVisibility {
  _ExternVisibility(this.scope);
  final ComponentTypeScope scope;
  final types = <int, _Exposure>{};
  final instances = <int, _Exposure>{};
  final nested = <ComponentTypeDefinition, _Exposure>{};

  void expose(
    int index,
    _Exposure origin,
    _ComponentInstanceExportMap? entries,
  ) {
    instances[index] = origin;
    void visit(_ComponentInstanceExportMap entries) {
      for (final entry in entries.values) {
        if (entry.typeDefinition case final type?) {
          nested.putIfAbsent(type, () => origin);
        }
        if (entry.instanceExports case final children?) visit(children);
      }
    }

    if (entries != null) visit(entries);
  }

  void alias(ComponentAlias alias, int typeIndex, int instanceIndex) {
    if (alias.target.kind == ComponentAliasTargetKind.outer &&
        alias.target.componentDepth == 0) {
      final source = types[alias.target.index];
      if (source != null) types[typeIndex] = source;
      return;
    }
    final origin = instances[alias.target.instanceIndex];
    if (origin == null) return;
    if (alias.sort.kind == ComponentSortKind.instance) {
      instances[instanceIndex] = origin;
    } else if (alias.sort.kind == ComponentSortKind.componentType) {
      types[typeIndex] = origin;
    }
  }

  void check(
    _Exposure origin,
    String path,
    List<ComponentValidationError> errors, {
    ComponentTypeDefinitionContext? type,
    ComponentFunctionTypeContext? function,
    _ComponentInstanceExportMap? instance,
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
      ComponentValidationError(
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
  final _seen = <ComponentTypeDefinitionContext>{};

  bool function(ComponentFunctionTypeContext context) {
    final scope = context.typeScope ?? names.scope;
    return _signature(context.functionType, scope);
  }

  bool _signature(ComponentFunctionType f, ComponentTypeScope scope) =>
      f.params.every((p) => value(p.type, scope)) && value(f.result, scope);

  final _instanceTypes = <ComponentTypeDefinition>{};

  bool instance(_ComponentInstanceExportMap entries) {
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

  bool value(ComponentValueType? value, ComponentTypeScope scope) {
    final index = value?.typeIndex;
    final context = scope.definitionContextAt(index);
    if (context == null) return true;
    switch (context.definition.definedValue?.kind) {
      case ComponentDefinedValueTypeKind.record:
      case ComponentDefinedValueTypeKind.variant:
      case ComponentDefinedValueTypeKind.enumeration:
      case ComponentDefinedValueTypeKind.flags:
        return _named(scope, index);
      default:
        return definition(context);
    }
  }

  bool _named(ComponentTypeScope scope, int? index) {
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

  bool definition(ComponentTypeDefinitionContext context) {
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
    if (v.kind == ComponentDefinedValueTypeKind.borrow ||
        v.kind == ComponentDefinedValueTypeKind.own) {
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
