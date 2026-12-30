import 'dart:typed_data';

import 'model.dart';
import '../wasm/bindings.dart' as wasm;
import 'canonical_trap.dart';
import 'integer_bounds.dart';
import 'string_memory.dart';
import 'unicode_scalar.dart';

export 'canonical_trap.dart';

/// Canonical ABI memory codec for one component value type.
///
/// It implements the Canonical ABI `alignment`/`elem_size`/`load`/`store` path
/// used by stream/future copy buffers. Dynamic string/list values are
/// represented by their canonical `(ptr, len)` record and use
/// [ComponentCanonicalRealloc] when storing payloads.
/// Resource handle-table semantics and borrow tracking are reported as
/// unsupported instead of being approximated. Resource and error-context
/// handles can be represented as plain canonical `u32` values when the caller
/// supplies a handle-aware adapter plan. Owned resource handles can also use
/// that same canonical `u32` memory representation for stream/future element
/// copy buffers.
final class ComponentCanonicalValueMemoryCodec {
  const ComponentCanonicalValueMemoryCodec._(this._layout);

  /// Canonical memory codec for handle values represented as `u32`.
  static const canonicalU32Handle = ComponentCanonicalValueMemoryCodec._(
    _canonicalU32HandleLayout,
  );

  /// Builds a Canonical ABI memory codec for [type].
  ///
  /// Returns `null` when [type] contains component resource handles, borrows,
  /// nested stream/future values, or an invalid type index.
  static ComponentCanonicalValueMemoryCodec? fromValueType(
    ComponentValueType type,
    List<ComponentTypeDefinition> definitions, {
    ComponentTypeScope? typeScope,
  }) {
    final layout = _LayoutResolver(
      definitions,
      typeScope: typeScope,
    ).resolveValueType(type);
    return layout == null ? null : ComponentCanonicalValueMemoryCodec._(layout);
  }

  /// Builds a Canonical ABI memory codec for adapter value boundaries.
  ///
  /// Unlike [fromValueType], this treats `own` and `borrow` resource handles as
  /// canonical `u32` memory values and reserves the same representation for
  /// stream/future endpoints. It does not validate handle ownership, transfer,
  /// drop, or borrow lifetime semantics; adapter hosts must apply those while
  /// converting the raw handles.
  static ComponentCanonicalValueMemoryCodec? fromAdapterValueType(
    ComponentValueType type,
    List<ComponentTypeDefinition> definitions, {
    ComponentTypeScope? typeScope,
  }) {
    final layout = _LayoutResolver(
      definitions,
      handleMode: _ResourceHandleMemoryMode.ownAndBorrow,
      allowAsyncHandles: true,
      typeScope: typeScope,
    ).resolveValueType(type);
    return layout == null ? null : ComponentCanonicalValueMemoryCodec._(layout);
  }

  /// Builds a Canonical ABI memory codec for stream/future element buffers.
  ///
  /// This treats owned resource handles as canonical `u32` values. Borrowed
  /// handles remain unsupported here because stream/future payload storage
  /// cannot extend a borrow lifetime through the byte codec.
  static ComponentCanonicalValueMemoryCodec? fromAsyncElementType(
    ComponentValueType type,
    List<ComponentTypeDefinition> definitions, {
    ComponentTypeScope? typeScope,
  }) {
    final layout = _LayoutResolver(
      definitions,
      handleMode: _ResourceHandleMemoryMode.ownOnly,
      typeScope: typeScope,
    ).resolveValueType(type);
    return layout == null ? null : ComponentCanonicalValueMemoryCodec._(layout);
  }

  final _CanonicalValueLayout _layout;

  /// Number of guest-memory bytes occupied by one value.
  int get byteLength => _layout.byteLength;

  /// Required guest-memory pointer alignment for one value.
  int get alignment => _layout.alignment;

  /// Primitive type for primitive layouts; otherwise `null`.
  ComponentPrimitiveValueType? get primitive => _layout.primitive;

  /// Whether storing this value may need a canonical realloc callback.
  bool get requiresRealloc => _layout.requiresRealloc;

  /// Loads one value from [memory] at [pointer].
  Object? load(
    wasm.Memory memory,
    int pointer, {
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  }) {
    final bytes = Uint8List.view(memory.buffer);
    _checkMemoryRange(bytes, pointer, _layout.byteLength, _layout.alignment);
    return _layout.load(
      memory,
      ByteData.view(memory.buffer),
      bytes,
      pointer,
      stringEncoding,
    );
  }

  /// Loads one typed value from [memory] at [pointer].
  T loadAs<T>(
    wasm.Memory memory,
    int pointer,
    String name, {
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  }) {
    final bytes = Uint8List.view(memory.buffer);
    _checkMemoryRange(bytes, pointer, _layout.byteLength, _layout.alignment);
    return _loadAs<T>(
      memory,
      ByteData.view(memory.buffer),
      bytes,
      pointer,
      name,
      stringEncoding,
    );
  }

  /// Loads [elementCount] contiguous values from [memory].
  List<Object?> loadMany(
    wasm.Memory memory,
    int pointer,
    int elementCount, {
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  }) {
    RangeError.checkNotNegative(elementCount, 'elementCount');
    final bytes = Uint8List.view(memory.buffer);
    _checkMemoryRange(
      bytes,
      pointer,
      elementCount * _layout.byteLength,
      _layout.alignment,
    );
    final data = ByteData.view(memory.buffer);
    return List<Object?>.generate(
      elementCount,
      (index) => _layout.load(
        memory,
        data,
        bytes,
        pointer + index * _layout.byteLength,
        stringEncoding,
      ),
      growable: false,
    );
  }

