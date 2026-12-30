import 'dart:async';

import 'model.dart';
import 'async_values.dart';
import 'unicode_scalar.dart';
import 'wit_document.dart';

/// Callback used by generated WIT adapter operations.
typedef WitAdapterCallback = FutureOr<Object?> Function(List<Object?> args);

/// Resolves a qualified WIT target such as `wasi:random/imports@0.3.0`.
typedef WitTargetResolver = WitResolvedTarget? Function(String target);

/// Standard or external WIT target resolved to a parsed document member.
final class WitResolvedTarget {
  /// Creates a resolved WIT target.
  const WitResolvedTarget({required this.document, required this.memberName});

  /// Parsed WIT document containing [memberName].
  final WitDocument document;

  /// Interface or world member name inside [document].
  final String memberName;

  /// Canonical interface callback name for [interfaceName].
  String qualifiedInterfaceName(String interfaceName) {
    final package = document.package;
    if (package == null) {
      return interfaceName;
    }
    final version = package.version == null ? '' : '@${package.version}';
    return '${package.namespace}:${package.name}/$interfaceName$version';
  }
}

/// Thrown when a qualified WIT world target cannot be resolved completely.
final class WitTargetResolutionException implements Exception {
  /// Creates an unresolved-target error for [target].
  const WitTargetResolutionException(this.target, this.reason);

  /// Qualified WIT target that could not be expanded.
  final String target;

  /// Resolution failure detail.
  final String reason;

  @override
  String toString() {
    return 'Unable to resolve qualified WIT target $target: $reason';
  }
}

/// An interface boundary, including interfaces without executable functions.
final class WitInterfaceBinding {
  const WitInterfaceBinding._({
    required this.item,
    required this.document,
    required this.interface,
    required this.interfaceName,
    required this.canonicalName,
    this.isImplicit = false,
    required String Function(String)? qualifyInterfaceName,
  }) : _qualifyInterfaceName = qualifyInterfaceName;

  /// Explicit or dependency-generated world item introducing this boundary.
  final WitWorldItem item;

  /// Document declaring [interface].
  final WitDocument document;

  /// Resolved interface declaration.
  final WitInterface interface;

  /// Callback prefix, preserving local names and explicitly named copies.
  final String interfaceName;

  /// Package-qualified declaration ID, or the name for a headerless document.
  final String canonicalName;

  /// Whether a `use` dependency generated this canonical interface boundary.
  final bool isImplicit;

  /// Import or export direction of this world instance.
  WitWorldItemDirection get direction => item.direction;

  final String Function(String)? _qualifyInterfaceName;
}

/// A dependency that prevents a world surface from being complete.
typedef WitDependencyError = ({
  WitWorldItem item,
  String target,
  String reason,
});

/// Elaborates interface dependencies and expands executable function metadata.
({
  List<WitInterfaceBinding> interfaces,
  List<WitFunctionBinding> functions,
  List<WitDependencyError> dependencyErrors,
})
witWorldBindings(
  WitDocument document,
  WitWorld world, {
  WitTargetResolver? resolveTarget,
  Set<String>? visiting,
  String Function(String interfaceName)? qualifyInterfaceName,
}) {
  final resolvedTargets = <String, WitResolvedTarget?>{};
  final WitTargetResolver? resolver = resolveTarget == null
      ? null
      : (target) =>
            resolvedTargets.putIfAbsent(target, () => resolveTarget(target));
  final expansion = _expandWitWorldInterfaces(
    document,
    world,
    resolveTarget: resolver,
    visiting: visiting,
    qualifyInterfaceName: qualifyInterfaceName,
  );
  final resourceOwners = <(String, String, String), WitResource>{};
  final functions = <WitFunctionBinding>[];
  for (final binding in expansion.interfaces) {
    final resourceIdentities = binding.item.name == null
        ? null
        : {
            for (final resource in binding.interface.resources)
              resource: Object(),
          };
    for (final function in binding.interface.functions) {
      functions.add(
        WitFunctionBinding._(
          item: binding.item,
          interfaceName: binding.interfaceName,
          implicitInterfaceName: binding.isImplicit
              ? binding.canonicalName
              : null,
          function: function,
          direction: binding.direction,
          signature: _parseWitAdapterSignature(
            function,
            binding.interface,
            document: binding.document,
            resolveTarget: resolver,
            resourceOwners: resourceOwners,
            resourceIdentities: resourceIdentities,
          ),
        ),
      );
    }
  }
  return (
    interfaces: expansion.interfaces,
    functions: List<WitFunctionBinding>.unmodifiable(functions),
    dependencyErrors: expansion.dependencyErrors,
  );
}

/// Expands local and resolved WIT import/export interface functions from [world].
List<WitFunctionBinding> witWorldFunctions(
  WitDocument document,
  WitWorld world, {
  WitTargetResolver? resolveTarget,
  Set<String>? visiting,
  String Function(String interfaceName)? qualifyInterfaceName,
}) => witWorldBindings(
  document,
  world,
  resolveTarget: resolveTarget,
  visiting: visiting,
  qualifyInterfaceName: qualifyInterfaceName,
).functions;

({
  List<WitInterfaceBinding> interfaces,
  List<WitDependencyError> dependencyErrors,
})
_expandWitWorldInterfaces(
  WitDocument document,
  WitWorld world, {
  WitTargetResolver? resolveTarget,
  Set<String>? visiting,
  String Function(String interfaceName)? qualifyInterfaceName,
}) {
  final active = visiting ?? <String>{};
  final visitKey = _witWorldVisitKey(document, world);
  if (!active.add(visitKey)) {
    return (
      interfaces: const <WitInterfaceBinding>[],
      dependencyErrors: const <WitDependencyError>[],
    );
  }
  final declared = <WitInterfaceBinding>[];
  final entries = <(WitWorldItemDirection, Object), WitInterfaceBinding>{};
  final includedBindings = <WitInterfaceBinding>{};
  final directKeys = <(WitWorldItemDirection, Object)>{};
  final errors = <WitDependencyError>[];
  void add(WitInterfaceBinding binding, {bool direct = false}) {
    final key = _witWorldInterfaceKey(binding);
    final previous = entries[key];
    if ((binding.item.name != null && previous != null) ||
        (direct && !directKeys.add(key))) {
      throw WitTargetResolutionException(
        binding.item.target.text,
        '${binding.direction.name} of '
        "'${binding.item.name ?? binding.canonicalName}' shadows a previous binding",
      );
    }
    if (previous == null) {
      entries[key] = binding;
      declared.add(binding);
    } else if (previous.isImplicit && !binding.isImplicit) {
      // An explicit item keeps its original callback position even when an
      // earlier include has already introduced the same dependency implicitly.
      entries[key] = binding;
      declared.remove(previous);
      declared.add(binding);
    }
  }

  try {
    for (final item in world.items) {
      final target = item.target;
      if (item.direction == WitWorldItemDirection.include) {
        final resolved = target.isQualified
            ? resolveTarget?.call(target.text)
            : null;
        if (target.isQualified && resolved == null) {
          throw WitTargetResolutionException(target.text, 'no resolver result');
        }
        final includedDocument = resolved?.document ?? document;
        final includedName = resolved?.memberName ?? target.text;
        final included = includedDocument.worldNamed(includedName);
        if (included == null) {
          throw WitTargetResolutionException(
            target.text,
            "world '$includedName' does not exist in the resolved document",
          );
        }
        final includedExpansion = _expandWitWorldInterfaces(
          includedDocument,
          included,
          resolveTarget: resolveTarget,
          visiting: active,
          qualifyInterfaceName:
              resolved?.qualifiedInterfaceName ?? qualifyInterfaceName,
        );
        errors.addAll(includedExpansion.dependencyErrors);
        for (final binding in _renameIncludedWitInterfaces(
          includedExpansion.interfaces,
          item,
        )) {
          includedBindings.add(binding);
          add(binding);
        }
        continue;
      }
      final resolved = target.isQualified
          ? resolveTarget?.call(target.text)
          : null;
      if (target.isQualified && resolved == null) {
        throw WitTargetResolutionException(target.text, 'no resolver result');
      }
      final interfaceDocument = resolved?.document ?? document;
      final interfaceName = resolved?.memberName ?? target.text;
      final interface = interfaceDocument.interfaceNamed(interfaceName);
      if (interface == null) {
        if (target.isQualified) {
          throw WitTargetResolutionException(
            target.text,
            "interface '$interfaceName' does not exist in the resolved document",
          );
        }
        continue;
      }
      final qualifier =
          resolved?.qualifiedInterfaceName ?? qualifyInterfaceName;
      add(
        WitInterfaceBinding._(
          item: item,
          document: interfaceDocument,
          interface: interface,
          interfaceName:
              item.name ?? qualifier?.call(interface.name) ?? interface.name,
          canonicalName: _witCanonicalInterfaceName(
            interfaceDocument,
            interface,
          ),
          qualifyInterfaceName: qualifier,
        ),
        direct: true,
      );
    }

    final interfaces = <WitInterfaceBinding>[];
    final scheduled = declared.toSet();
    final emitted = <(WitWorldItemDirection, Object)>{};
    final dependencies = <(WitWorldItemDirection, Object)>{};
    void visit(WitInterfaceBinding binding) {
      final key = _witWorldInterfaceKey(binding);
      // This is boundary elaboration, not complete WIT graph validation. Keep
      // cyclic metadata finite without replacing existing signature diagnostics.
      if (emitted.contains(key) || !dependencies.add(key)) return;
      if (!includedBindings.contains(binding)) {
        for (final use in binding.interface.uses) {
          final target = use.target;
          final resolved = target.isQualified
              ? resolveTarget?.call(target.text)
              : null;
          final dependencyDocument = resolved?.document ?? binding.document;
          final dependencyName = resolved?.memberName ?? target.text;
          final dependency = target.isQualified && resolved == null
              ? null
              : dependencyDocument.interfaceNamed(dependencyName);
          if (dependency == null) {
            errors.add((
              item: binding.item,
              target: target.text,
              reason:
                  "WIT dependency interface '$dependencyName' could not be resolved",
            ));
            continue;
          }
          for (final used in use.items) {
            if (!_witInterfaceHasType(dependency, used.name)) {
              errors.add((
                item: binding.item,
                target: target.text,
                reason:
                    "WIT dependency type '${used.name}' does not exist in '$dependencyName'",
              ));
            }
          }
          final qualifier =
              resolved?.qualifiedInterfaceName ?? binding._qualifyInterfaceName;
          final imported = WitInterfaceBinding._(
            isImplicit: true,
            item: WitWorldItem(
              direction: WitWorldItemDirection.import,
              target: target,
              span: use.span,
            ),
            document: dependencyDocument,
            interface: dependency,
            interfaceName: qualifier?.call(dependency.name) ?? dependency.name,
            canonicalName: _witCanonicalInterfaceName(
              dependencyDocument,
              dependency,
            ),
            qualifyInterfaceName: qualifier,
          );
          final dependencyKey = _witWorldInterfaceKey(imported);
          final exported = binding.direction == WitWorldItemDirection.export
              ? entries[(WitWorldItemDirection.export, dependencyKey.$2)]
              : null;
          if (exported == null) {
            final required = entries.putIfAbsent(dependencyKey, () => imported);
            // Existing explicit items retain their callback order. Only newly
            // implicit dependencies need inserting before their consumer.
            if (!scheduled.contains(required)) visit(required);
          }
        }
      }
      dependencies.remove(key);
      if (emitted.add(key)) interfaces.add(binding);
    }

    for (final binding in declared) {
      visit(binding);
    }
    return (
      interfaces: List<WitInterfaceBinding>.unmodifiable(interfaces),
      dependencyErrors: List<WitDependencyError>.unmodifiable(errors),
    );
  } finally {
    active.remove(visitKey);
  }
}

