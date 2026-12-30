import '../../component/model.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/http.dart';
import 'values.dart' as wit;

/// Nominal field handles belong to their own host even when values are shared.
final class HttpFieldsBinding {
  /// Defines the resource in [table] under the baseline WIT package.
  HttpFieldsBinding(this.table, this.version)
    : type = table.defineType<WASIHttpFields>(
        'wasi:http/types@$version.fields',
      );

  /// Host-wide handle table.
  final ComponentResourceTable table;

  /// Baseline WIT version.
  final String version;

  /// Nominal type used for borrows, ownership transfer and drop.
  final ComponentResourceType<WASIHttpFields> type;

  /// Inserts a host value and transfers ownership to the table.
  int insert(WASIHttpFields fields) => table.insert(type, fields);

  /// Accesses the fields without taking ownership.
  WASIHttpFields get(int handle) => table.get(type, handle);

  /// Transfers ownership out of the table.
  WASIHttpFields take(int handle) => table.take(type, handle);

  /// Common field operations plus the profile's enumeration and removal APIs.
  Map<String, WitAdapterCallback> get imports => {
    'wasi:http/types@$version.[constructor]fields': (_) =>
        insert(WASIHttpFields()),
    'wasi:http/types@$version.fields.from-list': (args) =>
        _fieldsFromList(args.single),
    'wasi:http/types@$version.fields.get': (args) =>
        _fieldsGet(wit.handle(args[0]), args[1] as String),
    'wasi:http/types@$version.fields.has': (args) =>
        get(wit.handle(args[0])).has(args[1] as String),
    'wasi:http/types@$version.fields.set': (args) => _headerMutationResult(
      get(
        wit.handle(args[0]),
      ).set(args[1] as String, _fieldValuesFromData(args[2])),
    ),
    'wasi:http/types@$version.fields.delete': (args) => _headerMutationResult(
      get(wit.handle(args[0])).delete(args[1] as String),
    ),
    if (version == '0.3.0')
      'wasi:http/types@0.3.0.fields.get-and-delete': (args) =>
          _fieldsGetAndDelete(wit.handle(args[0]), args[1] as String),
    'wasi:http/types@$version.fields.append': (args) => _headerMutationResult(
      get(wit.handle(args[0])).append(
        args[1] as String,
        wit.u8ListFromData(args[2]),
        preserveCase: version == '0.3.0',
      ),
    ),
    if (version == '0.2.0')
      'wasi:http/types@0.2.0.fields.entries': (args) =>
          _fieldsEntriesData(get(wit.handle(args.single)).entries)
    else
      'wasi:http/types@0.3.0.fields.copy-all': (args) =>
          _fieldsEntriesData(get(wit.handle(args.single)).entries),
    'wasi:http/types@$version.fields.clone': (args) =>
        insert(get(wit.handle(args.single)).mutableClone()),
  };

  ComponentValueData _fieldsFromList(Object? value) {
    final entries = _fieldEntriesFromData(value);
    if (entries.any(
      (entry) =>
          !validHttpToken(entry.name) || !validHttpFieldValue(entry.value),
    )) {
      return wit.result(false, _headerErrorData('invalid-syntax'));
    }
    return wit.ok(wit.integerData(insert(WASIHttpFields(entries: entries))));
  }

  ComponentValueData _fieldsGet(int handle, String name) {
    return wit.list([
      for (final value in get(handle).values(name)) wit.u8ListData(value),
    ]);
  }

  ComponentValueData _fieldsGetAndDelete(int handle, String name) {
    final fields = get(handle);
    final values = fields.values(name);
    final error = fields.delete(name);
    if (error != null) {
      return wit.result(false, _headerErrorData(error));
    }
    return wit.ok(
      wit.list([for (final value in values) wit.u8ListData(value)]),
    );
  }

  ComponentValueData _headerMutationResult(String? error) {
    return error == null
        ? wit.unitOk()
        : wit.result(false, _headerErrorData(error));
  }

  ComponentValueData _headerErrorData(String code) {
    const cases = [
      'invalid-syntax',
      'forbidden',
      'immutable',
      'size-exceeded',
      'other',
    ];
    final index = cases.indexOf(code);
    if (index < 0 || (version == '0.2.0' && index > 2)) {
      throw StateError('Unsupported header error: $code.');
    }
    return wit.variant(code, index, code == 'other' ? wit.none() : null);
  }
}

/// Decodes a request method.
WASIHttpMethod? methodFromData(Object? value) {
  final data = wit.variantData(value);
  final label = data.label ?? wit.caseLabel(_httpMethodCases, data.index);
  if (label == 'other') {
    final token = wit.stringFromData(data.associatedValue);
    return token == null ? null : WASIHttpMethod.other(token);
  }
  if (_httpMethodCases.contains(label)) {
    return WASIHttpMethod.standard(label);
  }
  return null;
}

/// Encodes a request method.
ComponentValueData methodData(WASIHttpMethod method) {
  final index = _httpMethodCases.indexOf(method.label);
  return wit.variant(
    method.label,
    index,
    method.other == null ? null : wit.stringData(method.other!),
  );
}

WASIHttpScheme? _schemeFromData(Object? value) {
  final data = wit.variantData(value);
  final label = data.label ?? wit.caseLabel(_httpSchemeCases, data.index);
  if (label == 'other') {
    final scheme = wit.stringFromData(data.associatedValue);
    return scheme == null ? null : WASIHttpScheme.other(scheme);
  }
  if (label == 'HTTP' || label == 'HTTPS') {
    return WASIHttpScheme.standard(label);
  }
  return null;
}

