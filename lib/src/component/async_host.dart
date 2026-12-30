import 'dart:async';
import 'dart:collection';

import 'model.dart';
import '../wasm/memory.dart' as wasm;
import 'async_values.dart';
import 'backpressure.dart';
import 'execution.dart';
import 'integer_bounds.dart';
import 'resource_table.dart';
import 'resource_trap.dart';
import 'string_memory.dart';
import 'unicode_scalar.dart';
import 'value_memory.dart';
import 'waitable_set.dart';

part 'endpoint.dart';

final _canonicalCopyModeKey = Object();

/// Endpoint transfer operations used by canonical value adapters.
abstract interface class ComponentAsyncEndpointBindings {
  /// Validates a readable transfer without consuming its table entry.
  Object peekReadableEndpoint(int componentTypeIndex, int handle);

  /// Undoes an uncommitted readable registration without disposing its value.
  void rollbackReadableEndpoint(int handle);

  /// Lowers a host readable endpoint into this registry.
  int lowerReadableEndpoint(int componentTypeIndex, Object value);

  /// Lifts and transfers a readable endpoint out of this registry.
  Object liftReadableEndpoint(int componentTypeIndex, int handle);
}

/// Internal typed handle boundary used by an executing component instance.
abstract interface class ComponentCanonicalHandleBindings
    implements ComponentAsyncEndpointBindings {
  /// Binds local type indexes to the actual provider of this adapter.
  ComponentCanonicalHandleBindings forCanonicalAdapter(int canonicalIndex);

  /// Moves an owner or creates a call-scoped loan from a guest index.
  int liftResourceHandle(
    int typeIndex,
    int handle, {
    required bool owned,
    String? path,
  });

  /// Installs a host owner or loan in the receiving instance.
  int lowerResourceHandle(
    int typeIndex,
    int handle, {
    required bool owned,
    String? path,
  });

  /// Copies a guest error reference for the current call boundary.
  int liftErrorContextHandle(int handle);

  /// Copies a host error reference into the receiving guest table.
  int lowerErrorContextHandle(int handle);

  /// Commits lifted owners only after the complete value has validated.
  T withHandleLifting<T>(T Function() callback);

  /// Restores host ownership if conversion or its memory store fails.
  T withHandleLowering<T>(T Function() callback);

  /// Keeps loans and internal carriers alive through callback settlement.
  T withHandleCall<T>(
    T Function() callback, {
    void Function(void Function() close)? retain,
  });
}

/// One component instance's async type indexes, sharing its host's backing state.
final class ComponentAsyncValueBindingSet
    implements ComponentAsyncEndpointBindings {
  const ComponentAsyncValueBindingSet._(this._host, this._valueTypes);

  final ComponentAsyncHost _host;
  final Map<int, _RegisteredAsyncValueType> _valueTypes;

  /// Binds a canonical operation against this instance's type indexes.
  ComponentCanonicalAsyncOperation bindCanonicalDefinition(
    ComponentCanonicalDefinition definition,
  ) => _host._bindCanonicalDefinition(definition, _valueTypes);

  _RegisteredAsyncValueType _type(int index) =>
      _valueTypes[index] ??
      (throw StateError('Unknown component async type index: $index.'));

  @override
  int lowerReadableEndpoint(int componentTypeIndex, Object value) =>
      _type(componentTypeIndex).lowerReadableEndpoint(value);

  @override
  Object liftReadableEndpoint(int componentTypeIndex, int handle) =>
      _type(componentTypeIndex).liftReadableEndpoint(handle);

  @override
  Object peekReadableEndpoint(int componentTypeIndex, int handle) =>
      _type(componentTypeIndex).peekReadableEndpoint(handle);

  @override
  void rollbackReadableEndpoint(int handle) =>
      _host.rollbackReadableEndpoint(handle);
}

/// Internal typed value conversion over the existing instance binding registry.
extension ComponentCanonicalAsyncValueBindings
    on ComponentAsyncValueBindingSet {
  /// Checks an embedding argument without binding or transferring its endpoint.
  void checkReadableEndpoint(int typeIndex, Object endpoint) =>
      _type(typeIndex).checkReadableEndpoint(endpoint);

  /// Connects this registry to the executing instance's typed copy boundary.
  void bindCanonicalValues({
    required Object owner,
    required int Function(int) guestIndex,
    required Object Function(ComponentAsyncValueBinding binding) typeKey,
    required List<Object?> Function(
      ComponentAsyncValueBinding binding,
      List<Object?> values,
    )
    lift,
    required void Function(
      ComponentAsyncValueBinding binding,
      List<Object?> values,
      void Function(List<Object?> values) store,
    )
    lower,
    required void Function(ComponentAsyncValueBinding binding, Object? value)
    discard,
  }) {
    final preceding = <_RegisteredAsyncValueType>[];
    for (final valueType in _valueTypes.values) {
      final binding = valueType.binding!;
      valueType.canonicalOwner = owner;
      valueType.guestIndex = guestIndex;
      valueType.runtimeTypeKey = () => typeKey(binding);
      valueType.liftMemoryValues = (values) => lift(binding, values);
      valueType.lowerMemoryValues = (values, store) =>
          lower(binding, values, store);
      valueType.discardMemoryValue = (value) => discard(binding, value);
      final earlier = List<_RegisteredAsyncValueType>.of(preceding);
      valueType.runtimeEquivalent = () {
        final key = valueType.payloadTypeKey;
        for (final previous in earlier) {
          if (previous.kind == valueType.kind &&
              previous.payloadTypeKey == key) {
            return previous;
          }
        }
        return null;
      };
      preceding.add(valueType);
    }
  }
}

/// Binds decoded canonical stream/future definitions to executable primitives.
///
/// This host layer binds validated `stream.*` and `future.*` definitions to
/// typed Dart endpoint primitives, including primitive, owned-resource-handle,
/// composite, and dynamic string/list stream/future memory copies.
final class ComponentAsyncHost implements ComponentAsyncEndpointBindings {
  /// Creates an async host backed by [table] or a new resource table.
  ComponentAsyncHost({
    ComponentResourceTable? table,
    ComponentBackpressure? backpressure,
  }) : table = table ?? ComponentResourceTable(),
       backpressure = backpressure ?? ComponentBackpressure();

  /// Resource table used for handle-backed stream/future endpoints.
  final ComponentResourceTable table;

  /// Shared Component Model async backpressure state.
  final ComponentBackpressure backpressure;
  final _ComponentEndpointWaitables _endpointWaitables =
      _ComponentEndpointWaitables();

  final Map<int, _RegisteredAsyncValueType> _valueTypes =
      <int, _RegisteredAsyncValueType>{};

  /// Defines a component `stream<T>` type for [componentTypeIndex].
  void defineStreamType<T>(
    int componentTypeIndex,
    String name, {
    int? maxBufferedElements,
    void Function()? onDrop,
    void Function(T value)? onDiscard,
  }) {
    _defineType<T>(
      componentTypeIndex,
      name,
      kind: _ComponentAsyncValueKind.stream,
      valueValidator: _ComponentAsyncValueValidator.unconstrained,
      maxBufferedElements: maxBufferedElements,
      onDrop: onDrop,
      onDiscard: onDiscard,
    );
  }

  /// Defines a component `stream<T>` type from a decoded component type.
  void defineStreamTypeFromComponent<T>(
    Component component,
    int componentTypeIndex,
    String name, {
    int? maxBufferedElements,
    void Function()? onDrop,
    void Function(T value)? onDiscard,
  }) {
    final valueValidator = _expectDecodedAsyncType(
      component,
      componentTypeIndex,
      ComponentDefinedValueTypeKind.stream,
    );
    _defineType<T>(
      componentTypeIndex,
      name,
      kind: _ComponentAsyncValueKind.stream,
      valueValidator: valueValidator,
      maxBufferedElements: maxBufferedElements,
      onDrop: onDrop,
      onDiscard: onDiscard,
    );
  }

  /// Resolves a handle-backed async endpoint to its waitable state.
  ComponentWaitable? waitableForHandle(int handle) {
    if (!table.contains(handle)) return null;
    final registered = _endpointWaitables.find(handle);
    if (registered != null) return registered;
    for (final valueType in _valueTypes.values) {
      final waitable = valueType.waitableForHandle(handle);
      if (waitable != null) {
        return waitable;
      }
    }
    return null;
  }

  /// Lowers a host stream or future readable endpoint to a canonical handle.
  @override
  int lowerReadableEndpoint(int componentTypeIndex, Object value) {
    final valueType = _valueTypes[componentTypeIndex];
    if (valueType == null) {
      throw StateError(
        'Unknown component async type index: $componentTypeIndex.',
      );
    }
    return valueType.lowerReadableEndpoint(value);
  }

  /// Lifts a canonical stream or future handle by transferring its endpoint
  /// out of the component resource table.
  @override
  Object liftReadableEndpoint(int componentTypeIndex, int handle) {
    final valueType = _valueTypes[componentTypeIndex];
    if (valueType == null) {
      throw StateError(
        'Unknown component async type index: $componentTypeIndex.',
      );
    }
    return valueType.liftReadableEndpoint(handle);
  }

  /// Validates a readable transfer without consuming its table entry.
  @override
  Object peekReadableEndpoint(int componentTypeIndex, int handle) {
    final valueType = _valueTypes[componentTypeIndex];
    if (valueType == null) {
      throw StateError(
        'Unknown component async type index: $componentTypeIndex.',
      );
    }
    return valueType.peekReadableEndpoint(handle);
  }

  /// Undoes an uncommitted readable registration without disposing its value.
  @override
  void rollbackReadableEndpoint(int handle) {
    final value = table.canonicalValueOf(handle);
    if (value is! ComponentReadableStream &&
        value is! ComponentReadableFuture) {
      throw StateError('Expected a readable endpoint registration.');
    }
    table.take(table.canonicalTypeOf(handle), handle);
    _endpointWaitables.dropHandle(handle);
  }

  /// Defines a component `future<T>` type for [componentTypeIndex].
  void defineFutureType<T>(
    int componentTypeIndex,
    String name, {
    void Function()? onDrop,
    void Function(T value)? onDiscard,
  }) {
    _defineType<T>(
      componentTypeIndex,
      name,
      kind: _ComponentAsyncValueKind.future,
      valueValidator: _ComponentAsyncValueValidator.unconstrained,
      maxBufferedElements: null,
      onDrop: onDrop,
      onDiscard: onDiscard,
    );
  }

  /// Defines a component `future<T>` type from a decoded component type.
  void defineFutureTypeFromComponent<T>(
    Component component,
    int componentTypeIndex,
    String name, {
    void Function()? onDrop,
    void Function(T value)? onDiscard,
  }) {
    final valueValidator = _expectDecodedAsyncType(
      component,
      componentTypeIndex,
      ComponentDefinedValueTypeKind.future,
    );
    _defineType<T>(
      componentTypeIndex,
      name,
      kind: _ComponentAsyncValueKind.future,
      valueValidator: valueValidator,
      maxBufferedElements: null,
      onDrop: onDrop,
      onDiscard: onDiscard,
    );
  }

  /// Returns supported component stream/future bindings in type-index order.
  List<ComponentAsyncValueBinding> componentAsyncValueBindings(
    Component component,
  ) {
    final bindings = <ComponentAsyncValueBinding>[];
    final definitions = component.componentTypeIndexDefinitions;
    for (
      var componentTypeIndex = 0;
      componentTypeIndex < definitions.length;
      componentTypeIndex++
    ) {
      final definitionContext = component.componentTypeIndexScope
          .definitionContextAt(componentTypeIndex);
      final definition =
          definitionContext?.definition ?? definitions[componentTypeIndex];
      final typeScope = definitionContext?.typeScope;
      final definedValue = definition.definedValue;
      if (definition.kind != ComponentTypeKind.definedValue ||
          definedValue == null) {
        continue;
      }
      final kind = switch (definedValue.kind) {
        ComponentDefinedValueTypeKind.stream =>
          ComponentAsyncValueBindingKind.stream,
        ComponentDefinedValueTypeKind.future =>
          ComponentAsyncValueBindingKind.future,
        _ => null,
      };
      if (kind == null) {
        continue;
      }
      final validator =
          _supportedAsyncValueValidatorForElementType(
            definedValue.elementType,
            definitions,
            typeScope: typeScope,
          ) ??
          _supportedAsyncValueValidatorFromFunctionContexts(
            component,
            componentTypeIndex,
          );
      if (validator == null) {
        continue;
      }
      bindings.add(
        ComponentAsyncValueBinding._(
          componentTypeIndex: componentTypeIndex,
          name: '${kind.name}[$componentTypeIndex]',
          kind: kind,
          valueValidator: validator,
          elementType: definedValue.elementType,
          referenceDefinitions: definitions,
          typeScope: typeScope,
        ),
      );
    }
    for (final scopedType in _componentScopedAsyncValueTypes(component)) {
      final validator = _supportedAsyncValueValidatorForElementType(
        scopedType.definedValue.elementType,
        scopedType.referenceDefinitions,
        typeScope: scopedType.typeScope,
      );
      if (validator == null) {
        continue;
      }
      bindings.add(
        ComponentAsyncValueBinding._(
          componentTypeIndex: scopedType.componentTypeIndex,
          name: '${scopedType.kind.name}[${scopedType.componentTypeIndex}]',
          kind: scopedType.kind,
          valueValidator: validator,
          elementType: scopedType.definedValue.elementType,
          referenceDefinitions: scopedType.referenceDefinitions,
          typeScope: scopedType.typeScope,
        ),
      );
    }
    return List<ComponentAsyncValueBinding>.unmodifiable(bindings);
  }

  /// Creates an instance-local registry backed by this host's shared state.
  ComponentAsyncValueBindingSet createAsyncValueBindingSet<T>(
    Iterable<ComponentAsyncValueBinding> bindings, {
    String Function(ComponentAsyncValueBinding binding)? nameForBinding,
    int? Function(ComponentAsyncValueBinding binding)?
    maxBufferedElementsForStream,
    void Function(ComponentAsyncValueBinding binding)? onDrop,
    void Function(ComponentAsyncValueBinding binding, T value)? onDiscard,
  }) {
    final bindingList = bindings.toList(growable: false);
    final seen = <int>{};
    for (final binding in bindingList) {
      final index = binding.componentTypeIndex;
      if (index < 0 || !seen.add(index)) {
        throw StateError(
          'Invalid or duplicate component async type index: $index.',
        );
      }
    }
    // Resolve caller metadata before allocating any nominal endpoint types.
    final prepared = [
      for (final binding in bindingList)
        (
          binding: binding,
          shareable:
              binding._elementType == null ||
              ComponentCanonicalValueMemoryCodec.fromValueType(
                    binding._elementType,
                    binding._referenceDefinitions,
                    typeScope: binding._typeScope,
                  ) !=
                  null,
          name: nameForBinding?.call(binding) ?? binding.name,
          max: binding.kind == ComponentAsyncValueBindingKind.stream
              ? maxBufferedElementsForStream?.call(binding)
              : null,
        ),
    ];
    for (final entry in prepared) {
      final max = entry.max;
      if (max != null && max < 0) {
        throw RangeError.range(max, 0, null, 'maxBufferedElements');
      }
    }
    final valueTypes = <int, _RegisteredAsyncValueType<T>>{};
    for (final entry in prepared) {
      final binding = entry.binding;
      _RegisteredAsyncValueType<T>? equivalentType;
      // Shared resource model definitions do not prove fresh instance identity.
      // Keep resource-bearing payloads isolated by index until that provenance
      // is available; only ordinary value codecs prove backing can be shared.
      if (entry.shareable) {
        for (final previous in prepared) {
          final registered = valueTypes[previous.binding.componentTypeIndex];
          if (previous.shareable &&
              registered != null &&
              binding._equivalentTo(previous.binding)) {
            equivalentType = registered;
            break;
          }
        }
      }
      valueTypes[binding.componentTypeIndex] = _RegisteredAsyncValueType<T>(
        equivalentType: equivalentType,
        binding: binding,
        table: table,
        name: entry.name,
        kind: switch (binding.kind) {
          ComponentAsyncValueBindingKind.stream =>
            _ComponentAsyncValueKind.stream,
          ComponentAsyncValueBindingKind.future =>
            _ComponentAsyncValueKind.future,
        },
        valueValidator: binding._valueValidator,
        maxBufferedElements: entry.max,
        onDrop: onDrop == null ? null : () => onDrop(binding),
        onDiscard: onDiscard == null
            ? null
            : (value) => onDiscard(binding, value),
        endpointWaitables: _endpointWaitables,
      );
    }
    return ComponentAsyncValueBindingSet._(this, Map.unmodifiable(valueTypes));
  }

  /// Defines async value types from a prepared component async binding list.
  void defineAsyncValueBindings<T>(
    Iterable<ComponentAsyncValueBinding> bindings, {
    String Function(ComponentAsyncValueBinding binding)? nameForBinding,
    int? Function(ComponentAsyncValueBinding binding)?
    maxBufferedElementsForStream,
    void Function(ComponentAsyncValueBinding binding)? onDrop,
    void Function(ComponentAsyncValueBinding binding, T value)? onDiscard,
  }) {
    final bindingList = bindings is List<ComponentAsyncValueBinding>
        ? bindings
        : bindings.toList(growable: false);
    checkAsyncValueBindingsAvailable(bindingList);
    for (final binding in bindingList) {
      _defineType<T>(
        binding.componentTypeIndex,
        nameForBinding?.call(binding) ?? binding.name,
        kind: switch (binding.kind) {
          ComponentAsyncValueBindingKind.stream =>
            _ComponentAsyncValueKind.stream,
          ComponentAsyncValueBindingKind.future =>
            _ComponentAsyncValueKind.future,
        },
        valueValidator: binding._valueValidator,
        maxBufferedElements:
            binding.kind == ComponentAsyncValueBindingKind.stream
            ? maxBufferedElementsForStream?.call(binding)
            : null,
        onDrop: onDrop == null ? null : () => onDrop(binding),
        onDiscard: onDiscard == null
            ? null
            : (value) => onDiscard(binding, value),
      );
    }
  }

  /// Throws if [bindings] cannot be defined without mutating this host.
  void checkAsyncValueBindingsAvailable(
    Iterable<ComponentAsyncValueBinding> bindings,
  ) {
    final seen = <int>{};
    for (final binding in bindings) {
      final componentTypeIndex = binding.componentTypeIndex;
      if (componentTypeIndex < 0) {
        throw StateError(
          'Component async type index $componentTypeIndex is invalid.',
        );
      }
      if (!seen.add(componentTypeIndex)) {
        throw StateError(
          'Component async type index $componentTypeIndex is bound more than once.',
        );
      }
      if (_valueTypes.containsKey(componentTypeIndex)) {
        throw StateError(
          'Component async type index $componentTypeIndex is already bound.',
        );
      }
    }
  }

  void _defineType<T>(
    int componentTypeIndex,
    String name, {
    required _ComponentAsyncValueKind kind,
    required _ComponentAsyncValueValidator valueValidator,
    int? maxBufferedElements,
    void Function()? onDrop,
    void Function(T value)? onDiscard,
  }) {
    if (_valueTypes.containsKey(componentTypeIndex)) {
      throw StateError(
        'Component async type index $componentTypeIndex is already bound.',
      );
    }
    _valueTypes[componentTypeIndex] = _RegisteredAsyncValueType<T>(
      table: table,
      name: name,
      kind: kind,
      valueValidator: valueValidator,
      maxBufferedElements: maxBufferedElements,
      onDrop: onDrop,
      onDiscard: onDiscard,
      endpointWaitables: _endpointWaitables,
    );
  }

  /// Binds a decoded canonical stream/future definition.
  ComponentCanonicalAsyncOperation bindCanonicalDefinition(
    ComponentCanonicalDefinition definition,
  ) => _bindCanonicalDefinition(definition, _valueTypes);

  ComponentCanonicalAsyncOperation _bindCanonicalDefinition(
    ComponentCanonicalDefinition definition,
    Map<int, _RegisteredAsyncValueType> valueTypes,
  ) {
    if (_canonicalDefinitionUsesBackpressure(definition.kind)) {
      if (definition.typeIndex != null) {
        throw StateError(
          'Wasm component canonical ${definition.kind.name} does not use a type index.',
        );
      }
      return ComponentCanonicalAsyncOperation._backpressure(
        kind: definition.kind,
        backpressure: backpressure,
      );
    }

    final expectedKind = _asyncValueKindForCanonicalKind(definition.kind);
    if (expectedKind == null) {
      throw UnsupportedError(
        'Wasm component canonical ${definition.kind.name} is not a stream, future, or backpressure operation.',
      );
    }

    final typeIndex = definition.typeIndex;
    final valueType = typeIndex == null ? null : valueTypes[typeIndex];
    if (typeIndex == null || valueType == null) {
      throw StateError('Unknown component async type index: $typeIndex.');
    }
    if (valueType.kind != expectedKind) {
      throw StateError(
        'Component async type index $typeIndex is ${valueType.kind.name}, '
        'but canonical ${definition.kind.name} requires ${expectedKind.name}.',
      );
    }

    return ComponentCanonicalAsyncOperation._(
      kind: definition.kind,
      componentTypeIndex: typeIndex,
      isAsync: definition.isAsync,
      stringEncoding: ComponentCanonicalStringEncoding.fromCanonicalOptions(
        definition.options,
      ),
      valueType: valueType,
    );
  }

