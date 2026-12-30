import 'model.dart';
import 'async_host.dart';
import 'resource_host.dart';
import 'string_memory.dart';
import 'value_memory.dart';

/// Prepared canonical `lift`/`lower` adapter generation metadata.
///
/// This is not an executable adapter. It is the typed input future adapter
/// generation consumes after component validation: decoded function signatures,
/// canonical options, value memory layouts, and resource-handle uses are
/// resolved once during component-host preparation.
final class ComponentCanonicalAdapterPlan {
  /// Creates a canonical adapter plan.
  const ComponentCanonicalAdapterPlan({
    required this.canonicalIndex,
    required this.definition,
    required this.functionType,
    required this.params,
    required this.result,
    required this.resourceUses,
    required this.stringEncoding,
    required this.memoryIndex,
    required this.reallocIndex,
    required this.postReturnIndex,
    required this.callbackIndex,
    required this.isAsync,
  });

  /// Canonical definition index for this adapter.
  final int canonicalIndex;

  /// Decoded canonical definition for this adapter.
  final ComponentCanonicalDefinition definition;

  /// Component function type this adapter bridges.
  final ComponentFunctionType functionType;

  /// Planned adapter parameters.
  final List<ComponentCanonicalAdapterValuePlan> params;

  /// Planned adapter result, when present.
  final ComponentCanonicalAdapterValuePlan? result;

  /// Resource handle uses inside this adapter signature.
  final List<ComponentResourceUse> resourceUses;

  /// Canonical string encoding selected by adapter options.
  final ComponentCanonicalStringEncoding stringEncoding;

  /// Core memory index selected by the adapter, when present.
  final int? memoryIndex;

  /// Core realloc function index selected by the adapter, when present.
  final int? reallocIndex;

  /// Core post-return function index selected by the adapter, when present.
  final int? postReturnIndex;

  /// Core callback function index selected by the adapter, when present.
  final int? callbackIndex;

  /// Whether the adapter has the canonical `async` option.
  final bool isAsync;

  /// Canonical adapter kind.
  ComponentCanonicalKind get kind => definition.kind;

  /// Whether any parameter or result has a dynamic string/list payload.
  bool get hasDynamicPayload =>
      params.any((param) => param.hasDynamicPayload) ||
      (result?.hasDynamicPayload ?? false);

  /// Whether any parameter, result, or nested value uses a resource handle.
  bool get hasResourceHandles => resourceUses.isNotEmpty;
}

/// Planned value inside a canonical adapter signature.
final class ComponentCanonicalAdapterValuePlan {
  /// Creates an adapter value plan.
  const ComponentCanonicalAdapterValuePlan({
    required this.path,
    required this.label,
    required this.type,
    required this.memoryCodec,
    required this.flatLayout,
    required this.resourceUses,
  });

  /// Stable debug path to this value within the canonical adapter signature.
  final String path;

  /// Component parameter label, or `null` for results and unlabeled values.
  final String? label;

  /// Decoded component value type.
  final ComponentValueType type;

  /// Canonical ABI memory codec for this value shape, when currently supported.
  final ComponentCanonicalValueMemoryCodec? memoryCodec;

  /// Canonical ABI flat scalar layout for this value shape, when supported.
  final ComponentCanonicalAdapterFlatValuePlan? flatLayout;

  /// Resource handle uses inside this value.
  final List<ComponentResourceUse> resourceUses;

  /// Whether this value shape has a supported Canonical ABI memory codec.
  bool get hasMemoryCodec => memoryCodec != null;

  /// Whether this value has a dynamic string/list payload.
  bool get hasDynamicPayload => memoryCodec?.requiresRealloc ?? false;

  /// Guest-memory byte length for one value, when supported.
  int? get byteLength => memoryCodec?.byteLength;

  /// Guest-memory alignment for one value, when supported.
  int? get alignment => memoryCodec?.alignment;

  /// Number of flat Canonical ABI scalar values, when supported.
  int? get flatLength => flatLayout?.flatLength;
}

/// Prepared flat Canonical ABI scalar layout for an adapter value.
final class ComponentCanonicalAdapterFlatValuePlan {
  /// Primitive scalar flat layout.
  const ComponentCanonicalAdapterFlatValuePlan.primitive(this.primitive)
    : kind = ComponentCanonicalAdapterFlatValueKind.primitive,
      memoryCodec = null,
      labels = const <String>[],
      element = null,
      ok = null,
      error = null,
      cases = const <ComponentCanonicalAdapterFlatCasePlan>[],
      handleKind = null,
      resourceTypeIndex = null,
      asyncTypeIndex = null,
      fields = const <ComponentCanonicalAdapterFlatFieldPlan>[];

