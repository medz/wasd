import '../../component/model.dart';
import '../../component/adapter_host.dart';
import '../../component/adapter_plan.dart';
import '../../component/async_host.dart';
import '../../component/canonical_host.dart';
import '../../component/host.dart';
import '../../component/resource_host.dart';
import '../../component/resource_table.dart';
import 'standard_wit.dart';
import '../../component/wit_adapter.dart';
import '../../component/wit_document.dart';

/// Resolves the single handle namespace shared by all injected capabilities.
ComponentHost resolveComponentHost(
  ComponentHost? host,
  int? maxHandles,
  Map<String, ComponentResourceTable> tables,
) {
  final table = host?.table ?? tables.values.firstOrNull;
  if (table == null) {
    return ComponentHost(table: ComponentResourceTable(maxHandles: maxHandles));
  }
  for (final entry in tables.entries) {
    if (!identical(entry.value, table)) {
      throw ArgumentError.value(
        entry.value,
        entry.key,
        'must share the same component resource table',
      );
    }
  }
  if (maxHandles != null && maxHandles != table.maxHandles) {
    throw ArgumentError.value(
      maxHandles,
      'maxHandles',
      'must match the supplied component resource table',
    );
  }
  return host ?? ComponentHost(table: table);
}

/// Shared binding and WIT resolution for Preview2 and Preview3 hosts.
abstract base class WASIComponentHost {
  /// Associates the component runtime with a fixed WASI profile.
  WASIComponentHost(this.profile, this.componentHost);

  /// Host callbacks keyed by the fully qualified interface and function.
  Map<String, WitAdapterCallback> get standardImports;

  /// Releases host-owned resources. Injected capabilities remain caller-owned.
  void close({bool force = false});

  /// Version profile enforced by this facade.
  final WASIComponentProfile profile;

  /// Shared component host.
  final ComponentHost componentHost;

  /// Prepares [component] against the selected WASI version and host support.
  WASIBindingPlan prepareComponent(
    Component component, {
    bool validate = true,
  }) {
    final componentPlan = componentHost.prepareComponent(
      component,
      validate: validate,
    );
    final versionErrors = componentPlan.validationErrors.isEmpty
        ? _versionSupportErrors(profile, component.canonicalDefinitions)
        : const <WASIProfileError>[];
    return WASIBindingPlan._(
      componentPlan: componentPlan,
      versionErrors: versionErrors,
    );
  }

  /// Prepares and binds canonical `lift`/`lower` adapter operations.
  ComponentCanonicalAdapterProgram bindAdapters(
    Component component, {
    bool validate = true,
    Map<int, ComponentCanonicalAdapterCallback> coreFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
    Map<int, ComponentCanonicalAdapterCallback> componentFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
  }) {
    return prepareComponent(component, validate: validate).bindAdapters(
      coreFunctions: coreFunctions,
      componentFunctions: componentFunctions,
    );
  }

  /// Prepares and binds [component].
  ComponentHostBinding bindComponent(
    Component component, {
    bool validate = true,
    Map<int, ComponentCanonicalAdapterCallback> coreFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
    Map<int, ComponentCanonicalAdapterCallback> componentFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
    String Function(ComponentResourceBinding binding)? resourceName,
    void Function(ComponentResourceBinding binding, Object resource)?
    onResourceDrop,
    String Function(ComponentAsyncValueBinding binding)? asyncValueName,
    int? Function(ComponentAsyncValueBinding binding)?
    maxBufferedElementsForStream,
    void Function(ComponentAsyncValueBinding binding)? onAsyncValueDrop,
  }) {
    return prepareComponent(component, validate: validate).bind(
      coreFunctions: coreFunctions,
      componentFunctions: componentFunctions,
      resourceName: resourceName,
      onResourceDrop: onResourceDrop,
      asyncValueName: asyncValueName,
      maxBufferedElementsForStream: maxBufferedElementsForStream,
      onAsyncValueDrop: onAsyncValueDrop,
    );
  }

  /// Prepares a WIT world against this WASI version profile.
  WASIWitWorldPlan prepareWitWorld(
    WitDocument document, {
    String? worldName,
    Set<String> features = const {},
  }) {
    validateWASIComponentStandardWitFeatures(features);
    final world = _selectWitWorld(document, worldName);
    final errors = _witWorldVersionErrors(profile, document, world).toList();
    List<WitFunctionBinding> functions;
    List<WitInterfaceBinding> interfaces;
    try {
      final expansion = witWorldBindings(
        document,
        world,
        resolveTarget: (target) =>
            resolveWASIComponentStandardWitTarget(target, features: features),
      );
      functions = expansion.functions;
      interfaces = expansion.interfaces;
      // Preflight diagnostics keep their existing shape. When they pass,
      // dependencies must pass the same profile checks as explicit imports.
      if (errors.isEmpty && !_profileSupportsPreview3Async(profile)) {
        for (final binding in interfaces) {
          final target = binding.item.target;
          if (target.isQualified && _requiresPreview3WitTarget(target.text)) {
            errors.add(
              WASIWitWorldError(
                profile: profile,
                item: binding.item,
                targetName: target.text,
                reason: '${profile.label} cannot ingest WASI 0.3 WIT target.',
              ),
            );
            continue;
          }
          for (final function in binding.interface.functions) {
            if (!function.usesPreview3AsyncFeatures) continue;
            errors.add(
              WASIWitWorldError(
                profile: profile,
                item: binding.item,
                function: function,
                targetName: '${binding.interfaceName}.${function.name}',
                reason:
                    '${profile.label} does not include Preview3 async WIT '
                    'functions, streams, or futures.',
              ),
            );
          }
        }
      }
      for (final error in expansion.dependencyErrors) {
        errors.add(
          WASIWitWorldError(
            profile: profile,
            item: error.item,
            targetName: error.target,
            reason: error.reason,
          ),
        );
      }
    } on WitTargetResolutionException catch (error) {
      final item = _witWorldItemForTarget(document, world, error.target);
      if (item == null) {
        rethrow;
      }
      errors.add(
        WASIWitWorldError(
          profile: profile,
          item: item,
          targetName: error.target,
          reason: 'Unable to resolve qualified WIT target: ${error.reason}.',
        ),
      );
      functions = const <WitFunctionBinding>[];
      interfaces = const <WitInterfaceBinding>[];
    }
    return WASIWitWorldPlan._(
      profile: profile,
      document: document,
      world: world,
      versionErrors: errors,
      functions: functions,
      interfaces: interfaces,
    );
  }

  /// Binds the world's standard imports, with exact overrides from [imports].
  ///
  /// Supply [features] for optional contracts such as the Preview2
  /// informational outbound responses extension.
  WitAdapterProgram bindWitWorld(
    WitDocument document, {
    String? worldName,
    Set<String> features = const {},
    Map<String, WitAdapterCallback> imports =
        const <String, WitAdapterCallback>{},
    Map<String, WitAdapterCallback> exports =
        const <String, WitAdapterCallback>{},
  }) {
    return prepareWitWorld(
      document,
      worldName: worldName,
      features: features,
    ).bindAdapters(
      imports: {
        ...normalizeWitCallbacks(standardImports),
        ...normalizeWitCallbacks(imports),
      },
      exports: exports,
    );
  }
}

