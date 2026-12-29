import '../component/native_runtime.dart';
import '../component/resource_table.dart';
import '../component/wit_adapter.dart';
import '../component/model.dart';
import '../wasm/host_control_flow.dart';
import '../wasm/store.dart';
import 'component/versioned_host.dart';

/// A process exit from a versioned CLI import.
abstract interface class ComponentCommandExit
    implements WasmHostControlFlowException {
  /// Process status supplied by the guest.
  int get statusCode;
}

/// Links the given WASI profile without exposing it to the component executor.
ComponentRuntime versionedRuntime({
  required WasmComponent component,
  required WASIComponentVersionedHost host,
  required Map<String, WASIComponentWitAdapterCallback> imports,
  required WASIComponentResourceType<Object>? Function(String, String)
  resourceType,
  required ComponentImportMode mode,
  WasmStore? store,
}) => ComponentRuntime.linked(
  component: component,
  linker: ComponentLinker(
    host: host.componentHost,
    store: store,
    imports: imports,
    resourceType: resourceType,
    mode: mode,
    prepare: (component) {
      final plan = host.prepareComponent(component, validate: false);
      if (plan.versionErrors.isNotEmpty) {
        throw WasmComponentExecutionException(plan.versionErrors.join('\n'));
      }
      return plan.componentPlan;
    },
  ),
);

/// Invokes a versioned WASI interface or its direct function export.
Future<Object?> invokeWorld(
  ComponentRuntime runtime,
  String interface,
  String function,
  List<String> versions,
  List<Object?> args,
) async {
  await runtime.initialize();
  for (final version in versions) {
    final name = '$interface@$version';
    if (runtime.hasFunction(function, interface: name)) {
      return runtime.invokeExport(function, args, interface: name);
    }
    if (runtime.hasFunction(name)) return runtime.invokeExport(name, args);
  }
  final expected = versions.first.startsWith('0.2.')
      ? '@0.2.x'
      : versions.reversed.map((version) => '@$version').join(' or ');
  throw WasmComponentExecutionException(
    'Component does not export $interface$expected.',
  );
}

/// Runs one command in an isolated allocation scope and drains guest tasks.
Future<int> runComponentCommand(
  ComponentRuntime runtime,
  List<String> versions,
) async {
  try {
    return await runtime.host.table.runScoped(() async {
      try {
        final result = await invokeWorld(
          runtime,
          'wasi:cli/run',
          'run',
          versions,
          const [],
        );
        await runtime.settle();
        return _runResultExitCode(result);
      } on ComponentCommandExit catch (exit) {
        return exit.statusCode;
      }
    });
  } finally {
    await runtime.dispose();
  }
}

int _runResultExitCode(Object? value) {
  if (value == null) {
    return 0;
  }
  if (value is WasmComponentValueData &&
      value.kind == WasmComponentValueDataKind.result) {
    return componentResultIsOk(value) ? 0 : 1;
  }
  if (value is int) {
    return value == 0 ? 0 : 1;
  }
  throw WasmComponentExecutionException(
    'Unsupported wasi:cli/run result `${value.runtimeType}`.',
  );
}

/// Reads the discriminant of a WASI result.
bool componentResultIsOk(WasmComponentValueData value) {
  bool? selected;
  void select(bool next, String source) {
    if (selected != null && selected != next) {
      throw StateError('Conflicting WASI CLI result $source.');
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
      throw StateError('Invalid WASI CLI result index $index.');
    }
  }
  final label = value.label;
  if (label != null) {
    if (label == 'ok') {
      select(true, 'label');
    } else if (label == 'error') {
      select(false, 'label');
    } else {
      throw StateError('Invalid WASI CLI result label $label.');
    }
  }
  return selected ?? false;
}
