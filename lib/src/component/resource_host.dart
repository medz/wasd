import 'model.dart';
import 'integer_bounds.dart';
import 'resource_table.dart';

/// Core representation type for a component resource.
enum ComponentResourceRepresentation {
  /// No decoded representation constraint is known.
  unconstrained(null),

  /// Core `i32` representation.
  i32(0x7f),

  /// Core `i64` representation.
  i64(0x7e),

  /// Core `f32` representation.
  f32(0x7d),

  /// Core `f64` representation.
  f64(0x7c);

  const ComponentResourceRepresentation(this.coreValueTypeCode);

  /// Component binary core value type code, when known.
  final int? coreValueTypeCode;

  /// Returns the representation for a component core value type [code].
  static ComponentResourceRepresentation fromCoreValueTypeCode(int? code) {
    for (final representation in values) {
      if (representation.coreValueTypeCode == code) {
        return representation;
      }
    }
    throw StateError(
      'Unsupported component resource representation type: $code.',
    );
  }
}

/// Ownership flavor of a resource handle in a canonical adapter signature.
enum ComponentResourceHandleKind {
  /// Owned resource handle.
  own,

  /// Borrowed resource handle.
  borrow,
}

/// Binds component resource type indexes to a component resource table.
///
/// This is the first execution-facing layer above [ComponentResourceTable]:
/// decoded canonical resource definitions are resolved against table-local
/// nominal resource types, then exposed as executable resource operations.
final class ComponentResourceHost {
  /// Creates a resource host backed by [table] or a new resource table.
  ComponentResourceHost({ComponentResourceTable? table})
    : table = table ?? ComponentResourceTable();

  /// Resource table used by this host.
  final ComponentResourceTable table;

  final Map<int, _RegisteredResourceType> _resourceTypes =
      <int, _RegisteredResourceType>{};

  /// Defines the host resource type for a component type index.
  ComponentResourceType<T> defineResourceType<T extends Object>(
    int componentTypeIndex,
    String name, {
    void Function(T resource)? onDrop,
  }) {
    return _defineResourceType<T>(
      componentTypeIndex,
      name,
      representation: ComponentResourceRepresentation.unconstrained,
      onDrop: onDrop,
    );
  }

  /// Defines a host resource type from a decoded component resource type.
  ComponentResourceType<T> defineResourceTypeFromComponent<T extends Object>(
    Component component,
    int componentTypeIndex,
    String name, {
    void Function(T resource)? onDrop,
  }) {
    final resource = _decodedResourceType(component, componentTypeIndex);
    return _defineResourceType<T>(
      componentTypeIndex,
      name,
      representation: _resourceRepresentation(resource),
      onDrop: onDrop,
    );
  }

  /// Returns the component resource type bindings in component type-index order.
  List<ComponentResourceBinding> componentResourceBindings(
    Component component,
  ) {
    final bindings = <ComponentResourceBinding>[];
    final definitions = component.componentTypeIndexDefinitions;
    for (
      var componentTypeIndex = 0;
      componentTypeIndex < definitions.length;
      componentTypeIndex++
    ) {
      final definition = definitions[componentTypeIndex];
      final resource = definition.resource;
      if (definition.kind != ComponentTypeKind.resource || resource == null) {
        continue;
      }
      bindings.add(
        ComponentResourceBinding(
          componentTypeIndex: componentTypeIndex,
          name: 'resource[$componentTypeIndex]',
          representation: _resourceRepresentation(resource),
          isAbstract: resource.isAbstract,
        ),
      );
    }
    return List<ComponentResourceBinding>.unmodifiable(bindings);
  }

