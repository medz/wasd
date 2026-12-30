import 'dart:typed_data';

/// Retains binding types without keeping the code, data or custom sections.
final class ExportMetadataCollector {
  ExportMetadataCollector({bool copy = true}) : _copy = copy;

  final bool _copy;
  final _sections = <int, BytesBuilder>{};
  var _headerRemaining = 8;
  int? _sectionId;
  var _length = 0;
  var _multiplier = 1;
  var _remaining = 0;
  var _invalid = false;

  void add(List<int> chunk) {
    if (_invalid) return;
    final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
    var offset = 0;
    while (offset < bytes.length) {
      if (_headerRemaining > 0) {
        final count = _headerRemaining < bytes.length - offset
            ? _headerRemaining
            : bytes.length - offset;
        _headerRemaining -= count;
        offset += count;
      } else if (_remaining > 0) {
        final count = _remaining < bytes.length - offset
            ? _remaining
            : bytes.length - offset;
        _sections[_sectionId]?.add(
          Uint8List.sublistView(bytes, offset, offset + count),
        );
        _remaining -= count;
        offset += count;
        if (_remaining == 0) _sectionId = null;
      } else if (_sectionId == null) {
        _sectionId = bytes[offset++];
        _length = 0;
        _multiplier = 1;
      } else {
        final byte = bytes[offset++];
        _length += (byte & 0x7f) * _multiplier;
        if (_multiplier == 0x10000000 && byte > 0x0f) {
          _invalid = true;
          return;
        }
        if ((byte & 0x80) != 0) {
          _multiplier *= 128;
          continue;
        }
        final sectionId = _sectionId!;
        if ((sectionId >= 1 && sectionId <= 7) || sectionId == 13) {
          _sections[sectionId] = BytesBuilder(copy: _copy);
        }
        _remaining = _length;
        if (_remaining == 0) _sectionId = null;
      }
    }
  }

  Map<int, Uint8List> finish() {
    if (_invalid || _headerRemaining != 0 || _sectionId != null) {
      return const {};
    }
    return {
      for (final entry in _sections.entries)
        entry.key: _copy ? entry.value.takeBytes() : entry.value.toBytes(),
    };
  }
}
