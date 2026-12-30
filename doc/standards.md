# Standards and compatibility

This page describes `main`. Use the [changelog](../CHANGELOG.md) and the
README at the corresponding tag for a published version. The
[CI workflow](../.github/workflows/core.yml) records machine-readable results
per commit. Each result below applies to its named inputs and runtime.

## Execution matrix

| Check | Input | What passes |
| --- | --- | --- |
| Core 3.0 | [WebAssembly/spec at `957c932`](https://github.com/WebAssembly/spec/tree/957c932e7158c5a6891be68ca424aaa0aa505f97) | 261 files, 64,088 WASD commands and 1,248 external text assertions |
| Public multi-memory | [16 selected official scripts](core_features.md#executable-acceptance-matrix) | 396 commands through `Module` and `Instance` |
| Threads proposal | [Four pinned scripts](core_features.md#shared-memory-and-waiting) | 597 WASD commands and 22 external text assertions, plus separate cooperative wait/notify tests |
| Custom descriptors proposal | [14 pinned scripts](https://github.com/WebAssembly/testsuite/tree/193e551ff22663995b1ac95dc62344133669e14b/proposals/custom-descriptors) | 860 WASD commands and 16 external text assertions with the proposal enabled |
| Custom page sizes proposal | [5 pinned scripts](https://github.com/WebAssembly/testsuite/tree/193e551ff22663995b1ac95dc62344133669e14b/proposals/custom-page-sizes) | 203 WASD commands and 4 external text assertions |
| Wide arithmetic proposal | [1 pinned script](https://github.com/WebAssembly/testsuite/tree/193e551ff22663995b1ac95dc62344133669e14b/proposals/wide-arithmetic) | 109 WASD commands |
| Component Model | [WebAssembly/component-model at `0220da8`](https://github.com/WebAssembly/component-model/tree/0220da84209397d9067c19cac83dae969aa85a7b/test) | 74 files, 1,742 WASD commands and five external text assertions |
| Preview1 | [Frozen WITX](https://github.com/WebAssembly/WASI/tree/fae981bae14809d91f9bc2d63852d461f331d161/preview1/witx) | 72 upstream guests on native AOT and nine portable execution profiles |
| WASI 0.2.12 | [Stable WIT](https://github.com/WebAssembly/WASI/tree/281ba75fafcd50961ef55f9e52747afcc9b71ede) | CLI command and HTTP proxy components on VM, Node and Chrome |
| WASI 0.3.0, 0.3.1, 0.3.2 | [Versioned contracts](../tool/wasi_preview3_contract.lock.json) | CLI command and HTTP service per version on VM, Node and Chrome. The upstream native AOT suite runs 0.3.0 only |

The Core snapshot is the [October 2026 Candidate Recommendation Draft](https://www.w3.org/TR/2026/CRD-wasm-core-2-20261001/).
The Component Model and proposal suites are versioned separately. Binary format
version 1 does not select a specification revision or enable optional features.

## Core runtime

A compiled module owns its source bytes and validated code. It can be
instantiated repeatedly. Guest functions, references, storage and exceptions
keep their dependencies alive while reachable. Releasing the last instance
and its exports lets Dart collect them. Keep an exported function only as long
as its instance is needed.

The interpreter uses the same instruction dispatch for synchronous calls and
resumption after a host future. An explicit stack tracks non-tail calls.
Local declarations remain grouped. Each distinct local referenced by
`local.get`, `local.set` or `local.tee` gets one slot after the parameters. A
`WasmStore` bounds instruction fuel, nesting, linear memory and table slots
across instances. Budgets exclude Dart heap, host I/O and time spent inside
callbacks. See [feature selection and limits](core_features.md), [global and
table values](host_globals.md), [exception payloads](host_tags.md) and
[import identity](import_identity.md).

The [inventory](../tool/core_spec_inventory.json) records paths and blob
identities for 258 Core and three custom-section scripts. The runner combines
252 unchanged mirror files with nine source files preserved at their original
paths in [the fixture directory](../test/fixtures/core_spec). It checks the
entire inventory, rejects empty conversions and fails on any skipped command.
The matrix converts each source once. It compares per-file results from
the Dart VM and from Dart compiled to JavaScript and Wasm under Node.
The JavaScript run disables the native WebAssembly API. Reports separate
skipped commands, commands left after a failure and external text assertions.
The latter use `wasm-tools parse` for Core and WABT `wat2wasm --no-check` for
the threads grammar, which requires 32-bit memory limits. The macOS WABT
binaries require OpenSSL 3. Use `tool/ensure_toolchains.sh --check` to
verify that all five installed tools can start. A parser crash
fails the run. WASD decodes, validates, links and executes the binary modules.
Setup, rejection and trap assertions count as commands.

[Custom sections](https://github.com/WebAssembly/spec/blob/957c932e7158c5a6891be68ca424aaa0aa505f97/document/core/binary/modules.rst#L103-L111)
retain their raw payloads for `Module.customSections`. A malformed section
header or name fails decoding. Invalid branch hints inside the payload have
no effect on module validity. The conformance runner separately checks
[branch hint targets](https://github.com/WebAssembly/branch-hinting/blob/main/proposals/branch-hinting/Overview.md#design)
against `if` and `br_if` instruction boundaries after Core validation.

```sh
dart pub get
tool/ensure_toolchains.sh
dart run tool/spec_runner.dart --target=all --suite=all --output-dir=build/conformance
dart run tool/core_spec_runner.dart --file=test/core/global.wast
dart run tool/core_multi_memory_public_runner.dart --output=build/core-multi-memory-public.json
dart compile exe tool/core_runtime_benchmark.dart -o build/core-benchmark
build/core-benchmark
```

The benchmark uses fixed counts for instantiation, direct calls, loops and
asynchronous imports. Compare native executables built with the same SDK
and run the same number of rounds. Performance varies with CPU and workload.

## Component Model

`ComponentRuntime` links components independently of WASI. Its host
imports can return Dart futures. Await `settle()` after consuming guest
streams to observe work after `task.return`. Call `dispose()` to release the
instance. A trapped instance cannot accept another call. Multiple live
instances may share host resources while keeping canonical handles local.

The [complete suite](../tool/component_spec.lock.json) pins each source,
its digest and command counts. With `wasm-tools` 1.262.0 the VM runner
passes 1,747 of 1,747 commands without skips. It exercises validation,
composition, canonical memory, [maps](component_maps.md), resource
ownership, stream and future transfer, callback and stackful tasks, workers,
cancellation and deadlock assertions. The five malformed-text cases are
checked by the text converter. The runner, public decoder and linker use the
same binary grammar. Async resource destructors and nonzero reserved bytes
on thread and waitable-set instructions are rejected during decoding.
Task cancellation reaches a guest at callback delivery. Ordinary waits,
polls and yields do not consume it.

Validation follows aliases in the scope that defines each type. Function
results and exported component values cannot contain borrowed handles.
Value bounds can name an earlier value or specify its type. Encode indexed
bounds with the explicit `0x01` tag since `0x00` introduces an equality bound.
The decoder also accepts the direct primitive types emitted by the pinned
text converter.

The runtime does not bind value imports or run component starts with
arguments or results. The validator rejects nested streams and futures
in asynchronous payloads. These restrictions limit the supported profile.

The base naming grammar permits one namespace and one projection. Enable
[nested namespaces and packages](https://github.com/WebAssembly/component-model/blob/0220da84209397d9067c19cac83dae969aa85a7b/design/mvp/Explainer.md)
with `Component.decode(bytes, allowNestedNames: true)`. Validation and
linking retain this choice for the entire component tree.

```sh
dart run tool/component_spec_runner.dart --output-json=build/component-values.json
git clone --filter=blob:none --no-checkout https://github.com/WebAssembly/component-model.git build/component-model
git -C build/component-model checkout 0220da84209397d9067c19cac83dae969aa85a7b -- test
dart run tool/component_spec_runner.dart --source-root=build/component-model --output-json=build/component-complete.json
```

Without `--source-root` the offline regression set runs 12 files and 352
commands. The full inventory covers the same inputs and additional scripts.

## WASI Preview1

The [contract lock](../tool/wasi_preview1_contract.lock.json) pins the
[upstream runner](../tool/wasi_testsuite_runner.lock.json) at
`6600796756adce3632409d7e207a9834c9d99ff8` and fixtures
`c63d52e69316d1aa2c9e7db6251892775204e7e0`. The native gate checks 137
fixture inputs and 15 runner files, then requires exactly 72 unique results
from 12 AssemblyScript, 14 C and 46 Rust cases. Missing, duplicate, skipped,
expected-failure or unexpected-pass results fail the gate. CI compiles one
AOT runner per native job and records its identity in the report. The
workflow includes the Python environment and fixture checkout commands.

The selected guests omit `fd_datasync`, `fd_sync`, `proc_raise`,
`sock_accept`, `sock_recv` and `sock_send`. They exercise `sock_shutdown`
only on error paths. [Host tests](../test/wasi_test.dart) separately cover
all seven, including synchronization callbacks, inherited sockets, rights and
explicit signal delivery. Host CPU clocks report process or thread time.
Per-guest CPU accounting and CPU timers are unavailable.

The portable Preview1 gate uses an in-repo Dart harness and the same 72
upstream guests. It checks the locked SHA-256 for each input, passes the
configured arguments and environment, mounts a fresh virtual filesystem per
case and checks exit status and specified byte outputs. Each guest runs on
the VM interpreter and on both the interpreter and the host WebAssembly
engine in Node and Chrome. Each web target runs under both `dart2js` and
`dart2wasm`, for 72 × (1 + 2 × 2 × 2) = 648 cases.

Host filesystem and socket behavior have separate regressions in
`test/wasi_test.dart`. The portable runs do not exercise the upstream
Python runner or OS durability guarantees.

```sh
git clone --filter=blob:none --no-checkout https://github.com/WebAssembly/wasi-testsuite.git build/wasi-preview1
git -C build/wasi-preview1 checkout c63d52e69316d1aa2c9e7db6251892775204e7e0 -- tests/assemblyscript/testsuite/wasm32-wasip1 tests/c/testsuite/wasm32-wasip1 tests/rust/testsuite/wasm32-wasip1
dart test -p vm -p node -p chrome test/wasi_preview1_official.dart --file-reporter=json:build/preview1-portable.json
dart test -p node -p chrome -c dart2wasm test/wasi_preview1_official.dart --reporter=expanded
```

## WASI component worlds

The [0.2.12 contract](../tool/wasi_preview2_contract.lock.json) covers the
stable CLI and HTTP worlds and their dependencies. The [command](../test/wasi_preview2_conformance_test.dart)
and [proxy](../test/wasi_preview2_http_proxy_conformance_test.dart) tests
run complete components using the portable host. The native profile adds
OS files, sockets and outgoing HTTP when granted by the embedder.
The pinned upstream fixture revision contains no `wasm32-wasip2` guests.
The WASI 0.2.12 results come from these WASD-authored components.

The stable Preview3 WIT covers 6 packages, 8 worlds, 25 interfaces and 127
functions at each of `0.3.0`, `0.3.1` and `0.3.2`. The `0.3.2` sources change
only package versions in 18 of 24 WIT files relative to `0.3.1`. The host
preserves the original `@since` annotations and resource identities. Command
and HTTP service runners try exact versions newest first. Unknown patch,
prerelease and build suffixes do not match.

Run `python3 -B tool/wasi_preview3_contract.py --sources /path/to/WASI`
against any of the three pinned checkouts. The audit checks the complete
source set, renders both upstream and embedded packages with the pinned
`wasm-tools`, compares declarations and expands all worlds. It ignores
top-level declaration order while preserving member order, annotations,
parameter names, handles and world boundaries. Check `0.2.12` separately
with `python3 -B tool/wasi_preview2_contract.py --sources /path/to/WASI`.

The contract audit rebuilds each [command and service guest](../test/fixtures/wasi_preview3)
from that version's full world using the pinned encoder and checks the exact
binary. WASD runs them separately on the VM, Node and Chrome in
[world tests](../test/wasi_preview3_worlds_test.dart). The command checks
arguments, clock resolution, preopens, a TCP socket handle and random data.
The service creates a response, returns headers, completes a trailers future
and releases each request. Tests overlap requests on one instance, cancel a
response, then verify the remaining headers and resource count. These
WASD-authored guests check world imports and selected operations.

The [official native results](../tool/wasi_preview3_contract.lock.json)
cover 45/45 `wasm32-wasip3` fixtures for WASI 0.3.0. The
[shared gate](../tool/wasi_testsuite_gate.dart) checks all 85 guest, configuration
and filesystem inputs, plus the same 15 runner files used by Preview1. It
requires exactly one executed, passing result for each case name under the
WASD runtime. An incomplete checkout, duplicate result or altered input
fails the run. The official suite supplies no separate 0.3.1 or 0.3.2 results.

Follow the `native` job in the workflow to check out the two pinned revisions,
install the Python dependencies and build each AOT executable. Run
`dart run tool/wasi_testsuite_gate.dart preview3` or replace `preview3` with
`preview1`. Set `WASD_PREVIEW3_RUNNER` or `WASD_PREVIEW1_RUNNER` to the
corresponding executable for AOT. Unset it for JIT. The JSON report records
the profile, input counts and executable digest for AOT. The raw upstream
report contains per-case results.

## WASI host operations

Each Linux and macOS job runs the [named behavior tests](../tool/wasi_host_checks.json)
in isolation. Each run selects one exact test name and file. Its VM coverage
must reach the first executable statement or expression of every callback
assigned to that test. An unrelated test cannot supply the missing hits.
A version alias may reuse a check only when both imports refer to the same
callback object.

| Contract | Host operations | Scope |
| --- | ---: | --- |
| Preview1 | 46 | Complete `wasi_snapshot_preview1` import map |
| 0.2.12 | 176 | 175 stable imports and optional `send-informational`. `run` and `incoming-handler.handle` are guest exports |
| 0.3.0, 0.3.1 and 0.3.2 | 126 each | Six packages including HTTP handler and client imports. `run` is a guest export |

The 600 versioned entries share 311 callback bodies. The report records
the test file, line, name, expected outcome and callback hits for each
operation. Compare `tested_import` with the operation key to identify shared
checks. The command fails on a missing, ambiguous, skipped or failed test,
an unused mapping, an unbound import or a callback the named test never
invoked.

Coverage identifies the code reached by a test. Review the assertions for
the outcome, including error cases and injected adapters. Guest execution
and native transports have separate checks. See [host permissions](../README.md#component-host-permissions)
for the default grants.

```sh
dart run tool/wasi_host_coverage.dart build/wasi-operations.json
```

The `windows-host` job runs the Windows filesystem, HTTP and socket adapters,
including file handle lifetime, host preopens, request timeouts, command/proxy
and service execution. Its JSON test report records platform-specific skips.
Linux and macOS additionally run the pinned AOT guests. Windows does not use
the POSIX TCP bind/listen backend.

## Host capabilities

- Preview1 uses preopens and descriptor rights. Process signals require a host
  handler or an explicit grant. The component hosts require explicit socket
  and outgoing HTTP grants. See [permissions](../README.md#component-host-permissions).
- Native file operations retain open objects where supported. Preview2 file
  input streams pull at most 64 KiB per read and share the open file until
  the final owner drops it. Directory lookup checks identity between calls.
  Use trusted preopens. Concurrent changes within a path operation can still
  race the host's checks. Windows has different live-file deletion rules.
- On Linux and macOS both component profiles use a single native socket for
  explicit TCP bind followed by listen or connect. Other platforms report
  `not-supported` for explicit bind. Preview2 requires a bind before listen.
  [Preview2](../test/wasi_preview2_native_sockets_test.dart) checks readiness,
  option inheritance and accepted stream ownership.
  [Preview3](../test/wasi_preview3_sockets_test.dart) also checks reservation
  conflicts and bounded queues. Native adapters reject
  nonzero IPv6 scope and flow metadata they cannot preserve.
- The built-in HTTP clients reject outgoing trailers and declared incoming
  trailers with `HTTP-protocol-error`. Component proxy and service responses
  expose trailers to Dart. The [HTTP tests](../test/wasi_component_native_http_test.dart)
  and [service lifecycle tests](../test/wasi_preview3_service_runner_test.dart)
  cover these separate paths. Portable hosts can supply custom transports.

## Public API and package verification

`lib/wasm.dart`, `lib/component.dart`, `lib/wasi.dart` and `lib/wasd.dart` define the supported
portable entrypoints. Native HTTP client injection uses `lib/wasi_io.dart`.
[The API snapshot](../tool/public_api.lock) covers every exported declaration
and records which entrypoints provide it. The checker rejects internal
types in public fields, arguments, results and supertypes, including during
snapshot updates.
For an intentional API change, run `dart run tool/public_api.dart --update`,
review the snapshot diff, and document migration steps in the changelog.

```sh
dart analyze
dart run tool/public_api.dart
tool/test_package_consumer.sh
dart pub publish --dry-run
```

[The consumer check](../tool/test_package_consumer.sh) stages the library and
a separate Dart package, rejects imports from `package:wasd/src/`, checks the
CLI as a native executable and as JavaScript, then runs public tests under
native AOT, the VM, Node and Chrome.

The JS job runs Core, Component Model and WASI tests on Node and Chrome with
both `dart2js` and `dart2wasm`. Use the standard text reporter for Node with
`dart2wasm`. Adding a JSON file reporter can fail during test discovery
when the runtime has no `Uri.base`.

Before tagging a release, verify the API snapshot, package consumption and
specification suites on the exact commit and review platform-specific skips
in the [workflow reports](https://github.com/medz/wasd/actions/workflows/core.yml).
