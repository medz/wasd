import '../component/native_runtime.dart';
import '../component/resource_table.dart';
import '../component/wit_adapter.dart';
import '../component/model.dart';
import '../host/stdio.dart';
import 'component/cli.dart';
import 'component/versions.dart';
import 'exit.dart';
import 'preview2/cli.dart';
import 'preview2/component_host.dart';
import 'preview2/io.dart';
import 'preview3/cli.dart';
import 'preview3/component_host.dart';
import '../wasm/store.dart';
import 'component/host.dart';

/// Runs a command under the profile selected by the host.
extension WASICommands on WASIComponentHost {
  /// Links and executes a fresh command. Returns the guest's exit code.
  ///
  /// All nested Core modules share [store]. A command releases its handles
  /// on completion. The host and its capabilities remain caller-owned.
  Future<int> run(Component component, {WasmStore? store}) {
    final runtime = linkComponent(
      component: component,
      host: this,
      store: store,
    );
    return _runCommand(
      runtime,
      profile == WASIComponentProfile.preview2
          ? preview2Versions
          : preview3Versions,
    );
  }
}

/// One import resolver per guest. Some 0.3 toolchains lower stdio via 0.2.
/// Keep stdout, stderr and terminal settings on the guest's own process.
final class CommandImports {
  /// Selects the host for this command or service.
  CommandImports(this.host);

  /// The host selected by the embedder.
  final WASIComponentHost host;

  late final _stdio = _createStdio((host as WASIPreview3ComponentHost).cliHost);
  late final _stdioImports = versionedImports(
    preview2Versions,
    _stdio.stdioImports,
  );

  bool _usesStdio(String name) =>
      host is WASIPreview3ComponentHost &&
      (name.startsWith('wasi:cli/') || name.startsWith('wasi:io/')) &&
      name.contains('@0.2.');

  /// Resolves a function through its owning profile.
  WitAdapterCallback? resolve(String key) =>
      _usesStdio(key) ? _stdioImports[key] : host.standardImports[key];

  /// Resolves resources through the same adapter that issued the handles.
  ComponentResourceType<Object>? resourceType(
    String interface,
    String resource,
  ) {
    if (_usesStdio(interface)) {
      return _stdio.stdioResourceType(interface, resource);
    }
    return switch (host) {
      WASIPreview2ComponentHost h => h.canonicalResourceType(
        interface,
        resource,
      ),
      WASIPreview3ComponentHost h => h.canonicalResourceType(
        interface,
        resource,
      ),
      _ => null,
    };
  }

  WASIPreview2CliHost _createStdio(WASIPreview3CliHost cli) {
    WASIPreview2OutputStream output(WASIOutputSink sink) =>
        forwardOutput((bytes) {
          sink(bytes);
          return null;
        });
    return WASIPreview2CliHost(
      streamsHost: WASIPreview2StreamsHost(table: cli.table),
      args: cli.args,
      env: cli.env,
      initialCwd: cli.initialCwd,
      stdinData: cli.stdinData,
      stdout: output(cli.writeStdout),
      stderr: output(cli.writeStderr),
      terminalStdin: cli.isStdinTerminal,
      terminalStdout: cli.isStdoutTerminal,
      terminalStderr: cli.isStderrTerminal,
    );
  }
}

/// Links a WASI guest without exposing WASI to the component executor.
LinkedComponent linkComponent({
  required Component component,
  required WASIComponentHost host,
  WasmStore? store,
}) {
  final bindings = CommandImports(host);
  return LinkedComponent.linked(
    component: component,
    linker: ComponentLinker(
      host: host.componentHost,
      store: store,
      resolve: bindings.resolve,
      resourceType: bindings.resourceType,
      mode: host.profile == WASIComponentProfile.preview2
          ? ComponentImportMode.synchronous
          : ComponentImportMode.synchronousStart,
      prepare: (component) {
        final plan = host.prepareComponent(component, validate: false);
        if (plan.versionErrors.isNotEmpty) {
          throw ComponentExecutionException(plan.versionErrors.join('\n'));
        }
        return plan.componentPlan;
      },
    ),
  );
}

/// Invokes a versioned WASI interface or its direct function export.
Future<Object?> invokeWorld(
  LinkedComponent runtime,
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
  throw ComponentExecutionException(
    'Component does not export $interface$expected.',
  );
}

/// Runs one command in an isolated allocation scope and drains guest tasks.
Future<int> _runCommand(LinkedComponent runtime, List<String> versions) async {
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
      } on WASIExit catch (exit) {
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
  if (value is ComponentValueData &&
      value.kind == ComponentValueDataKind.result) {
    return componentResultIsOk(value) ? 0 : 1;
  }
  if (value is int) {
    return value == 0 ? 0 : 1;
  }
  throw ComponentExecutionException(
    'Unsupported wasi:cli/run result `${value.runtimeType}`.',
  );
}
