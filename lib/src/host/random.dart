import 'dart:math' as math;
import 'dart:typed_data';

import 'native/random.dart' if (dart.library.js_interop) 'js/random.dart';
export 'native/random.dart' if (dart.library.js_interop) 'js/random.dart';

/// Sources used by a WASI random provider across component instances.
final class WASIRandomHost {
  /// Defaults to the platform's secure generator and a local PRNG.
  /// A supplied [secureRandom] must be cryptographically secure.
  WASIRandomHost({math.Random? secureRandom, math.Random? insecureRandom})
    : _secure = secureRandom,
      _insecure = insecureRandom ?? math.Random();

  final math.Random? _secure;
  final math.Random _insecure;

  late final (BigInt, BigInt) _seed = (_word(_insecure), _word(_insecure));
}

/// Operations used by the WIT adapters.
extension RandomSource on WASIRandomHost {
  /// A stable, non-secret seed pair for this host.
  (BigInt, BigInt) get insecureSeed => _seed;

  /// Returns fresh bytes from the selected source.
  Uint8List bytes(int length, {required bool secure}) {
    final bytes = Uint8List(length);
    final source = secure ? _secure : _insecure;
    if (source == null) {
      fillSecureRandom(bytes);
    } else {
      for (var i = 0; i < length; i++) {
        bytes[i] = source.nextInt(256);
      }
    }
    return bytes;
  }

  /// Returns one unsigned 64-bit value.
  BigInt word({required bool secure}) {
    final source = secure ? _secure : _insecure;
    if (source != null) return _word(source);
    final data = ByteData.sublistView(bytes(8, secure: true));
    return (BigInt.from(data.getUint32(0)) << 32) |
        BigInt.from(data.getUint32(4));
  }
}

BigInt _word(math.Random random) {
  final high = random.nextInt(0x100000000);
  final low = random.nextInt(0x100000000);
  return (BigInt.from(high) << 32) | BigInt.from(low);
}
