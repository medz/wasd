# Host globals

Version `0.6.0` includes numeric host-global bindings, first published in
`0.6.0-dev.1`. Version `0.6.2` also binds nullable `externref` and `funcref`
globals on the Dart VM through the
existing `GlobalImportExportValue` wrapper, without a new public type or
import-map format.

```dart
import 'package:wasd/wasm.dart';

final seed = Global<Int32, int>(
  const GlobalDescriptor<Int32, int>(value: ValueKind.i32),
  666,
);
final module = Module(bytes.buffer, features: {CoreFeature.multiMemory});
final instance = Instance(module, {
  'spectest': {'global_i32': ImportExportKind.global(seed)},
});
```

Use `mutable: true` in the descriptor for a mutable import. The VM links only
matching value kinds and mutability: an `f32` global cannot satisfy an `i32`
import, and a mutable global cannot satisfy an immutable declaration or vice
versa. Mismatches throw `LinkError` before active data initialization and the
start function. Missing globals, foreign implementations with no checkable
descriptor, and unsupported global kinds also fail explicitly.

The interpreter checks the declared heap type and nullability of reference
values at assignment. Mutable globals and tables require equivalent element
types on import. Immutable globals also accept subtypes. Recursive types are
compared as complete groups in their declaring modules. Two type indices with
the same number in different modules may refer to different declarations.

| Kind | Dart value | Binding behavior |
| --- | --- | --- |
| `ValueKind.v128` | `ByteData` | Copies exactly 16 bytes on read and write in the interpreter |
| `ValueKind.i32` | `int` | Signed 32-bit wrapping |
| `ValueKind.i64` | `BigInt` | Signed 64-bit wrapping; the host property stays `BigInt` |
| `ValueKind.f32` | `double` | Rounded to binary32 |
| `ValueKind.f64` | `double` | Binary64 |
| `ValueKind.externref` | `Object?` | VM: retain the original host value, including `null` |
| `ValueKind.funcref` | `Function?` | VM: a genuine function from this backend, or `null` |

For `ValueKind.anyref`, `eqref`, `structref`, `arrayref` and `i31ref`, pass a
`WasmGcRef` obtained from a guest. It is an opaque handle. Use the guest's
own functions to construct and inspect the object. For `exnref`, pass a
WebAssembly `Exception` from the interpreter. The bottom kinds `nullref`,
`nullexternref`, `nullfuncref` and `nullexnref` only accept `null`. The same
kinds are available through `TableKind`. Host descriptors create nullable
abstract types. Reuse an exported binding for a concrete or non-nullable
type. Attempts to store a mismatched value throw `ArgumentError` before
modifying the bound storage.

Existing standalone VM globals retain their value-box behavior. On first use
as a Wasm import, the value is converted into one typed runtime binding;
subsequent host reads/writes use that binding. Immutable setters still fail.
Unused global entries in a superset imports map remain standalone and are not
checked or converted, including entries whose name declares another import kind.
Selection compares the original module/name pair, including names containing
`::`. Shared internal import keys now use unambiguous length prefixes, so
distinct declared pairs remain distinct instead of being rejected or silently
aliased. See [import identity](import_identity.md) for the internal migration.
This is an embedder conversion boundary, not a guarantee of transactional host
state rollback after a later linking or initialization failure.

The same host `Global` passed to multiple imports or instances shares its
storage: host setters are visible to Wasm, and `global.set` is visible to the
host and other importing instances. Distinct host objects remain independent.
VM global exports retain the same binding when re-imported. Globals defined by
a module remain owned by each instance, even when compiled once. This addition
does not extend table/tag host imports, GC initializers or Component execution.

## Reference identity and lifetime

For an external reference, the VM returns the original Dart value rather than
an integer handle or a copy. Distinct host objects remain distinct even when
their `==` operators compare equal. Integers such as `-1` are ordinary external
values and cannot forge a null or function reference.

A nullable function global can use `Global<FuncRef, Function?>` with
`GlobalDescriptor<FuncRef, Function?>(value: ValueKind.funcref)`. A non-null value
must be a genuine Wasm function from this backend; an arbitrary Dart
closure is rejected. Re-exporting a function reference preserves its identity
and originating instance. Guest indirect calls still check the real function
signature. Calls that reach an asynchronous guest target return a `Future`,
including when the importing instance has only synchronous host imports.
Modules with function-returning host imports use awaitable exports so that a
returned function can be called indirectly in the same guest invocation.
Exports involving function references also use awaitable execution when a
reachable host callback can replace a target during the call, including through
an imported function's reference state. Once
an instance has observed an asynchronous function dependency, its function
exports continue returning futures if that reference later moves into a table.
Imports sharing a module and field name must have equivalent signatures when
reference conversion is required. Conflicting signatures fail linking before
data initialization or start functions run.

Values in globals, tables, locals and exception payloads are ordinary Dart
references. Overwriting a slot releases that edge. Other live references,
including suspended calls, keep the same value available. A function
reference retains its target instance. A compiled module or an otherwise
unused budget does not retain previously instantiated guests.

## JavaScript adapter

The existing JS adapter accepts typed numeric host globals and its supported
`externref` primitives: `null`, `int`, `double`, `bool`, `String` and `BigInt`.
Arbitrary Dart objects and Functions as external references remain unsupported,
as do public JS `funcref` values. The re-import path retains the
underlying JavaScript global instead of copying its value. Node and Chrome
regressions cover these adapter bindings separately from VM reference support;
they do not execute the pure Dart interpreter.

The current JS function bridge may return a JavaScript bigint wrapper for an
`i64` result. Numeric cross-target tests inspect all 64 bits through two `i32`
exports rather than changing that function ABI. These global bindings do not
establish complete JSPI or cross-platform reference support.

## Official data-segment gap

The public runner now supplies the pinned spectest immutable `i32` global `666`
and memory (one initial page, maximum two) through public wrappers. It executes
all seven commands in `data0.wast` and all fourteen instantiation assertions in
`data1.wast` at testsuite `193e551ff22663995b1ac95dc62344133669e14b`.

```sh
dart run tool/core_multi_memory_public_runner.dart --file=data0 --file=data1
dart test test/wasm_host_globals_test.dart
dart test -p node test/wasm_host_globals_test.dart
dart test -p chrome test/wasm_host_globals_test.dart
```

The two-file gap has 21 passing commands, zero failures/skips/not-run commands
and zero unexpected link failures. The complete fixed subset is 16 files and
396 commands. A wrong provider type or mutability is an unexpected link failure,
not a successful bounds trap. On a command failure, dependent commands in that
file are recorded as not run; subsequent files still run and the process exits
nonzero. `--file` selections must belong to the fixed subset. Reports retain
pass/fail/skip/not-run/link-failure counts separately. wasm-tools only converts
the WAST input; all assertion execution uses public WASD `Module`/`Instance`.

This does not establish full October Core conformance or Component/WASI `0.3.1`
compatibility. Those remain in the [standards plan](standards.md).