  /// Flags bitset flat layout.
  const ComponentCanonicalAdapterFlatValuePlan.flags({required this.labels})
    : kind = ComponentCanonicalAdapterFlatValueKind.flags,
      primitive = null,
      memoryCodec = null,
      element = null,
      ok = null,
      error = null,
      cases = const <ComponentCanonicalAdapterFlatCasePlan>[],
      handleKind = null,
      resourceTypeIndex = null,
      asyncTypeIndex = null,
      fields = const <ComponentCanonicalAdapterFlatFieldPlan>[];

  /// Enum discriminant flat layout.
  const ComponentCanonicalAdapterFlatValuePlan.enumeration({
    required this.labels,
  }) : kind = ComponentCanonicalAdapterFlatValueKind.enumeration,
       primitive = null,
       memoryCodec = null,
       element = null,
       ok = null,
       error = null,
       cases = const <ComponentCanonicalAdapterFlatCasePlan>[],
       handleKind = null,
       resourceTypeIndex = null,
       asyncTypeIndex = null,
       fields = const <ComponentCanonicalAdapterFlatFieldPlan>[];

  /// Dynamic list `(ptr, len)` flat layout.
  const ComponentCanonicalAdapterFlatValuePlan.list({
    required this.element,
    required this.memoryCodec,
  }) : kind = ComponentCanonicalAdapterFlatValueKind.list,
       primitive = null,
       labels = const <String>[],
       ok = null,
       error = null,
       cases = const <ComponentCanonicalAdapterFlatCasePlan>[],
       handleKind = null,
       resourceTypeIndex = null,
       asyncTypeIndex = null,
       fields = const <ComponentCanonicalAdapterFlatFieldPlan>[];

  /// Map despecialized to a list of key/value tuples in a `(ptr, len)` pair.
  const ComponentCanonicalAdapterFlatValuePlan.map({
    required this.element,
    required this.memoryCodec,
  }) : kind = ComponentCanonicalAdapterFlatValueKind.map,
       primitive = null,
       labels = const <String>[],
       ok = null,
       error = null,
       cases = const <ComponentCanonicalAdapterFlatCasePlan>[],
       handleKind = null,
       resourceTypeIndex = null,
       asyncTypeIndex = null,
       fields = const <ComponentCanonicalAdapterFlatFieldPlan>[];

  /// Option tag plus payload flat layout.
  const ComponentCanonicalAdapterFlatValuePlan.option({required this.element})
    : kind = ComponentCanonicalAdapterFlatValueKind.option,
      primitive = null,
      memoryCodec = null,
      labels = const <String>[],
      ok = null,
      error = null,
      cases = const <ComponentCanonicalAdapterFlatCasePlan>[],
      handleKind = null,
      resourceTypeIndex = null,
      asyncTypeIndex = null,
      fields = const <ComponentCanonicalAdapterFlatFieldPlan>[];

  /// Result tag plus the maximum ok/error payload flat layout.
  const ComponentCanonicalAdapterFlatValuePlan.result({
    required this.ok,
    required this.error,
  }) : kind = ComponentCanonicalAdapterFlatValueKind.result,
       primitive = null,
       memoryCodec = null,
       labels = const <String>[],
       element = null,
       cases = const <ComponentCanonicalAdapterFlatCasePlan>[],
       handleKind = null,
       resourceTypeIndex = null,
       asyncTypeIndex = null,
       fields = const <ComponentCanonicalAdapterFlatFieldPlan>[];

  /// Variant tag plus the maximum case payload flat layout.
  const ComponentCanonicalAdapterFlatValuePlan.variant({required this.cases})
    : kind = ComponentCanonicalAdapterFlatValueKind.variant,
      primitive = null,
      memoryCodec = null,
      labels = const <String>[],
      element = null,
      ok = null,
      error = null,
      handleKind = null,
      resourceTypeIndex = null,
      asyncTypeIndex = null,
      fields = const <ComponentCanonicalAdapterFlatFieldPlan>[];

  /// Resource handle represented by a canonical `u32` scalar.
  const ComponentCanonicalAdapterFlatValuePlan.resource({
    required this.handleKind,
    required this.resourceTypeIndex,
  }) : kind = ComponentCanonicalAdapterFlatValueKind.resource,
       primitive = null,
       memoryCodec = null,
       labels = const <String>[],
       element = null,
       ok = null,
       error = null,
       cases = const <ComponentCanonicalAdapterFlatCasePlan>[],
       asyncTypeIndex = null,
       fields = const <ComponentCanonicalAdapterFlatFieldPlan>[];

