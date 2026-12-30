# WASD architecture

Choose the smallest entrypoint your application needs. Arrows show which
runtime a layer uses and where it obtains host services.

```mermaid
flowchart TD
  API("Public API") --> Core("WebAssembly Core")
  API --> CM("Component Model")
  API --> WASI("WASI")
  WASI --> P1("Preview1")
  WASI --> P2("Preview2")
  WASI --> P3("Preview3")
  P1 --> Core
  P1 --> Host("Host Capabilities")
  P2 --> CM
  P2 --> Host
  P3 --> CM
  P3 --> Host
  CM --> Core
  Host --> Native("Native")
  Host --> Node("Node.js")
  Host --> Browser("Browser")
```

| Entrypoint | Responsibility |
| --- | --- |
| [wasm.dart](../lib/wasm.dart) | Compile and instantiate Core modules. Select the interpreter or the platform engine. A store owns link state and execution budgets. |
| [component.dart](../lib/component.dart) | Decode and run components, bind WIT interfaces and manage canonical resources, streams and futures. Components can run without WASI. |
| [wasi.dart](../lib/wasi.dart) | Select a host with `WASI.preview1()`, `WASI.preview2()` or `WASI.preview3()` and grant access to host services. |
| [wasd.dart](../lib/wasd.dart) | Import all three entrypoints together. |

For native applications that supply a `dart:io` client,
[wasi_io.dart](../lib/wasi_io.dart) exports the two HTTP adapters.
The portable entrypoints compile without `dart:io`. Both component
profiles resolve preopens, DNS and sockets through the same host
[capabilities](../lib/src/host/native/capabilities.dart). Injected
backends take precedence over platform defaults.

## One execution path per binary format

[Preview1](../lib/src/wasi/preview1/common/wasi.dart) binds Core functions.
Its syscalls check guest memory, translate descriptors and return errno values.
The [same binding](../lib/src/wasi/preview1/common/host.dart) resolves
overlapping mounts, checks permissions and manages descriptor offsets on
all platforms. The [native](../lib/src/host/native/system_files.dart) and
[Node.js](../lib/src/host/js/system_files.dart) implementations open system
files and return host errors. Neither adapter deals in guest descriptors
or Preview1 error numbers. Browsers use the in-memory filesystem.

[Preview2](../lib/src/wasi/preview2/component_host.dart) and
[Preview3](../lib/src/wasi/preview3/component_host.dart) bind WIT imports
through the [Component Model](../lib/src/component). Each host defines its own
resource identities. Sharing an HTTP field value between hosts does not make
its integer handle valid in another table.

The [canonical binding plan](../lib/src/component/canonical_host.dart) records
the component's resource, stream and future declarations. Each binding owns
its type indexes. Two components can use index zero on the same host while
sharing a handle budget and scheduler. Imported resources share identity
through explicit type bindings.

Inside a component, one Core instance can import a function from another.
The [component linker](../lib/src/component/native_runtime.dart) passes the
original function reference to Core. This keeps the guest call stack, tail
calls and store limits intact. Canonical ABI adapters supply callbacks at
the boundary between Core and component values.

The [command linker](../lib/src/wasi/component_runner.dart) resolves the
interfaces a guest declares. A Preview3 component can import synchronous
0.2.x CLI and I/O functions. Those bindings reuse its process settings,
streams and handle budget. They grant no additional filesystem or network
access.

## Host services and versioned bindings

[Host capabilities](../lib/src/host) provide data and operations independent
of WIT and guest memory. [Component bindings](../lib/src/wasi/component)
translate them into resource handles, variants and callbacks. Version-specific
adapters implement the parts that differ. For example, a 0.2 random read
requests an exact length while a 0.3 read specifies a maximum. An HTTP proxy
uses pollable streams, while a service returns asynchronous streams and futures.

The [native HTTP transport](../lib/src/host/native/http.dart) owns requests,
timeouts, cancellation and response subscriptions. It waits for each adapter
to accept a chunk before restarting the network timer. A slow guest therefore
limits buffering without consuming the timeout for the next network read.

[Socket operations](../lib/src/host/sockets.dart) expose one result to both
profiles. Preview2 polls it and Preview3 awaits it. The [native backend](../lib/src/host/native/sockets.dart)
owns connection cancellation, address conversion and UDP backpressure.
The [WIT binding](../lib/src/wasi/component/sockets.dart) checks addresses,
keeps the pending operation on the socket and publishes option changes only
after the backend accepts them. An accepted connection inherits an immutable
snapshot of the listener settings.

The [TCP backend](../lib/src/host/native/network.dart) supplies
bytes on demand. The receiver waits for the guest stream to accept each
chunk before reading again. Both system sockets and
[explicitly bound endpoints](../lib/src/host/native/tcp_posix.dart) use that
same contract. Preview2 translates readiness into pollable streams.
Preview3 awaits each transfer and drives the component stream. No transport
allocates a guest handle.

Native Dart supplies system files and opt-in networking. Node.js can expose
preopened directories through its filesystem module. Browsers use virtual
files and Web Crypto. A network grant cannot add a missing platform service.
See [host permissions](../README.md#component-host-permissions) and the
[verification matrix](standards.md) for the supported subset.

The [dependency test](../test/architecture_test.dart) checks imports, exports,
conditional targets and parts. Core has no dependency on the other layers,
the Component Model depends only on Core, and each Preview binds its own ABI.
