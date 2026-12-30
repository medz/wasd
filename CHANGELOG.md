## Unreleased

- Component validation preserves the defining scope of nested aliases and
  checks value exports against their declared types and equality bounds.
  Handwritten binaries must encode value type indices as nonnegative signed
  LEB33 values. For example, encode index 64 as `c0 00`.

- Preview2 now uses the same native sockets as Preview3. On Linux and macOS,
  `WASINetworkAccess.sockets` enables TCP bind and listen for Preview2.
  Accepted connections inherit listener settings. The default host grants
  no system network access.

- **Breaking** Imports and exports share `ModuleBindings`. Supply memories,
  globals, tables and tags directly. Wrap callbacks with `FuncRef(callback)`
  and call an exported `FuncRef` with its argument list. Module descriptors
  use `ExternKind`. Instance exports and Preview1 imports are read-only.

- **Breaking** `FuncRef` wraps a `WasmFunction`. Call it with one list of
  positional Wasm arguments. The JS adapter preserves guest function identity
  and Dart objects across calls, globals, tables and exception payloads.
  Repeated imports bind the host callback to each declared signature.
  Synchronous traps and guest exceptions reach Dart in `dart2wasm` builds
  on engines with `Promise.try`.

- JavaScript host callbacks receive every declared argument, including
  trailing null references. Linking converts only requested imports and
  treats module and field names as literal strings.

- Streaming compilation and instantiation accept slices and reusable input
  buffers. A read failure cancels the subscription and propagates the
  original error on the VM, Node.js and browsers.

- Core linking keeps the module and field names together as a pair. Global
  imports share one typed binding for storage, mutability and reference types.

- Core modules linked inside a component now share the same call stack.
  `WasmStore.maxCallDepth` applies across module boundaries, and tail
  calls reuse their caller's frame.

- Indirect calls and reference casts now use the declared Wasm subtype
  relation for imported host functions. Instances of a compiled module
  share function definitions and retain distinct function references.

- Functions now allocate slots only for the locals they reference. Both
  validation and execution keep unused runs of local declarations compact.

- Invalid branch hints no longer prevent compilation or instantiation.
  The interpreter and JavaScript adapter expose the original custom section
  bytes, including when compiling from a stream.

- Function validation checks every instruction against the current operand
  stack, including mixed GC and numeric code. Typed selects use their declared
  result type. Branches check each target and preserve valid polymorphic
  results after unreachable instructions.

- An unavailable nested Preview1 directory grant now masks the parent
  mount at that path, including when the configured path names a file.

- Preview1 checks directory ancestry across overlapping mounts before
  renaming. A rejected move into a descendant leaves the target intact.
- Node.js resolves configured directory symlinks when granting access.
  No-follow hard links to symlinks share the original inode on Linux and
  report `NOTSUP` on other Node platforms.

- Preview2 TCP connections now read one chunk at a time. Writes wait for
  the previous transfer before issuing a new permit. Receive shutdown
  discards unread data. Blocking writes accept up to 4096 bytes.
- Component hosts check handle capacity before returning a socket and its
  streams or a list of preopened directories. A failed allocation leaves
  the previous handles available for cleanup or retry.
- Node.js preopens work without a global CommonJS loader. Preview1 copies
  file data back into interpreter-owned memory when compiled with dart2wasm.
  File reads and writes transfer only the requested byte range.
- Both component profiles validate DNS names before calling the resolver.
  Native UDP uses a bounded receive queue, filters IPv4-mapped traffic
  on IPv6 sockets and rejects unrepresentable endpoint metadata. Dropping
  a pending Preview2 TCP connection now cancels the system connection task.
- Fixed secure random bytes and words returning zero for WASI components
  compiled with dart2wasm. Web Crypto now writes through to Dart buffers.
- Native HTTP clients pause the response subscription when a guest is
  behind. Force-closing the host releases pending transfers, including
  uploads waiting for guest data and downloads waiting for buffer space.
- Both component profiles reject user information in HTTP and HTTPS
  authorities regardless of scheme casing. Native TLS handshake failures
  return `TLS-protocol-error`.
- Preview2 polls release the pending timer when I/O completes and subscribe
  only once per resource, preserving all ready indexes. Preview3 clock
  imports now exclude the unstable timezone interface on every version.

