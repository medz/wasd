import 'model.dart';
import '../wasm/bindings.dart' as wasm;
import 'adapter_host.dart';
import 'string_memory.dart';
import 'async_host.dart';
import 'backpressure.dart';
import 'context.dart';
import 'error_context.dart';
import 'resource_host.dart';
import 'resource_table.dart';
import 'subtask.dart';
import 'task.dart';
import 'thread.dart';
import 'waitable_set.dart';

/// Component Model canonical host facade.
///
/// This binds the canonical builtins implemented by the focused component
/// hosts into one canonical-indexed program so versioned adapters can use
/// one execution boundary.
final class ComponentCanonicalHost {
  /// Creates a canonical host over shared component runtime state.
  ComponentCanonicalHost({
    ComponentResourceTable? table,
    ComponentBackpressure? backpressure,
    ComponentContext? context,
    int availableParallelism = 1,
  }) : table = table ?? ComponentResourceTable() {
    resourceHost = ComponentResourceHost(table: this.table);
    asyncHost = ComponentAsyncHost(
      table: this.table,
      backpressure: backpressure,
    );
    subtaskHost = ComponentSubtaskHost(table: this.table);
    waitableHost = ComponentWaitableHost(
      table: this.table,
      waitableResolvers: [
        subtaskHost.waitableForHandle,
        asyncHost.waitableForHandle,
      ],
    );
    taskHost = ComponentTaskHost();
    adapterHost = ComponentCanonicalAdapterHost(
      borrowLowering: (taskScoped) {
        if (taskScoped) {
          final task = taskHost.currentTask;
          if (task != null) {
            return ComponentCanonicalBorrowLowering(
              lower: (handle) => this.table.insertBorrowHandle(handle, task),
              close: () {},
              isCallScoped: false,
            );
          }
        }
        final callScope = this.table.createBorrowCallScope();
        return ComponentCanonicalBorrowLowering(
          lower: callScope.lowerHandle,
          close: callScope.close,
          isCallScoped: true,
        );
      },
    );
    contextHost = ComponentContextHost(context: context);
    threadHost = ComponentThreadHost(
      contextHost: contextHost,
      availableParallelism: availableParallelism,
    );
    errorContextHost = ComponentErrorContextHost(table: this.table);
  }

  /// Shared component resource table.
  final ComponentResourceTable table;

  /// Adapter host used for executable canonical `lift`/`lower` operations.
  late final ComponentCanonicalAdapterHost adapterHost;

  /// Resource host used for canonical `resource.*` operations.
  late final ComponentResourceHost resourceHost;

  /// Async host used for canonical `stream.*`, `future.*`, and backpressure.
  late final ComponentAsyncHost asyncHost;

  /// Waitable host used for canonical `waitable.*` operations.
  late final ComponentWaitableHost waitableHost;

  /// Subtask host used for canonical `subtask.*` operations.
  late final ComponentSubtaskHost subtaskHost;

  /// Callee task host used for canonical `task.*` operations.
  late final ComponentTaskHost taskHost;

  /// Context host used for canonical `context.*` operations.
  late final ComponentContextHost contextHost;

  /// Thread host used for supported canonical `thread.*` identity operations.
  late final ComponentThreadHost threadHost;

  /// Error-context host used for canonical `error-context.*` operations.
  late final ComponentErrorContextHost errorContextHost;

  /// Binds decoded canonical definitions from [component].
  ComponentCanonicalProgram bindComponent(
    Component component, {
    bool validate = true,
  }) {
    return prepareComponent(component, validate: validate).bind();
  }

  /// Builds a reusable component binding plan without partially binding.
  ComponentCanonicalBindingPlan prepareComponent(
    Component component, {
    bool validate = true,
  }) {
    final definitions = List<ComponentCanonicalDefinition>.unmodifiable(
      component.canonicalDefinitions,
    );
    final validationErrors = validate
        ? component.validate()
        : const <ComponentValidationError>[];
    final unsupported = unsupportedCanonicalDefinitions(definitions);
    return ComponentCanonicalBindingPlan._(
      host: this,
      canonicalDefinitions: definitions,
      typeDefinitions: List<ComponentTypeDefinition>.unmodifiable(
        component.componentTypeIndexDefinitions,
      ),
      typeScope: component.componentTypeIndexScope,
      asyncValueBindings: validationErrors.isEmpty
          ? asyncHost.componentAsyncValueBindings(component)
          : const [],
      resourceBindings: validationErrors.isEmpty
          ? resourceHost.componentResourceBindings(component)
          : const [],
      validationErrors: List<ComponentValidationError>.unmodifiable(
        validationErrors,
      ),
      unsupportedDefinitions: unsupported,
    );
  }

  /// Binds canonical definitions in their decoded canonical index order.
  ComponentCanonicalProgram bindCanonicalDefinitions(
    Iterable<ComponentCanonicalDefinition> definitions, {
    ComponentResourceBindingSet<Object>? resourceBindingSet,
  }) {
    final definitionList = definitions is List<ComponentCanonicalDefinition>
        ? definitions
        : definitions.toList(growable: false);
    final unsupported = unsupportedCanonicalDefinitions(definitionList);
    if (unsupported.isNotEmpty) {
      throw ComponentCanonicalHostUnsupportedException(unsupported);
    }
    return _bindSupportedCanonicalDefinitions(
      definitionList,
      asyncValueBindingSet: asyncHost.createAsyncValueBindingSet<Object?>(
        const [],
      ),
      resourceBindingSet: resourceBindingSet,
    );
  }