ComponentValueData _schemeData(WASIHttpScheme scheme) {
  final index = _httpSchemeCases.indexOf(scheme.label);
  return wit.variant(
    scheme.label,
    index,
    scheme.other == null ? null : wit.stringData(scheme.other!),
  );
}

/// Decodes an optional request scheme.
WASIHttpScheme? optionalSchemeFromData(Object? value) {
  final data = wit.optionData(value);
  return wit.optionIsSome(data) ? _schemeFromData(data.associatedValue) : null;
}

/// Encodes an optional request scheme.
ComponentValueData optionalScheme(WASIHttpScheme? scheme) =>
    scheme == null ? wit.none() : wit.some(_schemeData(scheme));

/// Decodes an optional string.
String? optionalStringFromData(Object? value) {
  final data = wit.optionData(value);
  return wit.optionIsSome(data)
      ? wit.stringFromData(data.associatedValue)
      : null;
}

/// Encodes an optional string.
ComponentValueData optionalString(String? value) =>
    value == null ? wit.none() : wit.some(wit.stringData(value));

/// Decodes an optional timeout.
BigInt? optionalDurationFromData(Object? value) {
  final data = wit.optionData(value);
  return wit.optionIsSome(data) ? wit.u64(data.associatedValue) : null;
}

/// Encodes an optional timeout.
ComponentValueData optionalDuration(BigInt? value) =>
    value == null ? wit.none() : wit.some(wit.integerData(value));

List<WASIHttpFieldEntry> _fieldEntriesFromData(Object? value) {
  final list = wit.listData(value);
  return [
    for (final item in list.items)
      WASIHttpFieldEntry(
        wit.stringFromData(wit.tupleData(item).items[0])!,
        wit.u8ListFromData(wit.tupleData(item).items[1]),
      ),
  ];
}

List<List<int>> _fieldValuesFromData(Object? value) {
  final list = wit.listData(value);
  return [for (final item in list.items) wit.u8ListFromData(item)];
}

ComponentValueData _fieldsEntriesData(List<WASIHttpFieldEntry> entries) {
  return wit.list([
    for (final entry in entries)
      wit.tuple(<ComponentValueData>[
        wit.stringData(entry.name),
        wit.u8ListData(entry.value),
      ]),
  ]);
}

/// Decodes the common HTTP error variant.
String errorCodeFromData(Object? value) {
  final data = wit.variantData(value);
  return data.label ?? wit.caseLabel(httpErrorCodeCases, data.index);
}

/// Builds an HTTP failure result including the required payload.
ComponentValueData errorCodeResult(String code) =>
    wit.result(false, errorCodeData(code));

/// Encodes an HTTP error with its canonical payload.
ComponentValueData errorCodeData(String code) {
  final knownIndex = httpErrorCodeCases.indexOf(code);
  final index = knownIndex < 0 ? httpErrorCodeCases.length - 1 : knownIndex;
  final label = httpErrorCodeCases[index];
  return wit.variant(label, index, _httpErrorCodePayload(label));
}

ComponentValueData? _httpErrorCodePayload(String code) {
  return switch (code) {
    'DNS-error' || 'TLS-alert-received' => wit.record([wit.none(), wit.none()]),
    'HTTP-request-trailer-size' ||
    'HTTP-response-header-size' ||
    'HTTP-response-trailer-size' => wit.record([wit.none(), wit.none()]),
    'HTTP-request-body-size' ||
    'HTTP-request-header-section-size' ||
    'HTTP-request-header-size' ||
    'HTTP-request-trailer-section-size' ||
    'HTTP-response-header-section-size' ||
    'HTTP-response-body-size' ||
    'HTTP-response-trailer-section-size' ||
    'HTTP-response-transfer-coding' ||
    'HTTP-response-content-coding' ||
    'internal-error' => wit.none(),
    _ => null,
  };
}

const List<String> _httpMethodCases = <String>[
  'get',
  'head',
  'post',
  'put',
  'delete',
  'connect',
  'options',
  'trace',
  'patch',
  'other',
];

const List<String> _httpSchemeCases = <String>['HTTP', 'HTTPS', 'other'];

/// Canonical order of error cases shared by both HTTP worlds.
const List<String> httpErrorCodeCases = <String>[
  'DNS-timeout',
  'DNS-error',
  'destination-not-found',
  'destination-unavailable',
  'destination-IP-prohibited',
  'destination-IP-unroutable',
  'connection-refused',
  'connection-terminated',
  'connection-timeout',
  'connection-read-timeout',
  'connection-write-timeout',
  'connection-limit-reached',
  'TLS-protocol-error',
  'TLS-certificate-error',
  'TLS-alert-received',
  'HTTP-request-denied',
  'HTTP-request-length-required',
  'HTTP-request-body-size',
  'HTTP-request-method-invalid',
  'HTTP-request-URI-invalid',
  'HTTP-request-URI-too-long',
  'HTTP-request-header-section-size',
  'HTTP-request-header-size',
  'HTTP-request-trailer-section-size',
  'HTTP-request-trailer-size',
  'HTTP-response-incomplete',
  'HTTP-response-header-section-size',
  'HTTP-response-header-size',
  'HTTP-response-body-size',
  'HTTP-response-trailer-section-size',
  'HTTP-response-trailer-size',
  'HTTP-response-transfer-coding',
  'HTTP-response-content-coding',
  'HTTP-response-timeout',
  'HTTP-upgrade-failed',
  'HTTP-protocol-error',
  'loop-detected',
  'configuration-error',
  'internal-error',
];