List<WitInterfaceBinding> _renameIncludedWitInterfaces(
  List<WitInterfaceBinding> interfaces,
  WitWorldItem include,
) {
  if (include.renames.isEmpty) return interfaces;
  final plainNames = {
    for (final binding in interfaces)
      if (binding.item.name != null) binding.item.name!,
  };
  for (final name in include.renames.keys) {
    if (!plainNames.contains(name)) {
      throw WitTargetResolutionException(
        include.target.text,
        "include rename '$name' does not name a plain binding",
      );
    }
  }
  final result = <WitInterfaceBinding>[];
  for (final binding in interfaces) {
    final name = binding.item.name;
    final renamed = include.renames[name];
    if (renamed == null) {
      result.add(binding);
      continue;
    }
    final item = binding.item;
    result.add(
      WitInterfaceBinding._(
        item: WitWorldItem(
          direction: item.direction,
          target: item.target,
          span: item.span,
          name: renamed,
          externalId: item.externalId,
          renames: item.renames,
        ),
        interfaceName: renamed,
        canonicalName: binding.canonicalName,
        isImplicit: binding.isImplicit,
        document: binding.document,
        interface: binding.interface,
        qualifyInterfaceName: binding._qualifyInterfaceName,
      ),
    );
  }
  return result;
}

(WitWorldItemDirection, Object) _witWorldInterfaceKey(
  WitInterfaceBinding binding,
) => (
  binding.direction,
  binding.item.name == null
      ? (
          false,
          binding.document.package == null
              ? binding.interface
              : binding.canonicalName,
        )
      : (true, binding.item.name!),
);

String _witCanonicalInterfaceName(
  WitDocument document,
  WitInterface interface,
) => WitResolvedTarget(
  document: document,
  memberName: interface.name,
).qualifiedInterfaceName(interface.name);

bool _witInterfaceHasType(WitInterface interface, String name) =>
    interface.resourceNamed(name) != null ||
    interface.typeAliasNamed(name) != null ||
    interface.recordNamed(name) != null ||
    interface.variantNamed(name) != null ||
    interface.enumNamed(name) != null ||
    interface.flagsNamed(name) != null ||
    interface.useItemNamed(name) != null;

String _witWorldVisitKey(WitDocument document, WitWorld world) {
  return '${document.package?.text ?? '<local>'}#${world.name}';
}

/// Reports functions that cannot bind to executable adapters.
List<WitAdapterBindingError> witAdapterBindingErrors(
  List<WitFunctionBinding> functions,
) {
  final errors = <WitAdapterBindingError>[];
  for (final function in functions) {
    final signature = function.signature;
    final reason = signature.unsupportedReason;
    if (reason != null) {
      errors.add(WitAdapterBindingError(function: function, reason: reason));
    }
  }
  return List<WitAdapterBindingError>.unmodifiable(errors);
}

/// A WIT interface function expanded from a world boundary.
final class WitFunctionBinding {
  const WitFunctionBinding._({
    required this.item,
    required this.interfaceName,
    required String? implicitInterfaceName,
    required this.function,
    required this.direction,
    required this.signature,
  }) : _implicitInterfaceName = implicitInterfaceName;

  /// World item that introduced [function].
  final WitWorldItem item;

  /// Local interface name that declares [function].
  final String interfaceName;

  final String? _implicitInterfaceName;

  /// WIT function boundary.
  final WitFunction function;

  /// Whether this is an import or export boundary.
  final WitWorldItemDirection direction;

  /// Parsed executable adapter signature.
  final WitAdapterSignature signature;

  /// Stable callback key, such as `filesystem.open-at`.
  String get qualifiedName => '$interfaceName.${function.callbackName}';
}

/// Parsed subset of a WIT function signature that can drive adapters.
final class WitAdapterSignature {
  const WitAdapterSignature._({
    required this.params,
    required this.result,
    required this.isAsync,
    required this.unsupportedReason,
  });

  /// Ordered function parameters.
  final List<WitAdapterParam> params;

  /// Single function result, when declared.
  final WitAdapterValueType? result;

  /// Whether the WIT function uses `async func`.
  final bool isAsync;

  /// Reason this signature cannot be bound by the current executable adapter.
  final String? unsupportedReason;

  /// Whether the signature can be bound as an executable adapter.
  bool get canBind => unsupportedReason == null;
}

/// WIT adapter function parameter.
final class WitAdapterParam {
  /// Creates a WIT adapter function parameter.
  const WitAdapterParam({required this.label, required this.type});

  /// WIT parameter label, when present.
  final String? label;

  /// WIT adapter value type.
  final WitAdapterValueType type;
}

/// WIT value type supported by executable WIT adapters.
final class WitAdapterValueType {
  WitAdapterValueType._({
    required this.kind,
    required this.text,
    this.primitive,
    this.element,
    this.key,
    this.value,
    List<WitAdapterValueType> elements = const [],
    List<WitAdapterRecordField> fields = const [],
    List<String> labels = const [],
    List<WitAdapterVariantCase> cases = const [],
    this.ok,
    this.error,
    this.resourceName,
    this.resourceIdentity,
    this.isBorrowedResource = false,
  }) : elements = List<WitAdapterValueType>.unmodifiable(elements),
       fields = List<WitAdapterRecordField>.unmodifiable(fields),
       labels = List<String>.unmodifiable(labels),
       cases = List<WitAdapterVariantCase>.unmodifiable(cases);

  /// Creates a primitive WIT adapter value type.
  WitAdapterValueType.primitive({
    required String text,
    required ComponentPrimitiveValueType primitive,
  }) : this._(
         kind: WitAdapterValueKind.primitive,
         text: text,
         primitive: primitive,
       );

  /// Creates an `option<T>` WIT adapter value type.
  WitAdapterValueType.option({
    required String text,
    required WitAdapterValueType element,
  }) : this._(kind: WitAdapterValueKind.option, text: text, element: element);

  /// Creates a `list<T>` WIT adapter value type.
  WitAdapterValueType.list({
    required String text,
    required WitAdapterValueType element,
  }) : this._(kind: WitAdapterValueKind.list, text: text, element: element);

