import 'dart:async';
import 'dart:collection';

import '../../component/model.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/http.dart';
import '../component/http.dart' as http;
import '../component/values.dart' as wit;
import 'io.dart';
import 'poll.dart';

/// Preview2 outgoing HTTP request.
final class WASIPreview2HttpOutgoingRequest {
  /// Creates an outgoing request.
  WASIPreview2HttpOutgoingRequest(WASIHttpFields headers)
    : headers = headers.immutableClone();

  /// Request method.
  WASIHttpMethod method = const WASIHttpMethod.standard('get');

  /// Request path and query.
  String? pathWithQuery;

  /// Request scheme.
  WASIHttpScheme? scheme;

  /// Request authority.
  String? authority;

  /// Request headers.
  final WASIHttpFields headers;

  WASIPreview2HttpOutgoingBody? _body;

  /// Outgoing request body, when created.
  WASIPreview2HttpOutgoingBody? get bodyResource => _body;

  /// Returns the outgoing body on the first call, or null afterwards.
  WASIPreview2HttpOutgoingBody? takeBody() {
    if (_body != null) {
      return null;
    }
    final contentLength = httpContentLength(headers);
    if (contentLength.invalid) {
      return null;
    }
    return _body = WASIPreview2HttpOutgoingBody(
      contentLength: contentLength.value,
    );
  }
}

/// Preview2 incoming HTTP request.
final class WASIPreview2HttpIncomingRequest {
  /// Creates an incoming request.
  WASIPreview2HttpIncomingRequest({
    required this.method,
    required WASIHttpFields headers,
    this.pathWithQuery,
    this.scheme,
    this.authority,
    WASIPreview2HttpIncomingBody? body,
  }) : headers = headers.immutableClone(),
       _body =
           body ??
           WASIPreview2HttpIncomingBody(WASIPreview2InputStream(closed: true));

  /// Request method.
  final WASIHttpMethod method;

  /// Request path and query.
  final String? pathWithQuery;

  /// Request scheme.
  final WASIHttpScheme? scheme;

  /// Request authority.
  final String? authority;

  /// Request headers.
  final WASIHttpFields headers;

  WASIPreview2HttpIncomingBody? _body;

  /// Consumes the request body on the first call, or null afterwards.
  WASIPreview2HttpIncomingBody? consume() {
    final body = _body;
    _body = null;
    return body;
  }

  void _drop() {
    _body?._drop();
    _body = null;
  }
}

/// Preview2 response outparam resource.
final class WASIPreview2HttpResponseOutparam {
  WASIHttpResult<WASIPreview2HttpOutgoingResponse>? _response;
  final List<WASIPreview2HttpInformationalResponse> _informationalResponses =
      <WASIPreview2HttpInformationalResponse>[];

  /// Stored response, when set.
  WASIHttpResult<WASIPreview2HttpOutgoingResponse>? get response => _response;

  /// Informational responses sent before the final response.
  List<WASIPreview2HttpInformationalResponse> get informationalResponses =>
      List<WASIPreview2HttpInformationalResponse>.unmodifiable(
        _informationalResponses,
      );

  /// Sends an informational response before the final response.
  WASIHttpResult<void> sendInformational(int status, WASIHttpFields headers) {
    if (_response != null || status < 100 || status > 199) {
      return const WASIHttpResult<void>.error('HTTP-protocol-error');
    }
    _informationalResponses.add(
      WASIPreview2HttpInformationalResponse(
        status: status,
        headers: headers.immutableClone(),
      ),
    );
    return const WASIHttpResult<void>.ok(null);
  }

  /// Sets the response once.
  bool set(WASIHttpResult<WASIPreview2HttpOutgoingResponse> response) {
    if (_response != null) {
      return false;
    }
    _response = response;
    return true;
  }
}

/// Preview2 informational response sent through a response outparam.
final class WASIPreview2HttpInformationalResponse {
  /// Creates an informational response.
  const WASIPreview2HttpInformationalResponse({
    required this.status,
    required this.headers,
  });

  /// Informational status code.
  final int status;

  /// Informational headers.
  final WASIHttpFields headers;
}

/// Preview2 incoming HTTP response.
final class WASIPreview2HttpIncomingResponse {
  /// Creates an incoming response.
  WASIPreview2HttpIncomingResponse({
    required this.status,
    required WASIHttpFields headers,
    required WASIPreview2HttpIncomingBody body,
  }) : headers = headers.immutableClone(),
       _body = body;

  /// Response status code.
  final int status;

  /// Response headers.
  final WASIHttpFields headers;

  WASIPreview2HttpIncomingBody? _body;

  /// Consumes the response body on the first call, or null afterwards.
  WASIPreview2HttpIncomingBody? consume() {
    final body = _body;
    _body = null;
    return body;
  }

  void _drop() {
    _body?._drop();
    _body = null;
  }
}

/// Preview2 incoming body resource.
final class WASIPreview2HttpIncomingBody {
  /// Creates an incoming body backed by [stream].
  WASIPreview2HttpIncomingBody(
    WASIPreview2InputStream stream, {
    WASIPreview2HttpFutureTrailers? trailers,
    void Function()? onDrop,
  }) : _stream = stream,
       _trailers = _futureTrailersForStream(stream, trailers),
       _onDrop = onDrop;

  HttpInput? _input;
  WASIPreview2InputStream? _stream;
  final WASIPreview2HttpFutureTrailers _trailers;
  void Function()? _onDrop;

  /// Returns the stream on the first call, or null afterwards.
  WASIPreview2InputStream? takeStream() {
    final stream = _stream;
    _stream = null;
    return stream;
  }

  /// Future trailers associated with this body.
  WASIPreview2HttpFutureTrailers finish() {
    _input?.discard();
    _stream = null;
    final onDrop = _onDrop;
    _onDrop = null;
    _trailers._adoptOnDrop(onDrop);
    return _trailers;
  }