  /// Loads [elementCount] typed contiguous values from [memory].
  List<T> loadManyAs<T>(
    wasm.Memory memory,
    int pointer,
    int elementCount,
    String name, {
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  }) {
    RangeError.checkNotNegative(elementCount, 'elementCount');
    final bytes = Uint8List.view(memory.buffer);
    _checkMemoryRange(
      bytes,
      pointer,
      elementCount * _layout.byteLength,
      _layout.alignment,
    );
    final data = ByteData.view(memory.buffer);
    return List<T>.generate(
      elementCount,
      (index) => _loadAs<T>(
        memory,
        data,
        bytes,
        pointer + index * _layout.byteLength,
        name,
        stringEncoding,
      ),
      growable: false,
    );
  }

  /// Stores one [value] into [memory] at [pointer].
  void store(
    wasm.Memory memory,
    int pointer,
    Object? value, {
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  }) {
    final bytes = Uint8List.view(memory.buffer);
    _checkMemoryRange(bytes, pointer, _layout.byteLength, _layout.alignment);
    _layout.store(
      memory,
      ByteData.view(memory.buffer),
      pointer,
      value,
      realloc,
      stringEncoding,
    );
  }

  /// Stores contiguous [values] into [memory].
  void storeMany(
    wasm.Memory memory,
    int pointer,
    List<Object?> values, {
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  }) {
    final bytes = Uint8List.view(memory.buffer);
    _checkMemoryRange(
      bytes,
      pointer,
      values.length * _layout.byteLength,
      _layout.alignment,
    );
    var data = ByteData.view(memory.buffer);
    for (var i = 0; i < values.length; i++) {
      _layout.store(
        memory,
        data,
        pointer + i * _layout.byteLength,
        values[i],
        realloc,
        stringEncoding,
      );
      if (_layout.requiresRealloc && i + 1 < values.length) {
        data = ByteData.view(memory.buffer);
      }
    }
  }

  /// Loads a list or despecialized map from a flat `(ptr, len)` pair.
  ComponentValueData loadFlatList(
    wasm.Memory memory,
    int pointer,
    int length, {
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  }) {
    final layout = _layout;
    if (layout is! _ListLayout) {
      throw StateError('Component canonical value expected list layout.');
    }
    final bytes = Uint8List.view(memory.buffer);
    return layout.loadFlat(
      memory,
      ByteData.view(memory.buffer),
      bytes,
      pointer,
      length,
      stringEncoding,
    );
  }

  /// Stores a list or despecialized map and returns its `(ptr, len)` pair.
  ({int pointer, int length}) storeFlatList(
    wasm.Memory memory,
    Object? value, {
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding =
        ComponentCanonicalStringEncoding.utf8,
  }) {
    final layout = _layout;
    if (layout is! _ListLayout) {
      throw StateError('Component canonical value expected list layout.');
    }
    if (value is! ComponentValueData || value.kind != layout.kind) {
      throw StateError(
        'Component canonical value expected ${layout.kind.name} data.',
      );
    }
    validate('list', value);
    return layout.storeFlat(
      memory,
      ByteData.view(memory.buffer),
      value,
      realloc,
      stringEncoding,
    );
  }

  /// Validates [value] against this canonical value shape.
  void validate(String name, Object? value) {
    _layout.validate(name, value);
  }

  T _loadAs<T>(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    String name,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    final value = _layout.load(memory, data, bytes, pointer, stringEncoding);
    // Layout loads either produce the canonical shape or throw while decoding.
    if (value is T) {
      return value;
    }
    throw StateError('Component canonical value $name expected $T.');
  }
}

final class _LayoutResolver {
  _LayoutResolver(
    this.definitions, {
    this.handleMode = _ResourceHandleMemoryMode.none,
    this.allowAsyncHandles = false,
    this.typeScope,
  });

  final List<ComponentTypeDefinition> definitions;
  final _ResourceHandleMemoryMode handleMode;
  final bool allowAsyncHandles;
  final ComponentTypeScope? typeScope;
  final Map<Object, _CanonicalValueLayout?> _cache =
      <Object, _CanonicalValueLayout?>{};
  final Set<Object> _visiting = <Object>{};

  _CanonicalValueLayout? resolveValueType(ComponentValueType type) =>
      _resolveValueType(type, typeScope);

  _CanonicalValueLayout? _resolveValueType(
    ComponentValueType type,
    ComponentTypeScope? scope,
  ) {
    switch (type.kind) {
      case ComponentValueTypeKind.primitive:
        final primitive = type.primitive;
        return primitive == null ? null : _primitiveLayout(primitive);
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
        final layout =
            definition.kind == ComponentTypeKind.definedValue &&
                definedValue != null
            ? _resolveDefinedValue(
                definedValue,
                definitionContext?.typeScope ?? scope,
              )
            : null;
        _visiting.remove(cacheKey);
        _cache[cacheKey] = layout;
        return layout;
    }
  }