  /// Creates a `map<K, V>` WIT adapter value type.
  WitAdapterValueType.map({
    required String text,
    required WitAdapterValueType key,
    required WitAdapterValueType value,
  }) : this._(
         kind: WitAdapterValueKind.map,
         text: text,
         key: key,
         value: value,
       );

  /// Creates a `stream<T>` WIT adapter value type.
  WitAdapterValueType.stream({
    required String text,
    required WitAdapterValueType element,
  }) : this._(kind: WitAdapterValueKind.stream, text: text, element: element);

  /// Creates a `future<T>` WIT adapter value type.
  WitAdapterValueType.future({
    required String text,
    required WitAdapterValueType element,
  }) : this._(kind: WitAdapterValueKind.future, text: text, element: element);

  /// Creates a `tuple<T...>` WIT adapter value type.
  WitAdapterValueType.tuple({
    required String text,
    required List<WitAdapterValueType> elements,
  }) : this._(kind: WitAdapterValueKind.tuple, text: text, elements: elements);

  /// Creates a named WIT `record` adapter value type.
  WitAdapterValueType.record({
    required String text,
    required List<WitAdapterRecordField> fields,
  }) : this._(kind: WitAdapterValueKind.record, text: text, fields: fields);

  /// Creates a named WIT `flags` adapter value type.
  WitAdapterValueType.flags({
    required String text,
    required List<String> labels,
  }) : this._(kind: WitAdapterValueKind.flags, text: text, labels: labels);

  /// Creates a named WIT `enum` adapter value type.
  WitAdapterValueType.enumeration({
    required String text,
    required List<String> labels,
  }) : this._(
         kind: WitAdapterValueKind.enumeration,
         text: text,
         labels: labels,
       );

  /// Creates a named WIT `variant` adapter value type.
  WitAdapterValueType.variant({
    required String text,
    required List<WitAdapterVariantCase> cases,
  }) : this._(kind: WitAdapterValueKind.variant, text: text, cases: cases);

  /// Creates a local WIT `resource` handle adapter value type.
  WitAdapterValueType.resource({
    required String text,
    required String resourceName,
    required bool isBorrowed,
    Object? resourceIdentity,
  }) : this._(
         kind: WitAdapterValueKind.resource,
         text: text,
         resourceName: resourceName,
         resourceIdentity: resourceIdentity,
         isBorrowedResource: isBorrowed,
       );

  /// Creates a `result<T, E>` WIT adapter value type.
  WitAdapterValueType.result({
    required String text,
    required WitAdapterValueType? ok,
    required WitAdapterValueType? error,
  }) : this._(
         kind: WitAdapterValueKind.result,
         text: text,
         ok: ok,
         error: error,
       );

  /// WIT adapter value category.
  final WitAdapterValueKind kind;

  /// WIT spelling.
  final String text;

  /// Component-model primitive represented by [text], for primitive values.
  final ComponentPrimitiveValueType? primitive;

  /// Option payload type.
  final WitAdapterValueType? element;

  /// Map key type.
  final WitAdapterValueType? key;

  /// Map value type.
  final WitAdapterValueType? value;

  /// Tuple element types.
  final List<WitAdapterValueType> elements;

  /// Record field types.
  final List<WitAdapterRecordField> fields;

  /// Labels used by WIT `flags` and `enum` adapter value types.
  final List<String> labels;

  /// Variant case types.
  final List<WitAdapterVariantCase> cases;

  /// Result success payload type.
  final WitAdapterValueType? ok;

  /// Result error payload type.
  final WitAdapterValueType? error;

  /// Local WIT resource name for resource-handle values.
  final String? resourceName;

  /// Nominal resource definition, distinct for each plain-named interface copy.
  final Object? resourceIdentity;

  /// Whether a resource-handle value is declared as `borrow<T>`.
  final bool isBorrowedResource;
}

/// WIT adapter record field type.
final class WitAdapterRecordField {
  /// Creates a WIT adapter record field type.
  const WitAdapterRecordField({required this.name, required this.type});

  /// WIT record field name.
  final String name;

  /// WIT record field value type.
  final WitAdapterValueType type;
}

/// WIT adapter variant case type.
final class WitAdapterVariantCase {
  /// Creates a WIT adapter variant case type.
  const WitAdapterVariantCase({required this.name, required this.type});

  /// WIT variant case name.
  final String name;

  /// Case payload type, if any.
  final WitAdapterValueType? type;
}

/// WIT adapter value category.
enum WitAdapterValueKind {
  /// Primitive WIT scalar/string type.
  primitive,

  /// `option<T>`.
  option,

  /// `list<T>`.
  list,

  /// `map<K, V>`.
  map,

  /// `stream<T>`.
  stream,

  /// `future<T>`.
  future,

  /// `tuple<T...>`.
  tuple,

  /// Named WIT `record`.
  record,

  /// Named WIT `flags`.
  flags,

  /// Named WIT `enum`.
  enumeration,

  /// Named WIT `variant`.
  variant,

  /// Local WIT resource handle represented by a canonical `u32`.
  resource,

  /// `result`, `result<T>`, or `result<T, E>`.
  result,
}

/// WIT function signature that cannot bind to an executable adapter.
final class WitAdapterBindingError {
  /// Creates a WIT adapter binding error.
  const WitAdapterBindingError({required this.function, required this.reason});

  /// Function that cannot be bound.
  final WitFunctionBinding function;

  /// Human-readable binding gap.
  final String reason;

  @override
  String toString() => '${function.qualifiedName}: $reason';
}

/// Thrown when a WIT world cannot produce executable adapter bindings.
final class WitAdapterBindingException implements Exception {
  /// Creates an exception from WIT adapter binding [errors].
  WitAdapterBindingException(Iterable<WitAdapterBindingError> errors)
    : errors = List<WitAdapterBindingError>.unmodifiable(errors);

  /// WIT adapter binding errors.
  final List<WitAdapterBindingError> errors;

  @override
  String toString() {
    final buffer = StringBuffer('component cannot bind WIT adapters');
    for (final error in errors) {
      buffer
        ..write('\n')
        ..write(error);
    }
    return buffer.toString();
  }
}

final _witCallbackEscape = RegExp(r'(^|[.:/])%([A-Za-z][A-Za-z0-9_-]*)');

String _canonicalWitCallbackName(
  String name, {
  bool preserveConstructorMethod = true,
}) => name.contains('%')
    ? name.replaceAllMapped(
        _witCallbackEscape,
        (match) =>
            preserveConstructorMethod &&
                match[2] == 'constructor' &&
                match.end == name.length
            ? match[0]!
            : '${match[1]}${match[2]}',
      )
    : name;

/// Internal callback normalization shared by host defaults and user overrides.
Map<String, WitAdapterCallback> normalizeWitCallbacks(
  Map<String, WitAdapterCallback> callbacks, {
  Iterable<WitFunctionBinding> functions = const [],
}) {
  if (!callbacks.keys.any((name) => name.contains('%'))) return callbacks;
  // Only free functions can use both constructor spellings. Resource
  // `%constructor` keys name ordinary methods, never resource constructors.
  final freeConstructors = {
    for (final binding in functions)
      if (binding.function.name == 'constructor') ...[
        binding.qualifiedName,
        if (binding._implicitInterfaceName case final String canonical)
          '$canonical.constructor',
      ],
  };
  final result = <String, WitAdapterCallback>{};
  for (final entry in callbacks.entries) {
    var name = _canonicalWitCallbackName(entry.key);
    if (name.endsWith('.%constructor')) {
      final unescaped = _canonicalWitCallbackName(
        entry.key,
        preserveConstructorMethod: false,
      );
      if (freeConstructors.contains(unescaped)) name = unescaped;
    }
    final previous = result[name];
    if (previous != null && previous != entry.value) {
      throw StateError('Conflicting WIT adapter callbacks for $name.');
    }
    result[name] = entry.value;
  }
  return result;
}

/// Executable WIT adapter program indexed by import/export function name.
final class WitAdapterProgram {
  WitAdapterProgram._(List<WitAdapterOperation> operations)
    : operations = List<WitAdapterOperation>.unmodifiable(operations),
      _imports = _indexWitAdapterOperations(
        operations,
        WitWorldItemDirection.import,
      ),
      _exports = _indexWitAdapterOperations(
        operations,
        WitWorldItemDirection.export,
      );

  /// Binds [functions] to executable WIT adapter callbacks.
  factory WitAdapterProgram.bind(
    Iterable<WitFunctionBinding> functions, {
    Map<String, WitAdapterCallback> imports =
        const <String, WitAdapterCallback>{},
    Map<String, WitAdapterCallback> exports =
        const <String, WitAdapterCallback>{},
  }) {
    final bindings = functions.toList(growable: false);
    final normalizedImports = normalizeWitCallbacks(
      imports,
      functions: bindings,
    );
    final normalizedExports = normalizeWitCallbacks(
      exports,
      functions: bindings,
    );
    final operations = <WitAdapterOperation>[];
    for (final function in bindings) {
      final callbacks = switch (function.direction) {
        WitWorldItemDirection.import => normalizedImports,
        WitWorldItemDirection.export => normalizedExports,
        WitWorldItemDirection.include => const <String, WitAdapterCallback>{},
      };
      final implicitInterface = function._implicitInterfaceName;
      final callback =
          callbacks[function.qualifiedName] ??
          (implicitInterface == null
              ? null
              : callbacks['$implicitInterface.${function.function.callbackName}']);
      if (callback == null) {
        throw StateError(
          'Missing WIT ${function.direction.name} adapter callback for '
          '${function.qualifiedName}.',
        );
      }
      operations.add(
        WitAdapterOperation._(function: function, callback: callback),
      );
    }
    return WitAdapterProgram._(operations);
  }

