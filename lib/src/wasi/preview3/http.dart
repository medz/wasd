import 'dart:async';

import '../../component/async_values.dart';
import '../../component/model.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/http.dart';
import '../component/http.dart' as http;
import '../component/values.dart' as wit;

/// Unified Preview3 HTTP request resource.
final class WASIPreview3HttpRequest {
  /// Creates a request owned by a host or transport.
  WASIPreview3HttpRequest({
    required WASIHttpFields headers,
    this.contents,
    required this.trailers,
    WASIHttpRequestOptions? options,
    ComponentFuture<ComponentValueData>? transmissionResult,
    void Function()? onDrop,
    WASIHttpFields Function(int handle)? takeTrailers,
  }) : headers = headers.immutableClone(),
       options = options?.immutableClone(),
       _transmissionResult = transmissionResult,
       _onDrop = onDrop,
       _takeTrailers = takeTrailers;

  /// Creates a request whose body has no trailers.
  factory WASIPreview3HttpRequest.noTrailers({
    required WASIHttpFields headers,
    ComponentStream<int>? contents,
    WASIHttpRequestOptions? options,
    void Function()? onDrop,
  }) {
    return WASIPreview3HttpRequest(
      headers: headers,
      contents: contents,
      trailers: _completedTrailersFuture(),
      options: options,
      onDrop: onDrop,
    );
  }

  /// Request method, initially `GET`.
  WASIHttpMethod method = const WASIHttpMethod.standard('get');

  /// Request path and query, or null for an empty target.
  String? pathWithQuery;

  /// Request URI scheme.
  WASIHttpScheme? scheme;

  /// Request authority.
  String? authority;

  /// Immutable request headers.
  final WASIHttpFields headers;

  /// Optional request body stream.
  final ComponentStream<int>? contents;

  /// Body trailers completion supplied with this request.
  final ComponentFuture<ComponentValueData> trailers;

  /// Immutable transport options.
  final WASIHttpRequestOptions? options;

  final ComponentFuture<ComponentValueData>? _transmissionResult;
  final WASIHttpFields Function(int handle)? _takeTrailers;
  void Function()? _onDrop;
  bool _bodyConsumed = false;
  bool _trailersRead = false;

  /// Completes the future returned by `request.new`.
  void completeTransmission(WASIHttpResult<void> result) {
    final future = _transmissionResult;
    if (future == null || !future.writable.canComplete) {
      return;
    }
    future.writable.complete(
      result.isOk ? wit.unitOk() : http.errorCodeResult(result.errorCode!),
    );
  }

  /// Cancels transport work and releases unconsumed async endpoints.
  void cancel() => _drop();

  /// Resolves and takes the trailers supplied with this request.
  Future<WASIHttpResult<WASIHttpFields?>> readTrailers() async {
    if (_trailersRead) {
      throw StateError('WASI HTTP request trailers were already read.');
    }
    _trailersRead = true;
    try {
      return _takeTrailersResult(
        await trailers.readable.readWhenReady(),
        _takeTrailers,
      );
    } finally {
      trailers.readable.drop();
    }
  }

  List<Object?> _consumeBody(ComponentReadableFuture<Object?> handlingResult) {
    if (_bodyConsumed) {
      throw StateError('WASI HTTP request body was already consumed.');
    }
    _bodyConsumed = true;
    final contents = this.contents ?? _closedByteStream('http-request-body');
    _watchHandlingResult(handlingResult);
    return <Object?>[contents, trailers];
  }

  void _watchHandlingResult(ComponentReadableFuture<Object?> handlingResult) {
    unawaited(() async {
      var failed = false;
      try {
        final result = await handlingResult.readWhenReady();
        failed = !wit.resultIsOk(wit.resultData(result));
      } on Object {
        failed = true;
      } finally {
        _releaseHttpHandlingResult(handlingResult);
      }
      if (failed) {
        try {
          _drop();
        } on Object {
          // Background cleanup must not surface host callback failures.
        }
      }
    }());
  }