  /// Error-context handle represented by a canonical `u32` scalar.
  const ComponentCanonicalAdapterFlatValuePlan.errorContext()
    : kind = ComponentCanonicalAdapterFlatValueKind.errorContext,
      primitive = null,
      memoryCodec = null,
      labels = const <String>[],
      element = null,
      ok = null,
      error = null,
      cases = const <ComponentCanonicalAdapterFlatCasePlan>[],
      handleKind = null,
      resourceTypeIndex = null,
      asyncTypeIndex = null,
      fields = const <ComponentCanonicalAdapterFlatFieldPlan>[];

  /// Stream or future readable endpoint represented by a canonical `u32`.
  const ComponentCanonicalAdapterFlatValuePlan.asyncValue({
    required this.kind,
    required this.asyncTypeIndex,
  }) : primitive = null,
       memoryCodec = null,
       labels = const <String>[],
       element = null,
       ok = null,
       error = null,
       cases = const <ComponentCanonicalAdapterFlatCasePlan>[],
       handleKind = null,
       resourceTypeIndex = null,
       fields = const <ComponentCanonicalAdapterFlatFieldPlan>[];

  /// Composite scalar flat layout.
  const ComponentCanonicalAdapterFlatValuePlan.composite({
    required this.kind,
    required this.fields,
  }) : primitive = null,
       memoryCodec = null,
       labels = const <String>[],
       element = null,
       ok = null,
       error = null,
       cases = const <ComponentCanonicalAdapterFlatCasePlan>[],
       handleKind = null,
       resourceTypeIndex = null,
       asyncTypeIndex = null;

  /// Flat layout kind.
  final ComponentCanonicalAdapterFlatValueKind kind;

  /// Primitive represented by this layout.
  final ComponentPrimitiveValueType? primitive;

  /// Canonical memory codec needed by dynamic flat layouts.
  final ComponentCanonicalValueMemoryCodec? memoryCodec;

  /// Labels used by flags or enum layouts.
  final List<String> labels;

  /// Element layout used by dynamic list and despecialized map layouts.
  final ComponentCanonicalAdapterFlatValuePlan? element;

  /// Success payload layout used by result layouts.
  final ComponentCanonicalAdapterFlatValuePlan? ok;

  /// Error payload layout used by result layouts.
  final ComponentCanonicalAdapterFlatValuePlan? error;

  /// Case layouts used by variant layouts.
  final List<ComponentCanonicalAdapterFlatCasePlan> cases;

  /// Resource ownership flavor used by resource handle layouts.
  final ComponentResourceHandleKind? handleKind;

  /// Component resource type index used by resource handle layouts.
  final int? resourceTypeIndex;

  /// Component type index used by stream or future endpoint layouts.
  final int? asyncTypeIndex;

  /// Nested flat fields for composite layouts.
  final List<ComponentCanonicalAdapterFlatFieldPlan> fields;

  /// Number of flat Canonical ABI scalar values represented by this layout.
  int get flatLength {
    final primitive = this.primitive;
    if (primitive != null) {
      return primitive == ComponentPrimitiveValueType.string ? 2 : 1;
    }
    if (kind == ComponentCanonicalAdapterFlatValueKind.flags ||
        kind == ComponentCanonicalAdapterFlatValueKind.enumeration) {
      return 1;
    }
    if (kind == ComponentCanonicalAdapterFlatValueKind.list ||
        kind == ComponentCanonicalAdapterFlatValueKind.map) {
      return 2;
    }
    if (kind == ComponentCanonicalAdapterFlatValueKind.resource ||
        kind == ComponentCanonicalAdapterFlatValueKind.errorContext ||
        kind == ComponentCanonicalAdapterFlatValueKind.stream ||
        kind == ComponentCanonicalAdapterFlatValueKind.future) {
      return 1;
    }
    if (kind == ComponentCanonicalAdapterFlatValueKind.option) {
      return 1 + element!.flatLength;
    }
    if (kind == ComponentCanonicalAdapterFlatValueKind.result) {
      final okLength = ok?.flatLength ?? 0;
      final errorLength = error?.flatLength ?? 0;
      return 1 + (okLength > errorLength ? okLength : errorLength);
    }
    if (kind == ComponentCanonicalAdapterFlatValueKind.variant) {
      var maxPayloadLength = 0;
      for (final case_ in cases) {
        final payloadLength = case_.value?.flatLength ?? 0;
        if (payloadLength > maxPayloadLength) {
          maxPayloadLength = payloadLength;
        }
      }
      return 1 + maxPayloadLength;
    }
    return fields.fold<int>(
      0,
      (length, field) => length + field.value.flatLength,
    );
  }

