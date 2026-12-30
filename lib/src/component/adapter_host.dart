import 'dart:async';
import 'dart:typed_data';

import 'model.dart';
import 'integer_bounds.dart';
import '../wasm/memory.dart' as wasm;
import 'adapter_plan.dart';
import 'async_host.dart';
import 'async_values.dart';
import 'resource_host.dart';
import 'string_memory.dart';
import 'unicode_scalar.dart';
import 'value_memory.dart';

const int _canonicalMaxFlatParams = 16;
const int _canonicalMaxFlatAsyncLowerParams = 4;
const int _canonicalMaxFlatResults = 1;

/// Function callback used by direct canonical adapter operations.
typedef ComponentCanonicalAdapterCallback =
    FutureOr<Object?> Function(List<Object?> args);

/// Lowers one source resource handle into a canonical borrowed handle.
typedef ComponentCanonicalBorrowHandleLowerer = int Function(int handle);

/// Borrow lowering state for one canonical adapter invocation.
final class ComponentCanonicalBorrowLowering {
  /// Creates one invocation's borrow lowering state.
  const ComponentCanonicalBorrowLowering({
    required this.lower,
    required this.close,
    required this.isCallScoped,
  });

  /// Lowers one source handle into a borrowed alias.
  final ComponentCanonicalBorrowHandleLowerer lower;

  /// Releases invocation-scoped aliases after the call boundary.
  final void Function() close;

  /// Whether aliases are valid only until this adapter invocation completes.
  final bool isCallScoped;
}

/// Opens borrow lowering state for an adapter invocation.
typedef ComponentCanonicalBorrowLoweringFactory =
    ComponentCanonicalBorrowLowering? Function(bool taskScoped);

/// Host for executable canonical `lift`/`lower` adapter operations.
///
/// This is the first executable adapter boundary. It intentionally supports
/// only synchronous value signatures backed by the shared Canonical ABI value
/// codec or canonical `u32` handle layouts. Direct invocations can pass
/// `own`/`borrow` resource handles and `error-context` handles as canonical
/// `u32` scalars; memory-backed invocations use the same canonical `u32`
/// handle representation. Async adapters reuse the same codecs through the
/// explicit asynchronous invocation entrypoints. Resource ownership and drops
/// remain a higher-level host concern; an injected borrow lowerer can register
/// borrowed handles against the active callee task.
final class ComponentCanonicalAdapterHost {
  /// Creates a canonical adapter host.
  const ComponentCanonicalAdapterHost({this.asyncHost, this.borrowLowering});

  /// Async endpoint registry used by flat stream and future values.
  final ComponentAsyncHost? asyncHost;

  /// Active callee-scope canonical borrow lowerer, when execution provides one.
  final ComponentCanonicalBorrowLoweringFactory? borrowLowering;

  /// Binds a canonical `lift` plan to the core function it wraps.
  ComponentCanonicalAdapterOperation bindLiftCoreFunction(
    ComponentCanonicalAdapterPlan plan,
    ComponentCanonicalAdapterCallback coreFunction,
  ) {
    _requireAdapterKind(plan, ComponentCanonicalKind.lift);
    _checkDirectValuePlan(plan);
    return ComponentCanonicalAdapterOperation._(
      plan: plan,
      callback: coreFunction,
      postReturnCallback: null,
      callState: _ComponentCanonicalCallState(),
      asyncHost: asyncHost,
      borrowLowering: borrowLowering,
      directValueSupported: true,
      memoryValueSupported: _supportsMemoryValuePlan(plan),
    );
  }

  /// Binds a canonical `lower` plan to the component function it wraps.
  ComponentCanonicalAdapterOperation bindLowerComponentFunction(
    ComponentCanonicalAdapterPlan plan,
    ComponentCanonicalAdapterCallback componentFunction,
  ) {
    _requireAdapterKind(plan, ComponentCanonicalKind.lower);
    _checkDirectValuePlan(plan);
    return ComponentCanonicalAdapterOperation._(
      plan: plan,
      callback: componentFunction,
      postReturnCallback: null,
      callState: _ComponentCanonicalCallState(),
      asyncHost: asyncHost,
      borrowLowering: borrowLowering,
      directValueSupported: true,
      memoryValueSupported: _supportsMemoryValuePlan(plan),
    );
  }

  /// Checks callback availability without allocating adapter or registry state.
  void checkAdapterCallbacks(
    Iterable<ComponentCanonicalAdapterPlan> plans, {
    Map<int, ComponentCanonicalAdapterCallback> coreFunctions = const {},
    Map<int, ComponentCanonicalAdapterCallback> componentFunctions = const {},
  }) {
    for (final plan in plans) {
      _adapterCallbacks(plan, coreFunctions, componentFunctions);
    }
  }

  /// Binds adapter [plans] against decoded core/component function indexes.
  ComponentCanonicalAdapterProgram bindAdapterPlans(
    Iterable<ComponentCanonicalAdapterPlan> plans, {
    ComponentAsyncValueBindingSet? asyncValueBindingSet,
    Map<int, ComponentCanonicalAdapterCallback> coreFunctions = const {},
    Map<int, ComponentCanonicalAdapterCallback> componentFunctions = const {},
  }) => bindCanonicalAdapterPlans(
    plans,
    asyncValueBindingSet: asyncValueBindingSet,
    coreFunctions: coreFunctions,
    componentFunctions: componentFunctions,
  );
}

/// Runtime-only binding of canonical G/H conversions.
extension ComponentCanonicalAdapterBindings on ComponentCanonicalAdapterHost {
  /// Binds the runtime handle boundary without exposing it through the host API.
  ComponentCanonicalAdapterProgram bindCanonicalAdapterPlans(
    Iterable<ComponentCanonicalAdapterPlan> plans, {
    ComponentAsyncValueBindingSet? asyncValueBindingSet,
    ComponentAsyncEndpointBindings? endpointBindings,
    Map<int, ComponentCanonicalAdapterCallback> coreFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
    Map<int, ComponentCanonicalAdapterCallback> componentFunctions =
        const <int, ComponentCanonicalAdapterCallback>{},
  }) {
    final operations = <ComponentCanonicalAdapterOperation>[];
    final callState = _ComponentCanonicalCallState();
    for (final plan in plans) {
      final callbacks = _adapterCallbacks(
        plan,
        coreFunctions,
        componentFunctions,
      );
      operations.add(
        ComponentCanonicalAdapterOperation._(
          plan: plan,
          callback: callbacks.$1,
          postReturnCallback: callbacks.$2,
          callState: callState,
          asyncHost: endpointBindings ?? asyncValueBindingSet ?? asyncHost,
          borrowLowering: borrowLowering,
          directValueSupported: _supportsDirectValuePlan(plan),
          memoryValueSupported: _supportsMemoryValuePlan(plan),
        ),
      );
    }
    return ComponentCanonicalAdapterProgram(
      operations: List<ComponentCanonicalAdapterOperation>.unmodifiable(
        operations,
      ),
    );
  }
}

(ComponentCanonicalAdapterCallback, ComponentCanonicalAdapterCallback?)
_adapterCallbacks(
  ComponentCanonicalAdapterPlan plan,
  Map<int, ComponentCanonicalAdapterCallback> coreFunctions,
  Map<int, ComponentCanonicalAdapterCallback> componentFunctions,
) {
  final (index, functions, label) = switch (plan.kind) {
    ComponentCanonicalKind.lift => (
      plan.definition.coreFunctionIndex,
      coreFunctions,
      'core',
    ),
    ComponentCanonicalKind.lower => (
      plan.definition.functionIndex,
      componentFunctions,
      'component',
    ),
    _ => throw UnsupportedError(
      'Component canonical ${plan.kind.name} is not an adapter.',
    ),
  };
  final callback = index == null ? null : functions[index];
  if (callback == null) {
    throw StateError(
      'Missing $label function callback for canonical adapter index '
      '${plan.canonicalIndex}: $index.',
    );
  }
  return (
    callback,
    plan.kind == ComponentCanonicalKind.lift
        ? _postReturnCallback(plan, coreFunctions)
        : null,
  );
}

ComponentCanonicalAdapterCallback? _postReturnCallback(
  ComponentCanonicalAdapterPlan plan,
  Map<int, ComponentCanonicalAdapterCallback> coreFunctions,
) {
  final index = plan.postReturnIndex;
  if (index == null) {
    return null;
  }
  final callback = coreFunctions[index];
  if (callback == null) {
    throw StateError(
      'Missing post-return core function callback for canonical adapter index '
      '${plan.canonicalIndex}: $index.',
    );
  }
  return callback;
}

/// Canonical-indexed executable direct value adapter program.
final class ComponentCanonicalAdapterProgram {
  /// Creates a canonical adapter program from ordered [operations].
  ComponentCanonicalAdapterProgram({required this.operations})
    : _operationsByCanonicalIndex = _indexOperations(operations),
      _callStates = {for (final operation in operations) operation._callState};

  /// Adapter operations in prepared plan order.
  final List<ComponentCanonicalAdapterOperation> operations;

  final Map<int, ComponentCanonicalAdapterOperation>
  _operationsByCanonicalIndex;
  final Set<_ComponentCanonicalCallState> _callStates;

  /// Checks whether a builtin may leave this program's component instance.
  void requireMayLeave(int canonicalIndex) {
    for (final state in _callStates) {
      state.requireMayLeave(canonicalIndex);
    }
  }

  /// Invokes the adapter operation at [canonicalIndex].
  Object? invoke(int canonicalIndex, List<Object?> args) {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.invoke(args);
  }

  /// Invokes the adapter operation at [canonicalIndex] asynchronously.
  Future<Object?> invokeAsync(int canonicalIndex, List<Object?> args) async {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.invokeAsync(args);
  }

  /// Invokes an adapter operation through flat Canonical ABI scalar values.
  List<Object?> invokeFlat(
    int canonicalIndex,
    List<Object?> flatArgs, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.invokeFlat(flatArgs, memory: memory, realloc: realloc);
  }

  /// Invokes an adapter operation asynchronously through flat Canonical ABI
  /// scalar values.
  Future<List<Object?>> invokeFlatAsync(
    int canonicalIndex,
    List<Object?> flatArgs, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) async {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.invokeFlatAsync(
      flatArgs,
      memory: memory,
      realloc: realloc,
    );
  }

  /// Invokes a lowered component function through its canonical core ABI.
  ///
  /// Unlike [invokeFlat], this applies the Canonical ABI indirect parameter and
  /// result rules used by an actual core Wasm caller.
  List<Object?> invokeLoweredCore(
    int canonicalIndex,
    List<Object?> coreArgs, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.invokeLoweredCore(
      coreArgs,
      memory: memory,
      realloc: realloc,
    );
  }

  /// Invokes a lowered component function through its canonical core ABI and
  /// waits for an asynchronous host callback when necessary.
  Future<List<Object?>> invokeLoweredCoreAsync(
    int canonicalIndex,
    List<Object?> coreArgs, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) async {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.invokeLoweredCoreAsync(
      coreArgs,
      memory: memory,
      realloc: realloc,
    );
  }

  /// Starts an async canonical lower without waiting for its component
  /// callback to resolve.
  ComponentCanonicalAsyncLowerCall startAsyncLowerCore(
    int canonicalIndex,
    List<Object?> coreArgs, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.startAsyncLowerCore(
      coreArgs,
      memory: memory,
      realloc: realloc,
    );
  }

  /// Invokes a lifted core function from direct component values.
  Object? invokeLiftedCore(
    int canonicalIndex,
    List<Object?> args, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.invokeLiftedCore(args, memory: memory, realloc: realloc);
  }

  /// Invokes a lifted core function from direct component values and waits for
  /// an asynchronous core callback when necessary.
  Future<Object?> invokeLiftedCoreAsync(
    int canonicalIndex,
    List<Object?> args, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) async {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.invokeLiftedCoreAsync(
      args,
      memory: memory,
      realloc: realloc,
    );
  }

  /// Lowers component [args] into the core parameters of an async lift.
  List<Object?> prepareAsyncLiftCoreArgs(
    int canonicalIndex,
    List<Object?> args, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.prepareAsyncLiftCoreArgs(
      args,
      memory: memory,
      realloc: realloc,
    );
  }

  /// Lifts the flat value captured by `task.return` for an async lift.
  Object? finishAsyncLiftResult(
    int canonicalIndex,
    Object? taskResult, {
    wasm.Memory? memory,
  }) {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.finishAsyncLiftResult(taskResult, memory: memory);
  }

  /// Invokes an adapter operation by loading parameters from canonical memory.
  Object? invokeWithMemory(
    int canonicalIndex,
    wasm.Memory memory,
    List<int> paramPointers, {
    int? resultPointer,
    ComponentCanonicalRealloc? realloc,
  }) {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.invokeWithMemory(
      memory,
      paramPointers,
      resultPointer: resultPointer,
      realloc: realloc,
    );
  }

  /// Invokes an adapter operation asynchronously by loading parameters from
  /// canonical memory.
  Future<Object?> invokeWithMemoryAsync(
    int canonicalIndex,
    wasm.Memory memory,
    List<int> paramPointers, {
    int? resultPointer,
    ComponentCanonicalRealloc? realloc,
  }) async {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError(
        'Unknown component canonical adapter index: $canonicalIndex.',
      );
    }
    return operation.invokeWithMemoryAsync(
      memory,
      paramPointers,
      resultPointer: resultPointer,
      realloc: realloc,
    );
  }
}

/// One in-flight async canonical lower call.
final class ComponentCanonicalAsyncLowerCall {
  const ComponentCanonicalAsyncLowerCall._({
    required ComponentCanonicalAdapterOperation operation,
    required this.result,
    void Function()? releaseBorrows,
    required int? resultPointer,
    required wasm.Memory? memory,
    required ComponentCanonicalRealloc? realloc,
  }) : _releaseBorrows = releaseBorrows,
       _operation = operation,
       _resultPointer = resultPointer,
       _memory = memory,
       _realloc = realloc;

  final void Function()? _releaseBorrows;
  final ComponentCanonicalAdapterOperation _operation;
  final int? _resultPointer;
  final wasm.Memory? _memory;
  final ComponentCanonicalRealloc? _realloc;

  /// Immediate value or future returned by the component callback.
  final FutureOr<Object?> result;

  /// Lowers [value] into the caller-provided result storage.
  void complete(Object? value) {
    final flat = _operation._storeLoweredCoreResult(
      value,
      _resultPointer,
      _memory,
      _realloc,
    );
    if (flat.isNotEmpty) {
      throw StateError(
        'Async canonical lower unexpectedly produced direct core results.',
      );
    }
  }
}

Map<int, ComponentCanonicalAdapterOperation> _indexOperations(
  List<ComponentCanonicalAdapterOperation> operations,
) {
  final byCanonicalIndex = <int, ComponentCanonicalAdapterOperation>{};
  for (final operation in operations) {
    final canonicalIndex = operation.canonicalIndex;
    if (byCanonicalIndex.containsKey(canonicalIndex)) {
      throw StateError(
        'Duplicate component canonical adapter index: $canonicalIndex.',
      );
    }
    byCanonicalIndex[canonicalIndex] = operation;
  }
  return Map<int, ComponentCanonicalAdapterOperation>.unmodifiable(
    byCanonicalIndex,
  );
}

/// Executable direct value canonical adapter operation.
final class ComponentCanonicalAdapterOperation {
  ComponentCanonicalAdapterOperation._({
    required this.plan,
    required ComponentCanonicalAdapterCallback callback,
    required ComponentCanonicalAdapterCallback? postReturnCallback,
    required _ComponentCanonicalCallState callState,
    required ComponentAsyncEndpointBindings? asyncHost,
    required ComponentCanonicalBorrowLoweringFactory? borrowLowering,
    required bool directValueSupported,
    required bool memoryValueSupported,
  }) : _callback = callback,
       _postReturnCallback = postReturnCallback,
       _callState = callState,
       _asyncHost = asyncHost is ComponentCanonicalHandleBindings
           ? asyncHost.forCanonicalAdapter(plan.canonicalIndex)
           : asyncHost,
       _borrowLowering = borrowLowering,
       _directValueSupported = directValueSupported,
       _memoryValueSupported = memoryValueSupported;