  ComponentCanonicalProgram _bindSupportedCanonicalDefinitions(
    List<ComponentCanonicalDefinition> definitions, {
    Map<int, ComponentCanonicalOperation> runtimeOperations = const {},
    List<ComponentTypeDefinition> typeDefinitions = const [],
    ComponentTypeScope? typeScope,
    ComponentResourceBindingSet<Object>? resourceBindingSet,
    required ComponentAsyncValueBindingSet asyncValueBindingSet,
    Map<int, ComponentCanonicalAdapterOperation> adapterOperations =
        const <int, ComponentCanonicalAdapterOperation>{},
  }) {
    final operations = <ComponentCanonicalOperation>[];
    for (
      var canonicalIndex = 0;
      canonicalIndex < definitions.length;
      canonicalIndex++
    ) {
      operations.add(
        runtimeOperations[canonicalIndex] ??
            _bindSupportedCanonicalDefinition(
              definitions[canonicalIndex],
              canonicalIndex: canonicalIndex,
              typeDefinitions: typeDefinitions,
              typeScope: typeScope,
              resourceBindingSet: resourceBindingSet,
              asyncValueBindingSet: asyncValueBindingSet,
              adapterOperations: adapterOperations,
            ),
      );
    }
    return ComponentCanonicalProgram(
      operations: List<ComponentCanonicalOperation>.unmodifiable(operations),
    );
  }

  /// Reports unsupported definitions without partially binding a program.
  List<ComponentCanonicalHostUnsupportedDefinition>
  unsupportedCanonicalDefinitions(
    Iterable<ComponentCanonicalDefinition> definitions,
  ) {
    final unsupported = <ComponentCanonicalHostUnsupportedDefinition>[];
    var canonicalIndex = 0;
    for (final definition in definitions) {
      final reason = definition.kind.capability.unsupportedReason;
      if (reason != null) {
        unsupported.add(
          ComponentCanonicalHostUnsupportedDefinition(
            canonicalIndex: canonicalIndex,
            definition: definition,
            reason: reason,
          ),
        );
      }
      canonicalIndex++;
    }
    return List<ComponentCanonicalHostUnsupportedDefinition>.unmodifiable(
      unsupported,
    );
  }

  /// Binds one decoded canonical definition.
  ComponentCanonicalOperation bindCanonicalDefinition(
    ComponentCanonicalDefinition definition,
  ) {
    final unsupportedReason = definition.kind.capability.unsupportedReason;
    if (unsupportedReason != null) {
      throw UnsupportedError(
        _unsupportedCanonicalDefinitionMessage(
          0,
          definition.kind,
          unsupportedReason,
        ),
      );
    }
    return _bindSupportedCanonicalDefinition(
      definition,
      canonicalIndex: 0,
      typeDefinitions: const <ComponentTypeDefinition>[],
      typeScope: null,
      resourceBindingSet: null,
      asyncValueBindingSet: asyncHost.createAsyncValueBindingSet<Object?>(
        const [],
      ),
      adapterOperations: const <int, ComponentCanonicalAdapterOperation>{},
    );
  }

  ComponentCanonicalOperation _bindSupportedCanonicalDefinition(
    ComponentCanonicalDefinition definition, {
    required int canonicalIndex,
    required List<ComponentTypeDefinition> typeDefinitions,
    required ComponentTypeScope? typeScope,
    required ComponentResourceBindingSet<Object>? resourceBindingSet,
    required ComponentAsyncValueBindingSet asyncValueBindingSet,
    required Map<int, ComponentCanonicalAdapterOperation> adapterOperations,
  }) {
    switch (definition.kind) {
      case ComponentCanonicalKind.lift:
      case ComponentCanonicalKind.lower:
        return _bindAdapter(definition, canonicalIndex, adapterOperations);
      case ComponentCanonicalKind.resourceNew:
      case ComponentCanonicalKind.resourceDrop:
      case ComponentCanonicalKind.resourceRep:
        if (resourceBindingSet == null) {
          throw StateError(
            'Canonical resource operations require instance bindings.',
          );
        }
        return ComponentCanonicalOperation._(
          kind: definition.kind,
          invoke: resourceBindingSet.bindCanonicalDefinition(
            definition,
            canonicalIndex,
          ),
        );
      case ComponentCanonicalKind.backpressureInc:
      case ComponentCanonicalKind.backpressureDec:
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
        return _bindAsync(definition, asyncValueBindingSet);
      case ComponentCanonicalKind.waitableSetNew:
      case ComponentCanonicalKind.waitableSetWait:
      case ComponentCanonicalKind.waitableSetPoll:
      case ComponentCanonicalKind.waitableSetDrop:
      case ComponentCanonicalKind.waitableJoin:
        return _bindWaitable(definition);
      case ComponentCanonicalKind.subtaskCancel:
      case ComponentCanonicalKind.subtaskDrop:
        return _bindSubtask(definition);
      case ComponentCanonicalKind.taskReturn:
      case ComponentCanonicalKind.taskCancel:
        return _bindTask(definition, typeDefinitions, typeScope);
      case ComponentCanonicalKind.contextGet:
      case ComponentCanonicalKind.contextSet:
        return _bindContext(definition);
      case ComponentCanonicalKind.threadYield:
      case ComponentCanonicalKind.threadIndex:
      case ComponentCanonicalKind.threadAvailableParallelism:
        return _bindThread(definition);
      case ComponentCanonicalKind.errorContextNew:
      case ComponentCanonicalKind.errorContextDebugMessage:
      case ComponentCanonicalKind.errorContextDrop:
        return _bindErrorContext(definition);
      case ComponentCanonicalKind.threadNewIndirect:
      case ComponentCanonicalKind.threadResumeLater:
      case ComponentCanonicalKind.threadSuspend:
      case ComponentCanonicalKind.threadSuspendThenResume:
      case ComponentCanonicalKind.threadYieldThenResume:
      case ComponentCanonicalKind.threadSuspendThenPromote:
      case ComponentCanonicalKind.threadYieldThenPromote:
      case ComponentCanonicalKind.threadSpawnRef:
      case ComponentCanonicalKind.threadSpawnIndirect:
        throw StateError(
          'Unsupported canonical ${definition.kind.name} reached binding after preflight.',
        );
    }
  }

