# Explicit Core options

`Module` accepts an optional set of Core extensions. Omitting the set, or passing
an empty set, preserves the existing backend defaults. `supportedFeatures` is
an immutable set of extensions that the selected backend can explicitly enable;
it is not an inventory of default instructions or a whole-spec conformance claim.

```dart
import 'package:wasd/wasm.dart';

// bytes is a Uint8List containing a Core module.
if (!Module.supportedFeatures.contains(CoreFeature.multiMemory)) {
  throw UnsupportedError('This backend cannot explicitly enable multi-memory.');
}
final module = Module(bytes.buffer, features: {CoreFeature.multiMemory});
final instance = Instance(module, imports);
final read = instance.exports['read'] as FunctionImportExportValue;
final result = read.ref([]);
```

## Interpreter selection and limits

`Module.interpreted` compiles with the Dart interpreter on VM, Node and
browser targets. `Instance`, `WebAssembly.instantiateModule` and the module
metadata queries follow the backend that produced the module. The regular
JavaScript `Module` constructor uses the host engine. It rejects nonempty
explicit options and reports an empty `Module.supportedFeatures` set.

The interpreter exposes these switches. Each enables
specific instructions or declarations. Host value conversions and platform
capabilities still apply.

| CoreFeature | Enables |
| --- | --- |
| multiMemory | Multiple memories and indexed memory operations |
| multiTable | Multiple tables and indexed table operations |
| exceptionHandling | Tags, `throw`, `throw_ref` and `try_table` |
| simd | SIMD instructions |
| gc | Struct, array and other GC instructions |
| customDescriptors | Experimental exact heap types, exact function imports and struct descriptors, including GC instructions |
| threads | Shared memory declarations, atomic instructions and cooperative waits |
| customPageSizes | Explicit page sizes of 1 byte or 64 KiB |
| wideArithmetic | `i64.add128`, `i64.sub128`, `i64.mul_wide_s` and `i64.mul_wide_u` |

The interpreter takes a snapshot of the selected options at compilation.
Imported and defined memories use the same rules. Invalid page sizes fail
compilation before any memory allocation. A 64 KiB page declaration needs
`customPageSizes` only when the binary explicitly encodes the page size.

Embedded modules in `Component.decode` use the component runtime's fixed
Core configuration. It enables multiple memories and tables, exceptions,
SIMD, GC and threads. The three experimental extensions remain disabled.