  /// Core scalar types produced by Canonical ABI flattening.
  List<ComponentCanonicalAdapterFlatType> get flatTypes {
    final primitive = this.primitive;
    if (primitive != null) {
      return switch (primitive) {
        ComponentPrimitiveValueType.s64 || ComponentPrimitiveValueType.u64 =>
          const <ComponentCanonicalAdapterFlatType>[
            ComponentCanonicalAdapterFlatType.i64,
          ],
        ComponentPrimitiveValueType.f32 =>
          const <ComponentCanonicalAdapterFlatType>[
            ComponentCanonicalAdapterFlatType.f32,
          ],
        ComponentPrimitiveValueType.f64 =>
          const <ComponentCanonicalAdapterFlatType>[
            ComponentCanonicalAdapterFlatType.f64,
          ],
        ComponentPrimitiveValueType.string =>
          const <ComponentCanonicalAdapterFlatType>[
            ComponentCanonicalAdapterFlatType.i32,
            ComponentCanonicalAdapterFlatType.i32,
          ],
        _ => const <ComponentCanonicalAdapterFlatType>[
          ComponentCanonicalAdapterFlatType.i32,
        ],
      };
    }
    if (kind == ComponentCanonicalAdapterFlatValueKind.flags ||
        kind == ComponentCanonicalAdapterFlatValueKind.enumeration ||
        kind == ComponentCanonicalAdapterFlatValueKind.resource ||
        kind == ComponentCanonicalAdapterFlatValueKind.errorContext ||
        kind == ComponentCanonicalAdapterFlatValueKind.stream ||
        kind == ComponentCanonicalAdapterFlatValueKind.future) {
      return const <ComponentCanonicalAdapterFlatType>[
        ComponentCanonicalAdapterFlatType.i32,
      ];
    }
    if (kind == ComponentCanonicalAdapterFlatValueKind.list ||
        kind == ComponentCanonicalAdapterFlatValueKind.map) {
      return const <ComponentCanonicalAdapterFlatType>[
        ComponentCanonicalAdapterFlatType.i32,
        ComponentCanonicalAdapterFlatType.i32,
      ];
    }
    if (kind == ComponentCanonicalAdapterFlatValueKind.option) {
      return List<ComponentCanonicalAdapterFlatType>.unmodifiable([
        ComponentCanonicalAdapterFlatType.i32,
        ...element!.flatTypes,
      ]);
    }
    if (kind == ComponentCanonicalAdapterFlatValueKind.result) {
      return List<ComponentCanonicalAdapterFlatType>.unmodifiable([
        ComponentCanonicalAdapterFlatType.i32,
        ..._joinVariantPayloadTypes([ok?.flatTypes, error?.flatTypes]),
      ]);
    }
    if (kind == ComponentCanonicalAdapterFlatValueKind.variant) {
      return List<ComponentCanonicalAdapterFlatType>.unmodifiable([
        ComponentCanonicalAdapterFlatType.i32,
        ..._joinVariantPayloadTypes([
          for (final case_ in cases) case_.value?.flatTypes,
        ]),
      ]);
    }
    return List<ComponentCanonicalAdapterFlatType>.unmodifiable([
      for (final field in fields) ...field.value.flatTypes,
    ]);
  }
}

/// Core scalar type in a flattened Canonical ABI signature.
enum ComponentCanonicalAdapterFlatType {
  /// Core `i32`.
  i32,

  /// Core `i64`.
  i64,

  /// Core `f32`.
  f32,

  /// Core `f64`.
  f64,
}

List<ComponentCanonicalAdapterFlatType> _joinVariantPayloadTypes(
  Iterable<List<ComponentCanonicalAdapterFlatType>?> payloads,
) {
  final joined = <ComponentCanonicalAdapterFlatType?>[];
  for (final payload in payloads) {
    if (payload == null) {
      continue;
    }
    for (var index = 0; index < payload.length; index++) {
      if (index == joined.length) {
        joined.add(payload[index]);
        continue;
      }
      final current = joined[index];
      joined[index] = current == null
          ? payload[index]
          : _joinFlatTypes(current, payload[index]);
    }
  }
  return <ComponentCanonicalAdapterFlatType>[for (final type in joined) type!];
}

ComponentCanonicalAdapterFlatType _joinFlatTypes(
  ComponentCanonicalAdapterFlatType left,
  ComponentCanonicalAdapterFlatType right,
) {
  if (left == right) {
    return left;
  }
  if ((left == ComponentCanonicalAdapterFlatType.i32 &&
          right == ComponentCanonicalAdapterFlatType.f32) ||
      (left == ComponentCanonicalAdapterFlatType.f32 &&
          right == ComponentCanonicalAdapterFlatType.i32)) {
    return ComponentCanonicalAdapterFlatType.i32;
  }
  return ComponentCanonicalAdapterFlatType.i64;
}

/// Kind of prepared flat Canonical ABI scalar layout.
enum ComponentCanonicalAdapterFlatValueKind {
  /// Primitive scalar or canonical string `(ptr, len)`.
  primitive,

  /// Component record flattened field-by-field.
  record,

  /// Component tuple flattened item-by-item.
  tuple,