  void _drop() {
    final onDrop = _onDrop;
    _onDrop = null;
    _invokeHttpDropCallback(onDrop);
    if (!_bodyConsumed) {
      final body = contents;
      if (body != null &&
          !body.readable.isCancelled &&
          !body.readable.isDropped) {
        body.readable.cancel();
      }
      if (!trailers.readable.isCancelled && !trailers.readable.isDropped) {
        if (trailers.readable.isReady) {
          trailers.readable.drop();
        } else {
          trailers.readable.cancel();
        }
      }
    }
    completeTransmission(const WASIHttpResult<void>.error('internal-error'));
  }
}

/// Unified Preview3 HTTP response resource.
final class WASIPreview3HttpResponse {
  /// Creates a response owned by a host or transport.
  WASIPreview3HttpResponse({
    required WASIHttpFields headers,
    this.contents,
    required this.trailers,
    ComponentFuture<ComponentValueData>? transmissionResult,
    void Function()? onDrop,
    WASIHttpFields Function(int handle)? takeTrailers,
  }) : headers = headers.immutableClone(),
       _transmissionResult = transmissionResult,
       _onDrop = onDrop,
       _takeTrailers = takeTrailers;

  /// Creates a response whose body has no trailers.
  factory WASIPreview3HttpResponse.noTrailers({
    required WASIHttpFields headers,
    ComponentStream<int>? contents,
    void Function()? onDrop,
  }) {
    return WASIPreview3HttpResponse(
      headers: headers,
      contents: contents,
      trailers: _completedTrailersFuture(),
      onDrop: onDrop,
    );
  }

  /// HTTP status code, initially 200.
  int statusCode = 200;

  /// Immutable response headers.
  final WASIHttpFields headers;

  /// Optional response body stream.
  final ComponentStream<int>? contents;

  /// Body trailers completion supplied with this response.
  final ComponentFuture<ComponentValueData> trailers;

  final ComponentFuture<ComponentValueData>? _transmissionResult;
  final WASIHttpFields Function(int handle)? _takeTrailers;
  ComponentResourceScopeLease? _resourceScopeLease;
  Future<void>? _transmissionCompletion;
  void Function()? _onDrop;
  bool _bodyConsumed = false;
  bool _trailersRead = false;
  bool _transmissionFinished = false;
  WASIHttpResult<WASIHttpFields?>? _materializedTrailers;

  /// Completes the future returned by `response.new` after guest observation.
  Future<void> completeTransmission(WASIHttpResult<void> result) {
    return _transmissionCompletion ??= _completeTransmission(result);
  }

  Future<void> _completeTransmission(WASIHttpResult<void> result) async {
    final future = _transmissionResult;
    try {
      if (future == null || future.writable.isDropped) {
        return;
      }
      if (future.isCancelled) {
        future.writable.dispose();
        return;
      }
      try {
        await future.writable.completeWhenRead(
          result.isOk ? wit.unitOk() : http.errorCodeResult(result.errorCode!),
        );
      } on ComponentAsyncEndpointStateError catch (error) {
        if (error.failure != ComponentAsyncEndpointFailure.dropped &&
            error.failure != ComponentAsyncEndpointFailure.cancelled) {
          rethrow;
        }
      }
    } finally {
      _transmissionFinished = true;
      _releaseResourceScopeLease();
    }
  }

  /// Cancels transport work and releases unconsumed async endpoints.
  Future<void> cancel() => _drop();

  /// Resolves and takes the trailers supplied with this response.
  Future<WASIHttpResult<WASIHttpFields?>> readTrailers() async {
    if (_trailersRead) {
      throw StateError('WASI HTTP response trailers were already read.');
    }
    _trailersRead = true;
    final materialized = _materializedTrailers;
    if (materialized != null) {
      _materializedTrailers = null;
      return materialized;
    }
    try {
      return _takeTrailersResult(
        await trailers.readable.readWhenReady(),
        _takeTrailers,
      );
    } finally {
      trailers.readable.drop();
    }
  }

  void _materializeReadyTrailers() {
    if (_trailersRead ||
        _materializedTrailers != null ||
        !trailers.readable.isReady) {
      return;
    }
    try {
      _materializedTrailers = _takeTrailersResult(
        trailers.readable.read(),
        _takeTrailers,
      );
    } finally {
      trailers.readable.drop();
    }
  }

