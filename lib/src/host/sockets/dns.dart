part of '../sockets.dart';

/// Resolves localhost without accessing a system resolver.
Iterable<WASIIpAddress> localAddresses(String name) {
  if (name == 'localhost') {
    return <WASIIpAddress>[
      WASIIpAddress.ipv6(0, 0, 0, 0, 0, 0, 0, 1),
      WASIIpAddress.ipv4(127, 0, 0, 1),
    ];
  }
  return const <WASIIpAddress>[];
}

WASIIpAddress? _parseIpv4Literal(String name) {
  final parts = name.split('.');
  if (parts.length != 4) {
    return null;
  }
  final parsed = <int>[];
  for (final part in parts) {
    if (part.isEmpty || !_decimalDigits.hasMatch(part)) {
      return null;
    }
    final value = int.tryParse(part);
    if (value == null || value < 0 || value > 0xff) {
      return null;
    }
    parsed.add(value);
  }
  return WASIIpAddress._(WASIIpAddressFamily.ipv4, parsed);
}

WASIIpAddress? _parseIpv6Literal(String name) {
  if (!name.contains(':') || name.contains('%') || name.contains(':::')) {
    return null;
  }
  final halves = name.split('::');
  if (halves.length > 2) {
    return null;
  }
  final hasCompression = halves.length == 2;
  if (hasCompression && halves[0].contains('.')) {
    return null;
  }
  final head = _parseIpv6Half(halves[0]);
  final tail = halves.length == 1 ? const <int>[] : _parseIpv6Half(halves[1]);
  if (head == null || tail == null) {
    return null;
  }
  final zeroFill = 8 - head.length - tail.length;
  if ((!hasCompression && zeroFill != 0) || (hasCompression && zeroFill < 1)) {
    return null;
  }
  final parts = <int>[...head, for (var i = 0; i < zeroFill; i++) 0, ...tail];
  if (parts.length != 8) {
    return null;
  }
  return WASIIpAddress._(WASIIpAddressFamily.ipv6, parts);
}

List<int>? _parseIpv6Half(String half) {
  if (half.isEmpty) {
    return const <int>[];
  }
  final segments = half.split(':');
  final parts = <int>[];
  for (var index = 0; index < segments.length; index++) {
    final segment = segments[index];
    if (segment.isEmpty) {
      return null;
    }
    if (segment.contains('.')) {
      if (index != segments.length - 1) {
        return null;
      }
      final ipv4 = _parseIpv4Literal(segment);
      if (ipv4 == null) {
        return null;
      }
      final octets = ipv4.parts;
      parts
        ..add((octets[0] << 8) | octets[1])
        ..add((octets[2] << 8) | octets[3]);
      continue;
    }
    if (segment.length > 4 || !_hexDigits.hasMatch(segment)) {
      return null;
    }
    parts.add(int.parse(segment, radix: 16));
  }
  return parts;
}

// A dependency-free ToASCII path: normalize IDNA dot variants, case-fold,
// validate conservatively, then apply RFC 3492 per non-ASCII label. Without
// Unicode normalization tables, decomposed LTR labels are rejected instead of
// producing a non-canonical A-label.
/// Converts supported DNS labels to ASCII and rejects malformed literals.
String? asciiDomainName(String name) {
  if (name.isEmpty || name.contains('\u0000')) {
    return null;
  }
  if (name.contains(':') || name.startsWith('[') || name.endsWith(']')) {
    return null;
  }
  final normalized = name
      .replaceAll('\u3002', '.')
      .replaceAll('\uff0e', '.')
      .replaceAll('\uff61', '.');
  if (_invalidIpv4Candidate.hasMatch(normalized)) {
    return null;
  }
  final trailingDot = normalized.endsWith('.');
  final domain = normalized.endsWith('.')
      ? normalized.substring(0, normalized.length - 1)
      : normalized;
  if (domain.isEmpty) {
    return null;
  }
  final asciiLabels = <String>[];
  for (final label in domain.split('.')) {
    final asciiLabel = _toAsciiDomainLabel(label);
    if (asciiLabel == null) {
      return null;
    }
    asciiLabels.add(asciiLabel);
  }
  final asciiDomain = asciiLabels.join('.');
  if (asciiDomain.length > 253) {
    return null;
  }
  return trailingDot ? '$asciiDomain.' : asciiDomain;
}