  ComponentCanonicalOperation _bindAdapter(
    ComponentCanonicalDefinition definition,
    int canonicalIndex,
    Map<int, ComponentCanonicalAdapterOperation> adapterOperations,
  ) {
    final operation = adapterOperations[canonicalIndex];
    if (operation == null) {
      throw ComponentCanonicalHostAdapterException(
        canonicalIndex: canonicalIndex,
        definition: definition,
        reason: 'missing executable canonical adapter operation',
      );
    }
    if (operation.kind != definition.kind) {
      throw ComponentCanonicalHostAdapterException(
        canonicalIndex: canonicalIndex,
        definition: definition,
        reason:
            'adapter operation kind ${operation.kind.name} does not match '
            '${definition.kind.name}',
      );
    }
    return ComponentCanonicalOperation._(
      kind: definition.kind,
      invoke: operation.invoke,
      invokeAsync: operation.invokeAsync,
      invokeFlat: (args, memory, realloc) =>
          operation.invokeFlat(args, memory: memory, realloc: realloc),
      invokeFlatAsync: (args, memory, realloc) =>
          operation.invokeFlatAsync(args, memory: memory, realloc: realloc),
      invokeWithMemory: (memory, args, realloc, resultPointer) =>
          operation.invokeWithMemory(
            memory,
            _canonicalAdapterMemoryPointers(canonicalIndex, args),
            resultPointer: resultPointer,
            realloc: realloc,
          ),
      invokeWithMemoryAsync: (memory, args, realloc, resultPointer) =>
          operation.invokeWithMemoryAsync(
            memory,
            _canonicalAdapterMemoryPointers(canonicalIndex, args),
            resultPointer: resultPointer,
            realloc: realloc,
          ),
    );
  }

  ComponentCanonicalOperation _bindAsync(
    ComponentCanonicalDefinition definition,
    ComponentAsyncValueBindingSet asyncValueBindingSet,
  ) {
    final program = ComponentCanonicalAsyncHandleProgram(
      operations: [asyncValueBindingSet.bindCanonicalDefinition(definition)],
    );
    return ComponentCanonicalOperation._(
      kind: definition.kind,
      invoke: (args) => program.invokeWithoutMemoryEvent(0, args),
      invokeAsync: (args) => program.invokeWithoutMemoryAsync(0, args),
      invokeWithMemory: (memory, args, realloc, _) =>
          program.invokeWithMemory(0, memory, args, realloc: realloc),
      invokeWithMemoryEvent: (memory, args, realloc, _) =>
          program.invokeWithMemoryEvent(0, memory, args, realloc: realloc),
      invokeWithMemoryAsync: (memory, args, realloc, _) =>
          program.invokeWithMemoryAsync(0, memory, args, realloc: realloc),
    );
  }

  ComponentCanonicalOperation _bindWaitable(
    ComponentCanonicalDefinition definition,
  ) {
    final program = ComponentCanonicalWaitableProgram(
      operations: [waitableHost.bindCanonicalDefinition(definition)],
    );
    return ComponentCanonicalOperation._(
      kind: definition.kind,
      invoke: (args) => program.invoke(0, args),
      invokeWithMemory: (memory, args, _, _) =>
          program.invokeWithMemory(0, memory, args),
      invokeWithMemoryAsync: (memory, args, _, _) =>
          program.invokeWithMemoryAsync(0, memory, args),
    );
  }

  ComponentCanonicalOperation _bindSubtask(
    ComponentCanonicalDefinition definition,
  ) {
    final program = ComponentCanonicalSubtaskProgram(
      operations: [subtaskHost.bindCanonicalDefinition(definition)],
    );
    return ComponentCanonicalOperation._(
      kind: definition.kind,
      invoke: (args) => program.invoke(0, args),
      invokeAsync: (args) => program.invokeAsync(0, args),
    );
  }