  /// Adapter generation plan this operation executes.
  final ComponentCanonicalAdapterPlan plan;

  final ComponentCanonicalAdapterCallback _callback;
  final ComponentCanonicalAdapterCallback? _postReturnCallback;
  final _ComponentCanonicalCallState _callState;
  final ComponentAsyncEndpointBindings? _asyncHost;
  final ComponentCanonicalBorrowLoweringFactory? _borrowLowering;
  final bool _directValueSupported;
  final bool _memoryValueSupported;
  late final bool _hasHandles =
      plan.hasResourceHandles ||
      plan.params.any(
        (value) =>
            value.flatLayout != null &&
            _flatLayoutContainsHandle(value.flatLayout!),
      ) ||
      (plan.result?.flatLayout != null &&
          _flatLayoutContainsHandle(plan.result!.flatLayout!));

  /// Canonical adapter kind.
  ComponentCanonicalKind get kind => plan.kind;

  /// Canonical definition index.
  int get canonicalIndex => plan.canonicalIndex;

  /// Invokes the adapter with direct component values.
  Object? invoke(List<Object?> args) {
    _requireMayLeaveForLower();
    _checkSyncInvokeSupported('direct value invocation', 'invokeAsync');
    _checkDirectInvokeSupported();
    final validatedArgs = _validateDirectArgs(args);
    final lowering = _openBorrowLowering();
    try {
      final directArgs = _lowerBorrowArguments(validatedArgs, lowering);
      final result = _callback(List<Object?>.unmodifiable(directArgs));
      return _validateDirectResult(result);
    } finally {
      lowering?.close();
    }
  }

  /// Invokes the adapter asynchronously with direct component values.
  Future<Object?> invokeAsync(List<Object?> args) async {
    _requireMayLeaveForLower();
    _checkDirectInvokeSupported();
    final validatedArgs = _validateDirectArgs(args);
    final lowering = _openBorrowLowering();
    try {
      final directArgs = _lowerBorrowArguments(validatedArgs, lowering);
      final result = await _callback(List<Object?>.unmodifiable(directArgs));
      return _validateDirectResult(result);
    } finally {
      lowering?.close();
    }
  }

