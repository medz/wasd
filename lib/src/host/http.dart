/// Result returned by WASI HTTP backends.
final class WASIHttpResult<T> {
  const WASIHttpResult._(this.value, this.errorCode);

  /// Creates a successful HTTP backend result.
  const WASIHttpResult.ok(T value) : this._(value, null);

  /// Creates an HTTP backend error result.
  const WASIHttpResult.error(String errorCode) : this._(null, errorCode);

  /// Successful value, when [isOk] is true.
  final T? value;

  /// `wasi:http/types.error-code` label, when [isOk] is false.
  final String? errorCode;

  /// Whether this result is successful.
  bool get isOk => errorCode == null;
}

/// HTTP fields resource.
final class WASIHttpFields {
  /// Creates HTTP fields from [entries].
  WASIHttpFields({
    List<WASIHttpFieldEntry> entries = const <WASIHttpFieldEntry>[],
    this.mutable = true,
  }) : _entries = <WASIHttpFieldEntry>[
         for (final entry in entries)
           WASIHttpFieldEntry(entry.name, List<int>.unmodifiable(entry.value)),
       ];

  final List<WASIHttpFieldEntry> _entries;

  /// Whether mutation APIs are allowed.
  final bool mutable;

  /// Returns all entries in serialization order.
  List<WASIHttpFieldEntry> get entries =>
      List<WASIHttpFieldEntry>.unmodifiable(_entries);

  /// Returns an immutable clone.
  WASIHttpFields immutableClone() =>
      WASIHttpFields(entries: _entries, mutable: false);

  /// Returns a mutable clone.
  WASIHttpFields mutableClone() => WASIHttpFields(entries: _entries);

  /// Returns all values for [name], matching names case-insensitively.
  List<List<int>> values(String name) {
    if (!validHttpToken(name)) {
      return const <List<int>>[];
    }
    final key = name.toLowerCase();
    return [
      for (final entry in _entries)
        if (entry.name.toLowerCase() == key) entry.value,
    ];
  }

  /// Returns whether [name] has at least one value.
  bool has(String name) {
    if (!validHttpToken(name)) return false;
    final key = name.toLowerCase();
    return _entries.any((entry) => entry.name.toLowerCase() == key);
  }

  /// Replaces all values for [name].
  String? set(String name, List<List<int>> values) {
    final validation = _validateMutation(name, values);
    if (validation != null) {
      return validation;
    }
    final key = name.toLowerCase();
    _entries.removeWhere((entry) => entry.name.toLowerCase() == key);
    _entries.addAll([
      for (final value in values)
        WASIHttpFieldEntry(name, List<int>.unmodifiable(value)),
    ]);
    return null;
  }

  /// Deletes all values for [name].
  String? delete(String name) {
    final validation = _validateMutation(name, const <List<int>>[]);
    if (validation != null) {
      return validation;
    }
    final key = name.toLowerCase();
    _entries.removeWhere((entry) => entry.name.toLowerCase() == key);
    return null;
  }

  /// Appends one value for [name].
  ///
  /// With [preserveCase], a repeated name uses the original field's spelling.
  String? append(String name, List<int> value, {bool preserveCase = false}) {
    final validation = _validateMutation(name, <List<int>>[value]);
    if (validation != null) {
      return validation;
    }
    if (preserveCase) {
      final key = name.toLowerCase();
      name =
          _entries
              .where((entry) => entry.name.toLowerCase() == key)
              .firstOrNull
              ?.name ??
          name;
    }
    _entries.add(WASIHttpFieldEntry(name, List<int>.unmodifiable(value)));
    return null;
  }

  String? _validateMutation(String name, List<List<int>> values) {
    if (!mutable) {
      return 'immutable';
    }
    if (!validHttpToken(name) ||
        values.any((value) => !validHttpFieldValue(value))) {
      return 'invalid-syntax';
    }
    return null;
  }
}

/// One HTTP field name/value pair.
final class WASIHttpFieldEntry {
  /// Creates a field entry.
  const WASIHttpFieldEntry(this.name, this.value);

  /// Field name.
  final String name;

  /// Raw field value bytes.
  final List<int> value;
}

/// HTTP request method.
final class WASIHttpMethod {
  const WASIHttpMethod._(this.label, this.other);

  /// Creates a standard method.
  const WASIHttpMethod.standard(String label) : this._(label, null);

  /// Creates a custom method token.
  const WASIHttpMethod.other(String value) : this._('other', value);

  /// WIT variant label.
  final String label;

  /// Custom token for `other`.
  final String? other;

  /// HTTP wire method.
  String get wireName => other ?? label.toUpperCase();
}

/// HTTP URI scheme.
final class WASIHttpScheme {
  const WASIHttpScheme._(this.label, this.other);

  /// Creates a standard scheme.
  const WASIHttpScheme.standard(String label) : this._(label, null);

  /// Creates a custom scheme.
  const WASIHttpScheme.other(String value) : this._('other', value);

  /// WIT variant label.
  final String label;

  /// Custom scheme for `other`.
  final String? other;

  /// URI scheme text.
  String get wireName => other ?? label.toLowerCase();
}

/// HTTP request transport options.
final class WASIHttpRequestOptions {
  /// Creates mutable request options.
  WASIHttpRequestOptions({
    this.connectTimeout,
    this.firstByteTimeout,
    this.betweenBytesTimeout,
    this.mutable = true,
  });

  /// Connect timeout in nanoseconds.
  BigInt? connectTimeout;

  /// Timeout to the first response byte in nanoseconds.
  BigInt? firstByteTimeout;