  ComponentCanonicalOperation _bindTask(
    ComponentCanonicalDefinition definition,
    List<ComponentTypeDefinition> typeDefinitions,
    ComponentTypeScope? typeScope,
  ) {
    final program = ComponentCanonicalTaskProgram(
      operations: [
        taskHost.bindCanonicalDefinition(
          definition,
          typeDefinitions: typeDefinitions,
          typeScope: typeScope,
        ),
      ],
    );
    return ComponentCanonicalOperation._(
      kind: definition.kind,
      invoke: (args) => program.invoke(0, args),
      invokeWithMemory: (memory, args, _, _) =>
          program.invokeWithMemory(0, memory, args),
    );
  }

  ComponentCanonicalOperation _bindContext(
    ComponentCanonicalDefinition definition,
  ) {
    final program = ComponentCanonicalContextProgram(
      operations: [contextHost.bindCanonicalDefinition(definition)],
    );
    return ComponentCanonicalOperation._(
      kind: definition.kind,
      invoke: (args) => program.invoke(0, args),
    );
  }

  ComponentCanonicalOperation _bindThread(
    ComponentCanonicalDefinition definition,
  ) {
    final program = ComponentCanonicalThreadProgram(
      operations: [threadHost.bindCanonicalDefinition(definition)],
    );
    return ComponentCanonicalOperation._(
      kind: definition.kind,
      invoke: (args) => program.invoke(0, args),
      invokeAsync: (args) => program.invokeAsync(0, args),
    );
  }

  ComponentCanonicalOperation _bindErrorContext(
    ComponentCanonicalDefinition definition,
  ) {
    final program = ComponentCanonicalErrorContextProgram(
      operations: [errorContextHost.bindCanonicalDefinition(definition)],
    );
    return ComponentCanonicalOperation._(
      kind: definition.kind,
      invoke: (args) => program.invoke(0, args),
      invokeWithMemory: (memory, args, realloc, resultPointer) =>
          program.invokeWithMemory(
            0,
            memory,
            args,
            resultPointer: resultPointer,
            realloc: realloc,
          ),
    );
  }
}

/// Prepared canonical binding report for a decoded component.
final class ComponentCanonicalBindingPlan {
  const ComponentCanonicalBindingPlan._({
    required ComponentCanonicalHost host,
    required this.canonicalDefinitions,
    required this.typeDefinitions,
    required this.typeScope,
    required this.resourceBindings,
    required this.asyncValueBindings,
    required this.validationErrors,
    Map<int, ComponentCanonicalOperation> runtimeOperations = const {},
    required this.unsupportedDefinitions,
  }) : _host = host,
       _runtimeOperations = runtimeOperations;

  final Map<int, ComponentCanonicalOperation> _runtimeOperations;
  final ComponentCanonicalHost _host;

  /// Canonical definitions captured when the plan was prepared.
  final List<ComponentCanonicalDefinition> canonicalDefinitions;

  /// Component type definitions captured for memory-backed canonical values.
  final List<ComponentTypeDefinition> typeDefinitions;

  /// Definition-local type scopes retained for imported aliases.
  final ComponentTypeScope? typeScope;

  /// Resource descriptors in component type-index order.
  final List<ComponentResourceBinding> resourceBindings;

  /// Stream and future descriptors in component type-index order.
  final List<ComponentAsyncValueBinding> asyncValueBindings;

  /// Component validation errors that must be fixed before binding.
  final List<ComponentValidationError> validationErrors;

  /// Unsupported canonical definitions that this host cannot bind.
  final List<ComponentCanonicalHostUnsupportedDefinition>
  unsupportedDefinitions;

  /// Whether [bind] can build a canonical program without throwing.
  bool get canBind =>
      validationErrors.isEmpty &&
      unsupportedDefinitions.isEmpty &&
      !requiresAdapterOperations;

  /// Whether this plan needs executable `lift`/`lower` adapter operations.
  bool get requiresAdapterOperations =>
      canonicalDefinitions.any(_isCanonicalAdapterDefinition);

  /// Builds the canonical program after validation and capability preflight.
  ComponentCanonicalProgram bind() {
    return bindWithAdapterOperations(
      const <ComponentCanonicalAdapterOperation>[],
    );
  }

  /// Builds the canonical program with executable `lift`/`lower` adapters.
  ComponentCanonicalProgram bindWithAdapterOperations(
    Iterable<ComponentCanonicalAdapterOperation> adapterOperations, {
    ComponentResourceBindingSet<Object>? resourceBindingSet,
    ComponentAsyncValueBindingSet? asyncValueBindingSet,
  }) {
    if (validationErrors.isNotEmpty) {
      throw ComponentCanonicalHostValidationException(validationErrors);
    }
    if (unsupportedDefinitions.isNotEmpty) {
      throw ComponentCanonicalHostUnsupportedException(unsupportedDefinitions);
    }
    final adaptersByCanonicalIndex = <int, ComponentCanonicalAdapterOperation>{
      for (final operation in adapterOperations)
        operation.canonicalIndex: operation,
    };
    return _host._bindSupportedCanonicalDefinitions(
      canonicalDefinitions,
      runtimeOperations: _runtimeOperations,
      typeDefinitions: typeDefinitions,
      typeScope: typeScope,
      resourceBindingSet:
          resourceBindingSet ??
          _host.resourceHost.createResourceBindingSet<Object>(resourceBindings),
      asyncValueBindingSet:
          asyncValueBindingSet ??
          _host.asyncHost.createAsyncValueBindingSet<Object?>(
            asyncValueBindings,
          ),
      adapterOperations: Map.unmodifiable(adaptersByCanonicalIndex),
    );
  }
}