  void _attachResourceScopeLease(ComponentResourceScopeLease lease) {
    if (_resourceScopeLease != null) {
      lease.release();
      throw StateError('WASI HTTP response already retains a resource scope.');
    }
    _resourceScopeLease = lease;
    final future = _transmissionResult;
    if (_transmissionFinished ||
        future == null ||
        !future.writable.canComplete) {
      if (future != null && !future.writable.isDropped) {
        future.writable.dispose();
      }
      _releaseResourceScopeLease();
    }
  }

  void _releaseResourceScopeLease() {
    final lease = _resourceScopeLease;
    _resourceScopeLease = null;
    lease?.release();
  }

  List<Object?> _consumeBody(ComponentReadableFuture<Object?> handlingResult) {
    if (_bodyConsumed) {
      throw StateError('WASI HTTP response body was already consumed.');
    }
    _bodyConsumed = true;
    final contents = this.contents ?? _closedByteStream('http-response-body');
    _watchHandlingResult(handlingResult);
    return <Object?>[contents, trailers];
  }

  void _watchHandlingResult(ComponentReadableFuture<Object?> handlingResult) {
    unawaited(() async {
      var failed = false;
      try {
        final result = await handlingResult.readWhenReady();
        failed = !wit.resultIsOk(wit.resultData(result));
      } on Object {
        failed = true;
      } finally {
        _releaseHttpHandlingResult(handlingResult);
      }
      if (failed) {
        try {
          await _drop();
        } on Object {
          // Background cleanup must not surface host callback failures.
        }
      }
    }());
  }

  Future<void> _drop() async {
    final onDrop = _onDrop;
    _onDrop = null;
    _invokeHttpDropCallback(onDrop);
    if (!_bodyConsumed) {
      final body = contents;
      if (body != null &&
          !body.readable.isCancelled &&
          !body.readable.isDropped) {
        body.readable.cancel();
      }
      if (!trailers.readable.isCancelled && !trailers.readable.isDropped) {
        if (trailers.readable.isReady) {
          trailers.readable.drop();
        } else {
          trailers.readable.cancel();
        }
      }
    }
    await completeTransmission(
      const WASIHttpResult<void>.error('internal-error'),
    );
  }
}

/// Backend used by Preview3 `client.send` and imported `handler.handle`.
abstract interface class WASIPreview3HttpBackend {
  /// Handles an owned request and returns an owned response.
  FutureOr<WASIHttpResult<WASIPreview3HttpResponse>> handle(
    WASIPreview3HttpRequest request,
  );
}

/// Backend that rejects every request.
final class WASIPreview3UnsupportedHttpBackend
    implements WASIPreview3HttpBackend {
  /// Creates an unsupported backend.
  const WASIPreview3UnsupportedHttpBackend();

  @override
  WASIHttpResult<WASIPreview3HttpResponse> handle(
    WASIPreview3HttpRequest request,
  ) {
    request.completeTransmission(
      const WASIHttpResult<void>.error('configuration-error'),
    );
    request.cancel();
    return const WASIHttpResult<WASIPreview3HttpResponse>.error(
      'configuration-error',
    );
  }
}

