/// Optional Core extensions selectable when compiling a Core module.
///
/// This list is not a complete inventory of default instructions or a claim of
/// conformance to a whole Core specification release.
enum CoreFeature {
  /// Multiple linear memories, including indexed memory instructions and data.
  multiMemory,

  /// Exception tags and exception-handling instructions.
  exceptionHandling,

  /// Multiple tables and indexed table operations.
  multiTable,

  /// Vector instructions, including relaxed SIMD.
  simd,

  /// Wasm garbage-collected objects and reference operations.
  gc,

  /// Experimental exact types and struct descriptors. Also enables [gc].
  customDescriptors,

  /// Shared memory declarations and atomic instructions.
  threads,

  /// Custom page size declarations of one byte or 64 KiB.
  customPageSizes,

  /// Double-width i64 addition, subtraction and multiplication.
  wideArithmetic,
}