  /// Reports resource handles used by canonical `lift` and `lower` adapters.
  ///
  /// This is a planning API for component hosts: it walks the decoded
  /// canonical adapter function signatures and returns every `own` or `borrow`
  /// resource handle with the decoded resource binding when one is available.
  List<ComponentResourceUse> componentCanonicalResourceUses(
    Component component, {
    Iterable<ComponentResourceBinding>? resourceBindings,
  }) {
    final componentBindingsByTypeIndex = <int, ComponentResourceBinding>{
      for (final binding
          in resourceBindings ?? componentResourceBindings(component))
        binding.componentTypeIndex: binding,
    };
    final componentTypeIndexes = Map<ComponentTypeDefinition, int>.identity();
    final componentDefinitions = component.componentTypeIndexDefinitions;
    for (var index = 0; index < componentDefinitions.length; index++) {
      componentTypeIndexes.putIfAbsent(
        componentDefinitions[index],
        () => index,
      );
    }
    final bindingsByDefinition =
        <ComponentTypeDefinition, ComponentResourceBinding>{
          for (final entry in componentTypeIndexes.entries)
            entry.key: ?componentBindingsByTypeIndex[entry.value],
        };
    final uses = <ComponentResourceUse>[];

    for (
      var canonicalIndex = 0;
      canonicalIndex < component.canonicalDefinitions.length;
      canonicalIndex++
    ) {
      final definition = component.canonicalDefinitions[canonicalIndex];
      final context = _canonicalAdapterFunctionTypeContext(
        component,
        definition,
      );
      if (context == null) {
        continue;
      }
      final functionType = context.functionType;
      final definitions = context.typeDefinitions;
      final nestedResourceIndexes =
          Map<ComponentTypeDefinition, int>.identity();
      // Nested signatures may reuse the same numeric index for distinct
      // resources. Keep their nominal definitions distinct in adapter layouts.
      var nextResourceIndex = componentDefinitions.length;
      int resourceIndex(ComponentTypeDefinition resource) =>
          componentTypeIndexes[resource] ??
          nestedResourceIndexes.putIfAbsent(
            resource,
            () => nextResourceIndex++,
          );
      for (
        var paramIndex = 0;
        paramIndex < functionType.params.length;
        paramIndex++
      ) {
        final param = functionType.params[paramIndex];
        _collectResourceUses(
          param.type,
          definitions,
          bindingsByDefinition,
          typeScope: context.typeScope,
          resourceIndex: resourceIndex,
          canonicalIndex: canonicalIndex,
          canonicalKind: definition.kind,
          path: _canonicalParamPath(canonicalIndex, paramIndex, param.label),
          uses: uses,
          visiting: <Object>{},
        );
      }

      _collectResourceUses(
        functionType.result,
        definitions,
        bindingsByDefinition,
        typeScope: context.typeScope,
        resourceIndex: resourceIndex,
        canonicalIndex: canonicalIndex,
        canonicalKind: definition.kind,
        path: 'canonical[$canonicalIndex].result',
        uses: uses,
        visiting: <Object>{},
      );
    }

    return List<ComponentResourceUse>.unmodifiable(uses);
  }

  /// Defines all decoded component resource types from one component scan.
  List<ComponentResourceType<T>> defineComponentResourceTypes<T extends Object>(
    Component component, {
    String Function(ComponentResourceBinding binding)? nameForBinding,
    void Function(ComponentResourceBinding binding, T resource)? onDrop,
  }) {
    return defineResourceBindings<T>(
      componentResourceBindings(component),
      nameForBinding: nameForBinding,
      onDrop: onDrop,
    );
  }

  /// Defines resource types from a prepared component resource binding list.
  List<ComponentResourceType<T>> defineResourceBindings<T extends Object>(
    Iterable<ComponentResourceBinding> bindings, {
    String Function(ComponentResourceBinding binding)? nameForBinding,
    void Function(ComponentResourceBinding binding, T resource)? onDrop,
  }) {
    final bindingList = bindings is List<ComponentResourceBinding>
        ? bindings
        : bindings.toList(growable: false);
    checkResourceBindingsAvailable(bindingList);
    final types = <ComponentResourceType<T>>[];
    for (final binding in bindingList) {
      types.add(
        _defineResourceType<T>(
          binding.componentTypeIndex,
          nameForBinding?.call(binding) ?? binding.name,
          representation: binding.representation,
          onDrop: onDrop == null
              ? null
              : (resource) => onDrop(binding, resource),
        ),
      );
    }
    return List<ComponentResourceType<T>>.unmodifiable(types);
  }