WitWorldItem? _witWorldItemForTarget(
  WitDocument document,
  WitWorld world,
  String target, [
  Set<String>? visiting,
]) {
  final active = visiting ?? <String>{};
  final visitKey = '${document.package?.text ?? '<local>'}#${world.name}';
  if (!active.add(visitKey)) {
    return null;
  }
  for (final item in world.items) {
    if (item.target.text == target) {
      return item;
    }
    if (item.direction != WitWorldItemDirection.include ||
        item.target.isQualified) {
      continue;
    }
    final included = document.worldNamed(item.target.text);
    if (included == null) {
      continue;
    }
    final nested = _witWorldItemForTarget(document, included, target, active);
    if (nested != null) {
      return nested;
    }
  }
  return null;
}

/// Component canonical operation profile for one WASI version.
enum WASIComponentProfile {
  /// Preview2 profile for synchronous component-model host work.
  preview2(
    label: 'WASI 0.2 / Preview2',
    canonicalAreas: <ComponentCanonicalCapabilityArea>{
      ComponentCanonicalCapabilityArea.adapterGeneration,
      ComponentCanonicalCapabilityArea.resource,
      ComponentCanonicalCapabilityArea.errorContext,
    },
  ),

  /// Preview3 profile including Component Model async canonical areas.
  preview3(
    label: 'WASI 0.3 / Preview3',
    canonicalAreas: <ComponentCanonicalCapabilityArea>{
      ComponentCanonicalCapabilityArea.adapterGeneration,
      ComponentCanonicalCapabilityArea.resource,
      ComponentCanonicalCapabilityArea.asyncValue,
      ComponentCanonicalCapabilityArea.waitable,
      ComponentCanonicalCapabilityArea.subtask,
      ComponentCanonicalCapabilityArea.task,
      ComponentCanonicalCapabilityArea.context,
      ComponentCanonicalCapabilityArea.threadIdentity,
      ComponentCanonicalCapabilityArea.threadScheduling,
      ComponentCanonicalCapabilityArea.errorContext,
    },
  );

