// ignore_for_file: public_member_api_docs

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../../../store.dart';
import 'int64.dart';

const int wasmPageSize = 64 * 1024;
const int wasmMaxPages = 65536;
const int wasmAddressSpaceBytes = 4294967296; // 2^32

final class WasmMemory {
  WasmMemory({
    this.store,
    required this.minPages,
    this.maxPages,
    this.shared = false,
    this.isMemory64 = false,
    this.pageSizeBytes = wasmPageSize,
  }) : _buffer = Uint8List(
         _validatedInitialPageCount(
               store: store,
               minPages: minPages,
               isMemory64: isMemory64,
               maxPages: maxPages,
               pageSizeBytes: pageSizeBytes,
             ) *
             pageSizeBytes,
       ) {
    _view = ByteData.sublistView(_buffer);
  }

  final WasmStore? store;
  final int minPages;
  final int? maxPages;
  final bool shared;
  final bool isMemory64;
  final int pageSizeBytes;
  Uint8List _buffer;
  late ByteData _view;

  int get lengthInBytes => _buffer.length;
  int get pageCount => _buffer.length ~/ pageSizeBytes;
  ByteBuffer get buffer => _buffer.buffer;

  // Waiters belong to the memory, not its replaceable backing buffer or
  // the VM that imported it. An intrusive queue makes both wake and expiry O(1).
  Map<int, LinkedList<_AtomicWaiter>>? _waiters;

  FutureOr<int> atomicWait(
    int address,
    Object expected,
    BigInt timeout, {
    required bool canSuspend,
  }) {
    if (!shared) throw StateError('atomic wait requires shared memory');
    final actual = expected is BigInt ? loadI64(address) : loadI32(address);
    if (actual != expected) return 1;
    if (timeout == BigInt.zero) return 2;
    if (!canSuspend) throw StateError('atomic wait requires async execution');
    final queues = _waiters ??= {};
    final queue = queues[address] ??= LinkedList<_AtomicWaiter>();
    final waiter = _AtomicWaiter();
    queue.add(waiter);
    if (!timeout.isNegative) {
      waiter.expireAfter(timeout, () {
        waiter.unlink();
        if (queue.isEmpty) queues.remove(address);
        waiter.result.complete(2);
      });
    }
    return waiter.result.future;
  }

  int atomicNotify(int address, int count) {
    _checkBounds(address, 4);
    final queue = _waiters?[address];
    if (queue == null) return 0;
    var woken = 0;
    while (woken < count && queue.isNotEmpty) {
      final waiter = queue.first;
      waiter.unlink();
      waiter.timer?.cancel();
      waiter.result.complete(0);
      woken++;
    }
    if (queue.isEmpty) _waiters!.remove(address);
    return woken;
  }

  int loadI8(int address) {
    _checkBounds(address, 1);
    return _view.getInt8(address);
  }

  int loadU8(int address) {
    _checkBounds(address, 1);
    return _view.getUint8(address);
  }

  int loadI16(int address) {
    _checkBounds(address, 2);
    return _view.getInt16(address, Endian.little);
  }

  int loadU16(int address) {
    _checkBounds(address, 2);
    return _view.getUint16(address, Endian.little);
  }

  int loadI32(int address) {
    _checkBounds(address, 4);
    return _view.getInt32(address, Endian.little);
  }

  int loadU32(int address) {
    _checkBounds(address, 4);
    return _view.getUint32(address, Endian.little);
  }

  BigInt loadI64(int address) {
    _checkBounds(address, 8);
    final low = _view.getUint32(address, Endian.little);
    final high = _view.getUint32(address + 4, Endian.little);
    return WasmI64.fromU32PairSigned(low: low, high: high);
  }

  BigInt loadU64(int address) {
    _checkBounds(address, 8);
    final low = _view.getUint32(address, Endian.little);
    final high = _view.getUint32(address + 4, Endian.little);
    return WasmI64.fromU32PairUnsigned(low: low, high: high);
  }

  double loadF32(int address) {
    _checkBounds(address, 4);
    return _view.getFloat32(address, Endian.little);
  }

  double loadF64(int address) {
    _checkBounds(address, 8);
    return _view.getFloat64(address, Endian.little);
  }

  void storeI8(int address, int value) {
    _checkBounds(address, 1);
    _view.setInt8(address, value.toSigned(8));
  }

  void storeI16(int address, int value) {
    _checkBounds(address, 2);
    _view.setInt16(address, value.toSigned(16), Endian.little);
  }

  void storeI32(int address, int value) {
    _checkBounds(address, 4);
    _view.setInt32(address, value.toSigned(32), Endian.little);
  }

  void storeI64(int address, Object value) {
    _checkBounds(address, 8);
    final normalized = WasmI64.signed(value);
    final low = WasmI64.lowU32(normalized);
    final high = WasmI64.highU32(normalized);
    _view.setUint32(address, low, Endian.little);
    _view.setUint32(address + 4, high, Endian.little);
  }

  void storeF32(int address, double value) {
    _checkBounds(address, 4);
    _view.setFloat32(address, value, Endian.little);
  }

  void storeF64(int address, double value) {
    _checkBounds(address, 8);
    _view.setFloat64(address, value, Endian.little);
  }

  Uint8List readBytes(int address, int length) {
    _checkBounds(address, length);
    return Uint8List.fromList(_buffer.sublist(address, address + length));
  }