  List<Object?> _validateDirectArgs(List<Object?> args) {
    if (args.length != plan.params.length) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex expected '
        '${plan.params.length} arguments, got ${args.length}.',
      );
    }
    return List<Object?>.generate(
      plan.params.length,
      (index) => _validateDirectValue(plan.params[index], args[index]),
      growable: false,
    );
  }

  Object? _validateDirectResult(Object? result) {
    final resultPlan = plan.result;
    if (resultPlan == null) {
      if (result != null) {
        throw StateError(
          'Component canonical adapter index $canonicalIndex expected no result.',
        );
      }
      return null;
    }
    return _validateDirectValue(resultPlan, result);
  }

  /// Invokes the adapter through flat Canonical ABI scalar values.
  List<Object?> invokeFlat(
    List<Object?> flatArgs, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    _requireMayLeaveForLower();
    _checkSyncInvokeSupported('flat value invocation', 'invokeFlatAsync');
    final args = _loadFlatArgs(flatArgs, memory);
    final lowering = _openBorrowLowering();
    try {
      final callbackArgs = _lowerBorrowArguments(args, lowering);
      final result = _invokeFlatCallback(callbackArgs);
      return _storeFlatResult(result, memory, _guardRealloc(realloc));
    } finally {
      lowering?.close();
    }
  }

  /// Invokes the adapter asynchronously through flat Canonical ABI scalar
  /// values.
  Future<List<Object?>> invokeFlatAsync(
    List<Object?> flatArgs, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) async {
    _requireMayLeaveForLower();
    final args = _loadFlatArgs(flatArgs, memory);
    final lowering = _openBorrowLowering();
    try {
      final callbackArgs = _lowerBorrowArguments(args, lowering);
      final result = await _invokeFlatCallbackAsync(callbackArgs);
      return _storeFlatResult(result, memory, _guardRealloc(realloc));
    } finally {
      lowering?.close();
    }
  }

  /// Invokes this lowered function using the core signature produced by the
  /// Canonical ABI flattening algorithm.
  List<Object?> invokeLoweredCore(
    List<Object?> coreArgs, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    return _withHandleCall(() {
      _requireLoweredCoreOperation();
      _requireMayLeaveForLower();
      _checkSyncInvokeSupported(
        'lowered core invocation',
        'invokeLoweredCoreAsync',
      );
      final invocation = _loadLoweredCoreArgs(coreArgs, memory);
      final result = _invokeFlatCallback(invocation.args);
      return _storeLoweredCoreResult(
        result,
        invocation.resultPointer,
        memory,
        _guardRealloc(realloc),
      );
    });
  }

  /// Invokes this lowered function using the core signature produced by the
  /// Canonical ABI flattening algorithm and waits for the host callback.
  Future<List<Object?>> invokeLoweredCoreAsync(
    List<Object?> coreArgs, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) async {
    return await _withHandleCall(() async {
      _requireLoweredCoreOperation();
      _requireMayLeaveForLower();
      final invocation = _loadLoweredCoreArgs(coreArgs, memory);
      final result = await _invokeFlatCallbackAsync(invocation.args);
      return _storeLoweredCoreResult(
        result,
        invocation.resultPointer,
        memory,
        _guardRealloc(realloc),
      );
    });
  }

  /// Starts this async lowered function and returns before a future callback
  /// resolves.
  ComponentCanonicalAsyncLowerCall startAsyncLowerCore(
    List<Object?> coreArgs, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    void Function()? release;
    return _withHandleCall(() {
      _requireLoweredCoreOperation();
      if (!plan.isAsync) {
        throw StateError(
          'Component canonical adapter index $canonicalIndex is not async.',
        );
      }
      _requireMayLeaveForLower();
      final invocation = _loadLoweredCoreArgs(coreArgs, memory);
      final result = _callback(List<Object?>.unmodifiable(invocation.args));
      return ComponentCanonicalAsyncLowerCall._(
        operation: this,
        releaseBorrows: () => release?.call(),
        result: result,
        resultPointer: invocation.resultPointer,
        memory: memory,
        realloc: _guardRealloc(realloc),
      );
    }, retain: (close) => release = close);
  }

  /// Invokes this lifted function through the core signature produced by the
  /// Canonical ABI flattening algorithm.
  Object? invokeLiftedCore(
    List<Object?> args, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    _requireLiftedCoreOperation();
    _checkSyncInvokeSupported(
      'lifted core invocation',
      'invokeLiftedCoreAsync',
    );
    final lowering = _openBorrowLowering();
    try {
      final coreArgs = _storeLiftedCoreArgs(
        args,
        memory,
        _guardRealloc(realloc),
        lowering,
      );
      final result = _callback(List<Object?>.unmodifiable(coreArgs));
      final lifted = _loadLiftedCoreResult(result, memory);
      try {
        _invokePostReturn(result);
      } catch (_) {
        try {
          _discardLiftedResult(lifted);
        } catch (_) {
          // Preserve the post-return failure after releasing undelivered owners.
        }
        rethrow;
      }
      return lifted;
    } finally {
      lowering?.close();
    }
  }

  /// Invokes this lifted function through its canonical core signature and
  /// waits for an asynchronous core callback when necessary.
  Future<Object?> invokeLiftedCoreAsync(
    List<Object?> args, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) async {
    _requireLiftedCoreOperation();
    final lowering = _openBorrowLowering();
    try {
      final coreArgs = _storeLiftedCoreArgs(
        args,
        memory,
        _guardRealloc(realloc),
        lowering,
      );
      final result = await _callback(List<Object?>.unmodifiable(coreArgs));
      final lifted = _loadLiftedCoreResult(result, memory);
      try {
        await _invokePostReturnAsync(result);
      } catch (_) {
        try {
          _discardLiftedResult(lifted);
        } catch (_) {
          // Preserve the post-return failure after releasing undelivered owners.
        }
        rethrow;
      }
      return lifted;
    } finally {
      lowering?.close();
    }
  }

  /// Lowers component arguments for a stackless async canonical lift.
  List<Object?> prepareAsyncLiftCoreArgs(
    List<Object?> args, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    _requireLiftedCoreOperation();
    if (!plan.isAsync) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex is not async.',
      );
    }
    final lowering = _openBorrowLowering();
    try {
      if (lowering?.isCallScoped ?? false) {
        throw StateError(
          'Component canonical adapter index $canonicalIndex requires '
          'an active task to lower borrows for a stackless async lift.',
        );
      }
      return _storeLiftedCoreArgs(
        args,
        memory,
        _guardRealloc(realloc),
        lowering,
      );
    } finally {
      lowering?.close();
    }
  }

  /// Lifts an async canonical lift result captured by `task.return`.
  Object? finishAsyncLiftResult(
    Object? taskResult, {
    wasm.Memory? memory,
  }) => _withHandleLifting(() {
    _requireLiftedCoreOperation();
    if (!plan.isAsync) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex is not async.',
      );
    }
    final resultPlan = plan.result;
    if (resultPlan == null) {
      if (taskResult != null) {
        throw StateError(
          'Component canonical adapter index $canonicalIndex expected no async result.',
        );
      }
      return null;
    }
    final flatLength = resultPlan.flatLength;
    if (flatLength == null) {
      throw UnsupportedError(
        'Component canonical adapter value ${resultPlan.path} does not '
        'support a flat async result.',
      );
    }
    if (flatLength > _canonicalMaxFlatParams) {
      final memoryRef = memory;
      if (memoryRef == null) {
        throw StateError(
          'Component canonical adapter index $canonicalIndex requires '
          'memory for its indirect task.return result.',
        );
      }
      return _loadIndirectValue(
        resultPlan,
        memoryRef,
        _requireCorePointer(taskResult, 'task.return result'),
        'task.return result',
      );
    }
    final flatArgs = taskResult is List<Object?>
        ? taskResult
        : <Object?>[taskResult];
    final loaded = _loadFlatValue(
      resultPlan,
      flatArgs,
      0,
      memory,
      plan.stringEncoding,
      _asyncHost,
    );
    if (loaded.nextOffset != flatArgs.length) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex returned '
        '${flatArgs.length} async scalars; consumed ${loaded.nextOffset}.',
      );
    }
    return loaded.value;
  });

  /// Invokes the adapter with parameter/result values stored in memory.
  Object? invokeWithMemory(
    wasm.Memory memory,
    List<int> paramPointers, {
    int? resultPointer,
    ComponentCanonicalRealloc? realloc,
  }) {
    _requireMayLeaveForLower();
    _checkSyncInvokeSupported(
      'memory-backed invocation',
      'invokeWithMemoryAsync',
    );
    _checkMemoryInvokeSupported();
    final loadedArgs = _loadMemoryArgs(memory, paramPointers);
    final lowering = _openBorrowLowering();
    try {
      final args = _lowerBorrowArguments(loadedArgs, lowering);
      final result = _callback(List<Object?>.unmodifiable(args));
      return _storeMemoryResult(
        memory,
        result,
        resultPointer: resultPointer,
        realloc: _guardRealloc(realloc),
      );
    } finally {
      lowering?.close();
    }
  }

  /// Invokes the adapter asynchronously with parameter/result values stored in
  /// memory.
  Future<Object?> invokeWithMemoryAsync(
    wasm.Memory memory,
    List<int> paramPointers, {
    int? resultPointer,
    ComponentCanonicalRealloc? realloc,
  }) async {
    _requireMayLeaveForLower();
    _checkMemoryInvokeSupported();
    final loadedArgs = _loadMemoryArgs(memory, paramPointers);
    final lowering = _openBorrowLowering();
    try {
      final args = _lowerBorrowArguments(loadedArgs, lowering);
      final result = await _callback(List<Object?>.unmodifiable(args));
      return _storeMemoryResult(
        memory,
        result,
        resultPointer: resultPointer,
        realloc: _guardRealloc(realloc),
      );
    } finally {
      lowering?.close();
    }
  }

  List<Object?> _loadFlatArgs(List<Object?> flatArgs, wasm.Memory? memory) =>
      _withHandleLifting(() {
        var offset = 0;
        final args = <Object?>[];
        for (final param in plan.params) {
          final next = _loadFlatValue(
            param,
            flatArgs,
            offset,
            memory,
            plan.stringEncoding,
            _asyncHost,
          );
          args.add(next.value);
          offset = next.nextOffset;
        }
        if (offset != flatArgs.length) {
          throw StateError(
            'Component canonical adapter index $canonicalIndex expected '
            '$offset flat arguments, got ${flatArgs.length}.',
          );
        }
        return args;
      });

  List<Object?> _storeLiftedCoreArgs(
    List<Object?> args,
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
    ComponentCanonicalBorrowLowering? lowering,
  ) => _withHandleLowering(() {
    final directArgs = _lowerBorrowArguments(
      _validateDirectArgs(args),
      lowering,
    );
    if (_flatParamCount() > _canonicalMaxFlatParams) {
      final memoryRef = memory;
      final reallocRef = realloc;
      if (memoryRef == null || reallocRef == null) {
        throw StateError(
          'Component canonical adapter index $canonicalIndex requires '
          'memory and realloc for indirect lifted core parameters.',
        );
      }
      var alignment = 1;
      var byteLength = 0;
      for (final param in plan.params) {
        final layout = _requireIndirectMemoryLayout(param, 'parameter');
        alignment = alignment < layout.alignment ? layout.alignment : alignment;
        byteLength = _alignCanonicalOffset(byteLength, layout.alignment);
        byteLength += layout.byteLength;
      }
      byteLength = _alignCanonicalOffset(byteLength, alignment);
      final pointer = reallocRef(0, 0, alignment, byteLength);
      _checkAllocatedMemoryRange(
        memoryRef,
        pointer,
        byteLength,
        alignment,
        'canonical[$canonicalIndex] indirect parameters',
      );
      var offset = 0;
      for (var index = 0; index < plan.params.length; index++) {
        final param = plan.params[index];
        final layout = _requireIndirectMemoryLayout(param, 'parameter');
        offset = _alignCanonicalOffset(offset, layout.alignment);
        _storeIndirectValue(
          param,
          directArgs[index],
          memoryRef,
          pointer + offset,
          reallocRef,
        );
        offset += layout.byteLength;
      }
      return <Object?>[pointer];
    }
    final flatArgs = <Object?>[];
    for (var index = 0; index < plan.params.length; index++) {
      flatArgs.addAll(
        _storeFlatValue(
          plan.params[index],
          directArgs[index],
          memory,
          realloc,
          plan.stringEncoding,
          _asyncHost,
        ),
      );
    }
    return flatArgs;
  });

  Object? _loadLiftedCoreResult(Object? coreResult, wasm.Memory? memory) =>
      _withHandleLifting(() {
        final resultPlan = plan.result;
        if (resultPlan == null) {
          if (coreResult != null) {
            throw StateError(
              'Component canonical adapter index $canonicalIndex expected no '
              'core result.',
            );
          }
          return null;
        }
        final flatLength = resultPlan.flatLength;
        if (flatLength == null) {
          throw UnsupportedError(
            'Component canonical adapter value ${resultPlan.path} does not '
            'support a flat core result.',
          );
        }
        if (flatLength > _canonicalMaxFlatResults) {
          final memoryRef = memory;
          if (memoryRef == null) {
            throw StateError(
              'Component canonical adapter index $canonicalIndex requires '
              'memory for its indirect lifted core result.',
            );
          }
          return _loadIndirectValue(
            resultPlan,
            memoryRef,
            _requireCorePointer(coreResult, 'result'),
            'result',
          );
        }
        final flatResults = flatLength == 0
            ? const <Object?>[]
            : <Object?>[coreResult];
        final loaded = _loadFlatValue(
          resultPlan,
          flatResults,
          0,
          memory,
          plan.stringEncoding,
          _asyncHost,
        );
        if (loaded.nextOffset != flatResults.length) {
          throw StateError(
            'Component canonical adapter index $canonicalIndex consumed '
            '${loaded.nextOffset} core results, got ${flatResults.length}.',
          );
        }
        return loaded.value;
      });

  ({int alignment, int byteLength}) _requireIndirectMemoryLayout(
    ComponentCanonicalAdapterValuePlan valuePlan,
    String role,
  ) {
    final codec = valuePlan.memoryCodec;
    if (codec != null) {
      return (alignment: codec.alignment, byteLength: codec.byteLength);
    }
    final flatLayout = valuePlan.flatLayout;
    final memoryLayout = flatLayout == null
        ? null
        : _flatHandleMemoryLayout(flatLayout);
    if (memoryLayout == null) {
      throw UnsupportedError(
        'Component canonical adapter value ${valuePlan.path} does not '
        'support an indirect $role.',
      );
    }
    return memoryLayout;
  }

  Object? _loadIndirectValue(
    ComponentCanonicalAdapterValuePlan valuePlan,
    wasm.Memory memory,
    int pointer,
    String role,
  ) {
    final codec = valuePlan.memoryCodec;
    if (codec != null) {
      final value = codec.load(
        memory,
        pointer,
        stringEncoding: plan.stringEncoding,
      );
      final flatLayout = valuePlan.flatLayout;
      return flatLayout != null && _flatLayoutContainsHandle(flatLayout)
          ? _liftAsyncHandlesFromMemory(
              flatLayout,
              valuePlan.path,
              value,
              _asyncHost,
            )
          : value;
    }
    final flatLayout = valuePlan.flatLayout;
    final memoryLayout = flatLayout == null
        ? null
        : _flatHandleMemoryLayout(flatLayout);
    if (flatLayout == null || memoryLayout == null) {
      throw UnsupportedError(
        'Component canonical adapter value ${valuePlan.path} does not '
        'support an indirect $role.',
      );
    }
    return _loadFlatHandleMemory(
      flatLayout,
      valuePlan.path,
      memory,
      pointer,
      memoryLayout,
      plan.stringEncoding,
      _asyncHost,
    );
  }

  void _storeIndirectValue(
    ComponentCanonicalAdapterValuePlan valuePlan,
    Object? value,
    wasm.Memory memory,
    int pointer,
    ComponentCanonicalRealloc? realloc,
  ) {
    final codec = valuePlan.memoryCodec;
    if (codec != null) {
      final flatLayout = valuePlan.flatLayout;
      final hasAsyncHandles =
          flatLayout != null && _flatLayoutContainsHandle(flatLayout);
      if (hasAsyncHandles) {
        _checkAllocatedMemoryRange(
          memory,
          pointer,
          codec.byteLength,
          codec.alignment,
          valuePlan.path,
        );
        _validateFlatDirectValue(flatLayout, valuePlan.path, value);
      }
      final memoryValue = hasAsyncHandles
          ? _lowerAsyncHandlesForMemory(
              flatLayout,
              valuePlan.path,
              value,
              _asyncHost,
            )
          : value;
      codec.store(
        memory,
        pointer,
        memoryValue,
        realloc: realloc,
        stringEncoding: plan.stringEncoding,
      );
      return;
    }
    final flatLayout = valuePlan.flatLayout;
    final memoryLayout = flatLayout == null
        ? null
        : _flatHandleMemoryLayout(flatLayout);
    if (flatLayout == null || memoryLayout == null) {
      throw UnsupportedError(
        'Component canonical adapter value ${valuePlan.path} does not '
        'support an indirect value.',
      );
    }
    _storeFlatHandleMemory(
      flatLayout,
      valuePlan.path,
      value,
      memory,
      pointer,
      memoryLayout,
      _asyncHost,
    );
  }

  void _discardLiftedResult(Object? value) {
    final layout = plan.result?.flatLayout;
    final bindings = _asyncHost;
    if (layout != null && bindings is ComponentCanonicalValueDiscard) {
      (bindings as ComponentCanonicalValueDiscard).discardCanonicalValue(
        layout,
        value,
      );
    }
  }

  void _invokePostReturn(Object? coreResult) {
    final callback = _postReturnCallback;
    if (callback == null) {
      return;
    }
    final result = _callState.withLeavingBlocked(
      () => callback(
        List<Object?>.unmodifiable(_liftedCoreResultArgs(coreResult)),
      ),
    );
    if (result is Future) {
      throw UnsupportedError(
        'Component canonical adapter index $canonicalIndex has an '
        'async post-return callback; use invokeLiftedCoreAsync.',
      );
    }
    if (result != null) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex post-return '
        'returned an unexpected value.',
      );
    }
  }

  Future<void> _invokePostReturnAsync(Object? coreResult) async {
    final callback = _postReturnCallback;
    if (callback == null) {
      return;
    }
    final result = await _callState.withLeavingBlockedAsync(
      () => callback(
        List<Object?>.unmodifiable(_liftedCoreResultArgs(coreResult)),
      ),
    );
    if (result != null) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex post-return '
        'returned an unexpected value.',
      );
    }
  }

  List<Object?> _liftedCoreResultArgs(Object? coreResult) {
    final flatLength = plan.result?.flatLength ?? 0;
    return flatLength == 0 ? const <Object?>[] : <Object?>[coreResult];
  }

  ({List<Object?> args, int? resultPointer}) _loadLoweredCoreArgs(
    List<Object?> coreArgs,
    wasm.Memory? memory,
  ) {
    final flatParamCount = _flatParamCount();
    final maxFlatParams = plan.isAsync
        ? _canonicalMaxFlatAsyncLowerParams
        : _canonicalMaxFlatParams;
    final paramsIndirect = flatParamCount > maxFlatParams;
    final resultIndirect = _resultIsIndirect();
    final expectedCoreArgCount =
        (paramsIndirect ? 1 : flatParamCount) + (resultIndirect ? 1 : 0);
    if (coreArgs.length != expectedCoreArgCount) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex expected '
        '$expectedCoreArgCount lowered core arguments, got ${coreArgs.length}.',
      );
    }

    final resultPointer = resultIndirect
        ? _requireCorePointer(coreArgs.last, 'result')
        : null;
    final args = paramsIndirect
        ? _loadIndirectParams(
            _requireCorePointer(coreArgs.first, 'parameter'),
            memory,
          )
        : _loadFlatArgs(coreArgs.sublist(0, flatParamCount), memory);
    return (args: args, resultPointer: resultPointer);
  }

  List<Object?> _loadIndirectParams(int pointer, wasm.Memory? memory) =>
      _withHandleLifting(() {
        if (memory == null) {
          throw StateError(
            'Component canonical adapter index $canonicalIndex requires memory '
            'for indirect parameters.',
          );
        }
        var offset = 0;
        final args = <Object?>[];
        for (final param in plan.params) {
          final layout = _requireIndirectMemoryLayout(param, 'parameter');
          offset = _alignCanonicalOffset(offset, layout.alignment);
          args.add(
            _loadIndirectValue(param, memory, pointer + offset, 'parameter'),
          );
          offset += layout.byteLength;
        }
        return args;
      });

  List<Object?> _storeLoweredCoreResult(
    Object? result,
    int? resultPointer,
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  ) => _withHandleLowering(() {
    if (!_resultIsIndirect()) {
      return _storeFlatResult(result, memory, realloc);
    }
    final resultPlan = plan.result!;
    if (memory == null || resultPointer == null) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex requires memory '
        'and a result pointer for its indirect result.',
      );
    }
    _storeIndirectValue(resultPlan, result, memory, resultPointer, realloc);
    return const <Object?>[];
  });

  int _flatParamCount() {
    var count = 0;
    for (final param in plan.params) {
      final length = param.flatLength;
      if (length == null) {
        throw UnsupportedError(
          'Component canonical adapter value ${param.path} does not '
          'support flat core parameters.',
        );
      }
      count += length;
    }
    return count;
  }

  bool _resultIsIndirect() {
    final result = plan.result;
    if (result == null) {
      return false;
    }
    final length = result.flatLength;
    if (length == null) {
      throw UnsupportedError(
        'Component canonical adapter value ${result.path} does not '
        'support a flat core result.',
      );
    }
    final maxFlatResults = plan.isAsync && kind == ComponentCanonicalKind.lower
        ? 0
        : _canonicalMaxFlatResults;
    return length > maxFlatResults;
  }

  int _requireCorePointer(Object? value, String role) {
    if (value is! int) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex expected a '
        'canonical u32 $role pointer, got $value.',
      );
    }
    return value.toUnsigned(32);
  }

  T _withHandleLifting<T>(T Function() callback) {
    final host = _asyncHost;
    return _hasHandles && host is ComponentCanonicalHandleBindings
        ? host.withHandleLifting(callback)
        : callback();
  }

  T _withHandleLowering<T>(T Function() callback) {
    final host = _asyncHost;
    return _hasHandles && host is ComponentCanonicalHandleBindings
        ? host.withHandleLowering(callback)
        : callback();
  }

  T _withHandleCall<T>(
    T Function() callback, {
    void Function(void Function() close)? retain,
  }) {
    final host = _asyncHost;
    return host is ComponentCanonicalHandleBindings
        ? host.withHandleCall(callback, retain: retain)
        : callback();
  }

  void _requireLoweredCoreOperation() {
    if (kind != ComponentCanonicalKind.lower) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex is not a '
        'canonical lower operation.',
      );
    }
  }

  void _requireLiftedCoreOperation() {
    if (kind != ComponentCanonicalKind.lift) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex is not a '
        'canonical lift operation.',
      );
    }
  }

  void _requireMayLeaveForLower() {
    if (kind == ComponentCanonicalKind.lower) {
      _callState.requireMayLeave(canonicalIndex);
    }
  }

  ComponentCanonicalRealloc? _guardRealloc(ComponentCanonicalRealloc? realloc) {
    if (realloc == null) {
      return null;
    }
    return (oldPointer, oldSize, alignment, newSize) =>
        _callState.withLeavingBlocked(
          () => realloc(oldPointer, oldSize, alignment, newSize),
        );
  }

  ComponentCanonicalBorrowLowering? _openBorrowLowering() {
    if (_asyncHost is ComponentCanonicalHandleBindings) return null;
    if (kind != ComponentCanonicalKind.lift ||
        !plan.resourceUses.any(
          (use) => use.handleKind == ComponentResourceHandleKind.borrow,
        )) {
      return null;
    }
    return _borrowLowering?.call(plan.isAsync);
  }

  List<Object?> _lowerBorrowArguments(
    List<Object?> args,
    ComponentCanonicalBorrowLowering? lowering,
  ) {
    if (lowering == null) {
      return args;
    }
    return List<Object?>.generate(plan.params.length, (index) {
      final valuePlan = plan.params[index];
      if (!valuePlan.resourceUses.any(
        (use) => use.handleKind == ComponentResourceHandleKind.borrow,
      )) {
        return args[index];
      }
      final layout = valuePlan.flatLayout;
      if (layout == null) {
        throw UnsupportedError(
          'Component canonical adapter value ${valuePlan.path} cannot '
          'lower canonical borrows without a flat layout.',
        );
      }
      return _lowerCanonicalBorrowHandles(
        layout,
        valuePlan.path,
        args[index],
        lowering.lower,
      );
    }, growable: false);
  }

  List<Object?> _storeFlatResult(
    Object? result,
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  ) => _withHandleLowering(() {
    final resultPlan = plan.result;
    if (resultPlan == null) {
      if (result != null) {
        throw StateError(
          'Component canonical adapter index $canonicalIndex expected no result.',
        );
      }
      return const <Object?>[];
    }
    return _storeFlatValue(
      resultPlan,
      result,
      memory,
      realloc,
      plan.stringEncoding,
      _asyncHost,
    );
  });

  List<Object?> _loadMemoryArgs(wasm.Memory memory, List<int> paramPointers) {
    if (paramPointers.length != plan.params.length) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex expected '
        '${plan.params.length} memory parameter pointers, got '
        '${paramPointers.length}.',
      );
    }
    return List<Object?>.generate(
      plan.params.length,
      (index) => plan.params[index].memoryCodec!.load(
        memory,
        paramPointers[index],
        stringEncoding: plan.stringEncoding,
      ),
      growable: false,
    );
  }

  Object? _storeMemoryResult(
    wasm.Memory memory,
    Object? result, {
    required int? resultPointer,
    required ComponentCanonicalRealloc? realloc,
  }) {
    final resultPlan = plan.result;
    if (resultPlan == null) {
      if (result != null) {
        throw StateError(
          'Component canonical adapter index $canonicalIndex expected no result.',
        );
      }
      if (resultPointer != null) {
        throw StateError(
          'Component canonical adapter index $canonicalIndex expected no result pointer.',
        );
      }
      return null;
    }
    if (resultPointer == null) {
      throw StateError(
        'Component canonical adapter index $canonicalIndex requires a result pointer.',
      );
    }
    resultPlan.memoryCodec!.store(
      memory,
      resultPointer,
      result,
      realloc: realloc,
      stringEncoding: plan.stringEncoding,
    );
    return result;
  }

  void _checkSyncInvokeSupported(String mode, String asyncMethod) {
    if (!plan.isAsync) {
      return;
    }
    throw UnsupportedError(
      'Component canonical adapter index $canonicalIndex uses async; '
      'use $asyncMethod for $mode.',
    );
  }

  void _checkDirectInvokeSupported() {
    if (_directValueSupported) {
      return;
    }
    throw UnsupportedError(
      'Component canonical adapter index $canonicalIndex does not support direct value invocation.',
    );
  }

  void _checkMemoryInvokeSupported() {
    if (_memoryValueSupported) {
      return;
    }
    throw UnsupportedError(
      'Component canonical adapter index $canonicalIndex does not support memory-backed invocation.',
    );
  }

  Object? _invokeFlatCallback(List<Object?> args) {
    final result = _callback(List<Object?>.unmodifiable(args));
    final resultPlan = plan.result;
    if (resultPlan == null) {
      if (result != null) {
        throw StateError(
          'Component canonical adapter index $canonicalIndex expected no result.',
        );
      }
      return null;
    }
    return result;
  }

  Future<Object?> _invokeFlatCallbackAsync(List<Object?> args) async {
    final result = await _callback(List<Object?>.unmodifiable(args));
    final resultPlan = plan.result;
    if (resultPlan == null) {
      if (result != null) {
        throw StateError(
          'Component canonical adapter index $canonicalIndex expected no result.',
        );
      }
      return null;
    }
    return result;
  }
}

final class _ComponentCanonicalCallState {
  var _leavingBlockedDepth = 0;

  void requireMayLeave(int canonicalIndex) {
    if (_leavingBlockedDepth == 0) {
      return;
    }
    throw ComponentTrap(
      'cannot leave component instance',
      'Component canonical adapter index $canonicalIndex cannot leave '
          'the component instance during post-return or realloc.',
    );
  }

  T withLeavingBlocked<T>(T Function() callback) {
    _leavingBlockedDepth++;
    try {
      return callback();
    } finally {
      _leavingBlockedDepth--;
    }
  }

  Future<T> withLeavingBlockedAsync<T>(FutureOr<T> Function() callback) async {
    _leavingBlockedDepth++;
    try {
      return await callback();
    } finally {
      _leavingBlockedDepth--;
    }
  }
}

int _alignCanonicalOffset(int value, int alignment) {
  return ((value + alignment - 1) ~/ alignment) * alignment;
}

Object? _validateDirectValue(
  ComponentCanonicalAdapterValuePlan valuePlan,
  Object? value,
) {
  final memoryCodec = valuePlan.memoryCodec;
  final flatLayout = valuePlan.flatLayout;
  if (memoryCodec != null &&
      (flatLayout == null || !_flatLayoutContainsAsyncHandle(flatLayout))) {
    memoryCodec.validate(valuePlan.path, value);
    return value;
  }
  if (flatLayout?.kind == ComponentCanonicalAdapterFlatValueKind.resource) {
    return _flatResourceHandleToInt(flatLayout!, valuePlan.path, value);
  }
  if (flatLayout?.kind == ComponentCanonicalAdapterFlatValueKind.errorContext) {
    return _flatErrorContextHandleToInt(valuePlan.path, value);
  }
  if (flatLayout != null) {
    _validateFlatDirectValue(flatLayout, valuePlan.path, value);
    return value;
  }
  throw UnsupportedError(
    'Component canonical adapter value ${valuePlan.path} does not support direct values.',
  );
}

