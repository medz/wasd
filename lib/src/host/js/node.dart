import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Whether the current JS host exposes Node.js.
final isNodeJs =
    globalContext
        .getProperty<JSObject?>('process'.toJS)
        ?.getProperty<JSObject?>('versions'.toJS)
        ?.getProperty<JSAny?>('node'.toJS) !=
    null;

/// Resolves a built-in module when a Node.js loader is available.
JSObject? nodeBuiltin(String name) {
  if (!isNodeJs || globalContext.getProperty<JSAny?>('require'.toJS) == null) {
    return null;
  }
  return _require(name.toJS);
}

@JS('require')
external JSObject _require(JSString module);