  _CanonicalValueLayout? _resolveDefinedValue(
    ComponentDefinedValueType type,
    ComponentTypeScope? scope,
  ) {
    switch (type.kind) {
      case ComponentDefinedValueTypeKind.primitive:
        final primitive = type.primitive;
        return primitive == null ? null : _primitiveLayout(primitive);
      case ComponentDefinedValueTypeKind.record:
        final fields = <_FieldLayout>[];
        for (final field in type.fields) {
          final layout = _resolveValueType(field.type, scope);
          if (layout == null) {
            return null;
          }
          fields.add(_FieldLayout(field.label, layout));
        }
        return _RecordLayout(ComponentValueDataKind.record, fields);
      case ComponentDefinedValueTypeKind.tuple:
        final fields = <_FieldLayout>[];
        for (var i = 0; i < type.types.length; i++) {
          final layout = _resolveValueType(type.types[i], scope);
          if (layout == null) {
            return null;
          }
          fields.add(_FieldLayout('$i', layout));
        }
        return _RecordLayout(ComponentValueDataKind.tuple, fields);
      case ComponentDefinedValueTypeKind.fixedList:
        final elementType = type.elementType;
        final fixedLength = type.fixedLength;
        if (elementType == null || fixedLength == null) {
          return null;
        }
        final elementLayout = _resolveValueType(elementType, scope);
        return elementLayout == null
            ? null
            : _FixedListLayout(elementLayout, fixedLength);
      case ComponentDefinedValueTypeKind.list:
        final elementType = type.elementType;
        if (elementType == null) {
          return null;
        }
        final elementLayout = _resolveValueType(elementType, scope);
        return elementLayout == null ? null : _ListLayout(elementLayout);
      case ComponentDefinedValueTypeKind.map:
        final keyType = type.keyType;
        final valueType = type.valueType;
        if (keyType == null || valueType == null) {
          return null;
        }
        final keyLayout = _resolveValueType(keyType, scope);
        final valueLayout = _resolveValueType(valueType, scope);
        final keyIndex = keyType.typeIndex;
        final keyPrimitive =
            keyType.primitive ??
            (scope?.definitionAt(keyIndex) ??
                    (keyIndex != null &&
                            keyIndex >= 0 &&
                            keyIndex < definitions.length
                        ? definitions[keyIndex]
                        : null))
                ?.definedValue
                ?.primitive;
        if (keyLayout == null ||
            valueLayout == null ||
            keyPrimitive == null ||
            keyPrimitive == ComponentPrimitiveValueType.f32 ||
            keyPrimitive == ComponentPrimitiveValueType.f64 ||
            keyPrimitive == ComponentPrimitiveValueType.errorContext) {
          return null;
        }
        return _ListLayout(
          _RecordLayout(ComponentValueDataKind.tuple, [
            _FieldLayout('0', keyLayout),
            _FieldLayout('1', valueLayout),
          ]),
          kind: ComponentValueDataKind.map,
        );
      case ComponentDefinedValueTypeKind.flags:
        return _FlagsLayout(type.labels);
      case ComponentDefinedValueTypeKind.variant:
        return _variantLayout(
          type.cases,
          ComponentValueDataKind.variant,
          scope,
        );
      case ComponentDefinedValueTypeKind.enumeration:
        return _variantLayout(
          [for (final label in type.labels) ComponentVariantCase(label: label)],
          ComponentValueDataKind.enumeration,
          scope,
        );
      case ComponentDefinedValueTypeKind.option:
        final cases = <ComponentVariantCase>[
          const ComponentVariantCase(label: 'none'),
          ComponentVariantCase(label: 'some', type: type.elementType),
        ];
        return _variantLayout(cases, ComponentValueDataKind.option, scope);
      case ComponentDefinedValueTypeKind.result:
        final cases = <ComponentVariantCase>[
          ComponentVariantCase(label: 'ok', type: type.okType),
          ComponentVariantCase(label: 'error', type: type.errorType),
        ];
        return _variantLayout(cases, ComponentValueDataKind.result, scope);
      case ComponentDefinedValueTypeKind.own:
      case ComponentDefinedValueTypeKind.borrow:
        final typeIndex = type.typeIndex;
        final resourceDefinition =
            scope?.definitionAt(typeIndex) ??
            (typeIndex != null &&
                    typeIndex >= 0 &&
                    typeIndex < definitions.length
                ? definitions[typeIndex]
                : null);
        if (!_allowsResourceHandle(type.kind) ||
            resourceDefinition?.kind != ComponentTypeKind.resource) {
          return null;
        }
        return _canonicalU32HandleLayout;
      case ComponentDefinedValueTypeKind.stream:
      case ComponentDefinedValueTypeKind.future:
        return allowAsyncHandles ? _canonicalU32HandleLayout : null;
    }
  }

  bool _allowsResourceHandle(ComponentDefinedValueTypeKind kind) {
    return switch (handleMode) {
      _ResourceHandleMemoryMode.none => false,
      _ResourceHandleMemoryMode.ownOnly =>
        kind == ComponentDefinedValueTypeKind.own,
      _ResourceHandleMemoryMode.ownAndBorrow =>
        kind == ComponentDefinedValueTypeKind.own ||
            kind == ComponentDefinedValueTypeKind.borrow,
    };
  }

  _CanonicalValueLayout? _variantLayout(
    List<ComponentVariantCase> cases,
    ComponentValueDataKind kind,
    ComponentTypeScope? scope,
  ) {
    final caseLayouts = <_CaseLayout>[];
    for (final case_ in cases) {
      final caseType = case_.type;
      final layout = caseType == null
          ? null
          : _resolveValueType(caseType, scope);
      if (caseType != null && layout == null) {
        return null;
      }
      caseLayouts.add(_CaseLayout(case_.label, layout));
    }
    return _VariantLayout(kind, caseLayouts);
  }
}

enum _ResourceHandleMemoryMode { none, ownOnly, ownAndBorrow }

const _canonicalU32HandleLayout = _PrimitiveLayout(
  ComponentPrimitiveValueType.u32,
  4,
  4,
);

abstract final class _CanonicalValueLayout {
  const _CanonicalValueLayout();

  int get byteLength;
  int get alignment;
  CanonicalLayout get size => CanonicalLayout(byteLength, alignment);
  ComponentPrimitiveValueType? get primitive => null;
  bool get requiresRealloc => false;

  Object? load(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  );
  ComponentValueData loadData(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  );
  void store(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    Object? value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  );
  void storeData(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    ComponentValueData value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  );
  void validate(String name, Object? value);
}

final class _PrimitiveLayout extends _CanonicalValueLayout {
  const _PrimitiveLayout(this.primitive, this.byteLength, this.alignment);

  @override
  final ComponentPrimitiveValueType primitive;

  @override
  final int byteLength;

  @override
  final int alignment;

  @override
  Object load(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    return _readPrimitive(data, pointer, primitive);
  }

  @override
  ComponentValueData loadData(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    final value = load(memory, data, bytes, pointer, stringEncoding);
    return _primitiveData(
      primitive,
      value,
      _copyRawBytes(bytes, pointer, byteLength),
    );
  }

