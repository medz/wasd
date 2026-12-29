/// Declared limits of a Core memory or table in a component type.
final class WasmLimits {
  /// Describes the limits encoded by the guest.
  const WasmLimits({
    required this.min,
    this.max,
    this.shared = false,
    this.memory64 = false,
    this.pageSizeLog2 = 16,
  });

  /// Minimum number of pages or elements.
  final int min;

  /// Maximum number of pages or elements, if declared.
  final int? max;

  /// Whether the storage is shared.
  final bool shared;

  /// Whether the index type is i64.
  final bool memory64;

  /// Base-two logarithm of the page size for memories.
  final int pageSizeLog2;
}
