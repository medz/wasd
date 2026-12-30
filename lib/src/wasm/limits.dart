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

/// Checks the address space of a declaration independently of the host's
/// allocation cap. Also used by Core module types in components.
void validateLimits(WasmLimits limits, {required bool memory}) {
  final max = limits.max;
  if (max != null && max < limits.min) {
    final kind = memory ? 'memory' : 'table';
    throw FormatException(
      'Invalid $kind limits: max($max) < min(${limits.min}).',
    );
  }
  if (!memory) {
    if (limits.shared || limits.pageSizeLog2 != 16) {
      throw const FormatException(
        'Invalid table limits: unsupported flag combination.',
      );
    }
    return;
  }
  if (limits.shared && max == null) {
    throw const FormatException(
      'Invalid memory limits: shared memory requires a maximum.',
    );
  }
  if (limits.pageSizeLog2 != 0 && limits.pageSizeLog2 != 16) {
    throw FormatException(
      'Invalid memory page size log2: ${limits.pageSizeLog2}.',
    );
  }
  final bits = (limits.memory64 ? 64 : 32) - limits.pageSizeLog2;
  final pages = max ?? limits.min;
  // Left shifts in dart2js wrap at 32 bits. Compare by bit length first.
  if (pages.bitLength > bits && BigInt.from(pages) > BigInt.one << bits) {
    throw FormatException(
      'memory size must be at most ${BigInt.one << bits} pages.',
    );
  }
}