  void _drop() {
    _input?.discard();
    final onDrop = _onDrop;
    _onDrop = null;
    onDrop?.call();
  }
}

/// Connects a backpressured transport to a pollable HTTP body.
WASIPreview2HttpIncomingBody transportBody(
  HttpInput input, {
  required void Function() cancel,
  required WASIPreview2HttpFutureTrailers? trailers,
}) => WASIPreview2HttpIncomingBody(
  input.stream,
  onDrop: cancel,
  trailers: trailers,
).._input = input;

WASIPreview2HttpFutureTrailers _futureTrailersForStream(
  WASIPreview2InputStream stream,
  WASIPreview2HttpFutureTrailers? trailers,
) {
  if (stream.isDone) {
    final error = stream.completionError;
    if (error != null) {
      return WASIPreview2HttpFutureTrailers.completed(
        _incomingBodyFailure(error),
      );
    }
    return trailers ??
        WASIPreview2HttpFutureTrailers.completed(
          const WASIHttpResult<WASIHttpFields?>.ok(null),
        );
  }
  return WASIPreview2HttpFutureTrailers(
    stream.done.then((error) async {
      if (error != null) {
        return _incomingBodyFailure(error);
      }
      if (trailers == null) {
        return const WASIHttpResult<WASIHttpFields?>.ok(null);
      }
      await trailers.waitReady();
      final completion = trailers._completion;
      if (completion == null) {
        return const WASIHttpResult<WASIHttpFields?>.error('internal-error');
      }
      return completion;
    }),
  );
}

WASIHttpResult<WASIHttpFields?> _incomingBodyFailure(String error) {
  return WASIHttpResult<WASIHttpFields?>.error(
    _httpErrorCodeFromDebugString(error) ?? 'internal-error',
  );
}

/// Preview2 outgoing response resource.
final class WASIPreview2HttpOutgoingResponse {
  /// Creates an outgoing response.
  WASIPreview2HttpOutgoingResponse(WASIHttpFields headers)
    : headers = headers.immutableClone();

  /// Response status code.
  int statusCode = 200;

  /// Response headers.
  final WASIHttpFields headers;

  WASIPreview2HttpOutgoingBody? _body;

  /// Outgoing response body, when created.
  WASIPreview2HttpOutgoingBody? get bodyResource => _body;

  /// Returns the outgoing body on the first call, or null afterwards.
  WASIPreview2HttpOutgoingBody? takeBody() {
    if (_body != null) {
      return null;
    }
    final contentLength = httpContentLength(headers);
    if (contentLength.invalid) {
      return null;
    }
    return _body = WASIPreview2HttpOutgoingBody(
      contentLength: contentLength.value,
    );
  }
}

/// Preview2 outgoing body resource.
final class WASIPreview2HttpOutgoingBody {
  /// Creates an outgoing body with an optional expected [contentLength].
  WASIPreview2HttpOutgoingBody({BigInt? contentLength})
    : _expectedContentLength = contentLength;

  final _buffer = ListQueue<List<int>>();
  final _done = Completer<WASIHttpResult<void>>();
  StreamController<List<int>>? _consumer;
  Completer<String?>? _drained;
  WASIPreview2OutputStream? _stream;
  WASIHttpFields? _trailers;
  final BigInt? _expectedContentLength;
  String? _unsupportedTrailersErrorCode;
  BigInt _writtenLength = BigInt.zero;
  bool _finished = false;

  /// Buffered bytes awaiting a consumer. Reading [chunks] transfers ownership.
  List<int> get bytes => List.unmodifiable(_buffer.expand((chunk) => chunk));

  /// Takes the body for streaming. A paused reader holds the next write permit.
  Stream<List<int>> get chunks => (_consumer ??= StreamController<List<int>>(
    sync: true,
    onListen: () => scheduleMicrotask(_drain),
    onResume: _drain,
    onCancel: _abort,
  )).stream;

  void _drain() {
    final sink = _consumer!;
    while (sink.hasListener && !sink.isPaused && !sink.isClosed) {
      if (_buffer.isEmpty) {
        _releaseWriter();
        if (_finished) unawaited(sink.close());
        return;
      }
      sink.add(_buffer.removeFirst());
    }
  }

  void _releaseWriter() {
    _drained?.complete();
    _drained = null;
  }

  /// Completes when the body is finished.
  Future<WASIHttpResult<void>> get done => _done.future;

  /// Whether the producer has finished or the upload was abandoned.
  bool get isFinished => _finished;

  /// Makes [finish] reject trailers with [errorCode].
  void rejectTrailersWith(String errorCode) {
    _unsupportedTrailersErrorCode ??= errorCode;
  }

  /// Returns the output stream on the first call, or null afterwards.
  WASIPreview2OutputStream? takeStream() {
    if (_stream != null || _finished) {
      return null;
    }
    return _stream = forwardOutput((chunk) {
      _buffer.add(chunk);
      _writtenLength += BigInt.from(chunk.length);
      if (_consumer == null) return null;
      scheduleMicrotask(_drain);
      return (_drained = Completer<String?>()).future;
    });
  }

  /// Finishes the body with optional trailers.
  WASIHttpResult<void> finish(WASIHttpFields? trailers) {
    if (_finished) {
      return const WASIHttpResult<void>.error('HTTP-protocol-error');
    }
    _finished = true;
    _trailers = trailers?.immutableClone();
    _stream?.close();
    if (_consumer != null) scheduleMicrotask(_drain);
    final contentLengthMatches =
        _expectedContentLength == null ||
        _expectedContentLength == _writtenLength;
    final trailersError = _trailers == null
        ? null
        : _unsupportedTrailersErrorCode;
    final result = !contentLengthMatches
        ? const WASIHttpResult<void>.error('HTTP-protocol-error')
        : trailersError != null
        ? WASIHttpResult<void>.error(trailersError)
        : const WASIHttpResult<void>.ok(null);
    _done.complete(result);
    return result;
  }