  /// Adapter operations in expanded world order.
  final List<WitAdapterOperation> operations;

  final Map<String, WitAdapterOperation> _imports;
  final Map<String, WitAdapterOperation> _exports;

  /// Invokes an imported WIT function adapter by qualified name.
  Object? invokeImport(String qualifiedName, List<Object?> args) {
    return _invoke(_imports, 'import', qualifiedName, args);
  }

  /// Invokes an imported WIT function adapter by qualified name asynchronously.
  Future<Object?> invokeImportAsync(String qualifiedName, List<Object?> args) {
    return _invokeAsync(_imports, 'import', qualifiedName, args);
  }

  /// Invokes an exported WIT function adapter by qualified name.
  Object? invokeExport(String qualifiedName, List<Object?> args) {
    return _invoke(_exports, 'export', qualifiedName, args);
  }

  /// Invokes an exported WIT function adapter by qualified name asynchronously.
  Future<Object?> invokeExportAsync(String qualifiedName, List<Object?> args) {
    return _invokeAsync(_exports, 'export', qualifiedName, args);
  }

  Object? _invoke(
    Map<String, WitAdapterOperation> operations,
    String direction,
    String qualifiedName,
    List<Object?> args,
  ) {
    final operation = _operationNamed(operations, qualifiedName);
    if (operation == null) {
      throw StateError('Unknown WIT $direction adapter: $qualifiedName.');
    }
    return operation.invoke(args);
  }

  Future<Object?> _invokeAsync(
    Map<String, WitAdapterOperation> operations,
    String direction,
    String qualifiedName,
    List<Object?> args,
  ) {
    final operation = _operationNamed(operations, qualifiedName);
    if (operation == null) {
      throw StateError('Unknown WIT $direction adapter: $qualifiedName.');
    }
    return operation.invokeAsync(args);
  }

  WitAdapterOperation? _operationNamed(
    Map<String, WitAdapterOperation> operations,
    String qualifiedName,
  ) {
    final name = _canonicalWitCallbackName(qualifiedName);
    final exact = operations[name];
    if (exact != null || !name.endsWith('.%constructor')) return exact;
    final free =
        operations[_canonicalWitCallbackName(
          qualifiedName,
          preserveConstructorMethod: false,
        )];
    return free?.function.function.name == 'constructor' ? free : null;
  }
}

/// Executable WIT adapter operation.
final class WitAdapterOperation {
  const WitAdapterOperation._({
    required this.function,
    required WitAdapterCallback callback,
  }) : _callback = callback;

  /// WIT function boundary this operation executes.
  final WitFunctionBinding function;

  final WitAdapterCallback _callback;

  /// Stable callback key, such as `filesystem.open-at`.
  String get qualifiedName => function.qualifiedName;

  /// Whether this operation is an import or export.
  WitWorldItemDirection get direction => function.direction;

  /// Invokes this adapter with validated WIT values.
  Object? invoke(List<Object?> args) {
    final signature = function.signature;
    if (!signature.canBind) {
      throw StateError(
        'WIT adapter $qualifiedName is not executable: '
        '${signature.unsupportedReason}.',
      );
    }
    if (signature.isAsync) {
      throw StateError('WIT adapter $qualifiedName is async; use invokeAsync.');
    }

    final checkedArgs = _validateArgs(args);
    final result = _callback(List<Object?>.unmodifiable(checkedArgs));
    if (result is Future) {
      throw StateError(
        'WIT adapter $qualifiedName returned a Future; use invokeAsync.',
      );
    }
    return _validateResult(result);
  }

  /// Invokes this adapter asynchronously with validated WIT values.
  Future<Object?> invokeAsync(List<Object?> args) async {
    final signature = function.signature;
    if (!signature.canBind) {
      throw StateError(
        'WIT adapter $qualifiedName is not executable: '
        '${signature.unsupportedReason}.',
      );
    }

    final checkedArgs = _validateArgs(args);
    final result = await _callback(List<Object?>.unmodifiable(checkedArgs));
    return _validateResult(result);
  }

  List<Object?> _validateArgs(List<Object?> args) {
    final signature = function.signature;
    if (args.length != signature.params.length) {
      throw StateError(
        'WIT adapter $qualifiedName expected ${signature.params.length} '
        'arguments, got ${args.length}.',
      );
    }
    final checkedArgs = <Object?>[];
    for (var i = 0; i < signature.params.length; i++) {
      final param = signature.params[i];
      checkedArgs.add(
        _validateWitAdapterValue(
          param.type,
          args[i],
          '$qualifiedName.${param.label ?? 'param[$i]'}',
        ),
      );
    }
    return checkedArgs;
  }

  Object? _validateResult(Object? result) {
    final signature = function.signature;
    final resultType = signature.result;
    if (resultType == null) {
      if (result != null) {
        throw StateError('WIT adapter $qualifiedName expected no result.');
      }
      return null;
    }
    return _validateWitAdapterValue(
      resultType,
      result,
      '$qualifiedName.result',
    );
  }
}

WitAdapterSignature _parseWitAdapterSignature(
  WitFunction function,
  WitInterface interface, {
  required WitDocument document,
  WitTargetResolver? resolveTarget,
  Map<WitResource, Object>? resourceIdentities,
  required Map<(String, String, String), WitResource> resourceOwners,
}) {
  final signature = function.signature;
  final isAsync = signature.startsWith('asyncfunc');
  final prefix = isAsync ? 'asyncfunc' : 'func';
  final typeContext = _WitAdapterTypeContext(
    document: document,
    interface: interface,
    resolveTarget: resolveTarget,
    resourceIdentities: resourceIdentities,
    resourceOwners: resourceOwners,
  );
  if (signature == prefix) {
    return WitAdapterSignature._(
      params: const <WitAdapterParam>[],
      result: null,
      isAsync: isAsync,
      unsupportedReason: null,
    );
  }
  if (!signature.startsWith('$prefix(')) {
    return _unsupportedWitAdapterSignature(
      isAsync: isAsync,
      reason: 'unsupported WIT function signature ${function.signature}',
    );
  }
  final paramsStart = prefix.length + 1;
  final paramsEnd = _findMatchingParen(signature, paramsStart - 1);
  if (paramsEnd == null) {
    return _unsupportedWitAdapterSignature(
      isAsync: isAsync,
      reason: 'unterminated WIT function parameter list',
    );
  }
  final suffix = signature.substring(paramsEnd + 1);
  WitAdapterValueType? result;
  if (suffix.isNotEmpty) {
    if (!suffix.startsWith('->')) {
      return _unsupportedWitAdapterSignature(
        isAsync: isAsync,
        reason: 'unsupported WIT function result suffix $suffix',
      );
    }
    final parsedResult = _parseWitAdapterValueType(
      suffix.substring(2),
      'result',
      typeContext,
    );
    if (parsedResult.error != null) {
      return _unsupportedWitAdapterSignature(
        isAsync: isAsync,
        reason: parsedResult.error!,
      );
    }
    result = parsedResult.type;
  }

  final params = <WitAdapterParam>[];
  final paramsText = signature.substring(paramsStart, paramsEnd);
  if (paramsText.isNotEmpty) {
    for (final paramText in _splitWitTopLevel(paramsText, ',')) {
      if (paramText.isEmpty) {
        continue;
      }
      final colon = _findWitTopLevelSymbol(paramText, ':');
      final label = colon == null
          ? null
          : _witAdapterIdentifier(paramText.substring(0, colon));
      final typeText = colon == null
          ? paramText
          : paramText.substring(colon + 1);
      if (label != null && label.isEmpty) {
        return _unsupportedWitAdapterSignature(
          isAsync: isAsync,
          reason: 'empty WIT function parameter label',
        );
      }
      final parsedType = _parseWitAdapterValueType(
        typeText,
        'parameter',
        typeContext,
      );
      if (parsedType.error != null) {
        return _unsupportedWitAdapterSignature(
          isAsync: isAsync,
          reason: parsedType.error!,
        );
      }
      params.add(WitAdapterParam(label: label, type: parsedType.type!));
    }
  }

  return WitAdapterSignature._(
    params: List<WitAdapterParam>.unmodifiable(params),
    result: result,
    isAsync: isAsync,
    unsupportedReason: null,
  );
}

WitAdapterSignature _unsupportedWitAdapterSignature({
  required bool isAsync,
  required String reason,
}) {
  return WitAdapterSignature._(
    params: const <WitAdapterParam>[],
    result: null,
    isAsync: isAsync,
    unsupportedReason: reason,
  );
}