  /// Fixed-list flattened element-by-element.
  fixedList,

  /// Flags represented by one bitset scalar.
  flags,

  /// Enum represented by one discriminant scalar.
  enumeration,

  /// Dynamic list represented by a `(ptr, len)` scalar pair.
  list,

  /// Map represented by the `(ptr, len)` pair of a list of key/value tuples.
  map,

  /// Option represented by a tag plus payload scalar sequence.
  option,

  /// Result represented by a tag plus maximum payload scalar sequence.
  result,

  /// Variant represented by a tag plus maximum case payload scalar sequence.
  variant,

  /// Resource handle represented by a canonical `u32` scalar.
  resource,

  /// Error-context handle represented by a canonical `u32` scalar.
  errorContext,

  /// Stream readable endpoint represented by a canonical `u32` scalar.
  stream,

  /// Future readable endpoint represented by a canonical `u32` scalar.
  future,
}

/// Case in a flat Canonical ABI variant layout.
final class ComponentCanonicalAdapterFlatCasePlan {
  /// Creates a flat variant case layout.
  const ComponentCanonicalAdapterFlatCasePlan({
    required this.label,
    required this.value,
  });

  /// Case label.
  final String label;

  /// Optional case payload layout.
  final ComponentCanonicalAdapterFlatValuePlan? value;
}

/// Nested field in a flat Canonical ABI scalar layout.
final class ComponentCanonicalAdapterFlatFieldPlan {
  /// Creates a flat field layout.
  const ComponentCanonicalAdapterFlatFieldPlan({
    required this.label,
    required this.value,
  });

  /// Field label or stable element index.
  final String label;

  /// Nested value layout.
  final ComponentCanonicalAdapterFlatValuePlan value;
}

/// Builds canonical `lift`/`lower` adapter plans for [component].
List<ComponentCanonicalAdapterPlan> componentCanonicalAdapterPlans(
  Component component, {
  Iterable<ComponentResourceUse>? resourceUses,
}) {
  final resourceUseList = resourceUses is List<ComponentResourceUse>
      ? resourceUses
      : resourceUses?.toList(growable: false) ??
            ComponentResourceHost().componentCanonicalResourceUses(component);
  final plans = <ComponentCanonicalAdapterPlan>[];

  for (
    var canonicalIndex = 0;
    canonicalIndex < component.canonicalDefinitions.length;
    canonicalIndex++
  ) {
    final definition = component.canonicalDefinitions[canonicalIndex];
    final context = _canonicalAdapterFunctionTypeContext(component, definition);
    if (context == null) {
      continue;
    }
    final functionType = context.functionType;
    final definitions = context.typeDefinitions;
    final uses = List<ComponentResourceUse>.unmodifiable(
      resourceUseList.where((use) => use.canonicalIndex == canonicalIndex),
    );
    final resourceIndexes = {
      for (final use in uses)
        if (use.resourceTypeDefinition != null)
          use.resourceTypeDefinition!: use.resourceTypeIndex,
    };
    final flatLayouts = _FlatLayoutResolver(
      definitions,
      typeScope: context.typeScope,
      resourceTypeIndexFor: (index, scope) =>
          resourceIndexes[scope?.definitionAt(index)] ?? index,
      asyncTypeIndexFor: (typeIndex, typeScope) => componentAsyncValueTypeIndex(
        component,
        typeIndex,
        definitions,
        sourceTypeScope: typeScope,
      ),
    );

    final params = <ComponentCanonicalAdapterValuePlan>[];
    for (
      var paramIndex = 0;
      paramIndex < functionType.params.length;
      paramIndex++
    ) {
      final param = functionType.params[paramIndex];
      final path = _canonicalParamPath(canonicalIndex, paramIndex, param.label);
      params.add(
        _valuePlan(
          path: path,
          label: param.label.isEmpty ? null : param.label,
          type: param.type,
          definitions: definitions,
          flatLayouts: flatLayouts,
          resourceUses: uses,
        ),
      );
    }

    final resultType = functionType.result;
    plans.add(
      ComponentCanonicalAdapterPlan(
        canonicalIndex: canonicalIndex,
        definition: definition,
        functionType: functionType,
        params: List<ComponentCanonicalAdapterValuePlan>.unmodifiable(params),
        result: resultType == null
            ? null
            : _valuePlan(
                path: 'canonical[$canonicalIndex].result',
                label: null,
                type: resultType,
                definitions: definitions,
                flatLayouts: flatLayouts,
                resourceUses: uses,
              ),
        resourceUses: uses,
        stringEncoding: ComponentCanonicalStringEncoding.fromCanonicalOptions(
          definition.options,
        ),
        memoryIndex: _canonicalOptionIndex(
          definition,
          ComponentCanonicalOptionKind.memory,
        ),
        reallocIndex: _canonicalOptionIndex(
          definition,
          ComponentCanonicalOptionKind.realloc,
        ),
        postReturnIndex: _canonicalOptionIndex(
          definition,
          ComponentCanonicalOptionKind.postReturn,
        ),
        callbackIndex: _canonicalOptionIndex(
          definition,
          ComponentCanonicalOptionKind.callback,
        ),
        isAsync: _hasCanonicalOption(
          definition,
          ComponentCanonicalOptionKind.async,
        ),
      ),
    );
  }

  return List<ComponentCanonicalAdapterPlan>.unmodifiable(plans);
}

