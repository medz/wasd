# WASD

[![pub package](https://img.shields.io/pub/v/wasd.svg)](https://pub.dev/packages/wasd)
[![Dart SDK](https://img.shields.io/badge/Dart-%3E%3D3.11.0-0175C2?logo=dart)](https://dart.dev/)
[![License](https://img.shields.io/github/license/medz/wasd)](LICENSE)
[![GitHub Stars](https://img.shields.io/github/stars/medz/wasd?style=social)](https://github.com/medz/wasd/stargazers)

**A pure Dart WebAssembly runtime for Dart and Flutter ecosystems.**

WASD provides Dart-native WebAssembly execution with a pure Dart core runtime layer, so you can embed and run Wasm modules directly from Dart code without relying on a native runtime dependency in the core library.

## Overview

WASD is a Dart package for:

- Decoding and validating WebAssembly binaries
- Compiling and instantiating modules from bytes or streams
- Instantiating modules with host imports
- Executing exported functions from Dart
- Running WASI Preview1 command modules
- Running stable WASI 0.2.12 command and HTTP proxy components on VM, Node and browser JS
- Running WASI 0.3.0–0.3.2 command and HTTP service components on VM, Node and browser JS
- Inspecting module imports/exports/custom sections

## Why WASD

- Pure Dart core runtime, aligned with Dart/Flutter embedding workflows
- Public API that mirrors WebAssembly-style operations (`compile`, `instantiate`, `validate`)
- Explicit host integration via import maps and typed wrappers
- Built-in WASI Preview1 host plus Preview2 and Preview3 runners through `WASI`
- Regression-oriented tests and conformance tooling in-repo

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

Version `0.6.2` fixes Dart 3.14 analysis and adds native reference bindings,
Component composition and continuation improvements, and corrected stable
WASI 0.2.12 contracts. It retains instance-local Component handles, typed
ownership transfer and resource destructors. JavaScript backends support typed
asynchronous host imports through JSPI. Original host errors and stacks are
preserved on supported VM, Node and browser paths. It retains Dart VM
[multi-memory opt-in](doc/core_features.md), [numeric host globals](doc/host_globals.md),
[unambiguous import names](doc/import_identity.md), and floating-point/GC
initialization fixes. [Public numeric tags and exceptions](doc/host_tags.md)
propagate between host and guest on Dart VM and Dart2js on Node and Chrome;
native modules require `CoreFeature.exceptionHandling`.

It also includes [synchronous Component map adapters](doc/component_maps.md),
Component name attributes and named WIT interfaces. The WASD execution gate
retains the twelve-file Component suite (`352/352` commands) alongside a
[growing set of complete files](doc/standards.md) from the pinned 74-file
Component Model inventory. The Core 3.0 gate checks
all `261` official source files and `65,336` commands. These are distinct internal
execution gates; public API and other runtime coverage remain separate.

WASI `0.3.2`, `0.3.1` and `0.3.0` share versioned host bindings. The interpreter
executes command and HTTP service guests, preferring the newest supported
export. WIT resolution checks all six stable packages and eight worlds.
The official 45-case suite remains a
`0.3.0` native compatibility gate. The Preview1 gate freezes all 72 selected
official `wasm32-wasip1` cases and verifies every fixture and runner input.
The portable harness runs those same 72 guests with an in-memory filesystem
on the VM, Node and Chrome interpreters and the Node and Chrome WebAssembly
engines. The Linux and macOS native gates use the upstream test runner.
These gates do not establish full Core, Component Model or WASI conformance, as
described in the [standards and acceptance plan](doc/standards.md).

Component callers can continue after `task.return` while the callee remains
suspended in a synchronous stream copy. Synchronous composition supports
module/component forwarding, nested instance exports and ordered nested starts.
Exported stream/future type aliases and equality-bound type imports retain
their original type context and runtime resource identity.

The interpreter shares [global](doc/host_globals.md) and table storage across
instances. Functions, globals, tables and [exception tags](doc/host_tags.md)
accept typed and non-nullable references. The guest declaration controls
nullability and assignment, including across modules with different type
indices. Function references preserve their signatures and asynchronous
targets. Use `WasmGcRef` for opaque guest structs, arrays and boxed values,
and `Exception` for `exnref`.

Use `Module.interpreted` for these bindings on Node and browsers. The
[JavaScript adapter](doc/host_globals.md) supports primitive externref
conversion and limits access to guest function references.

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
  if (addExport is! FunctionImportExportValue) {
    throw StateError('Expected `add` export to be a function.');
  }

  final result = (addExport.ref([20, 22]) as num).toInt();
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
final add = instance.exports['add'] as FunctionImportExportValue;
print(add.ref([20, 22])); // 42
```

[Interpreter options and limits](doc/core_features.md) include instruction
fuel, call depth, total linear memory bytes and table elements. The same store
can be passed to `WasmComponentRuntime` and the Preview2/3 runners. Component
hosts can also cap live handles with `WASIComponentResourceTable(maxHandles: …)`.

## Host Function Imports

Provide host callbacks with `Imports` and `ImportExportKind.function`:

```dart
import 'dart:typed_data';
import 'package:wasd/wasd.dart';

Future<void> main() async {
  final wasmBytes = loadYourModuleBytes();
  final imports = <String, ModuleImports>{
    'env': {
      'plus': ImportExportKind.function((args) {
        final a = args[0] as int;
        final b = args[1] as int;
        return a + b;
      }),
    },
  };

  final runtime = await WebAssembly.instantiate(wasmBytes.buffer, imports);
  final usePlus = runtime.instance.exports['use_plus'];
  if (usePlus is! FunctionImportExportValue) {
    throw StateError('Expected `use_plus` export to be a function.');
  }

  print(usePlus.ref([4, 5])); // 9
}

Uint8List loadYourModuleBytes() => throw UnimplementedError();
```

If a module imports a callback with a `Future` return type, its function exports
return Futures too: use `await usePlus.ref([4, 5])`. Instances with only synchronous
imports keep synchronous exports. A callback declared as `Object?` or
`FutureOr<Object?>` that produces a Future is rejected without replaying the guest;
adapt it with
`(args) async => await callback(args)`. On JavaScript, asynchronous imports require
the engine's `WebAssembly.Suspending`, `WebAssembly.promising`, and
`WebAssembly.JSTag` APIs. Core start functions cannot await host callbacks.

## WASI Preview1

Use `WASI` and call `_start` through `wasi.start(instance)`.

```dart
import 'package:wasd/wasd.dart';

Future<void> main() async {
  final wasmBytes = loadWasiModuleBytes();
  final wasi = WASI(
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
final wasi = WASI(stdoutSink: stdout.add, stderrSink: stderr.add);
```

## Component Model

For an embedded Core definition, `component.coreModuleAt(index)` returns a
reusable `Module`. Inspect it with `Module.imports`, `Module.exports` and
`Module.customSections`, or instantiate it with `Instance` or `WasmStore`.
Reading a definition validates its code without running any start function.

Use `WasmComponentRuntime` from `package:wasd/wasm.dart` to run a component
without a WASI command or HTTP world. The following component imports
`source: func() -> u32` and exports `call: func() -> u32`. It adds one to
the value it receives from the host.

```dart
import 'dart:typed_data';
import 'package:wasd/wasm.dart';

Future<Object?> callComponent(Uint8List bytes) async {
  final runtime = WasmComponentRuntime(
    component: WasmComponent.decode(bytes),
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

## Component host permissions

`WASI.preview2()` and `WASI.preview3()` start with no system network access.
This also applies to the `.native` constructors and to Preview3's built-in
Preview2 compatibility imports. To migrate a host that requires the previous
network behavior, grant only the transports the guest uses.

| Option | Access on the Dart VM |
| --- | --- |
| `network: const {WASINetworkAccess.http}` | Outbound HTTP and HTTPS, including the client's own DNS lookups |
| `network: const {WASINetworkAccess.sockets}` | System name resolution, TCP and UDP, including listening |
| `preopens: {'/data': hostPath}` | Read access to the mapped directory |
| `canMutatePreopens: true` | Write access within the mapped directories |
| `maxHandles: 256` | Up to 256 live component resource handles shared across the host |

An HTTP service can accept requests supplied by Dart without outbound access.
Explicitly supplied hosts, resolvers and callbacks keep their own policies.
Call `host.close()` when a component host is no longer needed. Use
`host.close(force: true)` to abort active requests. Preview3 also closes the
HTTP client of its built-in Preview2 compatibility host. Injected hosts and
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
  final component = WasmComponent.decode(bytes);
  final host = WASI.preview2(args: const ['app.component.wasm']);
  final result = await WASIPreview2CommandRunner(host).run(component);

  print('exitCode=${result.exitCode}');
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
`bindWitWorld` to opt into informational HTTP responses. Earlier 0.2.x contract
aliases and historical host callback entrypoints remain available.

Parsed WIT names and labels use semantic identifiers: `%stream` becomes
`stream`. Callback maps and invocation also accept the historical escaped
spelling. Supplying different callbacks for both spellings in one map throws
`StateError`; user overrides are applied after host defaults.
Resource constructors expose `isConstructor: true`. An ordinary resource method
named `constructor` keeps the callback key `resource.%constructor`, alongside
`resource.constructor` for the actual constructor. Newly implicit dependencies
accept local or package-qualified callback keys, with the local key taking
priority; explicitly named interface copies require their own callbacks.

```dart
final proxyComponent = WasmComponent.decode(
  await File('proxy.component.wasm').readAsBytes(),
);
final proxyHost = WASI.preview2();
final request = WASIPreview2HttpIncomingRequest(
  method: const WASIPreview2HttpMethod.standard('get'),
  headers: WASIPreview2HttpFields(),
  pathWithQuery: '/',
  scheme: const WASIPreview2HttpScheme.standard('HTTP'),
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
  final component = WasmComponent.decode(bytes);
  final host = WASI.preview3(args: const ['app.component.wasm']);
  try {
    final result = await WASIPreview3CommandRunner(host).run(component);
    print('exitCode=${result.exitCode}');
  } finally {
    host.close(force: true);
  }
}
```

`WASIPreview3ServiceRunner` executes stable `wasi:http/service` components.
Each request is passed directly to the component handler; integrating it with
an HTTP server remains an application concern. Use `settle()` and `dispose()`
to observe and finish work that continues after response delivery.

```dart
final serviceComponent = WasmComponent.decode(
  await File('service.component.wasm').readAsBytes(),
);
final serviceHost = WASI.preview3();
final serviceRunner = WASIPreview3ServiceRunner(serviceHost);
try {
  final request = WASIPreview3HttpRequest.noTrailers(
    headers: WASIPreview3HttpFields(),
  )
    ..method = const WASIPreview3HttpMethod.standard('get')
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
    const WASIPreview3HttpResult<void>.ok(null),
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

```bash
dart analyze
dart test test/wasi_test.dart test/wasm_test.dart
dart test test/wasi_preview2_conformance_test.dart test/wasi_preview2_http_proxy_toolchain_test.dart
dart test test/wasi_preview3_async_runtime_test.dart test/wasi_preview3_service_runner_test.dart test/wasi_preview3_standard_wit_test.dart test/wasi_preview3_sockets_test.dart
dart run tool/wasi_testsuite_preview3_runner.dart \
  --testsuite-dir=/path/to/wasi-testsuite \
  --runner-dir=/path/to/wasi-testsuite/test-runner \
  --python=/path/to/venv/bin/python
```

The historical `0.5.0` and `0.6.0-dev.1` `wasm32-wasip3` baseline
passes `39/45` fixtures. The six failures
(`sockets-tcp-bind`, `sockets-tcp-listen`, `sockets-echo`,
`sockets-tcp-connect`, `sockets-tcp-receive`, and `sockets-tcp-send`) require
the explicit native TCP bind/listen split that `dart:io` cannot represent; they
fail with `not-supported`. There are no skips, expected failures, or unexpected
passes.

Version `0.6.0` retains the `45/45` frozen official `0.3.0` fixture gate first
qualified in `0.6.0-dev.2` through the native AOT runner, with zero failures, skips, expected failures or
unexpected passes. The fixed input revisions and counts are recorded in
`tool/wasi_preview3_contract.lock.json`.

Version `0.6.0` includes native Preview3 TCP bind/listen on Linux and macOS using
the same OS socket through bind, listen or connect. Bind assigns
a local address without starting a listener; address reuse follows the WASI
contract and platform semantics. Monotonic waits recheck their deadlines after
timer wakeups so they cannot complete early. These changes were absent from
`0.6.0-dev.1`. Native CI runs the fixed official set through one
compiled AOT runtime per Linux/macOS job and runs host unit regressions on the
JIT VM. Other native platforms still report `not-supported` for explicit TCP
bind.

The [Component Model execution suite](doc/standards.md) runs 74 complete
WAST files at revision `0220da84209397d9067c19cac83dae969aa85a7b`.
All 1,747 commands pass. WASD handles 1,742 binary commands, including
validation, linking, cooperative threads, cancellation and cross-ABI calls.
The other five assertions check malformed text with `wasm-tools`.
The separate offline regression set retains 12 files and 352 commands.

An older async draft has its own compatibility check. WASD decodes `37/37`
binary fixtures. `wasm-tools` 1.254.0 validates `31/31` async scripts and
Wasmtime `48.0.0 (e8ac8c27f)` executes `31/31` reference scripts. This draft
uses the removed `cancellable` option, so the check keeps its original validator.

## Compatibility Snapshot

See [Standards coverage and the road to 1.0](https://github.com/medz/wasd/blob/main/doc/standards.md) for the fixed
specification targets, implementation evidence, and remaining acceptance gates.

### WebAssembly Implementation Version

| Item | Version | Status |
| --- | --- | --- |
| Core Wasm module binary | `0x01 0x00 0x00 0x00` | Supported |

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
`WasmComponentRuntime` for custom components. The Preview3 profile excludes
the unstable `wasi:clocks/timezone` interface.

Preview1 CPU-clock queries in `0.6.0` use host process/current OS thread CPU
time on 64-bit Linux/macOS and the corresponding Node CPU API when available.
Unsupported CPU clocks return `INVAL` without modifying guest output. These
are host counters; they do not isolate CPU consumption per guest. CPU-clock
`poll_oneoff` subscriptions return an event with `INVAL`, since CPU timers are
not implemented. Realtime and monotonic timers retain their existing behavior.

Native Preview3 filesystem preopens reject guest absolute paths, `..`
traversal, and symlink escapes at resolution time. Dart exposes path-based
filesystem APIs rather than descriptor-relative traversal, so WASD cannot
close a time-of-check/time-of-use race if another process can concurrently
replace a preopen path component. Use preopen directories that untrusted
actors cannot modify when filesystem isolation is required.

When `dart:io` cannot faithfully implement a Preview2 socket operation, the
native adapter returns `not-supported` instead of reporting simulated success.
Preview2 native TCP bind/listen is currently unsupported; Preview2 native TCP
connect and UDP bind/connect remain available.

Preview3 synchronous socket imports may return pending Dart callbacks; the
component runner waits for them before returning to the guest. The development
Linux/macOS backend uses native sockets for explicitly bound TCP endpoints;
unbound TCP listen and connect continue to use `dart:io`. These operations wait
for real OS endpoints before reporting success. Native UDP bind and implicit UDP
connect likewise wait for a real `RawDatagramSocket`. TCP and UDP option values
are applied through native raw socket options when an active endpoint exists.
`RawDatagramSocket` has no IPv6-only bind option, so an IPv6 wildcard UDP socket
may also reserve the matching IPv4 port; IPv4 and IPv4-mapped datagrams are
discarded before they reach that IPv6 guest socket. Native addresses with
nonzero IPv6 flow info or numeric scope IDs return `not-supported` because
`dart:io` cannot preserve those fields.

Dart `HttpClient` does not expose HTTP trailers. Native outgoing-handler
requests with trailers and incoming responses that declare trailers therefore
report `HTTP-protocol-error`; proxy response trailers remain available to the
host caller. The Preview3 native client likewise reports
`HTTP-protocol-error` for outgoing request trailers and declared incoming
response trailers.

Native outgoing HTTP preserves encoded response bodies and redirect responses;
it does not transparently decompress content or follow redirects.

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
