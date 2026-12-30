import 'dart:typed_data';

import '../../component/model.dart';

/// Wraps a successful result.
ComponentValueData ok([ComponentValueData? value]) {
  return result(true, value);
}

/// Encodes a successful operation without a payload.
ComponentValueData unitOk() => ok();

/// Encodes a failure without a payload.
ComponentValueData unitError() => result(false, null);

/// Encodes the result discriminant and payload.
ComponentValueData result(bool isOk, ComponentValueData? value) {
  return ComponentValueData(
    kind: ComponentValueDataKind.result,
    rawBytes: Uint8List(0),
    index: isOk ? 0 : 1,
    label: isOk ? 'ok' : 'error',
    isOk: isOk,
    associatedValue: value,
  );
}

/// Encodes a present option.
ComponentValueData some(ComponentValueData value) {
  return ComponentValueData(
    kind: ComponentValueDataKind.option,
    rawBytes: Uint8List(0),
    index: 1,
    label: 'some',
    isSome: true,
    associatedValue: value,
  );
}

/// Encodes an absent option.
ComponentValueData none() {
  return ComponentValueData(
    kind: ComponentValueDataKind.option,
    rawBytes: Uint8List(0),
    index: 0,
    label: 'none',
    isSome: false,
  );
}

/// Encodes a case by its label and canonical index.
ComponentValueData variant(
  String label,
  int index, [
  ComponentValueData? associatedValue,
]) {
  return ComponentValueData(
    kind: ComponentValueDataKind.variant,
    rawBytes: Uint8List(0),
    index: index,
    label: label,
    associatedValue: associatedValue,
  );
}

/// Encodes list elements in order.
ComponentValueData list(List<ComponentValueData> items) {
  return ComponentValueData(
    kind: ComponentValueDataKind.list,
    rawBytes: Uint8List(0),
    items: List<ComponentValueData>.unmodifiable(items),
  );
}

/// Encodes tuple elements in order.
ComponentValueData tuple(List<ComponentValueData> items) {
  return ComponentValueData(
    kind: ComponentValueDataKind.tuple,
    rawBytes: Uint8List(0),
    items: List<ComponentValueData>.unmodifiable(items),
  );
}

/// Encodes fields in declaration order.
ComponentValueData record(List<ComponentValueData> items) {
  return ComponentValueData(
    kind: ComponentValueDataKind.record,
    rawBytes: Uint8List(0),
    items: List<ComponentValueData>.unmodifiable(items),
  );
}

/// Encodes a WIT string.
ComponentValueData stringData(String value) {
  return ComponentValueData(
    kind: ComponentValueDataKind.string,
    rawBytes: Uint8List(0),
    string: value,
  );
}

/// Encodes an integer or resource index.
ComponentValueData integerData(Object value) {
  return ComponentValueData(
    kind: ComponentValueDataKind.integer,
    rawBytes: Uint8List(0),
    integer: value,
  );
}

/// Encodes a list of bytes.
ComponentValueData u8ListData(List<int> bytes) {
  return list(<ComponentValueData>[
    for (final byte in bytes) integerData(byte),
  ]);
}

/// Checks the list tag before reading elements.
ComponentValueData listData(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.list) {
    throw StateError('Expected list value.');
  }
  return value;
}

/// Checks the tuple tag before reading elements.
ComponentValueData tupleData(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.tuple) {
    throw StateError('Expected tuple value.');
  }
  return value;
}

/// Checks the variant tag before reading its case.
ComponentValueData variantData(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.variant) {
    throw StateError('Expected variant value.');
  }
  return value;
}

/// Checks the option tag before reading its payload.
ComponentValueData optionData(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.option) {
    throw StateError('Expected option value.');
  }
  return value;
}

/// Checks the result tag before reading its payload.
ComponentValueData resultData(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.result) {
    throw StateError('Expected result value.');
  }
  return value;
}

/// Reads the discriminant of an option.
bool optionIsSome(ComponentValueData value) {
  return value.isSome ??
      (value.label != null ? value.label == 'some' : value.index == 1);
}

/// Reads the discriminant of a result.
bool resultIsOk(ComponentValueData value) {
  return value.isOk ??
      (value.label != null ? value.label == 'ok' : value.index == 0);
}

/// Maps a canonical index to its declared case.
String caseLabel(List<String> cases, int? index) {
  if (index == null || index < 0 || index >= cases.length) {
    throw StateError('Unknown WIT variant case index: $index.');
  }
  return cases[index];
}

/// Unwraps a string supplied directly or through a WIT value.
String? stringFromData(Object? value) {
  return switch (value) {
    String() => value,
    ComponentValueData(kind: ComponentValueDataKind.string) => value.string,
    _ => null,
  };
}

/// Reads a list of byte values.
List<int> u8ListFromData(Object? value) {
  final list = listData(value);
  return <int>[
    for (final item in list.items)
      if (item.kind == ComponentValueDataKind.integer)
        u8(item.integer)
      else
        throw StateError('Expected u8 field value item.'),
  ];
}

/// Reads an unsigned byte.
int u8(Object? value) {
  return switch (value) {
    int() when value >= 0 && value <= 0xff => value,
    BigInt() when value >= BigInt.zero && value <= BigInt.from(0xff) =>
      value.toInt(),
    ComponentValueData(kind: ComponentValueDataKind.integer) => u8(
      value.integer,
    ),
    _ => throw StateError('Expected u8 value, got $value.'),
  };
}

/// Reads an unsigned 16-bit integer.
int u16(Object? value) {
  return switch (value) {
    int() when value >= 0 && value <= 0xffff => value,
    BigInt() when value >= BigInt.zero && value <= BigInt.from(0xffff) =>
      value.toInt(),
    ComponentValueData(kind: ComponentValueDataKind.integer) => u16(
      value.integer,
    ),
    _ => throw StateError('Expected u16 value, got $value.'),
  };
}

/// Reads an unsigned 64-bit integer without narrowing.
BigInt u64(Object? value) {
  return switch (value) {
    int() when value >= 0 => BigInt.from(value),
    BigInt() when !value.isNegative && value.bitLength <= 64 => value,
    ComponentValueData(kind: ComponentValueDataKind.integer) => u64(
      value.integer,
    ),
    _ => throw StateError('Expected u64 value, got $value.'),
  };
}

/// Reads a resource index without truncating it.
int handle(Object? value) => u32(value);

/// Reads an unsigned 32-bit integer.
int u32(Object? value) {
  return switch (value) {
    int() when value >= 0 && value <= _maxU32 => value,
    BigInt() when value >= BigInt.zero && value <= BigInt.from(_maxU32) =>
      value.toInt(),
    ComponentValueData(kind: ComponentValueDataKind.integer) => u32(
      value.integer,
    ),
    _ => throw StateError('Expected u32 value, got $value.'),
  };
}

const int _maxU32 = 0xffffffff;

/// Encodes a boolean.
ComponentValueData booleanData(bool value) => ComponentValueData(
  kind: ComponentValueDataKind.boolean,
  rawBytes: Uint8List(0),
  boolean: value,
);

/// Encodes an enumeration with its canonical index.
ComponentValueData enumData(String label, int index) => ComponentValueData(
  kind: ComponentValueDataKind.enumeration,
  rawBytes: Uint8List(0),
  index: index,
  label: label,
);
