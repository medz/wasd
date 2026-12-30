import 'dart:typed_data';

import '../../component/model.dart';
import '../../component/wit_adapter.dart';
import '../exit.dart';

/// Host-owned WASI terminal input marker.
final class WASITerminalInput {
  /// Creates a terminal input marker.
  const WASITerminalInput();
}

/// Host-owned WASI terminal output marker.
final class WASITerminalOutput {
  /// Creates a terminal output marker.
  const WASITerminalOutput();
}

/// Process metadata and exit semantics shared by both component profiles.
final class CliEnvironment {
  /// Binds an environment to the declared baseline package.
  const CliEnvironment(this.args, this.env, this.initialCwd);

  /// Arguments supplied by the host.
  final List<String> args;

  /// Guest-visible environment.
  final Map<String, String> env;

  /// Initial working directory.
  final String? initialCwd;

  /// Shared WIT functions. The working-directory function changed in 0.3.
  Map<String, WitAdapterCallback> imports(String version) => {
    'wasi:cli/environment@$version.get-environment': (_) => _environmentData(),
    'wasi:cli/environment@$version.get-arguments': (_) => _argumentsData(),
    if (version == '0.2.0')
      'wasi:cli/environment@0.2.0.initial-cwd': (_) => _initialCwdData()
    else
      'wasi:cli/environment@0.3.0.get-initial-cwd': (_) => _initialCwdData(),
    'wasi:cli/exit@$version.exit': (args) =>
        throw WASIExit(componentResultIsOk(args.single) ? 0 : 1),
  };

  ComponentValueData _environmentData() {
    return ComponentValueData(
      kind: ComponentValueDataKind.list,
      rawBytes: Uint8List(0),
      items: [
        for (final entry in env.entries)
          ComponentValueData(
            kind: ComponentValueDataKind.tuple,
            rawBytes: Uint8List(0),
            items: [_stringData(entry.key), _stringData(entry.value)],
          ),
      ],
    );
  }

  ComponentValueData _argumentsData() {
    return ComponentValueData(
      kind: ComponentValueDataKind.list,
      rawBytes: Uint8List(0),
      items: [for (final arg in args) _stringData(arg)],
    );
  }

  ComponentValueData _initialCwdData() {
    final cwd = initialCwd;
    if (cwd == null) {
      return _none();
    }
    return ComponentValueData(
      kind: ComponentValueDataKind.option,
      rawBytes: Uint8List(0),
      index: 1,
      label: 'some',
      isSome: true,
      associatedValue: _stringData(cwd),
    );
  }
}

/// Parses the u8 passed to exit-with-code.
int cliExitCode(Object? value) {
  return switch (value) {
    int() when value >= 0 && value <= 0xff => value,
    BigInt() when value >= BigInt.zero && value <= BigInt.from(0xff) =>
      value.toInt(),
    ComponentValueData(kind: ComponentValueDataKind.integer) => cliExitCode(
      value.integer,
    ),
    _ => throw StateError('Expected WASI CLI u8 exit code, got $value.'),
  };
}

/// Reports the result discriminant and rejects conflicting representations.
bool componentResultIsOk(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.result) {
    return false;
  }
  bool? selected;
  void select(bool next, String source) {
    if (selected != null && selected != next) {
      throw StateError('Conflicting WASI result $source.');
    }
    selected = next;
  }

  final isOk = value.isOk;
  if (isOk != null) {
    select(isOk, 'isOk');
  }
  final index = value.index;
  if (index != null) {
    if (index == 0) {
      select(true, 'index');
    } else if (index == 1) {
      select(false, 'index');
    } else {
      throw StateError('Invalid WASI result index $index.');
    }
  }
  final label = value.label;
  if (label != null) {
    if (label == 'ok') {
      select(true, 'label');
    } else if (label == 'error') {
      select(false, 'label');
    } else {
      throw StateError('Invalid WASI result label $label.');
    }
  }
  return selected ?? false;
}

ComponentValueData _stringData(String value) {
  return ComponentValueData(
    kind: ComponentValueDataKind.string,
    rawBytes: Uint8List(0),
    string: value,
  );
}

ComponentValueData _none() {
  return ComponentValueData(
    kind: ComponentValueDataKind.option,
    rawBytes: Uint8List(0),
    index: 0,
    label: 'none',
    isSome: false,
  );
}

/// Lifts an optional terminal resource handle.
ComponentValueData optionalTerminalHandle(int? handle) {
  if (handle == null) {
    return _none();
  }
  return ComponentValueData(
    kind: ComponentValueDataKind.option,
    rawBytes: Uint8List(0),
    index: 1,
    label: 'some',
    isSome: true,
    associatedValue: ComponentValueData(
      kind: ComponentValueDataKind.integer,
      rawBytes: Uint8List(0),
      integer: handle,
    ),
  );
}