ComponentCanonicalAdapterValuePlan _valuePlan({
  required String path,
  required String? label,
  required ComponentValueType type,
  required List<ComponentTypeDefinition> definitions,
  required _FlatLayoutResolver flatLayouts,
  required List<ComponentResourceUse> resourceUses,
}) {
  final flatLayout = flatLayouts.resolveValueType(type);
  return ComponentCanonicalAdapterValuePlan(
    path: path,
    label: label,
    type: type,
    memoryCodec: ComponentCanonicalValueMemoryCodec.fromAdapterValueType(
      type,
      definitions,
      typeScope: flatLayouts.typeScope,
    ),
    flatLayout: flatLayout,
    resourceUses: List<ComponentResourceUse>.unmodifiable(
      resourceUses.where((use) => _resourceUseBelongsToPath(use.path, path)),
    ),
  );
}

final class _FlatLayoutResolver {
  _FlatLayoutResolver(
    this.definitions, {
    this.typeScope,
    this.resourceTypeIndexFor,
    this.asyncTypeIndexFor,
  });

  final List<ComponentTypeDefinition> definitions;
  final ComponentTypeScope? typeScope;
  final int Function(int index, ComponentTypeScope? scope)?
  resourceTypeIndexFor;
  final int? Function(int typeIndex, ComponentTypeScope? typeScope)?
  asyncTypeIndexFor;
  final Map<Object, ComponentCanonicalAdapterFlatValuePlan?> _cache =
      <Object, ComponentCanonicalAdapterFlatValuePlan?>{};
  final Set<Object> _visiting = <Object>{};

  ComponentCanonicalAdapterFlatValuePlan? resolveValueType(
    ComponentValueType type,
  ) => _resolveValueType(type, typeScope);

  ComponentCanonicalAdapterFlatValuePlan? _resolveValueType(
    ComponentValueType type,
    ComponentTypeScope? scope,
  ) {
    switch (type.kind) {
      case ComponentValueTypeKind.primitive:
        final primitive = type.primitive;
        if (primitive == null) {
          return null;
        }
        return primitive == ComponentPrimitiveValueType.errorContext
            ? const ComponentCanonicalAdapterFlatValuePlan.errorContext()
            : ComponentCanonicalAdapterFlatValuePlan.primitive(primitive);
      case ComponentValueTypeKind.typeIndex:
        final typeIndex = type.typeIndex;
        final definitionContext = scope?.definitionContextAt(typeIndex);
        if (typeIndex == null ||
            typeIndex < 0 ||
            (definitionContext == null && typeIndex >= definitions.length)) {
          return null;
        }
        final cacheKey = definitionContext ?? typeIndex;
        if (_cache.containsKey(cacheKey)) {
          return _cache[cacheKey];
        }
        if (!_visiting.add(cacheKey)) {
          return null;
        }
        _cache[cacheKey] = null;
        final definition =
            definitionContext?.definition ?? definitions[typeIndex];
        final definedValue = definition.definedValue;
        final memoryCodec =
            ComponentCanonicalValueMemoryCodec.fromAdapterValueType(
              type,
              definitions,
              typeScope: scope,
            );
        final layout =
            definition.kind == ComponentTypeKind.definedValue &&
                definedValue != null
            ? _resolveDefinedValue(
                typeIndex,
                definedValue,
                memoryCodec,
                definitionContext?.typeScope ?? scope,
                indexScope: scope,
              )
            : null;
        _visiting.remove(cacheKey);
        _cache[cacheKey] = layout;
        return layout;
    }
  }

