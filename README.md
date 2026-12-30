# WASD

[![pub package](https://img.shields.io/pub/v/wasd.svg)](https://pub.dev/packages/wasd)
[![Dart SDK](https://img.shields.io/badge/Dart-%3E%3D3.11.0-0175C2?logo=dart)](https://dart.dev/)
[![License](https://img.shields.io/github/license/medz/wasd)](LICENSE)
[![GitHub Stars](https://img.shields.io/github/stars/medz/wasd?style=social)](https://github.com/medz/wasd/stargazers)

**Run WebAssembly modules and components from Dart and Flutter.**

WASD includes a pure Dart interpreter for the Dart VM, Node.js and browsers.
On JavaScript targets the default Core backend uses the platform WebAssembly
engine. Choose [the interpreter](#portable-dart-interpreter) for explicit
feature selection, instruction budgets or the same backend on every target.

- [Compile a module and call an export](#quick-start)
- [Provide Dart imports](#host-function-imports) and [inspect a module](#module-metadata)
- [Run a component](#component-model) with your own imports
- Embed a WASI [Preview1 command](#wasi-preview1), [0.2.12 command or proxy](#wasi-preview2), or [0.3.0–0.3.2 command or service](#wasi-preview3)
- [See how Core, components and WASI fit together](doc/architecture.md)

## Installation

```bash
dart pub add wasd
```

Or add manually in `pubspec.yaml`:

```yaml
dependencies:
  wasd: ^0.6.2
```

This release is `0.6.2`.

To select this version explicitly:

```bash
dart pub add wasd:^0.6.2
```

> [!NOTE]
> The examples and checks on `main` include [unreleased changes](CHANGELOG.md#unreleased).
> For the published API, use the [0.6.2 documentation](https://pub.dev/documentation/wasd/0.6.2/).
> Before upgrading a WASI host, review [network permissions](#component-host-permissions)
> and [process signals](#wasi-preview1).

## Quick Start

Run included examples:

```bash
dart run example/wasm_cli.dart
dart run example/wasm_cli.dart 3 9
```

The Flutter DOOM example has its own guide in the
[GitHub repository](https://github.com/medz/wasd/tree/main/example/doom).

Minimal module invocation:

```dart
import 'dart:typed_data';
import 'package:wasd/wasd.dart';

Future<void> main() async {
  final Uint8List wasmBytes = loadYourModuleBytes();
  final runtime = await WebAssembly.instantiate(wasmBytes.buffer);
  final addExport = runtime.instance.exports['add'];
  if (addExport is! FuncRef) {
    throw StateError('Expected `add` export to be a function.');
  }

  final result = (addExport([20, 22]) as num).toInt();
  print(result); // 42
}

Uint8List loadYourModuleBytes() => throw UnimplementedError();
```

## Portable Dart interpreter

Use `Module.interpreted` to select the same interpreter on the VM, Node.js
and browsers. The default web backend continues to use the platform engine.
Compiled modules can be shared across isolated execution budgets.

```dart
final module = Module.interpreted(wasmBytes.buffer);
final store = WasmStore(fuel: 10000, maxMemoryBytes: 16 * 65536);
final instance = store.instantiate(module);
final add = instance.exports['add'] as FuncRef;
print(add([20, 22])); // 42
```

[Interpreter options and limits](https://github.com/medz/wasd/blob/main/doc/core_features.md) include instruction
fuel, call depth, total linear memory bytes and table elements. The same store
can be passed to `ComponentRuntime` and the Preview2/3 runners. Component
hosts can also cap live handles with `ComponentResourceTable(maxHandles: …)`.

### Values and imports

The interpreter shares [global](https://github.com/medz/wasd/blob/main/doc/host_globals.md) and table storage across
instances. Functions, globals, tables and [exception tags](https://github.com/medz/wasd/blob/main/doc/host_tags.md)
accept typed and non-nullable references. The guest declaration controls
nullability and assignment, including across modules with different type
indices. Function references preserve their signatures and asynchronous
targets. Use `WasmGcRef` for opaque guest structs, arrays and boxed values,
and `Exception` for `exnref`.

The [JavaScript adapter](https://github.com/medz/wasd/blob/main/doc/host_globals.md)
preserves Dart objects passed through `externref` and functions exported by the
same engine passed through `funcref`. Use `Module.interpreted` for typed GC
references, `exnref` or indirect calls to asynchronous targets.

Use `MemoryDescriptor.i64` and `TableDescriptor.i64` to supply imports with
64-bit guest addresses. Host methods still take Dart `int` counts and indices.
The JS adapter converts them to `BigInt` on engines with memory64 support.
The interpreter retains the declared maximum for linking and limits actual
linear memory growth to 4 GiB or the store budget, whichever is smaller.

The Dart interpreter accepts `v128` in functions, globals and exception tags.
Pass a 16-byte `ByteData` view. Each transfer copies the selected bytes without
interpreting the lanes. Use `Module.interpreted` and `WasmStore` for these
bindings on Node and browsers. The JS engine adapter keeps its own conversion
limits.

## Host Function Imports

Pass `Memory`, `Global`, `Table` and `Tag` objects directly. To link two
modules, pass a provider's exports as the consumer's namespace with
`Instance(consumer, {'env': provider.exports})`.

An instance's exports and a Preview1 host's imports are read-only maps.
To add a binding, spread the existing entries into a new map. Memory, tables
and mutable globals still share their contents across linked instances.

Use `FuncRef` for a Dart callback. Call an exported `FuncRef` directly with
a list of arguments.

```dart
import 'dart:typed_data';
import 'package:wasd/wasd.dart';

Future<void> main() async {
  final wasmBytes = loadYourModuleBytes();
  final Imports imports = {
    'env': {
      'plus': FuncRef((args) {
        final a = args[0] as int;
        final b = args[1] as int;
        return a + b;
      }),
    },
  };

  final runtime = await WebAssembly.instantiate(wasmBytes.buffer, imports);
  final usePlus = runtime.instance.exports['use_plus'];
  if (usePlus is! FuncRef) {
    throw StateError('Expected `use_plus` export to be a function.');
  }

  print(usePlus([4, 5])); // 9
}

Uint8List loadYourModuleBytes() => throw UnimplementedError();
```

A callback gets a Dart list of Wasm arguments. The declared result type
determines how its return value crosses the boundary. A list returned for a
single `externref` is one object. For multiple results, return a list with
one entry per result. Each declaration of a repeated import name uses its
own signature.

If a module imports a callback with a `Future` return type, its function exports
return Futures too: use `await usePlus([4, 5])`. Instances with only synchronous
imports keep synchronous exports. A callback declared as `Object?` or
`FutureOr<Object?>` that produces a Future is rejected without replaying the guest;
adapt it with
`(args) async => await callback(args)`. On JavaScript, asynchronous imports require
the engine's `WebAssembly.Suspending`, `WebAssembly.promising`, and
`WebAssembly.JSTag` APIs. Core start functions cannot await host callbacks.
In `dart2wasm` builds, synchronous guest exceptions and traps require
`Promise.try` to reach a Dart catch block.

## WASI Preview1

Use `WASI` and call `_start` through `wasi.start(instance)`.

```dart
import 'package:wasd/wasd.dart';

Future<void> main() async {
  final wasmBytes = loadWasiModuleBytes();
  final wasi = WASI.preview1(
    args: const ['demo'],
    env: const {'FOO': 'bar'},
  );

  final runtime = await WebAssembly.instantiate(wasmBytes.buffer, wasi.imports);
  final exitCode = wasi.start(runtime.instance);

  print('exitCode=$exitCode');
}

Uint8List loadWasiModuleBytes() => throw UnimplementedError();
```

Preview1 exposes the directories in `preopens` and sockets in `sockets`.
Use `preopens: {'/sandbox': null}` to mount only the in-memory filesystem
at `/sandbox`, even inside a directory mapped to the host. Seed it with `files`.
On Node.js, filesystem preopens use [process.getBuiltinModule](https://nodejs.org/api/process.html#processgetbuiltinmoduleid)
in both ES modules and CommonJS. Use Node.js 22.3 or later, or 20.16 or later
on the 20.x line. Browser preopens use virtual files.

Native and Node hosts resolve a configured directory symlink once when
granting access. An unavailable nested mount still hides files in the parent
grant at that path. On Node.js, creating a hard link to a symlink itself
requires Linux. Other Node platforms return `NOTSUP` without creating an
entry. With `SYMLINK_FOLLOW`, the guest can instead link to a file inside
the granted root.
Virtual timestamps preserve unsigned 64-bit nanoseconds across all runtimes.
Pass `canMutatePreopens: false` to grant read-only rights to every preopen
and its descendants. Preview1 preserves writable preopens by default.
`maxDescriptors` counts stdio, preopens, files, directories and sockets.
At that limit, `path_open` and `sock_accept` return `MFILE` until a descriptor
is closed. Omitting the limit preserves the previous behavior.

A valid `proc_raise` returns `NOTCAPABLE` by default. Pass a
`procRaiseHandler` to receive guest requests in Dart. Use
`allowProcessSignals: true` only for trusted guests that may signal the
host process. The handler takes precedence when both are supplied.

To capture guest output instead of forwarding it to the host process streams,
provide per-instance byte sinks. Sinks receive raw bytes synchronously, so the
host chooses whether to buffer, stream, or limit the output.

```dart
import 'dart:typed_data';
import 'package:wasd/wasd.dart';

final stdout = BytesBuilder();
final stderr = BytesBuilder();
final wasi = WASI.preview1(stdoutSink: stdout.add, stderrSink: stderr.add);
```

## Component Model

Use `component.coreModuleCount` to count embedded Core definitions without
validating their code. `component.coreModuleAt(index)` returns a reusable
`Module` in definition order. Inspect it with `Module.imports`, `Module.exports` and
`Module.customSections`, or instantiate it with `Instance` or `WasmStore`.
Reading a definition validates its code without running any start function.

Use `ComponentRuntime` from `package:wasd/component.dart` to run a component
without a WASI command or HTTP world. The following component imports
`source: func() -> u32` and exports `call: func() -> u32`. It adds one to
the value it receives from the host.

```dart
import 'dart:typed_data';
import 'package:wasd/component.dart';

Future<Object?> callComponent(Uint8List bytes) async {
  final runtime = ComponentRuntime(
    component: Component.decode(bytes),
    imports: {'source': (_) async => 41},
  );
  try {
    final result = await runtime.invokeExport('call', const []);
    await runtime.settle();
    return result;
  } finally {
    await runtime.dispose();
  }
}
```

Use `'api.source'` to supply an import in interface `api` and
`invokeExport('call', const [], interface: 'api')` for an interface export.
Initialization runs once, on the first call. Consume guest streams before
calling `settle()`. A Core module start cannot call an asynchronous import.

For an abstract resource import, create the type on the same host that
will run the component. Pass the type in `resources` using the import name
(`token` at the top level or `demo.token` in interface `demo`). The type's
debug label has no effect on matching. Aliases keep the original type and
destructor. Each component binding has its own stream, future and resource
type indexes, even when several instances share a host table and scheduler.
The [public API example](test/component_public_api_test.dart)
shows a resource constructor and a separate static method in one interface.

## Component host permissions

`WASI.preview2()` and `WASI.preview3()` start with no system network access.
Grant only the transports the guest uses. An injected component resource
table keeps its own handle limit. If you also specify `maxHandles`, it must match.

| Option | Access on the Dart VM |
| --- | --- |
| `network: const {WASINetworkAccess.http}` | Outbound HTTP and HTTPS, including the client's own DNS lookups |
| `network: const {WASINetworkAccess.sockets}` | System name resolution, TCP and UDP, including listening |
| `preopens: {'/data': hostPath}` | Read access to the mapped directory |
| `canMutatePreopens: true` | Write access within the mapped directories |
| `maxHandles: 256` | Up to 256 live component resource handles shared across the host |

An HTTP service can accept requests supplied by Dart without outbound access.
On native hosts, start the outgoing request before writing a large body.
Preview2 buffers data written before handoff. Once the transport takes
`body.chunks`, each write waits for capacity and `body.bytes` contains only
queued data. Both native profiles pause response reads while the guest is
catching up.

To supply a `dart:io` client, import `package:wasd/wasi_io.dart` and
pass `WASIPreview2NativeHttpHost(client: client)` or
`WASIPreview3NativeHttpHost(client: client)` as `httpHost`.
Use the regular WASI entrypoint for default clients and custom backends.
Explicitly supplied hosts, resolvers and callbacks keep their own policies.
Call `host.close()` when a component host is no longer needed. Use
`host.close(force: true)` to abort active requests. Injected hosts and
clients remain caller-owned. The JS profiles have no built-in OS network
transports. An access grant alone cannot enable a missing transport.

## WASI Preview2

Decode a stable [WASI 0.2.12](https://github.com/WebAssembly/WASI/blob/main/specifications/wasi-0.2.12/Overview.md)
`wasi:cli/command` component and run it with the native Preview2 host:

```dart
import 'dart:io';
import 'package:wasd/wasd.dart';

Future<void> main() async {
  final bytes = await File('app.component.wasm').readAsBytes();
  final component = Component.decode(bytes);
  final host = WASI.preview2(args: const ['app.component.wasm']);
  try {
    exitCode = await host.run(component);
  } finally {
    host.close();
  }
}
```

`WASIPreview2ProxyRunner` executes stable `wasi:http/proxy` incoming handlers
against a `WASIPreview2HttpIncomingRequest`. Command and proxy runners
use the synchronous Canonical ABI for these stable WASI 0.2.12 worlds.
On Node and browser JS, load the bytes with your application and use
`WASI.preview2()`. The portable host provides in-memory stdio and guest
resources. OS preopens, native sockets and the native outgoing HTTP client
require `dart:io`. Pass a custom backend for other network environments.

The [fixed 0.2.12 WIT contract](tool/wasi_preview2_contract.lock.json) uses stable
upstream declarations by default. WIT adapter callers can pass
`features: {'informational-outbound-responses'}` to `prepareWitWorld` or
`bindWitWorld` to opt into informational HTTP responses.

WIT source escapes disappear when parsing. Bind and invoke a WIT function
by its semantic name, such as `wasi:http/types@0.2.12.incoming-body.stream`
for the method spelled `%stream` in WIT. A constructor uses the Component
Model key `[constructor]resource`. For example,
`wasi:http/types@0.2.12.[constructor]fields` constructs a fields resource.
A method named `%constructor` has the distinct key `resource.constructor`.
Overrides replace the corresponding host default. Implicit dependencies
accept local or package-qualified keys, with the local key taking priority.
Explicitly named interface copies require their own callbacks.

```dart
final proxyComponent = Component.decode(
  await File('proxy.component.wasm').readAsBytes(),
);
final proxyHost = WASI.preview2();
final request = WASIPreview2HttpIncomingRequest(
  method: const WASIHttpMethod.standard('get'),
  headers: WASIHttpFields(),
  pathWithQuery: '/',
  scheme: const WASIHttpScheme.standard('HTTP'),
  authority: 'example.test',
);
final response = await WASIPreview2ProxyRunner(proxyHost).handle(
  proxyComponent,
  request,
);
```

## WASI Preview3

The portable Dart interpreter runs commands and HTTP services on the VM,
Node.js and browser JS. Full-world guests exercise the same 0.3.0, 0.3.1 and
0.3.2 bindings on each runtime. Native filesystem preopens, OS sockets and
the built-in outgoing HTTP client require `dart:io`. On JS use `WASI.preview3()`
with bytes loaded by the application.

Decode a stable [WASI 0.3.0](https://github.com/WebAssembly/WASI/tree/3ee2a590c766594ae44a54730fc74fc27da5c609)
`wasi:cli/command` component and run its async entrypoint with the native
Preview3 host:

```dart
import 'dart:io';
import 'package:wasd/wasd.dart';

Future<void> main() async {
  final bytes = await File('app.component.wasm').readAsBytes();
  final component = Component.decode(bytes);
  final host = WASI.preview3(args: const ['app.component.wasm']);
  try {
    exitCode = await host.run(component);
  } finally {
    host.close(force: true);
  }
}
```

Preview3 commands built with a synchronous CLI adapter can import 0.2.x
`wasi:cli` and `wasi:io` alongside 0.3.x interfaces. The linker supplies those
interfaces on demand using the command's stdio and handle budget. It does
not grant a second filesystem, HTTP client or socket backend.

`WASIPreview3ServiceRunner` executes stable `wasi:http/service` components.
Each request is passed directly to the component handler; integrating it with
an HTTP server remains an application concern. Use `settle()` and `dispose()`
to observe and finish work that continues after response delivery.

```dart
final serviceComponent = Component.decode(
  await File('service.component.wasm').readAsBytes(),
);
final serviceHost = WASI.preview3();
final serviceRunner = WASIPreview3ServiceRunner(serviceHost);
try {
  final request = WASIPreview3HttpRequest.noTrailers(
    headers: WASIHttpFields(),
  )
    ..method = const WASIHttpMethod.standard('get')
    ..pathWithQuery = '/';
  final result = await serviceRunner.handle(
    serviceComponent,
    request,
  );
  if (!result.isOk) {
    throw StateError('service failed: ${result.errorCode}');
  }
  final response = result.value!;
  try {
    print('status=${response.statusCode}');
    // Forward response.contents and response trailers to the client here.
  } catch (_) {
    await response.cancel();
    rethrow;
  }
  await response.completeTransmission(
    const WASIHttpResult<void>.ok(null),
  );
  await serviceRunner.settle();
} finally {
  try {
    await serviceRunner.dispose();
  } finally {
    serviceHost.close(force: true);
  }
}
```

Each successful service response retains its component resource scope while
its body and trailers are in flight. Call `completeTransmission` after the
client observes the response, or `cancel` when abandoning it, so that scope is
released deterministically. `settle()` observes guest continuation failures
after transmission, and `dispose()` finishes
retained work before the host closes.

The frozen Preview3 contract covers the six stable `random`, `clocks`,
`filesystem`, `sockets`, `cli`, and `http` packages and eight import/execution
worlds. `wasi:clocks/timezone` is not part of that contract.

## Module Metadata

```dart
import 'dart:typed_data';
import 'package:wasd/wasd.dart';

Future<void> main() async {
  final wasmBytes = loadYourModuleBytes();
  final module = await WebAssembly.compile(wasmBytes.buffer);
  final imports = Module.imports(module);
  final exports = Module.exports(module);

  print('imports=${imports.length} exports=${exports.length}');
}

Uint8List loadYourModuleBytes() => throw UnimplementedError();
```

## Verification

Run these checks from a clone of the [source repository](https://github.com/medz/wasd).
The published package omits test fixtures and development tools.

```bash
dart analyze
dart run tool/public_api.dart
tool/test_package_consumer.sh
dart test test/wasi_test.dart test/wasm_test.dart
dart test test/wasi_preview2_conformance_test.dart test/wasi_preview2_http_proxy_toolchain_test.dart
dart test test/wasi_preview3_async_runtime_test.dart test/wasi_preview3_service_runner_test.dart test/wasi_preview3_standard_wit_test.dart test/wasi_preview3_sockets_test.dart
dart run tool/wasi_testsuite_gate.dart preview3 \
  --testsuite-dir=/path/to/wasi-testsuite-fixtures \
  --runner-dir=/path/to/wasi-testsuite-source/test-runner \
  --python=/path/to/venv/bin/python
```

The [standards matrix](https://github.com/medz/wasd/blob/main/doc/standards.md) records the pinned sources, checks
and limitations. Run `dart run tool/spec_runner.dart` after installing the
pinned tools with `tool/ensure_toolchains.sh`. It compares the Dart VM,
JavaScript and Wasm builds of the interpreter on identical inputs. Core
passes 65,336 commands in 261 files, including 1,248 external text assertions.
Threads passes 619 commands in four files, including 22 external text assertions.
Three opt-in proposals run separately. Custom descriptors passes 876 checks
in 14 files, custom page sizes passes 207 in five files and wide arithmetic
passes 109 in one file. The first two totals include 16 and four external
text assertions respectively. See the [interpreter options](https://github.com/medz/wasd/blob/main/doc/core_features.md).

The Preview1 harness exercises the same 72 selected official guests on the
VM, Node and Chrome interpreters and the Node and Chrome WebAssembly engines.
The Linux and macOS native AOT jobs verify the pinned inputs and require
72/72 official Preview1 cases and 45/45 official `0.3.0` cases to pass.
Use `preview1` or `preview3` in the gate command above. Separate command
and service guests cover each of `0.3.0`, `0.3.1` and `0.3.2` on all three runtimes.

The [Component Model execution suite](https://github.com/medz/wasd/blob/main/doc/standards.md) runs 74 files
at revision `0220da84209397d9067c19cac83dae969aa85a7b`.
All 1,747 commands pass. WASD handles 1,742 binary commands, including
validation, linking, cooperative threads, cancellation and cross-ABI calls.
The other five assertions check malformed text with `wasm-tools`.
The separate offline regression set retains 12 files and 352 commands.

## Compatibility Snapshot

Core modules use binary version `0x01 0x00 0x00 0x00`. The
[Core feature guide](https://github.com/medz/wasd/blob/main/doc/core_features.md) lists interpreter options,
host limits and public API checks.

### WASI Version

| WASI Version | Status |
| --- | --- |
| Preview 1 | Supported for `wasi_snapshot_preview1` command modules |
| Preview 2 | Interpreter execution for stable WASI 0.2.12 `wasi:cli/command` and `wasi:http/proxy` components, with the required `random`, `clocks`, `io`, `cli`, `filesystem`, `sockets`, and `http` host import bindings |
| Preview 3 | Interpreter execution for WASI 0.3.0–0.3.2 `wasi:cli/command` and `wasi:http/service` components across the frozen six-package, eight-world contract |

### Runtime Support

| Runtime | Preview1 host | Preview2 runner | Preview3 runner | Filesystem model |
| --- | --- | --- | --- | --- |
| Dart VM | In-repo `wasi_snapshot_preview1`; 72 selected official `wasm32-wasip1` command modules | Stable WASI 0.2.12 command and HTTP proxy components | WASI 0.3.0–0.3.2 commands and HTTP services | Real host preopens plus portable in-memory VFS |
| Node.js | In-repo `wasi_snapshot_preview1`, 72 selected guests on both engines | 0.2.12 command and HTTP proxy, portable host | 0.3.0–0.3.2 command and HTTP service, portable host | Preview1 host preopens and in-memory VFS |
| Browser JS | In-repo `wasi_snapshot_preview1`, 72 selected guests on both engines | 0.2.12 command and HTTP proxy, portable host | 0.3.0–0.3.2 command and HTTP service, portable host | Portable in-memory VFS |

The Preview2 and Preview3 runners implement specific WASI worlds. Use
`ComponentRuntime` for custom components. The Preview3 profile excludes
the unstable `wasi:clocks/timezone` interface.

Preview1 CPU-clock queries use host process/current OS thread CPU
time on 64-bit Linux/macOS and the corresponding Node CPU API when available.
Unsupported CPU clocks return `INVAL` without modifying guest output. These
host counters include time spent outside the guest. CPU-clock
`poll_oneoff` subscriptions return an event with `INVAL`, since CPU timers are
not implemented. Realtime and monotonic timers retain their existing behavior.

Use trusted roots for host filesystem preopens. WASD checks guest paths and
rejects replaced directories between calls on hosts that expose stable file
identities. Path operations still have a race if another process changes a
path component between checking it and using it. Do not give an untrusted
writer access to the same directory tree.

On supported 64-bit Linux and macOS hosts, Preview1 and Preview2 file
descriptors keep the original file open through rename and unlink. Preview2
file streams retain that object after the descriptor is dropped. Reads can
return short chunks of up to 64 KiB. Drop unused streams to release the file.
On Windows, close handles before deleting or renaming an open file.

With the sockets grant, Preview2 and Preview3 share a `WASISocketsBackend`.
On Linux and macOS an explicit TCP bind reserves a native socket. Listen
or connect consumes that reservation without reopening the port. On other
native platforms explicit TCP bind returns `not-supported`. Preview2 requires
a bind before listen. Outbound TCP connections do not require a prior bind.

Preview2 only reads another TCP chunk after the guest has consumed the
previous one. A pending send holds new write permits until it completes.
Use writes of up to 4096 bytes for `blocking-write-and-flush` or
`blocking-write-zeroes-and-flush`. Preview3 feeds incoming TCP data
directly into a bounded component stream.

Each native UDP socket buffers up to 256 datagrams. At capacity the host
pauses reads until a datagram is consumed. Dropping a pending TCP connection
cancels the underlying connection task.

Preview3 synchronous socket imports may return pending Dart callbacks. The
component runner waits for them before returning to the guest. Preview3 can
also listen without a prior bind using `dart:io`. Both profiles use `dart:io`
for unbound TCP connects and UDP. On supported systems the host applies
options to active sockets. Accepted connections inherit the listener's
settings. Set the backlog before starting the listener.

`RawDatagramSocket` has no IPv6-only bind option, so an IPv6 wildcard UDP socket
may also reserve the matching IPv4 port. IPv4 and IPv4-mapped datagrams are
discarded before they reach that IPv6 guest socket. Native addresses with
nonzero IPv6 flow info or numeric scope IDs return `not-supported` because
`dart:io` cannot preserve those fields.

Dart `HttpClient` does not expose HTTP trailers. Native outgoing-handler
requests with trailers and incoming responses that declare trailers therefore
report `HTTP-protocol-error`. Proxy response trailers remain available to the
host caller. The Preview3 native client likewise reports
`HTTP-protocol-error` for outgoing request trailers and declared incoming
response trailers.

Native outgoing HTTP preserves encoded response bodies and redirect responses.
It does not transparently decompress content or follow redirects.

The socket resolver performs dependency-free IDNA ToASCII conversion for a
conservative canonical Unicode subset and validates existing A-labels.
Disallowed symbols, malformed A-labels, and labels that require Unicode
normalization tables or ContextJ/ContextO processing are rejected with
`invalid-argument` instead of producing a non-canonical DNS name.

## Contributing

Contributions are welcome through pull requests and issues.

- Follow existing lint/style rules (`dart format .`, `dart analyze`)
- Add focused regression tests for behavior changes
- Keep changes scoped and reproducible with command output

## License

WASD is licensed under the MIT License. See [LICENSE](LICENSE).