/// WASI 0.3 `wasi:http` host imports.
base class WASIPreview3HttpHost {
  /// Creates a Preview3 HTTP host.
  WASIPreview3HttpHost({
    ComponentResourceTable? table,
    WASIPreview3HttpBackend? clientBackend,
    WASIPreview3HttpBackend? handlerBackend,
    this.maximumRequestTimeoutNanos,
  }) : table = table ?? ComponentResourceTable(),
       clientBackend =
           clientBackend ?? const WASIPreview3UnsupportedHttpBackend(),
       handlerBackend =
           handlerBackend ?? const WASIPreview3UnsupportedHttpBackend();

  /// Shared component resource table.
  final ComponentResourceTable table;

  /// Backend for `wasi:http/client.send`.
  final WASIPreview3HttpBackend clientBackend;

  /// Backend for the handler imported by the middleware world.
  final WASIPreview3HttpBackend handlerBackend;

  /// Largest supported request timeout in nanoseconds.
  final BigInt? maximumRequestTimeoutNanos;

  /// Releases resources created and owned by this host.
  ///
  /// Backends supplied by callers remain owned by their callers.
  void close({bool force = false}) {}

  late final _headers = http.HttpFieldsBinding(table, '0.3.0');
  late final ComponentResourceType<WASIPreview3HttpRequest> _requestType = table
      .defineType<WASIPreview3HttpRequest>(
        'wasi:http/types@0.3.0.request',
        onDrop: (request) => request._drop(),
      );
  late final ComponentResourceType<WASIHttpRequestOptions> _requestOptionsType =
      table.defineType<WASIHttpRequestOptions>(
        'wasi:http/types@0.3.0.request-options',
      );
  late final ComponentResourceType<WASIPreview3HttpResponse> _responseType =
      table.defineType<WASIPreview3HttpResponse>(
        'wasi:http/types@0.3.0.response',
        onDrop: (response) => unawaited(response._drop()),
      );

  /// Stable Preview3 HTTP import callbacks.
  late final Map<String, WitAdapterCallback>
  imports = Map<String, WitAdapterCallback>.unmodifiable({
    ..._headers.imports,
    'wasi:http/types@0.3.0.request.new': (args) => _newRequest(args),
    'wasi:http/types@0.3.0.request.get-method': (args) =>
        http.methodData(_request(wit.handle(args.single)).method),
    'wasi:http/types@0.3.0.request.set-method': (args) =>
        _setRequestMethod(wit.handle(args[0]), args[1]),
    'wasi:http/types@0.3.0.request.get-path-with-query': (args) =>
        http.optionalString(_request(wit.handle(args.single)).pathWithQuery),
    'wasi:http/types@0.3.0.request.set-path-with-query': (args) =>
        _setRequestPath(wit.handle(args[0]), args[1]),
    'wasi:http/types@0.3.0.request.get-scheme': (args) =>
        http.optionalScheme(_request(wit.handle(args.single)).scheme),
    'wasi:http/types@0.3.0.request.set-scheme': (args) =>
        _setRequestScheme(wit.handle(args[0]), args[1]),
    'wasi:http/types@0.3.0.request.get-authority': (args) =>
        http.optionalString(_request(wit.handle(args.single)).authority),
    'wasi:http/types@0.3.0.request.set-authority': (args) =>
        _setRequestAuthority(wit.handle(args[0]), args[1]),
    'wasi:http/types@0.3.0.request.get-options': (args) =>
        _getRequestOptions(wit.handle(args.single)),
    'wasi:http/types@0.3.0.request.get-headers': (args) => _insertChildFields(
      wit.handle(args.single),
      _request(wit.handle(args.single)).headers,
    ),
    'wasi:http/types@0.3.0.request.consume-body': (args) =>
        _consumeRequestBody(wit.handle(args[0]), args[1]),
    'wasi:http/types@0.3.0.request-options.constructor': (_) =>
        _insertRequestOptions(WASIHttpRequestOptions()),
    'wasi:http/types@0.3.0.request-options.get-connect-timeout': (args) =>
        http.optionalDuration(
          _requestOptions(wit.handle(args.single)).connectTimeout,
        ),
    'wasi:http/types@0.3.0.request-options.set-connect-timeout': (args) =>
        _setRequestTimeout(
          wit.handle(args[0]),
          args[1],
          (options, duration) => options.connectTimeout = duration,
        ),
    'wasi:http/types@0.3.0.request-options.get-first-byte-timeout': (args) =>
        http.optionalDuration(
          _requestOptions(wit.handle(args.single)).firstByteTimeout,
        ),
    'wasi:http/types@0.3.0.request-options.set-first-byte-timeout': (args) =>
        _setRequestTimeout(
          wit.handle(args[0]),
          args[1],
          (options, duration) => options.firstByteTimeout = duration,
        ),
    'wasi:http/types@0.3.0.request-options.get-between-bytes-timeout': (args) =>
        http.optionalDuration(
          _requestOptions(wit.handle(args.single)).betweenBytesTimeout,
        ),
    'wasi:http/types@0.3.0.request-options.set-between-bytes-timeout': (args) =>
        _setRequestTimeout(
          wit.handle(args[0]),
          args[1],
          (options, duration) => options.betweenBytesTimeout = duration,
        ),
    'wasi:http/types@0.3.0.request-options.clone': (args) =>
        _insertRequestOptions(
          _requestOptions(wit.handle(args.single)).mutableClone(),
        ),
    'wasi:http/types@0.3.0.response.new': (args) => _newResponse(args),
    'wasi:http/types@0.3.0.response.get-status-code': (args) =>
        _response(wit.handle(args.single)).statusCode,
    'wasi:http/types@0.3.0.response.set-status-code': (args) =>
        _setResponseStatus(wit.handle(args[0]), wit.u16(args[1])),
    'wasi:http/types@0.3.0.response.get-headers': (args) => _insertChildFields(
      wit.handle(args.single),
      _response(wit.handle(args.single)).headers,
    ),
    'wasi:http/types@0.3.0.response.consume-body': (args) =>
        _consumeResponseBody(wit.handle(args[0]), args[1]),
    'wasi:http/client@0.3.0.send': (args) =>
        _dispatch(wit.handle(args.single), clientBackend),
    'wasi:http/handler@0.3.0.handle': (args) =>
        _dispatch(wit.handle(args.single), handlerBackend),
  });

  /// Inserts an owned fields resource.
  int insertFields(WASIHttpFields fields) => _headers.insert(fields);

  /// Inserts an owned request for delivery to a component handler.
  int insertRequest(WASIPreview3HttpRequest request) {
    return table.insert<WASIPreview3HttpRequest>(_requestType, request);
  }

  /// Inserts an owned response.
  int insertResponse(WASIPreview3HttpResponse response) {
    return table.insert<WASIPreview3HttpResponse>(_responseType, response);
  }

  /// Takes an owned response returned by a component handler.
  ///
  /// When [retainResourceScope] is true, the current runtime scope remains
  /// alive until the response transmission result is observed or dropped.
  WASIPreview3HttpResponse takeResponse(
    int handle, {
    bool retainResourceScope = false,
  }) {
    final lease = retainResourceScope ? table.retainCurrentScope() : null;
    final response = table.get<WASIPreview3HttpResponse>(_responseType, handle);
    try {
      response._materializeReadyTrailers();
      final owned = table.takeDetachingChildren<WASIPreview3HttpResponse>(
        _responseType,
        handle,
      );
      if (lease != null) {
        owned._attachResourceScopeLease(lease);
      }
      return owned;
    } catch (_) {
      lease?.release();
      rethrow;
    }
  }

  int _insertChildFields(int parentHandle, WASIHttpFields fields) {
    final handle = insertFields(fields.immutableClone());
    table.attachChild(parentHandle, handle);
    return handle;
  }

  int _insertRequestOptions(WASIHttpRequestOptions options) {
    return table.insert<WASIHttpRequestOptions>(_requestOptionsType, options);
  }

  WASIPreview3HttpRequest _request(int handle) {
    return table.get<WASIPreview3HttpRequest>(_requestType, handle);
  }

  WASIHttpRequestOptions _requestOptions(int handle) {
    return table.get<WASIHttpRequestOptions>(_requestOptionsType, handle);
  }

  WASIPreview3HttpResponse _response(int handle) {
    return table.get<WASIPreview3HttpResponse>(_responseType, handle);
  }

  List<Object?> _newRequest(List<Object?> args) {
    final headersHandle = wit.handle(args[0]);
    final contents = _optionalStreamFromData(args[1], 'http-request-body');
    final trailers = _futureFromData(
      args[2],
      'http-request-trailers',
      onDiscard: _dropTrailersValue,
    );
    final optionsHandle = _optionalHandleFromData(args[3]);
    final headers = _headers.take(headersHandle);
    final options = optionsHandle == null
        ? null
        : _requestOptions(optionsHandle);
    if (optionsHandle != null) {
      table.take<WASIHttpRequestOptions>(_requestOptionsType, optionsHandle);
    }
    final transmission = ComponentFuture<ComponentValueData>(
      'http-request-transmission',
    );
    final request = WASIPreview3HttpRequest(
      headers: headers,
      contents: contents,
      trailers: trailers,
      options: options,
      transmissionResult: transmission,
      takeTrailers: (handle) => _headers.take(handle),
    );
    return <Object?>[insertRequest(request), transmission];
  }

  List<Object?> _newResponse(List<Object?> args) {
    final headersHandle = wit.handle(args[0]);
    final contents = _optionalStreamFromData(args[1], 'http-response-body');
    final trailers = _futureFromData(
      args[2],
      'http-response-trailers',
      onDiscard: _dropTrailersValue,
    );
    final headers = _headers.take(headersHandle);
    final transmission = ComponentFuture<ComponentValueData>(
      'http-response-transmission',
    );
    final response = WASIPreview3HttpResponse(
      headers: headers,
      contents: contents,
      trailers: trailers,
      transmissionResult: transmission,
      takeTrailers: (handle) => _headers.take(handle),
    );
    return <Object?>[insertResponse(response), transmission];
  }

  ComponentValueData _setRequestMethod(int handle, Object? value) {
    var method = http.methodFromData(value);
    if (method == null || !validHttpToken(method.wireName)) {
      return wit.unitError();
    }
    method = switch (method.wireName) {
      'GET' => const WASIHttpMethod.standard('get'),
      'HEAD' => const WASIHttpMethod.standard('head'),
      'POST' => const WASIHttpMethod.standard('post'),
      'PUT' => const WASIHttpMethod.standard('put'),
      'DELETE' => const WASIHttpMethod.standard('delete'),
      'CONNECT' => const WASIHttpMethod.standard('connect'),
      'OPTIONS' => const WASIHttpMethod.standard('options'),
      'TRACE' => const WASIHttpMethod.standard('trace'),
      'PATCH' => const WASIHttpMethod.standard('patch'),
      _ => method,
    };
    _request(handle).method = method;
    return wit.unitOk();
  }

  ComponentValueData _setRequestPath(int handle, Object? value) {
    final path = http.optionalStringFromData(value);
    if (path != null && !validHttpPath(path, encoded: false)) {
      return wit.unitError();
    }
    _request(handle).pathWithQuery = path == '' ? '/' : path;
    return wit.unitOk();
  }

  ComponentValueData _setRequestScheme(int handle, Object? value) {
    var scheme = http.optionalSchemeFromData(value);
    if (scheme != null && !validHttpScheme(scheme.wireName)) {
      return wit.unitError();
    }
    scheme = switch (scheme?.wireName.toLowerCase()) {
      'http' => const WASIHttpScheme.standard('HTTP'),
      'https' => const WASIHttpScheme.standard('HTTPS'),
      _ => scheme,
    };
    _request(handle).scheme = scheme;
    return wit.unitOk();
  }

  ComponentValueData _setRequestAuthority(int handle, Object? value) {
    final authority = http.optionalStringFromData(value);
    if (authority != null && !validHttpAuthority(authority)) {
      return wit.unitError();
    }
    _request(handle).authority = authority;
    return wit.unitOk();
  }

  ComponentValueData _getRequestOptions(int requestHandle) {
    final options = _request(requestHandle).options;
    if (options == null) {
      return wit.none();
    }
    final handle = _insertRequestOptions(options.immutableClone());
    table.attachChild(requestHandle, handle);
    return wit.some(wit.integerData(handle));
  }

  ComponentValueData _setRequestTimeout(
    int handle,
    Object? value,
    void Function(WASIHttpRequestOptions, BigInt?) setTimeout,
  ) {
    final options = _requestOptions(handle);
    if (!options.mutable) {
      return wit.result(false, _requestOptionsErrorData('immutable'));
    }
    final duration = http.optionalDurationFromData(value);
    final maximum = maximumRequestTimeoutNanos;
    if (duration != null && maximum != null && duration > maximum) {
      return wit.result(false, _requestOptionsErrorData('not-supported'));
    }
    setTimeout(options, duration);
    return wit.unitOk();
  }

  ComponentValueData _setResponseStatus(int handle, int status) {
    if (status < 100 || status > 599) {
      return wit.unitError();
    }
    _response(handle).statusCode = status;
    return wit.unitOk();
  }

  List<Object?> _consumeRequestBody(int handle, Object? resultValue) {
    final result = _readableFuture(resultValue, 'request handling result');
    final request = table.takeDetachingChildren<WASIPreview3HttpRequest>(
      _requestType,
      handle,
    );
    return request._consumeBody(result);
  }

  List<Object?> _consumeResponseBody(int handle, Object? resultValue) {
    final result = _readableFuture(resultValue, 'response handling result');
    final response = table.takeDetachingChildren<WASIPreview3HttpResponse>(
      _responseType,
      handle,
    );
    return response._consumeBody(result);
  }

  Future<ComponentValueData> _dispatch(
    int handle,
    WASIPreview3HttpBackend backend,
  ) async {
    final request = _request(handle);
    final validationError = validateHttpRequest(
      request.scheme,
      request.authority,
      request.headers,
    );
    final owned = table.takeDetachingChildren<WASIPreview3HttpRequest>(
      _requestType,
      handle,
    );
    if (validationError != null) {
      owned.completeTransmission(WASIHttpResult<void>.error(validationError));
      owned.cancel();
      return http.errorCodeResult(validationError);
    }
    try {
      final result = await backend.handle(owned);
      if (!result.isOk) {
        owned.completeTransmission(
          WASIHttpResult<void>.error(result.errorCode!),
        );
        owned.cancel();
        return http.errorCodeResult(result.errorCode!);
      }
      return wit.ok(wit.integerData(insertResponse(result.value!)));
    } on Object {
      owned.completeTransmission(
        const WASIHttpResult<void>.error('internal-error'),
      );
      owned.cancel();
      return http.errorCodeResult('internal-error');
    }
  }

  void _dropTrailersValue(ComponentValueData value) {
    final result = wit.resultData(value);
    if (!wit.resultIsOk(result)) {
      return;
    }
    final option = wit.optionData(result.payload);
    if (wit.optionIsSome(option)) {
      table.drop<WASIHttpFields>(_headers.type, wit.handle(option.payload));
    }
  }
}

