import 'dart:async';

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
    HttpClient? client,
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
    final transfer = exchange(cancelUpload: request.cancel);
    final result = await transfer.send(
      uri: uri,
      method: request.method,
      headers: request.headers,
      options: request.options,
      writeBody: (target) => _writeRequestBody(target, request),
      receive: (status, headers, declaresTrailers) {
        request.completeTransmission(const WASIHttpResult<void>.ok(null));

        final body = ComponentStream<int>(
          'http-response-body',
          maxBufferedElements: _responseBodyBufferSize,
          onDrop: transfer.cancel,
          onReadableDrop: transfer.cancel,
        );
        final trailers = ComponentFuture<ComponentValueData>(
          'http-response-trailers',
          onDrop: transfer.cancel,
        );
        unawaited(
          _pipeResponseBody(transfer, body, trailers, declaresTrailers),
        );
        return WASIPreview3HttpResponse(
          headers: headers,
          contents: body,
          trailers: trailers,
          onDrop: transfer.cancel,
        )..statusCode = status;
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
  Future<void> Function(List<int>) write,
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
        await write(chunk);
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
  NativeHttpExchange transfer,
  ComponentStream<int> body,
  ComponentFuture<ComponentValueData> trailers,
  bool declaresTrailers,
) async {
  void finish() {
    if (!body.writable.isDropped) body.writable.close();
  }

  final error = await transfer.readBody(
    body.writable.writeAllWhenAvailable,
    cancel: finish,
  );
  finish();
  _completeTrailers(
    trailers,
    error ?? (declaresTrailers ? 'HTTP-protocol-error' : null),
  );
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

const int _responseBodyBufferSize = 64 * 1024;

/// Default adapter for a host with outgoing HTTP access.
const systemHttpHost = WASIPreview3NativeHttpHost.new;