final class _WitAdapterTypeContext {
  const _WitAdapterTypeContext({
    required this.document,
    required this.interface,
    required this.resolveTarget,
    required this.resourceOwners,
    this.resourceIdentities,
  });

  final WitDocument document;
  final WitInterface interface;
  final WitTargetResolver? resolveTarget;
  final Map<WitResource, Object>? resourceIdentities;
  final Map<(String, String, String), WitResource> resourceOwners;

  Object resourceIdentity(WitResource resource) {
    final local = resourceIdentities?[resource];
    if (local != null) return local;
    final package = document.package;
    if (package == null) return resource;
    // Separate resolver results may contain different views of one package.
    // Share the declaring resource without replacing partial documents.
    return resourceOwners.putIfAbsent((
      package.text,
      interface.name,
      resource.name,
    ), () => resource);
  }

  _WitAdapterTypeContext withInterface(
    WitDocument nextDocument,
    WitInterface nextInterface,
  ) {
    return _WitAdapterTypeContext(
      document: nextDocument,
      interface: nextInterface,
      resolveTarget: resolveTarget,
      resourceOwners: resourceOwners,
      resourceIdentities: resourceIdentities,
    );
  }

  String get visitPrefix =>
      '${document.package?.text ?? '<local>'}'
      '/${interface.name}';
}

({WitAdapterValueType? type, String? error}) _parseWitAdapterValueType(
  String text,
  String context,
  _WitAdapterTypeContext typeContext, [
  Set<String>? visitingTypes,
]) {
  final primitive = _witPrimitiveValueType(text);
  if (primitive != null) {
    return (
      type: WitAdapterValueType.primitive(text: text, primitive: primitive),
      error: null,
    );
  }
  final optionArgs = _genericArgs('option', text);
  if (optionArgs != null) {
    if (optionArgs.length != 1 || optionArgs.single.isEmpty) {
      return (type: null, error: 'unsupported WIT adapter $context type $text');
    }
    final element = _parseWitAdapterValueType(
      optionArgs.single,
      '$context option payload',
      typeContext,
      visitingTypes,
    );
    if (element.error != null) {
      return (type: null, error: element.error);
    }
    return (
      type: WitAdapterValueType.option(text: text, element: element.type!),
      error: null,
    );
  }
  final listArgs = _genericArgs('list', text);
  if (listArgs != null) {
    if (listArgs.length != 1 || listArgs.single.isEmpty) {
      return (type: null, error: 'unsupported WIT adapter $context type $text');
    }
    final element = _parseWitAdapterValueType(
      listArgs.single,
      '$context list element',
      typeContext,
      visitingTypes,
    );
    if (element.error != null) {
      return (type: null, error: element.error);
    }
    return (
      type: WitAdapterValueType.list(text: text, element: element.type!),
      error: null,
    );
  }
  final mapArgs = _genericArgs('map', text);
  if (mapArgs != null) {
    if (mapArgs.length != 2 || mapArgs.any((arg) => arg.isEmpty)) {
      return (type: null, error: 'unsupported WIT adapter $context type $text');
    }
    final key = _parseWitAdapterValueType(
      mapArgs[0],
      '$context map key',
      typeContext,
      visitingTypes,
    );
    if (key.error != null) {
      return (type: null, error: key.error);
    }
    final keyType = key.type!;
    if (keyType.kind != WitAdapterValueKind.primitive ||
        !switch (keyType.primitive) {
          ComponentPrimitiveValueType.boolean ||
          ComponentPrimitiveValueType.s8 ||
          ComponentPrimitiveValueType.u8 ||
          ComponentPrimitiveValueType.s16 ||
          ComponentPrimitiveValueType.u16 ||
          ComponentPrimitiveValueType.s32 ||
          ComponentPrimitiveValueType.u32 ||
          ComponentPrimitiveValueType.s64 ||
          ComponentPrimitiveValueType.u64 ||
          ComponentPrimitiveValueType.char ||
          ComponentPrimitiveValueType.string => true,
          _ => false,
        }) {
      return (
        type: null,
        error: 'unsupported WIT adapter $context map key type ${mapArgs[0]}',
      );
    }
    final value = _parseWitAdapterValueType(
      mapArgs[1],
      '$context map value',
      typeContext,
      visitingTypes,
    );
    if (value.error != null) {
      return (type: null, error: value.error);
    }
    return (
      type: WitAdapterValueType.map(
        text: text,
        key: keyType,
        value: value.type!,
      ),
      error: null,
    );
  }
  final streamArgs = _genericArgs('stream', text);
  if (streamArgs != null) {
    final element = _parseWitAdapterAsyncElementValueType(
      text,
      streamArgs,
      '$context stream element',
      typeContext,
      visitingTypes,
    );
    if (element.error != null) {
      return (type: null, error: element.error);
    }
    return (
      type: WitAdapterValueType.stream(text: text, element: element.type!),
      error: null,
    );
  }
  final futureArgs = _genericArgs('future', text);
  if (futureArgs != null) {
    final element = _parseWitAdapterAsyncElementValueType(
      text,
      futureArgs,
      '$context future element',
      typeContext,
      visitingTypes,
    );
    if (element.error != null) {
      return (type: null, error: element.error);
    }
    return (
      type: WitAdapterValueType.future(text: text, element: element.type!),
      error: null,
    );
  }
  final tupleArgs = _genericArgs('tuple', text);
  if (tupleArgs != null) {
    if (tupleArgs.isEmpty || tupleArgs.any((arg) => arg.isEmpty)) {
      return (type: null, error: 'unsupported WIT adapter $context type $text');
    }
    final elements = <WitAdapterValueType>[];
    for (var i = 0; i < tupleArgs.length; i++) {
      final element = _parseWitAdapterValueType(
        tupleArgs[i],
        '$context tuple element[$i]',
        typeContext,
        visitingTypes,
      );
      if (element.error != null) {
        return (type: null, error: element.error);
      }
      elements.add(element.type!);
    }
    return (
      type: WitAdapterValueType.tuple(text: text, elements: elements),
      error: null,
    );
  }
  if (text == 'result') {
    return (
      type: WitAdapterValueType.result(text: text, ok: null, error: null),
      error: null,
    );
  }
  final resultArgs = _genericArgs('result', text);
  if (resultArgs != null) {
    if (resultArgs.isEmpty || resultArgs.length > 2) {
      return (type: null, error: 'unsupported WIT adapter $context type $text');
    }
    final ok = _parseOptionalWitAdapterValueType(
      resultArgs[0],
      '$context result ok payload',
      typeContext,
      visitingTypes,
    );
    if (ok.error != null) {
      return (type: null, error: ok.error);
    }
    final error = resultArgs.length == 1
        ? (type: null, error: null)
        : _parseOptionalWitAdapterValueType(
            resultArgs[1],
            '$context result error payload',
            typeContext,
            visitingTypes,
          );
    if (error.error != null) {
      return (type: null, error: error.error);
    }
    return (
      type: WitAdapterValueType.result(
        text: text,
        ok: ok.type,
        error: error.type,
      ),
      error: null,
    );
  }
  final borrowedResourceArgs = _genericArgs('borrow', text);
  if (borrowedResourceArgs != null) {
    return _parseWitAdapterResourceValueType(
      text,
      borrowedResourceArgs,
      context,
      typeContext,
      isBorrowed: true,
    );
  }
  return _parseWitAdapterNamedValueType(
    text,
    context,
    typeContext,
    visitingTypes,
  );
}

String _witAdapterIdentifier(String text) =>
    text.startsWith('%') ? text.substring(1) : text;