  /// Timeout between response chunks in nanoseconds.
  BigInt? betweenBytesTimeout;

  /// Whether setters may mutate this resource.
  final bool mutable;

  /// Returns an immutable copy for attachment to a request.
  WASIHttpRequestOptions immutableClone() {
    return WASIHttpRequestOptions(
      connectTimeout: connectTimeout,
      firstByteTimeout: firstByteTimeout,
      betweenBytesTimeout: betweenBytesTimeout,
      mutable: false,
    );
  }

  /// Returns a mutable deep copy.
  WASIHttpRequestOptions mutableClone() {
    return WASIHttpRequestOptions(
      connectTimeout: connectTimeout,
      firstByteTimeout: firstByteTimeout,
      betweenBytesTimeout: betweenBytesTimeout,
    );
  }
}

/// Parses one unambiguous content length across all header fields.
({BigInt? value, bool invalid}) httpContentLength(WASIHttpFields fields) {
  final values = <BigInt>[];
  for (final rawValue in fields.values('content-length')) {
    for (final part in String.fromCharCodes(rawValue).split(',')) {
      final text = part.trim();
      if (text.isEmpty || text.codeUnits.any((code) => !_isDigit(code))) {
        return (value: null, invalid: true);
      }
      values.add(BigInt.parse(text));
    }
  }
  if (values.isEmpty) {
    return (value: null, invalid: false);
  }
  final expected = values.first;
  return values.every((value) => value == expected)
      ? (value: expected, invalid: false)
      : (value: null, invalid: true);
}

/// Validates outgoing requests before passing them to a transport.
String? validateHttpRequest(
  WASIHttpScheme? protocol,
  String? authority,
  WASIHttpFields headers,
) {
  final scheme = protocol?.wireName.toLowerCase() ?? 'http';
  final isHttp = scheme == 'http' || scheme == 'https';
  if (isHttp && authority == null) {
    return 'HTTP-request-URI-invalid';
  }
  if (authority != null &&
      (!validHttpAuthority(authority) || (isHttp && authority.contains('@')))) {
    return 'HTTP-request-URI-invalid';
  }
  if (headers.has('host')) {
    return 'HTTP-request-denied';
  }
  if (httpContentLength(headers).invalid) {
    return 'HTTP-request-body-size';
  }
  return null;
}

/// Checks encoded URI paths (0.2) or the relaxed path syntax (0.3).
bool validHttpPath(String value, {required bool encoded}) {
  for (var index = 0; index < value.length; index++) {
    final code = value.codeUnitAt(index);
    if (!encoded && (code >= 0x80 || code == 37)) continue;
    if (code == 37) {
      if (index + 2 >= value.length ||
          !_isHexDigit(value.codeUnitAt(index + 1)) ||
          !_isHexDigit(value.codeUnitAt(index + 2))) {
        return false;
      }
      index += 2;
      continue;
    }
    if (!_isUriPchar(code) && code != 47 && code != 63) {
      return false;
    }
  }
  return true;
}

/// Checks an HTTP authority without the scheme and path.
bool validHttpAuthority(String value) {
  if (value.isEmpty) {
    return false;
  }
  for (var index = 0; index < value.length; index++) {
    final code = value.codeUnitAt(index);
    if (code == 37) {
      if (index + 2 >= value.length ||
          !_isHexDigit(value.codeUnitAt(index + 1)) ||
          !_isHexDigit(value.codeUnitAt(index + 2))) {
        return false;
      }
      index += 2;
      continue;
    }
    if (!_isUriPchar(code) && code != 91 && code != 93) {
      return false;
    }
  }
  final uri = Uri.tryParse('http://$value/');
  return uri != null &&
      uri.hasAuthority &&
      uri.host.isNotEmpty &&
      uri.path == '/' &&
      !uri.hasQuery &&
      !uri.hasFragment;
}

/// Checks a URI scheme token.
bool validHttpScheme(String scheme) {
  if (scheme.isEmpty || !_isAlpha(scheme.codeUnitAt(0))) {
    return false;
  }
  for (var index = 1; index < scheme.length; index++) {
    final code = scheme.codeUnitAt(index);
    if (!_isAlpha(code) &&
        !_isDigit(code) &&
        code != 43 &&
        code != 45 &&
        code != 46) {
      return false;
    }
  }
  return true;
}

/// Checks a field name or method token.
bool validHttpToken(String name) {
  return name.isNotEmpty && name.codeUnits.every(_isTokenChar);
}

/// Accepts HTTP field content including horizontal tabs and opaque bytes.
bool validHttpFieldValue(List<int> value) {
  return value.every(
    (byte) =>
        byte == 9 ||
        (byte >= 32 && byte <= 126) ||
        (byte >= 128 && byte <= 255),
  );
}

bool _isTokenChar(int code) {
  return _isAlpha(code) ||
      _isDigit(code) ||
      const <int>{
        33,
        35,
        36,
        37,
        38,
        39,
        42,
        43,
        45,
        46,
        94,
        95,
        96,
        124,
        126,
      }.contains(code);
}

bool _isUriPchar(int code) {
  return _isAlpha(code) ||
      _isDigit(code) ||
      const <int>{
        33,
        36,
        38,
        39,
        40,
        41,
        42,
        43,
        44,
        45,
        46,
        58,
        59,
        61,
        64,
        95,
        126,
      }.contains(code);
}

bool _isHexDigit(int code) {
  return _isDigit(code) ||
      (code >= 65 && code <= 70) ||
      (code >= 97 && code <= 102);
}

bool _isAlpha(int code) {
  return (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
}

bool _isDigit(int code) => code >= 48 && code <= 57;