  /// Creates an instance-local resource binding without mutating index state.
  ComponentResourceBindingSet<T> createResourceBindingSet<T extends Object>(
    Iterable<ComponentResourceBinding> bindings, {
    String Function(ComponentResourceBinding binding)? nameForBinding,
    void Function(ComponentResourceBinding binding, T resource)? onDrop,
  }) {
    final bindingList = bindings is List<ComponentResourceBinding>
        ? bindings
        : bindings.toList(growable: false);
    _checkResourceBindingDescriptors(bindingList);
    final resolvedNames = <String>[];
    final seenNames = <String>{};
    for (final binding in bindingList) {
      final name = nameForBinding?.call(binding) ?? binding.name;
      if (!seenNames.add(name)) {
        throw StateError(
          'Component resource name $name is bound more than once.',
        );
      }
      resolvedNames.add(name);
    }
    final types = <ComponentResourceType<T>>[];
    final registered = <int, _RegisteredResourceType>{};
    for (var index = 0; index < bindingList.length; index++) {
      final binding = bindingList[index];
      final type = table.defineType<T>(
        resolvedNames[index],
        onDrop: onDrop == null ? null : (resource) => onDrop(binding, resource),
      );
      types.add(type);
      registered[binding.componentTypeIndex] = _RegisteredResourceType<T>(
        type,
        binding.representation,
      );
    }
    return ComponentResourceBindingSet<T>._(
      table: table,
      resourceTypes: List<ComponentResourceType<T>>.unmodifiable(types),
      registeredTypes: Map<int, _RegisteredResourceType>.unmodifiable(
        registered,
      ),
    );
  }

  /// Throws if [bindings] cannot be added to this host's legacy index registry.
  ///
  /// Instance-local bindings should use [createResourceBindingSet], which does
  /// not reserve component-local type indexes on the shared host.
  void checkResourceBindingsAvailable(
    Iterable<ComponentResourceBinding> bindings,
  ) {
    final bindingList = bindings is List<ComponentResourceBinding>
        ? bindings
        : bindings.toList(growable: false);
    _checkResourceBindingDescriptors(bindingList);
    for (final binding in bindingList) {
      final componentTypeIndex = binding.componentTypeIndex;
      if (_resourceTypes.containsKey(componentTypeIndex)) {
        throw StateError(
          'Component resource type index $componentTypeIndex is already bound.',
        );
      }
    }
  }

  void _checkResourceBindingDescriptors(
    Iterable<ComponentResourceBinding> bindings,
  ) {
    final seen = <int>{};
    for (final binding in bindings) {
      final componentTypeIndex = binding.componentTypeIndex;
      if (componentTypeIndex < 0) {
        throw StateError(
          'Component resource type index $componentTypeIndex is invalid.',
        );
      }
      if (!seen.add(componentTypeIndex)) {
        throw StateError(
          'Component resource type index $componentTypeIndex is bound more than once.',
        );
      }
    }
  }

  ComponentResourceType<T> _defineResourceType<T extends Object>(
    int componentTypeIndex,
    String name, {
    required ComponentResourceRepresentation representation,
    void Function(T resource)? onDrop,
  }) {
    if (_resourceTypes.containsKey(componentTypeIndex)) {
      throw StateError(
        'Component resource type index $componentTypeIndex is already bound.',
      );
    }
    final type = table.defineType<T>(name, onDrop: onDrop);
    _resourceTypes[componentTypeIndex] = _RegisteredResourceType<T>(
      type,
      representation,
    );
    return type;
  }

  /// Binds a decoded canonical resource definition to an executable operation.
  ComponentCanonicalResourceOperation bindCanonicalDefinition(
    ComponentCanonicalDefinition definition,
  ) {
    if (!_isResourceCanonicalKind(definition.kind)) {
      throw UnsupportedError(
        'Wasm component canonical ${definition.kind.name} is not a resource operation.',
      );
    }
    final typeIndex = definition.typeIndex;
    final resourceType = typeIndex == null ? null : _resourceTypes[typeIndex];
    if (typeIndex == null || resourceType == null) {
      throw StateError('Unknown component resource type index: $typeIndex.');
    }
    return ComponentCanonicalResourceOperation._(
      table: table,
      kind: definition.kind,
      componentTypeIndex: typeIndex,
      resourceType: resourceType,
    );
  }

  /// Binds all decoded canonical resource definitions in [component].
  ComponentCanonicalResourceProgram bindCanonicalDefinitions(
    Component component,
  ) {
    return ComponentCanonicalResourceProgram(
      operations: List<ComponentCanonicalResourceOperation>.unmodifiable([
        for (final definition in component.canonicalDefinitions)
          bindCanonicalDefinition(definition),
      ]),
    );
  }
}

/// A decoded component resource type that can be bound to a host type.
final class ComponentResourceBinding {
  /// Creates a resource binding descriptor.
  const ComponentResourceBinding({
    required this.componentTypeIndex,
    required this.name,
    required this.representation,
    required this.isAbstract,
  });