ComponentReadableFuture<Object?> _readableFuture(Object? value, String name) {
  return switch (value) {
    ComponentReadableFuture<Object?>() => value,
    ComponentFuture<Object?>() => value.readable,
    _ => throw StateError('Expected $name future readable endpoint.'),
  };
}

ComponentStream<int>? _optionalStreamFromData(Object? value, String name) {
  final data = wit.optionData(value);
  if (!wit.optionIsSome(data)) {
    return null;
  }
  final associated = data.payload;
  if (associated is ComponentStream<int>) {
    return associated.maxBufferedElements == 0
        ? _bufferReadableStream(associated.readable, name)
        : associated;
  }
  if (associated is ComponentReadableStream<Object?>) {
    return _bufferReadableStream(associated, name);
  }
  throw StateError('Expected option<stream<u8>> payload.');
}

ComponentStream<int> _bufferReadableStream(
  ComponentReadableStream<Object?> source,
  String name,
) {
  final buffered = ComponentStream<int>(name, maxBufferedElements: 64 * 1024);
  unawaited(() async {
    try {
      while (true) {
        final values = await source.readWhenAvailable(64 * 1024);
        if (values.isEmpty) {
          buffered.writable.close();
          return;
        }
        final bytes = <int>[];
        for (final value in values) {
          if (value is! int || value < 0 || value > 0xff) {
            throw StateError('Expected stream<u8> element.');
          }
          bytes.add(value);
        }
        var offset = 0;
        while (offset < bytes.length) {
          final written = await buffered.writable.writeWhenAvailable(
            bytes.getRange(offset, bytes.length),
          );
          if (written <= 0) {
            throw StateError(
              'WASI HTTP buffered stream made no write progress.',
            );
          }
          offset += written;
        }
      }
    } on ComponentAsyncEndpointStateError catch (error) {
      if (error.failure == ComponentAsyncEndpointFailure.dropped) {
        if (!buffered.writable.isClosed) {
          buffered.writable.close();
        }
      } else if (!buffered.readable.isDropped &&
          !buffered.readable.isCancelled) {
        buffered.readable.cancel();
      }
    } on Object {
      if (!buffered.readable.isDropped && !buffered.readable.isCancelled) {
        buffered.readable.cancel();
      }
    }
  }());
  return buffered;
}