/// Attaches instance-local operations without changing standalone host capabilities.
extension ComponentRuntimeOperations on ComponentCanonicalBindingPlan {
  /// Binds cooperative instructions to the executing instance and its Core tables.
  ComponentCanonicalBindingPlan withScheduler(
    Object? Function(int index, List<Object?> args) invoke,
  ) {
    final ops = <int, ComponentCanonicalOperation>{};
    for (final item in unsupportedDefinitions) {
      final kind = item.definition.kind;
      switch (kind) {
        case ComponentCanonicalKind.threadNewIndirect ||
            ComponentCanonicalKind.threadResumeLater ||
            ComponentCanonicalKind.threadSuspend ||
            ComponentCanonicalKind.threadSuspendThenResume ||
            ComponentCanonicalKind.threadYieldThenResume ||
            ComponentCanonicalKind.threadSuspendThenPromote ||
            ComponentCanonicalKind.threadYieldThenPromote:
          final index = item.canonicalIndex;
          ops[index] = ComponentCanonicalOperation._(
            kind: kind,
            invoke: (args) => invoke(index, args),
          );
        default:
          break;
      }
    }
    if (ops.isEmpty) return this;
    return ComponentCanonicalBindingPlan._(
      host: _host,
      canonicalDefinitions: canonicalDefinitions,
      typeDefinitions: typeDefinitions,
      typeScope: typeScope,
      resourceBindings: resourceBindings,
      asyncValueBindings: asyncValueBindings,
      validationErrors: validationErrors,
      runtimeOperations: ops,
      unsupportedDefinitions: [
        for (final item in unsupportedDefinitions)
          if (!ops.containsKey(item.canonicalIndex)) item,
      ],
    );
  }
}

/// Thrown when canonical `lift`/`lower` lacks an executable adapter operation.
final class ComponentCanonicalHostAdapterException implements Exception {
  /// Creates an adapter binding exception.
  const ComponentCanonicalHostAdapterException({
    required this.canonicalIndex,
    required this.definition,
    required this.reason,
  });

  /// Canonical definition index in the decoded component.
  final int canonicalIndex;

  /// Canonical definition that required an adapter operation.
  final ComponentCanonicalDefinition definition;

  /// Why this adapter could not be bound.
  final String reason;

  @override
  String toString() {
    return 'canonical[$canonicalIndex].${definition.kind.name}: $reason';
  }
}

/// One unsupported canonical definition found during host capability preflight.
final class ComponentCanonicalHostUnsupportedDefinition {
  /// Creates an unsupported-definition report.
  const ComponentCanonicalHostUnsupportedDefinition({
    required this.canonicalIndex,
    required this.definition,
    required this.reason,
  });

  /// Canonical definition index in the decoded component.
  final int canonicalIndex;

  /// Decoded canonical definition that cannot be bound.
  final ComponentCanonicalDefinition definition;

  /// Why this host cannot bind [definition].
  final String reason;

  /// Canonical kind that cannot be bound.
  ComponentCanonicalKind get kind => definition.kind;

  @override
  String toString() {
    return _unsupportedCanonicalDefinitionMessage(
      canonicalIndex,
      definition.kind,
      reason,
    );
  }
}

/// Thrown when canonical definitions require unsupported host capabilities.
final class ComponentCanonicalHostUnsupportedException implements Exception {
  /// Creates an exception from unsupported [definitions].
  ComponentCanonicalHostUnsupportedException(
    Iterable<ComponentCanonicalHostUnsupportedDefinition> definitions,
  ) : definitions =
          List<ComponentCanonicalHostUnsupportedDefinition>.unmodifiable(
            definitions,
          );

  /// Unsupported definitions that blocked binding.
  final List<ComponentCanonicalHostUnsupportedDefinition> definitions;

  @override
  String toString() {
    final buffer = StringBuffer(
      'Component canonical host cannot bind unsupported definitions',
    );
    for (final definition in definitions) {
      buffer
        ..write('\n')
        ..write(definition);
    }
    return buffer.toString();
  }
}

/// Thrown when a decoded component fails validation before canonical binding.
final class ComponentCanonicalHostValidationException implements Exception {
  /// Creates a validation exception with component validation [errors].
  const ComponentCanonicalHostValidationException(this.errors);

  /// Component validation errors that blocked binding.
  final List<ComponentValidationError> errors;

  @override
  String toString() {
    final buffer = StringBuffer(
      'Component canonical host cannot bind invalid component',
    );
    for (final error in errors) {
      buffer
        ..write('\n')
        ..write(error.path)
        ..write(': ')
        ..write(error.message);
    }
    return buffer.toString();
  }
}

/// Functional area covered by a Component Model canonical operation.
enum ComponentCanonicalCapabilityArea {
  /// Typed core function adapter generation for canonical lift/lower.
  adapterGeneration,