  /// Binds all decoded canonical stream/future definitions in [component].
  ComponentCanonicalAsyncProgram bindCanonicalDefinitions(Component component) {
    return ComponentCanonicalAsyncProgram(
      operations: List<ComponentCanonicalAsyncOperation>.unmodifiable([
        for (final definition in component.canonicalDefinitions)
          bindCanonicalDefinition(definition),
      ]),
    );
  }

  /// Binds all decoded canonical stream/future definitions to integer handles.
  ComponentCanonicalAsyncHandleProgram bindCanonicalDefinitionsToHandles(
    Component component,
  ) {
    return ComponentCanonicalAsyncHandleProgram(
      operations: List<ComponentCanonicalAsyncOperation>.unmodifiable([
        for (final definition in component.canonicalDefinitions)
          bindCanonicalDefinition(definition),
      ]),
    );
  }
}

/// Resolves a stream/future type from a function-local type scope to the
/// matching component type index used by canonical async builtins.
int? componentAsyncValueTypeIndex(
  Component component,
  int sourceTypeIndex,
  List<ComponentTypeDefinition> sourceDefinitions, {
  ComponentTypeScope? sourceTypeScope,
}) {
  if (sourceTypeIndex < 0 || sourceTypeIndex >= sourceDefinitions.length) {
    return null;
  }
  final sourceContext = sourceTypeScope?.definitionContextAt(sourceTypeIndex);
  final source =
      sourceContext?.definition ?? sourceDefinitions[sourceTypeIndex];
  final sourceValue = source.definedValue;
  if (source.kind != ComponentTypeKind.definedValue ||
      sourceValue == null ||
      (sourceValue.kind != ComponentDefinedValueTypeKind.stream &&
          sourceValue.kind != ComponentDefinedValueTypeKind.future)) {
    return null;
  }
  if (identical(sourceTypeScope, component.componentTypeIndexScope)) {
    return sourceTypeIndex;
  }
  final referenceDefinitions =
      sourceContext?.typeScope.definitions ?? sourceDefinitions;
  final topLevelIndex = _topLevelAsyncValueTypeIndex(
    component,
    source,
    sourceValue,
    referenceDefinitions,
    sourceTypeScope: sourceContext?.typeScope ?? sourceTypeScope,
  );
  if (topLevelIndex != null) {
    return topLevelIndex;
  }
  for (final scopedType in _componentScopedAsyncValueTypes(component)) {
    if (identical(scopedType.definition, source)) {
      return scopedType.componentTypeIndex;
    }
  }
  return null;
}

int? _topLevelAsyncValueTypeIndex(
  Component component,
  ComponentTypeDefinition source,
  ComponentDefinedValueType sourceValue,
  List<ComponentTypeDefinition> sourceDefinitions, {
  ComponentTypeScope? sourceTypeScope,
}) {
  final componentDefinitions = component.componentTypeIndexDefinitions;
  final identityMatches = <int>[];
  for (var index = 0; index < componentDefinitions.length; index++) {
    if (identical(source, componentDefinitions[index])) {
      identityMatches.add(index);
    }
  }
  if (identityMatches.length == 1) {
    return identityMatches.single;
  }
  final matches = <int>[];
  for (var index = 0; index < componentDefinitions.length; index++) {
    final candidate = componentDefinitions[index];
    final candidateValue = candidate.definedValue;
    if (candidate.kind == ComponentTypeKind.definedValue &&
        candidateValue != null &&
        candidateValue.kind == sourceValue.kind &&
        _asyncBindingValueTypesEquivalent(
          sourceValue.elementType,
          sourceDefinitions,
          candidateValue.elementType,
          componentDefinitions,
          <(ComponentTypeDefinition, ComponentTypeDefinition)>{},
          leftScope: sourceTypeScope,
          rightScope: component.componentTypeIndexScope
              .definitionContextAt(index)
              ?.typeScope,
        )) {
      matches.add(index);
    }
  }
  return matches.length == 1 ? matches.single : null;
}

final Expando<List<_ComponentScopedAsyncValueType>>
_scopedAsyncValueTypesByComponent =
    Expando<List<_ComponentScopedAsyncValueType>>();

List<_ComponentScopedAsyncValueType> _componentScopedAsyncValueTypes(
  Component component,
) {
  final cached = _scopedAsyncValueTypesByComponent[component];
  if (cached != null) {
    return cached;
  }
  final componentDefinitions = component.componentTypeIndexDefinitions;
  final knownDefinitions = HashSet<ComponentTypeDefinition>.identity()
    ..addAll(componentDefinitions);
  final scopedTypes = <_ComponentScopedAsyncValueType>[];
  for (final context in component.componentFunctionIndexTypeContexts) {
    if (context == null) {
      continue;
    }
    final definitions = context.typeDefinitions;
    final typeScope = context.typeScope;
    for (var index = 0; index < definitions.length; index++) {
      final definitionContext = typeScope?.definitionContextAt(index);
      final definition = definitionContext?.definition ?? definitions[index];
      if (!knownDefinitions.add(definition)) {
        continue;
      }
      final value = definition.definedValue;
      final kind = switch (value?.kind) {
        ComponentDefinedValueTypeKind.stream =>
          ComponentAsyncValueBindingKind.stream,
        ComponentDefinedValueTypeKind.future =>
          ComponentAsyncValueBindingKind.future,
        _ => null,
      };
      if (value == null || kind == null) {
        continue;
      }
      final referenceDefinitions =
          definitionContext?.typeScope.definitions ?? definitions;
      if (_topLevelAsyncValueTypeIndex(
            component,
            definition,
            value,
            referenceDefinitions,
            sourceTypeScope: definitionContext?.typeScope ?? typeScope,
          ) !=
          null) {
        continue;
      }
      scopedTypes.add(
        _ComponentScopedAsyncValueType(
          componentTypeIndex: componentDefinitions.length + scopedTypes.length,
          definition: definition,
          definedValue: value,
          referenceDefinitions: referenceDefinitions,
          typeScope: definitionContext?.typeScope ?? typeScope,
          kind: kind,
        ),
      );
    }
  }
  final result = List<_ComponentScopedAsyncValueType>.unmodifiable(scopedTypes);
  _scopedAsyncValueTypesByComponent[component] = result;
  return result;
}

final class _ComponentScopedAsyncValueType {
  const _ComponentScopedAsyncValueType({
    required this.componentTypeIndex,
    required this.definition,
    required this.definedValue,
    required this.referenceDefinitions,
    required this.typeScope,
    required this.kind,
  });

  final int componentTypeIndex;
  final ComponentTypeDefinition definition;
  final ComponentDefinedValueType definedValue;
  final List<ComponentTypeDefinition> referenceDefinitions;
  final ComponentTypeScope? typeScope;
  final ComponentAsyncValueBindingKind kind;
}

_ComponentAsyncValueValidator?
_supportedAsyncValueValidatorFromFunctionContexts(
  Component component,
  int componentTypeIndex,
) {
  final visitedContexts =
      <(List<ComponentTypeDefinition>, ComponentTypeScope?)>{};
  for (final context in component.componentFunctionIndexTypeContexts) {
    final definitions = context?.typeDefinitions;
    final typeScope = context?.typeScope;
    if (definitions == null || !visitedContexts.add((definitions, typeScope))) {
      continue;
    }
    for (var index = 0; index < definitions.length; index++) {
      if (componentAsyncValueTypeIndex(
            component,
            index,
            definitions,
            sourceTypeScope: typeScope,
          ) !=
          componentTypeIndex) {
        continue;
      }
      final definitionContext = typeScope?.definitionContextAt(index);
      final value =
          (definitionContext?.definition ?? definitions[index]).definedValue;
      if (value == null) {
        continue;
      }
      final validator = _supportedAsyncValueValidatorForElementType(
        value.elementType,
        definitionContext?.typeScope.definitions ?? definitions,
        typeScope: definitionContext?.typeScope ?? typeScope,
      );
      if (validator != null) {
        return validator;
      }
    }
  }
  return null;
}

bool _asyncBindingValueTypesEquivalent(
  ComponentValueType? left,
  List<ComponentTypeDefinition> leftDefinitions,
  ComponentValueType? right,
  List<ComponentTypeDefinition> rightDefinitions,
  Set<(ComponentTypeDefinition, ComponentTypeDefinition)> visiting, {
  ComponentTypeScope? leftScope,
  ComponentTypeScope? rightScope,
}) {
  if (left == null || right == null) {
    return left == null && right == null;
  }
  if (left.kind != right.kind) {
    return false;
  }
  if (left.kind == ComponentValueTypeKind.primitive) {
    return left.primitive == right.primitive;
  }
  final leftIndex = left.typeIndex;
  final rightIndex = right.typeIndex;
  final leftContext = leftScope?.definitionContextAt(leftIndex);
  final rightContext = rightScope?.definitionContextAt(rightIndex);
  if (leftIndex == null ||
      leftIndex < 0 ||
      (leftContext == null && leftIndex >= leftDefinitions.length) ||
      rightIndex == null ||
      rightIndex < 0 ||
      (rightContext == null && rightIndex >= rightDefinitions.length)) {
    return false;
  }
  return _asyncBindingTypeDefinitionsEquivalent(
    leftContext?.definition ?? leftDefinitions[leftIndex],
    leftDefinitions,
    rightContext?.definition ?? rightDefinitions[rightIndex],
    rightDefinitions,
    visiting,
    leftScope: leftContext?.typeScope ?? leftScope,
    rightScope: rightContext?.typeScope ?? rightScope,
  );
}

bool _asyncBindingTypeDefinitionsEquivalent(
  ComponentTypeDefinition left,
  List<ComponentTypeDefinition> leftDefinitions,
  ComponentTypeDefinition right,
  List<ComponentTypeDefinition> rightDefinitions,
  Set<(ComponentTypeDefinition, ComponentTypeDefinition)> visiting, {
  ComponentTypeScope? leftScope,
  ComponentTypeScope? rightScope,
}) {
  if (identical(left, right)) {
    return true;
  }
  if (left.kind != right.kind || left.kind != ComponentTypeKind.definedValue) {
    return false;
  }
  final pair = (left, right);
  if (!visiting.add(pair)) {
    return true;
  }
  final leftValue = left.definedValue;
  final rightValue = right.definedValue;
  final equivalent =
      leftValue != null &&
      rightValue != null &&
      _asyncBindingDefinedValuesEquivalent(
        leftValue,
        leftDefinitions,
        rightValue,
        rightDefinitions,
        visiting,
        leftScope: leftScope,
        rightScope: rightScope,
      );
  // Keep proven pairs memoized so shared type DAGs are compared only once.
  if (!equivalent) visiting.remove(pair);
  return equivalent;
}

bool _asyncBindingDefinedValuesEquivalent(
  ComponentDefinedValueType left,
  List<ComponentTypeDefinition> leftDefinitions,
  ComponentDefinedValueType right,
  List<ComponentTypeDefinition> rightDefinitions,
  Set<(ComponentTypeDefinition, ComponentTypeDefinition)> visiting, {
  ComponentTypeScope? leftScope,
  ComponentTypeScope? rightScope,
}) {
  if (left.kind != right.kind ||
      left.primitive != right.primitive ||
      left.fixedLength != right.fixedLength ||
      !_asyncBindingStringsEqual(left.labels, right.labels)) {
    return false;
  }
  bool valueTypesEquivalent(
    ComponentValueType? leftType,
    ComponentValueType? rightType,
  ) => _asyncBindingValueTypesEquivalent(
    leftType,
    leftDefinitions,
    rightType,
    rightDefinitions,
    visiting,
    leftScope: leftScope,
    rightScope: rightScope,
  );
  if (!valueTypesEquivalent(left.elementType, right.elementType) ||
      !valueTypesEquivalent(left.keyType, right.keyType) ||
      !valueTypesEquivalent(left.valueType, right.valueType) ||
      !valueTypesEquivalent(left.okType, right.okType) ||
      !valueTypesEquivalent(left.errorType, right.errorType)) {
    return false;
  }
  if (left.kind == ComponentDefinedValueTypeKind.own ||
      left.kind == ComponentDefinedValueTypeKind.borrow) {
    return _asyncBindingTypeIndexesEquivalent(
      left.typeIndex,
      leftDefinitions,
      right.typeIndex,
      rightDefinitions,
      visiting,
      leftScope: leftScope,
      rightScope: rightScope,
    );
  }
  if (left.types.length != right.types.length ||
      left.fields.length != right.fields.length ||
      left.cases.length != right.cases.length) {
    return false;
  }
  for (var index = 0; index < left.types.length; index++) {
    if (!valueTypesEquivalent(left.types[index], right.types[index])) {
      return false;
    }
  }
  for (var index = 0; index < left.fields.length; index++) {
    final leftField = left.fields[index];
    final rightField = right.fields[index];
    if (leftField.label != rightField.label ||
        !valueTypesEquivalent(leftField.type, rightField.type)) {
      return false;
    }
  }
  for (var index = 0; index < left.cases.length; index++) {
    final leftCase = left.cases[index];
    final rightCase = right.cases[index];
    if (leftCase.label != rightCase.label ||
        !valueTypesEquivalent(leftCase.type, rightCase.type)) {
      return false;
    }
  }
  return true;
}

bool _asyncBindingTypeIndexesEquivalent(
  int? leftIndex,
  List<ComponentTypeDefinition> leftDefinitions,
  int? rightIndex,
  List<ComponentTypeDefinition> rightDefinitions,
  Set<(ComponentTypeDefinition, ComponentTypeDefinition)> visiting, {
  ComponentTypeScope? leftScope,
  ComponentTypeScope? rightScope,
}) {
  final leftContext = leftScope?.definitionContextAt(leftIndex);
  final rightContext = rightScope?.definitionContextAt(rightIndex);
  if (leftIndex == null ||
      leftIndex < 0 ||
      (leftContext == null && leftIndex >= leftDefinitions.length) ||
      rightIndex == null ||
      rightIndex < 0 ||
      (rightContext == null && rightIndex >= rightDefinitions.length)) {
    return false;
  }
  return _asyncBindingTypeDefinitionsEquivalent(
    leftContext?.definition ?? leftDefinitions[leftIndex],
    leftDefinitions,
    rightContext?.definition ?? rightDefinitions[rightIndex],
    rightDefinitions,
    visiting,
    leftScope: leftContext?.typeScope ?? leftScope,
    rightScope: rightContext?.typeScope ?? rightScope,
  );
}

bool _asyncBindingStringsEqual(List<String> left, List<String> right) {
  if (left.length != right.length) {
    return false;
  }
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) {
      return false;
    }
  }
  return true;
}

/// Supported async value binding kind.
enum ComponentAsyncValueBindingKind {
  /// Component `stream<T>`.
  stream,

  /// Component `future<T>`.
  future,
}

/// A decoded component stream/future type that can be bound to the async host.
final class ComponentAsyncValueBinding {
  ComponentAsyncValueBinding._({
    required this.componentTypeIndex,
    required this.name,
    required this.kind,
    required _ComponentAsyncValueValidator valueValidator,
    required ComponentValueType? elementType,
    required List<ComponentTypeDefinition> referenceDefinitions,
    required ComponentTypeScope? typeScope,
  }) : _elementType = elementType,
       _typeScope = typeScope,
       _referenceDefinitions = referenceDefinitions,
       _valueValidator = valueValidator,
       memoryLayout = _memoryLayoutFor(valueValidator);

  final ComponentValueType? _elementType;
  final ComponentTypeScope? _typeScope;
  final List<ComponentTypeDefinition> _referenceDefinitions;

  bool _equivalentTo(ComponentAsyncValueBinding other) =>
      kind == other.kind &&
      _asyncBindingValueTypesEquivalent(
        _elementType,
        _referenceDefinitions,
        other._elementType,
        other._referenceDefinitions,
        <(ComponentTypeDefinition, ComponentTypeDefinition)>{},
        leftScope: _typeScope,
        rightScope: other._typeScope,
      );

  final _ComponentAsyncValueValidator _valueValidator;

  /// Component type index of the stream/future value.
  final int componentTypeIndex;

  /// Stable debug name for this async value type.
  final String name;

  /// Stream/future binding kind.
  final ComponentAsyncValueBindingKind kind;

  /// Whether this stream/future carries unit values.
  bool get isUnit => _valueValidator.kind == _ComponentAsyncValueShape.unit;

  /// Primitive element type when this binding carries primitive values.
  ComponentPrimitiveValueType? get primitive =>
      _valueValidator.primitive ?? _valueValidator.memoryCodec?.primitive;

  /// Canonical ABI memory-copy layout for this payload.
  ///
  /// Returns `null` for unit payloads and unsupported shapes such as borrows,
  /// nested streams/futures, and error contexts.
  final ComponentAsyncValueMemoryLayout? memoryLayout;
}

/// Canonical ABI memory-copy layout for an async value payload.
final class ComponentAsyncValueMemoryLayout {
  const ComponentAsyncValueMemoryLayout._({
    required this.byteLength,
    required this.alignment,
  });

  /// Number of guest-memory bytes per stream/future element record.
  final int byteLength;

  /// Required guest-memory alignment for the element record pointer.
  final int alignment;
}

/// Executable stream/future-only canonical program for a decoded component.
final class ComponentCanonicalAsyncProgram {
  /// Creates a canonical async program from ordered [operations].
  const ComponentCanonicalAsyncProgram({required this.operations});

  /// Stream/future operations in component canonical definition order.
  final List<ComponentCanonicalAsyncOperation> operations;

  /// Invokes the canonical async operation at [canonicalIndex].
  Object? invoke(int canonicalIndex, List<Object?> args) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical async index: $canonicalIndex.',
      );
    }

    final operation = operations[canonicalIndex];
    switch (operation.kind) {
      case ComponentCanonicalKind.streamNew:
        _expectArity(canonicalIndex, args, 0);
        return operation.streamNew();
      case ComponentCanonicalKind.streamRead:
        _expectArity(canonicalIndex, args, 2);
        return operation.streamRead(
          args[0],
          _expectNonNegativeInt(canonicalIndex, args[1], 'maxElements'),
        );
      case ComponentCanonicalKind.streamWrite:
        _expectArity(canonicalIndex, args, 2);
        return operation.streamWrite(args[0], args[1]);
      case ComponentCanonicalKind.streamCancelRead:
        _expectArity(canonicalIndex, args, 1);
        operation.streamCancelRead(args.single);
        return null;
      case ComponentCanonicalKind.streamCancelWrite:
        _expectArity(canonicalIndex, args, 1);
        operation.streamCancelWrite(args.single);
        return null;
      case ComponentCanonicalKind.streamDropReadable:
        _expectArity(canonicalIndex, args, 1);
        operation.streamDropReadable(args.single);
        return null;
      case ComponentCanonicalKind.streamDropWritable:
        _expectArity(canonicalIndex, args, 1);
        operation.streamDropWritable(args.single);
        return null;
      case ComponentCanonicalKind.futureNew:
        _expectArity(canonicalIndex, args, 0);
        return operation.futureNew();
      case ComponentCanonicalKind.futureRead:
        _expectArity(canonicalIndex, args, 1);
        return operation.futureRead(args.single);
      case ComponentCanonicalKind.futureWrite:
        _expectArity(canonicalIndex, args, 2);
        return operation.futureWrite(args[0], args[1]);
      case ComponentCanonicalKind.futureCancelRead:
        _expectArity(canonicalIndex, args, 1);
        operation.futureCancelRead(args.single);
        return null;
      case ComponentCanonicalKind.futureCancelWrite:
        _expectArity(canonicalIndex, args, 1);
        operation.futureCancelWrite(args.single);
        return null;
      case ComponentCanonicalKind.futureDropReadable:
        _expectArity(canonicalIndex, args, 1);
        operation.futureDropReadable(args.single);
        return null;
      case ComponentCanonicalKind.futureDropWritable:
        _expectArity(canonicalIndex, args, 1);
        operation.futureDropWritable(args.single);
        return null;
      case ComponentCanonicalKind.backpressureInc:
        _expectArity(canonicalIndex, args, 0);
        return operation.backpressureIncrement();
      case ComponentCanonicalKind.backpressureDec:
        _expectArity(canonicalIndex, args, 0);
        return operation.backpressureDecrement();
      default:
        throw UnsupportedError(
          'Wasm component canonical ${operation.kind.name} is not executable by the async program.',
        );
    }
  }

  /// Invokes a canonical async operation and waits for pending future reads.
  Future<Object?> invokeAsync(int canonicalIndex, List<Object?> args) async {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical async index: $canonicalIndex.',
      );
    }

    final operation = operations[canonicalIndex];
    switch (operation.kind) {
      case ComponentCanonicalKind.streamRead:
        _expectArity(canonicalIndex, args, 2);
        return operation.streamReadWhenAvailable(
          args[0],
          _expectNonNegativeInt(canonicalIndex, args[1], 'maxElements'),
        );
      case ComponentCanonicalKind.futureRead:
        _expectArity(canonicalIndex, args, 1);
        return operation.futureReadWhenReady(args.single);
      case ComponentCanonicalKind.streamWrite:
        _expectArity(canonicalIndex, args, 2);
        return operation.streamWriteWhenAvailable(args[0], args[1]);
      default:
        return invoke(canonicalIndex, args);
    }
  }
}

