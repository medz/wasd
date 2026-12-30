import '../../component/model.dart';
import '../../component/wit_adapter.dart';
import '../../host/random.dart';
import 'values.dart' as wit;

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
    final length = wit.u64(value);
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
      items: [for (final byte in buffer) wit.integerData(byte)],
    );
  }

  ComponentValueData _seed() => wit.tuple([
    wit.integerData(insecureSeed.$1),
    wit.integerData(insecureSeed.$2),
  ]);
}
