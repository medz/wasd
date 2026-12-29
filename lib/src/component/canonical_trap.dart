/// A canonical guest address outside guest memory.
final class WASIComponentMemoryBoundsException extends RangeError {
  /// Reports the invalid byte offset relative to the available memory.
  WASIComponentMemoryBoundsException(
    int invalidValue,
    int memoryByteLength,
    String name,
  ) : super.range(invalidValue, 0, memoryByteLength, name);
}

/// An unaligned guest pointer at a Canonical ABI boundary.
base class ComponentUnalignedPointer extends StateError {
  /// Reports the required alignment for [name].
  ComponentUnalignedPointer(int alignment, [String name = 'pointer'])
    : super('$name must be $alignment-byte aligned.');
}

/// A canonical list allocation returned a misaligned address.
final class WASIComponentMemoryAlignmentException
    extends ComponentUnalignedPointer {
  /// Reports the required alignment for the allocated list.
  WASIComponentMemoryAlignmentException(super.alignment);
}

/// A guest supplied an out-of-range discriminant in memory or a flat value.
final class ComponentInvalidDiscriminant extends StateError {
  /// Describes the invalid tag and its source.
  ComponentInvalidDiscriminant(super.message);
}

/// A violated Canonical ABI execution precondition.
final class ComponentTrap extends StateError {
  /// Reports the particular operation and constraint that trapped.
  ComponentTrap(this.condition, [String? detail]) : super(detail ?? condition);

  /// Stable condition, independent of instance-specific diagnostics.
  final String condition;
}