ComponentFuture<ComponentValueData> _futureFromData(
  Object? value,
  String name, {
  void Function(ComponentValueData value)? onDiscard,
}) {
  final source = switch (value) {
    ComponentReadableFuture<Object?>() => value,
    ComponentFuture<Object?>() => value.readable,
    _ => throw StateError('Expected $name future readable endpoint.'),
  };
  final buffered = ComponentFuture<ComponentValueData>(
    name,
    onDiscard: onDiscard,
  );
  if (source.isReady) {
    try {
      final result = source.read();
      if (result is! ComponentValueData) {
        throw StateError('Expected $name component value.');
      }
      buffered.writable.complete(result);
    } on Object {
      if (buffered.writable.canComplete) {
        buffered.writable.cancel();
      }
    } finally {
      source.drop();
    }
    return buffered;
  }
  unawaited(() async {
    try {
      final result = await source.readWhenReady();
      if (result is! ComponentValueData) {
        throw StateError('Expected $name component value.');
      }
      buffered.writable.complete(result);
    } on Object {
      if (buffered.writable.canComplete) {
        buffered.writable.cancel();
      }
    } finally {
      source.drop();
    }
  }());
  return buffered;
}

WASIHttpResult<WASIHttpFields?> _takeTrailersResult(
  Object? value,
  WASIHttpFields Function(int handle)? take,
) {
  final result = wit.resultData(value);
  if (!wit.resultIsOk(result)) {
    return WASIHttpResult<WASIHttpFields?>.error(
      http.errorCodeFromData(result.payload),
    );
  }
  final option = wit.optionData(result.payload);
  if (!wit.optionIsSome(option)) {
    return const WASIHttpResult<WASIHttpFields?>.ok(null);
  }
  if (take == null) {
    return const WASIHttpResult<WASIHttpFields?>.error('internal-error');
  }
  return WASIHttpResult<WASIHttpFields?>.ok(take(wit.handle(option.payload)));
}