  const WASIComponentProfile({
    required this.label,
    required this.canonicalAreas,
  });

  /// Human-readable version label.
  final String label;

  /// Canonical operation areas that belong to this version profile.
  final Set<ComponentCanonicalCapabilityArea> canonicalAreas;

  /// Whether [capability] is part of this version profile.
  bool includesCapability(ComponentCanonicalKindCapability capability) {
    return canonicalAreas.contains(capability.area);
  }
}

/// Prepared versioned component binding report.
final class WASIBindingPlan {
  const WASIBindingPlan._({
    required this.componentPlan,
    required this.versionErrors,
  });

  /// Underlying component-host binding plan.
  final ComponentHostBindingPlan componentPlan;

  /// Canonical definitions outside this host's WASI version profile.
  final List<WASIProfileError> versionErrors;

  /// Component validation errors that must be fixed before binding.
  List<ComponentValidationError> get validationErrors =>
      componentPlan.validationErrors;

  /// Unsupported canonical definitions that are inside the version profile but
  /// not implemented by this host yet.
  List<ComponentCanonicalHostUnsupportedDefinition>
  get unsupportedDefinitions => componentPlan.unsupportedDefinitions;

  /// Host-specific binding gaps that must be wired before binding.
  List<ComponentHostBindingError> get bindingErrors =>
      componentPlan.bindingErrors;

  /// Canonical adapter resource-handle uses captured before host binding.
  List<ComponentResourceUse> get resourceUses => componentPlan.resourceUses;

  /// Canonical `lift`/`lower` adapter plans captured before host binding.
  List<ComponentCanonicalAdapterPlan> get adapterPlans =>
      componentPlan.adapterPlans;

  /// Whether [bind] can build a component host binding without throwing.
  bool get canBind => versionErrors.isEmpty && componentPlan.canBind;

  /// Whether [bind] can build when executable adapter callbacks are supplied.
  bool get canBindWithAdapters =>
      versionErrors.isEmpty && componentPlan.canBindWithAdapters;

  /// Binds direct primitive canonical `lift`/`lower` adapter operations.
  ComponentCanonicalAdapterProgram bindAdapters({
    Map<int, ComponentCanonicalAdapterCallback> coreFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
    Map<int, ComponentCanonicalAdapterCallback> componentFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
  }) {
    if (versionErrors.isNotEmpty) {
      throw WASIProfileException(versionErrors);
    }
    return componentPlan.bindAdapters(
      coreFunctions: coreFunctions,
      componentFunctions: componentFunctions,
    );
  }

  /// Defines component resources/async values and binds the canonical program.
  ComponentHostBinding bind({
    Map<int, ComponentCanonicalAdapterCallback> coreFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
    Map<int, ComponentCanonicalAdapterCallback> componentFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
    String Function(ComponentResourceBinding binding)? resourceName,
    void Function(ComponentResourceBinding binding, Object resource)?
    onResourceDrop,
    String Function(ComponentAsyncValueBinding binding)? asyncValueName,
    int? Function(ComponentAsyncValueBinding binding)?
    maxBufferedElementsForStream,
    void Function(ComponentAsyncValueBinding binding)? onAsyncValueDrop,
  }) {
    if (versionErrors.isNotEmpty) {
      throw WASIProfileException(versionErrors);
    }
    return componentPlan.bind(
      coreFunctions: coreFunctions,
      componentFunctions: componentFunctions,
      resourceName: resourceName,
      onResourceDrop: onResourceDrop,
      asyncValueName: asyncValueName,
      maxBufferedElementsForStream: maxBufferedElementsForStream,
      onAsyncValueDrop: onAsyncValueDrop,
    );
  }
}

/// A canonical definition that is outside a WASI version profile.
final class WASIProfileError {
  /// Creates a version support error.
  const WASIProfileError({
    required this.canonicalIndex,
    required this.definition,
    required this.profile,
    required this.capability,
  });

  /// Canonical definition index in the decoded component.
  final int canonicalIndex;

  /// Canonical definition outside [profile].
  final ComponentCanonicalDefinition definition;