  @override
  void store(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    Object? value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    _writePrimitive(
      data,
      pointer,
      primitive,
      _primitiveValue(primitive, value),
    );
  }

  @override
  void storeData(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    ComponentValueData value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    store(
      memory,
      data,
      pointer,
      _primitiveValueFromData(primitive, value),
      realloc,
      stringEncoding,
    );
  }

  @override
  void validate(String name, Object? value) {
    var candidate = value;
    if (value is ComponentValueData) {
      try {
        candidate = _primitiveValueFromData(primitive, value);
      } on StateError {
        candidate = value;
      }
    }
    if (_primitiveValueMatches(primitive, candidate)) {
      return;
    }
    throw StateError(
      'Component canonical value $name expected ${primitive.name}.',
    );
  }
}

final class _StringLayout extends _CanonicalValueLayout {
  const _StringLayout();

  @override
  int get byteLength => 8;

  @override
  int get alignment => 4;

  @override
  ComponentPrimitiveValueType get primitive =>
      ComponentPrimitiveValueType.string;

  @override
  bool get requiresRealloc => true;

  @override
  String load(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    return readComponentCanonicalStringRecord(memory, pointer, stringEncoding);
  }

  @override
  ComponentValueData loadData(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    return ComponentValueData(
      kind: ComponentValueDataKind.string,
      rawBytes: _copyRawBytes(bytes, pointer, byteLength),
      string: load(memory, data, bytes, pointer, stringEncoding),
    );
  }

  @override
  void store(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    Object? value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    final string = _stringValue(value);
    final memoryString = writeComponentCanonicalString(
      memory,
      _requireRealloc(realloc, 'string'),
      string,
      stringEncoding,
    );
    writeComponentMemoryStringRecord(memory, pointer, memoryString);
  }

  @override
  void storeData(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    ComponentValueData value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    store(memory, data, pointer, value, realloc, stringEncoding);
  }

  @override
  void validate(String name, Object? value) {
    if (value is String) {
      return;
    }
    if (value is ComponentValueData &&
        value.kind == ComponentValueDataKind.string &&
        value.string != null) {
      return;
    }
    throw StateError('Component canonical value $name expected string data.');
  }

  String _stringValue(Object? value) {
    if (value is String) {
      return value;
    }
    if (value is ComponentValueData &&
        value.kind == ComponentValueDataKind.string &&
        value.string != null) {
      return value.string!;
    }
    throw StateError('Component canonical value expected string data.');
  }
}

final class _FieldLayout {
  const _FieldLayout(this.label, this.layout);

  final String label;
  final _CanonicalValueLayout layout;
}

final class _RecordLayout extends _CanonicalValueLayout {
  _RecordLayout(this.kind, this.fields)
    : _size = CanonicalLayout.record(fields.map((field) => field.layout.size));

  final ComponentValueDataKind kind;
  final List<_FieldLayout> fields;
  final CanonicalLayout _size;

  @override
  int get byteLength => _size.byteLength;

  @override
  int get alignment => _size.alignment;

  @override
  bool get requiresRealloc =>
      fields.any((field) => field.layout.requiresRealloc);

  @override
  Object load(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    return loadData(memory, data, bytes, pointer, stringEncoding);
  }

  @override
  ComponentValueData loadData(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    var cursor = pointer;
    final items = List<ComponentValueData>.generate(fields.length, (index) {
      final field = fields[index];
      cursor = CanonicalLayout.align(cursor, field.layout.alignment);
      final item = field.layout.loadData(
        memory,
        data,
        bytes,
        cursor,
        stringEncoding,
      );
      cursor += field.layout.byteLength;
      return item;
    }, growable: false);
    return ComponentValueData(
      kind: kind,
      rawBytes: _copyRawBytes(bytes, pointer, byteLength),
      items: List<ComponentValueData>.unmodifiable(items),
    );
  }

  @override
  void store(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    Object? value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    if (value is! ComponentValueData || value.kind != kind) {
      throw StateError('Component canonical value expected ${kind.name} data.');
    }
    storeData(memory, data, pointer, value, realloc, stringEncoding);
  }

  @override
  void storeData(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    ComponentValueData value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    final items = value.itemValues;
    if (value.kind != kind || items.length != fields.length) {
      throw StateError(
        'Component canonical value expected ${kind.name} with '
        '${fields.length} items.',
      );
    }
    var cursor = pointer;
    for (var i = 0; i < fields.length; i++) {
      final field = fields[i];
      cursor = CanonicalLayout.align(cursor, field.layout.alignment);
      field.layout.store(
        memory,
        data,
        cursor,
        items[i],
        realloc,
        stringEncoding,
      );
      if (field.layout.requiresRealloc && i + 1 < fields.length) {
        data = ByteData.view(memory.buffer);
      }
      cursor += field.layout.byteLength;
    }
  }

  @override
  void validate(String name, Object? value) {
    if (value is ComponentValueData &&
        value.kind == kind &&
        value.itemValues.length == fields.length) {
      for (var i = 0; i < fields.length; i++) {
        fields[i].layout.validate(
          '$name.${fields[i].label}',
          value.itemValues[i],
        );
      }
      return;
    }
    throw StateError(
      'Component canonical value $name expected ${kind.name} data.',
    );
  }
}

final class _FixedListLayout extends _CanonicalValueLayout {
  const _FixedListLayout(this.elementLayout, this.length);

  final _CanonicalValueLayout elementLayout;
  final int length;

  @override
  int get byteLength => length * elementLayout.byteLength;

  @override
  int get alignment => elementLayout.alignment;

  @override
  bool get requiresRealloc => elementLayout.requiresRealloc;

  @override
  Object load(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    return loadData(memory, data, bytes, pointer, stringEncoding);
  }