  /// Canonical component resource operations.
  resource,

  /// P3 async stream/future/backpressure operations.
  asyncValue,

  /// P3 waitable set operations.
  waitable,

  /// Caller-side subtask operations.
  subtask,

  /// Callee-side task operations.
  task,

  /// Component context get/set operations.
  context,

  /// Thread identity and availability operations.
  threadIdentity,

  /// Scheduler-dependent thread operations.
  threadScheduling,

  /// Error-context lifecycle and debug-message operations.
  errorContext,
}

/// Support depends on the operation, independently of host or instance state.
extension CanonicalKindSupport on ComponentCanonicalKind {
  /// The capabilities required by this canonical operation.
  ComponentCanonicalKindCapability get capability => _capabilities[index];

  static final _capabilities = [
    for (final kind in ComponentCanonicalKind.values)
      ComponentCanonicalKindCapability(
        kind: kind,
        area: _canonicalCapabilityArea(kind),
        unsupportedReason: _unsupportedCanonicalKindReason(kind),
      ),
  ];
}

/// Host support report for one Component Model canonical kind.
final class ComponentCanonicalKindCapability {
  /// Creates a canonical kind support report.
  const ComponentCanonicalKindCapability({
    required this.kind,
    required this.area,
    this.unsupportedReason,
  });

  /// Canonical operation kind.
  final ComponentCanonicalKind kind;

  /// Runtime area required by [kind].
  final ComponentCanonicalCapabilityArea area;

  /// Why [kind] cannot currently be bound, or `null` when supported.
  final String? unsupportedReason;

  /// Whether this host can bind [kind].
  bool get isSupported => unsupportedReason == null;
}

String? _unsupportedCanonicalKindReason(ComponentCanonicalKind kind) {
  switch (kind) {
    case ComponentCanonicalKind.resourceNew:
    case ComponentCanonicalKind.resourceDrop:
    case ComponentCanonicalKind.resourceRep:
    case ComponentCanonicalKind.backpressureInc:
    case ComponentCanonicalKind.backpressureDec:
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
    case ComponentCanonicalKind.waitableSetNew:
    case ComponentCanonicalKind.waitableSetWait:
    case ComponentCanonicalKind.waitableSetPoll:
    case ComponentCanonicalKind.waitableSetDrop:
    case ComponentCanonicalKind.waitableJoin:
    case ComponentCanonicalKind.subtaskCancel:
    case ComponentCanonicalKind.subtaskDrop:
    case ComponentCanonicalKind.taskReturn:
    case ComponentCanonicalKind.taskCancel:
    case ComponentCanonicalKind.contextGet:
    case ComponentCanonicalKind.contextSet:
    case ComponentCanonicalKind.threadYield:
    case ComponentCanonicalKind.threadIndex:
    case ComponentCanonicalKind.threadAvailableParallelism:
    case ComponentCanonicalKind.errorContextNew:
    case ComponentCanonicalKind.errorContextDebugMessage:
    case ComponentCanonicalKind.lift:
    case ComponentCanonicalKind.lower:
    case ComponentCanonicalKind.errorContextDrop:
      return null;
    case ComponentCanonicalKind.threadNewIndirect:
    case ComponentCanonicalKind.threadResumeLater:
    case ComponentCanonicalKind.threadSuspend:
    case ComponentCanonicalKind.threadSuspendThenResume:
    case ComponentCanonicalKind.threadYieldThenResume:
    case ComponentCanonicalKind.threadSuspendThenPromote:
    case ComponentCanonicalKind.threadYieldThenPromote:
    case ComponentCanonicalKind.threadSpawnRef:
    case ComponentCanonicalKind.threadSpawnIndirect:
      return 'scheduler-dependent canonical thread operations require component task scheduling';
  }
}

ComponentCanonicalCapabilityArea _canonicalCapabilityArea(
  ComponentCanonicalKind kind,
) {
  switch (kind) {
    case ComponentCanonicalKind.lift:
    case ComponentCanonicalKind.lower:
      return ComponentCanonicalCapabilityArea.adapterGeneration;
    case ComponentCanonicalKind.resourceNew:
    case ComponentCanonicalKind.resourceDrop:
    case ComponentCanonicalKind.resourceRep:
      return ComponentCanonicalCapabilityArea.resource;
    case ComponentCanonicalKind.backpressureInc:
    case ComponentCanonicalKind.backpressureDec:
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
      return ComponentCanonicalCapabilityArea.asyncValue;
    case ComponentCanonicalKind.waitableSetNew:
    case ComponentCanonicalKind.waitableSetWait:
    case ComponentCanonicalKind.waitableSetPoll:
    case ComponentCanonicalKind.waitableSetDrop:
    case ComponentCanonicalKind.waitableJoin:
      return ComponentCanonicalCapabilityArea.waitable;
    case ComponentCanonicalKind.subtaskCancel:
    case ComponentCanonicalKind.subtaskDrop:
      return ComponentCanonicalCapabilityArea.subtask;
    case ComponentCanonicalKind.taskReturn:
    case ComponentCanonicalKind.taskCancel:
      return ComponentCanonicalCapabilityArea.task;
    case ComponentCanonicalKind.contextGet:
    case ComponentCanonicalKind.contextSet:
      return ComponentCanonicalCapabilityArea.context;
    case ComponentCanonicalKind.threadIndex:
    case ComponentCanonicalKind.threadAvailableParallelism:
      return ComponentCanonicalCapabilityArea.threadIdentity;
    case ComponentCanonicalKind.threadYield:
    case ComponentCanonicalKind.threadNewIndirect:
    case ComponentCanonicalKind.threadResumeLater:
    case ComponentCanonicalKind.threadSuspend:
    case ComponentCanonicalKind.threadSuspendThenResume:
    case ComponentCanonicalKind.threadYieldThenResume:
    case ComponentCanonicalKind.threadSuspendThenPromote:
    case ComponentCanonicalKind.threadYieldThenPromote:
    case ComponentCanonicalKind.threadSpawnRef:
    case ComponentCanonicalKind.threadSpawnIndirect:
      return ComponentCanonicalCapabilityArea.threadScheduling;
    case ComponentCanonicalKind.errorContextNew:
    case ComponentCanonicalKind.errorContextDebugMessage:
    case ComponentCanonicalKind.errorContextDrop:
      return ComponentCanonicalCapabilityArea.errorContext;
  }
}

