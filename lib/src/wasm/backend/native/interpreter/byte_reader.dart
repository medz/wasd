// ignore_for_file: public_member_api_docs

import 'dart:convert';
import 'dart:typed_data';

import '../../../features.dart';
import '../../../limits.dart';

final class ByteReader {
  ByteReader(this._bytes, {this.features = const {}}) : _compiled = false;

  // Export metadata comes from a module the platform engine already accepted.
  // Its tag signatures can contain padded abstract types on some engines.
  ByteReader.compiled(this._bytes) : features = const {}, _compiled = true;

  final bool _compiled;

  final Set<CoreFeature> features;
  bool get customDescriptors =>
      _compiled || features.contains(CoreFeature.customDescriptors);

  final Uint8List _bytes;
  int offset = 0;

  Uint8List get bytes => _bytes;
  int get remaining => _bytes.length - offset;
  bool get isEOF => remaining == 0;

  int readByte() {
    if (isEOF) {
      throw const FormatException('Unexpected EOF while reading byte.');
    }
    return _bytes[offset++];
  }

  Uint8List readBytes(int length) {
    if (length < 0 || remaining < length) {
      throw FormatException(
        'Unexpected EOF while reading $length bytes. Remaining: $remaining.',
      );
    }

    final start = offset;
    offset += length;
    return _bytes.sublist(start, offset);
  }

  Uint8List readBytesView(int length) {
    if (length < 0 || remaining < length) {
      throw FormatException(
        'Unexpected EOF while reading $length bytes. Remaining: $remaining.',
      );
    }

    final start = offset;
    offset += length;
    return Uint8List.sublistView(_bytes, start, offset);
  }

  ByteReader readSubReader(int length) {
    final bytes = readBytesView(length);
    return _compiled
        ? ByteReader.compiled(bytes)
        : ByteReader(bytes, features: features);
  }

  Uint8List readRemainingBytes() {
    return readBytes(remaining);
  }

  String readName() {
    final length = readVarUint32();
    final bytes = readBytes(length);
    var leadingBomBytes = 0;
    while (leadingBomBytes + 2 < bytes.length &&
        bytes[leadingBomBytes] == 0xef &&
        bytes[leadingBomBytes + 1] == 0xbb &&
        bytes[leadingBomBytes + 2] == 0xbf) {
      leadingBomBytes += 3;
    }
    if (leadingBomBytes == 0) {
      return utf8.decode(bytes);
    }
    final suffix = utf8.decode(bytes.sublist(leadingBomBytes));
    final bomCount = leadingBomBytes ~/ 3;
    return '${'\uFEFF' * bomCount}$suffix';
  }

  int readVarUint32() {
    var result = 0;
    var multiplier = 1;

    for (var i = 0; i < 5; i++) {
      final byte = readByte();
      result += (byte & 0x7f) * multiplier;

      if ((byte & 0x80) == 0) {
        if (i == 4 && (byte & 0xf0) != 0) {
          throw const FormatException(
            'Invalid varuint32 encoding: integer too large.',
          );
        }
        return result;
      }

      multiplier *= 128;
    }

    throw const FormatException(
      'Invalid varuint32 encoding: integer representation too long.',
    );
  }

  WasmLimits readLimits({required bool memory}) {
    final flags = readByte();
    final customPageSize = (flags & 8) != 0;
    if (flags > 0x0f || (!memory && (flags & 0x0a) != 0)) {
      throw FormatException(
        'Invalid limits flags: 0x${flags.toRadixString(16)}.',
      );
    }
    if (customPageSize &&
        !_compiled &&
        !features.contains(CoreFeature.customPageSizes)) {
      throw const FormatException('Custom page sizes are disabled.');
    }
    final shared = (flags & 2) != 0;
    if (shared && !_compiled && !features.contains(CoreFeature.threads)) {
      throw const FormatException('Shared memory requires threads.');
    }
    final wide = (flags & 4) != 0;
    return WasmLimits(
      min: wide ? readVarUint64() : readVarUint32(),
      max: (flags & 1) == 0
          ? null
          : wide
          ? readVarUint64()
          : readVarUint32(),
      shared: shared,
      memory64: wide,
      pageSizeLog2: customPageSize ? readVarUint32() : 16,
    );
  }

  int readVarUint64() {
    var result = BigInt.zero;
    var shift = 0;
    var byteCount = 0;
    final max = (BigInt.one << 64) - BigInt.one;

    while (true) {
      final byte = readByte();
      byteCount++;
      result |= BigInt.from(byte & 0x7f) << shift;

      if ((byte & 0x80) == 0) {
        if (byteCount > 10 || result > max) {
          throw const FormatException('Invalid varuint64 encoding.');
        }
        return result.toInt();
      }

      shift += 7;
      if (byteCount >= 10 || shift > 70) {
        throw const FormatException('Invalid varuint64 encoding.');
      }
    }
  }

  // Block and heap types share s33 so all u32 type indices fit alongside
  // the negative abstract types. Multiplication also preserves bit 32 on JS.
  int readVarInt33(int first) {
    var byte = first;
    var result = 0;
    var scale = 1;
    while (true) {
      if (scale == 0x10000000 &&
          (byte > 0x7f || (byte > 0x0f && byte < 0x70))) {
        throw const FormatException('Invalid signed LEB33 encoding.');
      }
      result += (byte & 0x7f) * scale;
      scale *= 128;
      if (byte < 0x80) return byte < 0x40 ? result : result - scale;
      byte = readByte();
    }
  }