  /// Version profile that rejected [definition].
  final WASIComponentProfile profile;

  /// Canonical capability required by [definition].
  final ComponentCanonicalKindCapability capability;

  /// Canonical kind that cannot be used with [profile].
  ComponentCanonicalKind get kind => definition.kind;

  /// Human-readable rejection reason.
  String get reason =>
      '${profile.label} does not include ${capability.area.name} canonical operations.';

  @override
  String toString() {
    return 'canonical[$canonicalIndex].${definition.kind.name}: $reason';
  }
}

/// Prepared WIT world ingestion report for one WASI version profile.
final class WASIWitWorldPlan {
  WASIWitWorldPlan._({
    required this.profile,
    required this.document,
    required this.world,
    required List<WASIWitWorldError> versionErrors,
    required List<WitFunctionBinding> functions,
    required List<WitInterfaceBinding> interfaces,
  }) : versionErrors = List<WASIWitWorldError>.unmodifiable(versionErrors),
       functions = List<WitFunctionBinding>.unmodifiable(functions),
       interfaces = List<WitInterfaceBinding>.unmodifiable(interfaces),
       bindingErrors = witAdapterBindingErrors(functions);

  /// Version profile used for WIT world ingestion.
  final WASIComponentProfile profile;

  /// Parsed WIT document.
  final WitDocument document;

  /// Selected world boundary.
  final WitWorld world;

  /// Version-specific WIT ingestion errors.
  final List<WASIWitWorldError> versionErrors;

  /// Direct world items preserved in declaration order.
  List<WitWorldItem> get items => world.items;

  /// Elaborated import/export interfaces, including empty and resource-only
  /// interfaces and implicit dependencies that are absent from [items].
  final List<WitInterfaceBinding> interfaces;

  /// Whether this WIT world can enter adapter binding for [profile].
  bool get canIngest => versionErrors.isEmpty;

  /// Local WIT functions expanded from imports, exports, and local includes.
  final List<WitFunctionBinding> functions;

  /// Binding errors for WIT functions inside this version profile.
  final List<WitAdapterBindingError> bindingErrors;

  /// Whether this WIT world can bind executable synchronous adapters.
  bool get canBindAdapters => canIngest && bindingErrors.isEmpty;

  /// Binds local WIT interface functions to executable adapter callbacks.
  WitAdapterProgram bindAdapters({
    Map<String, WitAdapterCallback> imports =
        const <String, WitAdapterCallback>{},
    Map<String, WitAdapterCallback> exports =
        const <String, WitAdapterCallback>{},
  }) {
    if (versionErrors.isNotEmpty) {
      throw WASIWitWorldUnsupportedException(versionErrors);
    }
    final errors = bindingErrors;
    if (errors.isNotEmpty) {
      throw WitAdapterBindingException(errors);
    }
    return WitAdapterProgram.bind(
      functions,
      imports: imports,
      exports: exports,
    );
  }
}

/// WIT world item or function rejected by a WASI version profile.
final class WASIWitWorldError {
  /// Creates a WIT world version-profile error.
  const WASIWitWorldError({
    required this.profile,
    required this.item,
    required this.targetName,
    required this.reason,
    this.function,
  });

  /// Version profile that rejected the WIT boundary.
  final WASIComponentProfile profile;

  /// World item that introduced the rejected boundary.
  final WitWorldItem item;

  /// Human-readable target path, such as `run.run`.
  final String targetName;

  /// Optional function boundary when a local interface function was rejected.
  final WitFunction? function;

  /// Human-readable rejection reason.
  final String reason;

  @override
  String toString() => '$targetName: $reason';
}

/// Thrown when WIT world ingestion fails the selected WASI version profile.
final class WASIWitWorldUnsupportedException implements Exception {
  /// Creates an exception from WIT version [errors].
  WASIWitWorldUnsupportedException(Iterable<WASIWitWorldError> errors)
    : errors = List<WASIWitWorldError>.unmodifiable(errors);

  /// WIT version errors that blocked adapter binding.
  final List<WASIWitWorldError> errors;

  @override
  String toString() {
    final buffer = StringBuffer(
      'WASI component version profile cannot bind WIT world',
    );
    for (final error in errors) {
      buffer
        ..write('\n')
        ..write(error);
    }
    return buffer.toString();
  }
}

/// Thrown when a component uses canonical operations outside a WASI profile.
final class WASIProfileException implements Exception {
  /// Creates an exception from version support [errors].
  WASIProfileException(Iterable<WASIProfileError> errors)
    : errors = List<WASIProfileError>.unmodifiable(errors);