  Uint8List viewBytes(int address, int length) {
    _checkBounds(address, length);
    return Uint8List.sublistView(_buffer, address, address + length);
  }

  void writeBytes(int address, Uint8List bytes) {
    _checkBounds(address, bytes.length);
    _buffer.setRange(address, address + bytes.length, bytes);
  }

  void writeBytesFromList(
    int address,
    List<int> bytes, {
    int sourceOffset = 0,
    int? length,
  }) {
    final writeLength = length ?? (bytes.length - sourceOffset);
    if (sourceOffset < 0 ||
        writeLength < 0 ||
        sourceOffset > bytes.length ||
        writeLength > bytes.length - sourceOffset) {
      throw RangeError('Invalid source range for writeBytesFromList.');
    }
    _checkBounds(address, writeLength);
    _buffer.setRange(address, address + writeLength, bytes, sourceOffset);
  }

  void copyFromMemory({
    required WasmMemory source,
    required int destinationOffset,
    required int sourceOffset,
    required int length,
  }) {
    if (length < 0) {
      throw ArgumentError.value(length, 'length');
    }
    source._checkBounds(sourceOffset, length);
    _checkBounds(destinationOffset, length);
    if (length == 0) {
      return;
    }
    if (identical(this, source)) {
      copyBytes(destinationOffset, sourceOffset, length);
      return;
    }
    _buffer.setRange(
      destinationOffset,
      destinationOffset + length,
      source._buffer,
      sourceOffset,
    );
  }

  void copyBytes(int destination, int source, int length) {
    _checkBounds(source, length);
    _checkBounds(destination, length);
    _buffer.setRange(destination, destination + length, _buffer, source);
  }

  void fillBytes(int destination, int value, int length) {
    _checkBounds(destination, length);
    _buffer.fillRange(destination, destination + length, value.toUnsigned(8));
  }

  int grow(int additionalPages) {
    if (additionalPages < 0) {
      throw ArgumentError.value(additionalPages, 'additionalPages');
    }

    final oldPages = pageCount;
    if (additionalPages == 0) {
      return oldPages;
    }

    final declared = maxPages;
    if (additionalPages > _maxPagesForPageSize(pageSizeBytes) - oldPages ||
        (declared != null && additionalPages > declared - oldPages) ||
        store?.reserveMemory(additionalPages * pageSizeBytes) == false) {
      return -1;
    }

    final newPages = oldPages + additionalPages;
    final grown = Uint8List(newPages * pageSizeBytes);
    grown.setRange(0, _buffer.length, _buffer);
    _buffer = grown;
    _view = ByteData.sublistView(_buffer);

    return oldPages;
  }

  Uint8List snapshot() => Uint8List.fromList(_buffer);

  void _checkBounds(int address, int width) {
    if (address < 0 || width < 0 || address + width > _buffer.length) {
      throw RangeError(
        'Out-of-bounds memory access at $address (width=$width, '
        'length=${_buffer.length}).',
      );
    }
  }

  static int _validatedInitialPageCount({
    required WasmStore? store,
    required int minPages,
    required bool isMemory64,
    required int? maxPages,
    required int pageSizeBytes,
  }) {
    if (pageSizeBytes <= 0 || (pageSizeBytes & (pageSizeBytes - 1)) != 0) {
      throw ArgumentError.value(
        pageSizeBytes,
        'pageSizeBytes',
        'must be a positive power of two',
      );
    }

    final maxAllowed = _maxPagesForPageSize(pageSizeBytes);
    if (minPages < 0) {
      throw ArgumentError.value(minPages, 'minPages');
    }
    if (minPages > maxAllowed) {
      throw ArgumentError.value(minPages, 'minPages', 'must be <= $maxAllowed');
    }
    if (maxPages != null) {
      if (maxPages < minPages) {
        throw ArgumentError.value(
          maxPages,
          'maxPages',
          'must be >= minPages ($minPages)',
        );
      }
      if (maxPages > maxAllowed &&
          (!isMemory64 ||
              BigInt.from(maxPages) * BigInt.from(pageSizeBytes) >
                  (BigInt.one << 64))) {
        throw ArgumentError.value(
          maxPages,
          'maxPages',
          'exceeds address space',
        );
      }
    }
    if (store?.reserveMemory(minPages * pageSizeBytes) == false) {
      throw WasmLimitError('Linear memory budget exhausted.');
    }
    return minPages;
  }

  static int _maxPagesForPageSize(int pageSizeBytes) {
    return wasmAddressSpaceBytes ~/ pageSizeBytes;
  }
}

final class _AtomicWaiter extends LinkedListEntry<_AtomicWaiter> {
  final result = Completer<int>();
  Timer? timer;

  // JS timers take a signed 32-bit millisecond delay. Round sub-millisecond
  // waits up and split longer ones without narrowing the i64 nanoseconds.
  static final _maxDelay = BigInt.from(0x7fffffff) * _millisecond;
  static final _millisecond = BigInt.from(1000000);

  void expireAfter(BigInt nanos, void Function() expire) {
    if (nanos > _maxDelay) {
      timer = Timer(
        const Duration(milliseconds: 0x7fffffff),
        () => expireAfter(nanos - _maxDelay, expire),
      );
    } else {
      final millis = (nanos + _millisecond - BigInt.one) ~/ _millisecond;
      timer = Timer(Duration(milliseconds: millis.toInt()), expire);
    }
  }
}