  @override
  ComponentValueData loadData(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    final items = List<ComponentValueData>.generate(
      length,
      (index) => elementLayout.loadData(
        memory,
        data,
        bytes,
        pointer + index * elementLayout.byteLength,
        stringEncoding,
      ),
      growable: false,
    );
    return ComponentValueData(
      kind: ComponentValueDataKind.fixedList,
      rawBytes: _copyRawBytes(bytes, pointer, byteLength),
      items: List<ComponentValueData>.unmodifiable(items),
    );
  }

  @override
  void store(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    Object? value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    if (value is! ComponentValueData ||
        value.kind != ComponentValueDataKind.fixedList) {
      throw StateError('Component canonical value expected fixedList data.');
    }
    storeData(memory, data, pointer, value, realloc, stringEncoding);
  }

  @override
  void storeData(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    ComponentValueData value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    if (value.kind != ComponentValueDataKind.fixedList ||
        value.items.length != length) {
      throw StateError(
        'Component canonical value expected fixedList with $length items.',
      );
    }
    for (var i = 0; i < length; i++) {
      elementLayout.storeData(
        memory,
        data,
        pointer + i * elementLayout.byteLength,
        value.items[i],
        realloc,
        stringEncoding,
      );
      if (elementLayout.requiresRealloc && i + 1 < length) {
        data = ByteData.view(memory.buffer);
      }
    }
  }

  @override
  void validate(String name, Object? value) {
    if (value is ComponentValueData &&
        value.kind == ComponentValueDataKind.fixedList &&
        value.items.length == length) {
      for (var i = 0; i < length; i++) {
        elementLayout.validate('$name[$i]', value.items[i]);
      }
      return;
    }
    throw StateError(
      'Component canonical value $name expected fixedList data.',
    );
  }
}

final class _ListLayout extends _CanonicalValueLayout {
  const _ListLayout(
    this.elementLayout, {
    this.kind = ComponentValueDataKind.list,
  });

  final _CanonicalValueLayout elementLayout;
  final ComponentValueDataKind kind;

  @override
  int get byteLength => 8;

  @override
  int get alignment => 4;

  @override
  bool get requiresRealloc => true;

  @override
  Object load(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    return loadData(memory, data, bytes, pointer, stringEncoding);
  }

  @override
  ComponentValueData loadData(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    final payloadPointer = data.getUint32(pointer, Endian.little);
    final length = data.getUint32(pointer + 4, Endian.little);
    return loadFlat(
      memory,
      data,
      bytes,
      payloadPointer,
      length,
      stringEncoding,
      rawBytes: _copyRawBytes(bytes, pointer, byteLength),
    );
  }

  ComponentValueData loadFlat(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int payloadPointer,
    int length,
    ComponentCanonicalStringEncoding stringEncoding, {
    Uint8List? rawBytes,
  }) {
    _checkU32(length, 'list length');
    final payloadByteLength = _listPayloadByteLength(elementLayout, length);
    if (length > 0) {
      _checkMemoryRange(
        bytes,
        payloadPointer,
        payloadByteLength,
        elementLayout.alignment,
      );
    }
    final items = List<ComponentValueData>.generate(
      length,
      (index) => elementLayout.loadData(
        memory,
        data,
        bytes,
        payloadPointer + index * elementLayout.byteLength,
        stringEncoding,
      ),
      growable: false,
    );
    return ComponentValueData(
      kind: kind,
      rawBytes: rawBytes ?? Uint8List(0),
      items: List<ComponentValueData>.unmodifiable(items),
    );
  }

  @override
  void store(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    Object? value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    if (value is! ComponentValueData || value.kind != kind) {
      throw StateError('Component canonical value expected ${kind.name} data.');
    }
    storeData(memory, data, pointer, value, realloc, stringEncoding);
  }

  @override
  void storeData(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    ComponentValueData value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    if (value.kind != kind) {
      throw StateError('Component canonical value expected ${kind.name} data.');
    }
    final payloadPointer = _storeListPayload(
      memory,
      data,
      value,
      realloc,
      stringEncoding,
    );
    data = ByteData.view(memory.buffer);
    data.setUint32(pointer, payloadPointer, Endian.little);
    data.setUint32(pointer + 4, value.itemValues.length, Endian.little);
  }

  ({int pointer, int length}) storeFlat(
    wasm.Memory memory,
    ByteData data,
    ComponentValueData value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    if (value.kind != kind) {
      throw StateError('Component canonical value expected ${kind.name} data.');
    }
    return (
      pointer: _storeListPayload(memory, data, value, realloc, stringEncoding),
      length: value.itemValues.length,
    );
  }

  @override
  void validate(String name, Object? value) {
    if (value is ComponentValueData && value.kind == kind) {
      for (var i = 0; i < value.itemValues.length; i++) {
        elementLayout.validate('$name[$i]', value.itemValues[i]);
      }
      return;
    }
    throw StateError(
      'Component canonical value $name expected ${kind.name} data.',
    );
  }

  int _storeListPayload(
    wasm.Memory memory,
    ByteData data,
    ComponentValueData value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    final items = value.itemValues;
    _checkU32(items.length, 'list length');
    final canonicalRealloc = _requireRealloc(realloc, 'list');
    final payloadByteLength = _listPayloadByteLength(
      elementLayout,
      items.length,
    );
    final payloadPointer = canonicalRealloc(
      0,
      0,
      elementLayout.alignment,
      payloadByteLength,
    );
    data = ByteData.view(memory.buffer);
    _checkDataRange(
      data,
      payloadPointer,
      payloadByteLength,
      elementLayout.alignment,
    );
    for (var i = 0; i < items.length; i++) {
      elementLayout.store(
        memory,
        data,
        payloadPointer + i * elementLayout.byteLength,
        items[i],
        canonicalRealloc,
        stringEncoding,
      );
      if (elementLayout.requiresRealloc && i + 1 < items.length) {
        data = ByteData.view(memory.buffer);
      }
    }
    return payloadPointer;
  }
}