  /// Component type index of the resource.
  final int componentTypeIndex;

  /// Stable debug name for this component resource.
  final String name;

  /// Core representation constraint decoded for this resource.
  final ComponentResourceRepresentation representation;

  /// Whether this resource was introduced without a concrete core
  /// representation.
  final bool isAbstract;
}

/// Resource types and canonical bindings owned by one component instance.
final class ComponentResourceBindingSet<T extends Object> {
  const ComponentResourceBindingSet._({
    required this.table,
    required this.resourceTypes,
    required Map<int, _RegisteredResourceType> registeredTypes,
  }) : _registeredTypes = registeredTypes;

  /// Shared resource table that stores handles created by this binding.
  final ComponentResourceTable table;

  /// Nominal resource types defined for this component instance.
  final List<ComponentResourceType<T>> resourceTypes;

  final Map<int, _RegisteredResourceType> _registeredTypes;

  /// Binds [definition] against this instance's local type index space.
  ComponentCanonicalResourceOperation bindCanonicalDefinition(
    ComponentCanonicalDefinition definition,
  ) {
    if (!_isResourceCanonicalKind(definition.kind)) {
      throw UnsupportedError(
        'Wasm component canonical ${definition.kind.name} is not a resource operation.',
      );
    }
    final typeIndex = definition.typeIndex;
    final resourceType = typeIndex == null ? null : _registeredTypes[typeIndex];
    if (typeIndex == null || resourceType == null) {
      throw StateError('Unknown component resource type index: $typeIndex.');
    }
    return ComponentCanonicalResourceOperation._(
      table: table,
      kind: definition.kind,
      componentTypeIndex: typeIndex,
      resourceType: resourceType,
    );
  }
}

/// One resource handle occurrence in a canonical adapter signature.
final class ComponentResourceUse {
  /// Creates a decoded resource-use descriptor.
  const ComponentResourceUse({
    required this.canonicalIndex,
    required this.canonicalKind,
    required this.path,
    required this.handleKind,
    required this.resourceTypeIndex,
    required this.binding,
    this.resourceTypeDefinition,
  });

  /// Canonical definition index containing this handle.
  final int canonicalIndex;

  /// Canonical definition kind containing this handle.
  final ComponentCanonicalKind canonicalKind;

  /// Stable debug path to the handle within the canonical adapter signature.
  final String path;

  /// Whether this is an owned or borrowed handle.
  final ComponentResourceHandleKind handleKind;

  /// Component type index, or an adapter-local index for a nested resource.
  final int resourceTypeIndex;

  /// Nominal resource definition retained when a signature crosses type scopes.
  final ComponentTypeDefinition? resourceTypeDefinition;

  /// Decoded resource binding, or `null` when the component is not valid
  /// enough to resolve the handle to a resource type.
  final ComponentResourceBinding? binding;
}

/// Executable resource-only canonical program for a decoded component.
final class ComponentCanonicalResourceProgram {
  /// Creates a canonical resource program from ordered [operations].
  const ComponentCanonicalResourceProgram({required this.operations});

  /// Resource operations in component canonical definition order.
  final List<ComponentCanonicalResourceOperation> operations;

  /// Invokes the canonical resource operation at [canonicalIndex].
  Object? invoke(int canonicalIndex, List<Object?> args) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical resource index: $canonicalIndex.',
      );
    }
    final operation = operations[canonicalIndex];
    switch (operation.kind) {
      case ComponentCanonicalKind.resourceNew:
        _expectArity(canonicalIndex, args, 1);
        final representation = args.single;
        if (representation == null) {
          throw StateError(
            'Component canonical resource.new requires a representation.',
          );
        }
        return operation.resourceNew(representation);
      case ComponentCanonicalKind.resourceRep:
        _expectArity(canonicalIndex, args, 1);
        return operation.resourceRep(
          _expectHandle(canonicalIndex, args.single),
        );
      case ComponentCanonicalKind.resourceDrop:
        _expectArity(canonicalIndex, args, 1);
        operation.resourceDrop(_expectHandle(canonicalIndex, args.single));
        return null;
      default:
        throw UnsupportedError(
          'Wasm component canonical ${operation.kind.name} is not executable by the resource program.',
        );
    }
  }
}