void _validateFlatDirectValue(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
) {
  final primitive = layout.primitive;
  if (primitive != null) {
    _componentPrimitiveToFlatValue(primitive, path, value);
    return;
  }
  switch (layout.kind) {
    case ComponentCanonicalAdapterFlatValueKind.stream:
      if (value is ComponentStream || value is ComponentReadableStream) {
        return;
      }
      break;
    case ComponentCanonicalAdapterFlatValueKind.future:
      if (value is ComponentFuture || value is ComponentReadableFuture) {
        return;
      }
      break;
    case ComponentCanonicalAdapterFlatValueKind.record:
    case ComponentCanonicalAdapterFlatValueKind.fixedList:
    case ComponentCanonicalAdapterFlatValueKind.tuple:
      final items = switch (value) {
        ComponentValueData()
            when value.kind == _flatCompositeValueDataKind(layout.kind) =>
          value.itemValues,
        List<Object?>()
            when layout.kind == ComponentCanonicalAdapterFlatValueKind.tuple =>
          value,
        _ => null,
      };
      if (items == null || items.length != layout.fields.length) {
        break;
      }
      for (var index = 0; index < items.length; index++) {
        final field = layout.fields[index];
        _validateFlatDirectValue(
          field.value,
          '$path.${field.label}',
          items[index],
        );
      }
      return;
    case ComponentCanonicalAdapterFlatValueKind.option:
      if (value is! ComponentValueData ||
          value.kind != ComponentValueDataKind.option) {
        break;
      }
      if (!_flatOptionIsSome(layout, path, value)) {
        if (value.payload == null) {
          return;
        }
        break;
      }
      final optionPayload = value.payload;
      if (optionPayload == null) {
        break;
      }
      _validateFlatDirectValue(layout.element!, '$path.some', optionPayload);
      return;
    case ComponentCanonicalAdapterFlatValueKind.result:
      if (value is! ComponentValueData ||
          value.kind != ComponentValueDataKind.result) {
        break;
      }
      final isOk = _flatResultIsOk(layout, path, value);
      final payloadLayout = isOk ? layout.ok : layout.error;
      final resultPayload = value.payload;
      if (payloadLayout == null) {
        if (resultPayload == null) {
          return;
        }
        break;
      }
      if (resultPayload == null) {
        break;
      }
      _validateFlatDirectValue(
        payloadLayout,
        '$path.${isOk ? 'ok' : 'error'}',
        resultPayload,
      );
      return;
    case ComponentCanonicalAdapterFlatValueKind.variant:
      if (value is! ComponentValueData ||
          value.kind != ComponentValueDataKind.variant) {
        break;
      }
      final index = _flatVariantCaseIndex(layout, path, value);
      final case_ = layout.cases[index];
      final variantPayload = value.payload;
      if (case_.value == null) {
        if (variantPayload == null) {
          return;
        }
        break;
      }
      if (variantPayload == null) {
        break;
      }
      _validateFlatDirectValue(
        case_.value!,
        '$path.${case_.label}',
        variantPayload,
      );
      return;
    case ComponentCanonicalAdapterFlatValueKind.list:
    case ComponentCanonicalAdapterFlatValueKind.map:
      final codec = layout.memoryCodec;
      if (_flatLayoutContainsAsyncHandle(layout)) {
        if (value is! ComponentValueData ||
            value.kind != _flatValueDataKind(layout.kind)) {
          break;
        }
        final items = value.itemValues;
        for (var index = 0; index < items.length; index++) {
          _validateFlatDirectValue(
            layout.element!,
            '$path[$index]',
            items[index],
          );
        }
        return;
      }
      if (codec != null) {
        codec.validate(path, value);
        return;
      }
      break;
    case ComponentCanonicalAdapterFlatValueKind.flags:
      _flatFlagsToBits(layout, path, value);
      return;
    case ComponentCanonicalAdapterFlatValueKind.enumeration:
      _flatEnumerationToIndex(layout, path, value);
      return;
    case ComponentCanonicalAdapterFlatValueKind.resource:
      _flatResourceHandleToInt(layout, path, value);
      return;
    case ComponentCanonicalAdapterFlatValueKind.errorContext:
      _flatErrorContextHandleToInt(path, value);
      return;
    case ComponentCanonicalAdapterFlatValueKind.primitive:
      break;
  }
  throw StateError(
    'Component canonical adapter value $path does not match '
    '${layout.kind.name}.',
  );
}

({Object? value, int nextOffset}) _loadFlatValue(
  ComponentCanonicalAdapterValuePlan valuePlan,
  List<Object?> flatArgs,
  int offset,
  wasm.Memory? memory,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final layout = valuePlan.flatLayout;
  if (layout == null) {
    throw UnsupportedError(
      'Component canonical adapter value ${valuePlan.path} does not support flat values.',
    );
  }
  return _loadFlatLayout(
    layout,
    valuePlan.path,
    flatArgs,
    offset,
    memory,
    stringEncoding,
    asyncHost,
  );
}

