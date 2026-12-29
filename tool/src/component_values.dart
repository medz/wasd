part of '../component_spec_runner.dart';

// wasm-tools emits Core floats as bit patterns and maps as lists of pairs.
// Decode against the declared type at every level, including outer aliases.
final class _ScriptValues {
  _ScriptValues(this.context);

  final WasmComponentFunctionTypeContext context;
  static final _decimal = RegExp(r'^(0|-?[1-9][0-9]*)$');
  static final _empty = Uint8List(0);

  Object decode(Object? raw, WasmComponentValueType type) =>
      _decode(raw, type, context.typeScope);

  Object _decode(
    Object? raw,
    WasmComponentValueType type,
    WasmComponentTypeScope? scope,
  ) {
    if (raw is! Map || !raw.containsKey('value')) {
      throw const FormatException('Expected a Component value.');
    }
    _checkFields(raw, const {'type', 'value'});
    final index = type.typeIndex;
    final ref = scope?.definitionContextAt(index);
    final definition =
        ref?.definition ??
        (scope == null &&
                index != null &&
                index >= 0 &&
                index < context.typeDefinitions.length
            ? context.typeDefinitions[index]
            : null);
    final defined = definition?.definedValue;
    final primitive = type.primitive ?? defined?.primitive;
    final name = switch (primitive) {
      WasmComponentPrimitiveValueType.boolean => 'bool',
      WasmComponentPrimitiveValueType.errorContext => throw UnsupportedError(
        'Unsupported Component scalar type.',
      ),
      null => switch (defined?.kind) {
        WasmComponentDefinedValueTypeKind.map ||
        WasmComponentDefinedValueTypeKind.fixedList => 'list',
        WasmComponentDefinedValueTypeKind.enumeration => 'enum',
        null => throw UnsupportedError('Unsupported Component value type.'),
        final kind => kind.name,
      },
      _ => primitive.name,
    };
    if (raw['type'] != name) {
      throw const FormatException(
        'Component value type does not match export signature.',
      );
    }
    final value = raw['value'];
    if (primitive != null) return _scalar(name, value);
    final t = defined!;
    Never invalid() => throw FormatException('Invalid $name value.');
    WasmComponentValueData item(Object? input, WasmComponentValueType field) {
      final result = _decode(input, field, ref?.typeScope ?? scope);
      return switch (result) {
        WasmComponentValueData() => result,
        bool() => WasmComponentValueData(
          kind: WasmComponentValueDataKind.boolean,
          rawBytes: _empty,
          boolean: result,
        ),
        String() => WasmComponentValueData(
          kind: WasmComponentValueDataKind.string,
          rawBytes: _empty,
          string: result,
        ),
        double() => WasmComponentValueData(
          kind: WasmComponentValueDataKind.floatingPoint,
          rawBytes: _empty,
          floatingPoint: result,
        ),
        _ => WasmComponentValueData(
          kind: WasmComponentValueDataKind.integer,
          rawBytes: _empty,
          integer: result,
        ),
      };
    }

    WasmComponentValueData tuple(
      Object? fields,
      List<WasmComponentValueType> types,
    ) {
      if (fields is! List || fields.length != types.length) invalid();
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.tuple,
        rawBytes: _empty,
        items: [
          for (var i = 0; i < types.length; i++) item(fields[i], types[i]),
        ],
      );
    }

    WasmComponentValueData? payload(
      Object? input,
      WasmComponentValueType? type,
    ) {
      if (type != null) return item(input, type);
      if (input != null) invalid();
      return null;
    }