/// Pair of canonical readable and writable endpoint handles.
final class ComponentAsyncEndpointHandles {
  /// Creates an endpoint handle pair.
  ComponentAsyncEndpointHandles({
    required this.readable,
    required this.writable,
  }) {
    _checkU32Handle(readable, 'readable');
    _checkU32Handle(writable, 'writable');
  }

  /// Unpacks the canonical `i64` handle pair used by stream/future.new.
  factory ComponentAsyncEndpointHandles.unpack(int packed) {
    _checkI64Bits(packed, 'packed');
    final signedHigh = _floorDivideByU32Base(packed);
    final writable = signedHigh < 0 ? signedHigh + _u32Base : signedHigh;
    return ComponentAsyncEndpointHandles(
      readable: packed - signedHigh * _u32Base,
      writable: writable,
    );
  }

  /// Readable endpoint handle.
  final int readable;

  /// Writable endpoint handle.
  final int writable;

  /// Canonical signed `i64` with readable in low bits and writable in high bits.
  int get packed {
    final bits = readable + writable * _u32Base;
    return bits >= _i64SignBit ? bits - _i64SignBit - _i64SignBit : bits;
  }
}

const int _u32Mask = 0xffffffff;
const int _u32Base = 0x100000000;
const int _i64Min = -0x8000000000000000;
const int _i64SignBit = 0x8000000000000000;

/// Status returned by canonical async stream memory copy operations.
enum ComponentAsyncCopyStatus {
  /// The copy completed synchronously.
  completed(0),

  /// The stream endpoint was dropped.
  dropped(1),

  /// The stream endpoint was cancelled.
  cancelled(2);

  const ComponentAsyncCopyStatus(this.code);

  /// Low-bit status code used by the Component Model copy result.
  final int code;
}

/// Canonical return value used when an async copy has not produced an event yet.
const int componentAsyncBlocked = 0xffffffff;

/// Result of a canonical async stream memory copy operation.
final class ComponentAsyncCopyResult {
  /// Creates a copy result.
  const ComponentAsyncCopyResult._({
    required this.status,
    required this.copiedElements,
  });

  /// Completed copy result for [copiedElements].
  factory ComponentAsyncCopyResult.completed(int copiedElements) {
    _checkCopyElementCount(copiedElements);
    return ComponentAsyncCopyResult._(
      status: ComponentAsyncCopyStatus.completed,
      copiedElements: copiedElements,
    );
  }

  /// Dropped copy result for [copiedElements].
  factory ComponentAsyncCopyResult.dropped([int copiedElements = 0]) {
    _checkCopyElementCount(copiedElements);
    return ComponentAsyncCopyResult._(
      status: ComponentAsyncCopyStatus.dropped,
      copiedElements: copiedElements,
    );
  }

  /// Cancelled copy result for [copiedElements].
  factory ComponentAsyncCopyResult.cancelled([int copiedElements = 0]) {
    _checkCopyElementCount(copiedElements);
    return ComponentAsyncCopyResult._(
      status: ComponentAsyncCopyStatus.cancelled,
      copiedElements: copiedElements,
    );
  }

  /// Copy status.
  final ComponentAsyncCopyStatus status;

  /// Number of elements copied before [status] was observed.
  final int copiedElements;

  /// Canonical packed result: status in low bits, element count above bit 4.
  int get packedResult => (copiedElements << 4) | status.code;
}

ComponentAsyncCopyResult _endpointFailureCopyResult(
  ComponentAsyncEndpointStateError error,
) => switch (error.failure) {
  ComponentAsyncEndpointFailure.dropped => ComponentAsyncCopyResult.dropped(),
  ComponentAsyncEndpointFailure.cancelled =>
    ComponentAsyncCopyResult.cancelled(),
};

/// Handle-backed stream/future-only canonical program for a decoded component.
final class ComponentCanonicalAsyncHandleProgram {
  /// Creates a canonical async handle program from ordered [operations].
  const ComponentCanonicalAsyncHandleProgram({required this.operations});

  /// Stream/future operations in component canonical definition order.
  final List<ComponentCanonicalAsyncOperation> operations;

  /// Invokes the canonical async operation at [canonicalIndex] with handles.
  Object? invoke(int canonicalIndex, List<Object?> args) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical async index: $canonicalIndex.',
      );
    }

    final operation = operations[canonicalIndex];
    switch (operation.kind) {
      case ComponentCanonicalKind.streamNew:
        _expectArity(canonicalIndex, args, 0);
        return operation.streamNewPackedHandles();
      case ComponentCanonicalKind.streamRead:
        _expectArity(canonicalIndex, args, 2);
        return operation.streamReadHandle(
          _expectHandle(canonicalIndex, args[0], 'readable'),
          _expectNonNegativeInt(canonicalIndex, args[1], 'maxElements'),
        );
      case ComponentCanonicalKind.streamWrite:
        _expectArity(canonicalIndex, args, 2);
        return operation.streamWriteHandle(
          _expectHandle(canonicalIndex, args[0], 'writable'),
          args[1],
        );
      case ComponentCanonicalKind.streamCancelRead:
        _expectArity(canonicalIndex, args, 1);
        return operation.streamCancelReadHandle(
          _expectHandle(canonicalIndex, args.single, 'readable'),
        );
      case ComponentCanonicalKind.streamCancelWrite:
        _expectArity(canonicalIndex, args, 1);
        return operation.streamCancelWriteHandle(
          _expectHandle(canonicalIndex, args.single, 'writable'),
        );
      case ComponentCanonicalKind.streamDropReadable:
        _expectArity(canonicalIndex, args, 1);
        operation.streamDropReadableHandle(
          _expectHandle(canonicalIndex, args.single, 'readable'),
        );
        return null;
      case ComponentCanonicalKind.streamDropWritable:
        _expectArity(canonicalIndex, args, 1);
        operation.streamDropWritableHandle(
          _expectHandle(canonicalIndex, args.single, 'writable'),
        );
        return null;
      case ComponentCanonicalKind.futureNew:
        _expectArity(canonicalIndex, args, 0);
        return operation.futureNewPackedHandles();
      case ComponentCanonicalKind.futureRead:
        _expectArity(canonicalIndex, args, 1);
        return operation.futureReadHandle(
          _expectHandle(canonicalIndex, args.single, 'readable'),
        );
      case ComponentCanonicalKind.futureWrite:
        _expectArity(canonicalIndex, args, 2);
        return operation.futureWriteHandle(
          _expectHandle(canonicalIndex, args[0], 'writable'),
          args[1],
        );
      case ComponentCanonicalKind.futureCancelRead:
        _expectArity(canonicalIndex, args, 1);
        return operation.futureCancelReadHandle(
          _expectHandle(canonicalIndex, args.single, 'readable'),
        );
      case ComponentCanonicalKind.futureCancelWrite:
        _expectArity(canonicalIndex, args, 1);
        return operation.futureCancelWriteHandle(
          _expectHandle(canonicalIndex, args.single, 'writable'),
        );
      case ComponentCanonicalKind.futureDropReadable:
        _expectArity(canonicalIndex, args, 1);
        operation.futureDropReadableHandle(
          _expectHandle(canonicalIndex, args.single, 'readable'),
        );
        return null;
      case ComponentCanonicalKind.futureDropWritable:
        _expectArity(canonicalIndex, args, 1);
        operation.futureDropWritableHandle(
          _expectHandle(canonicalIndex, args.single, 'writable'),
        );
        return null;
      case ComponentCanonicalKind.backpressureInc:
        _expectArity(canonicalIndex, args, 0);
        return operation.backpressureIncrement();
      case ComponentCanonicalKind.backpressureDec:
        _expectArity(canonicalIndex, args, 0);
        return operation.backpressureDecrement();
      default:
        throw UnsupportedError(
          'Wasm component canonical ${operation.kind.name} is not executable by the async handle program.',
        );
    }
  }

  /// Invokes a handle-backed canonical async operation and waits for pending
  /// future reads.
  Future<Object?> invokeAsync(int canonicalIndex, List<Object?> args) async {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical async index: $canonicalIndex.',
      );
    }

    final operation = operations[canonicalIndex];
    switch (operation.kind) {
      case ComponentCanonicalKind.streamRead:
        _expectArity(canonicalIndex, args, 2);
        return operation.streamReadHandleWhenAvailable(
          _expectHandle(canonicalIndex, args[0], 'readable'),
          _expectNonNegativeInt(canonicalIndex, args[1], 'maxElements'),
        );
      case ComponentCanonicalKind.futureRead:
        _expectArity(canonicalIndex, args, 1);
        return operation.futureReadHandleWhenReady(
          _expectHandle(canonicalIndex, args.single, 'readable'),
        );
      case ComponentCanonicalKind.streamWrite:
        _expectArity(canonicalIndex, args, 2);
        return operation.streamWriteHandleWhenAvailable(
          _expectHandle(canonicalIndex, args[0], 'writable'),
          args[1],
        );
      case ComponentCanonicalKind.streamCancelRead:
        _expectArity(canonicalIndex, args, 1);
        return operation.streamCancelReadHandleWhenReady(
          _expectHandle(canonicalIndex, args.single, 'readable'),
        );
      case ComponentCanonicalKind.streamCancelWrite:
        _expectArity(canonicalIndex, args, 1);
        return operation.streamCancelWriteHandleWhenReady(
          _expectHandle(canonicalIndex, args.single, 'writable'),
        );
      case ComponentCanonicalKind.futureCancelRead:
        _expectArity(canonicalIndex, args, 1);
        return operation.futureCancelReadHandleWhenReady(
          _expectHandle(canonicalIndex, args.single, 'readable'),
        );
      case ComponentCanonicalKind.futureCancelWrite:
        _expectArity(canonicalIndex, args, 1);
        return operation.futureCancelWriteHandleWhenReady(
          _expectHandle(canonicalIndex, args.single, 'writable'),
        );
      default:
        return invoke(canonicalIndex, args);
    }
  }

  /// Starts a no-memory core Canonical ABI operation.
  ///
  /// Unit stream copies keep the ignored pointer in their three-argument core
  /// signature, and unit future copies keep it in their two-argument signature.
  /// Copy results are returned as packed core integers.
  Object? invokeWithoutMemoryEvent(int canonicalIndex, List<Object?> args) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical async index: $canonicalIndex.',
      );
    }
    final operation = operations[canonicalIndex];
    final copy = operation._guestOperation(args, null, null);
    if (copy != null) return copy.result;
    switch (operation.kind) {
      case ComponentCanonicalKind.streamRead:
        _expectArity(canonicalIndex, args, 3);
        _expectNonNegativeInt(canonicalIndex, args[1], 'pointer');
        return operation.streamReadHandleWithoutMemoryEvent(
          _expectHandle(canonicalIndex, args[0], 'readable'),
          _expectNonNegativeInt(canonicalIndex, args[2], 'maxElements'),
        );
      case ComponentCanonicalKind.streamWrite:
        _expectArity(canonicalIndex, args, 3);
        _expectNonNegativeInt(canonicalIndex, args[1], 'pointer');
        return operation.streamWriteHandleWithoutMemoryEvent(
          _expectHandle(canonicalIndex, args[0], 'writable'),
          _expectNonNegativeInt(canonicalIndex, args[2], 'elementCount'),
        );
      case ComponentCanonicalKind.futureRead:
        _expectArity(canonicalIndex, args, 2);
        _expectNonNegativeInt(canonicalIndex, args[1], 'pointer');
        return operation.futureReadHandleWithoutMemoryEvent(
          _expectHandle(canonicalIndex, args[0], 'readable'),
        );
      case ComponentCanonicalKind.futureWrite:
        _expectArity(canonicalIndex, args, 2);
        _expectNonNegativeInt(canonicalIndex, args[1], 'pointer');
        return operation.futureWriteHandleWithoutMemoryEvent(
          _expectHandle(canonicalIndex, args[0], 'writable'),
        );
      default:
        return invoke(canonicalIndex, args);
    }
  }

  /// Executes a synchronous no-memory core Canonical ABI operation.
  Future<Object?> invokeWithoutMemoryAsync(
    int canonicalIndex,
    List<Object?> args,
  ) async {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical async index: $canonicalIndex.',
      );
    }
    final operation = operations[canonicalIndex];
    final copy = operation._guestOperation(args, null, null);
    if (copy != null) return copy.result;
    switch (operation.kind) {
      case ComponentCanonicalKind.streamRead:
        _expectArity(canonicalIndex, args, 3);
        _expectNonNegativeInt(canonicalIndex, args[1], 'pointer');
        final result = await operation
            .streamReadHandleWithoutMemoryWhenAvailable(
              _expectHandle(canonicalIndex, args[0], 'readable'),
              _expectNonNegativeInt(canonicalIndex, args[2], 'maxElements'),
            );
        return result.packedResult;
      case ComponentCanonicalKind.streamWrite:
        _expectArity(canonicalIndex, args, 3);
        _expectNonNegativeInt(canonicalIndex, args[1], 'pointer');
        final result = await operation
            .streamWriteHandleWithoutMemoryWhenAvailable(
              _expectHandle(canonicalIndex, args[0], 'writable'),
              _expectNonNegativeInt(canonicalIndex, args[2], 'elementCount'),
            );
        return result.packedResult;
      case ComponentCanonicalKind.futureRead:
        _expectArity(canonicalIndex, args, 2);
        _expectNonNegativeInt(canonicalIndex, args[1], 'pointer');
        final result = await operation.futureReadHandleWithoutMemoryWhenReady(
          _expectHandle(canonicalIndex, args[0], 'readable'),
        );
        return result.packedResult;
      case ComponentCanonicalKind.futureWrite:
        _expectArity(canonicalIndex, args, 2);
        _expectNonNegativeInt(canonicalIndex, args[1], 'pointer');
        final result = await operation.futureWriteHandleWithoutMemoryWhenRead(
          _expectHandle(canonicalIndex, args[0], 'writable'),
        );
        return result.packedResult;
      default:
        return invokeAsync(canonicalIndex, args);
    }
  }

  /// Invokes a handle-backed canonical async memory-copy operation.
  ///
  /// This uses the core Canonical ABI argument shape for stream/future copies:
  /// `stream.{read,write}` receive `(handle, ptr, n)`, and
  /// `future.{read,write}` receive `(handle, ptr)`. Dynamic string/list read
  /// paths use [realloc] to lower host values into guest memory. Completed copy
  /// results are returned in their canonical packed integer representation.
  Object? invokeWithMemory(
    int canonicalIndex,
    wasm.Memory memory,
    List<Object?> args, {
    ComponentCanonicalRealloc? realloc,
  }) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical async index: $canonicalIndex.',
      );
    }

    final operation = operations[canonicalIndex];
    switch (operation.kind) {
      case ComponentCanonicalKind.streamRead:
        _expectArity(canonicalIndex, args, 3);
        return operation
            .streamReadHandleToMemory(
              _expectHandle(canonicalIndex, args[0], 'readable'),
              memory,
              _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
              _expectNonNegativeInt(canonicalIndex, args[2], 'maxElements'),
              realloc,
            )
            .packedResult;
      case ComponentCanonicalKind.streamWrite:
        _expectArity(canonicalIndex, args, 3);
        return operation
            .streamWriteHandleFromMemory(
              _expectHandle(canonicalIndex, args[0], 'writable'),
              memory,
              _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
              _expectNonNegativeInt(canonicalIndex, args[2], 'elementCount'),
            )
            .packedResult;
      case ComponentCanonicalKind.futureRead:
        _expectArity(canonicalIndex, args, 2);
        return operation
            .futureReadHandleToMemory(
              _expectHandle(canonicalIndex, args[0], 'readable'),
              memory,
              _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
              realloc,
            )
            .packedResult;
      case ComponentCanonicalKind.futureWrite:
        _expectArity(canonicalIndex, args, 2);
        return operation
            .futureWriteHandleFromMemory(
              _expectHandle(canonicalIndex, args[0], 'writable'),
              memory,
              _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
            )
            .packedResult;
      default:
        return invoke(canonicalIndex, args);
    }
  }

  /// Starts a handle-backed canonical async memory-copy operation.
  ///
  /// When the copy can complete immediately, the canonical packed copy payload
  /// is returned. When it must wait for stream/future progress, this returns
  /// [componentAsyncBlocked] and later publishes a waitable event on the
  /// endpoint handle.
  Object? invokeWithMemoryEvent(
    int canonicalIndex,
    wasm.Memory memory,
    List<Object?> args, {
    ComponentCanonicalRealloc? realloc,
  }) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical async index: $canonicalIndex.',
      );
    }

    final operation = operations[canonicalIndex];
    final copy = operation._guestOperation(args, memory, realloc);
    if (copy != null) return copy.result;
    switch (operation.kind) {
      case ComponentCanonicalKind.streamRead:
        _expectArity(canonicalIndex, args, 3);
        return operation.streamReadHandleToMemoryEvent(
          _expectHandle(canonicalIndex, args[0], 'readable'),
          memory,
          _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
          _expectNonNegativeInt(canonicalIndex, args[2], 'maxElements'),
          realloc,
        );
      case ComponentCanonicalKind.streamWrite:
        _expectArity(canonicalIndex, args, 3);
        return operation.streamWriteHandleFromMemoryEvent(
          _expectHandle(canonicalIndex, args[0], 'writable'),
          memory,
          _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
          _expectNonNegativeInt(canonicalIndex, args[2], 'elementCount'),
        );
      case ComponentCanonicalKind.futureRead:
        _expectArity(canonicalIndex, args, 2);
        return operation.futureReadHandleToMemoryEvent(
          _expectHandle(canonicalIndex, args[0], 'readable'),
          memory,
          _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
          realloc,
        );
      case ComponentCanonicalKind.futureWrite:
        _expectArity(canonicalIndex, args, 2);
        return operation.futureWriteHandleFromMemoryEvent(
          _expectHandle(canonicalIndex, args[0], 'writable'),
          memory,
          _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
        );
      default:
        return invoke(canonicalIndex, args);
    }
  }

  /// Invokes a handle-backed canonical async memory-copy operation and waits
  /// when the endpoint cannot complete immediately.
  Future<Object?> invokeWithMemoryAsync(
    int canonicalIndex,
    wasm.Memory memory,
    List<Object?> args, {
    ComponentCanonicalRealloc? realloc,
  }) async {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError(
        'Unknown component canonical async index: $canonicalIndex.',
      );
    }

    final operation = operations[canonicalIndex];
    final copy = operation._guestOperation(args, memory, realloc);
    if (copy != null) return copy.result;
    switch (operation.kind) {
      case ComponentCanonicalKind.streamRead:
        _expectArity(canonicalIndex, args, 3);
        final result = await operation.streamReadHandleToMemoryWhenAvailable(
          _expectHandle(canonicalIndex, args[0], 'readable'),
          memory,
          _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
          _expectNonNegativeInt(canonicalIndex, args[2], 'maxElements'),
          realloc,
        );
        return result.packedResult;
      case ComponentCanonicalKind.streamWrite:
        _expectArity(canonicalIndex, args, 3);
        final result = await operation.streamWriteHandleFromMemoryWhenAvailable(
          _expectHandle(canonicalIndex, args[0], 'writable'),
          memory,
          _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
          _expectNonNegativeInt(canonicalIndex, args[2], 'elementCount'),
        );
        return result.packedResult;
      case ComponentCanonicalKind.futureRead:
        _expectArity(canonicalIndex, args, 2);
        final result = await operation.futureReadHandleToMemoryWhenReady(
          _expectHandle(canonicalIndex, args[0], 'readable'),
          memory,
          _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
          realloc,
        );
        return result.packedResult;
      case ComponentCanonicalKind.futureWrite:
        _expectArity(canonicalIndex, args, 2);
        final result = await operation.futureWriteHandleFromMemoryWhenRead(
          _expectHandle(canonicalIndex, args[0], 'writable'),
          memory,
          _expectNonNegativeInt(canonicalIndex, args[1], 'pointer'),
        );
        return result.packedResult;
      default:
        return invokeWithMemory(canonicalIndex, memory, args, realloc: realloc);
    }
  }
}

