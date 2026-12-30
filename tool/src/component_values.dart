part of '../component_spec_runner.dart';

// wasm-tools emits Core floats as bit patterns and maps as lists of pairs.
// Decode against the declared type at every level, including outer aliases.
final class _ScriptValues {
  _ScriptValues(this.context);

  final ComponentFunctionTypeContext context;
  static final _decimal = RegExp(r'^(0|-?[1-9][0-9]*)$');
  static final _empty = Uint8List(0);

  Object decode(Object? raw, ComponentValueType type) =>
      _decode(raw, type, context.typeScope);

  Object _decode(
    Object? raw,
    ComponentValueType type,
    ComponentTypeScope? scope,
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
      ComponentPrimitiveValueType.boolean => 'bool',
      ComponentPrimitiveValueType.errorContext => throw UnsupportedError(
        'Unsupported Component scalar type.',
      ),
      null => switch (defined?.kind) {
        ComponentDefinedValueTypeKind.map ||
        ComponentDefinedValueTypeKind.fixedList => 'list',
        ComponentDefinedValueTypeKind.enumeration => 'enum',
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
    ComponentValueData item(Object? input, ComponentValueType field) {
      final result = _decode(input, field, ref?.typeScope ?? scope);
      return switch (result) {
        ComponentValueData() => result,
        bool() => ComponentValueData(
          kind: ComponentValueDataKind.boolean,
          rawBytes: _empty,
          boolean: result,
        ),
        String() => ComponentValueData(
          kind: ComponentValueDataKind.string,
          rawBytes: _empty,
          string: result,
        ),
        double() => ComponentValueData(
          kind: ComponentValueDataKind.floatingPoint,
          rawBytes: _empty,
          floatingPoint: result,
        ),
        _ => ComponentValueData(
          kind: ComponentValueDataKind.integer,
          rawBytes: _empty,
          integer: result,
        ),
      };
    }

    ComponentValueData tuple(Object? fields, List<ComponentValueType> types) {
      if (fields is! List || fields.length != types.length) invalid();
      return ComponentValueData(
        kind: ComponentValueDataKind.tuple,
        rawBytes: _empty,
        items: [
          for (var i = 0; i < types.length; i++) item(fields[i], types[i]),
        ],
      );
    }

    ComponentValueData? payload(Object? input, ComponentValueType? type) {
      if (type != null) return item(input, type);
      if (input != null) invalid();
      return null;
    }

    switch (t.kind) {
      case ComponentDefinedValueTypeKind.flags:
        if (value is! List ||
            value.any((e) => !t.labels.contains(e)) ||
            value.toSet().length != value.length) {
          invalid();
        }
        return ComponentValueData(
          kind: ComponentValueDataKind.flags,
          rawBytes: _empty,
          labels: value.cast<String>(),
        );
      case ComponentDefinedValueTypeKind.list:
      case ComponentDefinedValueTypeKind.fixedList:
        if (value is! List ||
            t.fixedLength != null && value.length != t.fixedLength) {
          invalid();
        }
        return ComponentValueData(
          kind: t.fixedLength == null
              ? ComponentValueDataKind.list
              : ComponentValueDataKind.fixedList,
          rawBytes: _empty,
          items: [for (final e in value) item(e, t.elementType!)],
        );
      case ComponentDefinedValueTypeKind.map:
        if (value is! List) invalid();
        final types = [t.keyType!, t.valueType!];
        final entries = <ComponentValueData>[];
        for (final e in value) {
          if (e is! Map || e['type'] != 'tuple') invalid();
          _checkFields(e, const {'type', 'value'});
          entries.add(tuple(e['value'], types));
        }
        return ComponentValueData(
          kind: ComponentValueDataKind.map,
          rawBytes: _empty,
          items: entries,
        );
      case ComponentDefinedValueTypeKind.tuple:
        return tuple(value, t.types);
      case ComponentDefinedValueTypeKind.record:
        if (value is! List || value.length != t.fields.length) invalid();
        final fields = <ComponentValueData>[];
        for (final field in t.fields) {
          final entry = value[fields.length];
          if (entry is! List ||
              entry.length != 2 ||
              entry.first != field.label) {
            invalid();
          }
          fields.add(item(entry.last, field.type));
        }
        return ComponentValueData(
          kind: ComponentValueDataKind.record,
          rawBytes: _empty,
          items: fields,
        );
      case ComponentDefinedValueTypeKind.option:
        return ComponentValueData(
          kind: ComponentValueDataKind.option,
          rawBytes: _empty,
          isSome: value != null,
          index: value == null ? 0 : 1,
          associatedValue: value == null ? null : item(value, t.elementType!),
        );
      case ComponentDefinedValueTypeKind.result:
        if (value is! Map || value.length != 1) invalid();
        _checkFields(value, const {'Ok', 'Err'});
        final ok = value.containsKey('Ok');
        return ComponentValueData(
          kind: ComponentValueDataKind.result,
          rawBytes: _empty,
          isOk: ok,
          index: ok ? 0 : 1,
          associatedValue: payload(
            value.values.single,
            ok ? t.okType : t.errorType,
          ),
        );
      case ComponentDefinedValueTypeKind.enumeration:
        if (value is! String || !t.labels.contains(value)) invalid();
        return ComponentValueData(
          kind: ComponentValueDataKind.enumeration,
          rawBytes: _empty,
          index: t.labels.indexOf(value),
          label: value,
        );
      case ComponentDefinedValueTypeKind.variant:
        if (value is! Map) invalid();
        _checkFields(value, const {'case', 'payload'});
        final tag = t.cases.indexWhere((e) => e.label == value['case']);
        if (tag < 0) invalid();
        final selected = t.cases[tag];
        return ComponentValueData(
          kind: ComponentValueDataKind.variant,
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
      return singleComponentUnicodeScalar(value) != null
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
  if (expected is ComponentValueData) {
    if (actual is! ComponentValueData ||
        actual.kind != expected.kind ||
        actual.runtimeItems != null ||
        actual.associatedPayload != null) {
      return false;
    }
    if (expected.kind == ComponentValueDataKind.flags) {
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
  ComponentValueData(kind: ComponentValueDataKind.flags) => value.labels,
  ComponentValueData() => {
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