    switch (t.kind) {
      case WasmComponentDefinedValueTypeKind.flags:
        if (value is! List ||
            value.any((e) => !t.labels.contains(e)) ||
            value.toSet().length != value.length) {
          invalid();
        }
        return WasmComponentValueData(
          kind: WasmComponentValueDataKind.flags,
          rawBytes: _empty,
          labels: value.cast<String>(),
        );
      case WasmComponentDefinedValueTypeKind.list:
      case WasmComponentDefinedValueTypeKind.fixedList:
        if (value is! List ||
            t.fixedLength != null && value.length != t.fixedLength) {
          invalid();
        }
        return WasmComponentValueData(
          kind: t.fixedLength == null
              ? WasmComponentValueDataKind.list
              : WasmComponentValueDataKind.fixedList,
          rawBytes: _empty,
          items: [for (final e in value) item(e, t.elementType!)],
        );
      case WasmComponentDefinedValueTypeKind.map:
        if (value is! List) invalid();
        final types = [t.keyType!, t.valueType!];
        final entries = <WasmComponentValueData>[];
        for (final e in value) {
          if (e is! Map || e['type'] != 'tuple') invalid();
          _checkFields(e, const {'type', 'value'});
          entries.add(tuple(e['value'], types));
        }
        return WasmComponentValueData(
          kind: WasmComponentValueDataKind.map,
          rawBytes: _empty,
          items: entries,
        );
      case WasmComponentDefinedValueTypeKind.tuple:
        return tuple(value, t.types);
      case WasmComponentDefinedValueTypeKind.record:
        if (value is! List || value.length != t.fields.length) invalid();
        final fields = <WasmComponentValueData>[];
        for (final field in t.fields) {
          final entry = value[fields.length];
          if (entry is! List ||
              entry.length != 2 ||
              entry.first != field.label) {
            invalid();
          }
          fields.add(item(entry.last, field.type));
        }
        return WasmComponentValueData(
          kind: WasmComponentValueDataKind.record,
          rawBytes: _empty,
          items: fields,
        );
      case WasmComponentDefinedValueTypeKind.option:
        return WasmComponentValueData(
          kind: WasmComponentValueDataKind.option,
          rawBytes: _empty,
          isSome: value != null,
          index: value == null ? 0 : 1,
          associatedValue: value == null ? null : item(value, t.elementType!),
        );
      case WasmComponentDefinedValueTypeKind.result:
        if (value is! Map || value.length != 1) invalid();
        _checkFields(value, const {'Ok', 'Err'});
        final ok = value.containsKey('Ok');
        return WasmComponentValueData(
          kind: WasmComponentValueDataKind.result,
          rawBytes: _empty,
          isOk: ok,
          index: ok ? 0 : 1,
          associatedValue: payload(
            value.values.single,
            ok ? t.okType : t.errorType,
          ),
        );
      case WasmComponentDefinedValueTypeKind.enumeration:
        if (value is! String || !t.labels.contains(value)) invalid();
        return WasmComponentValueData(
          kind: WasmComponentValueDataKind.enumeration,
          rawBytes: _empty,
          index: t.labels.indexOf(value),
          label: value,
        );
      case WasmComponentDefinedValueTypeKind.variant:
        if (value is! Map) invalid();
        _checkFields(value, const {'case', 'payload'});
        final tag = t.cases.indexWhere((e) => e.label == value['case']);
        if (tag < 0) invalid();
        final selected = t.cases[tag];
        return WasmComponentValueData(
          kind: WasmComponentValueDataKind.variant,
          rawBytes: _empty,
          index: tag,
          label: selected.label,
          associatedValue: payload(value['payload'], selected.type),
        );
      default:
        throw UnsupportedError('Unsupported Component value type: $name.');
    }
  }

  Object _scalar(String name, Object? value) {
    Never invalid() => throw FormatException('Invalid $name value.');
    if (name == 'char') {
      return singleWASIComponentUnicodeScalar(value) != null
          ? value as String
          : invalid();
    }
    if (name == 'string') return value is String ? value : invalid();
    if (name == 'bool') return value is bool ? value : invalid();
    if (value is! String || !_decimal.hasMatch(value)) invalid();
    final bits = int.parse(name.substring(1));
    final integer = BigInt.parse(value);
    if ((name.startsWith('s')
            ? integer.toSigned(bits)
            : integer.toUnsigned(bits)) !=
        integer) {
      invalid();
    }
    if (name == 'f32') {
      return (ByteData(4)..setUint32(0, integer.toInt())).getFloat32(0);
    }
    if (name == 'f64') {
      return (ByteData(
        8,
      )..setInt64(0, integer.toSigned(64).toInt())).getFloat64(0);
    }
    return integer.isValidInt ? integer.toInt() : integer;
  }
}

bool _sameValue(Object? expected, Object? actual) {
  if (expected is WasmComponentValueData) {
    if (actual is! WasmComponentValueData ||
        actual.kind != expected.kind ||
        actual.runtimeItems != null ||
        actual.associatedPayload != null) {
      return false;
    }
    if (expected.kind == WasmComponentValueDataKind.flags) {
      final labels = actual.labels.toSet();
      return labels.length == actual.labels.length &&
          labels.length == expected.labels.length &&
          expected.labels.every(labels.contains);
    }
    if (actual.items.length != expected.items.length) return false;
    for (var i = 0; i < expected.items.length; i++) {
      if (!_sameValue(expected.items[i], actual.items[i])) return false;
    }
    return expected.boolean == actual.boolean &&
        expected.string == actual.string &&
        _sameValue(expected.integer, actual.integer) &&
        _sameValue(expected.floatingPoint, actual.floatingPoint) &&
        expected.index == actual.index &&
        _sameValue(expected.associatedValue, actual.associatedValue);
  }
  if (expected is BigInt || expected is int) {
    if (actual is! BigInt && actual is! int) return false;
    return (expected is int ? BigInt.from(expected) : expected) ==
        (actual is int ? BigInt.from(actual) : actual);
  }
  if (expected is double) {
    if (actual is! double) return false;
    final bytes = ByteData(16)
      ..setFloat64(0, expected)
      ..setFloat64(8, actual);
    return bytes.getInt64(0) == bytes.getInt64(8);
  }
  return expected == actual;
}

Object? _reportValue(Object? value) => switch (value) {
  BigInt() => value.toString(),
  double() when !value.isFinite => value.toString(),
  WasmComponentValueData(kind: WasmComponentValueDataKind.flags) =>
    value.labels,
  WasmComponentValueData() => {
    'type': value.kind.name,
    if (value.index != null) 'index': value.index,
    if (value.items.isNotEmpty) 'items': value.items.map(_reportValue).toList(),
    'value': _reportValue(
      value.boolean ??
          value.integer ??
          value.floatingPoint ??
          value.string ??
          value.payload,
    ),
  },
  _ => value,
};