({WitAdapterValueType? type, String? error}) _parseWitAdapterNamedValueType(
  String text,
  String context,
  _WitAdapterTypeContext typeContext, [
  Set<String>? visitingTypes,
]) {
  final name = _witAdapterIdentifier(text);
  final alias = typeContext.interface.typeAliasNamed(name);
  if (alias != null) {
    final visiting = visitingTypes ?? <String>{};
    final typeKey = '${typeContext.visitPrefix}:alias:${alias.name}';
    if (!visiting.add(typeKey)) {
      return (
        type: null,
        error: 'unsupported recursive WIT adapter $context type $text',
      );
    }
    final parsed = _parseWitAdapterValueType(
      alias.target,
      '$context alias ${alias.name}',
      typeContext,
      visiting,
    );
    visiting.remove(typeKey);
    return parsed;
  }
  final record = typeContext.interface.recordNamed(name);
  if (record != null) {
    final visiting = visitingTypes ?? <String>{};
    final typeKey = '${typeContext.visitPrefix}:record:${record.name}';
    if (!visiting.add(typeKey)) {
      return (
        type: null,
        error: 'unsupported recursive WIT adapter $context type $text',
      );
    }
    final fields = <WitAdapterRecordField>[];
    for (final field in record.fields) {
      final parsedField = _parseWitAdapterValueType(
        field.type,
        '$context record ${record.name}.${field.name}',
        typeContext,
        visiting,
      );
      if (parsedField.error != null) {
        visiting.remove(typeKey);
        return (type: null, error: parsedField.error);
      }
      fields.add(
        WitAdapterRecordField(name: field.name, type: parsedField.type!),
      );
    }
    visiting.remove(typeKey);
    return (
      type: WitAdapterValueType.record(text: text, fields: fields),
      error: null,
    );
  }
  final flags = typeContext.interface.flagsNamed(name);
  if (flags != null) {
    return (
      type: WitAdapterValueType.flags(
        text: text,
        labels: [for (final label in flags.labels) label.name],
      ),
      error: null,
    );
  }
  final enum_ = typeContext.interface.enumNamed(name);
  if (enum_ != null) {
    return (
      type: WitAdapterValueType.enumeration(
        text: text,
        labels: [for (final case_ in enum_.cases) case_.name],
      ),
      error: null,
    );
  }
  final variant = typeContext.interface.variantNamed(name);
  if (variant != null) {
    final visiting = visitingTypes ?? <String>{};
    final typeKey = '${typeContext.visitPrefix}:variant:${variant.name}';
    if (!visiting.add(typeKey)) {
      return (
        type: null,
        error: 'unsupported recursive WIT adapter $context type $text',
      );
    }
    final cases = <WitAdapterVariantCase>[];
    for (final case_ in variant.cases) {
      final caseType = case_.type == null
          ? (type: null, error: null)
          : _parseWitAdapterValueType(
              case_.type!,
              '$context variant ${variant.name}.${case_.name}',
              typeContext,
              visiting,
            );
      if (caseType.error != null) {
        visiting.remove(typeKey);
        return (type: null, error: caseType.error);
      }
      cases.add(WitAdapterVariantCase(name: case_.name, type: caseType.type));
    }
    visiting.remove(typeKey);
    return (
      type: WitAdapterValueType.variant(text: text, cases: cases),
      error: null,
    );
  }
  final resource = typeContext.interface.resourceNamed(name);
  if (resource != null) {
    return (
      type: WitAdapterValueType.resource(
        text: text,
        resourceName: resource.name,
        resourceIdentity: typeContext.resourceIdentity(resource),
        isBorrowed: false,
      ),
      error: null,
    );
  }
  final used = _parseWitAdapterUsedValueType(
    text,
    context,
    typeContext,
    visitingTypes,
  );
  if (used.type != null || used.error != null) {
    return used;
  }
  return (type: null, error: 'unsupported WIT adapter $context type $text');
}

({WitAdapterValueType? type, String? error}) _parseWitAdapterUsedValueType(
  String text,
  String context,
  _WitAdapterTypeContext typeContext, [
  Set<String>? visitingTypes,
]) {
  final used = typeContext.interface.useItemNamed(_witAdapterIdentifier(text));
  if (used == null) {
    return (type: null, error: null);
  }
  final resolved = _resolveWitAdapterUsedInterface(typeContext, used.target);
  if (resolved == null) {
    return (
      type: null,
      error:
          'unknown WIT adapter $context used type ${used.target.text}.'
          '${used.name}',
    );
  }
  final usedContext = typeContext.withInterface(
    resolved.document,
    resolved.interface,
  );
  final visiting = visitingTypes ?? <String>{};
  final typeKey = '${usedContext.visitPrefix}:use:${used.name}';
  if (!visiting.add(typeKey)) {
    return (
      type: null,
      error: 'unsupported recursive WIT adapter $context type $text',
    );
  }
  final parsed = _parseWitAdapterNamedValueType(
    used.name,
    '$context use ${used.target.text}.${used.name}',
    usedContext,
    visiting,
  );
  visiting.remove(typeKey);
  if (parsed.type == null || used.alias == used.name) {
    return parsed;
  }
  final type = parsed.type!;
  if (type.kind == WitAdapterValueKind.resource) {
    return (
      type: WitAdapterValueType.resource(
        text: text,
        resourceName: used.alias,
        resourceIdentity: type.resourceIdentity,
        isBorrowed: type.isBorrowedResource,
      ),
      error: null,
    );
  }
  return parsed;
}

({Object? identity, String? name, String? error}) _resolveWitAdapterResource(
  String resourceName,
  String context,
  _WitAdapterTypeContext typeContext, [
  Set<(Object, String)>? visiting,
]) {
  final name = _witAdapterIdentifier(resourceName);
  final resource = typeContext.interface.resourceNamed(name);
  if (resource != null) {
    return (
      identity: typeContext.resourceIdentity(resource),
      name: resource.name,
      error: null,
    );
  }
  final active = visiting ?? <(Object, String)>{};
  final key = (typeContext.interface, name);
  if (!active.add(key)) {
    return (
      identity: null,
      name: null,
      error:
          'unsupported recursive WIT adapter $context resource $resourceName',
    );
  }
  try {
    final alias = typeContext.interface.typeAliasNamed(name);
    if (alias != null) {
      // A handle alias (own/borrow<T>) is not a resource declaration. Resolve
      // alias targets as names, without using the generic value-type parser.
      return _resolveWitAdapterResource(
        alias.target,
        context,
        typeContext,
        active,
      );
    }
    final used = typeContext.interface.useItemNamed(name);
    if (used != null) {
      // A resolver may reparse a qualified interface on every call, so object
      // identity alone cannot detect a cycle across those resolutions.
      final qualifiedKey = used.target.isQualified
          ? (used.target.text, used.name)
          : null;
      if (qualifiedKey != null && !active.add(qualifiedKey)) {
        return (
          identity: null,
          name: null,
          error:
              'unsupported recursive WIT adapter $context resource $resourceName',
        );
      }
      try {
        final resolved = _resolveWitAdapterUsedInterface(
          typeContext,
          used.target,
        );
        if (resolved == null) {
          return (
            identity: null,
            name: null,
            error:
                'unknown WIT adapter $context used resource ${used.target.text}.'
                '${used.name}',
          );
        }
        final result = _resolveWitAdapterResource(
          used.name,
          context,
          typeContext.withInterface(resolved.document, resolved.interface),
          active,
        );
        return (
          identity: result.identity,
          name: used.alias == used.name ? result.name : used.alias,
          error: result.error,
        );
      } finally {
        if (qualifiedKey != null) active.remove(qualifiedKey);
      }
    }
    return (
      identity: null,
      name: null,
      error: 'unknown WIT adapter $context resource type $resourceName',
    );
  } finally {
    active.remove(key);
  }
}

({WitDocument document, WitInterface interface})?
_resolveWitAdapterUsedInterface(
  _WitAdapterTypeContext typeContext,
  WitTarget target,
) {
  if (target.isLocal) {
    final interface = typeContext.document.interfaceNamed(target.text);
    return interface == null
        ? null
        : (document: typeContext.document, interface: interface);
  }
  final resolved = typeContext.resolveTarget?.call(target.text);
  if (resolved == null) {
    return null;
  }
  final interface = resolved.document.interfaceNamed(resolved.memberName);
  return interface == null
      ? null
      : (document: resolved.document, interface: interface);
}

({WitAdapterValueType? type, String? error})
_parseWitAdapterAsyncElementValueType(
  String text,
  List<String> args,
  String context,
  _WitAdapterTypeContext typeContext, [
  Set<String>? visitingTypes,
]) {
  if (args.length != 1 || args.single.isEmpty) {
    return (type: null, error: 'unsupported WIT adapter $context type $text');
  }
  final element = _parseWitAdapterValueType(
    args.single,
    context,
    typeContext,
    visitingTypes,
  );
  if (element.error != null) {
    return (type: null, error: element.error);
  }
  if (_containsWitAdapterAsyncValueType(element.type!)) {
    return (
      type: null,
      error: 'unsupported nested async WIT adapter $context type $text',
    );
  }
  return element;
}

bool _containsWitAdapterAsyncValueType(WitAdapterValueType type) {
  switch (type.kind) {
    case WitAdapterValueKind.stream:
    case WitAdapterValueKind.future:
      return true;
    case WitAdapterValueKind.option:
    case WitAdapterValueKind.list:
      return _containsWitAdapterAsyncValueType(type.element!);
    case WitAdapterValueKind.map:
      return _containsWitAdapterAsyncValueType(type.key!) ||
          _containsWitAdapterAsyncValueType(type.value!);
    case WitAdapterValueKind.tuple:
      return type.elements.any(_containsWitAdapterAsyncValueType);
    case WitAdapterValueKind.record:
      return type.fields.any(
        (field) => _containsWitAdapterAsyncValueType(field.type),
      );
    case WitAdapterValueKind.variant:
      return type.cases.any((case_) {
        final caseType = case_.type;
        return caseType != null && _containsWitAdapterAsyncValueType(caseType);
      });
    case WitAdapterValueKind.result:
      final ok = type.ok;
      final error = type.error;
      return (ok != null && _containsWitAdapterAsyncValueType(ok)) ||
          (error != null && _containsWitAdapterAsyncValueType(error));
    case WitAdapterValueKind.primitive:
    case WitAdapterValueKind.flags:
    case WitAdapterValueKind.enumeration:
    case WitAdapterValueKind.resource:
      return false;
  }
}