  ComponentCanonicalAdapterFlatValuePlan? _resolveDefinedValue(
    int componentTypeIndex,
    ComponentDefinedValueType type,
    ComponentCanonicalValueMemoryCodec? memoryCodec,
    ComponentTypeScope? scope, {
    required ComponentTypeScope? indexScope,
  }) {
    switch (type.kind) {
      case ComponentDefinedValueTypeKind.primitive:
        final primitive = type.primitive;
        if (primitive == null) {
          return null;
        }
        return primitive == ComponentPrimitiveValueType.errorContext
            ? const ComponentCanonicalAdapterFlatValuePlan.errorContext()
            : ComponentCanonicalAdapterFlatValuePlan.primitive(primitive);
      case ComponentDefinedValueTypeKind.record:
        final fields = <ComponentCanonicalAdapterFlatFieldPlan>[];
        for (final field in type.fields) {
          final layout = _resolveValueType(field.type, scope);
          if (layout == null) {
            return null;
          }
          fields.add(
            ComponentCanonicalAdapterFlatFieldPlan(
              label: field.label,
              value: layout,
            ),
          );
        }
        return ComponentCanonicalAdapterFlatValuePlan.composite(
          kind: ComponentCanonicalAdapterFlatValueKind.record,
          fields: List<ComponentCanonicalAdapterFlatFieldPlan>.unmodifiable(
            fields,
          ),
        );
      case ComponentDefinedValueTypeKind.tuple:
        final fields = <ComponentCanonicalAdapterFlatFieldPlan>[];
        for (var i = 0; i < type.types.length; i++) {
          final layout = _resolveValueType(type.types[i], scope);
          if (layout == null) {
            return null;
          }
          fields.add(
            ComponentCanonicalAdapterFlatFieldPlan(label: '$i', value: layout),
          );
        }
        return ComponentCanonicalAdapterFlatValuePlan.composite(
          kind: ComponentCanonicalAdapterFlatValueKind.tuple,
          fields: List<ComponentCanonicalAdapterFlatFieldPlan>.unmodifiable(
            fields,
          ),
        );
      case ComponentDefinedValueTypeKind.fixedList:
        final elementType = type.elementType;
        final fixedLength = type.fixedLength;
        if (elementType == null || fixedLength == null) {
          return null;
        }
        final elementLayout = _resolveValueType(elementType, scope);
        if (elementLayout == null) {
          return null;
        }
        return ComponentCanonicalAdapterFlatValuePlan.composite(
          kind: ComponentCanonicalAdapterFlatValueKind.fixedList,
          fields: List<ComponentCanonicalAdapterFlatFieldPlan>.unmodifiable([
            for (var i = 0; i < fixedLength; i++)
              ComponentCanonicalAdapterFlatFieldPlan(
                label: '$i',
                value: elementLayout,
              ),
          ]),
        );
      case ComponentDefinedValueTypeKind.flags:
        return ComponentCanonicalAdapterFlatValuePlan.flags(
          labels: List<String>.unmodifiable(type.labels),
        );
      case ComponentDefinedValueTypeKind.enumeration:
        return ComponentCanonicalAdapterFlatValuePlan.enumeration(
          labels: List<String>.unmodifiable(type.labels),
        );
      case ComponentDefinedValueTypeKind.list:
        final elementType = type.elementType;
        if (elementType == null || memoryCodec == null) {
          return null;
        }
        final elementLayout = _resolveValueType(elementType, scope);
        return elementLayout == null
            ? null
            : ComponentCanonicalAdapterFlatValuePlan.list(
                element: elementLayout,
                memoryCodec: memoryCodec,
              );
      case ComponentDefinedValueTypeKind.map:
        final keyType = type.keyType;
        final valueType = type.valueType;
        if (keyType == null || valueType == null || memoryCodec == null) {
          return null;
        }
        final keyLayout = _resolveValueType(keyType, scope);
        final valueLayout = _resolveValueType(valueType, scope);
        if (keyLayout == null || valueLayout == null) {
          return null;
        }
        return ComponentCanonicalAdapterFlatValuePlan.map(
          element: ComponentCanonicalAdapterFlatValuePlan.composite(
            kind: ComponentCanonicalAdapterFlatValueKind.tuple,
            fields: List<ComponentCanonicalAdapterFlatFieldPlan>.unmodifiable([
              ComponentCanonicalAdapterFlatFieldPlan(
                label: '0',
                value: keyLayout,
              ),
              ComponentCanonicalAdapterFlatFieldPlan(
                label: '1',
                value: valueLayout,
              ),
            ]),
          ),
          memoryCodec: memoryCodec,
        );
      case ComponentDefinedValueTypeKind.option:
        final elementType = type.elementType;
        if (elementType == null) {
          return null;
        }
        final elementLayout = _resolveValueType(elementType, scope);
        return elementLayout == null
            ? null
            : ComponentCanonicalAdapterFlatValuePlan.option(
                element: elementLayout,
              );
      case ComponentDefinedValueTypeKind.result:
        final okType = type.okType;
        final errorType = type.errorType;
        final okLayout = okType == null
            ? null
            : _resolveValueType(okType, scope);
        final errorLayout = errorType == null
            ? null
            : _resolveValueType(errorType, scope);
        if ((okType != null && okLayout == null) ||
            (errorType != null && errorLayout == null)) {
          return null;
        }
        return ComponentCanonicalAdapterFlatValuePlan.result(
          ok: okLayout,
          error: errorLayout,
        );
      case ComponentDefinedValueTypeKind.variant:
        final cases = <ComponentCanonicalAdapterFlatCasePlan>[];
        for (final case_ in type.cases) {
          final caseType = case_.type;
          final layout = caseType == null
              ? null
              : _resolveValueType(caseType, scope);
          if (caseType != null && layout == null) {
            return null;
          }
          cases.add(
            ComponentCanonicalAdapterFlatCasePlan(
              label: case_.label,
              value: layout,
            ),
          );
        }
        return ComponentCanonicalAdapterFlatValuePlan.variant(
          cases: List<ComponentCanonicalAdapterFlatCasePlan>.unmodifiable(
            cases,
          ),
        );
      case ComponentDefinedValueTypeKind.own:
      case ComponentDefinedValueTypeKind.borrow:
        final resourceTypeIndex = type.typeIndex;
        if (resourceTypeIndex == null || resourceTypeIndex < 0) {
          return null;
        }
        return ComponentCanonicalAdapterFlatValuePlan.resource(
          handleKind: type.kind == ComponentDefinedValueTypeKind.own
              ? ComponentResourceHandleKind.own
              : ComponentResourceHandleKind.borrow,
          resourceTypeIndex:
              resourceTypeIndexFor?.call(resourceTypeIndex, scope) ??
              resourceTypeIndex,
        );
      case ComponentDefinedValueTypeKind.stream:
        final asyncTypeIndex = asyncTypeIndexFor?.call(
          componentTypeIndex,
          indexScope,
        );
        if (asyncTypeIndexFor != null && asyncTypeIndex == null) {
          return null;
        }
        return ComponentCanonicalAdapterFlatValuePlan.asyncValue(
          kind: ComponentCanonicalAdapterFlatValueKind.stream,
          asyncTypeIndex: asyncTypeIndex ?? componentTypeIndex,
        );
      case ComponentDefinedValueTypeKind.future:
        final asyncTypeIndex = asyncTypeIndexFor?.call(
          componentTypeIndex,
          indexScope,
        );
        if (asyncTypeIndexFor != null && asyncTypeIndex == null) {
          return null;
        }
        return ComponentCanonicalAdapterFlatValuePlan.asyncValue(
          kind: ComponentCanonicalAdapterFlatValueKind.future,
          asyncTypeIndex: asyncTypeIndex ?? componentTypeIndex,
        );
    }
  }
}