int _listPayloadByteLength(_CanonicalValueLayout elementLayout, int length) {
  _checkU32(length, 'list length');
  final byteLength = elementLayout.byteLength * length;
  if (length > 0 && byteLength ~/ length != elementLayout.byteLength) {
    throw RangeError('component list payload byte length overflow.');
  }
  return byteLength;
}

final class _FlagsLayout extends _CanonicalValueLayout {
  _FlagsLayout(this.labels)
    : byteLength = CanonicalLayout.flagsWidth(labels.length);

  final List<String> labels;

  @override
  final int byteLength;

  @override
  int get alignment => byteLength;

  @override
  Object load(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    return loadData(memory, data, bytes, pointer, stringEncoding);
  }

  @override
  ComponentValueData loadData(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    final bits = _readUnsigned(data, pointer, byteLength);
    final activeLabels = <String>[];
    for (var i = 0; i < labels.length; i++) {
      if ((bits & (1 << i)) != 0) {
        activeLabels.add(labels[i]);
      }
    }
    return ComponentValueData(
      kind: ComponentValueDataKind.flags,
      rawBytes: _copyRawBytes(bytes, pointer, byteLength),
      labels: List<String>.unmodifiable(activeLabels),
    );
  }

  @override
  void store(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    Object? value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    if (value is! ComponentValueData ||
        value.kind != ComponentValueDataKind.flags) {
      throw StateError('Component canonical value expected flags data.');
    }
    storeData(memory, data, pointer, value, realloc, stringEncoding);
  }

  @override
  void storeData(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    ComponentValueData value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    validate('flags', value);
    var bits = 0;
    for (final label in value.labels) {
      bits |= 1 << labels.indexOf(label);
    }
    _writeUnsigned(data, pointer, byteLength, bits);
  }

  @override
  void validate(String name, Object? value) {
    if (value is ComponentValueData &&
        value.kind == ComponentValueDataKind.flags) {
      final seen = <String>{};
      for (final label in value.labels) {
        if (!labels.contains(label)) {
          throw StateError(
            'Component canonical value $name has unknown flag $label.',
          );
        }
        if (!seen.add(label)) {
          throw StateError(
            'Component canonical value $name has duplicate flag $label.',
          );
        }
      }
      return;
    }
    throw StateError('Component canonical value $name expected flags data.');
  }
}

final class _CaseLayout {
  const _CaseLayout(this.label, this.layout);

  final String label;
  final _CanonicalValueLayout? layout;
}

final class _VariantLayout extends _CanonicalValueLayout {
  _VariantLayout(this.kind, this.cases)
    : _discriminantByteLength = CanonicalLayout.tagWidth(cases.length),
      _size = CanonicalLayout.variant(
        cases.length,
        cases.map((c) => c.layout?.size),
      );

  final ComponentValueDataKind kind;
  final List<_CaseLayout> cases;
  final int _discriminantByteLength;
  final CanonicalLayout _size;

  @override
  bool get requiresRealloc =>
      cases.any((case_) => case_.layout?.requiresRealloc ?? false);

  @override
  int get alignment => _size.alignment;

  @override
  int get byteLength => _size.byteLength;

  @override
  Object load(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    return loadData(memory, data, bytes, pointer, stringEncoding);
  }

  @override
  ComponentValueData loadData(
    wasm.Memory memory,
    ByteData data,
    Uint8List bytes,
    int pointer,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    final index = _readUnsigned(data, pointer, _discriminantByteLength);
    if (index >= cases.length) {
      throw ComponentInvalidDiscriminant(
        'Invalid component variant case index: $index.',
      );
    }
    final case_ = cases[index];
    final payloadOffset = pointer + _size.payloadOffset;
    final associated = case_.layout?.loadData(
      memory,
      data,
      bytes,
      payloadOffset,
      stringEncoding,
    );
    return ComponentValueData(
      kind: kind,
      rawBytes: _copyRawBytes(bytes, pointer, byteLength),
      index: index,
      label: case_.label,
      associatedValue: associated,
      isSome: kind == ComponentValueDataKind.option ? index == 1 : null,
      isOk: kind == ComponentValueDataKind.result ? index == 0 : null,
    );
  }

  @override
  void store(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    Object? value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    if (value is! ComponentValueData || value.kind != kind) {
      throw StateError('Component canonical value expected ${kind.name} data.');
    }
    storeData(memory, data, pointer, value, realloc, stringEncoding);
  }

  @override
  void storeData(
    wasm.Memory memory,
    ByteData data,
    int pointer,
    ComponentValueData value,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalStringEncoding stringEncoding,
  ) {
    if (value.kind != kind) {
      throw StateError('Component canonical value expected ${kind.name} data.');
    }
    final index = _caseIndex(value);
    final layout = cases[index].layout;
    final associated = value.associatedValue;
    if (layout == null) {
      if (associated != null) {
        throw StateError(
          'Component canonical value ${cases[index].label} must not have '
          'payload.',
        );
      }
      _writeUnsigned(data, pointer, _discriminantByteLength, index);
      return;
    }

    final payload = associated;
    if (payload == null) {
      throw StateError(
        'Component canonical value ${cases[index].label} needs payload.',
      );
    }
    layout.validate('${kind.name}.${cases[index].label}', payload);
    _writeUnsigned(data, pointer, _discriminantByteLength, index);
    final payloadOffset = pointer + _size.payloadOffset;
    layout.storeData(
      memory,
      data,
      payloadOffset,
      payload,
      realloc,
      stringEncoding,
    );
  }

  @override
  void validate(String name, Object? value) {
    if (value is ComponentValueData && value.kind == kind) {
      final index = _caseIndex(value);
      final layout = cases[index].layout;
      final associated = value.associatedValue;
      if (layout == null && associated == null) {
        return;
      }
      if (layout != null && associated != null) {
        layout.validate('$name.${cases[index].label}', associated);
        return;
      }
    }
    throw StateError(
      'Component canonical value $name expected ${kind.name} data.',
    );
  }

