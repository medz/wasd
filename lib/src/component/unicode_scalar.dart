/// Invalid Core bit pattern lifted as a Component Unicode scalar.
final class ComponentInvalidCharException extends StateError {
  /// Retains the canonical adapter's diagnostic [message].
  ComponentInvalidCharException(super.message);
}

/// Returns whether [value] is a Unicode scalar value.
bool isComponentUnicodeScalar(int value) =>
    value >= 0 && value <= 0x10ffff && (value < 0xd800 || value > 0xdfff);

/// Returns the single Unicode scalar represented by [value], or `null`.
int? singleComponentUnicodeScalar(Object? value) {
  if (value is! String) {
    return null;
  }
  final iterator = value.runes.iterator;
  if (!iterator.moveNext()) {
    return null;
  }
  final scalar = iterator.current;
  if (iterator.moveNext() || !isComponentUnicodeScalar(scalar)) {
    return null;
  }
  return scalar;
}