The [custom descriptors proposal](https://github.com/WebAssembly/custom-descriptors/blob/main/proposals/custom-descriptors/Overview.md#binary-format)
uses syntax outside Core 3.0. Pass `features: {CoreFeature.customDescriptors}`
when compiling a Core module that uses it. Enabling `gc` alone leaves the
proposal disabled. Run `dart run tool/spec_runner.dart --suite=custom-descriptors`
to check all 14 pinned proposal scripts separately from the Core suite.

The interpreter follows the [Core 3.0 exception encoding](https://github.com/WebAssembly/spec/blob/957c932e7158c5a6891be68ca424aaa0aa505f97/interpreter/binary/decode.ml#L336-L390).
Rebuild binaries using the retired `try`, `catch`, `catch_all`, `delegate` or
`rethrow` opcodes. Catch clauses inside `try_table` are supported.

`WasmStore` links interpreted modules and meters the entire group. Create
imported memories, tables, globals and tags through `store.memory`,
`store.table`, `store.global` and `store.tag`. Imported memories, tables and
guest functions must belong to that store. Ordinary Dart callbacks are host
imports. Modules and stores are separate, so a fresh store can run the same
compiled module with an independent budget.

- `fuel` counts dispatched Core instructions, including control flow, starts
  and execution after an async callback. `remainingFuel` reports the balance.
  Exhaustion throws `WasmLimitError` outside guest exception handling.
- `maxCallDepth` limits nested calls below an entry point, defaulting to
  1024. A tail call replaces its caller.
- `maxMemoryBytes` and `maxTableElements` limit cumulative linear memory
  bytes and table slots. Host and guest growth spend the same budget.
  Initial allocations over budget throw `WasmLimitError`. Denied guest
  growth returns -1. Previously allocated capacity stays charged, including
  after a failed start or when a Dart object becomes unreachable.
- `ComponentResourceTable(maxHandles: ...)` caps live handles across
  allocation scopes, including borrow aliases. Dropping a handle restores
  capacity. A `ComponentRuntime` or Preview2/3 runner supplied with a
  `store` shares it with nested Core modules.

These limits exclude compilation, guest GC objects, runtime overhead, host
work and wall-clock time. A bulk operation such as `memory.copy` spends one
instruction regardless of size. For isolation of untrusted code, bound the
input and host capabilities separately and enforce process-level limits.

## Executable acceptance matrix

The frozen [Core specification source](https://github.com/WebAssembly/spec/tree/957c932e7158c5a6891be68ca424aaa0aa505f97)
incorporates multiple memories in Release 3.0. The public multi-memory gate
uses a subset of the [official testsuite](https://github.com/WebAssembly/testsuite/tree/193e551ff22663995b1ac95dc62344133669e14b)
at `193e551ff22663995b1ac95dc62344133669e14b`. That June suite predates the frozen
October target; this is feature acceptance evidence, not full October conformance.

| Behavior | Public execution or rejection evidence |
| --- | --- |
| Multiple imports/definitions/exports, indexed size/grow, independent limits | `memory_grow`, `memory_size_import`, `memory_size0/1/2`; public regression checks imported storage, aliases and separate instance-owned memory |
| Indexed scalar memory access and traps | `memory_trap0/1`, including i32/i64/f32/f64 operations; public sync/async-host bounds regressions |
| Indexed copy/fill/init, data drop and bounds | `memory-multi`, `memory_copy0/1`, `memory_fill0`, `memory_init0`, `data_drop0`; public sync/async-host regression |
| Immutable host global offsets and instantiation bounds | `data0/1`; typed public host-global regressions and wrong-provider controls |
| Invalid operand types | `memory_size3`; local official-invalid index/copy/alignment/type fixtures |
| Default compatibility, immutable query, copied caller options | Public `wasm_core_features_test.dart` |
| Other disabled options remain disabled | Multi-memory alone rejects SIMD/GC/multiple-table fixtures. Adding the corresponding feature accepts them on all interpreter targets |
| Unsupported explicit JS request and unchanged default scalar module | Public Node and Chrome regressions |

Run the public official subset after installing the pinned fixture toolchain:

```sh
dart run tool/core_multi_memory_public_runner.dart
dart test test/wasm_core_features_test.dart test/wasm_store_test.dart
dart test -p node test/wasm_core_features_test.dart test/wasm_store_test.dart
dart test -p chrome test/wasm_core_features_test.dart test/wasm_store_test.dart
```

The runner executes all commands in its fixed 16 files through public
`Module`/`Instance`: 396 commands, including compile rejection and execution
trap assertions. It fails on unknown commands, values, a mismatched suite
revision or an unexpected result. `wasm-tools` only converts WAST to binaries.
The official `data0`/`data1` scripts are included using typed numeric host globals.
Unexpected link failures are recorded separately from expected instantiation
traps and commands that could not run after a failure.

## Shared memory and waiting

With `CoreFeature.threads`, interpreted instances in the same Dart isolate can
share one memory. A call to `memory.atomic.wait32` or `memory.atomic.wait64`
returns immediately for unequal values (1) or a zero timeout (2). Otherwise
the exported function returns a `Future`. Another invocation can wake it with
`memory.atomic.notify` on the same memory and byte address (0). Waiters retain
their place when memory grows. Negative timeouts wait indefinitely. Positive
timeouts use Dart timers rounded up to milliseconds. Synchronous-only entry
points trap if the instruction would suspend. Waiting on unshared memory traps.

This profile uses cooperative calls within one isolate. It does not create
OS threads, share memory across isolates or interoperate with JS workers.
CI runs the four [threads proposal scripts](https://github.com/WebAssembly/testsuite/tree/193e551ff22663995b1ac95dc62344133669e14b/proposals/threads)
(619 commands) separately from the Core suite. `test/wasm_store_test.dart`
covers live waiters across two instances on VM, Node.js and Chrome.