  void _abort() {
    _buffer.clear();
    _releaseWriter();
    if (_finished) return;
    _finished = true;
    _stream?.close();
    if (_consumer != null) scheduleMicrotask(_drain);
    _done.complete(const WASIHttpResult<void>.error('HTTP-protocol-error'));
  }

  /// Optional trailers supplied at finish time.
  WASIHttpFields? get trailers => _trailers;
}

/// Releases buffered bytes even when the connection fails before listening.
void abortUpload(WASIPreview2HttpOutgoingBody? body) => body?._abort();

/// Future incoming-response resource.
final class WASIPreview2HttpFutureIncomingResponse {
  /// Creates a pending future response.
  WASIPreview2HttpFutureIncomingResponse(
    Future<WASIHttpResult<WASIPreview2HttpIncomingResponse>> future, {
    void Function()? onDrop,
  }) : _onDrop = onDrop {
    future.then(
      _complete,
      onError: (Object error, StackTrace stackTrace) {
        _complete(
          WASIHttpResult<WASIPreview2HttpIncomingResponse>.error(
            'internal-error',
          ),
        );
      },
    );
  }

  /// Creates an already-completed future response.
  WASIPreview2HttpFutureIncomingResponse.completed(
    WASIHttpResult<WASIPreview2HttpIncomingResponse> result,
  ) : _result = result;

  WASIHttpResult<WASIPreview2HttpIncomingResponse>? _result;
  final List<Completer<void>> _waiters = <Completer<void>>[];
  void Function()? _onDrop;
  bool _taken = false;
  bool _abandoned = false;

  /// Whether the response is ready.
  bool get isReady => _result != null;

  /// Waits for readiness.
  Future<void> waitReady() {
    if (isReady) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _waiters.add(completer);
    return completer.future;
  }

  _WASIPreview2HttpFutureRead<WASIPreview2HttpIncomingResponse>? _take() {
    final result = _result;
    if (result == null) {
      return null;
    }
    if (_taken) {
      return const _WASIPreview2HttpFutureRead<
        WASIPreview2HttpIncomingResponse
      >.taken();
    }
    _taken = true;
    _onDrop = null;
    return _WASIPreview2HttpFutureRead<WASIPreview2HttpIncomingResponse>.value(
      result,
    );
  }

  void _complete(WASIHttpResult<WASIPreview2HttpIncomingResponse> result) {
    if (_result != null) {
      return;
    }
    _result = result;
    if (_abandoned && result.isOk) {
      result.value!._drop();
    }
    final waiters = List<Completer<void>>.of(_waiters);
    _waiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }

  void _drop() {
    if (_taken || _abandoned) {
      return;
    }
    _abandoned = true;
    final onDrop = _onDrop;
    _onDrop = null;
    onDrop?.call();
    final result = _result;
    if (result != null && result.isOk) {
      result.value!._drop();
    }
  }
}

/// Future trailers resource.
final class WASIPreview2HttpFutureTrailers {
  /// Creates pending future trailers.
  WASIPreview2HttpFutureTrailers(
    Future<WASIHttpResult<WASIHttpFields?>> future,
  ) {
    future.then(
      _complete,
      onError: (Object error, StackTrace stackTrace) {
        _complete(
          const WASIHttpResult<WASIHttpFields?>.error('internal-error'),
        );
      },
    );
  }

  /// Creates completed future trailers.
  WASIPreview2HttpFutureTrailers.completed(
    WASIHttpResult<WASIHttpFields?> result,
  ) : _result = result;

  WASIHttpResult<WASIHttpFields?>? _result;
  final List<Completer<void>> _waiters = <Completer<void>>[];
  void Function()? _onDrop;
  bool _taken = false;

  /// Whether the trailers are ready.
  bool get isReady => _result != null;

  WASIHttpResult<WASIHttpFields?>? get _completion => _result;

  /// Waits for readiness.
  Future<void> waitReady() {
    if (isReady) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _waiters.add(completer);
    return completer.future;
  }

  _WASIPreview2HttpFutureRead<WASIHttpFields?>? _take() {
    final result = _result;
    if (result == null) {
      return null;
    }
    if (_taken) {
      return const _WASIPreview2HttpFutureRead<WASIHttpFields?>.taken();
    }
    _taken = true;
    _onDrop = null;
    return _WASIPreview2HttpFutureRead<WASIHttpFields?>.value(result);
  }

  void _complete(WASIHttpResult<WASIHttpFields?> result) {
    if (_result != null) {
      return;
    }
    _result = result;
    final waiters = List<Completer<void>>.of(_waiters);
    _waiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }

  void _adoptOnDrop(void Function()? onDrop) {
    if (onDrop == null) {
      return;
    }
    final previous = _onDrop;
    _onDrop = previous == null
        ? onDrop
        : () {
            previous();
            onDrop();
          };
  }

  void _drop() {
    final onDrop = _onDrop;
    _onDrop = null;
    onDrop?.call();
  }
}

/// Backend used by `wasi:http/outgoing-handler`.
abstract interface class WASIPreview2HttpBackend {
  /// Starts an outgoing HTTP request.
  WASIHttpResult<WASIPreview2HttpFutureIncomingResponse> handle(
    WASIPreview2HttpOutgoingRequest request,
    WASIHttpRequestOptions? options,
  );
}

/// Backend that rejects all outgoing requests.
final class WASIPreview2UnsupportedHttpBackend
    implements WASIPreview2HttpBackend {
  /// Creates an unsupported HTTP backend.
  const WASIPreview2UnsupportedHttpBackend();

  @override
  WASIHttpResult<WASIPreview2HttpFutureIncomingResponse> handle(
    WASIPreview2HttpOutgoingRequest request,
    WASIHttpRequestOptions? options,
  ) {
    return const WASIHttpResult<WASIPreview2HttpFutureIncomingResponse>.error(
      'configuration-error',
    );
  }
}

