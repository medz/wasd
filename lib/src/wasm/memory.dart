import 'dart:typed_data';

import 'backend/native/memory.dart'
    if (dart.library.js_interop) 'backend/js/memory.dart'
    as backend;

/// Describes limits and behavior of a WebAssembly linear memory.
class MemoryDescriptor {
  /// Creates a memory descriptor.
  const MemoryDescriptor({required this.initial, this.maximum, this.shared})
    : is64 = false;

  /// Creates memory addressed by guest i64 offsets. Sizes remain page counts.
  const MemoryDescriptor.i64({required this.initial, this.maximum, this.shared})
    : is64 = true;

  /// Whether guest addresses are i64 instead of i32.
  final bool is64;

  /// Initial memory size in WebAssembly pages (64 KiB per page).
  final int initial;

  /// Optional maximum memory size in pages.
  final int? maximum;

  /// Whether this memory is shared between agents/threads.
  final bool? shared;
}

/// Minimal linear memory interface.
abstract interface class Memory {
  /// Creates a memory from [descriptor].
  factory Memory(MemoryDescriptor descriptor) = backend.Memory;

  /// Raw underlying buffer of the memory.
  ByteBuffer get buffer;

  /// Grows memory by [delta] pages and returns previous size.
  int grow(int delta);
}
