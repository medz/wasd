import 'dart:typed_data';

import '../../component/model.dart';
import '../../component/wit_adapter.dart';
import '../../host/random.dart';

final _limit = BigInt.from(64 * 1024);

/// Adapts the same entropy source to exact (0.2) or bounded (0.3) reads.
extension RandomImports on WASIRandomHost {
  /// Baseline callbacks before version expansion.
  Map<String, WitAdapterCallback> imports(String version) {
    final exact = version == '0.2.0';
    return {
      'wasi:random/random@$version.get-random-bytes': (args) =>
          _read(args.single, exact: exact, secure: true),
      'wasi:random/random@$version.get-random-u64': (_) => word(secure: true),
      'wasi:random/insecure@$version.get-insecure-random-bytes': (args) =>
          _read(args.single, exact: exact, secure: false),
      'wasi:random/insecure@$version.get-insecure-random-u64': (_) =>
          word(secure: false),
      if (exact)
        'wasi:random/insecure-seed@0.2.0.insecure-seed': (_) => _seed()
      else
        'wasi:random/insecure-seed@0.3.0.get-insecure-seed': (_) => _seed(),
    };
  }

  ComponentValueData _read(
    Object? value, {
    required bool exact,
    required bool secure,
  }) {
    final size = switch (value) {
      ComponentValueData(kind: ComponentValueDataKind.integer) => value.integer,
      _ => value,
    };
    final length = switch (size) {
      int() => BigInt.from(size),
      BigInt() => size,
      _ => throw StateError('Expected a WASI random byte count.'),
    };
    if (length.isNegative || length.bitLength > 64) {
      throw StateError('Invalid WASI u64 length: $length.');
    }
    if (exact && length > _limit) {
      throw StateError(
        'WASI random byte length must be between 0 and $_limit bytes: $length.',
      );
    }
    final buffer = bytes(
      (length > _limit ? _limit : length).toInt(),
      secure: secure,
    );
    return ComponentValueData(
      kind: ComponentValueDataKind.list,
      rawBytes: buffer,
      items: [for (final byte in buffer) _integer(byte)],
    );
  }

  ComponentValueData _seed() => ComponentValueData(
    kind: ComponentValueDataKind.tuple,
    rawBytes: Uint8List(0),
    items: [_integer(insecureSeed.$1), _integer(insecureSeed.$2)],
  );
}

ComponentValueData _integer(Object value) => ComponentValueData(
  kind: ComponentValueDataKind.integer,
  rawBytes: Uint8List(0),
  integer: value,
);