({WitAdapterValueType? type, String? error}) _parseWitAdapterResourceValueType(
  String text,
  List<String> args,
  String context,
  _WitAdapterTypeContext typeContext, {
  required bool isBorrowed,
}) {
  if (args.length != 1 || args.single.isEmpty) {
    return (type: null, error: 'unsupported WIT adapter $context type $text');
  }
  final resolved = _resolveWitAdapterResource(
    args.single,
    context,
    typeContext,
  );
  if (resolved.error != null) {
    return (type: null, error: resolved.error);
  }
  return (
    type: WitAdapterValueType.resource(
      text: text,
      resourceName: resolved.name!,
      resourceIdentity: resolved.identity,
      isBorrowed: isBorrowed,
    ),
    error: null,
  );
}

({WitAdapterValueType? type, String? error}) _parseOptionalWitAdapterValueType(
  String text,
  String context,
  _WitAdapterTypeContext typeContext, [
  Set<String>? visitingTypes,
]) {
  if (text == '_' || text.isEmpty) {
    return (type: null, error: null);
  }
  return _parseWitAdapterValueType(text, context, typeContext, visitingTypes);
}

List<String>? _genericArgs(String name, String text) {
  final prefix = '$name<';
  if (!text.startsWith(prefix) || !text.endsWith('>')) {
    return null;
  }
  final close = _findMatchingAngle(text, name.length);
  if (close != text.length - 1) {
    return null;
  }
  final body = text.substring(prefix.length, close);
  return _splitWitTopLevel(body, ',');
}

int? _findMatchingAngle(String text, int openIndex) {
  var depth = 0;
  for (var i = openIndex; i < text.length; i++) {
    final code = text.codeUnitAt(i);
    if (code == 60) {
      depth++;
    } else if (code == 62) {
      depth--;
      if (depth == 0) {
        return i;
      }
    }
  }
  return null;
}

ComponentPrimitiveValueType? _witPrimitiveValueType(String text) {
  return switch (text) {
    'bool' => ComponentPrimitiveValueType.boolean,
    's8' => ComponentPrimitiveValueType.s8,
    'u8' => ComponentPrimitiveValueType.u8,
    's16' => ComponentPrimitiveValueType.s16,
    'u16' => ComponentPrimitiveValueType.u16,
    's32' => ComponentPrimitiveValueType.s32,
    'u32' => ComponentPrimitiveValueType.u32,
    's64' => ComponentPrimitiveValueType.s64,
    'u64' => ComponentPrimitiveValueType.u64,
    'float32' || 'f32' => ComponentPrimitiveValueType.f32,
    'float64' || 'f64' => ComponentPrimitiveValueType.f64,
    'char' => ComponentPrimitiveValueType.char,
    'string' => ComponentPrimitiveValueType.string,
    _ => null,
  };
}

int? _findMatchingParen(String text, int openIndex) {
  var depth = 0;
  for (var i = openIndex; i < text.length; i++) {
    final code = text.codeUnitAt(i);
    if (code == 40) {
      depth++;
    } else if (code == 41) {
      depth--;
      if (depth == 0) {
        return i;
      }
    }
  }
  return null;
}

List<String> _splitWitTopLevel(String text, String separator) {
  final parts = <String>[];
  var start = 0;
  var angleDepth = 0;
  var parenDepth = 0;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (char == '<') {
      angleDepth++;
    } else if (char == '>' && angleDepth > 0) {
      angleDepth--;
    } else if (char == '(') {
      parenDepth++;
    } else if (char == ')' && parenDepth > 0) {
      parenDepth--;
    } else if (char == separator && angleDepth == 0 && parenDepth == 0) {
      parts.add(text.substring(start, i));
      start = i + 1;
    }
  }
  parts.add(text.substring(start));
  return parts;
}

int? _findWitTopLevelSymbol(String text, String symbol) {
  var angleDepth = 0;
  var parenDepth = 0;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (char == '<') {
      angleDepth++;
    } else if (char == '>' && angleDepth > 0) {
      angleDepth--;
    } else if (char == '(') {
      parenDepth++;
    } else if (char == ')' && parenDepth > 0) {
      parenDepth--;
    } else if (char == symbol && angleDepth == 0 && parenDepth == 0) {
      return i;
    }
  }
  return null;
}

Map<String, WitAdapterOperation> _indexWitAdapterOperations(
  List<WitAdapterOperation> operations,
  WitWorldItemDirection direction,
) {
  final byName = <String, WitAdapterOperation>{};
  for (final operation in operations) {
    if (operation.direction != direction) {
      continue;
    }
    final existing = byName[operation.qualifiedName];
    if (existing != null) {
      throw StateError(
        'Duplicate WIT ${direction.name} adapter: ${operation.qualifiedName}.',
      );
    }
    byName[operation.qualifiedName] = operation;
  }
  return Map<String, WitAdapterOperation>.unmodifiable(byName);
}

Object? _validateWitAdapterValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  switch (type.kind) {
    case WitAdapterValueKind.primitive:
      return _validateWitAdapterPrimitiveValue(
        type.primitive!,
        type.text,
        value,
        path,
      );
    case WitAdapterValueKind.option:
      return _validateWitAdapterOptionValue(type, value, path);
    case WitAdapterValueKind.list:
      return _validateWitAdapterListValue(type, value, path);
    case WitAdapterValueKind.map:
      return _validateWitAdapterMapValue(type, value, path);
    case WitAdapterValueKind.stream:
      return _validateWitAdapterStreamValue(type, value, path);
    case WitAdapterValueKind.future:
      return _validateWitAdapterFutureValue(type, value, path);
    case WitAdapterValueKind.tuple:
      return _validateWitAdapterTupleValue(type, value, path);
    case WitAdapterValueKind.record:
      return _validateWitAdapterRecordValue(type, value, path);
    case WitAdapterValueKind.flags:
      return _validateWitAdapterFlagsValue(type, value, path);
    case WitAdapterValueKind.enumeration:
      return _validateWitAdapterEnumValue(type, value, path);
    case WitAdapterValueKind.variant:
      return _validateWitAdapterVariantValue(type, value, path);
    case WitAdapterValueKind.resource:
      return _validateWitAdapterResourceValue(type, value, path);
    case WitAdapterValueKind.result:
      return _validateWitAdapterResultValue(type, value, path);
  }
}

Object? _validateWitAdapterStreamValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  if (value is ComponentStream || value is ComponentReadableStream) {
    return value;
  }
  throw StateError('WIT adapter value $path does not match ${type.text}.');
}

Object? _validateWitAdapterFutureValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  if (value is ComponentFuture || value is ComponentReadableFuture) {
    return value;
  }
  throw StateError('WIT adapter value $path does not match ${type.text}.');
}

Object? _validateWitAdapterPrimitiveValue(
  ComponentPrimitiveValueType primitive,
  String text,
  Object? value,
  String path,
) {
  final directValue = _directPrimitiveValue(primitive, value);
  switch (primitive) {
    case ComponentPrimitiveValueType.boolean:
      if (directValue is bool) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.s8:
      if (_isIntInRange(directValue, -0x80, 0x7f)) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.u8:
      if (_isIntInRange(directValue, 0, 0xff)) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.s16:
      if (_isIntInRange(directValue, -0x8000, 0x7fff)) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.u16:
      if (_isIntInRange(directValue, 0, 0xffff)) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.s32:
      if (_isIntInRange(directValue, -0x80000000, 0x7fffffff)) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.u32:
      if (_isIntInRange(directValue, 0, 0xffffffff)) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.s64:
      if (_isBigIntInRange(directValue, _s64Min, _s64Max)) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.u64:
      if (_isBigIntInRange(directValue, BigInt.zero, _u64Max)) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.f32:
    case ComponentPrimitiveValueType.f64:
      if (directValue is num) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.char:
      if (singleComponentUnicodeScalar(directValue) != null) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.string:
      if (directValue is String) {
        return directValue;
      }
      break;
    case ComponentPrimitiveValueType.errorContext:
      break;
  }
  throw StateError('WIT adapter value $path does not match $text.');
}

Object? _directPrimitiveValue(
  ComponentPrimitiveValueType primitive,
  Object? value,
) {
  if (value is! ComponentValueData) {
    return value;
  }
  switch (primitive) {
    case ComponentPrimitiveValueType.boolean:
      return value.kind == ComponentValueDataKind.boolean
          ? value.boolean
          : null;
    case ComponentPrimitiveValueType.s8:
    case ComponentPrimitiveValueType.u8:
    case ComponentPrimitiveValueType.s16:
    case ComponentPrimitiveValueType.u16:
    case ComponentPrimitiveValueType.s32:
    case ComponentPrimitiveValueType.u32:
    case ComponentPrimitiveValueType.s64:
    case ComponentPrimitiveValueType.u64:
      return value.kind == ComponentValueDataKind.integer
          ? value.integer
          : null;
    case ComponentPrimitiveValueType.f32:
    case ComponentPrimitiveValueType.f64:
      return value.kind == ComponentValueDataKind.floatingPoint
          ? value.floatingPoint
          : null;
    case ComponentPrimitiveValueType.char:
    case ComponentPrimitiveValueType.string:
      return value.kind == ComponentValueDataKind.string ? value.string : null;
    case ComponentPrimitiveValueType.errorContext:
      return null;
  }
}

