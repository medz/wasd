import 'dart:async';
import 'dart:io' as io;

import '../../../component/async_values.dart';
import '../../../component/model.dart';
import '../../../host/http.dart';
import '../../../host/native/http.dart';
import '../../component/http.dart' as http;
import '../../component/values.dart' as wit;
import '../http.dart';

/// Dart VM-backed WASI 0.3 HTTP host.
final class WASIPreview3NativeHttpHost extends WASIPreview3HttpHost {
  /// Creates a native HTTP host. An injected [client] remains caller-owned.
  WASIPreview3NativeHttpHost({
    super.table,
    super.handlerBackend,
    io.HttpClient? client,
  }) : super(
         clientBackend: _NativeHttpBackend(client),
         maximumRequestTimeoutNanos: NativeHttpTransport.maxTimeout,
       );

  @override
  void close({bool force = false}) =>
      (clientBackend as _NativeHttpBackend).close(force: force);
}

final class _NativeHttpBackend extends NativeHttpTransport
    implements WASIPreview3HttpBackend {
  _NativeHttpBackend(super.provided);

  @override
  Future<WASIHttpResult<WASIPreview3HttpResponse>> handle(
    WASIPreview3HttpRequest request,
  ) async {
    if (!httpTimeoutsSupported(request.options)) {
      return _fail(request, 'configuration-error');
    }
    final uri = httpRequestUri(
      request.scheme,
      request.authority,
      request.pathWithQuery,
    );
    if (uri == null) {
      return _fail(request, 'HTTP-request-URI-invalid');
    }
    final exchange = _NativeHttpExchange();
    final result = await exchange.send(
      client: client,
      uri: uri,
      method: request.method,
      headers: request.headers,
      options: request.options,
      writeBody: (target) => _writeRequestBody(target, request),
      receive: (ioResponse, remainingFirstByteTimeout) {
        request.completeTransmission(const WASIHttpResult<void>.ok(null));

        final body = ComponentStream<int>(
          'http-response-body',
          maxBufferedElements: _responseBodyBufferSize,
          onDrop: exchange.cancel,
          onReadableDrop: exchange.cancel,
        );
        final trailers = ComponentFuture<ComponentValueData>(
          'http-response-trailers',
          onDrop: exchange.cancel,
        );
        unawaited(
          _pipeResponseBody(
            ioResponse,
            body,
            trailers,
            exchange,
            firstByteTimeout: remainingFirstByteTimeout,
            betweenBytesTimeout: NativeHttpTransport.duration(
              request.options?.betweenBytesTimeout,
            ),
          ),
        );
        final response = WASIPreview3HttpResponse(
          headers: WASIHttpFields(
            entries: httpResponseHeaders(ioResponse.headers),
            mutable: false,
          ),
          contents: body,
          trailers: trailers,
          onDrop: exchange.cancel,
        )..statusCode = ioResponse.statusCode;
        return response;
      },
    );
    return result.isOk ? result : _fail(request, result.errorCode!);
  }
}

WASIHttpResult<WASIPreview3HttpResponse> _fail(
  WASIPreview3HttpRequest request,
  String error,
) {
  request.completeTransmission(WASIHttpResult<void>.error(error));
  request.cancel();
  return WASIHttpResult<WASIPreview3HttpResponse>.error(error);
}

Future<WASIHttpResult<void>> _writeRequestBody(
  io.HttpClientRequest request,
  WASIPreview3HttpRequest wasiRequest,
) async {
  try {
    final body = wasiRequest.contents;
    if (body != null) {
      while (true) {
        final chunk = await body.readable.readWhenAvailable(8192);
        if (chunk.isEmpty) {
          break;
        }
        request.add(chunk);
      }
    }
    final trailers = await wasiRequest.readTrailers();
    if (!trailers.isOk) {
      return WASIHttpResult<void>.error(trailers.errorCode!);
    }
    if (trailers.value != null) {
      return const WASIHttpResult<void>.error('HTTP-protocol-error');
    }
    return const WASIHttpResult<void>.ok(null);
  } on Object {
    return const WASIHttpResult<void>.error('internal-error');
  }
}

Future<void> _pipeResponseBody(
  io.HttpClientResponse response,
  ComponentStream<int> body,
  ComponentFuture<ComponentValueData> trailers,
  _NativeHttpExchange exchange, {
  required Duration? firstByteTimeout,
  required Duration? betweenBytesTimeout,
}) async {
  final iterator = StreamIterator<List<int>>(response);
  if (!exchange.attachResponse(iterator)) {
    body.writable.close();
    _completeTrailers(trailers, 'internal-error');
    return;
  }
  var first = true;
  try {
    while (true) {
      final timeout = first ? firstByteTimeout : betweenBytesTimeout;
      final hasNext = timeout == null
          ? await iterator.moveNext()
          : await iterator.moveNext().timeout(
              timeout,
              onTimeout: () => throw const HttpResponseTimeout(),
            );
      if (!hasNext) {
        break;
      }
      first = false;
      await _writeWithBackpressure(body, iterator.current);
    }
    exchange.detachResponse(iterator);
    body.writable.close();
    _completeTrailers(
      trailers,
      responseDeclaresTrailers(response) ? 'HTTP-protocol-error' : null,
    );
  } on Object catch (error) {
    exchange.detachResponse(iterator);
    await iterator.cancel();
    body.writable.close();
    _completeTrailers(trailers, httpTransportError(error));
  }
}

Future<void> _writeWithBackpressure(
  ComponentStream<int> stream,
  List<int> bytes,
) async {
  var offset = 0;
  while (offset < bytes.length) {
    final written = await stream.writable.writeWhenAvailable(
      bytes.getRange(offset, bytes.length),
    );
    if (written <= 0) {
      throw StateError('WASI HTTP response body made no write progress.');
    }
    offset += written;
  }
}

void _completeTrailers(
  ComponentFuture<ComponentValueData> trailers,
  String? error,
) {
  if (!trailers.writable.canComplete) {
    return;
  }
  trailers.writable.complete(
    error == null ? wit.ok(wit.none()) : http.errorCodeResult(error),
  );
}

final class _NativeHttpExchange extends NativeHttpExchange {
  StreamIterator<List<int>>? _response;

  bool attachResponse(StreamIterator<List<int>> response) {
    if (isCancelled) {
      unawaited(response.cancel());
      return false;
    }
    _response = response;
    return true;
  }

  void detachResponse(StreamIterator<List<int>> response) {
    if (identical(_response, response)) {
      _response = null;
    }
  }

  @override
  void cancelResponse() {
    final response = _response;
    _response = null;
    if (response != null) {
      unawaited(response.cancel());
    }
  }
}

const int _responseBodyBufferSize = 64 * 1024;