### Migration

- `WebAssembly` is now a final result type. Use `WebAssembly.instantiate` or
  `WebAssembly.instantiateStreaming` to obtain the compiled module and its
  instance. Code that previously implemented `WebAssembly` can accept
  `Module` and `Instance` directly.
- Remove the `features` argument from `Component.decode`. Embedded modules use
  a fixed Core configuration. `WasmFeatureSet` and `WasmFeatureProfile` have
  been removed. Pass a set of `CoreFeature` values to `Module.interpreted`.
- Enable `CoreFeature.threads` for shared memory declarations, including
  imports. Use `CoreFeature.customPageSizes` for explicit page sizes and
  `CoreFeature.wideArithmetic` for double-width integer operations.
  The interpreter now rejects invalid page sizes at compile time.
- Enable `CoreFeature.customDescriptors` for experimental exact function
  imports, exact heap types and struct descriptors. The interpreter and
  component decoder now reject reserved reference type codes. Type indices
  in fields must be visible in their recursive group.
- Recompile modules that use pre-standard exception instructions. The
  interpreter accepts Core 3.0 `try_table`, `throw` and `throw_ref`.
- Each `ComponentHost.bindComponent` and `ComponentHostBindingPlan.bind`
  call creates instance-local resource, stream and future types. Remove the
  `instanceLocalAsyncValues` argument. Bindings share a handle budget
  and scheduler, and can reuse the same type indexes.
- Bind imported resources by name with `ComponentRuntime(resources: ...)`.
  Create resource types with `host.table.defineType<T>()`. The guest no
  longer needs a type alias to give the host a numeric binding index.
- Use the same callback keys for WIT and binary components. Drop WIT source
  escapes such as `%stream` from callback names. Rename constructor keys from
  `resource.constructor` to `[constructor]resource` and use `resource.constructor`
  for ordinary methods named `%constructor`. Use `WitFunction.name` for the
  interface-local key.

- Grant system directories with `preopens` and `canMutatePreopens`.
  Grant sockets through `network: const {WASINetworkAccess.sockets}`.
  The preview-specific native filesystem and socket subclasses have been
  removed. For a custom `dart:io` HTTP client, import
  `package:wasd/wasi_io.dart` alongside `package:wasd/wasi.dart`.
  Portable applications can inject their own HTTP and socket backends.
- Read `WASIPreview2HttpOutgoingBody.chunks` once to stream an upload.
  Its `bytes` getter returns buffered data only. Collect the stream explicitly
  if an application needs to keep a copy after sending it.
- Use a named signal such as `WASIProcessSignal.term` in process handlers.
  The Preview1 binding decodes `proc_raise` numbers and rejects zero.
  The signal enum no longer exposes raw codes or a no-signal case.
- `Component.decode` rejects obsolete async resource destructors and nonzero
  reserved bytes on scheduling instructions. Rebuild components using the
  current binary grammar. Enable nested namespaces and packages at decode
  time with `allowNestedNames: true`. `validate()` and the runtime use the
  same setting for the whole component tree.
- Use one `WASISocketsBackend` for both component profiles. Return a
  `WASITcpBinding` from `startTcpBind` and pass the backlog to
  `startTcpListen`. A `WASITcpConnection` receiver awaits the consumer
  of each byte chunk. The binding owns the guest streams.
- `WASIUdpBinding.tryReceive` reads one datagram or returns a successful
  null when there is no data. `trySend` attempts one datagram. Preview2
  batches reads and manages send permits. Preview3 waits for readiness.
- HTTP fields, entries, methods, schemes, request options and results now
  use the same `WASIHttp*` types for both component profiles. Resource
  handles still belong to the table and profile that created them.
- Inject `WASIRandomHost` into either component profile. Read the versioned
  callbacks from `host.standardImports`. The 0.2 exact-length and 0.3
  short-read contracts remain distinct.
- Run either component command with `await host.run(component, store: store)`.
  It returns an integer exit code. Catch `ComponentExecutionException` for
  execution failures. `WASIExit` is the process exit signal across profiles.