String? _toAsciiDomainLabel(String label) {
  if (label.isEmpty) {
    return null;
  }
  final folded = label.toLowerCase();
  if (folded.startsWith('-') || folded.endsWith('-')) {
    return null;
  }
  final runes = folded.runes.toList(growable: false);
  if (folded.startsWith('xn--')) {
    final decoded = _punycodeDecode(folded.substring(4));
    if (decoded == null ||
        !_validConservativeIdnaRunes(decoded, requireNonAscii: true) ||
        'xn--${_punycodeEncode(decoded)}' != folded) {
      return null;
    }
    return folded.length <= 63 ? folded : null;
  }
  if (!_validConservativeIdnaRunes(runes)) {
    return null;
  }
  final hasNonAscii = runes.any((rune) => rune > 0x7f);
  final ascii = hasNonAscii ? 'xn--${_punycodeEncode(runes)}' : folded;
  if (ascii.isEmpty || ascii.length > 63) {
    return null;
  }
  if (ascii.length >= 4 &&
      ascii[2] == '-' &&
      ascii[3] == '-' &&
      !ascii.startsWith('xn--')) {
    return null;
  }
  return ascii;
}

bool _validConservativeIdnaRunes(
  List<int> runes, {
  bool requireNonAscii = false,
}) {
  if (runes.isEmpty ||
      runes.first == 0x2d ||
      runes.last == 0x2d ||
      _isCombiningMark(runes.first) ||
      (runes.length >= 4 && runes[2] == 0x2d && runes[3] == 0x2d) ||
      !_hasSupportedCombiningMarks(runes) ||
      !_hasValidMinimalBidi(runes)) {
    return false;
  }
  var hasNonAscii = false;
  for (final rune in runes) {
    if (rune <= 0x7f) {
      if (!_asciiDomainRune(rune)) {
        return false;
      }
      continue;
    }
    hasNonAscii = true;
    if (!_isConservativeIdnaRune(rune)) {
      return false;
    }
  }
  return !requireNonAscii || hasNonAscii;
}

bool _asciiDomainRune(int rune) {
  return (rune >= 0x30 && rune <= 0x39) ||
      (rune >= 0x41 && rune <= 0x5a) ||
      (rune >= 0x61 && rune <= 0x7a) ||
      rune == 0x2d;
}

bool _isConservativeIdnaRune(int rune) {
  return _isCombiningMark(rune) ||
      (rune >= 0x00c0 && rune <= 0x00d6) ||
      (rune >= 0x00d8 && rune <= 0x00f6) ||
      (rune >= 0x00f8 && rune <= 0x02af) ||
      (rune >= 0x0370 && rune <= 0x0373) ||
      (rune >= 0x0376 && rune <= 0x0377) ||
      (rune >= 0x037b && rune <= 0x037d) ||
      rune == 0x037f ||
      rune == 0x0386 ||
      (rune >= 0x0388 && rune <= 0x038a) ||
      rune == 0x038c ||
      (rune >= 0x038e && rune <= 0x03a1) ||
      (rune >= 0x03a3 && rune <= 0x03f5) ||
      (rune >= 0x03f7 && rune <= 0x0481) ||
      (rune >= 0x048a && rune <= 0x052f) ||
      (rune >= 0x0531 && rune <= 0x0556) ||
      (rune >= 0x0560 && rune <= 0x0588) ||
      (rune >= 0x05d0 && rune <= 0x05ea) ||
      (rune >= 0x05ef && rune <= 0x05f2) ||
      (rune >= 0x0620 && rune <= 0x063f) ||
      (rune >= 0x0641 && rune <= 0x064a) ||
      (rune >= 0x0660 && rune <= 0x0669) ||
      (rune >= 0x066e && rune <= 0x066f) ||
      (rune >= 0x0671 && rune <= 0x06d3) ||
      rune == 0x06d5 ||
      (rune >= 0x06ee && rune <= 0x06fc) ||
      rune == 0x06ff ||
      (rune >= 0x06f0 && rune <= 0x06f9) ||
      (rune >= 0x3041 && rune <= 0x3096) ||
      (rune >= 0x30a1 && rune <= 0x30fa) ||
      (rune >= 0x3400 && rune <= 0x4dbf) ||
      (rune >= 0x4e00 && rune <= 0x9fff) ||
      (rune >= 0xac00 && rune <= 0xd7a3);
}

