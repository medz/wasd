part of 'model.dart';

/// Canonical ABI alignment and element size. Shared by the type validator and
/// memory codecs, which may use different pointer widths.
final class CanonicalLayout {
  /// Describes a contiguous value in guest memory.
  const CanonicalLayout(
    this.byteLength,
    this.alignment, [
    this.payloadOffset = 0,
  ]);
  const CanonicalLayout._word(int width) : this(width, width);

  /// Size including trailing padding, in bytes.
  final int byteLength;

  /// Required address alignment, in bytes.
  final int alignment;

  /// Offset of a variant payload after the discriminant.
  final int payloadOffset;

  /// Rounds an offset up to the next aligned position.
  static int align(int offset, int alignment) =>
      ((offset + alignment - 1) ~/ alignment) * alignment;

  /// Number of bytes in a variant or enum discriminant.
  static int tagWidth(int cases) => cases <= 256
      ? 1
      : cases <= 65536
      ? 2
      : 4;

  /// Number of bytes in a flags bitset.
  static int flagsWidth(int labels) => labels <= 8
      ? 1
      : labels <= 16
      ? 2
      : 4;

  /// Layout of a primitive in a 64-bit address space.
  static CanonicalLayout scalar(ComponentPrimitiveValueType type) =>
      switch (type) {
        ComponentPrimitiveValueType.boolean ||
        ComponentPrimitiveValueType.s8 ||
        ComponentPrimitiveValueType.u8 => const CanonicalLayout._word(1),
        ComponentPrimitiveValueType.s16 ||
        ComponentPrimitiveValueType.u16 => const CanonicalLayout._word(2),
        ComponentPrimitiveValueType.s64 ||
        ComponentPrimitiveValueType.u64 ||
        ComponentPrimitiveValueType.f64 => const CanonicalLayout._word(8),
        ComponentPrimitiveValueType.string => const CanonicalLayout(16, 8),
        _ => const CanonicalLayout._word(4),
      };

  /// Computes field padding and the total layout of a record or tuple.
  factory CanonicalLayout.record(Iterable<CanonicalLayout> fields) {
    var alignment = 1;
    var end = 0;
    for (final field in fields) {
      if (alignment < field.alignment) alignment = field.alignment;
      end = align(end, field.alignment) + field.byteLength;
    }
    return CanonicalLayout(align(end, alignment), alignment);
  }

  /// Fits the discriminant and the largest possible payload.
  factory CanonicalLayout.variant(int count, Iterable<CanonicalLayout?> cases) {
    final tag = tagWidth(count);
    var alignment = tag;
    var size = 0;
    for (final payload in cases) {
      if (payload == null) continue;
      if (payload.alignment > alignment) alignment = payload.alignment;
      if (payload.byteLength > size) size = payload.byteLength;
    }
    final offset = align(tag, alignment);
    return CanonicalLayout(align(offset + size, alignment), alignment, offset);
  }
}

// References in a component type point to earlier definitions. Compute each
// layout and its transitive properties once, before another scope can alias it.
final class _ValueTypes {
  static const _empty = CanonicalLayout(0, 1);
  static const _handle = CanonicalLayout._word(4);
  static const _indirect = CanonicalLayout(16, 8);
  static const maxSize = 1 << 28;
  final _values =
      Map<
        ComponentDefinedValueType,
        (CanonicalLayout, _ValueProperties)
      >.identity();

  final _resourceTypes = Set<ComponentTypeDefinition>.identity();

  void markResource(ComponentTypeDefinition type) => _resourceTypes.add(type);

  bool hasResource(ComponentTypeDefinition type) => switch (type.kind) {
    ComponentTypeKind.resource => true,
    ComponentTypeKind.definedValue => of(type.definedValue).hasResource,
    _ => _resourceTypes.contains(type),
  };

  _ValueProperties properties(
    ComponentValueType? value,
    List<ComponentTypeDefinition> definitions, [
    ComponentTypeScope? scope,
  ]) {
    final primitive = value?.primitive;
    if (primitive != null) return _ValueProperties.primitive(primitive);
    final index = value?.typeIndex;
    final definition = scope == null
        ? _entryAt(definitions, index)
        : scope.definitionAt(index);
    return of(definition?.definedValue);
  }

  _ValueProperties of(ComponentDefinedValueType? type) =>
      _values[type]?.$2 ?? _ValueProperties.none;