int? _optionalHandleFromData(Object? value) {
  final data = wit.optionData(value);
  return wit.optionIsSome(data) ? wit.handle(data.associatedValue) : null;
}

ComponentFuture<ComponentValueData> _completedTrailersFuture() {
  final future = ComponentFuture<ComponentValueData>('http-trailers');
  future.writable.complete(wit.ok(wit.none()));
  return future;
}

ComponentStream<int> _closedByteStream(String name) {
  final stream = ComponentStream<int>(name);
  stream.writable.close();
  return stream;
}

ComponentValueData _requestOptionsErrorData(String code) {
  var index = _requestOptionsErrorCases.indexOf(code);
  if (index < 0) {
    index = _requestOptionsErrorCases.indexOf('other');
    return wit.variant('other', index, wit.none());
  }
  return wit.variant(code, index, code == 'other' ? wit.none() : null);
}

void _releaseHttpHandlingResult(
  ComponentReadableFuture<Object?> handlingResult,
) {
  try {
    handlingResult.drop();
  } on Object {
    if (handlingResult.isDropped) return;
    try {
      handlingResult.dispose();
    } on Object {
      // Host callback failures cannot prevent transferred endpoint cleanup.
    }
  }
}

void _invokeHttpDropCallback(void Function()? onDrop) {
  try {
    onDrop?.call();
  } on Object {
    // Resource and transmission cleanup must continue after host callbacks.
  }
}

const List<String> _requestOptionsErrorCases = <String>[
  'not-supported',
  'immutable',
  'other',
];

/// Internal canonical ABI access to this host's resource identities.
extension WASIPreview3HttpResourceTypes on WASIPreview3HttpHost {
  /// Returns the actual nominal type owned by this host.
  ComponentResourceType<Object>? canonicalResourceType(String resourceName) =>
      switch (resourceName) {
        'fields' => _headers.type,
        'request' => _requestType,
        'request-options' => _requestOptionsType,
        'response' => _responseType,
        _ => null,
      };
}