/// WASI 0.2 `wasi:http` host imports.
base class WASIPreview2HttpHost {
  /// Creates an HTTP host backed by [backend].
  WASIPreview2HttpHost({
    ComponentResourceTable? table,
    WASIPreview2PollHost? pollHost,
    WASIPreview2StreamsHost? streamsHost,
    WASIPreview2HttpBackend? backend,
    BigInt? maximumRequestTimeoutNanos,
  }) : this._fromParts(
         _resolveHttpHostParts(
           table: table,
           pollHost: pollHost,
           streamsHost: streamsHost,
         ),
         backend ?? const WASIPreview2UnsupportedHttpBackend(),
         maximumRequestTimeoutNanos,
       );

  WASIPreview2HttpHost._fromParts(
    ({
      ComponentResourceTable table,
      WASIPreview2PollHost pollHost,
      WASIPreview2StreamsHost streamsHost,
    })
    parts,
    this.backend,
    this.maximumRequestTimeoutNanos,
  ) : table = parts.table,
      pollHost = parts.pollHost,
      streamsHost = parts.streamsHost;

  /// Shared resource table.
  final ComponentResourceTable table;

  /// Poll host used by HTTP futures.
  final WASIPreview2PollHost pollHost;

  /// Streams host used by HTTP body resources.
  final WASIPreview2StreamsHost streamsHost;

  /// Releases resources owned by this transport. The portable host owns none.
  void close({bool force = false}) {}

  /// Outgoing HTTP backend.
  final WASIPreview2HttpBackend backend;

  /// Largest request timeout accepted by this host, or null when unbounded.
  final BigInt? maximumRequestTimeoutNanos;

  late final _headers = http.HttpFieldsBinding(table, '0.2.0');
  late final ComponentResourceType<WASIPreview2HttpIncomingRequest>
  _incomingRequestType = table.defineType<WASIPreview2HttpIncomingRequest>(
    'wasi:http/types@0.2.0.incoming-request',
    onDrop: (request) => request._drop(),
  );
  late final ComponentResourceType<WASIPreview2HttpOutgoingRequest>
  _outgoingRequestType = table.defineType<WASIPreview2HttpOutgoingRequest>(
    'wasi:http/types@0.2.0.outgoing-request',
  );
  late final ComponentResourceType<WASIHttpRequestOptions> _requestOptionsType =
      table.defineType<WASIHttpRequestOptions>(
        'wasi:http/types@0.2.0.request-options',
      );
  late final ComponentResourceType<WASIPreview2HttpResponseOutparam>
  _responseOutparamType = table.defineType<WASIPreview2HttpResponseOutparam>(
    'wasi:http/types@0.2.0.response-outparam',
  );
  late final ComponentResourceType<WASIPreview2HttpIncomingResponse>
  _incomingResponseType = table.defineType<WASIPreview2HttpIncomingResponse>(
    'wasi:http/types@0.2.0.incoming-response',
    onDrop: (response) => response._drop(),
  );
  late final ComponentResourceType<WASIPreview2HttpIncomingBody>
  _incomingBodyType = table.defineType<WASIPreview2HttpIncomingBody>(
    'wasi:http/types@0.2.0.incoming-body',
    onDrop: (body) => body._drop(),
  );
  late final ComponentResourceType<WASIPreview2HttpFutureTrailers>
  _futureTrailersType = table.defineType<WASIPreview2HttpFutureTrailers>(
    'wasi:http/types@0.2.0.future-trailers',
    onDrop: (trailers) => trailers._drop(),
  );
  late final ComponentResourceType<WASIPreview2HttpOutgoingResponse>
  _outgoingResponseType = table.defineType<WASIPreview2HttpOutgoingResponse>(
    'wasi:http/types@0.2.0.outgoing-response',
  );
  late final ComponentResourceType<WASIPreview2HttpOutgoingBody>
  _outgoingBodyType = table.defineType<WASIPreview2HttpOutgoingBody>(
    'wasi:http/types@0.2.0.outgoing-body',
    onDrop: (body) => body._abort(),
  );
  late final ComponentResourceType<WASIPreview2HttpFutureIncomingResponse>
  _futureIncomingResponseType = table
      .defineType<WASIPreview2HttpFutureIncomingResponse>(
        'wasi:http/types@0.2.0.future-incoming-response',
        onDrop: (response) => response._drop(),
      );

  late final WitAdapterCallback _incomingBodyStreamImport = _incomingBodyStream;

  Object? _incomingBodyStream(List<Object?> args) => _inputStreamResult(
    wit.handle(args.single),
    _incomingBody(wit.handle(args.single)).takeStream(),
  );

  /// Standard `wasi:http@0.2.0` import callbacks.
  late final Map<String, WitAdapterCallback>
  imports = Map<String, WitAdapterCallback>.unmodifiable({
    'wasi:http/types@0.2.0.http-error-code': (args) =>
        _httpErrorCode(wit.handle(args.single)),
    ..._headers.imports,
    'wasi:http/types@0.2.0.incoming-request.method': (args) =>
        http.methodData(_incomingRequest(wit.handle(args.single)).method),
    'wasi:http/types@0.2.0.incoming-request.path-with-query': (args) =>
        http.optionalString(
          _incomingRequest(wit.handle(args.single)).pathWithQuery,
        ),
    'wasi:http/types@0.2.0.incoming-request.scheme': (args) =>
        http.optionalScheme(_incomingRequest(wit.handle(args.single)).scheme),
    'wasi:http/types@0.2.0.incoming-request.authority': (args) => http
        .optionalString(_incomingRequest(wit.handle(args.single)).authority),
    'wasi:http/types@0.2.0.incoming-request.headers': (args) =>
        _insertChildFields(
          wit.handle(args.single),
          _incomingRequest(wit.handle(args.single)).headers,
        ),
    'wasi:http/types@0.2.0.incoming-request.consume': (args) =>
        _incomingBodyResult(
          _incomingRequest(wit.handle(args.single)).consume(),
        ),
    'wasi:http/types@0.2.0.outgoing-request.constructor': (args) =>
        _insertOutgoingRequest(
          WASIPreview2HttpOutgoingRequest(
            _headers.take(wit.handle(args.single)),
          ),
        ),
    'wasi:http/types@0.2.0.outgoing-request.body': (args) =>
        _outgoingBodyResult(
          _outgoingRequest(wit.handle(args.single)).takeBody(),
        ),
    'wasi:http/types@0.2.0.outgoing-request.method': (args) =>
        http.methodData(_outgoingRequest(wit.handle(args.single)).method),
    'wasi:http/types@0.2.0.outgoing-request.set-method': (args) =>
        _setRequestMethod(wit.handle(args[0]), args[1]),
    'wasi:http/types@0.2.0.outgoing-request.path-with-query': (args) =>
        http.optionalString(
          _outgoingRequest(wit.handle(args.single)).pathWithQuery,
        ),
    'wasi:http/types@0.2.0.outgoing-request.set-path-with-query': (args) =>
        _setRequestPath(wit.handle(args[0]), args[1]),
    'wasi:http/types@0.2.0.outgoing-request.scheme': (args) =>
        http.optionalScheme(_outgoingRequest(wit.handle(args.single)).scheme),
    'wasi:http/types@0.2.0.outgoing-request.set-scheme': (args) =>
        _setRequestScheme(wit.handle(args[0]), args[1]),
    'wasi:http/types@0.2.0.outgoing-request.authority': (args) => http
        .optionalString(_outgoingRequest(wit.handle(args.single)).authority),
    'wasi:http/types@0.2.0.outgoing-request.set-authority': (args) =>
        _setRequestAuthority(wit.handle(args[0]), args[1]),
    'wasi:http/types@0.2.0.outgoing-request.headers': (args) =>
        _insertChildFields(
          wit.handle(args.single),
          _outgoingRequest(wit.handle(args.single)).headers,
        ),
    'wasi:http/types@0.2.0.request-options.constructor': (_) =>
        _insertRequestOptions(WASIHttpRequestOptions()),
    'wasi:http/types@0.2.0.request-options.connect-timeout': (args) =>
        http.optionalDuration(
          _requestOptions(wit.handle(args.single)).connectTimeout,
        ),
    'wasi:http/types@0.2.0.request-options.set-connect-timeout': (args) =>
        _setRequestTimeout(
          wit.handle(args[0]),
          args[1],
          (options, duration) => options.connectTimeout = duration,
        ),
    'wasi:http/types@0.2.0.request-options.first-byte-timeout': (args) =>
        http.optionalDuration(
          _requestOptions(wit.handle(args.single)).firstByteTimeout,
        ),
    'wasi:http/types@0.2.0.request-options.set-first-byte-timeout': (args) =>
        _setRequestTimeout(
          wit.handle(args[0]),
          args[1],
          (options, duration) => options.firstByteTimeout = duration,
        ),
    'wasi:http/types@0.2.0.request-options.between-bytes-timeout': (args) =>
        http.optionalDuration(
          _requestOptions(wit.handle(args.single)).betweenBytesTimeout,
        ),
    'wasi:http/types@0.2.0.request-options.set-between-bytes-timeout': (args) =>
        _setRequestTimeout(
          wit.handle(args[0]),
          args[1],
          (options, duration) => options.betweenBytesTimeout = duration,
        ),
    'wasi:http/types@0.2.0.response-outparam.send-informational': (args) =>
        _sendInformational(
          wit.handle(args[0]),
          wit.u16(args[1]),
          wit.handle(args[2]),
        ),
    'wasi:http/types@0.2.0.response-outparam.set': (args) {
      _setResponseOutparam(wit.handle(args[0]), args[1]);
      return null;
    },
    'wasi:http/types@0.2.0.incoming-response.status': (args) =>
        _incomingResponse(wit.handle(args.single)).status,
    'wasi:http/types@0.2.0.incoming-response.headers': (args) =>
        _insertChildFields(
          wit.handle(args.single),
          _incomingResponse(wit.handle(args.single)).headers,
        ),
    'wasi:http/types@0.2.0.incoming-response.consume': (args) =>
        _incomingBodyResult(
          _incomingResponse(wit.handle(args.single)).consume(),
        ),
    'wasi:http/types@0.2.0.incoming-body.stream': _incomingBodyStreamImport,
    'wasi:http/types@0.2.0.incoming-body.%stream': _incomingBodyStreamImport,
    'wasi:http/types@0.2.0.incoming-body.finish': (args) =>
        _finishIncomingBody(wit.handle(args.single)),
    'wasi:http/types@0.2.0.future-trailers.subscribe': (args) =>
        _subscribeTrailers(wit.handle(args.single)),
    'wasi:http/types@0.2.0.future-trailers.get': (args) =>
        _futureTrailersGet(wit.handle(args.single)),
    'wasi:http/types@0.2.0.outgoing-response.constructor': (args) =>
        _insertOutgoingResponse(
          WASIPreview2HttpOutgoingResponse(
            _headers.take(wit.handle(args.single)),
          ),
        ),
    'wasi:http/types@0.2.0.outgoing-response.status-code': (args) =>
        _outgoingResponse(wit.handle(args.single)).statusCode,
    'wasi:http/types@0.2.0.outgoing-response.set-status-code': (args) =>
        _setResponseStatus(wit.handle(args[0]), wit.u16(args[1])),
    'wasi:http/types@0.2.0.outgoing-response.headers': (args) =>
        _insertChildFields(
          wit.handle(args.single),
          _outgoingResponse(wit.handle(args.single)).headers,
        ),
    'wasi:http/types@0.2.0.outgoing-response.body': (args) =>
        _outgoingBodyResult(
          _outgoingResponse(wit.handle(args.single)).takeBody(),
        ),
    'wasi:http/types@0.2.0.outgoing-body.write': (args) => _outputStreamResult(
      wit.handle(args.single),
      _outgoingBody(wit.handle(args.single)).takeStream(),
    ),
    'wasi:http/types@0.2.0.outgoing-body.finish': (args) =>
        _outgoingBodyFinish(wit.handle(args[0]), args[1]),
    'wasi:http/types@0.2.0.future-incoming-response.subscribe': (args) =>
        _subscribeIncomingResponse(wit.handle(args.single)),
    'wasi:http/types@0.2.0.future-incoming-response.get': (args) =>
        _futureIncomingResponseGet(wit.handle(args.single)),
    'wasi:http/outgoing-handler@0.2.0.handle': (args) =>
        _handleOutgoing(wit.handle(args[0]), args[1]),
  });

  /// Inserts [fields] and returns a resource handle.
  int insertFields(WASIHttpFields fields) => _headers.insert(fields);

  /// Inserts [request] and returns a resource handle.
  int insertIncomingRequest(WASIPreview2HttpIncomingRequest request) => table
      .insert<WASIPreview2HttpIncomingRequest>(_incomingRequestType, request);

  /// Inserts [outparam] and returns a resource handle.
  int insertResponseOutparam(WASIPreview2HttpResponseOutparam outparam) =>
      table.insert<WASIPreview2HttpResponseOutparam>(
        _responseOutparamType,
        outparam,
      );

  int _insertChildFields(int parentHandle, WASIHttpFields fields) {
    final handle = _headers.insert(fields);
    table.attachChild(parentHandle, handle);
    return handle;
  }

  int _insertOutgoingRequest(WASIPreview2HttpOutgoingRequest request) => table
      .insert<WASIPreview2HttpOutgoingRequest>(_outgoingRequestType, request);

  int _insertRequestOptions(WASIHttpRequestOptions options) =>
      table.insert<WASIHttpRequestOptions>(_requestOptionsType, options);

  int _insertIncomingResponse(WASIPreview2HttpIncomingResponse response) =>
      table.insert<WASIPreview2HttpIncomingResponse>(
        _incomingResponseType,
        response,
      );

  int _insertIncomingBody(WASIPreview2HttpIncomingBody body) =>
      table.insert<WASIPreview2HttpIncomingBody>(_incomingBodyType, body);

  int _insertFutureTrailers(WASIPreview2HttpFutureTrailers trailers) => table
      .insert<WASIPreview2HttpFutureTrailers>(_futureTrailersType, trailers);

  int _insertOutgoingResponse(WASIPreview2HttpOutgoingResponse response) =>
      table.insert<WASIPreview2HttpOutgoingResponse>(
        _outgoingResponseType,
        response,
      );

  int _insertOutgoingBody(WASIPreview2HttpOutgoingBody body) =>
      table.insert<WASIPreview2HttpOutgoingBody>(_outgoingBodyType, body);

  int _insertFutureIncomingResponse(
    WASIPreview2HttpFutureIncomingResponse response,
  ) => table.insert<WASIPreview2HttpFutureIncomingResponse>(
    _futureIncomingResponseType,
    response,
  );

  WASIPreview2HttpIncomingRequest _incomingRequest(int handle) =>
      table.get<WASIPreview2HttpIncomingRequest>(_incomingRequestType, handle);

  WASIPreview2HttpOutgoingRequest _outgoingRequest(int handle) =>
      table.get<WASIPreview2HttpOutgoingRequest>(_outgoingRequestType, handle);

  WASIPreview2HttpOutgoingRequest _takeOutgoingRequest(int handle) =>
      table.take<WASIPreview2HttpOutgoingRequest>(_outgoingRequestType, handle);

  WASIHttpRequestOptions _requestOptions(int handle) =>
      table.get<WASIHttpRequestOptions>(_requestOptionsType, handle);

  WASIHttpRequestOptions _takeRequestOptions(int handle) =>
      table.take<WASIHttpRequestOptions>(_requestOptionsType, handle);

  WASIPreview2HttpResponseOutparam _responseOutparam(int handle) => table
      .get<WASIPreview2HttpResponseOutparam>(_responseOutparamType, handle);

  WASIPreview2HttpResponseOutparam _takeResponseOutparam(int handle) => table
      .take<WASIPreview2HttpResponseOutparam>(_responseOutparamType, handle);

  WASIPreview2HttpIncomingResponse _incomingResponse(int handle) => table
      .get<WASIPreview2HttpIncomingResponse>(_incomingResponseType, handle);

  WASIPreview2HttpIncomingBody _incomingBody(int handle) =>
      table.get<WASIPreview2HttpIncomingBody>(_incomingBodyType, handle);

  WASIPreview2HttpIncomingBody _takeIncomingBody(int handle) =>
      table.take<WASIPreview2HttpIncomingBody>(_incomingBodyType, handle);

  WASIPreview2HttpFutureTrailers _futureTrailers(int handle) =>
      table.get<WASIPreview2HttpFutureTrailers>(_futureTrailersType, handle);

  WASIPreview2HttpOutgoingResponse _outgoingResponse(int handle) => table
      .get<WASIPreview2HttpOutgoingResponse>(_outgoingResponseType, handle);

  WASIPreview2HttpOutgoingResponse _takeOutgoingResponse(int handle) => table
      .take<WASIPreview2HttpOutgoingResponse>(_outgoingResponseType, handle);

  WASIPreview2HttpOutgoingBody _outgoingBody(int handle) =>
      table.get<WASIPreview2HttpOutgoingBody>(_outgoingBodyType, handle);

  WASIPreview2HttpOutgoingBody _takeOutgoingBody(int handle) =>
      table.take<WASIPreview2HttpOutgoingBody>(_outgoingBodyType, handle);

  WASIPreview2HttpFutureIncomingResponse _futureIncomingResponse(int handle) =>
      table.get<WASIPreview2HttpFutureIncomingResponse>(
        _futureIncomingResponseType,
        handle,
      );

  ComponentValueData _httpErrorCode(int handle) {
    final debugString = streamsHost.errorHost.debugString(handle);
    final code = _httpErrorCodeFromDebugString(debugString);
    return code == null ? wit.none() : wit.some(http.errorCodeData(code));
  }

  ComponentValueData _setRequestMethod(int handle, Object? value) {
    final method = http.methodFromData(value);
    if (method == null || !validHttpToken(method.wireName)) {
      return wit.unitError();
    }
    _outgoingRequest(handle).method = method;
    return wit.unitOk();
  }

  ComponentValueData _setRequestPath(int handle, Object? value) {
    final path = http.optionalStringFromData(value);
    if (path != null && !validHttpPath(path, encoded: true)) {
      return wit.unitError();
    }
    _outgoingRequest(handle).pathWithQuery = path;
    return wit.unitOk();
  }

  ComponentValueData _setRequestScheme(int handle, Object? value) {
    final scheme = http.optionalSchemeFromData(value);
    if (scheme != null && !validHttpScheme(scheme.wireName)) {
      return wit.unitError();
    }
    _outgoingRequest(handle).scheme = scheme;
    return wit.unitOk();
  }

  ComponentValueData _setRequestAuthority(int handle, Object? value) {
    final authority = http.optionalStringFromData(value);
    if (authority != null && !validHttpAuthority(authority)) {
      return wit.unitError();
    }
    _outgoingRequest(handle).authority = authority;
    return wit.unitOk();
  }

  ComponentValueData _setRequestTimeout(
    int handle,
    Object? value,
    void Function(WASIHttpRequestOptions, BigInt?) setTimeout,
  ) {
    final duration = http.optionalDurationFromData(value);
    final maximum = maximumRequestTimeoutNanos;
    if (duration != null && maximum != null && duration > maximum) {
      return wit.unitError();
    }
    setTimeout(_requestOptions(handle), duration);
    return wit.unitOk();
  }

  ComponentValueData _setResponseStatus(int handle, int status) {
    if (status < 100 || status > 999) {
      return wit.unitError();
    }
    _outgoingResponse(handle).statusCode = status;
    return wit.unitOk();
  }

  ComponentValueData _incomingBodyResult(WASIPreview2HttpIncomingBody? body) {
    if (body == null) {
      return wit.unitError();
    }
    return wit.ok(wit.integerData(_insertIncomingBody(body)));
  }

  ComponentValueData _outgoingBodyResult(WASIPreview2HttpOutgoingBody? body) {
    if (body == null) {
      return wit.unitError();
    }
    return wit.ok(wit.integerData(_insertOutgoingBody(body)));
  }

  ComponentValueData _inputStreamResult(
    int bodyHandle,
    WASIPreview2InputStream? stream,
  ) {
    if (stream == null) {
      return wit.unitError();
    }
    final handle = streamsHost.insertInputStream(stream);
    table.attachChild(bodyHandle, handle);
    return wit.ok(wit.integerData(handle));
  }

  ComponentValueData _outputStreamResult(
    int bodyHandle,
    WASIPreview2OutputStream? stream,
  ) {
    if (stream == null) {
      return wit.unitError();
    }
    final handle = streamsHost.insertOutputStream(stream);
    table.attachChild(bodyHandle, handle);
    return wit.ok(wit.integerData(handle));
  }

  int _finishIncomingBody(int handle) {
    final body = _takeIncomingBody(handle);
    return _insertFutureTrailers(body.finish());
  }

  ComponentValueData _outgoingBodyFinish(int handle, Object? trailersValue) {
    _outgoingBody(handle);
    final trailers = _optionalFields(trailersValue);
    final body = _takeOutgoingBody(handle);
    final ownedTrailers = trailers == null
        ? null
        : _headers.take(
            wit.handle(wit.optionData(trailersValue).associatedValue),
          );
    final result = body.finish(ownedTrailers);
    return result.isOk ? wit.unitOk() : http.errorCodeResult(result.errorCode!);
  }

  ComponentValueData _sendInformational(
    int outparamHandle,
    int status,
    int headersHandle,
  ) {
    final outparam = _responseOutparam(outparamHandle);
    final headers = _headers.get(headersHandle);
    _headers.take(headersHandle);
    final result = outparam.sendInformational(status, headers);
    return result.isOk ? wit.unitOk() : http.errorCodeResult(result.errorCode!);
  }

  int _subscribeTrailers(int handle) {
    final trailers = _futureTrailers(handle);
    return pollHost.insert(
      WASIPreview2Pollable(
        isReady: () => trailers.isReady,
        waitReady: trailers.waitReady,
      ),
    );
  }

  ComponentValueData _futureTrailersGet(int handle) {
    final read = _futureTrailers(handle)._take();
    if (read == null) {
      return wit.none();
    }
    if (read.alreadyTaken) {
      return wit.some(wit.unitError());
    }
    final result = read.value!;
    final inner = result.isOk
        ? wit.ok(
            _optionalFieldsResourceData(result.value, parentHandle: handle),
          )
        : http.errorCodeResult(result.errorCode!);
    return wit.some(wit.ok(inner));
  }

  int _subscribeIncomingResponse(int handle) {
    final response = _futureIncomingResponse(handle);
    return pollHost.insert(
      WASIPreview2Pollable(
        isReady: () => response.isReady,
        waitReady: response.waitReady,
      ),
    );
  }

  ComponentValueData _futureIncomingResponseGet(int handle) {
    final read = _futureIncomingResponse(handle)._take();
    if (read == null) {
      return wit.none();
    }
    if (read.alreadyTaken) {
      return wit.some(wit.unitError());
    }
    final result = read.value!;
    final inner = result.isOk
        ? wit.ok(wit.integerData(_insertIncomingResponse(result.value!)))
        : http.errorCodeResult(result.errorCode!);
    return wit.some(wit.ok(inner));
  }

  ComponentValueData _handleOutgoing(int requestHandle, Object? value) {
    final request = _outgoingRequest(requestHandle);
    final options = _optionalRequestOptions(value);
    final validationError = validateHttpRequest(
      request.scheme,
      request.authority,
      request.headers,
    );
    final ownedRequest = _takeOutgoingRequest(requestHandle);
    final optionData = wit.optionData(value);
    final ownedOptions = options == null
        ? null
        : _takeRequestOptions(wit.handle(optionData.associatedValue));
    if (validationError != null) {
      return http.errorCodeResult(validationError);
    }
    final result = backend.handle(ownedRequest, ownedOptions);
    if (!result.isOk) {
      return http.errorCodeResult(result.errorCode!);
    }
    return wit.ok(
      wit.integerData(_insertFutureIncomingResponse(result.value!)),
    );
  }

  void _setResponseOutparam(int handle, Object? value) {
    final outparam = _responseOutparam(handle);
    final data = wit.resultData(value);
    final responseHandle = wit.resultIsOk(data)
        ? wit.handle(data.associatedValue)
        : null;
    final response = responseHandle == null
        ? null
        : _outgoingResponse(responseHandle);
    _takeResponseOutparam(handle);
    final result = response == null
        ? WASIHttpResult<WASIPreview2HttpOutgoingResponse>.error(
            http.errorCodeFromData(data.associatedValue),
          )
        : WASIHttpResult<WASIPreview2HttpOutgoingResponse>.ok(
            _takeOutgoingResponse(responseHandle!),
          );
    if (!outparam.set(result)) {
      throw StateError('WASI HTTP response outparam was already set.');
    }
  }

  ComponentValueData _optionalFieldsResourceData(
    WASIHttpFields? fields, {
    required int parentHandle,
  }) {
    if (fields == null) {
      return wit.none();
    }
    return wit.some(
      wit.integerData(
        _insertChildFields(parentHandle, fields.immutableClone()),
      ),
    );
  }

  WASIHttpRequestOptions? _optionalRequestOptions(Object? value) {
    final data = wit.optionData(value);
    if (!wit.optionIsSome(data)) {
      return null;
    }
    return _requestOptions(wit.handle(data.associatedValue));
  }

  WASIHttpFields? _optionalFields(Object? value) {
    final data = wit.optionData(value);
    if (!wit.optionIsSome(data)) {
      return null;
    }
    return _headers.get(wit.handle(data.associatedValue));
  }
}