  /// Version support errors that blocked binding.
  final List<WASIProfileError> errors;

  @override
  String toString() {
    final buffer = StringBuffer(
      'WASI component version profile cannot bind component',
    );
    for (final error in errors) {
      buffer
        ..write('\n')
        ..write(error);
    }
    return buffer.toString();
  }
}

List<WASIProfileError> _versionSupportErrors(
  WASIComponentProfile profile,
  List<ComponentCanonicalDefinition> definitions,
) {
  final errors = <WASIProfileError>[];
  for (var index = 0; index < definitions.length; index++) {
    final definition = definitions[index];
    final capability = definition.kind.capability;
    final preview3Capability = _preview3CanonicalCapability(definition);
    if (preview3Capability != null &&
        !profile.includesCapability(preview3Capability)) {
      errors.add(
        WASIProfileError(
          canonicalIndex: index,
          definition: definition,
          profile: profile,
          capability: preview3Capability,
        ),
      );
      continue;
    }
    if (!profile.includesCapability(capability)) {
      errors.add(
        WASIProfileError(
          canonicalIndex: index,
          definition: definition,
          profile: profile,
          capability: capability,
        ),
      );
    }
  }
  return List<WASIProfileError>.unmodifiable(errors);
}

ComponentCanonicalKindCapability? _preview3CanonicalCapability(
  ComponentCanonicalDefinition definition,
) {
  return switch (definition.kind) {
    ComponentCanonicalKind.lift || ComponentCanonicalKind.lower
        when _hasCanonicalAsyncOption(definition) =>
      ComponentCanonicalKindCapability(
        kind: definition.kind,
        area: ComponentCanonicalCapabilityArea.asyncValue,
      ),
    _ => null,
  };
}

bool _hasCanonicalAsyncOption(ComponentCanonicalDefinition definition) {
  return definition.options.any(
    (option) => option.kind == ComponentCanonicalOptionKind.async,
  );
}

WitWorld _selectWitWorld(WitDocument document, String? worldName) {
  if (worldName != null) {
    final world = document.worldNamed(worldName);
    if (world == null) {
      throw StateError("WIT document does not declare world '$worldName'.");
    }
    return world;
  }
  if (document.worlds.length != 1) {
    throw StateError(
      'WIT document must declare exactly one world or pass worldName; found '
      '${document.worlds.length}.',
    );
  }
  return document.worlds.single;
}

List<WASIWitWorldError> _witWorldVersionErrors(
  WASIComponentProfile profile,
  WitDocument document,
  WitWorld world, [
  Set<WitWorld>? visiting,
]) {
  final active = visiting ?? <WitWorld>{};
  if (!active.add(world)) return const [];
  final errors = <WASIWitWorldError>[];
  for (final item in world.items) {
    final target = item.target;
    if (target.isQualified) {
      if (_requiresPreview3WitTarget(target.text) &&
          !_profileSupportsPreview3Async(profile)) {
        errors.add(
          WASIWitWorldError(
            profile: profile,
            item: item,
            targetName: target.text,
            reason: '${profile.label} cannot ingest WASI 0.3 WIT target.',
          ),
        );
      }
      continue;
    }
    if (item.direction == WitWorldItemDirection.include) {
      final included = document.worldNamed(target.text);
      if (included != null) {
        errors.addAll(
          _witWorldVersionErrors(profile, document, included, active),
        );
      }
      continue;
    }
    final interface = document.interfaceNamed(target.text);
    if (interface == null) {
      continue;
    }
    for (final function in interface.functions) {
      if (!function.usesPreview3AsyncFeatures) {
        continue;
      }
      if (_profileSupportsPreview3Async(profile)) {
        continue;
      }
      errors.add(
        WASIWitWorldError(
          profile: profile,
          item: item,
          function: function,
          targetName: '${interface.name}.${function.name}',
          reason:
              '${profile.label} does not include Preview3 async WIT '
              'functions, streams, or futures.',
        ),
      );
    }
  }
  active.remove(world);
  return List<WASIWitWorldError>.unmodifiable(errors);
}

bool _profileSupportsPreview3Async(WASIComponentProfile profile) {
  return profile.canonicalAreas.contains(
    ComponentCanonicalCapabilityArea.asyncValue,
  );
}

bool _requiresPreview3WitTarget(String target) {
  return target.contains('@0.3');
}