/// Executable form of a canonical resource operation.
final class ComponentCanonicalResourceOperation {
  const ComponentCanonicalResourceOperation._({
    required this.table,
    required this.kind,
    required this.componentTypeIndex,
    required _RegisteredResourceType resourceType,
  }) : _resourceType = resourceType;

  /// Resource table used by this operation.
  final ComponentResourceTable table;

  /// Canonical resource operation kind.
  final ComponentCanonicalKind kind;

  /// Component type index the operation targets.
  final int componentTypeIndex;

  final _RegisteredResourceType _resourceType;

  /// Executes `resource.new`.
  int resourceNew(Object representation) {
    _requireKind(ComponentCanonicalKind.resourceNew);
    return _resourceType.resourceNew(table, representation);
  }

  /// Executes `resource.rep`.
  Object resourceRep(int handle) {
    _requireKind(ComponentCanonicalKind.resourceRep);
    return _resourceType.resourceRep(table, handle);
  }

  /// Executes `resource.drop`.
  void resourceDrop(int handle) {
    _requireKind(ComponentCanonicalKind.resourceDrop);
    _resourceType.resourceDrop(table, handle);
  }

  void _requireKind(ComponentCanonicalKind expected) {
    if (kind != expected) {
      throw StateError(
        'Component canonical ${kind.name} cannot execute ${expected.name}.',
      );
    }
  }
}

bool _isResourceCanonicalKind(ComponentCanonicalKind kind) =>
    kind == ComponentCanonicalKind.resourceNew ||
    kind == ComponentCanonicalKind.resourceRep ||
    kind == ComponentCanonicalKind.resourceDrop;

ComponentFunctionTypeContext? _canonicalAdapterFunctionTypeContext(
  Component component,
  ComponentCanonicalDefinition definition,
) {
  switch (definition.kind) {
    case ComponentCanonicalKind.lift:
      final context = component.componentTypeIndexScope.definitionContextAt(
        definition.typeIndex,
      );
      final functionType = context?.definition.function;
      return functionType == null
          ? null
          : ComponentFunctionTypeContext(
              functionType: functionType,
              typeDefinitions: context!.typeScope.definitions,
              typeScope: context.typeScope,
            );
    case ComponentCanonicalKind.lower:
      final functionIndex = definition.functionIndex;
      if (functionIndex == null ||
          functionIndex < 0 ||
          functionIndex >=
              component.componentFunctionIndexTypeContexts.length) {
        return null;
      }
      return component.componentFunctionIndexTypeContexts[functionIndex];
    default:
      return null;
  }
}

String _canonicalParamPath(int canonicalIndex, int paramIndex, String label) {
  final base = 'canonical[$canonicalIndex].param[$paramIndex]';
  return label.isEmpty ? base : '$base.$label';
}

void _collectResourceUses(
  ComponentValueType? valueType,
  List<ComponentTypeDefinition> definitions,
  Map<ComponentTypeDefinition, ComponentResourceBinding> bindingsByDefinition, {
  required ComponentTypeScope? typeScope,
  required int Function(ComponentTypeDefinition resource) resourceIndex,
  required int canonicalIndex,
  required ComponentCanonicalKind canonicalKind,
  required String path,
  required List<ComponentResourceUse> uses,
  required Set<Object> visiting,
}) {
  if (valueType == null || valueType.kind == ComponentValueTypeKind.primitive) {
    return;
  }

  final typeIndex = valueType.typeIndex;
  final context = typeScope?.definitionContextAt(typeIndex);
  final key = context ?? typeIndex;
  if (typeIndex == null ||
      typeIndex < 0 ||
      (context == null && typeIndex >= definitions.length) ||
      !visiting.add(key!)) {
    return;
  }

  final definition = context?.definition ?? definitions[typeIndex];
  final definedValue = definition.definedValue;
  if (definition.kind == ComponentTypeKind.definedValue &&
      definedValue != null) {
    _collectDefinedValueResourceUses(
      definedValue,
      definitions,
      bindingsByDefinition,
      typeScope: context?.typeScope ?? typeScope,
      resourceIndex: resourceIndex,
      canonicalIndex: canonicalIndex,
      canonicalKind: canonicalKind,
      path: path,
      uses: uses,
      visiting: visiting,
    );
  }
  visiting.remove(key);
}