bool _isCombiningMark(int rune) {
  return (rune >= 0x0300 && rune <= 0x036f) ||
      (rune >= 0x0483 && rune <= 0x0489) ||
      (rune >= 0x0591 && rune <= 0x05bd) ||
      rune == 0x05bf ||
      (rune >= 0x05c1 && rune <= 0x05c2) ||
      (rune >= 0x05c4 && rune <= 0x05c5) ||
      rune == 0x05c7 ||
      (rune >= 0x0610 && rune <= 0x061a) ||
      (rune >= 0x064b && rune <= 0x065f) ||
      rune == 0x0670 ||
      (rune >= 0x06d6 && rune <= 0x06ed) ||
      (rune >= 0x1ab0 && rune <= 0x1aff) ||
      (rune >= 0x1dc0 && rune <= 0x1dff) ||
      (rune >= 0x20d0 && rune <= 0x20ff) ||
      (rune >= 0xfe20 && rune <= 0xfe2f);
}

bool _hasSupportedCombiningMarks(List<int> runes) {
  final rtl = runes.any(_isRtlRune);
  var previousWasMark = false;
  for (final rune in runes) {
    final mark = _isCombiningMark(rune);
    if (mark &&
        (!rtl || previousWasMark || (rune >= 0x0653 && rune <= 0x0655))) {
      return false;
    }
    previousWasMark = mark;
  }
  return true;
}

bool _hasValidMinimalBidi(List<int> runes) {
  if (!runes.any(_isRtlRune)) {
    return true;
  }
  if (!_isRtlLetter(runes.first)) {
    return false;
  }
  var last = runes.last;
  for (
    var index = runes.length - 1;
    index >= 0 && _isCombiningMark(last);
    index--
  ) {
    if (index == 0) {
      return false;
    }
    last = runes[index - 1];
  }
  if (!_isRtlLetter(last) && !_isIdnaDigit(last)) {
    return false;
  }
  if (runes.any(_isLtrLetter)) {
    return false;
  }
  final hasArabicIndic = runes.any((rune) => rune >= 0x0660 && rune <= 0x0669);
  final hasExtendedArabicIndic = runes.any(
    (rune) => rune >= 0x06f0 && rune <= 0x06f9,
  );
  return !(hasArabicIndic && hasExtendedArabicIndic);
}

bool _isRtlRune(int rune) {
  return (rune >= 0x0590 && rune <= 0x08ff) ||
      (rune >= 0xfb1d && rune <= 0xfdff) ||
      (rune >= 0xfe70 && rune <= 0xfeff) ||
      (rune >= 0x1ee00 && rune <= 0x1eeff);
}

bool _isRtlLetter(int rune) {
  return _isRtlRune(rune) &&
      !_isCombiningMark(rune) &&
      !_isIdnaDigit(rune) &&
      rune != 0x060c &&
      rune != 0x061b &&
      rune != 0x061f;
}

bool _isLtrLetter(int rune) {
  return (rune >= 0x41 && rune <= 0x5a) ||
      (rune >= 0x61 && rune <= 0x7a) ||
      (rune >= 0x00c0 && rune <= 0x02af) ||
      (rune >= 0x0370 && rune <= 0x058f);
}

bool _isIdnaDigit(int rune) {
  return (rune >= 0x30 && rune <= 0x39) ||
      (rune >= 0x0660 && rune <= 0x0669) ||
      (rune >= 0x06f0 && rune <= 0x06f9);
}