- Preview3 exposes its own imports. Mixed CLI components resolve 0.2.x
  stdio and I/O when required. The implicit second network and filesystem
  host and `preview2CompatibilityHost` have been removed. Use
  `host.cliHost.stdoutBytes` or `stderrBytes` for both output paths.
- Create hosts with `WASI.preview1()`, `WASI.preview2()` or `WASI.preview3()`.
  The first returns a `WASIPreview1Host` for Core modules. The other two
  share `WASIComponentHost` for component and WIT binding. Choose the
  correct constructor instead of passing a version or using `.native`.
  Read the component profile from `host.profile`. An injected resource
  table and a supplied `maxHandles` must agree.
- Pass a `ComponentResourceTable` directly to `ComponentHost(table: ...)`
  and supply `host:` to `ComponentRuntime`. Control async admission via
  `host.backpressure`. Scheduler internals, per-builtin canonical hosts and
  their memory helpers are private to the runtime.
- Import `package:wasd/component.dart` for the Component Model or
  `package:wasd/wasd.dart` for all three layers. The Core and WASI entrypoints
  no longer re-export the component implementation. Use `Component` and
  `ComponentRuntime` to decode and run components. Generic types use
  `Component` or `Wit` in place of `WasmComponent`, `WASIComponent` or
  `WASIComponentWit`. Use `ComponentResourceDefinition` for the binary
  declaration, `ComponentResourceType<T>` for a host resource identity and
  `ComponentSignature` for a component type. WASI version profiles stay in
  `package:wasd/wasi.dart`.
- Configure both Preview2 and Preview3 preopens with `WASIFilesystemDirectory`
  and `WASIFilesystemDirectoryEntry`. The two hosts keep separate resource
  handles and use the same file objects. Rename filesystem callbacks to
  use the `WASIFilesystem` prefix and return `WASIFilesystemResult` with
  `WASIFilesystemError` for failures. For regular files supply `bytes` or
  `currentSize` and `readChunk(offset, maxBytes)`. The unbounded `readBytes`
  callback and the regular file's separate `size` argument have been removed.
- Replace `component.coreModules.length` with `component.coreModuleCount`
  and `component.coreModules[i]` with `component.coreModuleAt(i)`. This returns
  a validated `Module`. Use `Module.imports`, `Module.exports` and
  `Module.customSections` for metadata. Raw interpreter objects stay private.
- Component streams and futures now expose host operations only. Use
  `readWhenAvailable` and `writeWhenAvailable` for streams, `readWhenReady`
  and `complete` for futures, and `cancel` to cancel an endpoint. The runtime
  owns Canonical ABI buffer copies, cancellation requests and event delivery.
- Native component hosts now start with system networking disabled. Pass
  `network: const {WASINetworkAccess.http}` for outgoing HTTP or
  `network: const {WASINetworkAccess.sockets}` for DNS, TCP and UDP.
  Supply both for a guest that needs both transports. Injected hosts
  retain their own access policies.
- Preview1 `proc_raise` requires a `procRaiseHandler` or
  `allowProcessSignals: true`. Without a grant it returns `NOTCAPABLE`.
- Update exhaustive switches over `CoreFeature`, `ValueKind` and `TableKind`
  for the added features and reference kinds. The interpreter accepts
  `v128` as a 16-byte `ByteData` view and preserves typed function, GC and
  exception references across imports.

### Runtime

- Reject mismatched reference, vector and aggregate initializers during
  compilation. Validate indirect call indices before checking stack types.
  The Core and threads runners now share one execution path and report
  external text assertions separately.
- Reuse validated code across instances, snapshot custom-section bytes and
  release unreachable instance graphs. Synchronous and asynchronous calls
  share instruction dispatch and an explicit call stack.
- Select the Dart interpreter with `Module.interpreted` on VM, Node.js and
  browser JS. Use `WasmStore` to limit instruction fuel, call depth, linear
  memory and table elements. Support 64-bit memory and table descriptors,
  cooperative atomic waits and notification on shared memory.
- Run custom components with `ComponentRuntime`. Validate composition,
  canonical memory and ownership, support cancellation and cooperative guest
  threads, and surface failures after `task.return` through `settle()`.

### WASI

- Add read-only Preview1 preopens, descriptor limits, explicit virtual mounts
  and component handle limits. Keep native file operations bound to opened
  files, reject stale directory handles and bound Preview2 file stream reads.