  CanonicalLayout define(
    ComponentDefinedValueType type,
    List<ComponentTypeDefinition> definitions,
  ) {
    var flags = _ValueProperties.none;

    CanonicalLayout include(CanonicalLayout size, _ValueProperties properties) {
      flags |= properties;
      return size;
    }

    CanonicalLayout layout(ComponentValueType value) {
      final primitive = value.primitive;
      if (primitive != null) {
        return include(
          CanonicalLayout.scalar(primitive),
          _ValueProperties.primitive(primitive),
        );
      }
      final child = _entryAt(definitions, value.typeIndex)?.definedValue;
      final info = _values[child];
      return info == null ? _empty : include(info.$1, info.$2);
    }

    CanonicalLayout? payload(ComponentValueType? value) =>
        value == null ? null : layout(value);
    final size = switch (type.kind) {
      ComponentDefinedValueTypeKind.primitive => include(
        CanonicalLayout.scalar(type.primitive!),
        _ValueProperties.primitive(type.primitive),
      ),
      ComponentDefinedValueTypeKind.record => CanonicalLayout.record(
        type.fields.map((f) => layout(f.type)),
      ),
      ComponentDefinedValueTypeKind.tuple => CanonicalLayout.record(
        type.types.map(layout),
      ),
      ComponentDefinedValueTypeKind.variant => CanonicalLayout.variant(
        type.cases.length,
        type.cases.map((c) => payload(c.type)),
      ),
      ComponentDefinedValueTypeKind.enumeration => CanonicalLayout._word(
        CanonicalLayout.tagWidth(type.labels.length),
      ),
      ComponentDefinedValueTypeKind.flags => CanonicalLayout._word(
        CanonicalLayout.flagsWidth(type.labels.length),
      ),
      ComponentDefinedValueTypeKind.option => CanonicalLayout.variant(2, [
        payload(type.elementType),
      ]),
      ComponentDefinedValueTypeKind.result => CanonicalLayout.variant(2, [
        payload(type.okType),
        payload(type.errorType),
      ]),
      ComponentDefinedValueTypeKind.fixedList => _fixed(
        layout(type.elementType!),
        type.fixedLength!,
      ),
      ComponentDefinedValueTypeKind.list => include(
        _indirect,
        _ValueProperties.dynamicData |
            properties(type.elementType, definitions),
      ),
      ComponentDefinedValueTypeKind.map => include(
        _indirect,
        _ValueProperties.dynamicData |
            properties(type.keyType, definitions) |
            properties(type.valueType, definitions),
      ),
      ComponentDefinedValueTypeKind.own => include(
        _handle,
        _ValueProperties.own,
      ),
      ComponentDefinedValueTypeKind.borrow => include(
        _handle,
        _ValueProperties.borrow,
      ),
      // Only the handle is stored inline. Its payload has separate storage.
      ComponentDefinedValueTypeKind.stream ||
      ComponentDefinedValueTypeKind.future => include(
        _handle,
        _ValueProperties.endpoint |
            properties(type.elementType, definitions).resources,
      ),
    };
    _values[type] = (size.byteLength < maxSize ? size : _empty, flags);
    return size;
  }

  CanonicalLayout _fixed(CanonicalLayout element, int count) {
    final width = element.byteLength;
    final oversized = width != 0 && count > (maxSize - 1) ~/ width;
    return CanonicalLayout(
      oversized ? maxSize : width * count,
      element.alignment,
    );
  }
}

extension type const _ValueProperties._(int _bits) {
  static const none = _ValueProperties._(0);
  static const borrow = _ValueProperties._(1);
  static const own = _ValueProperties._(2);
  static const endpoint = _ValueProperties._(4);
  static const dynamicData = _ValueProperties._(8);
  static const error = _ValueProperties._(16);

  static _ValueProperties primitive(ComponentPrimitiveValueType? type) =>
      switch (type) {
        ComponentPrimitiveValueType.string => dynamicData,
        ComponentPrimitiveValueType.errorContext => error,
        _ => none,
      };

  _ValueProperties operator |(_ValueProperties other) =>
      _ValueProperties._(_bits | other._bits);
  _ValueProperties get resources =>
      _ValueProperties._(_bits & (borrow._bits | own._bits));
  bool get hasBorrow => _bits & borrow._bits != 0;
  bool get hasResource => resources._bits != 0;
  bool get hasEndpoint => _bits & endpoint._bits != 0;
  bool get requiresMemory => _bits & dynamicData._bits != 0;
  bool get hasHandle => hasResource || hasEndpoint || _bits & error._bits != 0;
}