  int _caseIndex(ComponentValueData value) {
    int? selectedIndex;

    void selectIndex(int index) {
      if (selectedIndex != null && selectedIndex != index) {
        throw StateError('Conflicting component ${kind.name} case selectors.');
      }
      selectedIndex = index;
    }

    final index = value.index;
    if (index != null) {
      if (index < 0 || index >= cases.length) {
        throw StateError('Invalid component variant case index: $index.');
      }
      selectIndex(index);
    }
    final label = value.label;
    if (label != null) {
      final index = cases.indexWhere((case_) => case_.label == label);
      if (index < 0) {
        throw StateError('Unknown component ${kind.name} case label: $label.');
      }
      selectIndex(index);
    }
    if (kind == ComponentValueDataKind.option && value.isSome != null) {
      selectIndex(value.isSome! ? 1 : 0);
    }
    if (kind == ComponentValueDataKind.result && value.isOk != null) {
      selectIndex(value.isOk! ? 0 : 1);
    }
    final resolvedIndex = selectedIndex;
    if (resolvedIndex != null) {
      return resolvedIndex;
    }
    throw StateError('Component canonical variant value needs a case.');
  }
}

_CanonicalValueLayout _primitiveLayout(ComponentPrimitiveValueType primitive) {
  if (primitive == ComponentPrimitiveValueType.string) {
    return const _StringLayout();
  }
  final size = CanonicalLayout.scalar(primitive);
  return _PrimitiveLayout(primitive, size.byteLength, size.alignment);
}

// Dart's JS backend cannot use ByteData.getInt64. Split into exact u32
// halves and apply the signed interpretation only after reconstruction.
Object _readI64(ByteData data, int offset, {required bool signed}) {
  final low = data.getUint32(offset, Endian.little);
  final high = signed
      ? data.getInt32(offset + 4, Endian.little)
      : data.getUint32(offset + 4, Endian.little);
  return componentInteger((BigInt.from(high) << 32) | BigInt.from(low));
}

Object _readPrimitive(
  ByteData data,
  int offset,
  ComponentPrimitiveValueType primitive,
) {
  return switch (primitive) {
    ComponentPrimitiveValueType.boolean => _readCanonicalBool(data, offset),
    ComponentPrimitiveValueType.s8 => data.getInt8(offset),
    ComponentPrimitiveValueType.u8 => data.getUint8(offset),
    ComponentPrimitiveValueType.s16 => data.getInt16(offset, Endian.little),
    ComponentPrimitiveValueType.u16 => data.getUint16(offset, Endian.little),
    ComponentPrimitiveValueType.s32 => data.getInt32(offset, Endian.little),
    ComponentPrimitiveValueType.u32 => data.getUint32(offset, Endian.little),
    ComponentPrimitiveValueType.errorContext => data.getUint32(
      offset,
      Endian.little,
    ),
    ComponentPrimitiveValueType.s64 => _readI64(data, offset, signed: true),
    ComponentPrimitiveValueType.u64 => _readI64(data, offset, signed: false),
    ComponentPrimitiveValueType.f32 => data.getFloat32(offset, Endian.little),
    ComponentPrimitiveValueType.f64 => data.getFloat64(offset, Endian.little),
    ComponentPrimitiveValueType.char => _readCanonicalChar(data, offset),
    ComponentPrimitiveValueType.string => throw StateError(
      'Unsupported canonical primitive read: ${primitive.name}.',
    ),
  };
}

void _writePrimitive(
  ByteData data,
  int offset,
  ComponentPrimitiveValueType primitive,
  Object? value,
) {
  switch (primitive) {
    case ComponentPrimitiveValueType.boolean:
      data.setUint8(offset, (value as bool) ? 1 : 0);
    case ComponentPrimitiveValueType.s8:
      data.setInt8(offset, value as int);
    case ComponentPrimitiveValueType.u8:
      data.setUint8(offset, value as int);
    case ComponentPrimitiveValueType.s16:
      data.setInt16(offset, value as int, Endian.little);
    case ComponentPrimitiveValueType.u16:
      data.setUint16(offset, value as int, Endian.little);
    case ComponentPrimitiveValueType.s32:
      data.setInt32(offset, value as int, Endian.little);
    case ComponentPrimitiveValueType.u32:
      data.setUint32(offset, value as int, Endian.little);
    case ComponentPrimitiveValueType.errorContext:
      data.setUint32(offset, value as int, Endian.little);
    case ComponentPrimitiveValueType.s64:
    case ComponentPrimitiveValueType.u64:
      final bits = value is BigInt ? value : BigInt.from(value as int);
      data.setUint32(offset, bits.toUnsigned(32).toInt(), Endian.little);
      data.setUint32(
        offset + 4,
        (bits >> 32).toUnsigned(32).toInt(),
        Endian.little,
      );
    case ComponentPrimitiveValueType.f32:
      data.setFloat32(offset, (value as num).toDouble(), Endian.little);
    case ComponentPrimitiveValueType.f64:
      data.setFloat64(offset, (value as num).toDouble(), Endian.little);
    case ComponentPrimitiveValueType.char:
      final scalar = singleComponentUnicodeScalar(value);
      if (scalar == null) {
        throw StateError(
          'Component canonical value expected Unicode scalar char.',
        );
      }
      data.setUint32(offset, scalar, Endian.little);
    case ComponentPrimitiveValueType.string:
      throw StateError(
        'Unsupported canonical primitive write: ${primitive.name}.',
      );
  }
}