final class _WASIPreview2HttpFutureRead<T> {
  const _WASIPreview2HttpFutureRead.value(this.value) : alreadyTaken = false;

  const _WASIPreview2HttpFutureRead.taken() : value = null, alreadyTaken = true;

  final WASIHttpResult<T>? value;
  final bool alreadyTaken;
}

({
  ComponentResourceTable table,
  WASIPreview2PollHost pollHost,
  WASIPreview2StreamsHost streamsHost,
})
_resolveHttpHostParts({
  ComponentResourceTable? table,
  WASIPreview2PollHost? pollHost,
  WASIPreview2StreamsHost? streamsHost,
}) {
  final resolvedTable =
      table ??
      streamsHost?.table ??
      pollHost?.table ??
      ComponentResourceTable();
  if (pollHost != null && !identical(resolvedTable, pollHost.table)) {
    throw ArgumentError.value(
      pollHost,
      'pollHost',
      'must use the same component resource table as HTTP',
    );
  }
  if (streamsHost != null && !identical(resolvedTable, streamsHost.table)) {
    throw ArgumentError.value(
      streamsHost,
      'streamsHost',
      'must use the same component resource table as HTTP',
    );
  }
  final resolvedPollHost =
      pollHost ??
      streamsHost?.pollHost ??
      WASIPreview2PollHost(table: resolvedTable);
  if (streamsHost != null &&
      !identical(resolvedPollHost, streamsHost.pollHost)) {
    throw ArgumentError.value(
      streamsHost,
      'streamsHost',
      'must use the same Preview2 poll host as HTTP',
    );
  }
  final resolvedStreamsHost =
      streamsHost ??
      WASIPreview2StreamsHost(table: resolvedTable, pollHost: resolvedPollHost);
  return (
    table: resolvedTable,
    pollHost: resolvedPollHost,
    streamsHost: resolvedStreamsHost,
  );
}

