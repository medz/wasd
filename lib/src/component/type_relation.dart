part of 'model.dart';

typedef _ResourceBindings =
    Map<ComponentTypeDefinition, ComponentTypeDefinition>;
typedef _TypePair = (
  ComponentTypeDefinitionContext,
  ComponentTypeDefinitionContext,
);

// Each comparison either succeeds (null) or reports the first differing
// declaration and its nested cause. Bindings are specific to an instantiation.
final class _ComponentTypeRelation {
  _ComponentTypeRelation([_ResourceBindings? bindings])
    : resources = bindings ?? {};
  final _ResourceBindings resources;

  String? function(
    ComponentFunctionType expected,
    ComponentFunctionType actual,
    ComponentTypeScope expectedScope,
    ComponentTypeScope actualScope,
  ) {
    if (expected.isAsync != actual.isAsync) {
      return 'mismatch in function async qualifier';
    }
    if (expected.params.length != actual.params.length) {
      return 'expected ${expected.params.length} parameters, found ${actual.params.length}';
    }
    for (var i = 0; i < expected.params.length; i++) {
      final left = expected.params[i];
      final right = actual.params[i];
      if (left.label != right.label) {
        return 'expected parameter named `${left.label}`, found `${right.label}`';
      }
      final reason = value(left.type, right.type, expectedScope, actualScope);
      if (reason != null) {
        return 'type mismatch in function parameter `${left.label}`: $reason';
      }
    }
    if (expected.result == null) {
      return actual.result == null
          ? null
          : 'expected no result, found a result';
    }
    if (actual.result == null) return 'expected a result, found none';
    final reason = value(
      expected.result!,
      actual.result!,
      expectedScope,
      actualScope,
    );
    return reason == null ? null : 'type mismatch with result type: $reason';
  }

  bool typeBound(
    ComponentExternDescriptor descriptor,
    ComponentTypeScope scope,
    int actual,
  ) {
    final definition = scope.definitionAt(actual);
    if (descriptor.boundKind == ComponentExternBoundKind.subtypeResource) {
      return definition?.resource != null;
    }
    final expected = scope.definitionAt(descriptor.typeIndex);
    if (expected == definition) return true;
    if (expected?.definedValue == null || definition?.definedValue == null) {
      return false;
    }
    return value(
          ComponentValueType.typeIndex(descriptor.typeIndex),
          ComponentValueType.typeIndex(actual),
          scope,
          scope,
        ) ==
        null;
  }

  String? component(
    _ComponentSignature? expected,
    _ComponentSignature? actual,
  ) {
    if (expected == null || actual == null) return null;
    // Imports are contravariant. Multiple supplied imports may bind to one
    // expected resource. Normalize those identities before comparing exports.
    final imports = {
      for (final binding in resources.entries) binding.value: binding.key,
    };
    final problem = _ComponentTypeRelation(
      imports,
    ).instance(actual.imports, expected.imports);
    if (problem != null) return problem;
    return _ComponentTypeRelation({
      for (final resource in imports.values) resource: resource,
    }).instance(
      expected.exports,
      _ComponentTypeSubstitution(imports).exports(actual.exports),
    );
  }

  String? instance(
    _ComponentInstanceExportMap? expected,
    _ComponentInstanceExportMap? actual,
  ) {
    if (expected == null || actual == null) return null;
    for (final entry in expected.entries) {
      final name = entry.key;
      final left = entry.value;
      final right = actual[name];
      if (right == null) return 'missing expected export `$name`';
      if (left.sort.kind != right.sort.kind ||
          left.sort.coreKind != right.sort.coreKind) {
        return 'type mismatch in instance export `$name`';
      }
      final expectedType = left.typeDefinition;
      final actualType = right.typeDefinition;
      String? issue;
      if (expectedType?.resource != null) {
        if (actualType?.resource == null) {
          return 'expected resource, found defined type';
        }
        if (expectedType!.resource!.isAbstract) {
          resources.putIfAbsent(expectedType, () => actualType!);
        }
        if (!identical(resources[expectedType] ?? expectedType, actualType)) {
          issue = 'resource types are not the same';
        }
      } else if (expectedType?.definedValue != null) {
        final a = left.typeDefinitionContext;
        final b = right.typeDefinitionContext;
        if (a != null && b != null) {
          issue = value(
            const ComponentValueType.typeIndex(0),
            const ComponentValueType.typeIndex(0),
            ComponentTypeScope._([a]),
            ComponentTypeScope._([b]),
          );
        }
      } else if (left.sort.kind == ComponentSortKind.instance) {
        issue = instance(left.instanceExports, right.instanceExports);
      } else if (left.sort.kind == ComponentSortKind.component) {
        issue = component(left.componentSignature, right.componentSignature);
      } else if (left.module != null && right.module != null) {
        issue = left.module!.mismatch(right.module!);
      }
      if (issue != null) {
        return 'type mismatch in instance export `$name`: $issue';
      }
    }
    // Compare function signatures only after binding the resource exports.
    for (final entry in expected.entries) {
      final left = entry.value.functionContext;
      final right = actual[entry.key]?.functionContext;
      if (left?.typeScope != null && right?.typeScope != null) {
        final issue = function(
          left!.functionType,
          right!.functionType,
          left.typeScope!,
          right.typeScope!,
        );
        if (issue != null) {
          return 'type mismatch in instance export `${entry.key}`: $issue';
        }
      }
    }
    return null;
  }

