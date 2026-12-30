import 'model.dart';
import 'adapter_host.dart';
import 'adapter_plan.dart';
import 'async_host.dart';
import 'backpressure.dart';
import 'canonical_host.dart';
import 'resource_host.dart';
import 'resource_table.dart';

/// Component host adapter over shared component primitives.
///
/// This adapter coordinates decoded component validation, resource type
/// binding, and canonical builtin binding.
final class ComponentHost {
  /// Creates a host with a caller-supplied resource budget or a new table.
  ComponentHost({ComponentResourceTable? table})
    : _canonicalHost = ComponentCanonicalHost(table: table);

  final ComponentCanonicalHost _canonicalHost;

  /// Controls admission of asynchronous guest tasks.
  ComponentBackpressure get backpressure =>
      _canonicalHost.asyncHost.backpressure;

  /// Shared resource table used by all component hosts.
  ComponentResourceTable get table => _canonicalHost.table;

  /// Prepares a decoded component for host binding without side effects.
  ComponentHostBindingPlan prepareComponent(
    Component component, {
    bool validate = true,
  }) {
    final canonicalPlan = _canonicalHost.prepareComponent(
      component,
      validate: validate,
    );
    if (canonicalPlan.validationErrors.isNotEmpty) {
      return ComponentHostBindingPlan._(
        host: this,
        canonicalPlan: canonicalPlan,
        resourceBindings: const [],
        resourceUses: const [],
        adapterPlans: const [],
        asyncValueBindings: const [],
        bindingErrors: const [],
      );
    }
    final resources = _canonicalHost.resourceHost;
    final resourceBindings = resources.componentResourceBindings(component);
    final resourceUses = resources.componentCanonicalResourceUses(
      component,
      resourceBindings: resourceBindings,
    );
    final adapterPlans = componentCanonicalAdapterPlans(
      component,
      resourceUses: resourceUses,
    );
    final asyncValueBindings = _canonicalHost.asyncHost
        .componentAsyncValueBindings(component);
    final bindingErrors = _componentHostBindingErrors(
      canonicalPlan.canonicalDefinitions,
      adapterPlans,
      asyncValueBindings,
    );
    return ComponentHostBindingPlan._(
      host: this,
      canonicalPlan: canonicalPlan,
      resourceBindings: resourceBindings,
      resourceUses: resourceUses,
      adapterPlans: adapterPlans,
      asyncValueBindings: asyncValueBindings,
      bindingErrors: bindingErrors,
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
}

/// The executor owns canonical scheduler access.
extension ComponentHostExecution on ComponentHost {
  /// Canonical builtins for this instance.
  ComponentCanonicalHost get canonicalHost => _canonicalHost;
}

/// Prepared component host binding report.
final class ComponentHostBindingPlan {
  ComponentHostBindingPlan._({
    required ComponentHost host,
    required ComponentCanonicalBindingPlan canonicalPlan,
    required this.resourceBindings,
    required this.resourceUses,
    required this.adapterPlans,
    required this.asyncValueBindings,
    required this.bindingErrors,
  }) : _host = host,
       _canonicalPlan = canonicalPlan;

  final ComponentHost _host;
  bool _isBound = false;
  ComponentAsyncValueBindingSet? _instanceAsyncBindings;
  ComponentAsyncEndpointBindings? _runtimeEndpointBindings;
  ComponentAsyncEndpointBindings Function(ComponentAsyncEndpointBindings)?
  _runtimeBindings;

  final ComponentCanonicalBindingPlan _canonicalPlan;

  /// Component resource bindings captured before host binding.
  final List<ComponentResourceBinding> resourceBindings;

  /// Canonical adapter resource-handle uses captured before host binding.
  final List<ComponentResourceUse> resourceUses;

  /// Canonical `lift`/`lower` adapter plans captured before host binding.
  final List<ComponentCanonicalAdapterPlan> adapterPlans;

  /// Component async stream/future bindings captured before host binding.
  final List<ComponentAsyncValueBinding> asyncValueBindings;

  /// Host-specific binding gaps that must be wired before binding.
  final List<ComponentHostBindingError> bindingErrors;

  /// Component validation errors that must be fixed before binding.
  List<ComponentValidationError> get validationErrors =>
      _canonicalPlan.validationErrors;

  /// Unsupported canonical definitions that this host cannot bind.
  List<ComponentCanonicalHostUnsupportedDefinition>
  get unsupportedDefinitions => _canonicalPlan.unsupportedDefinitions;

  /// Whether [bind] can build a component host binding without throwing.
  bool get canBind => _canonicalPlan.canBind && bindingErrors.isEmpty;

  /// Whether [bind] can build when executable adapter callbacks are supplied.
  bool get canBindWithAdapters =>
      validationErrors.isEmpty &&
      unsupportedDefinitions.isEmpty &&
      bindingErrors.isEmpty;

  /// Binds direct primitive canonical `lift`/`lower` adapter operations.
  ComponentCanonicalAdapterProgram bindAdapters({
    Map<int, ComponentCanonicalAdapterCallback> coreFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
    Map<int, ComponentCanonicalAdapterCallback> componentFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
  }) {
    if (validationErrors.isNotEmpty) {
      throw ComponentCanonicalHostValidationException(validationErrors);
    }
    return _host._canonicalHost.adapterHost.bindCanonicalAdapterPlans(
      adapterPlans,
      asyncValueBindingSet: _instanceAsyncBindings,
      endpointBindings: _runtimeEndpointBindings,
      coreFunctions: coreFunctions,
      componentFunctions: componentFunctions,
    );
  }

  /// Defines component resources and binds the canonical builtin program.
  ///
  /// [instanceLocalAsyncValues] keeps decoded async type indexes private to
  /// this binding. The default retains the host's explicit low-level registry.
  ComponentHostBinding bind({
    bool instanceLocalAsyncValues = false,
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
    if (validationErrors.isNotEmpty) {
      throw ComponentCanonicalHostValidationException(validationErrors);
    }
    if (unsupportedDefinitions.isNotEmpty) {
      throw ComponentCanonicalHostUnsupportedException(unsupportedDefinitions);
    }
    if (bindingErrors.isNotEmpty) {
      throw ComponentHostBindingException(bindingErrors);
    }
    if (_isBound) {
      throw StateError('Component host binding plan was already bound.');
    }
    _isBound = true;
    final asyncHost = _host._canonicalHost.asyncHost;
    if (instanceLocalAsyncValues && asyncValueBindings.isNotEmpty) {
      _host._canonicalHost.adapterHost.checkAdapterCallbacks(
        adapterPlans,
        coreFunctions: coreFunctions,
        componentFunctions: componentFunctions,
      );
    }
    final asyncValueBindingSet =
        instanceLocalAsyncValues && asyncValueBindings.isNotEmpty
        ? asyncHost.createAsyncValueBindingSet<Object?>(
            asyncValueBindings,
            nameForBinding: asyncValueName,
            maxBufferedElementsForStream: maxBufferedElementsForStream,
            onDrop: onAsyncValueDrop,
          )
        : null;
    final endpointBindings = _runtimeBindings?.call(
      asyncValueBindingSet ?? asyncHost,
    );
    final adapterProgram = _host._canonicalHost.adapterHost
        .bindCanonicalAdapterPlans(
          adapterPlans,
          asyncValueBindingSet: asyncValueBindingSet,
          endpointBindings: endpointBindings,
          coreFunctions: coreFunctions,
          componentFunctions: componentFunctions,
        );
    if (!instanceLocalAsyncValues) {
      asyncHost.checkAsyncValueBindingsAvailable(asyncValueBindings);
    }
    final resourceBindingSet = _host._canonicalHost.resourceHost
        .createResourceBindingSet<Object>(
          resourceBindings,
          nameForBinding: resourceName,
          onDrop: onResourceDrop,
        );
    if (!instanceLocalAsyncValues) {
      asyncHost.defineAsyncValueBindings<Object?>(
        asyncValueBindings,
        nameForBinding: asyncValueName,
        maxBufferedElementsForStream: maxBufferedElementsForStream,
        onDrop: onAsyncValueDrop,
      );
    }
    final program = _canonicalPlan.bindWithAdapterOperations(
      adapterProgram.operations,
      resourceBindingSet: resourceBindingSet,
      asyncValueBindingSet: asyncValueBindingSet,
    );
    _instanceAsyncBindings = asyncValueBindingSet;
    _runtimeEndpointBindings = endpointBindings;
    return ComponentHostBinding._(
      host: _host,
      resourceTypes: resourceBindingSet.resourceTypes,
      resourceBindingSet: resourceBindingSet,
      asyncValueBindings: asyncValueBindings,
      program: program,
    );
  }
}

/// A component host binding gap found before mutating host state.
final class ComponentHostBindingError {
  /// Creates a component host binding error.
  const ComponentHostBindingError({
    required this.canonicalIndex,
    required this.definition,
    required this.reason,
  });

  /// Canonical definition index in the decoded component.
  final int canonicalIndex;

  /// Canonical definition that this component host cannot currently wire.
  final ComponentCanonicalDefinition definition;

  /// Why this component host cannot bind [definition].
  final String reason;

  /// Canonical kind that cannot be bound.
  ComponentCanonicalKind get kind => definition.kind;

  @override
  String toString() {
    return 'canonical[$canonicalIndex].${definition.kind.name}: $reason';
  }
}

/// Thrown when the component host lacks required binding state.
final class ComponentHostBindingException implements Exception {
  /// Creates an exception from component host binding [errors].
  ComponentHostBindingException(Iterable<ComponentHostBindingError> errors)
    : errors = List<ComponentHostBindingError>.unmodifiable(errors);

  /// Binding errors that blocked host mutation.
  final List<ComponentHostBindingError> errors;

  @override
  String toString() {
    final buffer = StringBuffer('Component host cannot bind component');
    for (final error in errors) {
      buffer
        ..write('\n')
        ..write(error);
    }
    return buffer.toString();
  }
}

/// Bound component host state.
final class ComponentHostBinding {
  const ComponentHostBinding._({
    required this.host,
    required this.resourceTypes,
    required ComponentResourceBindingSet<Object> resourceBindingSet,
    required this.asyncValueBindings,
    required this.program,
  }) : _resourceBindingSet = resourceBindingSet;

  /// Component host that owns this binding.
  final ComponentHost host;

  /// Resource types defined for this component binding.
  final List<ComponentResourceType<Object>> resourceTypes;

  final ComponentResourceBindingSet<Object> _resourceBindingSet;

  /// Async value bindings defined for this component binding.
  final List<ComponentAsyncValueBinding> asyncValueBindings;

  /// Canonical-indexed builtin program for this component.
  final ComponentCanonicalProgram program;
}

/// Installs an internal boundary before the plan creates its adapter operations.
extension ComponentCanonicalHostPlanBindings on ComponentHostBindingPlan {
  /// Completes the host plan with the instance's cooperative scheduler.
  ComponentHostBindingPlan withScheduler(
    Object? Function(int, List<Object?>) invoke,
  ) {
    final plan = _canonicalPlan.withScheduler(invoke);
    if (identical(plan, _canonicalPlan)) return this;
    return ComponentHostBindingPlan._(
      host: _host,
      canonicalPlan: plan,
      resourceBindings: resourceBindings,
      resourceUses: resourceUses,
      adapterPlans: adapterPlans,
      asyncValueBindings: asyncValueBindings,
      bindingErrors: bindingErrors,
    );
  }

  /// Uses the existing local registry as the host backing of this instance.
  void bindCanonicalHandles(
    ComponentAsyncEndpointBindings Function(ComponentAsyncEndpointBindings)
    create,
  ) {
    if (_isBound) throw StateError('Component binding plan is already bound.');
    _runtimeBindings = create;
  }
}

/// Internal lookup of a concrete definition's runtime nominal token.
extension ComponentCanonicalHostBindingAccess on ComponentHostBinding {
  /// Resolves a local definition without exposing its mutable binding registry.
  ComponentResourceType<Object> canonicalResourceTypeAt(int index) =>
      _resourceBindingSet.canonicalResourceTypeAt(index);
}

List<ComponentHostBindingError> _componentHostBindingErrors(
  List<ComponentCanonicalDefinition> definitions,
  List<ComponentCanonicalAdapterPlan> adapterPlans,
  List<ComponentAsyncValueBinding> asyncValueBindings,
) {
  final errors = <ComponentHostBindingError>[];
  final adapterPlanIndexes = {
    for (final plan in adapterPlans) plan.canonicalIndex,
  };
  final asyncBindingsByTypeIndex = {
    for (final binding in asyncValueBindings)
      binding.componentTypeIndex: binding,
  };
  for (var index = 0; index < definitions.length; index++) {
    final definition = definitions[index];
    if (_componentHostNeedsAdapterOperation(definition.kind) &&
        !adapterPlanIndexes.contains(index)) {
      errors.add(
        ComponentHostBindingError(
          canonicalIndex: index,
          definition: definition,
          reason:
              'Component host cannot derive an executable canonical adapter plan',
        ),
      );
      continue;
    }
    if (_componentHostNeedsAsyncValueBinding(definition.kind)) {
      final typeIndex = definition.typeIndex;
      final binding = typeIndex == null
          ? null
          : asyncBindingsByTypeIndex[typeIndex];
      if (binding == null) {
        errors.add(
          ComponentHostBindingError(
            canonicalIndex: index,
            definition: definition,
            reason:
                'Component host cannot derive a supported stream/future async value binding',
          ),
        );
        continue;
      }
      if (_componentHostNeedsAsyncMemoryLayout(definition.kind) &&
          !_componentHostSupportsAsyncMemoryCopy(definition.kind, binding)) {
        errors.add(
          ComponentHostBindingError(
            canonicalIndex: index,
            definition: definition,
            reason:
                'Component host cannot derive a supported stream/future memory representation',
          ),
        );
      }
    }
  }
  return List<ComponentHostBindingError>.unmodifiable(errors);
}

bool _componentHostNeedsAdapterOperation(ComponentCanonicalKind kind) {
  return switch (kind) {
    ComponentCanonicalKind.lift || ComponentCanonicalKind.lower => true,
    _ => false,
  };
}

bool _componentHostSupportsAsyncMemoryCopy(
  ComponentCanonicalKind kind,
  ComponentAsyncValueBinding binding,
) {
  if (binding.isUnit || binding.memoryLayout != null) {
    return true;
  }
  final isPrimitiveStringCopy =
      (kind == ComponentCanonicalKind.streamRead ||
          kind == ComponentCanonicalKind.streamWrite ||
          kind == ComponentCanonicalKind.futureRead ||
          kind == ComponentCanonicalKind.futureWrite) &&
      binding.primitive == ComponentPrimitiveValueType.string;
  return isPrimitiveStringCopy;
}

bool _componentHostNeedsAsyncValueBinding(ComponentCanonicalKind kind) {
  switch (kind) {
    case ComponentCanonicalKind.streamForward:
    case ComponentCanonicalKind.streamNew:
    case ComponentCanonicalKind.streamRead:
    case ComponentCanonicalKind.streamWrite:
    case ComponentCanonicalKind.streamCancelRead:
    case ComponentCanonicalKind.streamCancelWrite:
    case ComponentCanonicalKind.streamDropReadable:
    case ComponentCanonicalKind.streamDropWritable:
    case ComponentCanonicalKind.futureForward:
    case ComponentCanonicalKind.futureNew:
    case ComponentCanonicalKind.futureRead:
    case ComponentCanonicalKind.futureWrite:
    case ComponentCanonicalKind.futureCancelRead:
    case ComponentCanonicalKind.futureCancelWrite:
    case ComponentCanonicalKind.futureDropReadable:
    case ComponentCanonicalKind.futureDropWritable:
      return true;
    case ComponentCanonicalKind.lift:
    case ComponentCanonicalKind.lower:
    case ComponentCanonicalKind.resourceNew:
    case ComponentCanonicalKind.resourceDrop:
    case ComponentCanonicalKind.resourceRep:
    case ComponentCanonicalKind.backpressureInc:
    case ComponentCanonicalKind.backpressureDec:
    case ComponentCanonicalKind.taskReturn:
    case ComponentCanonicalKind.taskCancel:
    case ComponentCanonicalKind.contextGet:
    case ComponentCanonicalKind.contextSet:
    case ComponentCanonicalKind.threadYield:
    case ComponentCanonicalKind.subtaskCancel:
    case ComponentCanonicalKind.subtaskDrop:
    case ComponentCanonicalKind.errorContextNew:
    case ComponentCanonicalKind.errorContextDebugMessage:
    case ComponentCanonicalKind.errorContextDrop:
    case ComponentCanonicalKind.waitableSetNew:
    case ComponentCanonicalKind.waitableSetWait:
    case ComponentCanonicalKind.waitableSetPoll:
    case ComponentCanonicalKind.waitableSetDrop:
    case ComponentCanonicalKind.waitableJoin:
    case ComponentCanonicalKind.threadIndex:
    case ComponentCanonicalKind.threadNewIndirect:
    case ComponentCanonicalKind.threadResumeLater:
    case ComponentCanonicalKind.threadSuspend:
    case ComponentCanonicalKind.threadSuspendThenResume:
    case ComponentCanonicalKind.threadYieldThenResume:
    case ComponentCanonicalKind.threadSuspendThenPromote:
    case ComponentCanonicalKind.threadYieldThenPromote:
    case ComponentCanonicalKind.threadSpawnRef:
    case ComponentCanonicalKind.threadSpawnIndirect:
    case ComponentCanonicalKind.threadAvailableParallelism:
      return false;
  }
}

bool _componentHostNeedsAsyncMemoryLayout(ComponentCanonicalKind kind) {
  switch (kind) {
    case ComponentCanonicalKind.streamRead:
    case ComponentCanonicalKind.streamWrite:
    case ComponentCanonicalKind.futureRead:
    case ComponentCanonicalKind.futureWrite:
      return true;
    case ComponentCanonicalKind.lift:
    case ComponentCanonicalKind.lower:
    case ComponentCanonicalKind.resourceNew:
    case ComponentCanonicalKind.resourceDrop:
    case ComponentCanonicalKind.resourceRep:
    case ComponentCanonicalKind.backpressureInc:
    case ComponentCanonicalKind.backpressureDec:
    case ComponentCanonicalKind.taskReturn:
    case ComponentCanonicalKind.taskCancel:
    case ComponentCanonicalKind.contextGet:
    case ComponentCanonicalKind.contextSet:
    case ComponentCanonicalKind.threadYield:
    case ComponentCanonicalKind.subtaskCancel:
    case ComponentCanonicalKind.subtaskDrop:
    case ComponentCanonicalKind.streamForward:
    case ComponentCanonicalKind.streamNew:
    case ComponentCanonicalKind.streamCancelRead:
    case ComponentCanonicalKind.streamCancelWrite:
    case ComponentCanonicalKind.streamDropReadable:
    case ComponentCanonicalKind.streamDropWritable:
    case ComponentCanonicalKind.futureForward:
    case ComponentCanonicalKind.futureNew:
    case ComponentCanonicalKind.futureCancelRead:
    case ComponentCanonicalKind.futureCancelWrite:
    case ComponentCanonicalKind.futureDropReadable:
    case ComponentCanonicalKind.futureDropWritable:
    case ComponentCanonicalKind.errorContextNew:
    case ComponentCanonicalKind.errorContextDebugMessage:
    case ComponentCanonicalKind.errorContextDrop:
    case ComponentCanonicalKind.waitableSetNew:
    case ComponentCanonicalKind.waitableSetWait:
    case ComponentCanonicalKind.waitableSetPoll:
    case ComponentCanonicalKind.waitableSetDrop:
    case ComponentCanonicalKind.waitableJoin:
    case ComponentCanonicalKind.threadIndex:
    case ComponentCanonicalKind.threadNewIndirect:
    case ComponentCanonicalKind.threadResumeLater:
    case ComponentCanonicalKind.threadSuspend:
    case ComponentCanonicalKind.threadSuspendThenResume:
    case ComponentCanonicalKind.threadYieldThenResume:
    case ComponentCanonicalKind.threadSuspendThenPromote:
    case ComponentCanonicalKind.threadYieldThenPromote:
    case ComponentCanonicalKind.threadSpawnRef:
    case ComponentCanonicalKind.threadSpawnIndirect:
    case ComponentCanonicalKind.threadAvailableParallelism:
      return false;
  }
}