String _unsupportedCanonicalDefinitionMessage(
  int canonicalIndex,
  ComponentCanonicalKind kind,
  String reason,
) {
  return 'canonical[$canonicalIndex].${kind.name}: $reason';
}

bool _isCanonicalAdapterDefinition(ComponentCanonicalDefinition definition) {
  return switch (definition.kind) {
    ComponentCanonicalKind.lift || ComponentCanonicalKind.lower => true,
    _ => false,
  };
}

List<int> _canonicalAdapterMemoryPointers(
  int canonicalIndex,
  List<Object?> args,
) {
  return List<int>.generate(args.length, (index) {
    final value = args[index];
    if (value is! int) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex expected '
        'memory pointer argument $index to be int, got ${value.runtimeType}.',
      );
    }
    return value;
  }, growable: false);
}

/// Bound canonical program preserving component canonical index order.
final class ComponentCanonicalProgram {
  /// Creates a bound program from [operations].
  const ComponentCanonicalProgram({required this.operations});

  /// Bound operations in component canonical definition order.
  final List<ComponentCanonicalOperation> operations;

  /// Invokes a canonical operation by canonical index.
  Object? invoke(int canonicalIndex, List<Object?> args) {
    return _operationAt(canonicalIndex).invoke(args);
  }

  /// Invokes a canonical operation and waits when the operation supports it.
  Future<Object?> invokeAsync(int canonicalIndex, List<Object?> args) {
    return _operationAt(canonicalIndex).invokeAsync(args);
  }

  /// Invokes a flat Canonical ABI operation by canonical index.
  List<Object?> invokeFlat(
    int canonicalIndex,
    List<Object?> args, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    return _operationAt(
      canonicalIndex,
    ).invokeFlat(args, memory: memory, realloc: realloc);
  }

  /// Invokes a flat Canonical ABI operation by canonical index and waits when
  /// supported.
  Future<List<Object?>> invokeFlatAsync(
    int canonicalIndex,
    List<Object?> args, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    return _operationAt(
      canonicalIndex,
    ).invokeFlatAsync(args, memory: memory, realloc: realloc);
  }

  /// Invokes a memory-backed canonical operation.
  Object? invokeWithMemory(
    int canonicalIndex,
    wasm.Memory memory,
    List<Object?> args, {
    int? resultPointer,
    ComponentCanonicalRealloc? realloc,
  }) {
    return _operationAt(canonicalIndex).invokeWithMemory(
      memory,
      args,
      resultPointer: resultPointer,
      realloc: realloc,
    );
  }

  /// Starts a memory-backed canonical event operation.
  Object? invokeWithMemoryEvent(
    int canonicalIndex,
    wasm.Memory memory,
    List<Object?> args, {
    int? resultPointer,
    ComponentCanonicalRealloc? realloc,
  }) {
    return _operationAt(canonicalIndex).invokeWithMemoryEvent(
      memory,
      args,
      resultPointer: resultPointer,
      realloc: realloc,
    );
  }

  /// Invokes a memory-backed canonical operation and waits if needed.
  Future<Object?> invokeWithMemoryAsync(
    int canonicalIndex,
    wasm.Memory memory,
    List<Object?> args, {
    int? resultPointer,
    ComponentCanonicalRealloc? realloc,
  }) {
    return _operationAt(canonicalIndex).invokeWithMemoryAsync(
      memory,
      args,
      resultPointer: resultPointer,
      realloc: realloc,
    );
  }

  ComponentCanonicalOperation _operationAt(int canonicalIndex) {
    if (canonicalIndex < 0 || canonicalIndex >= operations.length) {
      throw StateError('Unknown component canonical index: $canonicalIndex.');
    }
    return operations[canonicalIndex];
  }
}

typedef _ComponentInvoke = Object? Function(List<Object?> args);
typedef _ComponentInvokeAsync = Future<Object?> Function(List<Object?> args);
typedef _ComponentInvokeFlat =
    List<Object?> Function(
      List<Object?> args,
      wasm.Memory? memory,
      ComponentCanonicalRealloc? realloc,
    );