void _collectDefinedValueResourceUses(
  ComponentDefinedValueType definedValue,
  List<ComponentTypeDefinition> definitions,
  Map<ComponentTypeDefinition, ComponentResourceBinding> bindingsByDefinition, {
  required ComponentTypeScope? typeScope,
  required int Function(ComponentTypeDefinition resource) resourceIndex,
  required int canonicalIndex,
  required ComponentCanonicalKind canonicalKind,
  required String path,
  required List<ComponentResourceUse> uses,
  required Set<Object> visiting,
}) {
  switch (definedValue.kind) {
    case ComponentDefinedValueTypeKind.own:
    case ComponentDefinedValueTypeKind.borrow:
      final resourceTypeIndex = definedValue.typeIndex;
      if (resourceTypeIndex == null || resourceTypeIndex < 0) {
        return;
      }
      final resourceDefinition =
          typeScope?.definitionAt(resourceTypeIndex) ??
          (resourceTypeIndex < definitions.length
              ? definitions[resourceTypeIndex]
              : null);
      uses.add(
        ComponentResourceUse(
          canonicalIndex: canonicalIndex,
          canonicalKind: canonicalKind,
          path: path,
          handleKind: definedValue.kind == ComponentDefinedValueTypeKind.own
              ? ComponentResourceHandleKind.own
              : ComponentResourceHandleKind.borrow,
          resourceTypeIndex: resourceDefinition == null
              ? resourceTypeIndex
              : resourceIndex(resourceDefinition),
          resourceTypeDefinition: resourceDefinition,
          binding: bindingsByDefinition[resourceDefinition],
        ),
      );
      return;
    case ComponentDefinedValueTypeKind.record:
      for (final field in definedValue.fields) {
        _collectResourceUses(
          field.type,
          definitions,
          bindingsByDefinition,
          typeScope: typeScope,
          resourceIndex: resourceIndex,
          canonicalIndex: canonicalIndex,
          canonicalKind: canonicalKind,
          path: '$path.${field.label}',
          uses: uses,
          visiting: visiting,
        );
      }
      return;
    case ComponentDefinedValueTypeKind.variant:
      for (var i = 0; i < definedValue.cases.length; i++) {
        final case_ = definedValue.cases[i];
        _collectResourceUses(
          case_.type,
          definitions,
          bindingsByDefinition,
          typeScope: typeScope,
          resourceIndex: resourceIndex,
          canonicalIndex: canonicalIndex,
          canonicalKind: canonicalKind,
          path: '$path.case[$i].${case_.label}',
          uses: uses,
          visiting: visiting,
        );
      }
      return;
    case ComponentDefinedValueTypeKind.map:
      _collectResourceUses(
        definedValue.keyType,
        definitions,
        bindingsByDefinition,
        typeScope: typeScope,
        resourceIndex: resourceIndex,
        canonicalIndex: canonicalIndex,
        canonicalKind: canonicalKind,
        path: '$path.key',
        uses: uses,
        visiting: visiting,
      );
      _collectResourceUses(
        definedValue.valueType,
        definitions,
        bindingsByDefinition,
        typeScope: typeScope,
        resourceIndex: resourceIndex,
        canonicalIndex: canonicalIndex,
        canonicalKind: canonicalKind,
        path: '$path.value',
        uses: uses,
        visiting: visiting,
      );
      return;
    case ComponentDefinedValueTypeKind.list:
    case ComponentDefinedValueTypeKind.fixedList:
    case ComponentDefinedValueTypeKind.option:
    case ComponentDefinedValueTypeKind.stream:
    case ComponentDefinedValueTypeKind.future:
      _collectResourceUses(
        definedValue.elementType,
        definitions,
        bindingsByDefinition,
        typeScope: typeScope,
        resourceIndex: resourceIndex,
        canonicalIndex: canonicalIndex,
        canonicalKind: canonicalKind,
        path: '$path.element',
        uses: uses,
        visiting: visiting,
      );
      return;
    case ComponentDefinedValueTypeKind.tuple:
      for (var i = 0; i < definedValue.types.length; i++) {
        _collectResourceUses(
          definedValue.types[i],
          definitions,
          bindingsByDefinition,
          typeScope: typeScope,
          resourceIndex: resourceIndex,
          canonicalIndex: canonicalIndex,
          canonicalKind: canonicalKind,
          path: '$path.item[$i]',
          uses: uses,
          visiting: visiting,
        );
      }
      return;
    case ComponentDefinedValueTypeKind.result:
      _collectResourceUses(
        definedValue.okType,
        definitions,
        bindingsByDefinition,
        typeScope: typeScope,
        resourceIndex: resourceIndex,
        canonicalIndex: canonicalIndex,
        canonicalKind: canonicalKind,
        path: '$path.ok',
        uses: uses,
        visiting: visiting,
      );
      _collectResourceUses(
        definedValue.errorType,
        definitions,
        bindingsByDefinition,
        typeScope: typeScope,
        resourceIndex: resourceIndex,
        canonicalIndex: canonicalIndex,
        canonicalKind: canonicalKind,
        path: '$path.error',
        uses: uses,
        visiting: visiting,
      );
      return;
    case ComponentDefinedValueTypeKind.primitive:
    case ComponentDefinedValueTypeKind.flags:
    case ComponentDefinedValueTypeKind.enumeration:
      return;
  }
}