/// Executable form of a canonical stream/future operation.
final class ComponentCanonicalAsyncOperation {
  const ComponentCanonicalAsyncOperation._({
    required this.kind,
    required this.componentTypeIndex,
    required this.isAsync,
    required this.stringEncoding,
    required _RegisteredAsyncValueType valueType,
  }) : _valueType = valueType,
       _backpressure = null;

  const ComponentCanonicalAsyncOperation._backpressure({
    required this.kind,
    required ComponentBackpressure backpressure,
  }) : componentTypeIndex = null,
       isAsync = false,
       stringEncoding = ComponentCanonicalStringEncoding.utf8,
       _valueType = null,
       _backpressure = backpressure;

  /// Canonical async operation kind.
  final ComponentCanonicalKind kind;

  /// Component type index the operation targets.
  final int? componentTypeIndex;

  /// Whether this canonical operation was decoded with the async flag.
  final bool isAsync;

  /// Canonical string encoding configured by decoded operation options.
  final ComponentCanonicalStringEncoding stringEncoding;

  final _RegisteredAsyncValueType? _valueType;
  final ComponentBackpressure? _backpressure;

  /// Executes `stream.new`.
  Object streamNew() {
    _requireKind(ComponentCanonicalKind.streamNew);
    return _requireValueType().streamNew();
  }

  /// Executes `stream.new` and returns endpoint handles.
  ComponentAsyncEndpointHandles streamNewHandles() {
    _requireKind(ComponentCanonicalKind.streamNew);
    return _requireValueType().streamNewHandles();
  }

  /// Executes `stream.new` and returns the canonical packed handle pair.
  int streamNewPackedHandles() {
    return streamNewHandles().packed;
  }

  /// Executes `stream.read`.
  List<Object?> streamRead(Object? readable, int maxElements) {
    _requireKind(ComponentCanonicalKind.streamRead);
    return _requireValueType().streamRead(readable, maxElements);
  }

  /// Executes `stream.read` and waits if the stream has no queued values.
  Future<List<Object?>> streamReadWhenAvailable(
    Object? readable,
    int maxElements,
  ) {
    _requireKind(ComponentCanonicalKind.streamRead);
    return _requireValueType().streamReadWhenAvailable(readable, maxElements);
  }

  /// Executes `stream.read` with a readable endpoint handle.
  List<Object?> streamReadHandle(int readable, int maxElements) {
    _requireKind(ComponentCanonicalKind.streamRead);
    return _requireValueType().streamReadHandle(readable, maxElements);
  }

  /// Executes `stream.read` with a readable endpoint handle and waits if the
  /// stream has no queued values.
  Future<List<Object?>> streamReadHandleWhenAvailable(
    int readable,
    int maxElements,
  ) {
    _requireKind(ComponentCanonicalKind.streamRead);
    return _requireValueType().streamReadHandleWhenAvailable(
      readable,
      maxElements,
    );
  }

  /// Executes `stream.write`.
  int streamWrite(Object? writable, Object? values) {
    _requireKind(ComponentCanonicalKind.streamWrite);
    return _requireValueType().streamWrite(writable, values);
  }

  /// Executes `stream.write` and waits if the stream has no write capacity.
  Future<int> streamWriteWhenAvailable(Object? writable, Object? values) {
    _requireKind(ComponentCanonicalKind.streamWrite);
    return _requireValueType().streamWriteWhenAvailable(writable, values);
  }

  /// Executes `stream.write` by reading elements from [memory].
  ComponentAsyncCopyResult streamWriteFromMemory(
    Object? writable,
    wasm.Memory memory,
    int pointer,
    int elementCount,
  ) {
    _requireKind(ComponentCanonicalKind.streamWrite);
    return _requireValueType().streamWriteFromMemory(
      writable,
      memory,
      pointer,
      elementCount,
      stringEncoding,
    );
  }

  /// Executes `stream.write` with a writable endpoint handle.
  int streamWriteHandle(int writable, Object? values) {
    _requireKind(ComponentCanonicalKind.streamWrite);
    return _requireValueType().streamWriteHandle(writable, values);
  }

  /// Executes `stream.write` with a writable endpoint handle and waits if the
  /// stream has no write capacity.
  Future<int> streamWriteHandleWhenAvailable(int writable, Object? values) {
    _requireKind(ComponentCanonicalKind.streamWrite);
    return _requireValueType().streamWriteHandleWhenAvailable(writable, values);
  }

  /// Executes handle-backed `stream.write` from memory elements.
  ComponentAsyncCopyResult streamWriteHandleFromMemory(
    int writable,
    wasm.Memory memory,
    int pointer,
    int elementCount,
  ) {
    _requireKind(ComponentCanonicalKind.streamWrite);
    return _requireValueType().streamWriteHandleFromMemory(
      writable,
      memory,
      pointer,
      elementCount,
      stringEncoding,
    );
  }

  /// Executes handle-backed `stream.write` from memory when capacity exists.
  Future<ComponentAsyncCopyResult> streamWriteHandleFromMemoryWhenAvailable(
    int writable,
    wasm.Memory memory,
    int pointer,
    int elementCount,
  ) {
    _requireKind(ComponentCanonicalKind.streamWrite);
    return _requireValueType().streamWriteHandleFromMemoryWhenAvailable(
      writable,
      memory,
      pointer,
      elementCount,
      stringEncoding,
    );
  }

  /// Starts handle-backed `stream.write` from memory and publishes an event.
  int streamWriteHandleFromMemoryEvent(
    int writable,
    wasm.Memory memory,
    int pointer,
    int elementCount,
  ) {
    _requireKind(ComponentCanonicalKind.streamWrite);
    return _requireValueType().streamWriteHandleFromMemoryEvent(
      writable,
      memory,
      pointer,
      elementCount,
      stringEncoding,
    );
  }

  /// Starts handle-backed unit `stream.write` without canonical memory.
  int streamWriteHandleWithoutMemoryEvent(int writable, int elementCount) {
    _requireKind(ComponentCanonicalKind.streamWrite);
    return _requireValueType().streamWriteHandleWithoutMemoryEvent(
      writable,
      elementCount,
    );
  }

  /// Executes handle-backed unit `stream.write` without canonical memory.
  Future<ComponentAsyncCopyResult> streamWriteHandleWithoutMemoryWhenAvailable(
    int writable,
    int elementCount,
  ) {
    _requireKind(ComponentCanonicalKind.streamWrite);
    return _requireValueType().streamWriteHandleWithoutMemoryWhenAvailable(
      writable,
      elementCount,
    );
  }

  /// Executes `stream.read` and writes elements to [memory].
  ComponentAsyncCopyResult streamReadToMemory(
    Object? readable,
    wasm.Memory memory,
    int pointer,
    int maxElements, [
    ComponentCanonicalRealloc? realloc,
  ]) {
    _requireKind(ComponentCanonicalKind.streamRead);
    return _requireValueType().streamReadToMemory(
      readable,
      memory,
      pointer,
      maxElements,
      stringEncoding,
      realloc,
    );
  }

  /// Executes handle-backed `stream.read` into memory elements.
  ComponentAsyncCopyResult streamReadHandleToMemory(
    int readable,
    wasm.Memory memory,
    int pointer,
    int maxElements, [
    ComponentCanonicalRealloc? realloc,
  ]) {
    _requireKind(ComponentCanonicalKind.streamRead);
    return _requireValueType().streamReadHandleToMemory(
      readable,
      memory,
      pointer,
      maxElements,
      stringEncoding,
      realloc,
    );
  }

  /// Executes handle-backed `stream.read` into memory when values exist.
  Future<ComponentAsyncCopyResult> streamReadHandleToMemoryWhenAvailable(
    int readable,
    wasm.Memory memory,
    int pointer,
    int maxElements, [
    ComponentCanonicalRealloc? realloc,
  ]) {
    _requireKind(ComponentCanonicalKind.streamRead);
    return _requireValueType().streamReadHandleToMemoryWhenAvailable(
      readable,
      memory,
      pointer,
      maxElements,
      stringEncoding,
      realloc,
    );
  }

  /// Starts handle-backed `stream.read` into memory and publishes an event.
  int streamReadHandleToMemoryEvent(
    int readable,
    wasm.Memory memory,
    int pointer,
    int maxElements, [
    ComponentCanonicalRealloc? realloc,
  ]) {
    _requireKind(ComponentCanonicalKind.streamRead);
    return _requireValueType().streamReadHandleToMemoryEvent(
      readable,
      memory,
      pointer,
      maxElements,
      stringEncoding,
      realloc,
    );
  }

  /// Starts handle-backed unit `stream.read` without canonical memory.
  int streamReadHandleWithoutMemoryEvent(int readable, int maxElements) {
    _requireKind(ComponentCanonicalKind.streamRead);
    return _requireValueType().streamReadHandleWithoutMemoryEvent(
      readable,
      maxElements,
    );
  }

  /// Executes handle-backed unit `stream.read` without canonical memory.
  Future<ComponentAsyncCopyResult> streamReadHandleWithoutMemoryWhenAvailable(
    int readable,
    int maxElements,
  ) {
    _requireKind(ComponentCanonicalKind.streamRead);
    return _requireValueType().streamReadHandleWithoutMemoryWhenAvailable(
      readable,
      maxElements,
    );
  }

  /// Executes `stream.cancel-read`.
  void streamCancelRead(Object? readable) {
    _requireKind(ComponentCanonicalKind.streamCancelRead);
    _requireValueType().streamCancelRead(readable);
  }

  /// Executes `stream.cancel-read` with a readable endpoint handle.
  int streamCancelReadHandle(int readable) {
    _requireKind(ComponentCanonicalKind.streamCancelRead);
    return _requireValueType().streamCancelReadHandle(
      readable,
      isAsync: isAsync,
    );
  }

  /// Executes `stream.cancel-read` with a readable endpoint handle, waiting
  /// for the copy event when the canonical operation is synchronous.
  Future<int> streamCancelReadHandleWhenReady(int readable) {
    _requireKind(ComponentCanonicalKind.streamCancelRead);
    return _requireValueType().streamCancelReadHandleWhenReady(
      readable,
      isAsync: isAsync,
    );
  }

  /// Executes `stream.cancel-write`.
  void streamCancelWrite(Object? writable) {
    _requireKind(ComponentCanonicalKind.streamCancelWrite);
    _requireValueType().streamCancelWrite(writable);
  }

  /// Executes `stream.cancel-write` with a writable endpoint handle.
  int streamCancelWriteHandle(int writable) {
    _requireKind(ComponentCanonicalKind.streamCancelWrite);
    return _requireValueType().streamCancelWriteHandle(
      writable,
      isAsync: isAsync,
    );
  }

  /// Executes `stream.cancel-write` with a writable endpoint handle, waiting
  /// for the copy event when the canonical operation is synchronous.
  Future<int> streamCancelWriteHandleWhenReady(int writable) {
    _requireKind(ComponentCanonicalKind.streamCancelWrite);
    return _requireValueType().streamCancelWriteHandleWhenReady(
      writable,
      isAsync: isAsync,
    );
  }

  /// Executes `stream.drop-readable`.
  void streamDropReadable(Object? readable) {
    _requireKind(ComponentCanonicalKind.streamDropReadable);
    _requireValueType().streamDropReadable(readable);
  }

  /// Executes `stream.drop-readable` with a readable endpoint handle.
  void streamDropReadableHandle(int readable) {
    _requireKind(ComponentCanonicalKind.streamDropReadable);
    _requireValueType().streamDropReadableHandle(readable);
  }

  /// Executes `stream.drop-writable`.
  void streamDropWritable(Object? writable) {
    _requireKind(ComponentCanonicalKind.streamDropWritable);
    _requireValueType().streamDropWritable(writable);
  }

  /// Executes `stream.drop-writable` with a writable endpoint handle.
  void streamDropWritableHandle(int writable) {
    _requireKind(ComponentCanonicalKind.streamDropWritable);
    _requireValueType().streamDropWritableHandle(writable);
  }

  /// Executes `future.new`.
  Object futureNew() {
    _requireKind(ComponentCanonicalKind.futureNew);
    return _requireValueType().futureNew();
  }

  /// Executes `future.new` and returns endpoint handles.
  ComponentAsyncEndpointHandles futureNewHandles() {
    _requireKind(ComponentCanonicalKind.futureNew);
    return _requireValueType().futureNewHandles();
  }

  /// Executes `future.new` and returns the canonical packed handle pair.
  int futureNewPackedHandles() {
    return futureNewHandles().packed;
  }

  /// Executes `future.read`.
  Object? futureRead(Object? readable) {
    _requireKind(ComponentCanonicalKind.futureRead);
    return _requireValueType().futureRead(readable);
  }

  /// Executes `future.read` and waits if the future is still pending.
  Future<Object?> futureReadWhenReady(Object? readable) {
    _requireKind(ComponentCanonicalKind.futureRead);
    return _requireValueType().futureReadWhenReady(readable);
  }

  /// Executes `future.read` with a readable endpoint handle.
  Object? futureReadHandle(int readable) {
    _requireKind(ComponentCanonicalKind.futureRead);
    return _requireValueType().futureReadHandle(readable);
  }

  /// Executes `future.read` with a readable endpoint handle and waits if
  /// pending.
  Future<Object?> futureReadHandleWhenReady(int readable) {
    _requireKind(ComponentCanonicalKind.futureRead);
    return _requireValueType().futureReadHandleWhenReady(readable);
  }

  /// Executes `future.read` and writes a value to [memory].
  ComponentAsyncCopyResult futureReadToMemory(
    Object? readable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalRealloc? realloc,
  ]) {
    _requireKind(ComponentCanonicalKind.futureRead);
    return _requireValueType().futureReadToMemory(
      readable,
      memory,
      pointer,
      stringEncoding,
      realloc,
    );
  }

  /// Executes handle-backed `future.read` into memory.
  ComponentAsyncCopyResult futureReadHandleToMemory(
    int readable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalRealloc? realloc,
  ]) {
    _requireKind(ComponentCanonicalKind.futureRead);
    return _requireValueType().futureReadHandleToMemory(
      readable,
      memory,
      pointer,
      stringEncoding,
      realloc,
    );
  }

  /// Executes handle-backed `future.read` into memory when ready.
  Future<ComponentAsyncCopyResult> futureReadHandleToMemoryWhenReady(
    int readable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalRealloc? realloc,
  ]) {
    _requireKind(ComponentCanonicalKind.futureRead);
    return _requireValueType().futureReadHandleToMemoryWhenReady(
      readable,
      memory,
      pointer,
      stringEncoding,
      realloc,
    );
  }

  /// Starts handle-backed `future.read` into memory and publishes an event.
  int futureReadHandleToMemoryEvent(
    int readable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalRealloc? realloc,
  ]) {
    _requireKind(ComponentCanonicalKind.futureRead);
    return _requireValueType().futureReadHandleToMemoryEvent(
      readable,
      memory,
      pointer,
      stringEncoding,
      realloc,
    );
  }

  /// Starts handle-backed unit `future.read` without canonical memory.
  int futureReadHandleWithoutMemoryEvent(int readable) {
    _requireKind(ComponentCanonicalKind.futureRead);
    return _requireValueType().futureReadHandleWithoutMemoryEvent(readable);
  }

  /// Executes handle-backed unit `future.read` without canonical memory.
  Future<ComponentAsyncCopyResult> futureReadHandleWithoutMemoryWhenReady(
    int readable,
  ) {
    _requireKind(ComponentCanonicalKind.futureRead);
    return _requireValueType().futureReadHandleWithoutMemoryWhenReady(readable);
  }

  /// Executes `future.write`.
  ComponentAsyncCopyResult futureWrite(Object? writable, Object? value) {
    _requireKind(ComponentCanonicalKind.futureWrite);
    return _requireValueType().futureWrite(writable, value);
  }

  /// Executes `future.write` by reading a value from [memory].
  ComponentAsyncCopyResult futureWriteFromMemory(
    Object? writable,
    wasm.Memory memory,
    int pointer,
  ) {
    _requireKind(ComponentCanonicalKind.futureWrite);
    return _requireValueType().futureWriteFromMemory(
      writable,
      memory,
      pointer,
      stringEncoding,
    );
  }

  /// Executes `future.write` with a writable endpoint handle.
  ComponentAsyncCopyResult futureWriteHandle(int writable, Object? value) {
    _requireKind(ComponentCanonicalKind.futureWrite);
    return _requireValueType().futureWriteHandle(writable, value);
  }

  /// Executes handle-backed `future.write` from memory.
  ComponentAsyncCopyResult futureWriteHandleFromMemory(
    int writable,
    wasm.Memory memory,
    int pointer,
  ) {
    _requireKind(ComponentCanonicalKind.futureWrite);
    return _requireValueType().futureWriteHandleFromMemory(
      writable,
      memory,
      pointer,
      stringEncoding,
    );
  }

  /// Executes handle-backed `future.write` and waits for value delivery.
  Future<ComponentAsyncCopyResult> futureWriteHandleFromMemoryWhenRead(
    int writable,
    wasm.Memory memory,
    int pointer,
  ) {
    _requireKind(ComponentCanonicalKind.futureWrite);
    return _requireValueType().futureWriteHandleFromMemoryWhenRead(
      writable,
      memory,
      pointer,
      stringEncoding,
    );
  }

  /// Starts handle-backed `future.write` from memory and publishes an event.
  int futureWriteHandleFromMemoryEvent(
    int writable,
    wasm.Memory memory,
    int pointer,
  ) {
    _requireKind(ComponentCanonicalKind.futureWrite);
    return _requireValueType().futureWriteHandleFromMemoryEvent(
      writable,
      memory,
      pointer,
      stringEncoding,
    );
  }

  /// Starts handle-backed unit `future.write` without canonical memory.
  int futureWriteHandleWithoutMemoryEvent(int writable) {
    _requireKind(ComponentCanonicalKind.futureWrite);
    return _requireValueType().futureWriteHandleWithoutMemoryEvent(writable);
  }

  /// Executes handle-backed unit `future.write` without canonical memory.
  Future<ComponentAsyncCopyResult> futureWriteHandleWithoutMemoryWhenRead(
    int writable,
  ) {
    _requireKind(ComponentCanonicalKind.futureWrite);
    return _requireValueType().futureWriteHandleWithoutMemoryWhenRead(writable);
  }

  /// Executes `future.cancel-read`.
  void futureCancelRead(Object? readable) {
    _requireKind(ComponentCanonicalKind.futureCancelRead);
    _requireValueType().futureCancelRead(readable);
  }

  /// Executes `future.cancel-read` with a readable endpoint handle.
  int futureCancelReadHandle(int readable) {
    _requireKind(ComponentCanonicalKind.futureCancelRead);
    return _requireValueType().futureCancelReadHandle(
      readable,
      isAsync: isAsync,
    );
  }

  /// Executes `future.cancel-read` with a readable endpoint handle, waiting
  /// for the copy event when the canonical operation is synchronous.
  Future<int> futureCancelReadHandleWhenReady(int readable) {
    _requireKind(ComponentCanonicalKind.futureCancelRead);
    return _requireValueType().futureCancelReadHandleWhenReady(
      readable,
      isAsync: isAsync,
    );
  }

  /// Executes `future.cancel-write`.
  void futureCancelWrite(Object? writable) {
    _requireKind(ComponentCanonicalKind.futureCancelWrite);
    _requireValueType().futureCancelWrite(writable);
  }

  /// Executes `future.cancel-write` with a writable endpoint handle.
  int futureCancelWriteHandle(int writable) {
    _requireKind(ComponentCanonicalKind.futureCancelWrite);
    return _requireValueType().futureCancelWriteHandle(
      writable,
      isAsync: isAsync,
    );
  }

  /// Executes `future.cancel-write` with a writable endpoint handle, waiting
  /// for the copy event when the canonical operation is synchronous.
  Future<int> futureCancelWriteHandleWhenReady(int writable) {
    _requireKind(ComponentCanonicalKind.futureCancelWrite);
    return _requireValueType().futureCancelWriteHandleWhenReady(
      writable,
      isAsync: isAsync,
    );
  }

  /// Executes `future.drop-readable`.
  void futureDropReadable(Object? readable) {
    _requireKind(ComponentCanonicalKind.futureDropReadable);
    _requireValueType().futureDropReadable(readable);
  }

  /// Executes `future.drop-readable` with a readable endpoint handle.
  void futureDropReadableHandle(int readable) {
    _requireKind(ComponentCanonicalKind.futureDropReadable);
    _requireValueType().futureDropReadableHandle(readable);
  }

  /// Executes `future.drop-writable`.
  void futureDropWritable(Object? writable) {
    _requireKind(ComponentCanonicalKind.futureDropWritable);
    _requireValueType().futureDropWritable(writable);
  }

  /// Executes `future.drop-writable` with a writable endpoint handle.
  void futureDropWritableHandle(int writable) {
    _requireKind(ComponentCanonicalKind.futureDropWritable);
    _requireValueType().futureDropWritableHandle(writable);
  }

  /// Executes `backpressure.inc`.
  int backpressureIncrement() {
    _requireKind(ComponentCanonicalKind.backpressureInc);
    return _requireBackpressure().increment();
  }

  /// Executes `backpressure.dec`.
  int backpressureDecrement() {
    _requireKind(ComponentCanonicalKind.backpressureDec);
    return _requireBackpressure().decrement();
  }

  _RegisteredAsyncValueType _requireValueType() {
    final valueType = _valueType;
    if (valueType == null) {
      throw StateError(
        'Component canonical ${kind.name} does not target a stream or future type.',
      );
    }
    return valueType;
  }

  ComponentBackpressure _requireBackpressure() {
    final backpressure = _backpressure;
    if (backpressure == null) {
      throw StateError(
        'Component canonical ${kind.name} does not target backpressure.',
      );
    }
    return backpressure;
  }

  void _requireKind(ComponentCanonicalKind expected) {
    if (kind != expected) {
      throw StateError(
        'Component canonical ${kind.name} cannot execute ${expected.name}.',
      );
    }
  }
}