List<int>? _punycodeDecode(String input) {
  const base = 36;
  const tMin = 1;
  const tMax = 26;
  const initialBias = 72;
  const initialCodePoint = 0x80;
  const maxDelta = 0x7fffffff;

  if (input.isEmpty) {
    return null;
  }
  final output = <int>[];
  final delimiter = input.lastIndexOf('-');
  var inputIndex = 0;
  if (delimiter >= 0) {
    for (var index = 0; index < delimiter; index++) {
      final code = input.codeUnitAt(index);
      if (code > 0x7f) {
        return null;
      }
      output.add(code);
    }
    inputIndex = delimiter + 1;
  }

  var codePoint = initialCodePoint;
  var delta = 0;
  var bias = initialBias;
  while (inputIndex < input.length) {
    final oldDelta = delta;
    var weight = 1;
    for (var k = base; ; k += base) {
      if (inputIndex >= input.length) {
        return null;
      }
      final digit = _punycodeDigitValue(input.codeUnitAt(inputIndex++));
      if (digit == null || digit > (maxDelta - delta) ~/ weight) {
        return null;
      }
      delta += digit * weight;
      final threshold = k <= bias
          ? tMin
          : k >= bias + tMax
          ? tMax
          : k - bias;
      if (digit < threshold) {
        break;
      }
      final factor = base - threshold;
      if (weight > maxDelta ~/ factor) {
        return null;
      }
      weight *= factor;
    }

    final outputLength = output.length + 1;
    bias = _adaptPunycodeBias(delta - oldDelta, outputLength, oldDelta == 0);
    final increment = delta ~/ outputLength;
    if (increment > 0x10ffff - codePoint) {
      return null;
    }
    codePoint += increment;
    if (codePoint >= 0xd800 && codePoint <= 0xdfff) {
      return null;
    }
    delta %= outputLength;
    output.insert(delta, codePoint);
    delta++;
  }
  return output;
}

int? _punycodeDigitValue(int code) {
  if (code >= 0x61 && code <= 0x7a) {
    return code - 0x61;
  }
  if (code >= 0x30 && code <= 0x39) {
    return code - 0x30 + 26;
  }
  return null;
}

String _punycodeEncode(List<int> input) {
  const base = 36;
  const tMin = 1;
  const tMax = 26;
  const initialBias = 72;
  const initialCodePoint = 0x80;

  final output = StringBuffer();
  for (final codePoint in input) {
    if (codePoint < initialCodePoint) {
      output.writeCharCode(codePoint);
    }
  }
  final basicCount = output.length;
  var handled = basicCount;
  if (basicCount != 0) {
    output.write('-');
  }

  var codePoint = initialCodePoint;
  var delta = 0;
  var bias = initialBias;
  while (handled < input.length) {
    var next = 0x110000;
    for (final candidate in input) {
      if (candidate >= codePoint && candidate < next) {
        next = candidate;
      }
    }
    delta += (next - codePoint) * (handled + 1);
    codePoint = next;
    for (final candidate in input) {
      if (candidate < codePoint) {
        delta++;
      }
      if (candidate != codePoint) {
        continue;
      }
      var quotient = delta;
      for (var k = base; ; k += base) {
        final threshold = k <= bias
            ? tMin
            : k >= bias + tMax
            ? tMax
            : k - bias;
        if (quotient < threshold) {
          break;
        }
        output.write(
          _punycodeDigit(
            threshold + (quotient - threshold) % (base - threshold),
          ),
        );
        quotient = (quotient - threshold) ~/ (base - threshold);
      }
      output.write(_punycodeDigit(quotient));
      bias = _adaptPunycodeBias(delta, handled + 1, handled == basicCount);
      delta = 0;
      handled++;
    }
    delta++;
    codePoint++;
  }
  return output.toString();
}

int _adaptPunycodeBias(int delta, int codePointCount, bool firstTime) {
  const base = 36;
  const tMin = 1;
  const tMax = 26;
  const skew = 38;
  const damp = 700;

  var adapted = firstTime ? delta ~/ damp : delta ~/ 2;
  adapted += adapted ~/ codePointCount;
  var offset = 0;
  while (adapted > ((base - tMin) * tMax) ~/ 2) {
    adapted ~/= base - tMin;
    offset += base;
  }
  return offset + ((base - tMin + 1) * adapted) ~/ (adapted + skew);
}

String _punycodeDigit(int digit) {
  return String.fromCharCode(digit < 26 ? 0x61 + digit : 0x30 + digit - 26);
}

/// Whether an IPv6 address embeds an IPv4 endpoint in the mapped prefix.
bool isIpv4Mapped(WASIIpAddress address) {
  if (address.family != WASIIpAddressFamily.ipv6) {
    return false;
  }
  final parts = address.parts;
  return parts[0] == 0 &&
      parts[1] == 0 &&
      parts[2] == 0 &&
      parts[3] == 0 &&
      parts[4] == 0 &&
      parts[5] == 0xffff;
}

final RegExp _decimalDigits = RegExp(r'^[0-9]+$');
final RegExp _hexDigits = RegExp(r'^[0-9a-fA-F]+$');
final RegExp _invalidIpv4Candidate = RegExp(
  r'^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$',
);