ComponentValueData _primitiveData(
  ComponentPrimitiveValueType primitive,
  Object? value,
  Uint8List rawBytes,
) {
  switch (primitive) {
    case ComponentPrimitiveValueType.boolean:
      return ComponentValueData(
        kind: ComponentValueDataKind.boolean,
        rawBytes: rawBytes,
        boolean: value as bool,
      );
    case ComponentPrimitiveValueType.s8:
    case ComponentPrimitiveValueType.u8:
    case ComponentPrimitiveValueType.s16:
    case ComponentPrimitiveValueType.u16:
    case ComponentPrimitiveValueType.s32:
    case ComponentPrimitiveValueType.u32:
    case ComponentPrimitiveValueType.s64:
    case ComponentPrimitiveValueType.u64:
    case ComponentPrimitiveValueType.errorContext:
      return ComponentValueData(
        kind: ComponentValueDataKind.integer,
        rawBytes: rawBytes,
        integer: value,
      );
    case ComponentPrimitiveValueType.f32:
    case ComponentPrimitiveValueType.f64:
      return ComponentValueData(
        kind: ComponentValueDataKind.floatingPoint,
        rawBytes: rawBytes,
        floatingPoint: (value as num).toDouble(),
      );
    case ComponentPrimitiveValueType.char:
      return ComponentValueData(
        kind: ComponentValueDataKind.string,
        rawBytes: rawBytes,
        string: value as String,
      );
    case ComponentPrimitiveValueType.string:
      throw StateError(
        'Unsupported canonical primitive data: ${primitive.name}.',
      );
  }
}

Object? _primitiveValueFromData(
  ComponentPrimitiveValueType primitive,
  ComponentValueData value,
) {
  switch (primitive) {
    case ComponentPrimitiveValueType.boolean:
      if (value.kind == ComponentValueDataKind.boolean &&
          value.boolean != null) {
        return value.boolean;
      }
    case ComponentPrimitiveValueType.s8:
    case ComponentPrimitiveValueType.u8:
    case ComponentPrimitiveValueType.s16:
    case ComponentPrimitiveValueType.u16:
    case ComponentPrimitiveValueType.s32:
    case ComponentPrimitiveValueType.u32:
    case ComponentPrimitiveValueType.s64:
    case ComponentPrimitiveValueType.u64:
    case ComponentPrimitiveValueType.errorContext:
      if (value.kind == ComponentValueDataKind.integer &&
          (value.integer is int || value.integer is BigInt)) {
        return value.integer;
      }
    case ComponentPrimitiveValueType.f32:
    case ComponentPrimitiveValueType.f64:
      if (value.kind == ComponentValueDataKind.floatingPoint &&
          value.floatingPoint != null) {
        return value.floatingPoint;
      }
    case ComponentPrimitiveValueType.char:
      if (value.kind == ComponentValueDataKind.string && value.string != null) {
        return value.string;
      }
    case ComponentPrimitiveValueType.string:
      break;
  }
  throw StateError(
    'Component canonical value data does not match ${primitive.name}.',
  );
}

Object? _primitiveValue(ComponentPrimitiveValueType primitive, Object? value) {
  final candidate = value is ComponentValueData
      ? _primitiveValueFromData(primitive, value)
      : value;
  if (_primitiveValueMatches(primitive, candidate)) {
    return candidate;
  }
  throw StateError('Component canonical value expected ${primitive.name}.');
}

bool _primitiveValueMatches(
  ComponentPrimitiveValueType primitive,
  Object? value,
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

bool _readCanonicalBool(ByteData data, int offset) {
  final value = data.getUint8(offset);
  if (value == 0) {
    return false;
  }
  return true;
}

String _readCanonicalChar(ByteData data, int offset) {
  final value = data.getUint32(offset, Endian.little);
  if (isComponentUnicodeScalar(value)) {
    return String.fromCharCode(value);
  }
  throw StateError('Canonical char memory value is not a Unicode scalar.');
}

int _readUnsigned(ByteData data, int pointer, int byteLength) {
  return switch (byteLength) {
    1 => data.getUint8(pointer),
    2 => data.getUint16(pointer, Endian.little),
    4 => data.getUint32(pointer, Endian.little),
    _ => throw StateError('Unsupported unsigned integer width: $byteLength.'),
  };
}

void _writeUnsigned(ByteData data, int pointer, int byteLength, int value) {
  switch (byteLength) {
    case 1:
      data.setUint8(pointer, value);
    case 2:
      data.setUint16(pointer, value, Endian.little);
    case 4:
      data.setUint32(pointer, value, Endian.little);
    default:
      throw StateError('Unsupported unsigned integer width: $byteLength.');
  }
}

void _checkMemoryRange(
  Uint8List bytes,
  int pointer,
  int byteLength,
  int alignment,
) {
  RangeError.checkNotNegative(pointer, 'pointer');
  if (alignment > 1 && pointer % alignment != 0) {
    throw ComponentUnalignedPointer(alignment);
  }
  if (pointer > bytes.length || byteLength > bytes.length - pointer) {
    throw RangeError.range(
      pointer + byteLength,
      0,
      bytes.length,
      'pointer + byteLength',
    );
  }
}

void _checkDataRange(
  ByteData data,
  int pointer,
  int byteLength,
  int alignment,
) {
  if (alignment > 1 && pointer % alignment != 0) {
    throw ComponentMemoryAlignmentException(alignment);
  }
  if (pointer < 0) {
    throw ComponentMemoryBoundsException(
      pointer,
      data.lengthInBytes,
      'pointer',
    );
  }
  if (pointer > data.lengthInBytes ||
      byteLength > data.lengthInBytes - pointer) {
    throw ComponentMemoryBoundsException(
      pointer + byteLength,
      data.lengthInBytes,
      'pointer + byteLength',
    );
  }
}

void _checkU32(int value, String name) {
  RangeError.checkValueInInterval(value, 0, 0xffffffff, name);
}

ComponentCanonicalRealloc _requireRealloc(
  ComponentCanonicalRealloc? realloc,
  String name,
) {
  if (realloc != null) {
    return realloc;
  }
  throw UnsupportedError(
    'Component canonical value $name requires a realloc callback.',
  );
}

Uint8List _copyRawBytes(Uint8List bytes, int pointer, int byteLength) {
  return Uint8List(byteLength)..setRange(0, byteLength, bytes, pointer);
}
