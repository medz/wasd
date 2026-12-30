import 'dart:async';

import '../../../host/http.dart';
import '../../../host/native/http.dart';
import '../http.dart';
import '../io.dart';

/// Preview2 HTTP host backed by `dart:io`.
final class WASIPreview2NativeHttpHost extends WASIPreview2HttpHost {
  /// Creates a native HTTP host. An injected [client] remains caller-owned.
  WASIPreview2NativeHttpHost({
    super.table,
    super.pollHost,
    super.streamsHost,
    HttpClient? client,
  }) : super(
         backend: _NativeHttpBackend(client),
         maximumRequestTimeoutNanos: NativeHttpTransport.maxTimeout,
       );

  @override
  void close({bool force = false}) =>
      (backend as _NativeHttpBackend).close(force: force);
}

final class _NativeHttpBackend extends NativeHttpTransport
    implements WASIPreview2HttpBackend {
  _NativeHttpBackend(super.provided);

  @override
  WASIHttpResult<WASIPreview2HttpFutureIncomingResponse> handle(
    WASIPreview2HttpOutgoingRequest request,
    WASIHttpRequestOptions? options,
  ) {
    if (!httpTimeoutsSupported(options)) {
      return const WASIHttpResult<WASIPreview2HttpFutureIncomingResponse>.error(
        'configuration-error',
      );
    }
    final uri = httpRequestUri(
      request.scheme,
      request.authority,
      request.pathWithQuery,
    );
    if (uri == null) {
      return const WASIHttpResult<WASIPreview2HttpFutureIncomingResponse>.error(
        'HTTP-request-URI-invalid',
      );
    }
    final body = request.bodyResource;
    body?.rejectTrailersWith(_trailersUnsupportedError);
    if (body != null && body.isFinished && body.trailers != null) {
      return const WASIHttpResult<WASIPreview2HttpFutureIncomingResponse>.error(
        _trailersUnsupportedError,
      );
    }
    final chunks = body?.chunks;
    final transfer = exchange(cancelUpload: () => abortUpload(body));
    final pending = transfer.send(
      uri: uri,
      method: request.method,
      headers: request.headers,
      options: options,
      writeBody: (write) async {
        if (chunks == null) return const WASIHttpResult<void>.ok(null);
        await for (final chunk in chunks) {
          await write(chunk);
        }
        return body!.done;
      },
      receive: (status, headers, declaresTrailers) {
        final input = HttpInput();
        unawaited(_pipeResponseBody(transfer, input));
        return WASIPreview2HttpIncomingResponse(
          status: status,
          headers: headers,
          body: transportBody(
            input,
            cancel: transfer.cancel,
            trailers: declaresTrailers
                ? WASIPreview2HttpFutureTrailers.completed(
                    const WASIHttpResult<WASIHttpFields?>.error(
                      _trailersUnsupportedError,
                    ),
                  )
                : null,
          ),
        );
      },
    );
    return WASIHttpResult<WASIPreview2HttpFutureIncomingResponse>.ok(
      WASIPreview2HttpFutureIncomingResponse(
        pending.whenComplete(() => abortUpload(body)),
        onDrop: transfer.cancel,
      ),
    );
  }
}

Future<void> _pipeResponseBody(
  NativeHttpExchange transfer,
  HttpInput input,
) async {
  final error = await transfer.readBody(input.accept, cancel: input.discard);
  if (error != null) {
    input.stream.fail(error);
  } else {
    input.stream.close();
  }
}

const String _trailersUnsupportedError = 'HTTP-protocol-error';

/// Default adapter for a host with outgoing HTTP access.
const systemHttpHost = WASIPreview2NativeHttpHost.new;