typedef _ComponentInvokeFlatAsync =
    Future<List<Object?>> Function(
      List<Object?> args,
      wasm.Memory? memory,
      ComponentCanonicalRealloc? realloc,
    );
typedef _ComponentInvokeWithMemory =
    Object? Function(
      wasm.Memory memory,
      List<Object?> args,
      ComponentCanonicalRealloc? realloc,
      int? resultPointer,
    );
typedef _ComponentInvokeWithMemoryAsync =
    Future<Object?> Function(
      wasm.Memory memory,
      List<Object?> args,
      ComponentCanonicalRealloc? realloc,
      int? resultPointer,
    );

/// Bound canonical operation.
final class ComponentCanonicalOperation {
  const ComponentCanonicalOperation._({
    required this.kind,
    required _ComponentInvoke invoke,
    _ComponentInvokeAsync? invokeAsync,
    _ComponentInvokeFlat? invokeFlat,
    _ComponentInvokeFlatAsync? invokeFlatAsync,
    _ComponentInvokeWithMemory? invokeWithMemory,
    _ComponentInvokeWithMemory? invokeWithMemoryEvent,
    _ComponentInvokeWithMemoryAsync? invokeWithMemoryAsync,
  }) : _invoke = invoke,
       _invokeAsync = invokeAsync,
       _invokeFlat = invokeFlat,
       _invokeFlatAsync = invokeFlatAsync,
       _invokeWithMemory = invokeWithMemory,
       _invokeWithMemoryEvent = invokeWithMemoryEvent,
       _invokeWithMemoryAsync = invokeWithMemoryAsync;

  /// Canonical operation kind.
  final ComponentCanonicalKind kind;

  final _ComponentInvoke _invoke;
  final _ComponentInvokeAsync? _invokeAsync;
  final _ComponentInvokeFlat? _invokeFlat;
  final _ComponentInvokeFlatAsync? _invokeFlatAsync;
  final _ComponentInvokeWithMemory? _invokeWithMemory;
  final _ComponentInvokeWithMemory? _invokeWithMemoryEvent;
  final _ComponentInvokeWithMemoryAsync? _invokeWithMemoryAsync;

  /// Invokes this canonical operation.
  Object? invoke(List<Object?> args) {
    return _invoke(args);
  }

  /// Invokes this canonical operation and waits when supported.
  Future<Object?> invokeAsync(List<Object?> args) {
    final invokeAsync = _invokeAsync;
    if (invokeAsync != null) {
      return invokeAsync(args);
    }
    return Future<Object?>.value(invoke(args));
  }

  /// Invokes this canonical operation through flat Canonical ABI scalars.
  List<Object?> invokeFlat(
    List<Object?> args, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    final invokeFlat = _invokeFlat;
    if (invokeFlat == null) {
      throw UnsupportedError(
        'Component canonical ${kind.name} does not support flat invocation.',
      );
    }
    return invokeFlat(args, memory, realloc);
  }

  /// Invokes this canonical operation asynchronously through flat Canonical ABI
  /// scalars.
  Future<List<Object?>> invokeFlatAsync(
    List<Object?> args, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    final invokeFlatAsync = _invokeFlatAsync;
    if (invokeFlatAsync != null) {
      return invokeFlatAsync(args, memory, realloc);
    }
    return Future<List<Object?>>.value(
      invokeFlat(args, memory: memory, realloc: realloc),
    );
  }

  /// Invokes this canonical operation with [memory].
  Object? invokeWithMemory(
    wasm.Memory memory,
    List<Object?> args, {
    int? resultPointer,
    ComponentCanonicalRealloc? realloc,
  }) {
    final invokeWithMemory = _invokeWithMemory;
    if (invokeWithMemory != null) {
      return invokeWithMemory(memory, args, realloc, resultPointer);
    }
    if (resultPointer != null) {
      throw UnsupportedError(
        'Component canonical ${kind.name} does not support memory result pointers.',
      );
    }
    return invoke(args);
  }

  /// Starts this canonical operation's waitable event path with [memory].
  Object? invokeWithMemoryEvent(
    wasm.Memory memory,
    List<Object?> args, {
    int? resultPointer,
    ComponentCanonicalRealloc? realloc,
  }) {
    final invokeWithMemoryEvent = _invokeWithMemoryEvent;
    if (invokeWithMemoryEvent != null) {
      return invokeWithMemoryEvent(memory, args, realloc, resultPointer);
    }
    return invokeWithMemory(
      memory,
      args,
      resultPointer: resultPointer,
      realloc: realloc,
    );
  }

  /// Invokes this canonical operation with [memory] and waits when supported.
  Future<Object?> invokeWithMemoryAsync(
    wasm.Memory memory,
    List<Object?> args, {
    int? resultPointer,
    ComponentCanonicalRealloc? realloc,
  }) {
    final invokeWithMemoryAsync = _invokeWithMemoryAsync;
    if (invokeWithMemoryAsync != null) {
      return invokeWithMemoryAsync(memory, args, realloc, resultPointer);
    }
    return Future<Object?>.value(
      invokeWithMemory(
        memory,
        args,
        resultPointer: resultPointer,
        realloc: realloc,
      ),
    );
  }
}