String? _httpErrorCodeFromDebugString(String debugString) {
  if (http.httpErrorCodeCases.contains(debugString)) {
    return debugString;
  }
  final normalized = debugString.toLowerCase();
  if (normalized.contains('response') && normalized.contains('timeout')) {
    return 'HTTP-response-timeout';
  }
  if (normalized.contains('connection') && normalized.contains('timeout')) {
    return 'connection-timeout';
  }
  if (normalized.contains('connection') && normalized.contains('refused')) {
    return 'connection-refused';
  }
  if (normalized.contains('dns')) {
    return 'DNS-error';
  }
  return null;
}

/// Internal canonical ABI access to this host's resource identities.
extension WASIPreview2HttpResourceTypes on WASIPreview2HttpHost {
  /// Returns the actual nominal type owned by this host.
  ComponentResourceType<Object>? canonicalResourceType(String resourceName) =>
      switch (resourceName) {
        'fields' => _headers.type,
        'incoming-request' => _incomingRequestType,
        'outgoing-request' => _outgoingRequestType,
        'request-options' => _requestOptionsType,
        'response-outparam' => _responseOutparamType,
        'incoming-response' => _incomingResponseType,
        'incoming-body' => _incomingBodyType,
        'future-trailers' => _futureTrailersType,
        'outgoing-response' => _outgoingResponseType,
        'outgoing-body' => _outgoingBodyType,
        'future-incoming-response' => _futureIncomingResponseType,
        _ => null,
      };
}