({Object? value, int nextOffset}) _loadFlatLayout(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  List<Object?> flatArgs,
  int offset,
  wasm.Memory? memory,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final primitive = layout.primitive;
  if (primitive == null) {
    return switch (layout.kind) {
      ComponentCanonicalAdapterFlatValueKind.record ||
      ComponentCanonicalAdapterFlatValueKind.tuple ||
      ComponentCanonicalAdapterFlatValueKind.fixedList => _loadFlatComposite(
        layout,
        path,
        flatArgs,
        offset,
        memory,
        stringEncoding,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.flags => _loadFlatFlags(
        layout,
        path,
        flatArgs,
        offset,
      ),
      ComponentCanonicalAdapterFlatValueKind.enumeration =>
        _loadFlatEnumeration(layout, path, flatArgs, offset),
      ComponentCanonicalAdapterFlatValueKind.list ||
      ComponentCanonicalAdapterFlatValueKind.map => _loadFlatList(
        layout,
        path,
        flatArgs,
        offset,
        memory,
        stringEncoding,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.option => _loadFlatOption(
        layout,
        path,
        flatArgs,
        offset,
        memory,
        stringEncoding,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.result => _loadFlatResult(
        layout,
        path,
        flatArgs,
        offset,
        memory,
        stringEncoding,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.variant => _loadFlatVariant(
        layout,
        path,
        flatArgs,
        offset,
        memory,
        stringEncoding,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.resource => _loadFlatResource(
        layout,
        path,
        flatArgs,
        offset,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.errorContext =>
        _loadFlatErrorContext(path, flatArgs, offset, asyncHost),
      ComponentCanonicalAdapterFlatValueKind.stream ||
      ComponentCanonicalAdapterFlatValueKind.future => _loadFlatAsyncEndpoint(
        layout,
        path,
        flatArgs,
        offset,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.primitive => throw StateError(
        'Primitive flat layout without a primitive type.',
      ),
    };
  }
  if (primitive == ComponentPrimitiveValueType.string) {
    if (offset + 2 > flatArgs.length) {
      throw StateError(
        'Component canonical adapter value $path expected 2 flat string arguments.',
      );
    }
    final memoryRef = _requireMemory(memory, path);
    final pointer = _expectFlatU32(path, flatArgs[offset]);
    final length = _expectFlatU32(path, flatArgs[offset + 1]);
    return (
      value: readComponentCanonicalString(
        memoryRef,
        pointer,
        length,
        stringEncoding,
      ),
      nextOffset: offset + 2,
    );
  }
  if (offset >= flatArgs.length) {
    throw StateError(
      'Component canonical adapter value $path expected a flat argument.',
    );
  }
  final value = _flatPrimitiveToComponentValue(
    primitive,
    path,
    flatArgs[offset],
  );
  return (value: value, nextOffset: offset + 1);
}

({Object? value, int nextOffset}) _loadFlatFlags(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  List<Object?> flatArgs,
  int offset,
) {
  if (offset >= flatArgs.length) {
    throw StateError(
      'Component canonical adapter value $path expected a flat flags argument.',
    );
  }
  final bits = _expectFlatU32(path, flatArgs[offset]);
  return (
    value: ComponentValueData(
      kind: ComponentValueDataKind.flags,
      rawBytes: Uint8List(0),
      labels: _activeFlatFlagLabels(layout, bits),
    ),
    nextOffset: offset + 1,
  );
}

({Object? value, int nextOffset}) _loadFlatEnumeration(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  List<Object?> flatArgs,
  int offset,
) {
  if (offset >= flatArgs.length) {
    throw StateError(
      'Component canonical adapter value $path expected a flat enum argument.',
    );
  }
  final index = _expectFlatU32(path, flatArgs[offset]);
  _checkFlatEnumIndex(path, layout.labels, index);
  return (
    value: ComponentValueData(
      kind: ComponentValueDataKind.enumeration,
      rawBytes: Uint8List(0),
      index: index,
      label: layout.labels[index],
    ),
    nextOffset: offset + 1,
  );
}

({Object? value, int nextOffset}) _loadFlatOption(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  List<Object?> flatArgs,
  int offset,
  wasm.Memory? memory,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (offset + layout.flatLength > flatArgs.length) {
    throw StateError(
      'Component canonical adapter value $path expected ${layout.flatLength} flat option arguments.',
    );
  }
  final tag = _expectFlatU32(path, flatArgs[offset]);
  final element = layout.element!;
  if (tag == 0) {
    return (
      value: ComponentValueData(
        kind: ComponentValueDataKind.option,
        rawBytes: Uint8List(0),
        index: 0,
        label: 'none',
        isSome: false,
      ),
      nextOffset: offset + layout.flatLength,
    );
  }
  if (tag == 1) {
    final loaded = _loadFlatLayout(
      element,
      '$path.some',
      flatArgs,
      offset + 1,
      memory,
      stringEncoding,
      asyncHost,
    );
    final associated = _componentPayloadFromFlatValue(
      element,
      '$path.some',
      loaded.value,
    );
    return (
      value: ComponentValueData(
        kind: ComponentValueDataKind.option,
        rawBytes: Uint8List(0),
        index: 1,
        label: 'some',
        associatedValue: associated is ComponentValueData ? associated : null,
        associatedPayload: associated is ComponentValueData ? null : associated,
        isSome: true,
      ),
      nextOffset: offset + layout.flatLength,
    );
  }
  throw ComponentInvalidDiscriminant(
    'Component canonical adapter value $path has invalid option tag $tag.',
  );
}

({Object? value, int nextOffset}) _loadFlatResult(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  List<Object?> flatArgs,
  int offset,
  wasm.Memory? memory,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final flatLength = layout.flatLength;
  if (offset + flatLength > flatArgs.length) {
    throw StateError(
      'Component canonical adapter value $path expected $flatLength flat result arguments.',
    );
  }
  final tag = _expectFlatU32(path, flatArgs[offset]);
  if (tag == 0 || tag == 1) {
    final isOk = tag == 0;
    final label = isOk ? 'ok' : 'error';
    final payloadLayout = isOk ? layout.ok : layout.error;
    Object? associated;
    if (payloadLayout != null) {
      final payloadTypes = payloadLayout.flatTypes;
      final joinedTypes = layout.flatTypes.sublist(1);
      final coerced = <Object?>[
        for (var index = 0; index < payloadTypes.length; index++)
          _coerceFlatValue(
            flatArgs[offset + 1 + index],
            joinedTypes[index],
            payloadTypes[index],
            '$path.$label[$index]',
          ),
      ];
      final loaded = _loadFlatLayout(
        payloadLayout,
        '$path.$label',
        coerced,
        0,
        memory,
        stringEncoding,
        asyncHost,
      );
      associated = _componentPayloadFromFlatValue(
        payloadLayout,
        '$path.$label',
        loaded.value,
      );
    }
    return (
      value: ComponentValueData(
        kind: ComponentValueDataKind.result,
        rawBytes: Uint8List(0),
        index: tag,
        label: label,
        associatedValue: associated is ComponentValueData ? associated : null,
        associatedPayload: associated is ComponentValueData ? null : associated,
        isOk: isOk,
      ),
      nextOffset: offset + flatLength,
    );
  }
  throw ComponentInvalidDiscriminant(
    'Component canonical adapter value $path has invalid result tag $tag.',
  );
}

({Object? value, int nextOffset}) _loadFlatVariant(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  List<Object?> flatArgs,
  int offset,
  wasm.Memory? memory,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final flatLength = layout.flatLength;
  if (offset + flatLength > flatArgs.length) {
    throw StateError(
      'Component canonical adapter value $path expected $flatLength flat variant arguments.',
    );
  }
  final tag = _expectFlatU32(path, flatArgs[offset]);
  if (tag < 0 || tag >= layout.cases.length) {
    throw ComponentInvalidDiscriminant(
      'Component canonical adapter value $path has invalid variant tag $tag.',
    );
  }
  final case_ = layout.cases[tag];
  final payloadLayout = case_.value;
  Object? associated;
  if (payloadLayout != null) {
    final payloadTypes = payloadLayout.flatTypes;
    final joinedTypes = layout.flatTypes.sublist(1);
    final coerced = <Object?>[
      for (var index = 0; index < payloadTypes.length; index++)
        _coerceFlatValue(
          flatArgs[offset + 1 + index],
          joinedTypes[index],
          payloadTypes[index],
          '$path.${case_.label}[$index]',
        ),
    ];
    final loaded = _loadFlatLayout(
      payloadLayout,
      '$path.${case_.label}',
      coerced,
      0,
      memory,
      stringEncoding,
      asyncHost,
    );
    associated = _componentPayloadFromFlatValue(
      payloadLayout,
      '$path.${case_.label}',
      loaded.value,
    );
  }
  return (
    value: ComponentValueData(
      kind: ComponentValueDataKind.variant,
      rawBytes: Uint8List(0),
      index: tag,
      label: case_.label,
      associatedValue: associated is ComponentValueData ? associated : null,
      associatedPayload: associated is ComponentValueData ? null : associated,
    ),
    nextOffset: offset + flatLength,
  );
}

({Object? value, int nextOffset}) _loadFlatResource(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  List<Object?> flatArgs,
  int offset,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (offset >= flatArgs.length) {
    throw StateError(
      'Component canonical adapter value $path expected a flat resource handle.',
    );
  }
  return (
    value: asyncHost is ComponentCanonicalHandleBindings
        ? asyncHost.liftResourceHandle(
            layout.resourceTypeIndex!,
            _expectFlatResourceHandle(path, flatArgs[offset]),
            owned: layout.handleKind == ComponentResourceHandleKind.own,
            path: path,
          )
        : _expectFlatResourceHandle(path, flatArgs[offset]),
    nextOffset: offset + layout.flatLength,
  );
}

({Object? value, int nextOffset}) _loadFlatErrorContext(
  String path,
  List<Object?> flatArgs,
  int offset,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (offset >= flatArgs.length) {
    throw StateError(
      'Component canonical adapter value $path expected a flat error-context handle.',
    );
  }
  return (
    value: asyncHost is ComponentCanonicalHandleBindings
        ? asyncHost.liftErrorContextHandle(
            _expectFlatErrorContextHandle(path, flatArgs[offset]),
          )
        : _expectFlatErrorContextHandle(path, flatArgs[offset]),
    nextOffset: offset + 1,
  );
}

({Object? value, int nextOffset}) _loadFlatAsyncEndpoint(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  List<Object?> flatArgs,
  int offset,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (offset >= flatArgs.length) {
    throw StateError(
      'Component canonical adapter value $path expected an async endpoint handle.',
    );
  }
  final host = asyncHost;
  final typeIndex = layout.asyncTypeIndex;
  if (host == null || typeIndex == null) {
    throw StateError(
      'Component canonical adapter value $path has no async endpoint host.',
    );
  }
  return (
    value: host.liftReadableEndpoint(
      typeIndex,
      _expectFlatU32(path, flatArgs[offset]),
    ),
    nextOffset: offset + 1,
  );
}

({Object? value, int nextOffset}) _loadFlatList(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  List<Object?> flatArgs,
  int offset,
  wasm.Memory? memory,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (offset + 2 > flatArgs.length) {
    throw StateError(
      'Component canonical adapter value $path expected 2 flat list arguments.',
    );
  }
  final memoryRef = _requireMemory(memory, path);
  final pointer = _expectFlatU32(path, flatArgs[offset]);
  final length = _expectFlatU32(path, flatArgs[offset + 1]);
  final value = _requireListMemoryCodec(
    layout,
    path,
  ).loadFlatList(memoryRef, pointer, length, stringEncoding: stringEncoding);
  return (
    value: _flatLayoutContainsHandle(layout)
        ? _liftAsyncHandlesFromMemory(layout, path, value, asyncHost)
        : value,
    nextOffset: offset + 2,
  );
}

({Object? value, int nextOffset}) _loadFlatComposite(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  List<Object?> flatArgs,
  int offset,
  wasm.Memory? memory,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final items = <Object?>[];
  var nextOffset = offset;
  for (final field in layout.fields) {
    final fieldPath = '$path.${field.label}';
    final loaded = _loadFlatLayout(
      field.value,
      fieldPath,
      flatArgs,
      nextOffset,
      memory,
      stringEncoding,
      asyncHost,
    );
    items.add(
      _componentPayloadFromFlatValue(field.value, fieldPath, loaded.value),
    );
    nextOffset = loaded.nextOffset;
  }
  if (items.every((item) => item is ComponentValueData)) {
    return (
      value: ComponentValueData(
        kind: _flatCompositeValueDataKind(layout.kind),
        rawBytes: Uint8List(0),
        items: List<ComponentValueData>.unmodifiable(
          items.cast<ComponentValueData>(),
        ),
      ),
      nextOffset: nextOffset,
    );
  }
  return (
    value: ComponentValueData(
      kind: _flatCompositeValueDataKind(layout.kind),
      rawBytes: Uint8List(0),
      runtimeItems: List<Object?>.unmodifiable(items),
    ),
    nextOffset: nextOffset,
  );
}

List<Object?> _storeFlatValue(
  ComponentCanonicalAdapterValuePlan valuePlan,
  Object? value,
  wasm.Memory? memory,
  ComponentCanonicalRealloc? realloc,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final layout = valuePlan.flatLayout;
  if (layout == null) {
    throw UnsupportedError(
      'Component canonical adapter value ${valuePlan.path} does not support flat values.',
    );
  }
  if (!_flatLayoutContainsHandle(layout)) {
    valuePlan.memoryCodec?.validate(valuePlan.path, value);
  }
  return _storeFlatLayout(
    layout,
    valuePlan.path,
    value,
    memory,
    realloc,
    stringEncoding,
    asyncHost,
  );
}

({int alignment, int byteLength})? _flatHandleMemoryLayout(
  ComponentCanonicalAdapterFlatValuePlan layout,
) {
  if (layout.kind == ComponentCanonicalAdapterFlatValueKind.resource ||
      layout.kind == ComponentCanonicalAdapterFlatValueKind.errorContext ||
      layout.kind == ComponentCanonicalAdapterFlatValueKind.stream ||
      layout.kind == ComponentCanonicalAdapterFlatValueKind.future) {
    return (alignment: 4, byteLength: 4);
  }
  if (layout.kind != ComponentCanonicalAdapterFlatValueKind.record &&
      layout.kind != ComponentCanonicalAdapterFlatValueKind.tuple &&
      layout.kind != ComponentCanonicalAdapterFlatValueKind.fixedList) {
    return null;
  }
  var alignment = 1;
  var byteLength = 0;
  for (final field in layout.fields) {
    final fieldLayout = _flatHandleMemoryLayout(field.value);
    if (fieldLayout == null) {
      return null;
    }
    alignment = alignment < fieldLayout.alignment
        ? fieldLayout.alignment
        : alignment;
    byteLength = _alignCanonicalOffset(byteLength, fieldLayout.alignment);
    byteLength += fieldLayout.byteLength;
  }
  return (
    alignment: alignment,
    byteLength: _alignCanonicalOffset(byteLength, alignment),
  );
}

bool _flatLayoutContainsAsyncHandle(
  ComponentCanonicalAdapterFlatValuePlan layout,
) {
  switch (layout.kind) {
    case ComponentCanonicalAdapterFlatValueKind.stream:
    case ComponentCanonicalAdapterFlatValueKind.future:
      return true;
    case ComponentCanonicalAdapterFlatValueKind.record:
    case ComponentCanonicalAdapterFlatValueKind.tuple:
    case ComponentCanonicalAdapterFlatValueKind.fixedList:
      return layout.fields.any(
        (field) => _flatLayoutContainsAsyncHandle(field.value),
      );
    case ComponentCanonicalAdapterFlatValueKind.list:
    case ComponentCanonicalAdapterFlatValueKind.map:
    case ComponentCanonicalAdapterFlatValueKind.option:
      return _flatLayoutContainsAsyncHandle(layout.element!);
    case ComponentCanonicalAdapterFlatValueKind.result:
      return (layout.ok != null &&
              _flatLayoutContainsAsyncHandle(layout.ok!)) ||
          (layout.error != null &&
              _flatLayoutContainsAsyncHandle(layout.error!));
    case ComponentCanonicalAdapterFlatValueKind.variant:
      return layout.cases.any(
        (case_) =>
            case_.value != null && _flatLayoutContainsAsyncHandle(case_.value!),
      );
    case ComponentCanonicalAdapterFlatValueKind.primitive:
    case ComponentCanonicalAdapterFlatValueKind.flags:
    case ComponentCanonicalAdapterFlatValueKind.enumeration:
    case ComponentCanonicalAdapterFlatValueKind.resource:
    case ComponentCanonicalAdapterFlatValueKind.errorContext:
      return false;
  }
}

bool _flatLayoutContainsHandle(ComponentCanonicalAdapterFlatValuePlan layout) {
  switch (layout.kind) {
    case ComponentCanonicalAdapterFlatValueKind.stream:
    case ComponentCanonicalAdapterFlatValueKind.future:
      return true;
    case ComponentCanonicalAdapterFlatValueKind.record:
    case ComponentCanonicalAdapterFlatValueKind.tuple:
    case ComponentCanonicalAdapterFlatValueKind.fixedList:
      return layout.fields.any(
        (field) => _flatLayoutContainsHandle(field.value),
      );
    case ComponentCanonicalAdapterFlatValueKind.list:
    case ComponentCanonicalAdapterFlatValueKind.map:
    case ComponentCanonicalAdapterFlatValueKind.option:
      return _flatLayoutContainsHandle(layout.element!);
    case ComponentCanonicalAdapterFlatValueKind.result:
      return (layout.ok != null && _flatLayoutContainsHandle(layout.ok!)) ||
          (layout.error != null && _flatLayoutContainsHandle(layout.error!));
    case ComponentCanonicalAdapterFlatValueKind.variant:
      return layout.cases.any(
        (case_) =>
            case_.value != null && _flatLayoutContainsHandle(case_.value!),
      );
    case ComponentCanonicalAdapterFlatValueKind.primitive:
    case ComponentCanonicalAdapterFlatValueKind.flags:
    case ComponentCanonicalAdapterFlatValueKind.enumeration:
      return false;
    case ComponentCanonicalAdapterFlatValueKind.resource:
    case ComponentCanonicalAdapterFlatValueKind.errorContext:
      return true;
  }
}

bool _flatLayoutContainsErrorContext(
  ComponentCanonicalAdapterFlatValuePlan? layout,
) {
  if (layout == null) return false;
  if (layout.kind == ComponentCanonicalAdapterFlatValueKind.errorContext) {
    return true;
  }
  if (layout.kind == ComponentCanonicalAdapterFlatValueKind.stream ||
      layout.kind == ComponentCanonicalAdapterFlatValueKind.future) {
    return false;
  }
  return layout.fields.any(
        (field) => _flatLayoutContainsErrorContext(field.value),
      ) ||
      layout.cases.any((item) => _flatLayoutContainsErrorContext(item.value)) ||
      _flatLayoutContainsErrorContext(layout.element) ||
      _flatLayoutContainsErrorContext(layout.ok) ||
      _flatLayoutContainsErrorContext(layout.error);
}

Object? _lowerCanonicalBorrowHandles(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ComponentCanonicalBorrowHandleLowerer lowerBorrow,
) {
  switch (layout.kind) {
    case ComponentCanonicalAdapterFlatValueKind.resource:
      if (layout.handleKind != ComponentResourceHandleKind.borrow) {
        return value;
      }
      final lowered = lowerBorrow(
        _flatResourceHandleToInt(layout, path, value),
      );
      return value is ComponentValueData
          ? _resourceHandleDataFromFlatValue(path, lowered)
          : lowered;
    case ComponentCanonicalAdapterFlatValueKind.record:
    case ComponentCanonicalAdapterFlatValueKind.tuple:
    case ComponentCanonicalAdapterFlatValueKind.fixedList:
    case ComponentCanonicalAdapterFlatValueKind.list:
    case ComponentCanonicalAdapterFlatValueKind.map:
      return _lowerCanonicalBorrowComposite(layout, path, value, lowerBorrow);
    case ComponentCanonicalAdapterFlatValueKind.option:
    case ComponentCanonicalAdapterFlatValueKind.result:
    case ComponentCanonicalAdapterFlatValueKind.variant:
      return _lowerCanonicalBorrowVariant(layout, path, value, lowerBorrow);
    case ComponentCanonicalAdapterFlatValueKind.primitive:
    case ComponentCanonicalAdapterFlatValueKind.flags:
    case ComponentCanonicalAdapterFlatValueKind.enumeration:
    case ComponentCanonicalAdapterFlatValueKind.errorContext:
    case ComponentCanonicalAdapterFlatValueKind.stream:
    case ComponentCanonicalAdapterFlatValueKind.future:
      return value;
  }
}

Object? _lowerCanonicalBorrowComposite(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ComponentCanonicalBorrowHandleLowerer lowerBorrow,
) {
  final expectedKind = _flatValueDataKind(layout.kind);
  final sourceItems = switch (value) {
    ComponentValueData() when value.kind == expectedKind => value.itemValues,
    List<Object?>()
        when layout.kind == ComponentCanonicalAdapterFlatValueKind.tuple =>
      value,
    _ => null,
  };
  if (sourceItems == null) {
    throw StateError(
      'Component canonical adapter value $path expected '
      '${layout.kind.name} data.',
    );
  }
  final fieldLayouts =
      (layout.kind == ComponentCanonicalAdapterFlatValueKind.list ||
          layout.kind == ComponentCanonicalAdapterFlatValueKind.map)
      ? List<ComponentCanonicalAdapterFlatValuePlan>.filled(
          sourceItems.length,
          layout.element!,
        )
      : <ComponentCanonicalAdapterFlatValuePlan>[
          for (final field in layout.fields) field.value,
        ];
  if (sourceItems.length != fieldLayouts.length) {
    throw StateError(
      'Component canonical adapter value $path has '
      '${sourceItems.length} items; expected ${fieldLayouts.length}.',
    );
  }
  final items = <Object?>[
    for (var index = 0; index < sourceItems.length; index++)
      _lowerCanonicalBorrowHandles(
        fieldLayouts[index],
        (layout.kind == ComponentCanonicalAdapterFlatValueKind.list ||
                layout.kind == ComponentCanonicalAdapterFlatValueKind.map)
            ? '$path[$index]'
            : '$path.${layout.fields[index].label}',
        sourceItems[index],
        lowerBorrow,
      ),
  ];
  if (value is List<Object?>) {
    return List<Object?>.unmodifiable(items);
  }
  if (items.every((item) => item is ComponentValueData)) {
    return ComponentValueData(
      kind: expectedKind,
      rawBytes: (value as ComponentValueData).rawBytes,
      items: List<ComponentValueData>.unmodifiable(
        items.cast<ComponentValueData>(),
      ),
    );
  }
  return ComponentValueData(
    kind: expectedKind,
    rawBytes: (value as ComponentValueData).rawBytes,
    runtimeItems: List<Object?>.unmodifiable(items),
  );
}

ComponentValueData _lowerCanonicalBorrowVariant(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ComponentCanonicalBorrowHandleLowerer lowerBorrow,
) {
  if (value is! ComponentValueData ||
      value.kind != _flatValueDataKind(layout.kind)) {
    throw StateError(
      'Component canonical adapter value $path expected '
      '${layout.kind.name} data.',
    );
  }
  final payloadLayout = _selectedVariantPayloadLayout(layout, path, value);
  final payload = value.payload;
  if (payloadLayout == null) {
    return value;
  }
  if (payload == null) {
    throw StateError('Component canonical adapter value $path needs payload.');
  }
  return _copyVariantValue(
    value,
    _lowerCanonicalBorrowHandles(
      payloadLayout,
      '$path.${value.label ?? value.index}',
      payload,
      lowerBorrow,
    ),
  );
}

Object? _liftAsyncHandlesFromMemory(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  switch (layout.kind) {
    case ComponentCanonicalAdapterFlatValueKind.stream:
    case ComponentCanonicalAdapterFlatValueKind.future:
      final rawHandle = value is ComponentValueData ? value.integer : value;
      return _loadFlatAsyncEndpoint(
        layout,
        path,
        <Object?>[rawHandle],
        0,
        asyncHost,
      ).value;
    case ComponentCanonicalAdapterFlatValueKind.record:
    case ComponentCanonicalAdapterFlatValueKind.tuple:
    case ComponentCanonicalAdapterFlatValueKind.fixedList:
    case ComponentCanonicalAdapterFlatValueKind.list:
    case ComponentCanonicalAdapterFlatValueKind.map:
      return _liftAsyncCompositeFromMemory(layout, path, value, asyncHost);
    case ComponentCanonicalAdapterFlatValueKind.option:
    case ComponentCanonicalAdapterFlatValueKind.result:
    case ComponentCanonicalAdapterFlatValueKind.variant:
      return _liftAsyncVariantFromMemory(layout, path, value, asyncHost);
    case ComponentCanonicalAdapterFlatValueKind.primitive:
    case ComponentCanonicalAdapterFlatValueKind.flags:
    case ComponentCanonicalAdapterFlatValueKind.enumeration:
      return value;
    case ComponentCanonicalAdapterFlatValueKind.resource:
      final raw = _flatResourceHandleToInt(layout, path, value);
      final lifted = asyncHost is ComponentCanonicalHandleBindings
          ? asyncHost.liftResourceHandle(
              layout.resourceTypeIndex!,
              raw,
              owned: layout.handleKind == ComponentResourceHandleKind.own,
              path: path,
            )
          : raw;
      return value is ComponentValueData
          ? _resourceHandleDataFromFlatValue(path, lifted)
          : lifted;
    case ComponentCanonicalAdapterFlatValueKind.errorContext:
      final raw = _flatErrorContextHandleToInt(path, value);
      final lifted = asyncHost is ComponentCanonicalHandleBindings
          ? asyncHost.liftErrorContextHandle(raw)
          : raw;
      return value is ComponentValueData
          ? _errorContextHandleDataFromFlatValue(path, lifted)
          : lifted;
  }
}

Object? _liftAsyncCompositeFromMemory(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (value is! ComponentValueData ||
      value.kind != _flatValueDataKind(layout.kind)) {
    throw StateError(
      'Component canonical adapter value $path expected '
      '${layout.kind.name} memory data.',
    );
  }
  final sourceItems = value.items;
  final fieldLayouts =
      (layout.kind == ComponentCanonicalAdapterFlatValueKind.list ||
          layout.kind == ComponentCanonicalAdapterFlatValueKind.map)
      ? List<ComponentCanonicalAdapterFlatValuePlan>.filled(
          sourceItems.length,
          layout.element!,
        )
      : <ComponentCanonicalAdapterFlatValuePlan>[
          for (final field in layout.fields) field.value,
        ];
  if (sourceItems.length != fieldLayouts.length) {
    throw StateError(
      'Component canonical adapter value $path has '
      '${sourceItems.length} memory items; expected ${fieldLayouts.length}.',
    );
  }
  final items = <Object?>[
    for (var index = 0; index < sourceItems.length; index++)
      _liftAsyncHandlesFromMemory(
        fieldLayouts[index],
        '$path[$index]',
        sourceItems[index],
        asyncHost,
      ),
  ];
  if (items.every((item) => item is ComponentValueData)) {
    return ComponentValueData(
      kind: value.kind,
      rawBytes: value.rawBytes,
      items: List<ComponentValueData>.unmodifiable(
        items.cast<ComponentValueData>(),
      ),
    );
  }
  return ComponentValueData(
    kind: value.kind,
    rawBytes: value.rawBytes,
    runtimeItems: List<Object?>.unmodifiable(items),
  );
}

Object? _liftAsyncVariantFromMemory(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (value is! ComponentValueData ||
      value.kind != _flatValueDataKind(layout.kind)) {
    throw StateError(
      'Component canonical adapter value $path expected '
      '${layout.kind.name} memory data.',
    );
  }
  final payloadLayout = _selectedVariantPayloadLayout(layout, path, value);
  final payload = value.payload;
  final liftedPayload = payloadLayout == null
      ? null
      : _liftAsyncHandlesFromMemory(
          payloadLayout,
          '$path.${value.label ?? value.index}',
          payload,
          asyncHost,
        );
  return _copyVariantValue(value, liftedPayload);
}

Object? _lowerAsyncHandlesForMemory(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  switch (layout.kind) {
    case ComponentCanonicalAdapterFlatValueKind.stream:
    case ComponentCanonicalAdapterFlatValueKind.future:
      return ComponentValueData(
        kind: ComponentValueDataKind.integer,
        rawBytes: Uint8List(0),
        integer: _storeFlatAsyncEndpoint(layout, path, value, asyncHost),
      );
    case ComponentCanonicalAdapterFlatValueKind.record:
    case ComponentCanonicalAdapterFlatValueKind.tuple:
    case ComponentCanonicalAdapterFlatValueKind.fixedList:
    case ComponentCanonicalAdapterFlatValueKind.list:
    case ComponentCanonicalAdapterFlatValueKind.map:
      return _lowerAsyncCompositeForMemory(layout, path, value, asyncHost);
    case ComponentCanonicalAdapterFlatValueKind.option:
    case ComponentCanonicalAdapterFlatValueKind.result:
    case ComponentCanonicalAdapterFlatValueKind.variant:
      return _lowerAsyncVariantForMemory(layout, path, value, asyncHost);
    case ComponentCanonicalAdapterFlatValueKind.primitive:
    case ComponentCanonicalAdapterFlatValueKind.flags:
    case ComponentCanonicalAdapterFlatValueKind.enumeration:
      return value is ComponentValueData
          ? value
          : _componentValueDataFromFlatValue(layout, path, value);
    case ComponentCanonicalAdapterFlatValueKind.resource:
      return _resourceHandleDataFromFlatValue(
        path,
        _storeResourceHandle(layout, path, value, asyncHost),
      );
    case ComponentCanonicalAdapterFlatValueKind.errorContext:
      return _errorContextHandleDataFromFlatValue(
        path,
        _storeErrorContextHandle(path, value, asyncHost),
      );
  }
}

ComponentValueData _lowerAsyncCompositeForMemory(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final expectedKind = _flatValueDataKind(layout.kind);
  final sourceItems = switch (value) {
    ComponentValueData() when value.kind == expectedKind => value.itemValues,
    List<Object?>()
        when layout.kind == ComponentCanonicalAdapterFlatValueKind.tuple =>
      value,
    _ => null,
  };
  if (sourceItems == null) {
    throw StateError(
      'Component canonical adapter value $path expected '
      '${layout.kind.name} runtime data.',
    );
  }
  final fieldLayouts =
      (layout.kind == ComponentCanonicalAdapterFlatValueKind.list ||
          layout.kind == ComponentCanonicalAdapterFlatValueKind.map)
      ? List<ComponentCanonicalAdapterFlatValuePlan>.filled(
          sourceItems.length,
          layout.element!,
        )
      : <ComponentCanonicalAdapterFlatValuePlan>[
          for (final field in layout.fields) field.value,
        ];
  if (sourceItems.length != fieldLayouts.length) {
    throw StateError(
      'Component canonical adapter value $path has '
      '${sourceItems.length} runtime items; expected ${fieldLayouts.length}.',
    );
  }
  final items = <ComponentValueData>[];
  for (var index = 0; index < sourceItems.length; index++) {
    final item = _lowerAsyncHandlesForMemory(
      fieldLayouts[index],
      '$path[$index]',
      sourceItems[index],
      asyncHost,
    );
    if (item is! ComponentValueData) {
      throw StateError(
        'Component canonical adapter value $path[$index] did not lower '
        'to canonical memory data.',
      );
    }
    items.add(item);
  }
  return ComponentValueData(
    kind: expectedKind,
    rawBytes: Uint8List(0),
    items: List<ComponentValueData>.unmodifiable(items),
  );
}

ComponentValueData _lowerAsyncVariantForMemory(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (value is! ComponentValueData ||
      value.kind != _flatValueDataKind(layout.kind)) {
    throw StateError(
      'Component canonical adapter value $path expected '
      '${layout.kind.name} runtime data.',
    );
  }
  final payloadLayout = _selectedVariantPayloadLayout(layout, path, value);
  final payload = value.payload;
  final memoryPayload = payloadLayout == null
      ? null
      : _lowerAsyncHandlesForMemory(
          payloadLayout,
          '$path.${value.label ?? value.index}',
          payload,
          asyncHost,
        );
  if (memoryPayload != null && memoryPayload is! ComponentValueData) {
    throw StateError(
      'Component canonical adapter value $path payload did not lower '
      'to canonical memory data.',
    );
  }
  return _copyVariantValue(value, memoryPayload);
}

ComponentCanonicalAdapterFlatValuePlan? _selectedVariantPayloadLayout(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  ComponentValueData value,
) {
  return switch (layout.kind) {
    ComponentCanonicalAdapterFlatValueKind.option =>
      _flatOptionIsSome(layout, path, value) ? layout.element : null,
    ComponentCanonicalAdapterFlatValueKind.result =>
      _flatResultIsOk(layout, path, value) ? layout.ok : layout.error,
    ComponentCanonicalAdapterFlatValueKind.variant =>
      layout.cases[_flatVariantCaseIndex(layout, path, value)].value,
    _ => throw StateError(
      'Component canonical adapter value $path is not a variant.',
    ),
  };
}

ComponentValueData _copyVariantValue(
  ComponentValueData value,
  Object? payload,
) {
  return ComponentValueData(
    kind: value.kind,
    rawBytes: value.rawBytes,
    index: value.index,
    label: value.label,
    associatedValue: payload is ComponentValueData ? payload : null,
    associatedPayload: payload is ComponentValueData ? null : payload,
    isSome: value.isSome,
    isOk: value.isOk,
  );
}

void _checkAllocatedMemoryRange(
  wasm.Memory memory,
  int pointer,
  int byteLength,
  int alignment,
  String name,
) {
  RangeError.checkValueInInterval(pointer, 0, 0xffffffff, '$name pointer');
  if (pointer % alignment != 0) {
    throw ComponentUnalignedPointer(alignment, '$name pointer');
  }
  final memoryLength = memory.buffer.lengthInBytes;
  if (pointer > memoryLength || byteLength > memoryLength - pointer) {
    throw RangeError.range(
      pointer + byteLength,
      0,
      memoryLength,
      '$name pointer + byte length',
    );
  }
}

Object? _loadFlatHandleMemory(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  wasm.Memory memory,
  int pointer,
  ({int alignment, int byteLength}) memoryLayout,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  _checkAllocatedMemoryRange(
    memory,
    pointer,
    memoryLayout.byteLength,
    memoryLayout.alignment,
    path,
  );
  final flatArgs = <Object?>[];
  _collectFlatHandleMemoryValues(
    layout,
    ByteData.view(memory.buffer),
    pointer,
    flatArgs,
  );
  final loaded = _loadFlatLayout(
    layout,
    path,
    flatArgs,
    0,
    memory,
    stringEncoding,
    asyncHost,
  );
  if (loaded.nextOffset != flatArgs.length) {
    throw StateError(
      'Component canonical adapter value $path consumed '
      '${loaded.nextOffset} indirect handle values, got ${flatArgs.length}.',
    );
  }
  return loaded.value;
}

void _collectFlatHandleMemoryValues(
  ComponentCanonicalAdapterFlatValuePlan layout,
  ByteData data,
  int pointer,
  List<Object?> flatArgs,
) {
  if (layout.kind == ComponentCanonicalAdapterFlatValueKind.resource ||
      layout.kind == ComponentCanonicalAdapterFlatValueKind.errorContext ||
      layout.kind == ComponentCanonicalAdapterFlatValueKind.stream ||
      layout.kind == ComponentCanonicalAdapterFlatValueKind.future) {
    flatArgs.add(data.getUint32(pointer, Endian.little));
    return;
  }
  var offset = 0;
  for (final field in layout.fields) {
    final fieldLayout = _flatHandleMemoryLayout(field.value)!;
    offset = _alignCanonicalOffset(offset, fieldLayout.alignment);
    _collectFlatHandleMemoryValues(
      field.value,
      data,
      pointer + offset,
      flatArgs,
    );
    offset += fieldLayout.byteLength;
  }
}

void _storeFlatHandleMemory(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  wasm.Memory memory,
  int pointer,
  ({int alignment, int byteLength}) memoryLayout,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (pointer % memoryLayout.alignment != 0) {
    throw StateError(
      'Component canonical adapter value $path pointer must be '
      '${memoryLayout.alignment}-byte aligned.',
    );
  }
  final data = ByteData.view(memory.buffer);
  if (pointer > data.lengthInBytes ||
      memoryLayout.byteLength > data.lengthInBytes - pointer) {
    throw RangeError.range(
      pointer + memoryLayout.byteLength,
      0,
      data.lengthInBytes,
      '$path pointer + byte length',
    );
  }
  _storeFlatHandleMemoryLayout(layout, path, value, data, pointer, asyncHost);
}

void _storeFlatHandleMemoryLayout(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ByteData data,
  int pointer,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (layout.kind == ComponentCanonicalAdapterFlatValueKind.stream ||
      layout.kind == ComponentCanonicalAdapterFlatValueKind.future) {
    data.setUint32(
      pointer,
      _storeFlatAsyncEndpoint(layout, path, value, asyncHost),
      Endian.little,
    );
    return;
  }
  if (layout.kind == ComponentCanonicalAdapterFlatValueKind.resource) {
    data.setUint32(
      pointer,
      _storeResourceHandle(layout, path, value, asyncHost),
      Endian.little,
    );
    return;
  }
  if (layout.kind == ComponentCanonicalAdapterFlatValueKind.errorContext) {
    data.setUint32(
      pointer,
      _storeErrorContextHandle(path, value, asyncHost),
      Endian.little,
    );
    return;
  }
  final items = switch (value) {
    ComponentValueData()
        when value.kind == _flatCompositeValueDataKind(layout.kind) =>
      value.itemValues,
    List<Object?>()
        when layout.kind == ComponentCanonicalAdapterFlatValueKind.tuple =>
      value,
    _ => null,
  };
  if (items == null || items.length != layout.fields.length) {
    throw StateError(
      'Component canonical adapter value $path expected '
      '${layout.kind.name} data.',
    );
  }
  var offset = 0;
  for (var index = 0; index < layout.fields.length; index++) {
    final field = layout.fields[index];
    final fieldLayout = _flatHandleMemoryLayout(field.value)!;
    offset = _alignCanonicalOffset(offset, fieldLayout.alignment);
    _storeFlatHandleMemoryLayout(
      field.value,
      '$path.${field.label}',
      items[index],
      data,
      pointer + offset,
      asyncHost,
    );
    offset += fieldLayout.byteLength;
  }
}

List<Object?> _storeFlatLayout(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  wasm.Memory? memory,
  ComponentCanonicalRealloc? realloc,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final primitive = layout.primitive;
  if (primitive == null) {
    return switch (layout.kind) {
      ComponentCanonicalAdapterFlatValueKind.record ||
      ComponentCanonicalAdapterFlatValueKind.tuple ||
      ComponentCanonicalAdapterFlatValueKind.fixedList => _storeFlatComposite(
        layout,
        path,
        value,
        memory,
        realloc,
        stringEncoding,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.flags => <Object?>[
        _flatFlagsToBits(layout, path, value),
      ],
      ComponentCanonicalAdapterFlatValueKind.enumeration => <Object?>[
        _flatEnumerationToIndex(layout, path, value),
      ],
      ComponentCanonicalAdapterFlatValueKind.list ||
      ComponentCanonicalAdapterFlatValueKind.map => _storeFlatList(
        layout,
        path,
        value,
        memory,
        realloc,
        stringEncoding,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.option => _storeFlatOption(
        layout,
        path,
        value,
        memory,
        realloc,
        stringEncoding,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.result => _storeFlatResult(
        layout,
        path,
        value,
        memory,
        realloc,
        stringEncoding,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.variant => _storeFlatVariant(
        layout,
        path,
        value,
        memory,
        realloc,
        stringEncoding,
        asyncHost,
      ),
      ComponentCanonicalAdapterFlatValueKind.resource => <Object?>[
        _storeResourceHandle(layout, path, value, asyncHost),
      ],
      ComponentCanonicalAdapterFlatValueKind.errorContext => <Object?>[
        _storeErrorContextHandle(path, value, asyncHost),
      ],
      ComponentCanonicalAdapterFlatValueKind.stream ||
      ComponentCanonicalAdapterFlatValueKind.future => <Object?>[
        _storeFlatAsyncEndpoint(layout, path, value, asyncHost),
      ],
      ComponentCanonicalAdapterFlatValueKind.primitive => throw StateError(
        'Primitive flat layout without a primitive type.',
      ),
    };
  }
  if (primitive == ComponentPrimitiveValueType.string) {
    final memoryRef = _requireMemory(memory, path);
    final memoryString = writeComponentCanonicalString(
      memoryRef,
      _requireRealloc(realloc, path),
      (value is ComponentValueData
              ? _primitiveValueFromData(primitive, path, value)
              : value)
          as String,
      stringEncoding,
    );
    return <Object?>[memoryString.pointer, memoryString.canonicalLength];
  }
  return <Object?>[_componentPrimitiveToFlatValue(primitive, path, value)];
}

List<Object?> _storeFlatComposite(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  wasm.Memory? memory,
  ComponentCanonicalRealloc? realloc,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final items = switch (value) {
    ComponentValueData()
        when value.kind == _flatCompositeValueDataKind(layout.kind) =>
      value.itemValues,
    List<Object?>()
        when layout.kind == ComponentCanonicalAdapterFlatValueKind.tuple =>
      value,
    _ => null,
  };
  if (items == null || items.length != layout.fields.length) {
    throw StateError(
      'Component canonical adapter value $path expected ${layout.kind.name} data.',
    );
  }
  final flat = <Object?>[];
  for (var i = 0; i < layout.fields.length; i++) {
    final field = layout.fields[i];
    flat.addAll(
      _storeFlatLayout(
        field.value,
        '$path.${field.label}',
        items[i],
        memory,
        realloc,
        stringEncoding,
        asyncHost,
      ),
    );
  }
  return flat;
}

ComponentValueData _componentValueDataFromFlatValue(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
) {
  final primitive = layout.primitive;
  if (layout.kind == ComponentCanonicalAdapterFlatValueKind.resource) {
    return _resourceHandleDataFromFlatValue(path, value);
  }
  if (layout.kind == ComponentCanonicalAdapterFlatValueKind.errorContext) {
    return _errorContextHandleDataFromFlatValue(path, value);
  }
  if (primitive == null) {
    return _nonPrimitiveDataFromComponentValue(layout, path, value);
  }
  return _primitiveDataFromComponentValue(primitive, path, value);
}

Object? _componentPayloadFromFlatValue(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
) {
  if (layout.kind == ComponentCanonicalAdapterFlatValueKind.stream ||
      layout.kind == ComponentCanonicalAdapterFlatValueKind.future) {
    return value;
  }
  return _componentValueDataFromFlatValue(layout, path, value);
}

int _storeFlatAsyncEndpoint(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final host = asyncHost;
  final typeIndex = layout.asyncTypeIndex;
  if (host == null || typeIndex == null) {
    throw StateError(
      'Component canonical adapter value $path has no async endpoint host.',
    );
  }
  final endpoint = value;
  if (endpoint == null) {
    throw StateError(
      'Component canonical adapter value $path expected an async endpoint.',
    );
  }
  return host.lowerReadableEndpoint(typeIndex, endpoint);
}

ComponentValueData _nonPrimitiveDataFromComponentValue(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
) {
  if (value is ComponentValueData &&
      value.kind == _flatValueDataKind(layout.kind)) {
    return value;
  }
  throw StateError(
    'Component canonical adapter value $path expected ${layout.kind.name} data.',
  );
}

ComponentValueData _primitiveDataFromComponentValue(
  ComponentPrimitiveValueType primitive,
  String path,
  Object? value,
) {
  switch (primitive) {
    case ComponentPrimitiveValueType.boolean:
      if (value is bool) {
        return ComponentValueData(
          kind: ComponentValueDataKind.boolean,
          rawBytes: Uint8List(0),
          boolean: value,
        );
      }
    case ComponentPrimitiveValueType.s8:
    case ComponentPrimitiveValueType.u8:
    case ComponentPrimitiveValueType.s16:
    case ComponentPrimitiveValueType.u16:
    case ComponentPrimitiveValueType.s32:
    case ComponentPrimitiveValueType.u32:
    case ComponentPrimitiveValueType.s64:
    case ComponentPrimitiveValueType.u64:
      if (value is int || value is BigInt) {
        return ComponentValueData(
          kind: ComponentValueDataKind.integer,
          rawBytes: Uint8List(0),
          integer: value,
        );
      }
    case ComponentPrimitiveValueType.f32:
    case ComponentPrimitiveValueType.f64:
      if (value is num) {
        return ComponentValueData(
          kind: ComponentValueDataKind.floatingPoint,
          rawBytes: Uint8List(0),
          floatingPoint: value.toDouble(),
        );
      }
    case ComponentPrimitiveValueType.char:
    case ComponentPrimitiveValueType.string:
      if (value is String) {
        return ComponentValueData(
          kind: ComponentValueDataKind.string,
          rawBytes: Uint8List(0),
          string: value,
        );
      }
    case ComponentPrimitiveValueType.errorContext:
      break;
  }
  throw StateError(
    'Component canonical adapter value $path does not match ${primitive.name}.',
  );
}

ComponentValueDataKind _flatCompositeValueDataKind(
  ComponentCanonicalAdapterFlatValueKind kind,
) {
  return switch (kind) {
    ComponentCanonicalAdapterFlatValueKind.record =>
      ComponentValueDataKind.record,
    ComponentCanonicalAdapterFlatValueKind.tuple =>
      ComponentValueDataKind.tuple,
    ComponentCanonicalAdapterFlatValueKind.fixedList =>
      ComponentValueDataKind.fixedList,
    ComponentCanonicalAdapterFlatValueKind.primitive ||
    ComponentCanonicalAdapterFlatValueKind.flags ||
    ComponentCanonicalAdapterFlatValueKind.enumeration ||
    ComponentCanonicalAdapterFlatValueKind.list ||
    ComponentCanonicalAdapterFlatValueKind.map ||
    ComponentCanonicalAdapterFlatValueKind.option ||
    ComponentCanonicalAdapterFlatValueKind.result ||
    ComponentCanonicalAdapterFlatValueKind.variant ||
    ComponentCanonicalAdapterFlatValueKind.resource ||
    ComponentCanonicalAdapterFlatValueKind.errorContext ||
    ComponentCanonicalAdapterFlatValueKind.stream ||
    ComponentCanonicalAdapterFlatValueKind.future => throw StateError(
      'Flat layout is not composite.',
    ),
  };
}

ComponentValueDataKind _flatValueDataKind(
  ComponentCanonicalAdapterFlatValueKind kind,
) {
  return switch (kind) {
    ComponentCanonicalAdapterFlatValueKind.record =>
      ComponentValueDataKind.record,
    ComponentCanonicalAdapterFlatValueKind.tuple =>
      ComponentValueDataKind.tuple,
    ComponentCanonicalAdapterFlatValueKind.fixedList =>
      ComponentValueDataKind.fixedList,
    ComponentCanonicalAdapterFlatValueKind.flags =>
      ComponentValueDataKind.flags,
    ComponentCanonicalAdapterFlatValueKind.enumeration =>
      ComponentValueDataKind.enumeration,
    ComponentCanonicalAdapterFlatValueKind.list => ComponentValueDataKind.list,
    ComponentCanonicalAdapterFlatValueKind.map => ComponentValueDataKind.map,
    ComponentCanonicalAdapterFlatValueKind.option =>
      ComponentValueDataKind.option,
    ComponentCanonicalAdapterFlatValueKind.result =>
      ComponentValueDataKind.result,
    ComponentCanonicalAdapterFlatValueKind.variant =>
      ComponentValueDataKind.variant,
    ComponentCanonicalAdapterFlatValueKind.resource =>
      ComponentValueDataKind.integer,
    ComponentCanonicalAdapterFlatValueKind.errorContext =>
      ComponentValueDataKind.integer,
    ComponentCanonicalAdapterFlatValueKind.primitive ||
    ComponentCanonicalAdapterFlatValueKind.stream ||
    ComponentCanonicalAdapterFlatValueKind.future => throw StateError(
      'Primitive flat layouts use primitive value data.',
    ),
  };
}

int _flatResourceHandleToInt(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
) {
  final direct = value is ComponentValueData
      ? _resourceHandleFromData(layout, path, value)
      : value;
  return _expectFlatResourceHandle(path, direct);
}

ComponentValueData _resourceHandleDataFromFlatValue(
  String path,
  Object? value,
) {
  return ComponentValueData(
    kind: ComponentValueDataKind.integer,
    rawBytes: Uint8List(0),
    integer: _expectFlatResourceHandle(path, value),
  );
}

Object? _resourceHandleFromData(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  ComponentValueData value,
) {
  if (value.kind == ComponentValueDataKind.integer && value.integer is int) {
    return value.integer;
  }
  throw StateError(
    'Component canonical adapter value $path expected ${layout.handleKind!.name} resource handle data.',
  );
}

int _flatErrorContextHandleToInt(String path, Object? value) {
  final direct = value is ComponentValueData
      ? _errorContextHandleFromData(path, value)
      : value;
  return _expectFlatErrorContextHandle(path, direct);
}

ComponentValueData _errorContextHandleDataFromFlatValue(
  String path,
  Object? value,
) {
  return ComponentValueData(
    kind: ComponentValueDataKind.integer,
    rawBytes: Uint8List(0),
    integer: _expectFlatErrorContextHandle(path, value),
  );
}

Object? _errorContextHandleFromData(String path, ComponentValueData value) {
  if (value.kind == ComponentValueDataKind.integer && value.integer is int) {
    return value.integer;
  }
  throw StateError(
    'Component canonical adapter value $path expected error-context handle data.',
  );
}

int _flatFlagsToBits(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.flags) {
    throw StateError(
      'Component canonical adapter value $path expected flags data.',
    );
  }
  var bits = 0;
  for (final label in value.labels) {
    final index = layout.labels.indexOf(label);
    if (index < 0) {
      throw StateError(
        'Component canonical adapter value $path has unknown flag $label.',
      );
    }
    bits |= 1 << index;
  }
  return bits;
}

int _flatEnumerationToIndex(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.enumeration) {
    throw StateError(
      'Component canonical adapter value $path expected enum data.',
    );
  }
  final index = value.index;
  if (index != null) {
    _checkFlatEnumIndex(path, layout.labels, index);
    return index;
  }
  final label = value.label;
  if (label != null) {
    final index = layout.labels.indexOf(label);
    if (index >= 0) {
      return index;
    }
  }
  throw StateError(
    'Component canonical adapter value $path expected a known enum case.',
  );
}

List<String> _activeFlatFlagLabels(
  ComponentCanonicalAdapterFlatValuePlan layout,
  int bits,
) {
  final active = <String>[];
  for (var i = 0; i < layout.labels.length; i++) {
    if ((bits & (1 << i)) != 0) {
      active.add(layout.labels[i]);
    }
  }
  return List<String>.unmodifiable(active);
}

void _checkFlatEnumIndex(String path, List<String> labels, int index) {
  if (index < 0 || index >= labels.length) {
    throw ComponentInvalidDiscriminant(
      'Component canonical adapter value $path has invalid enum index $index.',
    );
  }
}

List<Object?> _storeFlatOption(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  wasm.Memory? memory,
  ComponentCanonicalRealloc? realloc,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.option) {
    throw StateError(
      'Component canonical adapter value $path expected option data.',
    );
  }
  final element = layout.element!;
  final isSome = _flatOptionIsSome(layout, path, value);
  if (!isSome) {
    return <Object?>[0, ..._zeroFlatValues(element)];
  }
  final associated = value.payload;
  if (associated == null) {
    throw StateError(
      'Component canonical adapter value $path.some needs payload.',
    );
  }
  return <Object?>[
    1,
    ..._storeFlatLayout(
      element,
      '$path.some',
      associated,
      memory,
      realloc,
      stringEncoding,
      asyncHost,
    ),
  ];
}

bool _flatOptionIsSome(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  ComponentValueData value,
) {
  return _flatCaseIndex(layout, path, value) == 1;
}

List<Object?> _storeFlatResult(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  wasm.Memory? memory,
  ComponentCanonicalRealloc? realloc,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.result) {
    throw StateError(
      'Component canonical adapter value $path expected result data.',
    );
  }
  final isOk = _flatResultIsOk(layout, path, value);
  final tag = isOk ? 0 : 1;
  final label = isOk ? 'ok' : 'error';
  final payloadLayout = isOk ? layout.ok : layout.error;
  return _storeFlatTagPayload(
    layout,
    path,
    tag,
    label,
    payloadLayout,
    value.payload,
    memory,
    realloc,
    stringEncoding,
    asyncHost,
  );
}

bool _flatResultIsOk(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  ComponentValueData value,
) {
  return _flatCaseIndex(layout, path, value) == 0;
}

List<Object?> _storeFlatVariant(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  wasm.Memory? memory,
  ComponentCanonicalRealloc? realloc,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.variant) {
    throw StateError(
      'Component canonical adapter value $path expected variant data.',
    );
  }
  final index = _flatVariantCaseIndex(layout, path, value);
  final case_ = layout.cases[index];
  return _storeFlatTagPayload(
    layout,
    path,
    index,
    case_.label,
    case_.value,
    value.payload,
    memory,
    realloc,
    stringEncoding,
    asyncHost,
  );
}

List<Object?> _storeFlatTagPayload(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  int tag,
  String label,
  ComponentCanonicalAdapterFlatValuePlan? payloadLayout,
  Object? associated,
  wasm.Memory? memory,
  ComponentCanonicalRealloc? realloc,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final flatLength = layout.flatLength;
  final flat = <Object?>[tag];
  if (payloadLayout == null) {
    if (associated != null) {
      throw StateError(
        'Component canonical adapter value $path.$label does not take payload.',
      );
    }
  } else {
    if (associated == null) {
      throw StateError(
        'Component canonical adapter value $path.$label needs payload.',
      );
    }
    final payload = _storeFlatLayout(
      payloadLayout,
      '$path.$label',
      associated,
      memory,
      realloc,
      stringEncoding,
      asyncHost,
    );
    final payloadTypes = payloadLayout.flatTypes;
    final joinedTypes = layout.flatTypes.sublist(1);
    flat.addAll([
      for (var index = 0; index < payload.length; index++)
        _coerceFlatValue(
          payload[index],
          payloadTypes[index],
          joinedTypes[index],
          '$path.$label[$index]',
        ),
    ]);
  }
  if (flat.length > flatLength) {
    throw StateError(
      'Component canonical adapter value $path returned too many flat payload values.',
    );
  }
  final joinedTypes = layout.flatTypes.sublist(1);
  while (flat.length < flatLength) {
    flat.add(_zeroFlatValue(joinedTypes[flat.length - 1]));
  }
  return flat;
}

int _flatVariantCaseIndex(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  ComponentValueData value,
) {
  return _flatCaseIndex(layout, path, value);
}

int _flatCaseIndex(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  ComponentValueData value,
) {
  final labels = switch (layout.kind) {
    ComponentCanonicalAdapterFlatValueKind.option => const <String>[
      'none',
      'some',
    ],
    ComponentCanonicalAdapterFlatValueKind.result => const <String>[
      'ok',
      'error',
    ],
    ComponentCanonicalAdapterFlatValueKind.variant => <String>[
      for (final case_ in layout.cases) case_.label,
    ],
    _ => throw StateError(
      'Component canonical adapter value $path is not a variant.',
    ),
  };

  int? selected;
  void select(int index) {
    if (selected != null && selected != index) {
      throw StateError(
        'Component canonical adapter value $path has conflicting case selectors.',
      );
    }
    selected = index;
  }

  final index = value.index;
  if (index != null) {
    if (index >= 0 && index < labels.length) {
      select(index);
    } else {
      throw StateError(
        'Component canonical adapter value $path has invalid case index $index.',
      );
    }
  }
  final label = value.label;
  if (label != null) {
    final labelIndex = labels.indexOf(label);
    if (labelIndex >= 0) {
      select(labelIndex);
    } else {
      throw StateError(
        'Component canonical adapter value $path has unknown case label $label.',
      );
    }
  }

  switch (layout.kind) {
    case ComponentCanonicalAdapterFlatValueKind.option:
      final isSome = value.isSome;
      if (isSome != null) {
        select(isSome ? 1 : 0);
      }
    case ComponentCanonicalAdapterFlatValueKind.result:
      final isOk = value.isOk;
      if (isOk != null) {
        select(isOk ? 0 : 1);
      }
    case ComponentCanonicalAdapterFlatValueKind.variant:
      break;
    default:
      throw StateError(
        'Component canonical adapter value $path is not a variant.',
      );
  }

  if (selected != null) {
    return selected!;
  }
  throw StateError(
    'Component canonical adapter value $path expected a known variant case.',
  );
}

List<Object?> _zeroFlatValues(ComponentCanonicalAdapterFlatValuePlan layout) {
  return List<Object?>.filled(layout.flatLength, 0, growable: false);
}

List<Object?> _storeFlatList(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  wasm.Memory? memory,
  ComponentCanonicalRealloc? realloc,
  ComponentCanonicalStringEncoding stringEncoding,
  ComponentAsyncEndpointBindings? asyncHost,
) {
  final memoryRef = _requireMemory(memory, path);
  final memoryValue = _flatLayoutContainsHandle(layout)
      ? _lowerAsyncHandlesForMemory(layout, path, value, asyncHost)
      : value;
  final flat = _requireListMemoryCodec(layout, path).storeFlatList(
    memoryRef,
    memoryValue,
    realloc: realloc,
    stringEncoding: stringEncoding,
  );
  return <Object?>[flat.pointer, flat.length];
}

ComponentCanonicalValueMemoryCodec _requireListMemoryCodec(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
) {
  final codec = layout.memoryCodec;
  if (codec != null) {
    return codec;
  }
  throw StateError(
    'Component canonical adapter value $path expected list memory codec.',
  );
}

Object? _flatPrimitiveToComponentValue(
  ComponentPrimitiveValueType primitive,
  String path,
  Object? value,
) {
  return switch (primitive) {
    ComponentPrimitiveValueType.boolean => _expectFlatU32(path, value) != 0,
    ComponentPrimitiveValueType.s8 => _expectFlatU32(path, value).toSigned(8),
    ComponentPrimitiveValueType.u8 => _expectFlatU32(path, value) & 0xff,
    ComponentPrimitiveValueType.s16 => _expectFlatU32(path, value).toSigned(16),
    ComponentPrimitiveValueType.u16 => _expectFlatU32(path, value) & 0xffff,
    ComponentPrimitiveValueType.s32 => _expectFlatU32(path, value).toSigned(32),
    ComponentPrimitiveValueType.u32 => _expectFlatU32(path, value),
    ComponentPrimitiveValueType.s64 => _canonicalSignedI64(
      _expectFlatU64Bits(path, value),
    ),
    ComponentPrimitiveValueType.u64 => componentInteger(
      _expectFlatU64Bits(path, value),
    ),
    ComponentPrimitiveValueType.f32 ||
    ComponentPrimitiveValueType.f64 => _expectFlatNum(path, value),
    ComponentPrimitiveValueType.char => _flatCharToString(
      path,
      _expectFlatU32(path, value),
    ),
    ComponentPrimitiveValueType.string => throw StateError(
      'String flat values are handled separately.',
    ),
    ComponentPrimitiveValueType.errorContext => throw UnsupportedError(
      'Component canonical adapter value $path uses error-context handles.',
    ),
  };
}

Object? _componentPrimitiveToFlatValue(
  ComponentPrimitiveValueType primitive,
  String path,
  Object? value,
) {
  final direct = value is ComponentValueData
      ? _primitiveValueFromData(primitive, path, value)
      : value;
  return switch (primitive) {
    ComponentPrimitiveValueType.boolean => (direct as bool) ? 1 : 0,
    ComponentPrimitiveValueType.s8 ||
    ComponentPrimitiveValueType.u8 ||
    ComponentPrimitiveValueType.s16 ||
    ComponentPrimitiveValueType.u16 ||
    ComponentPrimitiveValueType.s32 ||
    ComponentPrimitiveValueType.u32 => direct as int,
    ComponentPrimitiveValueType.s64 ||
    ComponentPrimitiveValueType.u64 => _coreI64Value(direct as Object),
    ComponentPrimitiveValueType.f32 ||
    ComponentPrimitiveValueType.f64 => direct as num,
    ComponentPrimitiveValueType.char => _stringToFlatChar(path, direct),
    ComponentPrimitiveValueType.string => throw StateError(
      'String flat values are handled separately.',
    ),
    ComponentPrimitiveValueType.errorContext => throw UnsupportedError(
      'Component canonical adapter value $path uses error-context handles.',
    ),
  };
}

Object? _primitiveValueFromData(
  ComponentPrimitiveValueType primitive,
  String path,
  ComponentValueData value,
) {
  switch (primitive) {
    case ComponentPrimitiveValueType.boolean:
      if (value.kind == ComponentValueDataKind.boolean &&
          value.boolean != null) {
        return value.boolean;
      }
    case ComponentPrimitiveValueType.s8:
    case ComponentPrimitiveValueType.u8:
    case ComponentPrimitiveValueType.s16:
    case ComponentPrimitiveValueType.u16:
    case ComponentPrimitiveValueType.s32:
    case ComponentPrimitiveValueType.u32:
    case ComponentPrimitiveValueType.s64:
    case ComponentPrimitiveValueType.u64:
      if (value.kind == ComponentValueDataKind.integer &&
          (value.integer is int || value.integer is BigInt)) {
        return value.integer;
      }
    case ComponentPrimitiveValueType.f32:
    case ComponentPrimitiveValueType.f64:
      if (value.kind == ComponentValueDataKind.floatingPoint &&
          value.floatingPoint != null) {
        return value.floatingPoint;
      }
    case ComponentPrimitiveValueType.char:
    case ComponentPrimitiveValueType.string:
      if (value.kind == ComponentValueDataKind.string && value.string != null) {
        return value.string;
      }
    case ComponentPrimitiveValueType.errorContext:
      break;
  }
  throw StateError(
    'Component canonical adapter value $path does not match ${primitive.name}.',
  );
}

int _expectFlatU32(String path, Object? value) {
  if (value is int) {
    return value.toUnsigned(32);
  }
  throw StateError(
    'Component canonical adapter value $path expected a core i32 value.',
  );
}

BigInt _expectFlatU64Bits(String path, Object? value) {
  if (value is int) {
    return BigInt.from(value) & _u64Mask;
  }
  if (value is BigInt) {
    return value & _u64Mask;
  }
  throw StateError(
    'Component canonical adapter value $path expected a core i64 value.',
  );
}

Object _canonicalSignedI64(BigInt bits) => componentInteger(bits.toSigned(64));

Object _coreI64Value(Object value) {
  final bits = switch (value) {
    int() => BigInt.from(value) & _u64Mask,
    BigInt() => value & _u64Mask,
    _ => throw StateError('Expected a canonical 64-bit integer value.'),
  };
  return _canonicalSignedI64(bits);
}

Object? _coerceFlatValue(
  Object? value,
  ComponentCanonicalAdapterFlatType source,
  ComponentCanonicalAdapterFlatType target,
  String path,
) {
  if (source == target) {
    return value;
  }
  return switch ((source, target)) {
    (
      ComponentCanonicalAdapterFlatType.i32,
      ComponentCanonicalAdapterFlatType.f32,
    ) =>
      _f32FromBits(_expectFlatU32(path, value)),
    (
      ComponentCanonicalAdapterFlatType.f32,
      ComponentCanonicalAdapterFlatType.i32,
    ) =>
      _f32Bits(path, value),
    (
      ComponentCanonicalAdapterFlatType.i32,
      ComponentCanonicalAdapterFlatType.i64,
    ) =>
      _coreI64Value(_expectFlatU32(path, value)),
    (
      ComponentCanonicalAdapterFlatType.f32,
      ComponentCanonicalAdapterFlatType.i64,
    ) =>
      _coreI64Value(_f32Bits(path, value)),
    (
      ComponentCanonicalAdapterFlatType.f64,
      ComponentCanonicalAdapterFlatType.i64,
    ) =>
      _coreI64Value(_f64Bits(path, value)),
    (
      ComponentCanonicalAdapterFlatType.i64,
      ComponentCanonicalAdapterFlatType.i32,
    ) =>
      (_expectFlatU64Bits(path, value) & _u32BigIntMask).toInt(),
    (
      ComponentCanonicalAdapterFlatType.i64,
      ComponentCanonicalAdapterFlatType.f32,
    ) =>
      _f32FromBits((_expectFlatU64Bits(path, value) & _u32BigIntMask).toInt()),
    (
      ComponentCanonicalAdapterFlatType.i64,
      ComponentCanonicalAdapterFlatType.f64,
    ) =>
      _f64FromBits(_expectFlatU64Bits(path, value)),
    _ => throw StateError(
      'Component canonical adapter value $path cannot coerce '
      '${source.name} to ${target.name}.',
    ),
  };
}

Object _zeroFlatValue(ComponentCanonicalAdapterFlatType type) {
  return switch (type) {
    ComponentCanonicalAdapterFlatType.i32 ||
    ComponentCanonicalAdapterFlatType.i64 => 0,
    ComponentCanonicalAdapterFlatType.f32 ||
    ComponentCanonicalAdapterFlatType.f64 => 0.0,
  };
}

int _f32Bits(String path, Object? value) {
  if (value is! num) {
    throw StateError(
      'Component canonical adapter value $path expected a core f32 value.',
    );
  }
  final data = ByteData(4)..setFloat32(0, value.toDouble(), Endian.little);
  return data.getUint32(0, Endian.little);
}

double _f32FromBits(int bits) {
  final data = ByteData(4)..setUint32(0, bits, Endian.little);
  return data.getFloat32(0, Endian.little);
}

BigInt _f64Bits(String path, Object? value) {
  if (value is! num) {
    throw StateError(
      'Component canonical adapter value $path expected a core f64 value.',
    );
  }
  final data = ByteData(8)..setFloat64(0, value.toDouble(), Endian.little);
  return (BigInt.from(data.getUint32(4, Endian.little)) << 32) |
      BigInt.from(data.getUint32(0, Endian.little));
}

double _f64FromBits(BigInt bits) {
  final data = ByteData(8)
    ..setUint32(0, (bits & _u32BigIntMask).toInt(), Endian.little)
    ..setUint32(4, ((bits >> 32) & _u32BigIntMask).toInt(), Endian.little);
  return data.getFloat64(0, Endian.little);
}

final BigInt _u64Modulus = BigInt.one << 64;
final BigInt _u64Mask = _u64Modulus - BigInt.one;
final BigInt _u32BigIntMask = (BigInt.one << 32) - BigInt.one;

int _expectFlatResourceHandle(String path, Object? value) =>
    _expectFlatU32(path, value);

int _expectFlatErrorContextHandle(String path, Object? value) =>
    _expectFlatU32(path, value);

num _expectFlatNum(String path, Object? value) {
  if (value is num) {
    return value;
  }
  throw StateError('Component canonical adapter value $path expected num.');
}

String _flatCharToString(String path, int value) {
  if (isComponentUnicodeScalar(value)) {
    return String.fromCharCode(value);
  }
  throw ComponentInvalidCharException(
    'Component canonical adapter value $path expected a Unicode scalar.',
  );
}

int _stringToFlatChar(String path, Object? value) {
  final scalar = singleComponentUnicodeScalar(value);
  if (scalar != null) {
    return scalar;
  }
  throw StateError(
    'Component canonical adapter value $path expected a Unicode scalar character.',
  );
}

wasm.Memory _requireMemory(wasm.Memory? memory, String path) {
  if (memory != null) {
    return memory;
  }
  throw StateError('Component canonical adapter value $path requires memory.');
}

ComponentCanonicalRealloc _requireRealloc(
  ComponentCanonicalRealloc? realloc,
  String path,
) {
  if (realloc != null) {
    return realloc;
  }
  throw UnsupportedError(
    'Component canonical adapter value $path requires a realloc callback.',
  );
}

void _requireAdapterKind(
  ComponentCanonicalAdapterPlan plan,
  ComponentCanonicalKind expected,
) {
  if (plan.kind != expected) {
    throw StateError(
      'Component canonical adapter index ${plan.canonicalIndex} expected '
      '${expected.name}, got ${plan.kind.name}.',
    );
  }
}

void _checkDirectValuePlan(ComponentCanonicalAdapterPlan plan) {
  for (final param in plan.params) {
    _checkDirectValue(plan, param);
  }
  final result = plan.result;
  if (result != null) {
    _checkDirectValue(plan, result);
  }
}

bool _supportsDirectValuePlan(ComponentCanonicalAdapterPlan plan) {
  for (final param in plan.params) {
    if (!_supportsDirectValue(param)) {
      return false;
    }
  }
  final result = plan.result;
  return result == null || _supportsDirectValue(result);
}

bool _supportsDirectValue(ComponentCanonicalAdapterValuePlan value) {
  return (value.memoryCodec != null && value.resourceUses.isEmpty) ||
      value.flatLayout != null;
}

bool _supportsMemoryValuePlan(ComponentCanonicalAdapterPlan plan) {
  for (final param in plan.params) {
    if (!_supportsMemoryValue(param)) {
      return false;
    }
  }
  final result = plan.result;
  return result == null || _supportsMemoryValue(result);
}

bool _supportsMemoryValue(ComponentCanonicalAdapterValuePlan value) {
  return value.memoryCodec != null;
}

void _checkDirectValue(
  ComponentCanonicalAdapterPlan plan,
  ComponentCanonicalAdapterValuePlan value,
) {
  if (!_supportsDirectValue(value)) {
    throw UnsupportedError(
      'Component canonical adapter index ${plan.canonicalIndex} '
      'value ${value.path} does not have a supported direct value codec.',
    );
  }
}

int _storeResourceHandle(
  ComponentCanonicalAdapterFlatValuePlan layout,
  String path,
  Object? value,
  ComponentAsyncEndpointBindings? host,
) {
  final handle = _flatResourceHandleToInt(layout, path, value);
  return host is ComponentCanonicalHandleBindings
      ? host.lowerResourceHandle(
          layout.resourceTypeIndex!,
          handle,
          owned: layout.handleKind == ComponentResourceHandleKind.own,
          path: path,
        )
      : handle;
}

int _storeErrorContextHandle(
  String path,
  Object? value,
  ComponentAsyncEndpointBindings? host,
) {
  final handle = _flatErrorContextHandleToInt(path, value);
  return host is ComponentCanonicalHandleBindings
      ? host.lowerErrorContextHandle(handle)
      : handle;
}

/// Converts one decoded value through the runtime's typed handle boundary.
Object? liftComponentCanonicalMemoryHandles(
  ComponentCanonicalAdapterFlatValuePlan layout,
  Object? value,
  ComponentAsyncEndpointBindings bindings,
) => _liftAsyncHandlesFromMemory(layout, 'async payload', value, bindings);

/// Converts one host value through the runtime's typed handle boundary.
Object? lowerComponentCanonicalMemoryHandles(
  ComponentCanonicalAdapterFlatValuePlan layout,
  Object? value,
  ComponentAsyncEndpointBindings bindings,
) => _lowerAsyncHandlesForMemory(layout, 'async payload', value, bindings);

/// Deferred caller loans are released when the subtask state is delivered.
extension ComponentCanonicalAsyncLowerLifetime
    on ComponentCanonicalAsyncLowerCall {
  /// Releases the retained call scope exactly once.
  void releaseCanonicalBorrows() => _releaseBorrows?.call();

  /// Whether cancellation must wait for scoped arguments or owned results.
  bool get requiresCanonicalCallbackSettlement =>
      _operation.plan.params.any(
        (param) =>
            param.resourceUses.any(
              (use) => use.handleKind == ComponentResourceHandleKind.borrow,
            ) ||
            _flatLayoutContainsErrorContext(param.flatLayout),
      ) ||
      (_operation.plan.result?.flatLayout != null &&
          _flatLayoutContainsHandle(_operation.plan.result!.flatLayout!));

  /// Releases ownership returned after cancellation won the call.
  void discardCanonicalResult(Object? value) {
    final layout = _operation.plan.result?.flatLayout;
    final bindings = _operation._asyncHost;
    if (layout != null && bindings is ComponentCanonicalValueDiscard) {
      (bindings as ComponentCanonicalValueDiscard).discardCanonicalValue(
        layout,
        value,
      );
    }
  }
}

/// Internal ownership cleanup when an async callback result is abandoned.
abstract interface class ComponentCanonicalValueDiscard {
  /// Releases every owned leaf, preserving the first cleanup failure.
  void discardCanonicalValue(
    ComponentCanonicalAdapterFlatValuePlan layout,
    Object? value,
  );
}

/// Deferred argument conversion for the runtime's actual callee entry.
extension ComponentCanonicalLowerExecution on ComponentCanonicalAdapterProgram {
  /// Whether this parameter contains handles that require ownership preflight.
  static bool containsHandles(ComponentCanonicalAdapterFlatValuePlan? layout) =>
      layout != null && _flatLayoutContainsHandle(layout);

  /// Validates embedding values before any guest activation or allocation.
  void validateCanonicalArguments(int canonicalIndex, List<Object?> args) {
    _operationsByCanonicalIndex[canonicalIndex]!._validateDirectArgs(args);
  }

  /// Captures the result storage and caller loans without invoking the callee.
  ComponentCanonicalAsyncLowerCall prepareCanonicalLowerCore(
    int canonicalIndex,
    List<Object?> coreArgs, {
    wasm.Memory? memory,
    ComponentCanonicalRealloc? realloc,
  }) {
    final operation = _operationsByCanonicalIndex[canonicalIndex];
    if (operation == null) {
      throw StateError('Unknown canonical adapter index: $canonicalIndex.');
    }
    void Function()? release;
    return operation._withHandleCall(() {
      operation._requireLoweredCoreOperation();
      operation._requireMayLeaveForLower();
      final invocation = operation._loadLoweredCoreArgs(coreArgs, memory);
      return ComponentCanonicalAsyncLowerCall._(
        operation: operation,
        result: List<Object?>.unmodifiable(invocation.args),
        releaseBorrows: () => release?.call(),
        resultPointer: invocation.resultPointer,
        memory: memory,
        realloc: operation._guardRealloc(realloc),
      );
    }, retain: (close) => release = close);
  }
}

/// Synchronous lower delivery uses the same deferred argument conversion.
extension ComponentCanonicalLowerResult on ComponentCanonicalAsyncLowerCall {
  /// Stores the result at resolution and returns any synchronous core scalars.
  List<Object?> completeCanonicalCore(Object? value) => _operation
      ._storeLoweredCoreResult(value, _resultPointer, _memory, _realloc);
}
