import 'dart:typed_data';

/// Both engines deliver i32 as a Dart number and i64 as an int or BigInt.
int asInt(Object? value) => switch (value) {
  int() => value,
  BigInt() => value.toInt(),
  num() => value.toInt(),
  _ => throw ArgumentError.value(value, 'args', 'Expected a WASI integer.'),
};

void setUint64(ByteData data, int offset, int value) {
  if (value >= 0 && value <= _u32Max) {
    data.setUint32(offset, value, Endian.little);
    data.setUint32(offset + 4, 0, Endian.little);
    return;
  }
  setBigUint64(data, offset, BigInt.from(value).toUnsigned(64));
}

void setBigUint64(ByteData data, int offset, BigInt normalized) {
  data.setUint32(offset, (normalized & _u32Mask).toInt(), Endian.little);
  data.setUint32(
    offset + 4,
    ((normalized >> 32) & _u32Mask).toInt(),
    Endian.little,
  );
}

const int _u32Max = 0xffffffff;
final BigInt _u32Mask = BigInt.from(_u32Max);

int getUint64(ByteData data, int offset) {
  final low = data.getUint32(offset, Endian.little);
  final high = data.getUint32(offset + 4, Endian.little);
  if (high == 0) {
    return low;
  }
  return ((BigInt.from(high) << 32) | BigInt.from(low)).toInt();
}