Object? _validateWitAdapterOptionValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.option) {
    throw StateError('WIT adapter value $path does not match ${type.text}.');
  }
  final isSome = _witOptionIsSome(value, path);
  final associated = value.payload;
  if (!isSome) {
    if (associated != null) {
      throw StateError('WIT adapter value $path.none does not take payload.');
    }
    return value;
  }
  if (associated == null) {
    throw StateError('WIT adapter value $path.some needs payload.');
  }
  _validateWitAdapterValue(type.element!, associated, '$path.some');
  return value;
}

Object? _validateWitAdapterListValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.list) {
    throw StateError('WIT adapter value $path does not match ${type.text}.');
  }
  final elementType = type.element!;
  final items = value.itemValues;
  for (var i = 0; i < items.length; i++) {
    _validateWitAdapterValue(elementType, items[i], '$path[$i]');
  }
  return value;
}

Object? _validateWitAdapterMapValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.map) {
    throw StateError('WIT adapter value $path does not match ${type.text}.');
  }
  final items = value.itemValues;
  for (var i = 0; i < items.length; i++) {
    final entry = items[i];
    if (entry is! ComponentValueData ||
        entry.kind != ComponentValueDataKind.tuple ||
        entry.itemValues.length != 2) {
      throw StateError('WIT adapter value $path[$i] needs a key/value tuple.');
    }
    _validateWitAdapterValue(type.key!, entry.itemValues[0], '$path[$i].key');
    _validateWitAdapterValue(
      type.value!,
      entry.itemValues[1],
      '$path[$i].value',
    );
  }
  return value;
}

Object? _validateWitAdapterTupleValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  final items = switch (value) {
    ComponentValueData(kind: ComponentValueDataKind.tuple) => value.itemValues,
    List<Object?>() => value,
    _ => null,
  };
  if (items == null) {
    throw StateError('WIT adapter value $path does not match ${type.text}.');
  }
  final elements = type.elements;
  if (items.length != elements.length) {
    throw StateError(
      'WIT adapter value $path expected ${elements.length} tuple fields, '
      'got ${items.length}.',
    );
  }
  for (var i = 0; i < elements.length; i++) {
    _validateWitAdapterValue(elements[i], items[i], '$path.$i');
  }
  return value;
}

Object? _validateWitAdapterRecordValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.record) {
    throw StateError('WIT adapter value $path does not match ${type.text}.');
  }
  final fields = type.fields;
  final items = value.itemValues;
  if (items.length != fields.length) {
    throw StateError(
      'WIT adapter value $path expected ${fields.length} record fields, '
      'got ${items.length}.',
    );
  }
  for (var i = 0; i < fields.length; i++) {
    final field = fields[i];
    _validateWitAdapterValue(field.type, items[i], '$path.${field.name}');
  }
  return value;
}

Object? _validateWitAdapterFlagsValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.flags) {
    throw StateError('WIT adapter value $path does not match ${type.text}.');
  }
  final seen = <String>{};
  for (final label in value.labels) {
    if (!seen.add(label)) {
      throw StateError('WIT adapter value $path has duplicate flag $label.');
    }
    if (!type.labels.contains(label)) {
      throw StateError('WIT adapter value $path has unknown flag $label.');
    }
  }
  return value;
}

Object? _validateWitAdapterEnumValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.enumeration) {
    throw StateError('WIT adapter value $path does not match ${type.text}.');
  }
  _witCaseIndex(type.labels, value, path, 'enum');
  return value;
}

Object? _validateWitAdapterVariantValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.variant) {
    throw StateError('WIT adapter value $path does not match ${type.text}.');
  }
  final labels = [for (final case_ in type.cases) case_.name];
  final index = _witCaseIndex(labels, value, path, 'variant');
  final case_ = type.cases[index];
  final associated = value.payload;
  final payloadType = case_.type;
  if (payloadType == null) {
    if (associated != null) {
      throw StateError(
        'WIT adapter value $path.${case_.name} does not take payload.',
      );
    }
    return value;
  }
  if (associated == null) {
    throw StateError('WIT adapter value $path.${case_.name} needs payload.');
  }
  _validateWitAdapterValue(payloadType, associated, '$path.${case_.name}');
  return value;
}

Object? _validateWitAdapterResultValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.result) {
    throw StateError('WIT adapter value $path does not match ${type.text}.');
  }
  final isOk = _witResultIsOk(value, path);
  final payloadType = isOk ? type.ok : type.error;
  final label = isOk ? 'ok' : 'error';
  final associated = value.payload;
  if (payloadType == null) {
    if (associated != null) {
      throw StateError('WIT adapter value $path.$label does not take payload.');
    }
    return value;
  }
  if (associated == null) {
    throw StateError('WIT adapter value $path.$label needs payload.');
  }
  _validateWitAdapterValue(payloadType, associated, '$path.$label');
  return value;
}

Object? _validateWitAdapterResourceValue(
  WitAdapterValueType type,
  Object? value,
  String path,
) {
  return _validateWitAdapterPrimitiveValue(
    ComponentPrimitiveValueType.u32,
    type.text,
    value,
    path,
  );
}

int _witCaseIndex(
  List<String> labels,
  ComponentValueData value,
  String path,
  String kind,
) {
  int? selected;
  void select(int next, String source) {
    if (selected != null && selected != next) {
      throw StateError(
        'WIT adapter value $path has conflicting $kind $source.',
      );
    }
    selected = next;
  }

  final index = value.index;
  if (index != null) {
    if (index < 0 || index >= labels.length) {
      throw StateError(
        'WIT adapter value $path has invalid $kind index $index.',
      );
    }
    select(index, 'index');
  }
  final label = value.label;
  if (label != null) {
    final labelIndex = labels.indexOf(label);
    if (labelIndex < 0) {
      throw StateError(
        'WIT adapter value $path has invalid $kind label $label.',
      );
    }
    select(labelIndex, 'label');
  }
  final result = selected;
  if (result == null) {
    throw StateError('WIT adapter value $path needs a $kind case.');
  }
  return result;
}

bool _witOptionIsSome(ComponentValueData value, String path) {
  bool? selected;
  void select(bool next, String source) {
    if (selected != null && selected != next) {
      throw StateError(
        'WIT adapter value $path has conflicting option $source.',
      );
    }
    selected = next;
  }

  final isSome = value.isSome;
  if (isSome != null) {
    select(isSome, 'isSome');
  }
  final index = value.index;
  if (index != null) {
    if (index == 0) {
      select(false, 'index');
    } else if (index == 1) {
      select(true, 'index');
    } else {
      throw StateError(
        'WIT adapter value $path has invalid option index $index.',
      );
    }
  }
  final label = value.label;
  if (label != null) {
    if (label == 'none') {
      select(false, 'label');
    } else if (label == 'some') {
      select(true, 'label');
    } else {
      throw StateError(
        'WIT adapter value $path has invalid option label $label.',
      );
    }
  }
  final result = selected;
  if (result == null) {
    throw StateError('WIT adapter value $path needs an option case.');
  }
  return result;
}

bool _witResultIsOk(ComponentValueData value, String path) {
  bool? selected;
  void select(bool next, String source) {
    if (selected != null && selected != next) {
      throw StateError(
        'WIT adapter value $path has conflicting result $source.',
      );
    }
    selected = next;
  }

  final isOk = value.isOk;
  if (isOk != null) {
    select(isOk, 'isOk');
  }
  final index = value.index;
  if (index != null) {
    if (index == 0) {
      select(true, 'index');
    } else if (index == 1) {
      select(false, 'index');
    } else {
      throw StateError(
        'WIT adapter value $path has invalid result index $index.',
      );
    }
  }
  final label = value.label;
  if (label != null) {
    if (label == 'ok') {
      select(true, 'label');
    } else if (label == 'error') {
      select(false, 'label');
    } else {
      throw StateError(
        'WIT adapter value $path has invalid result label $label.',
      );
    }
  }
  final result = selected;
  if (result == null) {
    throw StateError('WIT adapter value $path needs a result case.');
  }
  return result;
}

bool _isIntInRange(Object? value, int min, int max) {
  return value is int && value >= min && value <= max;
}

bool _isBigIntInRange(Object? value, BigInt min, BigInt max) {
  final integer = switch (value) {
    int() => BigInt.from(value),
    BigInt() => value,
    _ => null,
  };
  return integer != null && integer >= min && integer <= max;
}

final BigInt _s64Min = -(BigInt.one << 63);
final BigInt _s64Max = (BigInt.one << 63) - BigInt.one;
final BigInt _u64Max = (BigInt.one << 64) - BigInt.one;