/// Resolves the Canonical ABI flat layout for a component [type].
ComponentCanonicalAdapterFlatValuePlan? componentCanonicalFlatLayout(
  ComponentValueType type,
  List<ComponentTypeDefinition> definitions, {
  ComponentTypeScope? typeScope,
}) {
  return _FlatLayoutResolver(
    definitions,
    typeScope: typeScope,
  ).resolveValueType(type);
}

bool _resourceUseBelongsToPath(String resourcePath, String valuePath) {
  return resourcePath == valuePath || resourcePath.startsWith('$valuePath.');
}

ComponentFunctionTypeContext? _canonicalAdapterFunctionTypeContext(
  Component component,
  ComponentCanonicalDefinition definition,
) {
  switch (definition.kind) {
    case ComponentCanonicalKind.lift:
      final definitions = component.componentTypeIndexDefinitions;
      final definitionContext = component.componentTypeIndexScope
          .definitionContextAt(definition.typeIndex);
      final scope =
          definitionContext?.typeScope ?? component.componentTypeIndexScope;
      final functionType = _componentFunctionType(
        definitions,
        definition.typeIndex,
      );
      return functionType == null
          ? null
          : ComponentFunctionTypeContext(
              functionType: functionType,
              typeDefinitions: scope.definitions,
              typeScope: scope,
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

ComponentFunctionType? _componentFunctionType(
  List<ComponentTypeDefinition> definitions,
  int? typeIndex,
) {
  if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
    return null;
  }
  final definition = definitions[typeIndex];
  if (definition.kind != ComponentTypeKind.function) {
    return null;
  }
  return definition.function;
}

String _canonicalParamPath(int canonicalIndex, int paramIndex, String label) {
  final base = 'canonical[$canonicalIndex].param[$paramIndex]';
  return label.isEmpty ? base : '$base.$label';
}

int? _canonicalOptionIndex(
  ComponentCanonicalDefinition definition,
  ComponentCanonicalOptionKind kind,
) {
  for (final option in definition.options) {
    if (option.kind == kind) {
      return option.index;
    }
  }
  return null;
}

bool _hasCanonicalOption(
  ComponentCanonicalDefinition definition,
  ComponentCanonicalOptionKind kind,
) {
  return definition.options.any((option) => option.kind == kind);
}