  static bool isAbstractHeapType(int lead) => lead >= 0x69 && lead <= 0x74;

  static bool isReferenceType(int lead) =>
      lead == 0x63 || lead == 0x64 || isAbstractHeapType(lead);

  static bool isValueType(int lead) =>
      (lead >= 0x7b && lead <= 0x7f) || isReferenceType(lead);

  void requireCustomDescriptors() {
    if (!customDescriptors) {
      throw const FormatException('Custom descriptors are disabled.');
    }
  }

  // Abstract heap types are single bytes. Only concrete type indices use s33.
  ({int value, bool exact}) readHeapType() {
    final lead = readByte();
    if (isAbstractHeapType(lead)) return (value: lead - 128, exact: false);
    if (lead == 0x62) {
      requireCustomDescriptors();
      return (value: readVarUint32(), exact: true);
    }
    final index = readVarInt33(lead);
    if (index < 0 && !(_compiled && isAbstractHeapType(index + 128))) {
      throw const FormatException('Invalid abstract heap type.');
    }
    return (value: index, exact: false);
  }

  ({bool nullable, bool exact, int heapType}) readReferenceType([int? first]) {
    final lead = first ?? readByte();
    if (isAbstractHeapType(lead)) {
      return (nullable: true, exact: false, heapType: lead - 128);
    }
    if (lead != 0x63 && lead != 0x64) {
      throw const FormatException('Invalid reference type.');
    }
    final heap = readHeapType();
    return (nullable: lead == 0x63, exact: heap.exact, heapType: heap.value);
  }

  int readValueType({int? first, int? typeCount}) {
    final lead = first ?? readByte();
    if (lead < 0x7b || lead > 0x7f) {
      final ref = readReferenceType(lead);
      if (typeCount != null && ref.heapType >= typeCount) {
        throw const FormatException('Invalid heap type index.');
      }
    }
    return lead;
  }

  int readVarInt32() {
    var result = 0;
    var multiplier = 1;
    var byteCount = 0;
    var terminalByte = 0;

    for (var i = 0; i < 5; i++) {
      final byte = readByte();
      byteCount = i + 1;
      terminalByte = byte;
      result += (byte & 0x7f) * multiplier;
      multiplier *= 128;

      if ((byte & 0x80) == 0) {
        if (i == 4) {
          final payload = byte & 0x7f;
          if (payload > 0x07 && payload < 0x78) {
            throw const FormatException('Invalid varint32 encoding.');
          }
        }

        final shift = byteCount * 7;
        if (shift < 32 && (terminalByte & 0x40) != 0) {
          result -= 1 << shift;
        }
        return result.toSigned(32);
      }

      if (i == 4) {
        throw const FormatException('Invalid varint32 encoding.');
      }
    }

    throw const FormatException('Invalid varint32 encoding.');
  }

  Object readVarInt64Value() {
    final signed = _readVarInt64BigInt();
    const maxSafe = 9007199254740991;
    const minSafe = -9007199254740991;
    if (signed >= BigInt.from(minSafe) && signed <= BigInt.from(maxSafe)) {
      return signed.toInt();
    }
    return signed;
  }

  int readVarInt64() {
    final value = readVarInt64Value();
    if (value is int) {
      return value;
    }
    return (value as BigInt).toInt();
  }

  BigInt _readVarInt64BigInt() {
    var result = BigInt.zero;
    var shift = 0;
    var byte = 0;
    var byteCount = 0;
    const maxBytes = 10;
    final min = -(BigInt.one << 63);
    final max = (BigInt.one << 63) - BigInt.one;

    while (true) {
      byte = readByte();
      byteCount++;
      result |= BigInt.from(byte & 0x7f) << shift;
      shift += 7;

      if ((byte & 0x80) == 0) {
        break;
      }

      if (byteCount >= maxBytes) {
        throw const FormatException('Invalid varint64 encoding.');
      }
    }

    if (byteCount > maxBytes) {
      throw const FormatException('Invalid varint64 encoding.');
    }
    if (byteCount == maxBytes) {
      final payload = byte & 0x7f;
      if (payload != 0x00 && payload != 0x7f) {
        throw const FormatException('Invalid varint64 encoding.');
      }
    }

    if (shift < 64 && (byte & 0x40) != 0) {
      result |= (-BigInt.one) << shift;
    }

    // Canonicalize to 64-bit two's-complement first, then map to signed.
    // This avoids `BigInt.toInt()` saturation for values with bit 63 set.
    final normalized = result & ((BigInt.one << 64) - BigInt.one);
    var signed = normalized;
    if ((normalized & (BigInt.one << 63)) != BigInt.zero) {
      signed -= BigInt.one << 64;
    }
    if (signed < min || signed > max) {
      throw const FormatException('Invalid varint64 encoding.');
    }
    return signed;
  }

  void expectEof() {
    if (!isEOF) {
      throw FormatException('Expected EOF. Remaining bytes: $remaining.');
    }
  }
}
