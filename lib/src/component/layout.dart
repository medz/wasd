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
  static CanonicalLayout scalar(WasmComponentPrimitiveValueType type) =>
      switch (type) {
        WasmComponentPrimitiveValueType.boolean ||
        WasmComponentPrimitiveValueType.s8 ||
        WasmComponentPrimitiveValueType.u8 => const CanonicalLayout._word(1),
        WasmComponentPrimitiveValueType.s16 ||
        WasmComponentPrimitiveValueType.u16 => const CanonicalLayout._word(2),
        WasmComponentPrimitiveValueType.s64 ||
        WasmComponentPrimitiveValueType.u64 ||
        WasmComponentPrimitiveValueType.f64 => const CanonicalLayout._word(8),
        WasmComponentPrimitiveValueType.string => const CanonicalLayout(16, 8),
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

// Definition order guarantees every valid child has an earlier layout. Keep
// the defining identity across nested scopes and never expand fixed lists.
final class _ElementSizes {
  static const _empty = CanonicalLayout(0, 1);
  static const _indirect = CanonicalLayout(16, 8);
  static const maxSize = 1 << 28;
  final _layouts =
      Map<WasmComponentDefinedValueType, CanonicalLayout>.identity();

  CanonicalLayout define(
    WasmComponentDefinedValueType type,
    List<WasmComponentTypeDefinition> definitions,
  ) {
    CanonicalLayout layout(WasmComponentValueType value) {
      final primitive = value.primitive;
      if (primitive != null) return CanonicalLayout.scalar(primitive);
      final child = _entryAt(definitions, value.typeIndex)?.definedValue;
      return _layouts[child] ?? _empty;
    }

    CanonicalLayout? payload(WasmComponentValueType? value) =>
        value == null ? null : layout(value);
    final size = switch (type.kind) {
      WasmComponentDefinedValueTypeKind.primitive => CanonicalLayout.scalar(
        type.primitive!,
      ),
      WasmComponentDefinedValueTypeKind.record => CanonicalLayout.record(
        type.fields.map((f) => layout(f.type)),
      ),
      WasmComponentDefinedValueTypeKind.tuple => CanonicalLayout.record(
        type.types.map(layout),
      ),
      WasmComponentDefinedValueTypeKind.variant => CanonicalLayout.variant(
        type.cases.length,
        type.cases.map((c) => payload(c.type)),
      ),
      WasmComponentDefinedValueTypeKind.enumeration => CanonicalLayout._word(
        CanonicalLayout.tagWidth(type.labels.length),
      ),
      WasmComponentDefinedValueTypeKind.flags => CanonicalLayout._word(
        CanonicalLayout.flagsWidth(type.labels.length),
      ),
      WasmComponentDefinedValueTypeKind.option => CanonicalLayout.variant(2, [
        payload(type.elementType),
      ]),
      WasmComponentDefinedValueTypeKind.result => CanonicalLayout.variant(2, [
        payload(type.okType),
        payload(type.errorType),
      ]),
      WasmComponentDefinedValueTypeKind.fixedList => _fixed(
        layout(type.elementType!),
        type.fixedLength!,
      ),
      WasmComponentDefinedValueTypeKind.list ||
      WasmComponentDefinedValueTypeKind.map => _indirect,
      WasmComponentDefinedValueTypeKind.own ||
      WasmComponentDefinedValueTypeKind.borrow ||
      WasmComponentDefinedValueTypeKind.stream ||
      WasmComponentDefinedValueTypeKind.future => const CanonicalLayout._word(
        4,
      ),
    };
    _layouts[type] = size.byteLength < maxSize ? size : _empty;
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
