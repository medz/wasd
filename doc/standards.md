# Standards coverage and the road to 1.0

This implementation and acceptance plan retains the historical `0.5.0`
(`528b2b828f979d08ba1798f7e8e955e892ab052d`) baseline checked on 2026-10-01.
Version `0.6.2` retains the `0.6.1` changes and adds Component
caller-continuation scheduling and nullable VM reference globals, tables and
exception tag payloads. Its Component execution gate covers twelve complete
files and 352 commands; `0.6.1` retains its three-file gate.
Historical results keep their original versions and scope.
A target in this document is not a support claim. Release support must be backed
by WASD execution, validation, and host tests at the exact release commit.

## Fixed specification targets

| Area | Target for 1.0 | Maturity and source |
| --- | --- | --- |
| Core WebAssembly | Release 3.0, W3C snapshot dated 2026-10-01; spec source `957c932e7158c5a6891be68ca424aaa0aa505f97` | [W3C Candidate Recommendation Draft](https://www.w3.org/TR/2026/CRD-wasm-core-2-20261001/), distinct from the [2019 Recommendation](https://www.w3.org/TR/2019/REC-wasm-core-1-20191205/) |
| WASI Preview1 | Legacy `wasi_snapshot_preview1`; `wasi-0.1` branch snapshot `fae981bae14809d91f9bc2d63852d461f331d161` | [Frozen WITX](https://github.com/WebAssembly/WASI/tree/fae981bae14809d91f9bc2d63852d461f331d161/preview1/witx); not the Component Model ABI |
| WASI Preview2 | WASI `0.2.12` | [Tagged WIT contract](https://github.com/WebAssembly/WASI/tree/v0.2.12); stable release interfaces, not all experimental WASI proposals |
| WASI Preview3 | WASI `0.3.2`, source `bdadbbb8cadd287cc5014c4b5a0bf76efc60291c`, with `0.3.1` and `0.3.0` compatibility | [Release](https://github.com/WebAssembly/WASI/releases/tag/v0.3.2) and [versioned WIT](https://github.com/WebAssembly/WASI/tree/bdadbbb8cadd287cc5014c4b5a0bf76efc60291c/proposals) |
| Component Model | General validation, linking, instantiation, and execution of the features required by the frozen WASI releases; freeze an updated source revision before its acceptance gate | [Specification and tests](https://github.com/WebAssembly/component-model); an evolving proposal, not a W3C Recommendation. Existing async gate is pinned to `73b7ad51d3b5d6f1ef53c923d8c585e28b242bcc` |
| Additional proposals | Track individually by named proposal, source revision, feature gate, and test results | [Core proposals](https://github.com/WebAssembly/proposals), [WASI phase process](https://github.com/WebAssembly/WASI/blob/main/docs/phase-process.md). No implicit promise to implement future revisions |

Core module binary version `1` does not mean Core specification release `1.0`.
Likewise, internal `core`, `stable`, and `full` feature profile names do not
describe the current standardization status of GC, SIMD, or exceptions.
Features incorporated into the frozen Core 3.0 target belong in its acceptance
gate even if the code still calls them proposals.

The June 2026 Core testsuite in the historical `0.5.0` matrix below predates the
October specification snapshot. That baseline is retained separately from the
current frozen Core gate.

`tool/core_spec_inventory.json` records all `261` official WAST source paths
and Git blob hashes at spec revision
`957c932e7158c5a6891be68ca424aaa0aa505f97`: `258` under `test/core/` and `3`
under `test/custom/`. The older flattened testsuite mirror at
`193e551ff22663995b1ac95dc62344133669e14b` omitted
`test/core/memory_grow.wast` through a basename collision with
`test/core/multi-memory/memory_grow.wast` and predates updates to eight other
inputs. The inventory reuses the `252` unchanged mirror files and restores the
nine remaining official files under `test/fixtures/core_spec/`, preserving the
original paths and bytes.

Run the frozen gate with the pinned precompiled toolchain:

```sh
dart run tool/core_spec_runner.dart --output-json=build/core.json --output-md=build/core.md
```

The current Dart VM result with `wasm-tools` `1.262.0` is `261/261` files and
`65,336/65,336` commands passed, zero failures and zero skips. The runner checks
the complete inventory before execution and rejects empty conversions or any
skipped command. Core CI runs this gate for each Dart SDK in its matrix.

The command count includes module setup and validation assertions.
`assert_malformed` assertions containing text modules are judged by external
text parsers; binary decoding, validation and execution use WASD's internal
interpreter. This gate does not establish equivalent coverage through the
public API, its feature selection, or other runtimes. The historical Component
Model async gate retains its recorded `wasm-tools` `1.254.0` validator; the
newer Core converter rejects the frozen draft's removed `cancellable` option.

The interpreter shares live globals, tables, memories and tags across imports
and exports. Scalar and `v128` globals and exception payloads use value
semantics. Typed and abstract references preserve object identity and
guest target signatures, including asynchronous callbacks. Tables retain
these references only while their slots are reachable. Failed links leave
unbound tables untouched. See [host globals](host_globals.md) and
[host tags](host_tags.md) for the conversion and reference limits.

`MemoryDescriptor.i64` and `TableDescriptor.i64` select i64 indices for host
definitions. Both the interpreter and JS host support reimporting wide exports
on engines implementing memory64. Both keep index width and maximum distinct
from store budgets. The interpreter caps actual linear storage at 4 GiB per
memory. JS tables support primitive externrefs and reject unsupported values
at conversion time. The JS adapter does not transfer `v128` payloads.

The `0.6.0` Component `map` type and synchronous Canonical ABI adapter slice
uses source `0220da84209397d9067c19cac83dae969aa85a7b`. Its binary validation,
memory conversion, bound callbacks and WIT binding regressions are described in
[Component map adapters](component_maps.md). This bounded gate is separate from
general Component assertion execution and the historical async gate above.

The same frozen Component source also supplies `implements`, version suffix
and `external-id` name attributes. Imports, exports, type exports and inline
exports preserve this metadata while linking and uniqueness use the external
name. Modern binary name tags `0x00` and `0x01` both carry a plain name;
`0x02` carries a name and attribute vector. The earlier suffix-first heuristic
has been replaced by these frozen rules. The validator checks kebab case,
case-insensitive labels and conflicts after removing hyphens and method
annotations. Constructors retain their own namespace. Nested namespaces and
projections are accepted by default for compatibility. The current upstream
runner uses `WasmComponent.decode(bytes, allowLegacyAsync: false)` and
`component.validate(allowNestedNames: false)`. This rejects the previous
draft's asynchronous resource tag and nonzero cancellation flags, including
inside nested components. The historical manifest still decodes the earlier
draft. Both paths distinguish malformed encodings from invalid definitions.

WIT parsing retains applicable `externalId` metadata and separates named
interface labels from their targets. Two imports of the same interface bind
through separate labels and callbacks; `include ... with` preserves renamed
labels and resource identities. These checks do not establish general
Component composition, executable direct world functions or complete WASI
`0.3.1` adoption.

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
and releases each request. These are WASD-authored guests. Linking all
interfaces does not exercise every operation. The official `45/45`
native Linux/macOS gate uses `0.3.0` guests. Its result applies to that
version only. Contract checks alone do not demonstrate execution coverage.

The `0.6.2` WASD Component execution gate covers twelve complete official
files at source `0220da84209397d9067c19cac83dae969aa85a7b`:

| File | Frozen Git blob | Commands |
| --- | --- | ---: |
| `test/values/strings.wast` | `e96f54e97689a32ba70b05e12226e01b8dea024b` | 17 |
| `test/values/numerics.wast` | `99fcbc03b0b352b29db247c90085ad0febbd3fe5` | 26 |
| `test/values/realloc.wast` | `7706e03b2a1e941d2785f580f399cd2b65b08beb` | 16 |
| `test/async/sync-streams.wast` | `5eb1b7a02aaa0b8a94436c4fbc4573ae31530d7b` | 2 |
| `test/async/cancel-and-exclusive-lock.wast` | `25063f11b8d4c47cc1cc61485bf9d82e57ef1312` | 2 |
| `test/async/closed-stream.wast` | `071a05b96613c23d161a2be6804c9792cdf1cbd7` | 3 |
| `test/async/cross-task-future.wast` | `97849635de950d11443d1034a29b8983e2dd2bc5` | 2 |
| `test/resources/multiple-resources.wast` | `4a7bff17114135adbceca7104fb25c3bd6378a91` | 2 |
| `test/values/transcode.wast` | `0ec72e09f7805a81dbc977d079ae8185f30251de` | 10 |
| `test/linking/unit.wast` | `1913748ec2b6bf5c38fc0cd4d54fae30f7c9faa4` | 238 |
| `test/resources/borrows.wast` | `b68e6369f7bc3ae309b3de80be37cb9c95864e5d` | 5 |
| `test/resources/handle-table.wast` | `ddfb6af5cd9895fe6d78d1fc3a033a7dd1292822` | 29 |

The combined gate executes `352/352` commands: 106 actual component
initializations, nine definition registrations, 212 exact return assertions,
24 invocation trap assertions and one action. `test/async/sync-streams.wast`
returns `u32 42` after its unchanged read/write rendezvous and subtask
assertions. Released `0.6.1`
retains the first three files / `59/59` commands. The earlier
`0.6.0-dev.3` two-file gate remains
`43/43` historical evidence: 17 initializations, one definition, 18 returns and
seven traps.

The numeric file exercises integer narrowing, bool normalization, Unicode
scalar validation, flags masking and nested calls with lexical outer type
aliases. Every module instance starts fresh. Realloc return pointers are
checked for alignment before bounds, including empty lists; typed ABI faults
keep ordinary host errors from satisfying memory traps. Decode, link, lookup
and ordinary host errors cannot satisfy invalid-char traps.
The runner verifies independently pinned source hashes, freshly converts inputs
with pinned `wasm-tools` `1.262.0`, and executes them through WASD's existing
Dart interpreter and Canonical ABI adapters. The converter supplies inputs;
it is not the execution engine.

```sh
dart run tool/component_spec_runner.dart --output-json=build/component-values.json
```

Core CI runs both the original offline fixtures and all 74 complete upstream
files on both Dart SDKs. `tool/component_spec.lock.json` pins 1,747 commands
at the same revision, including the four files listed in upstream `test/nyi.txt`.
Each file has a Git blob ID, a SHA-256 and per-command counts. Both runs use
fresh conversion and require every selected file to pass.
Inspect `files[].commands` for the line, phase, status and diagnostic.
A failed prerequisite blocks dependent commands and never counts as a pass.
The five quoted-text assertions in the inventory test WAT syntax through the
pinned converter. Their records report `engine: wasm-tools` and `phase: parse_text`.
The `text_assertions_passed` subtotal identifies them within `commands_passed`.
Binary decoding, validation, linking and execution run in WASD.

```sh
git init build/component-model
git -C build/component-model fetch --depth=1 https://github.com/WebAssembly/component-model.git 0220da84209397d9067c19cac83dae969aa85a7b
git -C build/component-model checkout FETCH_HEAD -- test
dart run tool/component_spec_runner.dart --source-root=build/component-model --output-json=build/component-complete.json
```

The reports describe WASD execution on the Dart VM. They are independent of
external validation and reference-runtime results. `WasmComponentRuntime`
provides a standalone interpreter for custom components.
Synchronous composition supports module/component imports and forwarding,
nested instance exports and lexical outer aliases. Nested Component starts run
once in definition order, await host callbacks and stop on failure. Focused
validation rejects mismatched equality-bound types, function signatures and
nested instance exports before initialization. Resource imports are substituted
while each concrete instantiation receives fresh nominal resource types.
Resources reexported through nested instances retain their original identity
and destructor. Resource aliases crossing a real Component boundary are
invalid, including abstract imported resources; `alias outer 0` and supported
interface type scopes retain their identity. Constructors and methods resolve
resources in their own import or export namespace. A type export introduces a
new externally visible index. An ascribed instance exposes only its declared
members to callers and subsequent instantiations. General async execution
still needs complete acceptance.
The resource gates verify borrow lifetimes, reserved/invalid/dropped handles,
per-instance handle isolation and wrong resource types. Only typed canonical
faults with matching categories and guest indexes satisfy resource trap
assertions; ordinary host errors do not.

The `0.6.1` handle slice keeps canonical indexes local to each instance while
sharing host backing. Typed own/borrow conversion, async accepted-prefix
ownership and local resource destructors have focused regressions. Async
borrowed-resource, error-context and nested stream/future payload codecs remain
unsupported. Exported stream/future aliases retain their original type scopes and nominal
resource identities across child instances. Foreign endpoint arguments are
rejected before guest entry, preserving matching-instance calls and cleanup;
see [#162](https://github.com/medz/wasd/issues/162). Version `0.6.2` permits
a synchronous stream copy after `task.return` to suspend while the caller
continues. Typed results are captured at return; callee thread state and
scopes survive until body exit. Real guest blocking, yield and exit control
handoff; ordinary implementation awaits do not. Clean allocation-scope
cleanup runs guest destructors; aborted or trapped stores skip them.
Session settlement preserves late WASI exit status and attributes
delayed specification failures to the command that started the work. See
[#156](https://github.com/medz/wasd/issues/156). Released `0.6.1` retains
the blocking-copy guard. Equality-bound value/resource type imports forward
existing source contexts, nominal tokens and destructor provenance; new abstract
host resources still require explicit source registration. Canonical memory and
realloc checks use the referenced type's scope rather than an outer numeric index;
see [#163](https://github.com/medz/wasd/issues/163).
The canonical-memory regressions on VM, Node and Chrome check signed and
unsigned 64-bit fields byte for byte, including nested maps and variants.
Exact values beyond the portable integer range use `BigInt`. The Component
scripts exercise flat and indirect arguments, stackful and callback-based
async lifts, and cross-ABI calls. Both lifts accept up to 16 flat parameters.
Only async lowers use the four-parameter limit. `task.return` can omit a memory
when the result needs none, including when the lift used it for parameters.
An explicit memory must match the lifted memory instance.

For the current file and command counts use the `component-complete.json`
report. The full inventory also records failures, unsupported commands and
dependencies blocked by earlier failures. These counts describe the pinned
files only.

## WASI host operations

Each native CI job matches the VM's line coverage to the first executable
statement or expression in each import callback. The report records the source
location, hit count and implementation key. A missing binding, an unrecognized
implementation or an unexecuted callback fails the check. Reuse of an older
version's coverage requires the two imports to point to the identical callback.

| Contract | Host operations | Scope |
| --- | ---: | --- |
| Preview1 | 46 | Complete `wasi_snapshot_preview1` import map |
| 0.2.12 | 176 | 175 stable imports and optional `send-informational`. `run` and `incoming-handler.handle` are guest exports |
| 0.3.0, 0.3.1 and 0.3.2 | 126 each | Six packages including HTTP handler and client imports. `run` is a guest export |

The 600 versioned entries currently share 348 distinct callback bodies.
This measures entry into host code. It includes error results, portable
backends and injected adapters. It does not establish successful system calls,
every branch, or 600 independent guest executions. Guest execution and
native transport gates have their own results. See the [capability
table](../README.md#component-host-permissions) for the default grants.

```sh
dart test --exclude-tags=doom --coverage-path=build/host.lcov
dart run tool/wasi_host_coverage.dart build/host.lcov build/wasi-operations.json
```

The `windows-host` job runs the Windows filesystem, HTTP and socket adapters,
including file handle lifetime, host preopens, request timeouts, command/proxy
and service execution. Its JSON test report records platform-specific skips.
Linux and macOS additionally run the pinned AOT guests. Windows does not use
the POSIX TCP bind/listen backend.

## Implementation and evidence matrix

The `0.6.0` Preview1 gate freezes official runner/source
`6600796756adce3632409d7e207a9834c9d99ff8` and precompiled fixtures
`c63d52e69316d1aa2c9e7db6251892775204e7e0` in
`tool/wasi_preview1_contract.lock.json`. It verifies all 137 fixture inputs
and 15 runner source files by SHA-256 and Git blob before executing exactly
72 unique cases (AssemblyScript 12, C 14, Rust 46). Missing, duplicate,
unexecuted, skipped, xfailed or xpassed cases fail the gate. Native CI runs
this profile on Linux and macOS and preserves the raw result and gate report.
CI compiles WASD's Dart Preview1 runner to native AOT once and reuses that
executable for all 72 processes. `WASD_PREVIEW1_RUNNER` selects that single
executable path; leaving it unset retains the Dart JIT runner. Reports record
the selected profile and executable identity. The guest fixtures, per-case
timeout and Preview2/Preview3 runner selection stay unchanged.

```sh
dart run tool/wasi_testsuite_preview1_gate.dart --testsuite-dir third_party/wasi-testsuite-fixtures --runner-dir third_party/wasi-testsuite-source/test-runner --python build/wasi-testsuite-venv/bin/python --json build/wasi-preview1.json
```

This selected suite does not import `fd_datasync`, `fd_sync`, `proc_raise`,
`sock_accept`, `sock_recv` or `sock_send`; `sock_shutdown` has error cases only.
`test/wasi_test.dart` covers all seven operations separately, including
successful inherited sockets, synchronization callbacks, descriptor rights,
and explicit signal delivery. A sync callback cannot establish physical disk
durability. CPU timers and per-guest CPU accounting remain unsupported.
The `0.6.0` CPU-clock read fix uses existing libc `clock_gettime/getres`
on 64-bit Linux/macOS, with the correct OS clock IDs and measured resolution.
Node uses capability-detected process/thread CPU APIs and preserves full u64
nanosecond output. Missing, invalid or failed CPU APIs return `INVAL` without
writing output; browsers do not substitute a wall clock. CPU subscriptions
are explicitly unsupported and produce clock events with `INVAL`.

The portable Preview1 gate uses an in-repo Dart harness and the same 72
upstream guests. It checks the locked SHA-256 for each input, passes the
configured arguments and environment, mounts a fresh virtual filesystem per
case and checks exit status and specified byte outputs. It exercises the
interpreter on VM, Node and Chrome and the host WebAssembly engines on Node
and Chrome (360 cases). Host filesystem and socket behavior have separate
regressions in `test/wasi_test.dart`. The portable run does not exercise the
upstream Python runner or OS durability guarantees.

```sh
git clone --filter=blob:none --no-checkout https://github.com/WebAssembly/wasi-testsuite.git build/wasi-preview1
git -C build/wasi-preview1 checkout c63d52e69316d1aa2c9e7db6251892775204e7e0 -- tests/assemblyscript/testsuite/wasm32-wasip1 tests/c/testsuite/wasm32-wasip1 tests/rust/testsuite/wasm32-wasip1
dart test -p vm -p node -p chrome test/wasi_preview1_official.dart --file-reporter=json:build/preview1-portable.json
```

| Area | Implementation in 0.5.0 | Evidence and remaining work |
| --- | --- | --- |
| Core decoding and validation | Pure Dart decoder, predecoder, and validator under `lib/src/wasm/backend/native/interpreter/` | Fresh VM baseline: `260/260` official root WAST files, `65,212/65,212` commands, zero skips, at testsuite `193e551ff22663995b1ac95dc62344133669e14b`, using wasm-tools `1.254.0`. Enumerate newer specification deltas and public API feature selection |
| Numeric, control, memory, table, reference, tail-call, SIMD, GC, exception, memory64/multiple-memory instructions | Interpreter paths exist; feature availability depends on the entrypoint/profile | Same root-suite baseline; it does not prove cross-platform parity, every valid type combination, or proposals outside that suite. GC `v128` data initialization was an uncovered gap in synchronous and forced async execution |
| Threads and shared memory | Atomic/thread-related interpreter paths exist | Sequential instruction tests do not prove concurrent shared-memory, scheduling, or wait/notify behavior. Freeze an explicit threading profile and run real concurrency tests |
| WASI Preview1 | VM host, in-repo Node host, browser shim and virtual filesystem | Historical unit/regression coverage; the `0.6.0` pinned 72-case native gate above replaces the unpinned official report. Host syscall and platform boundaries remain open |
| WASI Preview2 | VM, Node and browser command/proxy runners, synchronous Canonical ABI, WIT adapters and host interfaces for random, clocks, io, cli, filesystem, sockets, http | Focused conformance/toolchain tests exist. Audit all stable package exports and execution worlds. A command/proxy runner is not general Component Model execution |
| WASI Preview3 0.3.0–0.3.2 | VM, Node and browser command/service runners, async Canonical ABI, stream/future/task/resource support; six-package/eight-world lock | Historical published `0.5.0` / `0.6.0-dev.1` baseline: `39/45` fixtures passed, with six native TCP failures. The `0.6.0-dev.2` acceptance gate records `45/45` passed and zero failed, skipped, xfailed or xpassed for the Linux/macOS native AOT profile, including same-socket TCP bind/listen/connect and monotonic clock deadline checks. `tool/wasi_preview3_contract.lock.json` records this gate. Version `0.6.0` retains 0.3.1 contract/linking first published in `0.6.0-dev.3`; complete package/world/platform acceptance remains open |
| Component Model binary/WIT | Strict decoder and component/WIT/adapter machinery exist | Frozen historical async gate: WASD decode `37/37`, wasm-tools validation `31/31`, Wasmtime reference execution `31/31`. Only the first executes WASD code, and it only decodes. Add WASD assertion execution for general synchronous and async components |
| Component Model composition | WASI runners support particular compositions and host bindings | Cover nested components, imports/exports, aliasing, types, resource ownership, canonical lift/lower, instantiation and failure semantics independently of WASI-specific runners |
| Stable host capabilities | VM filesystem/network/HTTP adapters and browser/Node P1 adapters | Keep explicit capability contracts for platform-scoped TCP bind/listen, HTTP trailers, IPv6 metadata and filesystem race guarantees; never replace an unsupported operation with simulated success |
| Experimental WASI packages | Outside the current six/seven stable package contracts | Keep a separate tracked backlog for timezone, key-value, machine learning, runtime config, WebGPU and device APIs. Package names or proposal maturity alone do not establish portable host support |

The pure Dart execution engine must remain free of a native Wasm-runtime
dependency. `Module.interpreted` selects that engine on the VM, Node and
browser JS. Default JS modules use the platform `WebAssembly` engine.
Preview2 and Preview3 tests run the same pinned guest components on all
three runtimes. Native filesystem and network tests exercise `dart:io`
separately from the portable host operations.

The `ffi` dependency provides native Preview1 OS facilities and Linux/macOS
native Preview3 TCP host sockets. It does not implement
Wasm execution or introduce a native Wasm runtime. Host adapters must state
their OS dependencies and capabilities separately from the pure Dart interpreter.

## Incremental releases and acceptance

These are candidate batches, not preannounced release dates or completed work.
Each may be split into smaller independently tested 0.x releases.
Ongoing work uses regular `0.x.y` releases. Use a prerelease suffix only for an
explicitly requested prerelease phase; incomplete standards coverage stays
visible in the support matrix rather than determining the version suffix.

| Candidate | Deliverable and required acceptance |
| --- | --- |
| 0.5.1 | GC `v128` data initialization in synchronous and forced async execution, tests for byte order/unaligned offsets/bounds/drop, unchanged pinned Core suite result; repair or classify full-suite baseline failures before release |
| 0.6.x | Updated/pinned Core 3.0 inventory and public feature contract; close uncovered validation/execution combinations, numeric bit preservation and GC default/segment boundary gaps; strict official assertions plus local regressions |
| 0.7.x | General synchronous Component Model validation/composition/execution, full Canonical ABI and resource lifetime checks; assertions executed by WASD independently of command/proxy runners |
| 0.8.x | General async Component Model execution and WASI 0.3.1 adopted features; streams/futures/cancellation/backpressure/trap cleanup and multi-component tests; re-run the async suite through WASD |
| 0.9.x | Complete stable P1/P2/P3 package/world audit, portable interpreter entrypoints, real host capabilities and concurrency profiles; official WASI suites, VM/Node/browser matrix, Linux/macOS/Windows host checks |
| 1.0.0-rc.x | Freeze public APIs, versions, suite revisions and capability matrix; all required executable assertions pass, with exclusions limited to explicitly named optional host capabilities; documentation/example/package consumer checks |
| 1.0.0 | Exact-head CI and substantive review, resolved review findings, package dry run, authorized publish, independently verified pub archive/version/tag and clean scoped handoff |

Core semantics, component execution and mandatory WASI behavior cannot be
silently excluded to obtain a green release. Where a host cannot express a
required capability, provide an explicit supported adapter/profile or retain
the failing conformance result and block a full-support claim.

Use the [official Core testsuite](https://github.com/WebAssembly/testsuite),
[Component Model tests](https://github.com/WebAssembly/component-model/tree/main/test)
and [official WASI testsuite](https://github.com/WebAssembly/wasi-testsuite).
Reports must distinguish WASD execution, WASD decoding, external validation,
reference-runtime execution, failures and skips. Store exact input/tool/output
revisions with release evidence; never infer conformance from README prose.
