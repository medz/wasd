// ignore_for_file: public_member_api_docs

import '../../../store.dart';
import 'module.dart';

final class WasmTable {
  WasmTable({
    this.store,
    this.types = const [],
    required this.refType,
    required this.min,
    this.max,
    this.isTable64 = false,
    this.refTypeSignature,
  }) : _entries = List<Object?>.filled(
         _validatedMin(min, max, store),
         null,
         growable: true,
       );

  final List<WasmFunctionType> types;
  final WasmStore? store;
  final WasmRefType refType;
  final int min;
  final int? max;
  final bool isTable64;
  final String? refTypeSignature;
  final List<Object?> _entries;
  int get length => _entries.length;

  Object? operator [](int index) {
    _checkIndex(index);
    return _entries[index];
  }

  void operator []=(int index, Object? value) {
    _checkIndex(index);
    _entries[index] = value;
  }

  int grow(int delta, [Object? fill]) {
    if (delta < 0) {
      throw ArgumentError.value(delta, 'delta');
    }

    final oldLength = _entries.length;
    if (delta > 0x7fffffff - oldLength ||
        (max != null && delta > max! - oldLength) ||
        store?.reserveTable(delta) == false) {
      return -1;
    }

    final newLength = oldLength + delta;
    _entries.length = newLength;
    for (var i = oldLength; i < newLength; i++) {
      _entries[i] = fill;
    }

    return oldLength;
  }

  void initialize(int offset, List<Object?> values) {
    initializeRange(offset, values, sourceOffset: 0, length: values.length);
  }

  void initializeRange(
    int offset,
    List<Object?> values, {
    int sourceOffset = 0,
    int? length,
  }) {
    final writeLength = length ?? (values.length - sourceOffset);
    if (sourceOffset < 0 ||
        writeLength < 0 ||
        sourceOffset > values.length ||
        writeLength > values.length - sourceOffset) {
      throw RangeError('Invalid source range for table initialization.');
    }
    if (offset < 0 || offset + writeLength > _entries.length) {
      throw RangeError(
        'Element initialization out of bounds: offset=$offset, '
        'length=$writeLength, table=${_entries.length}.',
      );
    }

    _entries.setRange(offset, offset + writeLength, values, sourceOffset);
  }

  void copyEntries({
    required WasmTable source,
    required int destinationOffset,
    required int sourceOffset,
    required int length,
  }) {
    if (length < 0) {
      throw ArgumentError.value(length, 'length');
    }
    if (sourceOffset < 0 || sourceOffset + length > source._entries.length) {
      throw RangeError(
        'Table copy source out of bounds: offset=$sourceOffset, '
        'length=$length, table=${source._entries.length}.',
      );
    }
    if (destinationOffset < 0 || destinationOffset + length > _entries.length) {
      throw RangeError(
        'Table copy destination out of bounds: offset=$destinationOffset, '
        'length=$length, table=${_entries.length}.',
      );
    }
    if (length == 0) {
      return;
    }
    _entries.setRange(
      destinationOffset,
      destinationOffset + length,
      source._entries,
      sourceOffset,
    );
  }

  void fillRange(int offset, int length, Object? value) {
    if (length < 0) {
      throw ArgumentError.value(length, 'length');
    }
    if (offset < 0 || offset + length > _entries.length) {
      throw RangeError(
        'Table fill out of bounds: offset=$offset, length=$length, '
        'table=${_entries.length}.',
      );
    }
    _entries.fillRange(offset, offset + length, value);
  }

  List<Object?> snapshot() => List<Object?>.unmodifiable(_entries);

  void _checkIndex(int index) {
    if (index < 0 || index >= _entries.length) {
      throw RangeError(
        'Table index out of range: $index (len=${_entries.length})',
      );
    }
  }

  static int _validatedMin(int min, int? max, WasmStore? store) {
    if (min < 0) {
      throw ArgumentError.value(min, 'min');
    }
    if (max != null && max < min) {
      throw ArgumentError.value(max, 'max', 'must be >= min ($min)');
    }
    if (store?.reserveTable(min) == false) {
      throw WasmLimitError('Table element budget exhausted.');
    }
    return min;
  }
}
