# Core import identity

A Core import has two names. The interpreter uses their original pair as
a Dart record key, so empty strings, Unicode and separators inside a name
survive linking. For example, these two functions are independent.

```dart
final instance = Instance(module, {
  'a': {'b::c': ImportExportKind.function((_) => 11)},
  'a::b': {'c': ImportExportKind.function((_) => 22)},
});
```

The [native adapter](../lib/src/wasm/backend/native/instance.dart),
[component linker](../lib/src/component/native_runtime.dart) and
[spec runner](../tool/src/spec_execution.dart) resolve the same pairs.
Each kind has its own binding table. A global keeps its declaring types,
mutability and storage together. Binding the same global under two keys
intentionally shares storage.

The [JavaScript adapter](../lib/src/wasm/backend/js/instance.dart) builds
its import object from the module's declarations. Both levels have a null
prototype, so a name such as `toString` requires an explicit binding.
The callback receives the actual argument list, including trailing nulls.

A function exported from a linked module retains its original reference.
The [type relation](../lib/src/wasm/backend/native/interpreter/type_relation.dart)
checks its declaration against the import, including recursive groups and
supertypes. Exact function imports require equivalent types. A Dart callback
acquires the declared signature of each import separately. For example, a
host may supply one identity callback to both `(i32) -> i32` and
`(externref) -> externref` under the same module and field name.

[Regression fixtures](../test/fixtures/import_keys) exercise function,
memory, table, global and tag imports through both Core and component
instances. The [local registry script](../test/fixtures/import_keys/registry.wast)
checks linking in the VM and in JavaScript with the platform
`WebAssembly` global disabled.