enum _ComponentAsyncValueKind { stream, future }

final class _ComponentAsyncValueValidator {
  const _ComponentAsyncValueValidator._({
    required this.kind,
    this.primitive,
    this.memoryCodec,
  });

  static const unconstrained = _ComponentAsyncValueValidator._(
    kind: _ComponentAsyncValueShape.unconstrained,
  );

  static const unit = _ComponentAsyncValueValidator._(
    kind: _ComponentAsyncValueShape.unit,
  );

  final _ComponentAsyncValueShape kind;
  final ComponentPrimitiveValueType? primitive;
  final ComponentCanonicalValueMemoryCodec? memoryCodec;

  void validateAll(String name, Iterable<Object?> values) {
    if (kind == _ComponentAsyncValueShape.unconstrained) {
      return;
    }
    for (final value in values) {
      validate(name, value);
    }
  }

  void validate(String name, Object? value) {
    switch (kind) {
      case _ComponentAsyncValueShape.unconstrained:
        return;
      case _ComponentAsyncValueShape.unit:
        if (value == null) {
          return;
        }
        throw StateError('Component async type $name expected unit value.');
      case _ComponentAsyncValueShape.primitive:
        final expected = primitive;
        if (expected != null &&
            value != null &&
            _primitiveValueMatches(expected, value)) {
          return;
        }
        throw StateError(
          'Component async type $name expected ${expected?.name} element value.',
        );
      case _ComponentAsyncValueShape.canonicalValue:
        final codec = memoryCodec;
        if (codec != null) {
          codec.validate(name, value);
          return;
        }
        throw StateError(
          'Component async type $name does not have a canonical value codec.',
        );
    }
  }
}

enum _ComponentAsyncValueShape {
  unconstrained,
  unit,
  primitive,
  canonicalValue,
}

final class _ComponentEndpointWaitables {
  // Weak endpoint provenance survives transfers between host registries.
  static final Expando<Object> _payloadTypes = Expando<Object>();

  void bindPayloadType(Object endpoint, Object? key) {
    checkPayloadType(endpoint, key);
    if (key != null) _payloadTypes[endpoint] = key;
  }

  void checkPayloadType(Object endpoint, Object? key) {
    if (key == null) return;
    final existing = _payloadTypes[endpoint];
    if (existing != null && existing != key) {
      throw StateError(
        'Canonical endpoint payload has a different runtime type.',
      );
    }
  }

  final Map<int, ComponentWaitable> _waitables = <int, ComponentWaitable>{};
  final Map<int, ({Object endpoint, String name})> _endpoints = {};
  final Map<Object, Set<int>> _handlesByEndpoint =
      HashMap<Object, Set<int>>.identity();

  ComponentWaitable? operator [](int handle) => _waitables[handle];

  ComponentWaitable? find(int handle) {
    final entry = _endpoints[handle];
    return entry == null
        ? null
        : forEndpoint(handle, entry.endpoint, entry.name);
  }

  void register(int handle, Object endpoint, String name) {
    final existingEndpoint = _endpoints[handle]?.endpoint;
    if (existingEndpoint != null && !identical(existingEndpoint, endpoint)) {
      throw StateError(
        'Component async endpoint handle $handle changed identity.',
      );
    }
    if (existingEndpoint != null) return;
    _endpoints[handle] = (endpoint: endpoint, name: name);
    (_handlesByEndpoint[endpoint] ??= <int>{}).add(handle);
    final end = _GuestEnd.of[endpoint];
    if (end != null) {
      end.bind(handle, _waitables[handle] = ComponentWaitable(name));
    }
  }

  ComponentWaitable forEndpoint(int handle, Object endpoint, String name) {
    register(handle, endpoint, name);
    return _waitables.putIfAbsent(handle, () => ComponentWaitable(name));
  }

  void dropHandle(int handle) {
    final end = _GuestEnd.of[_endpoints[handle]!.endpoint];
    if (end != null) {
      end.unbind();
    } else {
      _waitables[handle]?.drop();
    }
    _removeHandle(handle);
  }

  void disposeEndpoint(Object endpoint) {
    _GuestEnd.of[endpoint]?.drop();
    final handles = _handlesByEndpoint.remove(endpoint);
    if (handles == null) {
      return;
    }
    for (final handle in handles) {
      _endpoints.remove(handle);
      _waitables.remove(handle)?.dispose();
    }
  }

  void _removeHandle(int handle) {
    _waitables.remove(handle);
    final endpoint = _endpoints.remove(handle)?.endpoint;
    if (endpoint == null) {
      return;
    }
    final handles = _handlesByEndpoint[endpoint];
    handles?.remove(handle);
    if (handles?.isEmpty ?? false) {
      _handlesByEndpoint.remove(endpoint);
    }
  }
}

final class _RegisteredAsyncValueType<T> {
  _RegisteredAsyncValueType({
    required this.table,
    required this.name,
    required this.kind,
    required this.valueValidator,
    required this.endpointWaitables,
    _RegisteredAsyncValueType<T>? equivalentType,
    this.binding,
    this.maxBufferedElements,
    this.onDrop,
    this.onDiscard,
  }) : _readableStreamType = kind == _ComponentAsyncValueKind.stream
           ? equivalentType?.readableStreamType ??
                 table.defineType<ComponentReadableStream<T>>(
                   '$name.readable',
                   onDrop: (endpoint) {
                     endpointWaitables.disposeEndpoint(endpoint);
                     endpoint.dispose();
                   },
                 )
           : null,
       _writableStreamType = kind == _ComponentAsyncValueKind.stream
           ? equivalentType?.writableStreamType ??
                 table.defineType<ComponentWritableStream<T>>(
                   '$name.writable',
                   onDrop: (endpoint) {
                     endpointWaitables.disposeEndpoint(endpoint);
                     endpoint.dispose();
                   },
                 )
           : null,
       _readableFutureType = kind == _ComponentAsyncValueKind.future
           ? equivalentType?.readableFutureType ??
                 table.defineType<ComponentReadableFuture<T>>(
                   '$name.readable',
                   onDrop: (endpoint) {
                     endpointWaitables.disposeEndpoint(endpoint);
                     endpoint.dispose();
                   },
                 )
           : null,
       _writableFutureType = kind == _ComponentAsyncValueKind.future
           ? equivalentType?.writableFutureType ??
                 table.defineType<ComponentWritableFuture<T>>(
                   '$name.writable',
                   onDrop: (endpoint) {
                     endpointWaitables.disposeEndpoint(endpoint);
                     endpoint.dispose();
                   },
                 )
           : null;

  final ComponentResourceTable table;
  final String name;
  final _ComponentAsyncValueKind kind;
  final _ComponentAsyncValueValidator valueValidator;
  final _ComponentEndpointWaitables endpointWaitables;
  final int? maxBufferedElements;
  final void Function()? onDrop;
  final void Function(T value)? onDiscard;
  final ComponentResourceType<ComponentReadableStream<T>>? _readableStreamType;
  final ComponentResourceType<ComponentWritableStream<T>>? _writableStreamType;
  final ComponentResourceType<ComponentReadableFuture<T>>? _readableFutureType;
  final ComponentResourceType<ComponentWritableFuture<T>>? _writableFutureType;

  final ComponentAsyncValueBinding? binding;
  Object? canonicalOwner;
  int Function(int)? guestIndex;
  Object Function()? runtimeTypeKey;
  Object? _resolvedTypeKey;
  Object? get payloadTypeKey => _resolvedTypeKey ??= runtimeTypeKey?.call();
  _RegisteredAsyncValueType? Function()? runtimeEquivalent;
  _RegisteredAsyncValueType? _resolvedEquivalent;
  bool _equivalentResolved = false;
  _RegisteredAsyncValueType? get _runtimeEquivalent {
    if (!_equivalentResolved) {
      _resolvedEquivalent = runtimeEquivalent?.call();
      _equivalentResolved = true;
    }
    return _resolvedEquivalent;
  }

  List<Object?> Function(List<Object?> values)? liftMemoryValues;
  void Function(
    List<Object?> values,
    void Function(List<Object?> values) store,
  )?
  lowerMemoryValues;
  void Function(Object? value)? discardMemoryValue;

  ComponentResourceType<ComponentReadableStream<T>>? get readableStreamType =>
      _runtimeEquivalent?.readableStreamType
          as ComponentResourceType<ComponentReadableStream<T>>? ??
      _readableStreamType;
  ComponentResourceType<ComponentWritableStream<T>>? get writableStreamType =>
      _runtimeEquivalent?.writableStreamType
          as ComponentResourceType<ComponentWritableStream<T>>? ??
      _writableStreamType;
  ComponentResourceType<ComponentReadableFuture<T>>? get readableFutureType =>
      _runtimeEquivalent?.readableFutureType
          as ComponentResourceType<ComponentReadableFuture<T>>? ??
      _readableFutureType;
  ComponentResourceType<ComponentWritableFuture<T>>? get writableFutureType =>
      _runtimeEquivalent?.writableFutureType
          as ComponentResourceType<ComponentWritableFuture<T>>? ??
      _writableFutureType;

  void _discard(T value) {
    try {
      discardMemoryValue?.call(value);
    } finally {
      onDiscard?.call(value);
    }
  }

  bool get _numericOrUnit =>
      valueValidator.kind == _ComponentAsyncValueShape.unit ||
      switch (valueValidator.primitive) {
        ComponentPrimitiveValueType.s8 ||
        ComponentPrimitiveValueType.u8 ||
        ComponentPrimitiveValueType.s16 ||
        ComponentPrimitiveValueType.u16 ||
        ComponentPrimitiveValueType.s32 ||
        ComponentPrimitiveValueType.u32 ||
        ComponentPrimitiveValueType.s64 ||
        ComponentPrimitiveValueType.u64 ||
        ComponentPrimitiveValueType.f32 ||
        ComponentPrimitiveValueType.f64 => true,
        _ => false,
      };

  ComponentAsyncCopySource<T> _copySource(
    wasm.Memory memory,
    int pointer,
    int count,
    ComponentCanonicalStringEncoding encoding,
  ) {
    _checkReadToMemoryRange(valueValidator, name, memory, pointer, count);
    var offset = pointer;
    return ComponentAsyncCopySource<T>(
      length: count,
      owner: canonicalOwner,
      checkSameOwner: !_numericOrUnit,
      readPrefix: (accepted) {
        final values = _readValuesFromMemory<T>(
          valueValidator,
          name,
          memory,
          offset,
          accepted,
          encoding,
        );
        offset += accepted * (valueValidator.memoryCodec?.byteLength ?? 0);
        return values;
      },
    );
  }

  ComponentAsyncCopyTarget<T> _copyTarget(
    wasm.Memory memory,
    int pointer,
    int count,
    ComponentCanonicalStringEncoding encoding,
    ComponentCanonicalRealloc? realloc,
  ) {
    var offset = pointer;
    return ComponentAsyncCopyTarget<T>(
      length: count,
      owner: canonicalOwner,
      writePrefix: (values) {
        _writeValuesToMemory(
          valueValidator,
          name,
          memory,
          offset,
          values,
          encoding,
          realloc,
        );
        offset += values.length * (valueValidator.memoryCodec?.byteLength ?? 0);
      },
    );
  }

  int _writeSource(
    ComponentWritableStream<T> stream,
    ComponentAsyncCopySource<T> source,
  ) => stream.writeSourceForCopy(source);

  Future<int> _writeSourceWhenAvailable(
    ComponentWritableStream<T> stream,
    ComponentAsyncCopySource<T> source, {
    bool asynchronous = true,
    bool deferCompletion = false,
  }) => stream.writeSourceWhenAvailableForCopy(
    source,
    asynchronous: asynchronous,
    deferCompletion: deferCompletion,
  );

  void _completeSource(
    ComponentWritableFuture<T> future,
    ComponentAsyncCopySource<T> source,
  ) {
    if (liftMemoryValues == null) {
      future.completeForCopy(source.readPrefix(1).single);
    } else {
      future.completeSourceForCopy(source);
    }
  }

  Future<void> _completeSourceWhenRead(
    ComponentWritableFuture<T> future,
    ComponentAsyncCopySource<T> source, {
    bool asynchronous = true,
    bool deferCompletion = false,
  }) => liftMemoryValues == null
      ? future.completeWhenReadForCopy(
          source.readPrefix(1).single,
          asynchronous: asynchronous,
          deferCompletion: deferCompletion,
        )
      : future.completeSourceWhenReadForCopy(
          source,
          asynchronous: asynchronous,
          deferCompletion: deferCompletion,
        );

  List<X> _readValuesFromMemory<X>(
    _ComponentAsyncValueValidator validator,
    String name,
    wasm.Memory memory,
    int pointer,
    int count,
    ComponentCanonicalStringEncoding encoding,
  ) {
    final raw = _readRawValuesFromMemory<Object?>(
      validator,
      name,
      memory,
      pointer,
      count,
      encoding,
    );
    return (liftMemoryValues?.call(raw) ?? raw).cast<X>();
  }

  void _writeValuesToMemory(
    _ComponentAsyncValueValidator validator,
    String name,
    wasm.Memory memory,
    int pointer,
    List<Object?> values,
    ComponentCanonicalStringEncoding encoding,
    ComponentCanonicalRealloc? realloc,
  ) {
    void store(List<Object?> raw) => _writeRawValuesToMemory(
      validator,
      name,
      memory,
      pointer,
      raw,
      encoding,
      realloc,
    );
    final lower = lowerMemoryValues;
    if (lower == null) {
      store(values);
    } else {
      lower(values, store);
    }
  }

  void _writeValueToMemory(
    _ComponentAsyncValueValidator validator,
    String name,
    wasm.Memory memory,
    int pointer,
    Object? value,
    ComponentCanonicalStringEncoding encoding,
    ComponentCanonicalRealloc? realloc,
  ) => _writeValuesToMemory(
    validator,
    name,
    memory,
    pointer,
    [value],
    encoding,
    realloc,
  );

  Object streamNew() {
    _requireKind(_ComponentAsyncValueKind.stream);
    return ComponentStream<T>(
      name,
      maxBufferedElements: maxBufferedElements,
      onDrop: onDrop,
      onDiscard: _discard,
    );
  }

  ComponentAsyncEndpointHandles streamNewHandles({bool guest = false}) {
    final stream = streamNew() as ComponentStream<T>;
    if (guest) {
      _GuestEnd.connect(stream.readable, stream.writable, future: false);
    }
    endpointWaitables.bindPayloadType(stream.readable, payloadTypeKey);
    endpointWaitables.bindPayloadType(stream.writable, payloadTypeKey);
    final readable = table.insert<ComponentReadableStream<T>>(
      readableStreamType!,
      stream.readable,
    );
    final writable = table.insert<ComponentWritableStream<T>>(
      writableStreamType!,
      stream.writable,
    );
    endpointWaitables.register(
      readable,
      stream.readable,
      '$name.readable#$readable',
    );
    endpointWaitables.register(
      writable,
      stream.writable,
      '$name.writable#$writable',
    );
    return ComponentAsyncEndpointHandles(
      readable: readable,
      writable: writable,
    );
  }

  Object _readableEndpoint(Object value) => switch (kind) {
    _ComponentAsyncValueKind.stream => switch (value) {
      ComponentStream<T>() => value.readable,
      ComponentReadableStream<T>() => value,
      _ => throw StateError(
        'Component async type $name expected a readable stream.',
      ),
    },
    _ComponentAsyncValueKind.future => switch (value) {
      ComponentFuture<T>() => value.readable,
      ComponentReadableFuture<T>() => value,
      _ => throw StateError(
        'Component async type $name expected a readable future.',
      ),
    },
  };

  void checkReadableEndpoint(Object value) => endpointWaitables
      .checkPayloadType(_readableEndpoint(value), payloadTypeKey);

  int lowerReadableEndpoint(Object value) {
    final endpoint = _readableEndpoint(value);
    endpointWaitables.bindPayloadType(endpoint, payloadTypeKey);
    switch (kind) {
      case _ComponentAsyncValueKind.stream:
        final handle = table.insert<ComponentReadableStream<T>>(
          readableStreamType!,
          endpoint as ComponentReadableStream<T>,
        );
        endpointWaitables.register(handle, endpoint, '$name.readable#$handle');
        return handle;
      case _ComponentAsyncValueKind.future:
        final handle = table.insert<ComponentReadableFuture<T>>(
          readableFutureType!,
          endpoint as ComponentReadableFuture<T>,
        );
        endpointWaitables.register(handle, endpoint, '$name.readable#$handle');
        return handle;
    }
  }

  Object peekReadableEndpoint(int handle) {
    final end = _GuestEnd.of[table.canonicalValueOf(handle)];
    if (end != null) {
      end.requireIdle('lift');
    } else {
      _requireEndpointTransferable(handle);
    }
    switch (kind) {
      case _ComponentAsyncValueKind.stream:
        table.borrow<ComponentReadableStream<T>, void>(
          readableStreamType!,
          handle,
          (endpoint) => endpoint.requireCopyIdle(),
        );
      case _ComponentAsyncValueKind.future:
        table.borrow<ComponentReadableFuture<T>, void>(
          readableFutureType!,
          handle,
          (endpoint) => endpoint.requireCopyIdle(),
        );
    }
    return table.canonicalValueOf(handle);
  }

  Object liftReadableEndpoint(int handle) {
    peekReadableEndpoint(handle);
    final endpoint = switch (kind) {
      _ComponentAsyncValueKind.stream => table.take<ComponentReadableStream<T>>(
        readableStreamType!,
        handle,
      ),
      _ComponentAsyncValueKind.future => table.take<ComponentReadableFuture<T>>(
        readableFutureType!,
        handle,
      ),
    };
    endpointWaitables.dropHandle(handle);
    return endpoint;
  }

  List<Object?> streamRead(Object? readable, int maxElements) {
    _requireKind(_ComponentAsyncValueKind.stream);
    final stream = _expectReadableStream(readable);
    return stream.readForCopy(maxElements);
  }

  Future<List<Object?>> streamReadWhenAvailable(
    Object? readable,
    int maxElements,
  ) {
    _requireKind(_ComponentAsyncValueKind.stream);
    return _expectReadableStream(readable)
        .readWhenAvailableForCopy(maxElements)
        .then<List<Object?>>((values) => values);
  }

  List<Object?> streamReadHandle(int readable, int maxElements) {
    return table.borrow<ComponentReadableStream<T>, List<Object?>>(
      readableStreamType!,
      readable,
      (stream) => stream.readForCopy(maxElements),
    );
  }

  Future<List<Object?>> streamReadHandleWhenAvailable(
    int readable,
    int maxElements,
  ) {
    return table.borrowAsync<ComponentReadableStream<T>, List<Object?>>(
      readableStreamType!,
      readable,
      (stream) => stream
          .readWhenAvailableForCopy(maxElements)
          .then<List<Object?>>((values) => values),
    );
  }

  int streamWrite(Object? writable, Object? values) {
    _requireKind(_ComponentAsyncValueKind.stream);
    final stream = _expectWritableStream(writable);
    final typedValues = _expectIterableValues(values);
    return stream.writeAllForCopy(typedValues);
  }

