/// Returns whether [value] is an integer in the signed canonical `i64` range.
bool wasiComponentIsI64Int(Object? value) {
  if (value is int) {
    return _isBigIntInRange(BigInt.from(value), _i64Min, _i64Max);
  }
  if (value is BigInt) {
    return _isBigIntInRange(value, _i64Min, _i64Max);
  }
  return false;
}

/// Returns whether [value] is an integer in the unsigned canonical `u64` range.
bool wasiComponentIsU64Int(Object? value) {
  if (value is int) {
    if (value < 0) {
      return false;
    }
    return BigInt.from(value) <= _u64Max;
  }
  if (value is BigInt) {
    return value >= BigInt.zero && value <= _u64Max;
  }
  return false;
}

/// Returns a native integer only when the value is exact on all backends.
Object componentInteger(BigInt value) =>
    value >= -_maxSafeInteger && value <= _maxSafeInteger
    ? value.toInt()
    : value;

final BigInt _maxSafeInteger = BigInt.from(9007199254740991);

bool _isBigIntInRange(BigInt value, BigInt min, BigInt max) =>
    value >= min && value <= max;

final BigInt _i64Min = -(BigInt.one << 63);
final BigInt _i64Max = (BigInt.one << 63) - BigInt.one;
final BigInt _u64Max = (BigInt.one << 64) - BigInt.one;