  String? value(
    ComponentValueType expected,
    ComponentValueType actual,
    ComponentTypeScope expectedScope,
    ComponentTypeScope actualScope, [
    Set<_TypePair>? checked,
  ]) {
    if (identical(expectedScope, actualScope) &&
        expected.kind == actual.kind &&
        expected.primitive == actual.primitive &&
        expected.typeIndex == actual.typeIndex) {
      return null;
    }
    final a = expectedScope.definitionContextAt(expected.typeIndex);
    final b = actualScope.definitionContextAt(actual.typeIndex);
    final left = a?.definition.definedValue;
    final right = b?.definition.definedValue;
    final want = expected.primitive ?? left?.primitive;
    final have = actual.primitive ?? right?.primitive;
    if (want != null && have != null) {
      return want == have
          ? null
          : 'expected primitive `${want.name}` found primitive `${have.name}`';
    }
    if (b?.definition.resource != null) {
      return 'expected defined type, found resource';
    }
    if (want != null || have != null || left?.kind != right?.kind) {
      final expectedName =
          expected.primitive?.name ?? left?.kind.name ?? 'defined type';
      final actualName = have?.name ?? right?.kind.name ?? 'unknown type';
      return 'expected $expectedName, found $actualName';
    }
    if (a == null || b == null || left == null || right == null) {
      return 'unresolved value type';
    }
    if (left.kind == ComponentDefinedValueTypeKind.own ||
        left.kind == ComponentDefinedValueTypeKind.borrow) {
      final resource = a.typeScope.definitionAt(left.typeIndex);
      return resource != null &&
              identical(
                resources[resource] ?? resource,
                b.typeScope.definitionAt(right.typeIndex),
              )
          ? null
          : 'resource types are not the same';
    }
    // Valid type references point backwards. Avoid expanding shared subgraphs
    // repeatedly, e.g. a chain of pairs of identical tuple types.
    final pairs = checked ?? <_TypePair>{};
    if (!pairs.add((a, b))) return null;
    String? compare(ComponentValueType? x, ComponentValueType? y) =>
        x == null || y == null
        ? (x == y ? null : 'mismatch in optional payload')
        : value(x, y, a.typeScope, b.typeScope, pairs);

    if (left.fixedLength != right.fixedLength) {
      return 'mismatch in fixed list lengths';
    }
    final element =
        compare(left.elementType, right.elementType) ??
        compare(left.keyType, right.keyType) ??
        compare(left.valueType, right.valueType);
    if (element != null) return element;
    if (left.kind == ComponentDefinedValueTypeKind.result) {
      for (final (name, x, y) in [
        ('ok', left.okType, right.okType),
        ('err', left.errorType, right.errorType),
      ]) {
        if (x == null && y != null) {
          return 'expected $name type to not be present';
        }
        if (x != null && y == null) {
          return 'expected $name type, but found none';
        }
        final issue = compare(x, y);
        if (issue != null) return 'type mismatch in $name variant: $issue';
      }
    }
    if (left.labels.length != right.labels.length ||
        left.labels.indexed.any((e) => e.$2 != right.labels[e.$1])) {
      final kind = left.kind == ComponentDefinedValueTypeKind.flags
          ? 'flags'
          : 'enum';
      return 'mismatch in $kind elements';
    }
    if (left.fields.length != right.fields.length) {
      return 'expected ${left.fields.length} fields, found ${right.fields.length}';
    }
    for (var i = 0; i < left.fields.length; i++) {
      final x = left.fields[i];
      final y = right.fields[i];
      if (x.label != y.label) {
        return 'expected field name `${x.label}`, found `${y.label}`';
      }
      final issue = compare(x.type, y.type);
      if (issue != null) {
        return 'type mismatch in record field `${x.label}`: $issue';
      }
    }
    if (left.cases.length != right.cases.length) {
      return 'expected ${left.cases.length} cases, found ${right.cases.length}';
    }
    for (var i = 0; i < left.cases.length; i++) {
      final x = left.cases[i];
      final y = right.cases[i];
      if (x.label != y.label) {
        return 'expected case named `${x.label}`, found `${y.label}`';
      }
      if (x.type == null && y.type != null) {
        return 'expected case `${x.label}` to have no type';
      }
      if (x.type != null && y.type == null) {
        return 'expected case `${x.label}` to have a type, found none';
      }
      final issue = compare(x.type, y.type);
      if (issue != null) {
        return 'type mismatch in variant case `${x.label}`: $issue';
      }
    }
    if (left.types.length != right.types.length) {
      return 'expected ${left.types.length} types, found ${right.types.length}';
    }
    for (var i = 0; i < left.types.length; i++) {
      final issue = compare(left.types[i], right.types[i]);
      if (issue != null) return 'type mismatch in tuple field $i: $issue';
    }
    return null;
  }
}