  Future<int> streamWriteWhenAvailable(Object? writable, Object? values) {
    _requireKind(_ComponentAsyncValueKind.stream);
    final stream = _expectWritableStream(writable);
    final typedValues = _expectIterableValues(values);
    return stream.writeWhenAvailableForCopy(typedValues);
  }

  ComponentAsyncCopyResult streamWriteFromMemory(
    Object? writable,
    wasm.Memory memory,
    int pointer,
    int elementCount, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  ]) {
    _requireKind(_ComponentAsyncValueKind.stream);
    final stream = _expectWritableStream(writable);
    final values = _copySource(memory, pointer, elementCount, stringEncoding);
    try {
      final written = _writeSource(stream, values);
      return ComponentAsyncCopyResult.completed(written);
    } on ComponentAsyncEndpointStateError catch (error) {
      return _endpointFailureCopyResult(error);
    }
  }

  int streamWriteHandle(int writable, Object? values) {
    return table.borrow<ComponentWritableStream<T>, int>(
      writableStreamType!,
      writable,
      (stream) {
        final typedValues = _expectIterableValues(values);
        return stream.writeAllForCopy(typedValues);
      },
    );
  }

  ComponentAsyncCopyResult streamWriteHandleFromMemory(
    int writable,
    wasm.Memory memory,
    int pointer,
    int elementCount, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  ]) {
    return table.borrow<ComponentWritableStream<T>, ComponentAsyncCopyResult>(
      writableStreamType!,
      writable,
      (stream) {
        final values = _copySource(
          memory,
          pointer,
          elementCount,
          stringEncoding,
        );
        try {
          final written = _writeSource(stream, values);
          return ComponentAsyncCopyResult.completed(written);
        } on ComponentAsyncEndpointStateError catch (error) {
          return _endpointFailureCopyResult(error);
        }
      },
    );
  }

  Future<ComponentAsyncCopyResult> streamWriteHandleFromMemoryWhenAvailable(
    int writable,
    wasm.Memory memory,
    int pointer,
    int elementCount, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  ]) {
    if (ComponentGuestCall.current != null) {
      return _synchronousCopy(
        writable,
        () => streamWriteHandleFromMemoryEvent(
          writable,
          memory,
          pointer,
          elementCount,
          stringEncoding,
        ),
      );
    }
    return table.borrowAsync<
      ComponentWritableStream<T>,
      ComponentAsyncCopyResult
    >(writableStreamType!, writable, (stream) async {
      final values = _copySource(memory, pointer, elementCount, stringEncoding);
      try {
        final written = await _writeSourceWhenAvailable(
          stream,
          values,
          asynchronous: false,
        );
        return ComponentAsyncCopyResult.completed(written);
      } on ComponentAsyncEndpointStateError catch (error) {
        return _endpointFailureCopyResult(error);
      }
    });
  }

  int streamWriteHandleFromMemoryEvent(
    int writable,
    wasm.Memory memory,
    int pointer,
    int elementCount, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  ]) {
    final waitable = _existingEndpointWaitable(writable);
    return table.borrow<ComponentWritableStream<T>, int>(
      writableStreamType!,
      writable,
      (stream) {
        final values = _copySource(
          memory,
          pointer,
          elementCount,
          stringEncoding,
        );
        if (stream.canWriteSourceImmediately(values.length)) {
          try {
            final written = _writeSource(stream, values);
            return ComponentAsyncCopyResult.completed(written).packedResult;
          } on ComponentAsyncEndpointStateError catch (error) {
            return _endpointFailureCopyResult(error).packedResult;
          }
        }

        stream.requireCopyIdle();
        waitable.beginCopy();
        final pending = table
            .borrowAsync<ComponentWritableStream<T>, ComponentAsyncCopyResult>(
              writableStreamType!,
              writable,
              (stream) async {
                try {
                  final written = await _writeSourceWhenAvailable(
                    stream,
                    values,
                    asynchronous: Zone.current[_canonicalCopyModeKey] != false,
                    deferCompletion: true,
                  );
                  return ComponentAsyncCopyResult.completed(written);
                } on ComponentAsyncEndpointStateError catch (error) {
                  return _endpointFailureCopyResult(error);
                }
              },
            );
        _publishCopyEvent(
          waitable,
          ComponentWaitableEventCode.streamWrite,
          writable,
          pending,
          progress: () => stream.copyProgress,
          isDropped: () => stream.isClosed,
          onDelivered: (result) => stream.finishDeferredCopy(
            dropped: result.status == ComponentAsyncCopyStatus.dropped,
          ),
        );
        return componentAsyncBlocked;
      },
    );
  }

  Future<ComponentAsyncCopyResult> streamWriteHandleWithoutMemoryWhenAvailable(
    int writable,
    int elementCount,
  ) {
    if (ComponentGuestCall.current != null) {
      return _synchronousCopy(
        writable,
        () => streamWriteHandleWithoutMemoryEvent(writable, elementCount),
      );
    }
    final values = _unitValues(elementCount);
    return table
        .borrowAsync<ComponentWritableStream<T>, ComponentAsyncCopyResult>(
          writableStreamType!,
          writable,
          (stream) async {
            try {
              final written = await stream.writeWhenAvailableForCopy(
                values,
                asynchronous: false,
              );
              return ComponentAsyncCopyResult.completed(written);
            } on ComponentAsyncEndpointStateError catch (error) {
              return _endpointFailureCopyResult(error);
            }
          },
        );
  }

  int streamWriteHandleWithoutMemoryEvent(int writable, int elementCount) {
    _unitValue();
    _checkCopyElementCount(elementCount);
    final values = ComponentAsyncCopySource<T>(
      length: elementCount,
      readPrefix: _unitValues,
    );
    final waitable = _existingEndpointWaitable(writable);
    return table.borrow<ComponentWritableStream<T>, int>(
      writableStreamType!,
      writable,
      (stream) {
        if (stream.canWriteSourceImmediately(values.length)) {
          try {
            final written = stream.writeSourceForCopy(values);
            return ComponentAsyncCopyResult.completed(written).packedResult;
          } on ComponentAsyncEndpointStateError catch (error) {
            return _endpointFailureCopyResult(error).packedResult;
          }
        }

        stream.requireCopyIdle();
        waitable.beginCopy();
        final pending = table
            .borrowAsync<ComponentWritableStream<T>, ComponentAsyncCopyResult>(
              writableStreamType!,
              writable,
              (stream) async {
                try {
                  final written = await stream.writeSourceWhenAvailableForCopy(
                    values,
                    asynchronous: Zone.current[_canonicalCopyModeKey] != false,
                    deferCompletion: true,
                  );
                  return ComponentAsyncCopyResult.completed(written);
                } on ComponentAsyncEndpointStateError catch (error) {
                  return _endpointFailureCopyResult(error);
                }
              },
            );
        _publishCopyEvent(
          waitable,
          ComponentWaitableEventCode.streamWrite,
          writable,
          pending,
          progress: () => stream.copyProgress,
          isDropped: () => stream.isClosed,
          onDelivered: (result) => stream.finishDeferredCopy(
            dropped: result.status == ComponentAsyncCopyStatus.dropped,
          ),
        );
        return componentAsyncBlocked;
      },
    );
  }

  Future<int> streamWriteHandleWhenAvailable(int writable, Object? values) {
    final typedValues = _expectIterableValues(values);
    return table.borrowAsync<ComponentWritableStream<T>, int>(
      writableStreamType!,
      writable,
      (stream) => stream.writeWhenAvailableForCopy(typedValues),
    );
  }

  ComponentAsyncCopyResult streamReadToMemory(
    Object? readable,
    wasm.Memory memory,
    int pointer,
    int maxElements, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
    ComponentCanonicalRealloc? realloc,
  ]) {
    _requireKind(_ComponentAsyncValueKind.stream);
    _requireReallocForReadToMemory(valueValidator, name, realloc, maxElements);
    final stream = _expectReadableStream(readable);
    _checkReadToMemoryRange(valueValidator, name, memory, pointer, maxElements);
    try {
      final count = stream.readIntoForCopy(
        _copyTarget(memory, pointer, maxElements, stringEncoding, realloc),
      );
      return _streamReadCountResult(stream, count);
    } on ComponentAsyncEndpointStateError catch (error) {
      return _endpointFailureCopyResult(error);
    }
  }

  ComponentAsyncCopyResult streamReadHandleToMemory(
    int readable,
    wasm.Memory memory,
    int pointer,
    int maxElements, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
    ComponentCanonicalRealloc? realloc,
  ]) {
    return table.borrow<ComponentReadableStream<T>, ComponentAsyncCopyResult>(
      readableStreamType!,
      readable,
      (stream) {
        _requireReallocForReadToMemory(
          valueValidator,
          name,
          realloc,
          maxElements,
        );
        _checkReadToMemoryRange(
          valueValidator,
          name,
          memory,
          pointer,
          maxElements,
        );
        try {
          final count = stream.readIntoForCopy(
            _copyTarget(memory, pointer, maxElements, stringEncoding, realloc),
          );
          return _streamReadCountResult(stream, count);
        } on ComponentAsyncEndpointStateError catch (error) {
          return _endpointFailureCopyResult(error);
        }
      },
    );
  }

  Future<ComponentAsyncCopyResult> streamReadHandleToMemoryWhenAvailable(
    int readable,
    wasm.Memory memory,
    int pointer,
    int maxElements, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
    ComponentCanonicalRealloc? realloc,
  ]) {
    if (ComponentGuestCall.current != null) {
      return _synchronousCopy(
        readable,
        () => streamReadHandleToMemoryEvent(
          readable,
          memory,
          pointer,
          maxElements,
          stringEncoding,
          realloc,
        ),
      );
    }
    return table.borrowAsync<
      ComponentReadableStream<T>,
      ComponentAsyncCopyResult
    >(readableStreamType!, readable, (stream) {
      _requireReallocForReadToMemory(
        valueValidator,
        name,
        realloc,
        maxElements,
      );
      _checkReadToMemoryRange(
        valueValidator,
        name,
        memory,
        pointer,
        maxElements,
      );
      return stream
          .readIntoWhenAvailableForCopy(
            _copyTarget(memory, pointer, maxElements, stringEncoding, realloc),
            asynchronous: false,
          )
          .then<ComponentAsyncCopyResult>(
            (count) => _streamReadCountResult(stream, count),
            onError: (Object error, StackTrace stackTrace) {
              if (error is ComponentAsyncEndpointStateError) {
                return _endpointFailureCopyResult(error);
              }
              Error.throwWithStackTrace(error, stackTrace);
            },
          );
    });
  }

  int streamReadHandleToMemoryEvent(
    int readable,
    wasm.Memory memory,
    int pointer,
    int maxElements, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
    ComponentCanonicalRealloc? realloc,
  ]) {
    final waitable = _existingEndpointWaitable(readable);
    return table.borrow<ComponentReadableStream<T>, int>(
      readableStreamType!,
      readable,
      (stream) {
        _requireReallocForReadToMemory(
          valueValidator,
          name,
          realloc,
          maxElements,
        );
        _checkReadToMemoryRange(
          valueValidator,
          name,
          memory,
          pointer,
          maxElements,
        );
        if (maxElements == 0 || stream.canReadImmediatelyForCopy) {
          final count = stream.readIntoForCopy(
            _copyTarget(memory, pointer, maxElements, stringEncoding, realloc),
          );
          return _streamReadCountResult(stream, count).packedResult;
        }

        stream.requireCopyIdle();
        waitable.beginCopy();
        final pending = table
            .borrowAsync<ComponentReadableStream<T>, ComponentAsyncCopyResult>(
              readableStreamType!,
              readable,
              (stream) {
                return stream
                    .readIntoWhenAvailableForCopy(
                      _copyTarget(
                        memory,
                        pointer,
                        maxElements,
                        stringEncoding,
                        realloc,
                      ),
                      asynchronous:
                          Zone.current[_canonicalCopyModeKey] != false,
                      deferCompletion: true,
                    )
                    .then((count) => _streamReadCountResult(stream, count));
              },
            );
        _publishCopyEvent(
          waitable,
          ComponentWaitableEventCode.streamRead,
          readable,
          pending,
          progress: () => stream.copyProgress,
          isDropped: () => stream.isEndOfStream,
          onDelivered: (result) => stream.finishDeferredCopy(
            dropped: result.status == ComponentAsyncCopyStatus.dropped,
          ),
        );
        return componentAsyncBlocked;
      },
    );
  }

  Future<ComponentAsyncCopyResult> streamReadHandleWithoutMemoryWhenAvailable(
    int readable,
    int maxElements,
  ) {
    if (ComponentGuestCall.current != null) {
      return _synchronousCopy(
        readable,
        () => streamReadHandleWithoutMemoryEvent(readable, maxElements),
      );
    }
    _unitValue();
    return table
        .borrowAsync<ComponentReadableStream<T>, ComponentAsyncCopyResult>(
          readableStreamType!,
          readable,
          (stream) async {
            try {
              final values = await stream.readWhenAvailableForCopy(
                maxElements,
                asynchronous: false,
              );
              return _streamReadResult(stream, values);
            } on ComponentAsyncEndpointStateError catch (error) {
              return _endpointFailureCopyResult(error);
            }
          },
        );
  }

  int streamReadHandleWithoutMemoryEvent(int readable, int maxElements) {
    _unitValue();
    final waitable = _existingEndpointWaitable(readable);
    return table.borrow<ComponentReadableStream<T>, int>(
      readableStreamType!,
      readable,
      (stream) {
        if (maxElements == 0 || stream.canReadImmediatelyForCopy) {
          final values = stream.readForCopy(maxElements);
          return _streamReadResult(stream, values).packedResult;
        }

        stream.requireCopyIdle();
        waitable.beginCopy();
        final pending = table
            .borrowAsync<ComponentReadableStream<T>, ComponentAsyncCopyResult>(
              readableStreamType!,
              readable,
              (stream) {
                return stream
                    .readIntoWhenAvailableForCopy(
                      ComponentAsyncCopyTarget<T>(
                        length: maxElements,
                        writePrefix: (_) {},
                      ),
                      asynchronous:
                          Zone.current[_canonicalCopyModeKey] != false,
                      deferCompletion: true,
                    )
                    .then((count) => _streamReadCountResult(stream, count));
              },
            );
        _publishCopyEvent(
          waitable,
          ComponentWaitableEventCode.streamRead,
          readable,
          pending,
          progress: () => stream.copyProgress,
          isDropped: () => stream.isEndOfStream,
          onDelivered: (result) => stream.finishDeferredCopy(
            dropped: result.status == ComponentAsyncCopyStatus.dropped,
          ),
        );
        return componentAsyncBlocked;
      },
    );
  }

  ComponentAsyncCopyResult _streamReadResult(
    ComponentReadableStream<T> stream,
    List<T> values,
  ) {
    return _streamReadCountResult(stream, values.length);
  }

  ComponentAsyncCopyResult _streamReadCountResult(
    ComponentReadableStream<T> stream,
    int count,
  ) => count == 0 && stream.isEndOfStream
      ? ComponentAsyncCopyResult.dropped()
      : ComponentAsyncCopyResult.completed(count);

  void streamCancelRead(Object? readable) {
    _requireKind(_ComponentAsyncValueKind.stream);
    _expectReadableStream(readable).cancelPendingCopy();
  }

  int streamCancelReadHandle(int readable, {required bool isAsync}) {
    return _cancelCopy(
      handle: readable,
      eventCode: ComponentWaitableEventCode.streamRead,
      isAsync: isAsync,
      requestCancel: () {
        table.borrow<ComponentReadableStream<T>, void>(
          readableStreamType!,
          readable,
          (stream) => stream.requestCopyCancellation(),
        );
      },
      cancel: () {
        table.borrow<ComponentReadableStream<T>, void>(
          readableStreamType!,
          readable,
          (stream) {
            stream.cancelRequestedCopy();
          },
        );
      },
    );
  }

  Future<int> streamCancelReadHandleWhenReady(
    int readable, {
    required bool isAsync,
  }) {
    return _cancelCopyWhenReady(
      handle: readable,
      eventCode: ComponentWaitableEventCode.streamRead,
      isAsync: isAsync,
      requestCancel: () {
        table.borrow<ComponentReadableStream<T>, void>(
          readableStreamType!,
          readable,
          (stream) => stream.requestCopyCancellation(),
        );
      },
      cancel: () {
        table.borrow<ComponentReadableStream<T>, void>(
          readableStreamType!,
          readable,
          (stream) {
            stream.cancelRequestedCopy();
          },
        );
      },
    );
  }

  void streamCancelWrite(Object? writable) {
    _requireKind(_ComponentAsyncValueKind.stream);
    _expectWritableStream(writable).cancelPendingCopy();
  }

  int streamCancelWriteHandle(int writable, {required bool isAsync}) {
    return _cancelCopy(
      handle: writable,
      eventCode: ComponentWaitableEventCode.streamWrite,
      isAsync: isAsync,
      requestCancel: () {
        table.borrow<ComponentWritableStream<T>, void>(
          writableStreamType!,
          writable,
          (stream) => stream.requestCopyCancellation(),
        );
      },
      cancel: () {
        table.borrow<ComponentWritableStream<T>, void>(
          writableStreamType!,
          writable,
          (stream) {
            stream.cancelRequestedCopy();
          },
        );
      },
    );
  }

  Future<int> streamCancelWriteHandleWhenReady(
    int writable, {
    required bool isAsync,
  }) {
    return _cancelCopyWhenReady(
      handle: writable,
      eventCode: ComponentWaitableEventCode.streamWrite,
      isAsync: isAsync,
      requestCancel: () {
        table.borrow<ComponentWritableStream<T>, void>(
          writableStreamType!,
          writable,
          (stream) => stream.requestCopyCancellation(),
        );
      },
      cancel: () {
        table.borrow<ComponentWritableStream<T>, void>(
          writableStreamType!,
          writable,
          (stream) {
            stream.cancelRequestedCopy();
          },
        );
      },
    );
  }

  void streamDropReadable(Object? readable) {
    _requireKind(_ComponentAsyncValueKind.stream);
    _expectReadableStream(readable).drop();
  }

  void streamDropReadableHandle(int readable) {
    _requireEndpointWaitableDroppable(readable);
    table.borrow<ComponentReadableStream<T>, void>(
      readableStreamType!,
      readable,
      (stream) => stream.requireDroppable(),
    );
    table.drop<ComponentReadableStream<T>>(readableStreamType!, readable);
  }

  void streamDropWritable(Object? writable) {
    _requireKind(_ComponentAsyncValueKind.stream);
    _expectWritableStream(writable).drop();
  }

  void streamDropWritableHandle(int writable) {
    _requireEndpointWaitableDroppable(writable);
    table.borrow<ComponentWritableStream<T>, void>(
      writableStreamType!,
      writable,
      (stream) => stream.requireDroppable(),
    );
    table.drop<ComponentWritableStream<T>>(writableStreamType!, writable);
  }

  Object futureNew() {
    _requireKind(_ComponentAsyncValueKind.future);
    return ComponentFuture<T>(name, onDrop: onDrop, onDiscard: _discard);
  }

  ComponentAsyncEndpointHandles futureNewHandles({bool guest = false}) {
    final future = futureNew() as ComponentFuture<T>;
    if (guest) {
      _GuestEnd.connect(future.readable, future.writable, future: true);
    }
    endpointWaitables.bindPayloadType(future.readable, payloadTypeKey);
    endpointWaitables.bindPayloadType(future.writable, payloadTypeKey);
    final readable = table.insert<ComponentReadableFuture<T>>(
      readableFutureType!,
      future.readable,
    );
    final writable = table.insert<ComponentWritableFuture<T>>(
      writableFutureType!,
      future.writable,
    );
    endpointWaitables.register(
      readable,
      future.readable,
      '$name.readable#$readable',
    );
    endpointWaitables.register(
      writable,
      future.writable,
      '$name.writable#$writable',
    );
    return ComponentAsyncEndpointHandles(
      readable: readable,
      writable: writable,
    );
  }

  Object? futureRead(Object? readable) {
    _requireKind(_ComponentAsyncValueKind.future);
    return _expectReadableFuture(readable).readForCopy();
  }

  Future<Object?> futureReadWhenReady(Object? readable) {
    _requireKind(_ComponentAsyncValueKind.future);
    return _expectReadableFuture(readable).readWhenReadyForCopy();
  }

  Object? futureReadHandle(int readable) {
    return table.borrow<ComponentReadableFuture<T>, Object?>(
      readableFutureType!,
      readable,
      (future) => future.readForCopy(),
    );
  }

  Future<Object?> futureReadHandleWhenReady(int readable) {
    return table.borrowAsync<ComponentReadableFuture<T>, Object?>(
      readableFutureType!,
      readable,
      (future) => future.readWhenReadyForCopy(),
    );
  }

  ComponentAsyncCopyResult futureReadToMemory(
    Object? readable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
    ComponentCanonicalRealloc? realloc,
  ]) {
    _requireKind(_ComponentAsyncValueKind.future);
    _requireReallocForReadToMemory(valueValidator, name, realloc, 1);
    final future = _expectReadableFuture(readable);
    _checkReadToMemoryRange(valueValidator, name, memory, pointer, 1);
    final value = future.readForCanonicalCopy(owner: canonicalOwner);
    _writeValueToMemory(
      valueValidator,
      name,
      memory,
      pointer,
      value,
      stringEncoding,
      realloc,
    );
    return ComponentAsyncCopyResult.completed(0);
  }

  ComponentAsyncCopyResult futureReadHandleToMemory(
    int readable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
    ComponentCanonicalRealloc? realloc,
  ]) {
    return table.borrow<ComponentReadableFuture<T>, ComponentAsyncCopyResult>(
      readableFutureType!,
      readable,
      (future) {
        _requireReallocForReadToMemory(valueValidator, name, realloc, 1);
        _checkReadToMemoryRange(valueValidator, name, memory, pointer, 1);
        _writeValueToMemory(
          valueValidator,
          name,
          memory,
          pointer,
          future.readForCanonicalCopy(owner: canonicalOwner),
          stringEncoding,
          realloc,
        );
        return ComponentAsyncCopyResult.completed(0);
      },
    );
  }

  Future<ComponentAsyncCopyResult> futureReadHandleToMemoryWhenReady(
    int readable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
    ComponentCanonicalRealloc? realloc,
  ]) {
    if (ComponentGuestCall.current != null) {
      return _synchronousCopy(
        readable,
        () => futureReadHandleToMemoryEvent(
          readable,
          memory,
          pointer,
          stringEncoding,
          realloc,
        ),
      );
    }
    return table
        .borrowAsync<ComponentReadableFuture<T>, ComponentAsyncCopyResult>(
          readableFutureType!,
          readable,
          (future) {
            _requireReallocForReadToMemory(valueValidator, name, realloc, 1);
            _checkReadToMemoryRange(valueValidator, name, memory, pointer, 1);
            return future
                .readWhenReadyForCanonicalCopy(
                  owner: canonicalOwner,
                  asynchronous: false,
                )
                .then<ComponentAsyncCopyResult>((value) {
                  _writeValueToMemory(
                    valueValidator,
                    name,
                    memory,
                    pointer,
                    value,
                    stringEncoding,
                    realloc,
                  );
                  return ComponentAsyncCopyResult.completed(0);
                });
          },
        );
  }

  int futureReadHandleToMemoryEvent(
    int readable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
    ComponentCanonicalRealloc? realloc,
  ]) {
    final waitable = _existingEndpointWaitable(readable);
    return table.borrow<ComponentReadableFuture<T>, int>(
      readableFutureType!,
      readable,
      (future) {
        _requireReallocForReadToMemory(valueValidator, name, realloc, 1);
        _checkReadToMemoryRange(valueValidator, name, memory, pointer, 1);
        if (future.isReady) {
          _writeValueToMemory(
            valueValidator,
            name,
            memory,
            pointer,
            future.readForCanonicalCopy(owner: canonicalOwner),
            stringEncoding,
            realloc,
          );
          return ComponentAsyncCopyResult.completed(0).packedResult;
        }

        future.requireCopyIdle();
        waitable.beginCopy();
        final pending = table
            .borrowAsync<ComponentReadableFuture<T>, ComponentAsyncCopyResult>(
              readableFutureType!,
              readable,
              (future) {
                return future
                    .readWhenReadyForCanonicalCopy(
                      owner: canonicalOwner,
                      asynchronous:
                          Zone.current[_canonicalCopyModeKey] != false,
                      deferCompletion: true,
                    )
                    .then<ComponentAsyncCopyResult>((value) {
                      _writeValueToMemory(
                        valueValidator,
                        name,
                        memory,
                        pointer,
                        value,
                        stringEncoding,
                        realloc,
                      );
                      return ComponentAsyncCopyResult.completed(0);
                    });
              },
            );
        _publishCopyEvent(
          waitable,
          ComponentWaitableEventCode.futureRead,
          readable,
          pending,
          onDelivered: (result) => future.finishDeferredCopy(
            cancelled: result.status == ComponentAsyncCopyStatus.cancelled,
          ),
        );
        return componentAsyncBlocked;
      },
    );
  }

  Future<ComponentAsyncCopyResult> futureReadHandleWithoutMemoryWhenReady(
    int readable,
  ) {
    if (ComponentGuestCall.current != null) {
      return _synchronousCopy(
        readable,
        () => futureReadHandleWithoutMemoryEvent(readable),
      );
    }
    _unitValue();
    return table
        .borrowAsync<ComponentReadableFuture<T>, ComponentAsyncCopyResult>(
          readableFutureType!,
          readable,
          (future) async {
            try {
              await future.readWhenReadyForCopy(asynchronous: false);
              return ComponentAsyncCopyResult.completed(0);
            } on ComponentAsyncEndpointStateError catch (error) {
              return _endpointFailureCopyResult(error);
            }
          },
        );
  }

  int futureReadHandleWithoutMemoryEvent(int readable) {
    _unitValue();
    final waitable = _existingEndpointWaitable(readable);
    return table.borrow<ComponentReadableFuture<T>, int>(
      readableFutureType!,
      readable,
      (future) {
        if (future.isReady) {
          future.readForCopy();
          return ComponentAsyncCopyResult.completed(0).packedResult;
        }

        future.requireCopyIdle();
        waitable.beginCopy();
        final pending = table
            .borrowAsync<ComponentReadableFuture<T>, ComponentAsyncCopyResult>(
              readableFutureType!,
              readable,
              (future) async {
                await future.readWhenReadyForCopy(
                  asynchronous: Zone.current[_canonicalCopyModeKey] != false,
                  deferCompletion: true,
                );
                return ComponentAsyncCopyResult.completed(0);
              },
            );
        _publishCopyEvent(
          waitable,
          ComponentWaitableEventCode.futureRead,
          readable,
          pending,
          onDelivered: (result) => future.finishDeferredCopy(
            cancelled: result.status == ComponentAsyncCopyStatus.cancelled,
          ),
        );
        return componentAsyncBlocked;
      },
    );
  }

  ComponentAsyncCopyResult futureWrite(Object? writable, Object? value) {
    _requireKind(_ComponentAsyncValueKind.future);
    if (value is! T) {
      throw StateError('Component async type $name expected $T value.');
    }
    valueValidator.validate(name, value);
    try {
      _expectWritableFuture(writable).completeForCopy(value);
      return ComponentAsyncCopyResult.completed(0);
    } on ComponentAsyncEndpointStateError catch (error) {
      return _endpointFailureCopyResult(error);
    }
  }

  ComponentAsyncCopyResult futureWriteFromMemory(
    Object? writable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  ]) {
    _requireKind(_ComponentAsyncValueKind.future);
    final value = _copySource(memory, pointer, 1, stringEncoding);
    try {
      _completeSource(_expectWritableFuture(writable), value);
      return ComponentAsyncCopyResult.completed(0);
    } on ComponentAsyncEndpointStateError catch (error) {
      return _endpointFailureCopyResult(error);
    }
  }

  ComponentAsyncCopyResult futureWriteHandle(int writable, Object? value) {
    return table.borrow<ComponentWritableFuture<T>, ComponentAsyncCopyResult>(
      writableFutureType!,
      writable,
      (future) {
        if (value is! T) {
          throw StateError('Component async type $name expected $T value.');
        }
        valueValidator.validate(name, value);
        try {
          future.completeForCopy(value);
          return ComponentAsyncCopyResult.completed(0);
        } on ComponentAsyncEndpointStateError catch (error) {
          return _endpointFailureCopyResult(error);
        }
      },
    );
  }

  ComponentAsyncCopyResult futureWriteHandleFromMemory(
    int writable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  ]) {
    return table.borrow<ComponentWritableFuture<T>, ComponentAsyncCopyResult>(
      writableFutureType!,
      writable,
      (future) {
        final value = _copySource(memory, pointer, 1, stringEncoding);
        try {
          _completeSource(future, value);
          return ComponentAsyncCopyResult.completed(0);
        } on ComponentAsyncEndpointStateError catch (error) {
          return _endpointFailureCopyResult(error);
        }
      },
    );
  }

  Future<ComponentAsyncCopyResult> futureWriteHandleFromMemoryWhenRead(
    int writable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  ]) {
    if (ComponentGuestCall.current != null) {
      return _synchronousCopy(
        writable,
        () => futureWriteHandleFromMemoryEvent(
          writable,
          memory,
          pointer,
          stringEncoding,
        ),
      );
    }
    return table
        .borrowAsync<ComponentWritableFuture<T>, ComponentAsyncCopyResult>(
          writableFutureType!,
          writable,
          (future) async {
            final value = _copySource(memory, pointer, 1, stringEncoding);
            try {
              await _completeSourceWhenRead(future, value, asynchronous: false);
              return ComponentAsyncCopyResult.completed(0);
            } on ComponentAsyncEndpointStateError catch (error) {
              return _endpointFailureCopyResult(error);
            }
          },
        );
  }

  int futureWriteHandleFromMemoryEvent(
    int writable,
    wasm.Memory memory,
    int pointer, [
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  ]) {
    final waitable = _existingEndpointWaitable(writable);
    return table.borrow<ComponentWritableFuture<T>, int>(
      writableFutureType!,
      writable,
      (future) {
        final value = _copySource(memory, pointer, 1, stringEncoding);
        if (!future.canComplete || future.hasPendingReader) {
          try {
            _completeSource(future, value);
            return ComponentAsyncCopyResult.completed(0).packedResult;
          } on ComponentAsyncEndpointStateError catch (error) {
            return _endpointFailureCopyResult(error).packedResult;
          }
        }

        future.requireCopyIdle();
        waitable.beginCopy();
        final pending = table
            .borrowAsync<ComponentWritableFuture<T>, ComponentAsyncCopyResult>(
              writableFutureType!,
              writable,
              (future) {
                return _completeSourceWhenRead(
                  future,
                  value,
                  asynchronous: Zone.current[_canonicalCopyModeKey] != false,
                  deferCompletion: true,
                ).then((_) {
                  return ComponentAsyncCopyResult.completed(0);
                });
              },
            );
        _publishCopyEvent(
          waitable,
          ComponentWaitableEventCode.futureWrite,
          writable,
          pending,
          onDelivered: (result) => future.finishDeferredCopy(
            cancelled: result.status == ComponentAsyncCopyStatus.cancelled,
          ),
        );
        return componentAsyncBlocked;
      },
    );
  }

  Future<ComponentAsyncCopyResult> futureWriteHandleWithoutMemoryWhenRead(
    int writable,
  ) {
    if (ComponentGuestCall.current != null) {
      return _synchronousCopy(
        writable,
        () => futureWriteHandleWithoutMemoryEvent(writable),
      );
    }
    final value = _unitValue();
    return table
        .borrowAsync<ComponentWritableFuture<T>, ComponentAsyncCopyResult>(
          writableFutureType!,
          writable,
          (future) async {
            try {
              await future.completeWhenReadForCopy(value, asynchronous: false);
              return ComponentAsyncCopyResult.completed(0);
            } on ComponentAsyncEndpointStateError catch (error) {
              return _endpointFailureCopyResult(error);
            }
          },
        );
  }

  int futureWriteHandleWithoutMemoryEvent(int writable) {
    final value = _unitValue();
    final waitable = _existingEndpointWaitable(writable);
    return table.borrow<ComponentWritableFuture<T>, int>(
      writableFutureType!,
      writable,
      (future) {
        if (!future.canComplete || future.hasPendingReader) {
          try {
            future.completeForCopy(value);
            return ComponentAsyncCopyResult.completed(0).packedResult;
          } on ComponentAsyncEndpointStateError catch (error) {
            return _endpointFailureCopyResult(error).packedResult;
          }
        }

        future.requireCopyIdle();
        waitable.beginCopy();
        final pending = table
            .borrowAsync<ComponentWritableFuture<T>, ComponentAsyncCopyResult>(
              writableFutureType!,
              writable,
              (future) async {
                await future.completeWhenReadForCopy(
                  value,
                  asynchronous: Zone.current[_canonicalCopyModeKey] != false,
                  deferCompletion: true,
                );
                return ComponentAsyncCopyResult.completed(0);
              },
            );
        _publishCopyEvent(
          waitable,
          ComponentWaitableEventCode.futureWrite,
          writable,
          pending,
          onDelivered: (result) => future.finishDeferredCopy(
            cancelled: result.status == ComponentAsyncCopyStatus.cancelled,
          ),
        );
        return componentAsyncBlocked;
      },
    );
  }

  void futureCancelRead(Object? readable) {
    _requireKind(_ComponentAsyncValueKind.future);
    _expectReadableFuture(readable).cancelPendingCopy();
  }

  int futureCancelReadHandle(int readable, {required bool isAsync}) {
    return _cancelCopy(
      handle: readable,
      eventCode: ComponentWaitableEventCode.futureRead,
      isAsync: isAsync,
      requestCancel: () {
        table.borrow<ComponentReadableFuture<T>, void>(
          readableFutureType!,
          readable,
          (future) => future.requestCopyCancellation(),
        );
      },
      cancel: () {
        table.borrow<ComponentReadableFuture<T>, void>(
          readableFutureType!,
          readable,
          (future) {
            future.cancelRequestedCopy();
          },
        );
      },
    );
  }

  Future<int> futureCancelReadHandleWhenReady(
    int readable, {
    required bool isAsync,
  }) {
    return _cancelCopyWhenReady(
      handle: readable,
      eventCode: ComponentWaitableEventCode.futureRead,
      isAsync: isAsync,
      requestCancel: () {
        table.borrow<ComponentReadableFuture<T>, void>(
          readableFutureType!,
          readable,
          (future) => future.requestCopyCancellation(),
        );
      },
      cancel: () {
        table.borrow<ComponentReadableFuture<T>, void>(
          readableFutureType!,
          readable,
          (future) {
            future.cancelRequestedCopy();
          },
        );
      },
    );
  }

  void futureCancelWrite(Object? writable) {
    _requireKind(_ComponentAsyncValueKind.future);
    _expectWritableFuture(writable).cancelPendingCopy();
  }

  int futureCancelWriteHandle(int writable, {required bool isAsync}) {
    return _cancelCopy(
      handle: writable,
      eventCode: ComponentWaitableEventCode.futureWrite,
      isAsync: isAsync,
      requestCancel: () {
        table.borrow<ComponentWritableFuture<T>, void>(
          writableFutureType!,
          writable,
          (future) => future.requestCopyCancellation(),
        );
      },
      cancel: () {
        table.borrow<ComponentWritableFuture<T>, void>(
          writableFutureType!,
          writable,
          (future) {
            future.cancelRequestedCopy();
          },
        );
      },
    );
  }

  Future<int> futureCancelWriteHandleWhenReady(
    int writable, {
    required bool isAsync,
  }) {
    return _cancelCopyWhenReady(
      handle: writable,
      eventCode: ComponentWaitableEventCode.futureWrite,
      isAsync: isAsync,
      requestCancel: () {
        table.borrow<ComponentWritableFuture<T>, void>(
          writableFutureType!,
          writable,
          (future) => future.requestCopyCancellation(),
        );
      },
      cancel: () {
        table.borrow<ComponentWritableFuture<T>, void>(
          writableFutureType!,
          writable,
          (future) {
            future.cancelRequestedCopy();
          },
        );
      },
    );
  }

  void futureDropReadable(Object? readable) {
    _requireKind(_ComponentAsyncValueKind.future);
    _expectReadableFuture(readable).drop();
  }

  void futureDropReadableHandle(int readable) {
    _requireEndpointWaitableDroppable(readable);
    table.borrow<ComponentReadableFuture<T>, void>(
      readableFutureType!,
      readable,
      (future) => future.requireDroppable(),
    );
    table.drop<ComponentReadableFuture<T>>(readableFutureType!, readable);
  }

  void futureDropWritable(Object? writable) {
    _requireKind(_ComponentAsyncValueKind.future);
    _expectWritableFuture(writable).drop();
  }

  void futureDropWritableHandle(int writable) {
    _requireEndpointWaitableDroppable(writable);
    table.borrow<ComponentWritableFuture<T>, void>(
      writableFutureType!,
      writable,
      (future) => future.requireDroppable(),
    );
    table.drop<ComponentWritableFuture<T>>(writableFutureType!, writable);
  }

  ComponentWaitable? waitableForHandle(int handle) {
    if (readableStreamType != null &&
        table.containsType<ComponentReadableStream<T>>(
          readableStreamType!,
          handle,
        )) {
      return _endpointWaitable(
        handle,
        table.get<ComponentReadableStream<T>>(readableStreamType!, handle),
        '$name.readable',
      );
    }
    if (writableStreamType != null &&
        table.containsType<ComponentWritableStream<T>>(
          writableStreamType!,
          handle,
        )) {
      return _endpointWaitable(
        handle,
        table.get<ComponentWritableStream<T>>(writableStreamType!, handle),
        '$name.writable',
      );
    }
    if (readableFutureType != null &&
        table.containsType<ComponentReadableFuture<T>>(
          readableFutureType!,
          handle,
        )) {
      return _endpointWaitable(
        handle,
        table.get<ComponentReadableFuture<T>>(readableFutureType!, handle),
        '$name.readable',
      );
    }
    if (writableFutureType != null &&
        table.containsType<ComponentWritableFuture<T>>(
          writableFutureType!,
          handle,
        )) {
      return _endpointWaitable(
        handle,
        table.get<ComponentWritableFuture<T>>(writableFutureType!, handle),
        '$name.writable',
      );
    }
    return null;
  }

  ComponentWaitable _endpointWaitable(
    int handle,
    Object endpoint,
    String name,
  ) {
    return endpointWaitables.forEndpoint(handle, endpoint, '$name#$handle');
  }

  ComponentWaitable _existingEndpointWaitable(int handle) {
    final waitable = waitableForHandle(handle);
    if (waitable != null) {
      return waitable;
    }
    throw StateError('Unknown component async endpoint handle: $handle.');
  }

  void _requireEndpointWaitableDroppable(int handle) {
    endpointWaitables[handle]?.requireDroppable();
  }

  void _requireEndpointTransferable(int handle) {
    final waitable = endpointWaitables[handle];
    if (waitable?.inWaitableSet ?? false) {
      throw StateError(
        'Component async endpoint $handle is joined to a waitable set.',
      );
    }
    waitable?.requireDroppable();
  }

  int _cancelCopy({
    required int handle,
    required ComponentWaitableEventCode eventCode,
    required bool isAsync,
    required void Function() requestCancel,
    required void Function() cancel,
  }) {
    final waitable = _existingEndpointWaitable(handle);
    final event = waitable.cancelCopy(
      asynchronous: isAsync,
      requestCancel: requestCancel,
      cancel: cancel,
    );
    if (event == null) {
      return componentAsyncBlocked;
    }
    return _expectCopyEventPayload(
      waitable: waitable,
      event: event,
      eventCode: eventCode,
      handle: handle,
    );
  }

  Future<int> _cancelCopyWhenReady({
    required int handle,
    required ComponentWaitableEventCode eventCode,
    required bool isAsync,
    required void Function() requestCancel,
    required void Function() cancel,
  }) async {
    if (isAsync) {
      return _cancelCopy(
        handle: handle,
        eventCode: eventCode,
        isAsync: isAsync,
        requestCancel: requestCancel,
        cancel: cancel,
      );
    }
    final waitable = _existingEndpointWaitable(handle);
    final event = await waitable.cancelCopyWhenReady(
      requestCancel: requestCancel,
      cancel: cancel,
    );
    return _expectCopyEventPayload(
      waitable: waitable,
      event: event,
      eventCode: eventCode,
      handle: handle,
    );
  }

  int _expectCopyEventPayload({
    required ComponentWaitable waitable,
    required ComponentWaitableEvent event,
    required ComponentWaitableEventCode eventCode,
    required int handle,
  }) {
    if (event.code != eventCode || event.payload1 != handle) {
      throw StateError(
        'Component waitable ${waitable.name} produced ${event.code.name} '
        'for handle ${event.payload1}, expected ${eventCode.name} for '
        'handle $handle.',
      );
    }
    return event.payload2;
  }

  Future<ComponentAsyncCopyResult> _synchronousCopy(
    int handle,
    int Function() start,
  ) async {
    final packed = runZoned(start, zoneValues: {_canonicalCopyModeKey: false});
    int delivered = packed;
    if (packed == componentAsyncBlocked) {
      final waitable = _existingEndpointWaitable(handle);
      try {
        final event = await waitable.withSyncWaiter(
          waitable.waitForPendingEvent,
        );
        delivered = event.payload2;
      } catch (error, stack) {
        // Abort the registered buffer without running another guest instruction.
        // Deferred delivery then releases the endpoint's table borrow and state.
        if (!waitable.hasPendingEvent) {
          final endpoint = table.canonicalValueOf(handle);
          switch (endpoint) {
            case ComponentReadableStream<T>():
              endpoint.cancelRequestedCopy();
            case ComponentWritableStream<T>():
              endpoint.cancelRequestedCopy();
            case ComponentReadableFuture<T>():
              endpoint.cancelRequestedCopy();
            case ComponentWritableFuture<T>():
              endpoint.cancelRequestedCopy();
          }
        }
        try {
          await waitable.withSyncWaiter(waitable.waitForPendingEvent);
        } catch (_) {
          // Preserve the store's first trap after consuming the deferred event.
        }
        Error.throwWithStackTrace(error, stack);
      }
    }
    return ComponentAsyncCopyResult._(
      status: ComponentAsyncCopyStatus.values.firstWhere(
        (status) => status.code == (delivered & 0xf),
      ),
      copiedElements: delivered >>> 4,
    );
  }

  void _publishCopyEvent(
    ComponentWaitable waitable,
    ComponentWaitableEventCode code,
    int handle,
    Future<ComponentAsyncCopyResult> result, {
    required void Function(ComponentAsyncCopyResult result) onDelivered,
    int Function()? progress,
    bool Function()? isDropped,
  }) {
    void Function()? releaseBuffer;
    final execution = ComponentGuestCall.current;
    if (execution != null && Zone.current[_canonicalCopyModeKey] != false) {
      final lease = table.retainCanonicalScope();
      final zone = Zone.current;
      final unregister = execution.store.retainPendingCopy(
        () => zone.run(() async {
          if (!waitable.hasActiveCopy) return;
          if (!waitable.hasPendingEvent) {
            final endpoint = table.canonicalValueOf(handle);
            switch (endpoint) {
              case ComponentReadableStream<T>():
                endpoint.cancelRequestedCopy();
              case ComponentWritableStream<T>():
                endpoint.cancelRequestedCopy();
              case ComponentReadableFuture<T>():
                endpoint.cancelRequestedCopy();
              case ComponentWritableFuture<T>():
                endpoint.cancelRequestedCopy();
            }
          }
          try {
            await result;
          } catch (_) {
            // The event publisher below preserves the original copy failure.
          }
          if (waitable.hasPendingEvent) waitable.takePendingEvent();
        }),
      );
      var released = false;
      releaseBuffer = () {
        if (released) return;
        released = true;
        unregister();
        lease?.release();
      };
    }
    void publish(ComponentAsyncCopyResult copyResult) {
      waitable.setPendingEvent(() {
        final count = progress?.call() ?? copyResult.copiedElements;
        final delivered = isDropped?.call() == true
            ? ComponentAsyncCopyResult.dropped(count)
            : progress != null && waitable.isCopyCancellationRequested
            ? ComponentAsyncCopyResult.cancelled(count)
            : ComponentAsyncCopyResult._(
                status: copyResult.status,
                copiedElements: count,
              );
        onDelivered(delivered);
        waitable.finishCopy(
          dropped: delivered.status == ComponentAsyncCopyStatus.dropped,
        );
        return ComponentWaitableEvent(
          code: code,
          payload1: handle,
          payload2: delivered.packedResult,
        );
      });
      // The pending buffer is no longer used after transfer completion. The
      // endpoint event stays deferred until the guest actually receives it.
      releaseBuffer?.call();
    }

    void publishFailure(Object error, StackTrace stackTrace) {
      waitable.setPendingEvent(() {
        onDelivered(ComponentAsyncCopyResult.completed(0));
        waitable.finishCopy(dropped: false);
        Error.throwWithStackTrace(error, stackTrace);
      });
      releaseBuffer?.call();
    }

    final completion = result.then<void>(
      publish,
      onError: (Object error, StackTrace stackTrace) {
        if (error is ComponentAsyncEndpointStateError) {
          publish(_endpointFailureCopyResult(error));
          return;
        }
        publishFailure(error, stackTrace);
        execution?.store.fail(error, stackTrace);
      },
    );
    unawaited(
      execution == null
          ? completion
          : completion.catchError(
              (Object error, StackTrace stack) =>
                  execution.store.fail(error, stack),
            ),
    );
  }

  ComponentReadableStream<T> _expectReadableStream(Object? value) {
    if (value is ComponentReadableStream<T>) {
      return value;
    }
    throw StateError(
      'Component async type $name expected readable stream endpoint.',
    );
  }

  ComponentWritableStream<T> _expectWritableStream(Object? value) {
    if (value is ComponentWritableStream<T>) {
      return value;
    }
    throw StateError(
      'Component async type $name expected writable stream endpoint.',
    );
  }

  ComponentReadableFuture<T> _expectReadableFuture(Object? value) {
    if (value is ComponentReadableFuture<T>) {
      return value;
    }
    throw StateError(
      'Component async type $name expected readable future endpoint.',
    );
  }

  ComponentWritableFuture<T> _expectWritableFuture(Object? value) {
    if (value is ComponentWritableFuture<T>) {
      return value;
    }
    throw StateError(
      'Component async type $name expected writable future endpoint.',
    );
  }

  List<T> _expectIterableValues(Object? values) {
    if (values is List<T>) {
      valueValidator.validateAll(name, values);
      return values;
    }
    if (values is! Iterable) {
      throw StateError(
        'Component async type $name expected iterable stream values.',
      );
    }

    final typedValues = <T>[];
    for (final value in values) {
      if (value is! T) {
        throw StateError('Component async type $name expected $T value.');
      }
      valueValidator.validate(name, value);
      typedValues.add(value);
    }
    return typedValues;
  }

  T _unitValue() {
    if (valueValidator.kind != _ComponentAsyncValueShape.unit || null is! T) {
      throw StateError(
        'Component async type $name requires canonical memory for its payload.',
      );
    }
    return null as T;
  }

  List<T> _unitValues(int elementCount) {
    _checkCopyElementCount(elementCount);
    final value = _unitValue();
    return List<T>.filled(elementCount, value, growable: false);
  }

  void _requireKind(_ComponentAsyncValueKind expected) {
    if (kind != expected) {
      throw StateError(
        'Component async type $name is ${kind.name}, expected ${expected.name}.',
      );
    }
  }
}