- Run CLI commands and HTTP proxies against WASI 0.2.12 and commands and
  HTTP services against 0.3.0, 0.3.1 and 0.3.2 on VM, Node.js and browsers.
  Close host-owned HTTP clients without closing injected transports.
- Check [pinned specification inputs and runtime profiles](https://github.com/medz/wasd/blob/main/doc/standards.md),
  public API signatures, Windows host behavior and a separate package consumer.

## 0.6.2

- Fix the Dart 3.14 analyzer crash caused by generic `TableKind` enum dot
  shorthands, including analysis of packages that depend on WASD.
- Bind native nullable `externref` and `funcref` globals, tables and exception
  payloads. Preserve shared storage, value/function identity, indirect-call
  signature checks and asynchronous targets across instances. Validate imports
  before committing table bindings; numeric host exceptions retain no stores.
- Preserve exported JavaScript globals and tables when re-importing them.
  Keep primitive externref conversion consistent, including `BigInt`, while
  retaining explicit object/function conversion limits.
- Continue Component callers after `task.return` when the callee suspends or
  exits. Retain callee state until completion, propagate late failures and WASI
  exit status, and run guest destructors during clean disposal. Add Preview3
  service `settle()` and `dispose()`; dispose completed Preview2 proxy runtimes.
- Preserve Component alias scopes, imported resource identities and destructor
  ownership. Support synchronous module/component forwarding, nested instance
  exports and ordered nested starts, with stronger signature, resource and
  Canonical ABI validation.
- Align the stable WASI 0.2.12 WIT contract with complete world dependencies,
  escaped identifiers and borrowed resource reexports. Keep historical callback
  compatibility and make informational HTTP responses an explicit opt-in.
- Extend the frozen Component execution gate to twelve complete files and
  `352/352` commands, including linking, borrowing and resource-handle checks.
- Remove `dart:mirrors` from native regression tests so they can run with AOT.

Typed, nonnullable and GC public reference boundaries and table64 remain
unsupported. Preview2/3 component execution remains scoped to Dart VM;
the selected suites do not establish full standards conformance.

## 0.6.1

- Keep canonical resource, stream/future, task, waitable-set and error-context
  handles local to each Component instance. Preserve resource type identity,
  own/borrow lifetimes and invocation-local thread context across supported
  aliases and asynchronous calls. Validate complete argument/result conversions
  before consuming owned handles, preserving earlier owners on failure.
- Transfer owned async values only for accepted prefixes; preserve pending
  cursors, cumulative progress and once-only cleanup on cancellation, failed
  stores or destructor traps. Reclaim temporary error-context references.
- Run concrete local resource destructors with their instantiated Core state,
  preserve destructor failures, and reject invalid destructor signatures.
- Support typed Future host callbacks on JavaScript engines with JSPI; preserve
  original host errors and stacks on VM, Node and browser paths. Reject erased
  Future results without replaying guest execution. Core start callbacks remain
  synchronous.
- Improve the Component specification runner's void assertions, anonymous
  definitions and phase-specific negative assertions. Keep unsupported commands
  and dependent actions that were not executed separate from runtime failures.
- Report blocking synchronous stream copies after `task.return` before
  retaining a pending buffer. Immediate copies remain executable; complete
  caller-continuation scheduling is still tracked in #156.
- Retain the frozen Core 261-file/65,336-command, Component 3-file/59-command,
  native Preview1 72-case and native Preview3 0.3.0 45-case gates.

Full standards acceptance and broader platform coverage remain tracked in
`doc/standards.md`.

## 0.6.0

Regular release, including all changes from `0.6.0-dev.1` through
`0.6.0-dev.3`.

- Include public Dart VM Core feature options, numeric host globals and
  tags/exceptions, floating-point/GC fixes, synchronous Component map adapters,
  named WIT bindings and WASI `0.3.1` contract/linking support alongside `0.3.0`.
- Extend actual WASD Component execution to the complete frozen realloc file:
  three value files and `59/59` commands. Check realloc alignment before bounds,
  including empty lists, and distinguish ABI faults from ordinary host errors.
- Retain the frozen Core `65,336`-command gate, 72-case native Preview1 gate
  and 45-case native Preview3 `0.3.0` gate. Shared canonical-memory regressions
  also run on Node and Chrome.

Selected-file and host gates retain the boundaries in `doc/standards.md`;
this release does not claim full Core, Component Model or WASI conformance.

## 0.6.0-dev.3

Preview.

- Add Component maps with synchronous Canonical ABI/WIT adapters. Ordered tuple
  pairs preserve duplicate keys; memory views refresh after realloc growth.
- Support modern Component name attributes and named WIT interfaces, preserving
  external-ID metadata, distinct callbacks and local resource identities.
- Execute complete frozen Component strings and numerics files through WASD:
  `43/43` commands, with 17 initializations, one definition registration,
  18 exact returns and seven invocation traps. Reuse the runtime for nested
  Core execution and lexical outer type scopes. Keep nested Component starts
  and concrete local resource aliases explicitly unsupported.
- Ignore undefined upper flags bits during flat Canonical ABI lifting, retaining
  declared labels and existing integer, host-label and enum-index checks.
- Add exact WASI `0.3.1` contracts and linking alongside `0.3.0`, covering six
  packages and eight worlds. Custom command/service guests exercise real host
  calls and resource cleanup; the official `45/45` native suite remains a
  separate `0.3.0` compatibility gate.
- Freeze and enforce the complete 72-case official Preview1 native inventory,
  verifying 137 fixture inputs and 15 runner source files. Reject missing,
  duplicate, skipped and unexecuted cases. Native CI reuses one compiled Dart
  runner across fixture processes; default JIT and Node/browser regressions
  remain separate profiles.
- Read actual Preview1 host process/thread CPU clocks on supported Linux/macOS
  and Node capabilities, preserving 64-bit nanosecond encoding. Missing APIs
  fail without modifying output. CPU timer subscriptions report `INVAL` events;
  guest-specific CPU accounting remains outside this slice.

These selected-file and host gates do not establish full Core, Component Model
or WASI conformance. The frozen targets and remaining acceptance work are in
`doc/standards.md`.

## 0.6.0-dev.2

Preview.

- Decode custom-section names as UTF-8, including non-ASCII names.
- Add public numeric `Tag` and `Exception` APIs with host/guest propagation,
  tag identity, cross-instance rethrows and preserved floating-point payloads.
  Native modules require `CoreFeature.exceptionHandling`; Dart2js on Node and
  Chrome uses the platform engine.
- Restore all `261` original frozen Core 3.0 source paths and reject multiple
  supertypes during validation. Record `65,336/65,336` commands with zero
  failures or skips; empty conversions and skipped commands fail the gate.
  Binary assertions use WASD's internal interpreter, while malformed text
  assertions use external parsers. Public API coverage remains separate.
- Close a Preview2 TCP socket after a terminal `finish-listen` failure;
  an unfinished operation still returns `would-block` and remains pending.
- Implement separate Preview3 TCP bind/listen on Linux and macOS using one
  native OS socket through bind, listen or connect. Preserve the explicit
  `not-supported` boundary for TCP bind on other platforms.
- Recheck Preview3 monotonic deadlines after host timer wakeups and round
  scheduled delays up to milliseconds, preserving zero waits and bounded
  chunks for long waits.
- Record `45/45` frozen official Preview3 fixtures with native AOT, zero
  failures, skips, expected failures or unexpected passes. Native CI compiles
  this repository's runner once for each Linux/macOS job and retains the
  30-second per-fixture timeout. The earlier `39/45` published baseline remains
  historical evidence below.
- Keep the historical Component Model gate separate: WASD strict decode
  `37/37`, `wasm-tools` `1.254.0` validation `31/31`, and Wasmtime
  `48.0.0 (e8ac8c27f)` reference execution `31/31`. Updating the Core converter
  to `wasm-tools` `1.262.0` does not replace that frozen draft validation.

## 0.6.0-dev.1

Preview release. The floating-point fixes previously prepared
for an unpublished `0.5.3` candidate are included in this batch; no separate
`0.5.3` release is planned.

- Use one unambiguous internal import-name encoding for functions, memories,
  tables, globals and tags, including metadata, spec registrations and Component
  Core connections. Accept legal colliding names through existing public imports;
  internal callers must use the key factory, with no legacy concatenation fallback.
- Add optional `Module(..., features: {CoreFeature.multiMemory})` and immutable
  `Module.supportedFeatures` for the Dart VM's pure Dart multi-memory engine.
  Preserve empty/default compilation behavior; reject explicit options on the
  JavaScript adapter. Other interpreter feature gates remain unchanged.
- Accept existing typed numeric host global wrappers on the Dart VM, preserving
  live host/Wasm aliases and numeric re-exports while checking type and mutability.
  Keep standalone value-box behavior until first binding; reject unsupported
  reference/vector host kinds explicitly.
- Execute a pinned 16-file, 396-command official memory subset through the
  public API, with public sync/async-host import/export and negative regressions.
  Include `data0`/`data1` through public immutable global imports and report
  unexpected link failures and dependent commands not run separately.

- Accept immutable `f32`/`f64` `global.get` seeds in supported GC array element
  expressions. Evaluate these expressions per instance after its globals are
  initialized, preserving raw float bits and nested aliases while rejecting
  mutable globals, incompatible seeds and incompatible element result types.
- Give each instance its own active/passive GC element array literals, including
  nested arrays, while preserving internal aliases and instance global identity.

- Accept `f64.const` in supported active/passive GC array element expressions
  using exact low/high bit decoding, with synchronous and forced async
  regressions for NaN payloads/signs and adjacent global/data/storage controls.
- Preserve raw `f32` constants during ordinary global and GC global/element
  initialization, including signaling NaN payloads and signs. Accept `f32.const`
  in supported active/passive GC array element expressions without converting
  through a Dart floating-point value.
- Preserve raw `f32` bits when GC arrays read data segments and store values in
  the synchronous and forced async pure Dart interpreters. Signaling NaNs no
  longer acquire a quiet bit during `array.new_data`, `array.init_data`,
  `array.copy` or `array.set` without floating-point arithmetic.
- Add exact-bit regressions for NaN payloads/signs, negative zero, subnormals,
  finite values, infinities and unaligned offsets, plus f64 and bounds controls.

## 0.5.2

- Initialize GC `v128` struct and array defaults with the interned all-zero
  vector in synchronous, forced async, global and element initialization paths.
- Cover default constructors, active/passive element segments, untouched array
  elements after writes and valid SIMD operands with twenty regressions.
- Run the new GC default regressions in both supported Dart SDK CI jobs.

## 0.5.1

- Initialize GC arrays with `v128` elements from data segments in both the
  synchronous and forced async Dart interpreters, including unaligned offsets.
- Make the native TCP listener resume regression deterministic across OS listen
  queues while retaining detection of a missing `resume()` transition.
- Preserve async tail-call exception semantics and document intentional direct
  Future returns; restore strict analyzer checks instead of ignoring warnings
  for the entire package.
- Add pinned Core conformance CI on Dart 3.11.0 and 3.13.4, native regression
  gates on Linux and macOS, and a fixed standards coverage/1.0 acceptance plan.
- Reject empty Core testsuite selections instead of reporting conformance success.
- Recheck native Preview1 clock subscriptions after early host wakeups; make
  HTTP timeout and UDP reservation regressions independent of setup timing and
  platform address reuse defaults.

## 0.5.0

- Execute stable WASI 0.3.0 `wasi:cli/command` and `wasi:http/service`
  components on the native Dart VM backend.
- Bind the frozen six-package, eight-world WASI 0.3.0 contract across `random`,
  `clocks`, `filesystem`, `sockets`, `cli`, and `http`; keep
  `wasi:clocks/timezone` explicitly outside the release contract.
- Complete the async Canonical ABI paths required by those worlds, including
  task/subtask scheduling, waitables, futures, streams, cancellation,
  backpressure, resource ownership, and scoped component types.
- Add native Preview3 filesystem, socket, outgoing HTTP, command, and HTTP
  service execution while keeping Node.js and browser runner support
  unclaimed.
- Keep explicit native TCP bind unsupported rather than exposing Dart's
  already-listening `ServerSocket.bind` as a false WASI bound state; unbound
  TCP listen and connect remain available.
- Reject static absolute-path, parent-traversal, and symlink escapes from
  native Preview3 preopens; document that path-based Dart filesystem APIs do
  not prevent races with an external actor replacing path nodes concurrently.
- Record the frozen Component Model async gates separately: WASD strict decode
  `37/37`, `wasm-tools` validation `31/31`, and Wasmtime reference execution
  `31/31`. The latter two are upstream validation/reference evidence, not WASD
  WAST execution.
- Pass `39/45` frozen official `wasm32-wasip3` wasi-testsuite fixtures. The six
  native TCP bind-dependent fixtures (`sockets-tcp-bind`,
  `sockets-tcp-listen`, `sockets-echo`, `sockets-tcp-connect`,
  `sockets-tcp-receive`, and `sockets-tcp-send`) fail with the documented
  `not-supported` capability boundary; there are no skips, expected failures,
  or unexpected passes.
- Pin the official WASI, Component Model, wasi-testsuite source, and precompiled
  fixture revisions used by the Preview3 release gate.

## 0.4.0

- Execute stable WASI 0.2.12 `wasi:cli/command` and `wasi:http/proxy`
  components on the native Dart VM backend.
- Implement the synchronous Canonical ABI paths required by those verified
  WASI 0.2.12 worlds and fixtures, including lowering/lifting, indirect values,
  post-return, nested component index spaces, and nominal resource ownership.
- Add scoped resource cleanup and ownership enforcement across Preview2 CLI,
  filesystem, I/O, sockets, and HTTP hosts.
- Align stable host semantics for stream permits and terminal errors,
  symlink-safe filesystem paths and byte-accurate metadata, socket and DNS
  lifecycles, dependency-free IDNA ToASCII names, and wire-faithful HTTP
  redirects, content coding, body, and trailer completion.
- Verify command execution against a Wasmtime Preview2 fixture and proxy
  execution against components generated from the official WASI 0.2.12 WIT.
- Keep Dart `HttpClient` trailer limitations explicit: outgoing-handler
  requests and incoming responses that declare trailers report
  `HTTP-protocol-error`, while proxy response trailers remain available.

## 0.3.0

- Stabilize Preview1 command-module support with real host filesystem preopens
  across Dart VM and Node.js, including host-backed file, directory, symlink,
  and timestamp behavior.
- Record the current WebAssembly core and WASI Preview1 conformance gates in an
  executable TODO under `doc/`.
- Add Preview2 component host/import coverage for standard `wasi:io`,
  `wasi:cli`, `wasi:filesystem`, and `wasi:sockets` packages.
- Add Preview3 component host/filesystem/async-profile scaffolding without
  claiming full Preview3 runtime coverage.
- Keep unsupported Preview2 and Preview3 operations explicit through WASI error
  results instead of reporting fake success.

## 0.2.0

- Restructure the package around explicit `package:wasd/wasm.dart` and `package:wasd/wasi.dart` entrypoints, with `package:wasd/wasd.dart` re-exporting both surfaces.
- Ship the pure Dart WebAssembly runtime split into JS and native backends with regression-tested `compile`, `instantiate`, `validate`, typed exports, memory/table/global/tag wrappers, and host import support.
- Replace the old WASI API with a single `WASI` Preview1 surface aligned with the current 0.2 package design, covering command-style execution plus virtual filesystem basics on native and browser runtimes.
- Refresh examples and docs around the new 0.2 API, including the Flutter DOOM demo under `example/doom`.

## 0.1.0

- Promote the package to the first minor release with a stable public entrypoint at `package:wasd/wasd.dart`.
- Expand runtime coverage with regression-tested module execution, host imports, and validator behavior.
- Ship WASI Preview1 support with `WasiPreview1` and `WasiRunner` execution paths.
- Add component-model decoding/instantiation and canonical ABI invocation helpers.
- Improve tooling and examples, including conformance runners and the Flutter `example/doom` demo.

## 0.0.1

- Rename project to WASD (Wasm And Dart System / WebAssembly System for Dart).
- Publish initial open-source package structure on pub.dev.
- Add `lib/wasd.dart` as the primary package entrypoint.
- Update examples, tests, and demo app imports to `package:wasd/wasd.dart`.
- Keep `lib/pure_wasm_runtime.dart` as a compatibility alias.
