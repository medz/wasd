import 'dart:math';
import 'dart:typed_data';

final _random = Random.secure();

/// Fills a caller-owned byte range with secure random data.
void fillSecureRandom(Uint8List bytes) {
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = _random.nextInt(256);
  }
}