_ComponentAsyncValueKind? _asyncValueKindForCanonicalKind(
  ComponentCanonicalKind kind,
) {
  return switch (kind) {
    ComponentCanonicalKind.streamNew ||
    ComponentCanonicalKind.streamRead ||
    ComponentCanonicalKind.streamWrite ||
    ComponentCanonicalKind.streamCancelRead ||
    ComponentCanonicalKind.streamCancelWrite ||
    ComponentCanonicalKind.streamDropReadable ||
    ComponentCanonicalKind.streamForward ||
    ComponentCanonicalKind.streamDropWritable =>
      _ComponentAsyncValueKind.stream,
    ComponentCanonicalKind.futureNew ||
    ComponentCanonicalKind.futureRead ||
    ComponentCanonicalKind.futureWrite ||
    ComponentCanonicalKind.futureCancelRead ||
    ComponentCanonicalKind.futureCancelWrite ||
    ComponentCanonicalKind.futureDropReadable ||
    ComponentCanonicalKind.futureForward ||
    ComponentCanonicalKind.futureDropWritable =>
      _ComponentAsyncValueKind.future,
    _ => null,
  };
}

bool _canonicalDefinitionUsesBackpressure(ComponentCanonicalKind kind) {
  return kind == ComponentCanonicalKind.backpressureInc ||
      kind == ComponentCanonicalKind.backpressureDec;
}

