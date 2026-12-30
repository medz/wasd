import 'dart:js_interop';
import 'dart:js_interop_unsafe';

bool get isNodeJsRuntime {
  final process = globalContext.getProperty<JSAny?>('process'.toJS);
  if (process == null) {
    return false;
  }
  final versions = (process as JSObject).getProperty<JSAny?>('versions'.toJS);
  if (versions == null) {
    return false;
  }
  return (versions as JSObject).getProperty<JSAny?>('node'.toJS) != null;
}

bool get isBrowserJsRuntime => !isNodeJsRuntime;

bool get hasDartIoRuntime => false;

bool get isLinuxNode =>
    isNodeJsRuntime &&
    globalContext
            .getProperty<JSObject>('process'.toJS)
            .getProperty<JSString>('platform'.toJS)
            .toDart ==
        'linux';