final class _RegisteredResourceType<T extends Object> {
  const _RegisteredResourceType(this.type, this.representation);

  final ComponentResourceType<T> type;
  final ComponentResourceRepresentation representation;

  int resourceNew(ComponentResourceTable table, Object representation) {
    _validateRepresentation(type.name, this.representation, representation);
    if (representation is! T) {
      throw StateError(
        'Component resource ${type.name} expected $T representation.',
      );
    }
    return table.resourceNew<T>(type, representation);
  }

  Object resourceRep(ComponentResourceTable table, int handle) {
    return table.resourceRep<T>(type, handle);
  }

  void resourceDrop(ComponentResourceTable table, int handle) {
    table.resourceDrop<T>(type, handle);
  }
}

ComponentResourceDefinition _decodedResourceType(
  Component component,
  int componentTypeIndex,
) {
  if (componentTypeIndex < 0 ||
      componentTypeIndex >= component.componentTypeIndexDefinitions.length) {
    throw StateError(
      'Unknown component resource type index: $componentTypeIndex.',
    );
  }
  final definition =
      component.componentTypeIndexDefinitions[componentTypeIndex];
  final resource = definition.resource;
  if (definition.kind != ComponentTypeKind.resource || resource == null) {
    throw StateError(
      'component type index $componentTypeIndex is not a resource type.',
    );
  }
  return resource;
}

ComponentResourceRepresentation _resourceRepresentation(
  ComponentResourceDefinition resource,
) {
  return resource.isAbstract
      ? ComponentResourceRepresentation.unconstrained
      : ComponentResourceRepresentation.fromCoreValueTypeCode(
          resource.representationTypeCode,
        );
}

void _validateRepresentation(
  String name,
  ComponentResourceRepresentation representation,
  Object value,
) {
  switch (representation) {
    case ComponentResourceRepresentation.unconstrained:
      return;
    case ComponentResourceRepresentation.i32:
      if (value is int && value >= -0x80000000 && value <= 0x7fffffff) {
        return;
      }
    case ComponentResourceRepresentation.i64:
      if (componentIsI64Int(value)) {
        return;
      }
    case ComponentResourceRepresentation.f32:
    case ComponentResourceRepresentation.f64:
      if (value is num) {
        return;
      }
  }
  throw StateError(
    'Component resource $name expected ${representation.name} representation.',
  );
}

void _expectArity(int canonicalIndex, List<Object?> args, int expected) {
  if (args.length != expected) {
    throw StateError(
      'Component canonical resource index $canonicalIndex expected '
      '$expected arguments, got ${args.length}.',
    );
  }
}

int _expectHandle(int canonicalIndex, Object? value) {
  if (value is int) {
    return value;
  }
  throw StateError(
    'Component canonical resource index $canonicalIndex expected an i32 handle.',
  );
}

/// Explicit host registrations supplied through the existing resource API.
extension ComponentCanonicalRegisteredResourceTypes on ComponentResourceHost {
  /// Reads only explicit registrations; diagnostic names never define identity.
  ComponentResourceType<Object>? canonicalRegisteredTypeAt(int index) =>
      _resourceTypes[index]?.type;
}

/// Internal nominal lookup for the concrete definitions of one instance.
extension ComponentCanonicalResourceBindingTypes<T extends Object>
    on ComponentResourceBindingSet<T> {
  /// Returns the already-created token for this local resource definition.
  ComponentResourceType<Object> canonicalResourceTypeAt(int index) =>
      _registeredTypes[index]!.type;
}