_ComponentAsyncValueValidator _expectDecodedAsyncType(
  Component component,
  int componentTypeIndex,
  ComponentDefinedValueTypeKind expected,
) {
  if (componentTypeIndex < 0 ||
      componentTypeIndex >= component.componentTypeIndexDefinitions.length) {
    throw StateError(
      'Unknown component async type index: $componentTypeIndex.',
    );
  }
  final definition =
      component.componentTypeIndexDefinitions[componentTypeIndex];
  final definedValue = definition.definedValue;
  if (definition.kind != ComponentTypeKind.definedValue ||
      definedValue == null ||
      definedValue.kind != expected) {
    throw StateError(
      'component type index $componentTypeIndex is not a ${expected.name} type.',
    );
  }
  return _asyncValueValidatorForElementType(
    definedValue.elementType,
    component.componentTypeIndexDefinitions,
    typeScope: component.componentTypeIndexScope
        .definitionContextAt(componentTypeIndex)
        ?.typeScope,
  );
}

_ComponentAsyncValueValidator _asyncValueValidatorForElementType(
  ComponentValueType? elementType,
  List<ComponentTypeDefinition> definitions, {
  ComponentTypeScope? typeScope,
}) {
  if (elementType == null) {
    return _ComponentAsyncValueValidator.unit;
  }
  final primitive = _primitiveElementType(
    elementType,
    definitions,
    typeScope: typeScope,
  );
  if (primitive != null) {
    return _ComponentAsyncValueValidator._(
      kind: _ComponentAsyncValueShape.primitive,
      primitive: primitive,
      memoryCodec: ComponentCanonicalValueMemoryCodec.fromValueType(
        elementType,
        definitions,
        typeScope: typeScope,
      ),
    );
  }
  final memoryCodec = ComponentCanonicalValueMemoryCodec.fromAsyncElementType(
    elementType,
    definitions,
    typeScope: typeScope,
  );
  if (memoryCodec == null) {
    throw UnsupportedError(
      'Component async host currently supports only stream/future element '
      'types with a supported canonical memory layout.',
    );
  }
  return _ComponentAsyncValueValidator._(
    kind: _ComponentAsyncValueShape.canonicalValue,
    memoryCodec: memoryCodec,
  );
}

_ComponentAsyncValueValidator? _supportedAsyncValueValidatorForElementType(
  ComponentValueType? elementType,
  List<ComponentTypeDefinition> definitions, {
  ComponentTypeScope? typeScope,
}) {
  try {
    return _asyncValueValidatorForElementType(
      elementType,
      definitions,
      typeScope: typeScope,
    );
  } on UnsupportedError {
    return null;
  }
}

ComponentPrimitiveValueType? _primitiveElementType(
  ComponentValueType elementType,
  List<ComponentTypeDefinition> definitions, {
  ComponentTypeScope? typeScope,
}) {
  if (elementType.kind == ComponentValueTypeKind.primitive) {
    return elementType.primitive;
  }

  final typeIndex = elementType.typeIndex;
  final context = typeScope?.definitionContextAt(typeIndex);
  if (typeIndex == null ||
      typeIndex < 0 ||
      (context == null && typeIndex >= definitions.length)) {
    return null;
  }
  final definition = context?.definition ?? definitions[typeIndex];
  final definedValue = definition.definedValue;
  if (definition.kind != ComponentTypeKind.definedValue ||
      definedValue == null ||
      definedValue.kind != ComponentDefinedValueTypeKind.primitive) {
    return null;
  }
  return definedValue.primitive;
}

bool _primitiveValueMatches(
  ComponentPrimitiveValueType primitive,
  Object value,
) {
  return switch (primitive) {
    ComponentPrimitiveValueType.boolean => value is bool,
    ComponentPrimitiveValueType.s8 =>
      value is int && value >= -0x80 && value <= 0x7f,
    ComponentPrimitiveValueType.u8 =>
      value is int && value >= 0 && value <= 0xff,
    ComponentPrimitiveValueType.s16 =>
      value is int && value >= -0x8000 && value <= 0x7fff,
    ComponentPrimitiveValueType.u16 =>
      value is int && value >= 0 && value <= 0xffff,
    ComponentPrimitiveValueType.s32 =>
      value is int && value >= -0x80000000 && value <= 0x7fffffff,
    ComponentPrimitiveValueType.u32 =>
      value is int && value >= 0 && value <= 0xffffffff,
    ComponentPrimitiveValueType.s64 => componentIsI64Int(value),
    ComponentPrimitiveValueType.u64 => componentIsU64Int(value),
    ComponentPrimitiveValueType.f32 ||
    ComponentPrimitiveValueType.f64 => value is num,
    ComponentPrimitiveValueType.char =>
      singleComponentUnicodeScalar(value) != null,
    ComponentPrimitiveValueType.string => value is String,
    ComponentPrimitiveValueType.errorContext =>
      value is int && value >= 0 && value <= 0xffffffff,
  };
}

List<T> _readRawValuesFromMemory<T>(
  _ComponentAsyncValueValidator validator,
  String name,
  wasm.Memory memory,
  int pointer,
  int elementCount,
  ComponentCanonicalStringEncoding stringEncoding,
) {
  if (validator.primitive == ComponentPrimitiveValueType.string) {
    _checkCopyElementCount(elementCount);
    checkComponentCanonicalStringRecordRange(memory, pointer, elementCount);
    return List<T>.generate(
      elementCount,
      (index) => _readStringValueFromMemory<T>(
        name,
        memory,
        pointer + index * 8,
        stringEncoding,
      ),
      growable: false,
    );
  }
  return _readCanonicalValuesFromMemory<T>(
    validator,
    name,
    memory,
    pointer,
    elementCount,
    stringEncoding,
  );
}

T _readStringValueFromMemory<T>(
  String name,
  wasm.Memory memory,
  int pointer,
  ComponentCanonicalStringEncoding stringEncoding,
) {
  final value = readComponentCanonicalStringRecord(
    memory,
    pointer,
    stringEncoding,
  );
  if (value is T) {
    return value as T;
  }
  throw StateError('Component async type $name expected $T value.');
}

void _writeRawValuesToMemory(
  _ComponentAsyncValueValidator validator,
  String name,
  wasm.Memory memory,
  int pointer,
  List<Object?> values,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentCanonicalRealloc? realloc,
) {
  if (validator.primitive == ComponentPrimitiveValueType.string) {
    _checkCopyElementCount(values.length);
    validator.validateAll(name, values);
    checkComponentCanonicalStringRecordRange(memory, pointer, values.length);
    if (values.isEmpty) {
      return;
    }
    final canonicalRealloc = _requireRealloc(name, realloc);
    for (var index = 0; index < values.length; index++) {
      final memoryString = writeComponentCanonicalString(
        memory,
        canonicalRealloc,
        values[index] as String,
        stringEncoding,
      );
      writeComponentMemoryStringRecord(
        memory,
        pointer + index * 8,
        memoryString,
      );
    }
    return;
  }
  _writeCanonicalValuesToMemory(
    validator,
    name,
    memory,
    pointer,
    values,
    stringEncoding,
    realloc,
  );
}

ComponentCanonicalRealloc _requireRealloc(
  String name,
  ComponentCanonicalRealloc? realloc,
) {
  if (realloc != null) {
    return realloc;
  }
  throw UnsupportedError(
    'Component async type $name requires a canonical realloc callback '
    'to write dynamic values to memory.',
  );
}

void _requireReallocForReadToMemory(
  _ComponentAsyncValueValidator validator,
  String name,
  ComponentCanonicalRealloc? realloc,
  int maxElements,
) {
  if (maxElements <= 0) {
    return;
  }
  if (validator.primitive == ComponentPrimitiveValueType.string ||
      (validator.memoryCodec?.requiresRealloc ?? false)) {
    _requireRealloc(name, realloc);
  }
}

void _checkReadToMemoryRange(
  _ComponentAsyncValueValidator validator,
  String name,
  wasm.Memory memory,
  int pointer,
  int elementCount,
) {
  _checkCopyElementCount(elementCount);
  if (elementCount == 0 || validator.kind == _ComponentAsyncValueShape.unit) {
    return;
  }
  final codec = validator.memoryCodec;
  if (codec == null) {
    throw UnsupportedError(
      'Component async type $name does not have a canonical memory element type.',
    );
  }
  RangeError.checkNotNegative(pointer, 'pointer');
  if (codec.alignment > 1 && pointer % codec.alignment != 0) {
    throw StateError('pointer must be ${codec.alignment}-byte aligned.');
  }
  final byteLength = elementCount * codec.byteLength;
  final memoryLength = memory.buffer.lengthInBytes;
  if (pointer > memoryLength || byteLength > memoryLength - pointer) {
    throw RangeError.range(
      pointer + byteLength,
      0,
      memoryLength,
      'pointer + byteLength',
    );
  }
}

List<T> _readCanonicalValuesFromMemory<T>(
  _ComponentAsyncValueValidator validator,
  String name,
  wasm.Memory memory,
  int pointer,
  int elementCount,
  ComponentCanonicalStringEncoding stringEncoding,
) {
  _checkCopyElementCount(elementCount);
  if (validator.kind == _ComponentAsyncValueShape.unit) {
    if (null is! T) {
      throw StateError('Component async type $name expected $T value.');
    }
    return List<T>.filled(elementCount, null as T);
  }
  final codec = validator.memoryCodec;
  if (codec == null) {
    throw UnsupportedError(
      'Component async type $name does not have a canonical memory element type.',
    );
  }
  return codec.loadManyAs<T>(
    memory,
    pointer,
    elementCount,
    name,
    stringEncoding: stringEncoding,
  );
}

void _writeCanonicalValuesToMemory(
  _ComponentAsyncValueValidator validator,
  String name,
  wasm.Memory memory,
  int pointer,
  List<Object?> values,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentCanonicalRealloc? realloc,
) {
  _checkCopyElementCount(values.length);
  validator.validateAll(name, values);
  if (validator.kind == _ComponentAsyncValueShape.unit) {
    return;
  }
  final codec = validator.memoryCodec;
  if (codec == null) {
    throw UnsupportedError(
      'Component async type $name does not have a canonical memory element type.',
    );
  }
  codec.storeMany(
    memory,
    pointer,
    values,
    realloc: realloc,
    stringEncoding: stringEncoding,
  );
}

ComponentAsyncValueMemoryLayout? _memoryLayoutFor(
  _ComponentAsyncValueValidator validator,
) {
  final codec = validator.memoryCodec;
  if (codec == null) {
    return null;
  }
  return ComponentAsyncValueMemoryLayout._(
    byteLength: codec.byteLength,
    alignment: codec.alignment,
  );
}

const int _maxPackedCopyElements = 0x0fffffff;

void _checkCopyElementCount(int elementCount) {
  RangeError.checkNotNegative(elementCount, 'elementCount');
  if (elementCount > _maxPackedCopyElements) {
    throw RangeError.range(
      elementCount,
      0,
      _maxPackedCopyElements,
      'elementCount',
    );
  }
}

void _checkU32Handle(int handle, String name) {
  RangeError.checkNotNegative(handle, name);
  if (handle > _u32Mask) {
    throw RangeError.range(handle, 0, _u32Mask, name);
  }
}

void _checkI64Bits(int value, String name) {
  if (value >= 0) {
    if (value.bitLength > 64) {
      throw RangeError.value(value, name, 'does not fit in an unsigned i64');
    }
    return;
  }
  if (value < _i64Min) {
    throw RangeError.value(value, name, 'does not fit in a signed i64');
  }
}

int _floorDivideByU32Base(int value) {
  if (value >= 0) {
    return value ~/ _u32Base;
  }
  return -(((-value) + _u32Base - 1) ~/ _u32Base);
}

void _expectArity(int canonicalIndex, List<Object?> args, int expected) {
  if (args.length != expected) {
    throw StateError(
      'Component canonical async index $canonicalIndex expected '
      '$expected arguments, got ${args.length}.',
    );
  }
}

int _expectNonNegativeInt(int canonicalIndex, Object? value, String name) {
  if (value is int && value >= 0) {
    return value;
  }
  throw StateError(
    'Component canonical async index $canonicalIndex expected non-negative $name.',
  );
}

int _expectHandle(int canonicalIndex, Object? value, String name) {
  if (value is int) {
    return value;
  }
  throw StateError(
    'Component canonical async index $canonicalIndex expected $name handle.',
  );
}

/// Decoded async payload metadata used by the native canonical boundary.
extension ComponentCanonicalAsyncValueAccess on ComponentAsyncValueBinding {
  /// Decoded element type before runtime nominal binding.
  ComponentValueType? get canonicalElementType => _elementType;

  /// Type definitions in the element type's original local index space.
  List<ComponentTypeDefinition> get canonicalReferenceDefinitions =>
      _referenceDefinitions;

  /// Original scope, including local and outer aliases used by child references.
  ComponentTypeScope? get canonicalTypeScope => _typeScope;
}
