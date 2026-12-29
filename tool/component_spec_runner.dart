// Executes complete frozen Component Model scripts on WASD’s Dart VM.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:wasd/src/component/execution.dart';
import 'package:wasd/src/component/host.dart';
import 'package:wasd/src/component/resource_trap.dart';
import 'package:wasd/src/component/unicode_scalar.dart';
import 'package:wasd/src/component/value_memory.dart';
import 'package:wasd/src/component/native_runtime.dart';
import 'package:wasd/src/component/model.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/execution_error.dart';

const _defaultManifest = 'test/fixtures/component_spec/manifest.json';
const _revision = '0220da84209397d9067c19cac83dae969aa85a7b';
const _counts = ['instantiations', 'definitions', 'returns', 'traps'];
const _repository = 'https://github.com/WebAssembly/component-model';
// Each selected script must pass in full. The complete run also executes
// pending files and reports every mismatch, unsupported command and dependency.
const _verifiedPaths = {
  'test/async/async-calls-sync.wast',
  'test/async/cancel-and-exclusive-lock.wast',
  'test/async/closed-stream.wast',
  'test/async/cross-task-future.wast',
  'test/async/deadlock.wast',
  'test/async/empty-wait.wast',
  'test/async/future-completion-order.wast',
  'test/async/passing-resources.wast',
  'test/async/sync-streams.wast',
  'test/async/validate-no-async-abi-for-sync-type.wast',
  'test/async/validate-no-stream-char.wast',
  'test/async/validate-task-return.wast',
  'test/async/wait-during-callback.wast',
  'test/linking/link-time-virtualization.wast',
  'test/linking/shared-everything-dynamic-linking.wast',
  'test/linking/unit.wast',
  'test/resources/borrows.wast',
  'test/resources/handle-table.wast',
  'test/resources/multiple-resources.wast',
  'test/validation/indicies.wast',
  'test/values/numerics.wast',
  'test/values/realloc.wast',
  'test/values/strings.wast',
  'test/values/transcode.wast',
};

final _frozenSources = _readComponentLock();

Map<String, Map<String, dynamic>> _readComponentLock() {
  final bytes = File('tool/component_spec.lock.json').readAsBytesSync();
  if (sha256.convert(bytes).toString() !=
      '71f40a86d80792635b46fad0a3f561c2f4cc637aba47af102ae65c21159f11d6') {
    throw StateError('Component lock differs from the frozen contract.');
  }
  final paths = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  return {
    for (final MapEntry(key: path, value: entry) in paths.entries)
      path: _anchor(path, entry),
  };
}

Map<String, dynamic> _anchor(String path, Map<String, dynamic> entry) {
  final counts = (entry['counts'] as Map).cast<String, int>();
  return {
    'path': path,
    'blob': entry['blob'],
    'sha256': entry['sha256'],
    'commands': counts.values.reduce((a, b) => a + b),
    'instantiations':
        (counts['module'] ?? 0) + (counts['module_instance'] ?? 0),
    'definitions': counts['module_definition'] ?? 0,
    'returns': counts['assert_return'] ?? 0,
    'traps': counts['assert_trap'] ?? 0,
    'counts': counts,
  };
}

/// Complete source files pinned to the Component Model revision.
List<Map<String, dynamic>> componentSpecInputs({bool verifiedOnly = false}) => [
  for (final path in verifiedOnly ? _verifiedPaths : _frozenSources.keys)
    {..._frozenSources[path]!, 'source': path},
];

/// Recognizes only the three string trap categories used by the frozen file.
/// Decode, link and lookup errors are never accepted as string traps.
bool matchesComponentStringTrap(Object error, String expected) =>
    switch (expected) {
      'string pointer/length out of bounds of memory' =>
        error is RangeError && error.name == 'pointer + length',
      'invalid utf-8' =>
        error is FormatException &&
            error.message.startsWith('Invalid UTF-8 byte'),
      'incomplete utf-8 byte sequence' =>
        error is FormatException &&
            error.message.startsWith('Unfinished UTF-8 octet sequence'),
      _ => false,
    };

/// Matches only invalid core character scalars, preserving typed VM causes.
/// Unknown wrappers, ordinary host errors and cause cycles never match.
bool matchesComponentCharTrap(Object error) =>
    _componentTrapCause(error) is WASIComponentInvalidCharException;

final _unknownHandleTrap = RegExp(r'^unknown handle index ([0-9]+)$');
final _wrongResourceTypeTrap = RegExp(
  r'^handle index ([0-9]+) used with the wrong type, expected guest-defined resource but found a different guest-defined resource$',
);

bool _isResourceTrap(String expected) =>
    expected == 'cannot remove owned resource while borrowed' ||
    _unknownHandleTrap.hasMatch(expected) ||
    _wrongResourceTypeTrap.hasMatch(expected);

/// Requires a canonical resource fault with the expected kind and guest index.
bool matchesComponentResourceTrap(Object error, String expected) {
  final cause = _componentTrapCause(error);
  if (cause is! WASIComponentResourceTrap) return false;
  if (expected == 'cannot remove owned resource while borrowed') {
    return cause.kind == WASIComponentResourceTrapKind.borrowed;
  }
  final match = switch (cause.kind) {
    WASIComponentResourceTrapKind.unknownHandle =>
      _unknownHandleTrap.firstMatch(expected),
    WASIComponentResourceTrapKind.wrongType =>
      _wrongResourceTypeTrap.firstMatch(expected),
    WASIComponentResourceTrapKind.borrowed => null,
  };
  return match != null && int.tryParse(match[1]!) == cause.handle;
}

/// Matches only ABI-origin list memory faults, including preserved VM causes.
/// Ordinary host exceptions and unknown wrappers never satisfy these traps.
bool matchesComponentMemoryTrap(Object error, String expected) {
  final cause = _componentTrapCause(error);
  return switch (expected) {
    'wasm trap: list content out-of-bounds' ||
    'realloc return: beyond end of memory' =>
      cause is WASIComponentMemoryBoundsException,
    'wasm trap: unaligned pointer' || 'realloc return: result not aligned' =>
      cause is WASIComponentMemoryAlignmentException,
    _ => false,
  };
}

Object? _componentTrapCause(Object error) {
  final seen = Set<Object>.identity();
  while (error is WasmExecutionErrorContext) {
    if (!seen.add(error)) return null;
    error = error.cause;
  }
  return error;
}

const _deadlock = 'deadlock detected: event loop cannot make further progress';
bool _expectsDeadlock(Object? expected) =>
    expected == _deadlock || expected == 'wasm trap: $_deadlock';

/// Requires an execution wrapper and a Core instruction-origin trap cause.
bool matchesComponentInitializationTrap(Object error, String expected) =>
    (expected == 'unreachable' ||
        expected == 'wasm trap: wasm `unreachable` instruction executed') &&
    error is WasmExecutionErrorContext &&
    _componentTrapCause(error) is WasmUnreachableTrap;

Never _unsupported(Map<String, Object?> record, String kind, String message) {
  record['status'] = 'unsupported';
  record['failure_kind'] = kind;
  throw UnsupportedError(message);
}

WasmComponent _decodeComponent(Uint8List bytes, Map<String, Object?> record) {
  record['phase'] = 'decode';
  try {
    return WasmComponent.decode(bytes);
  } on FormatException catch (error) {
    // These two opcodes are defined in the fixed target, but not decoded yet.
    // Other invalid enum bytes also say "Unsupported" and are not features.
    if (error.message ==
            'Unsupported Wasm component canonical definition: 0x2e.' ||
        error.message ==
            'Unsupported Wasm component canonical definition: 0x2f.') {
      record['status'] = 'unsupported';
      record['failure_kind'] = 'unsupported_feature';
    }
    rethrow;
  }
}

String? _malformedDiagnostic(Object error) {
  if (error is! FormatException) return null;
  final message = error.message;
  if (message.startsWith('Unexpected EOF while reading ')) {
    return 'unexpected end-of-file';
  }
  return switch (message) {
    'Invalid varuint32 encoding: integer too large.' => 'integer too large',
    'Invalid varuint32 encoding: integer representation too long.' =>
      'integer representation too long',
    'Invalid Wasm component magic number.' => 'magic header not detected',
    // Version/layer errors do not distinguish a nested Core header from an
    // unknown Component version, which require different spec diagnostics.
    _ => null,
  };
}

bool? _matchesInvalidDiagnostic(
  List<WasmComponentValidationError> errors,
  String expected,
) {
  final diagnostic = switch (expected) {
    'the `async` canonical option requires an async function type' =>
      'Wasm component async option requires an async function type.',
    '`task.return` result cannot contain a `borrow` type' =>
      'Wasm component task.return result type cannot contain borrow.',
    '`stream<char>` is not valid' =>
      'Wasm component stream element type cannot be char.',
    _ => null,
  };
  if (diagnostic != null) {
    return errors.any((error) => error.message == diagnostic);
  }
  if (expected != '' && expected != 'type index out of bounds') return null;
  return errors.any(
    (error) =>
        error.path.startsWith('type[') &&
        RegExp(
          r'^Unknown Wasm component value type index: [0-9]+\.$',
        ).hasMatch(error.message),
  );
}

void _checkFields(Map object, Set<String> allowed) {
  if (object.keys.any((key) => !allowed.contains(key))) {
    throw const FormatException('Unsupported Component JSON field.');
  }
}

WasmComponentFunctionTypeContext _exportType(
  WasmComponent component,
  String name,
) {
  for (final export in component.exports) {
    if (export.name != name ||
        export.sort.kind != WasmComponentSortKind.function) {
      continue;
    }
    final types = component.componentFunctionIndexTypeContexts;
    final index = export.sort.index;
    if (index >= 0 && index < types.length && types[index] != null) {
      return types[index]!;
    }
    throw UnsupportedError('Unavailable Component export signature: $name');
  }
  throw StateError('Component function export `$name` not found.');
}

String _valueTypeName(
  WasmComponentValueType type,
  WasmComponentFunctionTypeContext context,
) {
  if (type.kind == WasmComponentValueTypeKind.primitive) {
    return switch (type.primitive) {
      WasmComponentPrimitiveValueType.boolean => 'bool',
      WasmComponentPrimitiveValueType.u8 => 'u8',
      WasmComponentPrimitiveValueType.s8 => 's8',
      WasmComponentPrimitiveValueType.u16 => 'u16',
      WasmComponentPrimitiveValueType.s16 => 's16',
      WasmComponentPrimitiveValueType.u32 => 'u32',
      WasmComponentPrimitiveValueType.char => 'char',
      WasmComponentPrimitiveValueType.string => 'string',
      _ => throw UnsupportedError('Unsupported Component scalar type.'),
    };
  }
  final index = type.typeIndex;
  final definition =
      context.typeScope?.definitionAt(index) ??
      (index != null && index >= 0 && index < context.typeDefinitions.length
          ? context.typeDefinitions[index]
          : null);
  final defined = definition?.definedValue;
  if (defined?.kind == WasmComponentDefinedValueTypeKind.flags) {
    return 'flags';
  }
  if (defined?.kind == WasmComponentDefinedValueTypeKind.list &&
      defined?.elementType?.primitive == WasmComponentPrimitiveValueType.u32) {
    return 'list';
  }
  throw UnsupportedError('Unsupported Component value type.');
}

Object _decodeValue(
  Object? raw,
  WasmComponentValueType type,
  WasmComponentFunctionTypeContext context, {
  bool allowList = false,
}) {
  if (raw is! Map) throw const FormatException('Expected a Component value.');
  _checkFields(raw, const {'type', 'value'});
  final name = _valueTypeName(type, context);
  if (raw['type'] != name) {
    throw const FormatException(
      'Component value type does not match export signature.',
    );
  }
  final value = raw['value'];
  switch (name) {
    case 'list':
      if (!allowList) {
        throw UnsupportedError('Component list results are not supported.');
      }
      if (value is! List) throw const FormatException('Invalid list value.');
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.list,
        rawBytes: Uint8List(0),
        items: [
          for (final element in value)
            WasmComponentValueData(
              kind: WasmComponentValueDataKind.integer,
              rawBytes: Uint8List(0),
              integer: _decodeValue(
                element,
                const WasmComponentValueType.primitive(
                  WasmComponentPrimitiveValueType.u32,
                ),
                context,
              ),
            ),
        ],
      );
    case 'string':
      if (value is String) return value;
      throw const FormatException('Invalid string value.');
    case 'char':
      if (singleWASIComponentUnicodeScalar(value) != null) {
        return value as String;
      }
      throw const FormatException('Invalid char value.');
    case 'bool':
      if (value is bool) return value;
      throw const FormatException('Invalid bool value.');
    case 'flags':
      if (value is! List ||
          value.any((label) => label is! String) ||
          value.toSet().length != value.length) {
        throw const FormatException('Invalid flags value.');
      }
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.flags,
        rawBytes: Uint8List(0),
        labels: value.cast<String>(),
      );
    default:
      final (minimum, maximum) = switch (name) {
        'u8' => (0, 255),
        's8' => (-128, 127),
        'u16' => (0, 65535),
        's16' => (-32768, 32767),
        'u32' => (0, 4294967295),
        _ => throw UnsupportedError('Unsupported Component scalar type: $name'),
      };
      final integer =
          value is String && RegExp(r'^(0|-?[1-9][0-9]*)$').hasMatch(value)
          ? int.tryParse(value)
          : null;
      if (integer == null || integer < minimum || integer > maximum) {
        throw FormatException('Invalid $name value.');
      }
      return integer;
  }
}

bool _sameValue(Object expected, Object? actual) {
  if (expected is WasmComponentValueData) {
    if (actual is! WasmComponentValueData ||
        actual.kind != WasmComponentValueDataKind.flags ||
        actual.labels.length != expected.labels.length ||
        actual.labels.toSet().length != actual.labels.length) {
      return false;
    }
    final labels = actual.labels.toSet();
    return expected.labels.every(labels.contains);
  }
  return switch (expected) {
    int() => actual is int && actual == expected,
    bool() => actual is bool && actual == expected,
    String() => actual is String && actual == expected,
    _ => false,
  };
}

Object? _reportValue(Object? value) =>
    value is WasmComponentValueData ? value.labels : value;

/// Executes a prepared script. Unsupported commands, values and traps fail.
/// A single resource scope preserves live instances throughout the script.
Future<Map<String, Object?>> executeComponentSpecScript(
  Map<String, dynamic> script, {
  required Directory directory,
}) async {
  final records = <Map<String, Object?>>[];
  final host = WASIComponentHost();
  final definitions = <String, WasmComponent>{};
  final failedDefinitions = <String, int>{};
  final instances = <String, ComponentRuntime>{};
  final failedInstances = <String, int>{};
  final runtimes = <ComponentRuntime>[];
  final observedFailures = Map<Map<String, Object?>, Set<Object>>.identity();
  final unownedFailures = Set<Object>.identity();
  final settlementFailures = <Map<String, Object?>>[];
  bool observe(Map<String, Object?> record, Object error) =>
      (observedFailures[record] ??= Set<Object>.identity()).add(error);
  ComponentRuntime? current;
  int? failedCurrent;
  final commands = script['commands'];
  if (commands is! List || commands.isEmpty) {
    return {
      'status': 'failed',
      'error': 'Missing or empty Component commands.',
      'commands': records,
      'totals': _totals(records),
    };
  }
  await host.table.runScoped(() async {
    for (var i = 0; i < commands.length; i++) {
      final raw = commands[i];
      final record = <String, Object?>{
        'index': i,
        'passed': false,
        'status': 'failed',
        'phase': 'input',
      };
      records.add(record);
      try {
        if (raw is! Map<String, dynamic>) {
          throw const FormatException('Command must be an object.');
        }
        final type = raw['type'];
        record['type'] = type;
        record['line'] = raw['line'];
        switch (type) {
          case 'module':
          case 'module_definition':
            if (type == 'module') {
              current = null;
              failedCurrent = i;
              if (raw['name'] case final String name when name.isNotEmpty) {
                instances.remove(name);
                failedInstances[name] = i;
              }
            } else if (raw['name'] case final String name
                when name.isNotEmpty) {
              definitions.remove(name);
              failedDefinitions[name] = i;
            }
            _checkFields(raw, const {
              'type',
              'line',
              'name',
              'filename',
              'module_type',
            });
            final encoding = raw['module_type'];
            if (encoding != null && encoding != 'binary') {
              throw UnsupportedError('Only binary components are supported.');
            }
            final name = raw['name'];
            if (raw.containsKey('name') && (name is! String || name.isEmpty)) {
              throw const FormatException(
                'Component name must be a non-empty string.',
              );
            }
            final file = _inputFile(directory, raw['filename']);
            final bytes = file.readAsBytesSync();
            record['binary_sha256'] = sha256.convert(bytes).toString();
            final component = _decodeComponent(bytes, record);
            if (type == 'module_definition') {
              record['phase'] = 'validate';
              final errors = component.validate();
              if (errors.isNotEmpty) {
                throw FormatException(
                  'Component definition validation failed: ${errors.join(', ')}',
                );
              }
              if (name is String) {
                definitions[name] = component;
                failedDefinitions.remove(name);
                record['definition'] = name;
              }
            } else {
              final runtime = ComponentRuntime(
                component: component,
                host: host,
              );
              runtimes.add(runtime);
              record['phase'] = 'initialize';
              await WASIComponentGuestStore.withOwner(
                record,
                () => runtime.runClosed(runtime.initialize),
              );
              current = runtime;
              failedCurrent = null;
              if (name is String) {
                instances[name] = runtime;
                failedInstances.remove(name);
                record['instance'] = name;
              }
            }
            break;
          case 'module_instance':
            current = null;
            failedCurrent = i;
            _checkFields(raw, const {'type', 'line', 'instance', 'module'});
            final name = raw['module'];
            final instance = raw['instance'];
            if (name is! String ||
                name.isEmpty ||
                instance is! String ||
                instance.isEmpty) {
              throw const FormatException(
                'Component instance requires definition and instance names.',
              );
            }
            instances.remove(instance);
            failedInstances[instance] = i;
            final definitionFailure = failedDefinitions[name];
            if (definitionFailure != null) {
              record['status'] = 'not_executed';
              record['dependency_index'] = definitionFailure;
              throw StateError('Component definition `$name` is unavailable.');
            }
            final component = definitions[name];
            if (component == null) {
              throw StateError('Unknown component definition `$name`.');
            }
            final runtime = ComponentRuntime(component: component, host: host);
            runtimes.add(runtime);
            record['phase'] = 'initialize';
            await WASIComponentGuestStore.withOwner(
              record,
              () => runtime.runClosed(runtime.initialize),
            );
            current = runtime;
            failedCurrent = null;
            instances[instance] = runtime;
            failedInstances.remove(instance);
            record['definition'] = name;
            record['instance'] = instance;
            break;
          case 'assert_invalid':
          case 'assert_malformed':
          case 'assert_uninstantiable':
            _checkFields(raw, const {
              'type',
              'line',
              'filename',
              'module_type',
              'text',
            });
            final expected = raw['text'];
            if (expected is! String) {
              throw const FormatException('Expected a diagnostic string.');
            }
            record['expected_diagnostic'] = expected;
            final encoding = raw['module_type'];
            if (encoding != 'binary' &&
                !(type == 'assert_malformed' && encoding == 'text')) {
              throw const FormatException('Expected a binary Component input.');
            }
            final bytes = _inputFile(
              directory,
              raw['filename'],
            ).readAsBytesSync();
            record['binary_sha256'] = sha256.convert(bytes).toString();
            if (encoding == 'text') {
              _unsupported(
                record,
                'unsupported_text',
                'Component text decoding is not implemented.',
              );
            }
            WasmComponent? component;
            Object? decodeError;
            try {
              component = _decodeComponent(bytes, record);
            } catch (error) {
              decodeError = error;
            }
            if (decodeError != null) {
              if (type != 'assert_malformed' ||
                  record['status'] == 'unsupported') {
                throw decodeError;
              }
              record['observed_diagnostic'] = decodeError.toString();
              final actual = _malformedDiagnostic(decodeError);
              if (actual == null) {
                _unsupported(
                  record,
                  'unsupported_diagnostic',
                  'Unrecognized structural decoder diagnostic: $decodeError',
                );
              }
              if (expected.isNotEmpty && actual != expected) {
                throw StateError(
                  'Structural decoder diagnostic differs from `$expected`: $decodeError',
                );
              }
              record['error_type'] = decodeError.runtimeType.toString();
              break;
            }
            if (type == 'assert_malformed') {
              throw StateError(
                'Component binary decoded without a structural error.',
              );
            }
            record['phase'] = 'validate';
            final decoded = component!;
            final errors = decoded.validate();
            record['validation_errors'] = [
              for (final error in errors)
                {'path': error.path, 'message': error.message},
            ];
            if (type == 'assert_invalid') {
              if (errors.isEmpty) {
                throw StateError('Component passed semantic validation.');
              }
              final matches = _matchesInvalidDiagnostic(errors, expected);
              if (matches == null) {
                _unsupported(
                  record,
                  'unsupported_diagnostic',
                  'Unsupported expected validation diagnostic: $expected',
                );
              }
              if (!matches) {
                throw StateError(
                  'Semantic validation diagnostic differs from `$expected`: ${errors.join(', ')}',
                );
              }
              break;
            }
            if (errors.isNotEmpty) {
              throw StateError(
                'Component failed validation before initialization: ${errors.join(', ')}',
              );
            }
            record['phase'] = 'initialize';
            // Negative instantiation owns a separate table; it cannot release
            // or replace handles belonging to the current positive instance.
            final candidateHost = WASIComponentHost();
            Object? initializationError;
            await candidateHost.table.runScoped(() async {
              final runtime = ComponentRuntime(
                component: decoded,
                host: candidateHost,
              );
              try {
                await runtime.runClosed(runtime.initialize);
              } catch (error) {
                initializationError = error;
              } finally {
                try {
                  await runtime.dispose();
                } catch (error) {
                  initializationError ??= error;
                }
              }
            });
            if (initializationError == null) {
              throw StateError('Component initialized without trapping.');
            }
            record['observed_diagnostic'] = initializationError.toString();
            if (!matchesComponentInitializationTrap(
              initializationError!,
              expected,
            )) {
              if (expected != 'unreachable' &&
                  expected !=
                      'wasm trap: wasm `unreachable` instruction executed') {
                _unsupported(
                  record,
                  'unsupported_diagnostic',
                  'Unsupported expected initialization trap: $expected',
                );
              }
              throw StateError(
                'Unexpected initialization error: $initializationError',
              );
            }
            record['error_type'] = initializationError.runtimeType.toString();
            break;
          case 'action':
          case 'assert_return':
          case 'assert_trap':
            _checkFields(
              raw,
              type == 'action'
                  ? const {'type', 'line', 'action'}
                  : type == 'assert_return'
                  ? const {'type', 'line', 'action', 'expected'}
                  : const {'type', 'line', 'action', 'text'},
            );
            final action = raw['action'];
            if (action is! Map ||
                action['type'] != 'invoke' ||
                (action['module'] != null &&
                    (action['module'] is! String ||
                        (action['module'] as String).isEmpty)) ||
                action['field'] is! String ||
                action['args'] is! List) {
              throw UnsupportedError('Expected a Component invoke.');
            }
            _checkFields(action, const {'type', 'module', 'field', 'args'});
            final instance = action['module'];
            final runtime = instance == null ? current : instances[instance];
            if (runtime == null) {
              record['status'] = 'not_executed';
              final failure = instance == null
                  ? failedCurrent
                  : failedInstances[instance];
              if (failure != null) {
                record['dependency_index'] = failure;
              }
              throw StateError('No initialized component.');
            }
            final name = action['field'] as String;
            final context = _exportType(runtime.component, name);
            final params = context.functionType.params;
            final rawArgs = action['args'] as List;
            if (rawArgs.length != params.length) {
              throw const FormatException(
                'Component invocation argument count mismatch.',
              );
            }
            final args = <Object?>[
              for (var j = 0; j < params.length; j++)
                _decodeValue(
                  rawArgs[j],
                  params[j].type,
                  context,
                  allowList: true,
                ),
            ];
            Future<Object?> invoke() async {
              final priorOwner = runtime.failureOwner;
              try {
                return await WASIComponentGuestStore.withOwner(
                  record,
                  () =>
                      runtime.runClosed(() => runtime.invokeExport(name, args)),
                );
              } catch (_) {
                final owner = runtime.failureOwner;
                if (owner is Map<String, Object?> &&
                    !identical(owner, record)) {
                  record['dependency_index'] = owner['index'];
                  if (identical(owner, priorOwner)) {
                    record['status'] = 'not_executed';
                  }
                }
                rethrow;
              }
            }

            record['export'] = name;
            if (type == 'action') {
              record['phase'] = 'invoke';
              await invoke();
            } else if (type == 'assert_return') {
              final expected = raw['expected'];
              final resultType = context.functionType.result;
              if (expected is! List ||
                  expected.length != (resultType == null ? 0 : 1)) {
                throw UnsupportedError(
                  'Component result shape differs from expected values.',
                );
              }
              final value = resultType == null
                  ? null
                  : _decodeValue(expected.single, resultType, context);
              record['phase'] = 'invoke';
              final actual = await invoke();
              record['expected'] = _reportValue(value);
              record['actual'] = _reportValue(actual);
              if (resultType == null
                  ? actual != null
                  : !_sameValue(value!, actual)) {
                throw StateError(
                  'Component result differs from the expected value.',
                );
              }
            } else {
              final expected = raw['text'];
              if (!_expectsDeadlock(expected) &&
                  expected != 'string pointer/length out of bounds of memory' &&
                  expected != 'invalid utf-8' &&
                  expected != 'incomplete utf-8 byte sequence' &&
                  expected != 'invalid `char` bit pattern' &&
                  expected != 'wasm trap: list content out-of-bounds' &&
                  expected != 'wasm trap: unaligned pointer' &&
                  expected != 'realloc return: beyond end of memory' &&
                  expected != 'realloc return: result not aligned' &&
                  !(expected is String && _isResourceTrap(expected))) {
                throw UnsupportedError('Unsupported expected trap: $expected');
              }
              // Only the invocation may satisfy a trap; arguments, signature
              // lookup, decoding, linking and initialization are outside here.
              Object? invocationError;
              record['phase'] = 'invoke';
              try {
                await invoke();
              } catch (error) {
                invocationError = error;
                observe(record, error);
              }
              if (invocationError == null) {
                throw StateError('Invocation did not trap.');
              }
              // A poisoned store can rethrow another command's trap before
              // this invocation starts. It cannot satisfy this assertion.
              if (record.containsKey('dependency_index')) {
                throw invocationError;
              }
              final matches = _expectsDeadlock(expected)
                  ? _componentTrapCause(invocationError) is ComponentDeadlock
                  : expected == 'invalid `char` bit pattern'
                  ? matchesComponentCharTrap(invocationError)
                  : matchesComponentStringTrap(
                          invocationError,
                          expected as String,
                        ) ||
                        matchesComponentMemoryTrap(invocationError, expected) ||
                        matchesComponentResourceTrap(invocationError, expected);
              if (!matches) {
                throw StateError(
                  'Unexpected invocation error: $invocationError',
                );
              }
              record['trap'] = expected;
              record['error_type'] = invocationError.runtimeType.toString();
            }
            break;
          default:
            _unsupported(
              record,
              'unsupported_command',
              'Unsupported Component command: $type',
            );
        }
        record['passed'] = true;
        record['status'] = 'passed';
      } catch (error) {
        observe(record, error);
        if (error is UnsupportedError && record['status'] == 'failed') {
          record['status'] = 'unsupported';
          record['failure_kind'] = 'unsupported_feature';
        }
        record['error'] = error.toString();
        record['error_type'] = error.runtimeType.toString();
      }
    }
    for (final runtime in runtimes) {
      void recordFailure(Object error, String phase) {
        final failure = <String, Object?>{
          'phase': phase,
          'error': error.toString(),
          'error_type': error.runtimeType.toString(),
        };
        final command = runtime.failureOwner;
        if (command is! Map<String, Object?> || !records.contains(command)) {
          if (unownedFailures.add(error)) settlementFailures.add(failure);
          return;
        }
        if (!observe(command, error)) return;
        if (command['passed'] != true) {
          command['settlement_failure'] = failure;
          return;
        }
        command.addAll({'passed': false, 'status': 'failed', ...failure});
      }

      try {
        await runtime.runClosed(runtime.settle);
      } catch (error) {
        recordFailure(error, 'settle');
      } finally {
        try {
          await runtime.dispose();
        } catch (error) {
          recordFailure(error, 'dispose');
        }
      }
    }
  });
  return {
    'status':
        settlementFailures.isEmpty &&
            records.every((record) => record['passed'] == true)
        ? 'passed'
        : 'failed',
    'commands': records,
    'totals': _totals(records),
    if (settlementFailures.isNotEmpty)
      'settlement_failures': settlementFailures,
  };
}

Map<String, int> _totals(List<Map<String, Object?>> records) {
  final passed = records.where((record) => record['passed'] == true).length;
  final result = <String, int>{
    'commands_seen': records.length,
    'commands_passed': passed,
    'commands_failed': records
        .where((record) => record['status'] == 'failed')
        .length,
    'commands_unsupported': records
        .where((record) => record['status'] == 'unsupported')
        .length,
    'commands_not_executed': records
        .where((record) => record['status'] == 'not_executed')
        .length,
    'commands_skipped': 0,
  };
  for (final entry in {
    'instantiations': const {'module', 'module_instance'},
    'definitions': const {'module_definition'},
    'returns': const {'assert_return'},
    'traps': const {'assert_trap'},
    'invalid': const {'assert_invalid'},
    'malformed': const {'assert_malformed'},
    'uninstantiable': const {'assert_uninstantiable'},
    'actions': const {'action'},
  }.entries) {
    final selected = records.where(
      (record) => entry.value.contains(record['type']),
    );
    result['${entry.key}_seen'] = selected.length;
    result['${entry.key}_passed'] = selected
        .where((record) => record['passed'] == true)
        .length;
  }
  return result;
}

File _inputFile(Directory base, Object? path) {
  if (path is! String ||
      path.isEmpty ||
      path.startsWith('/') ||
      path.contains('\\') ||
      path.split('/').contains('..')) {
    throw FormatException('Invalid relative input path: $path');
  }
  return File('${base.path}/$path');
}

void _verifyHash(File file, Object? expected) {
  if (expected is! String ||
      sha256.convert(file.readAsBytesSync()).toString() != expected) {
    throw StateError('SHA-256 mismatch: ${file.path}');
  }
}

/// Verifies the complete source before fresh conversion and WASD execution.
/// [usePreparedInputs] is only for offline unit tests of the command executor;
/// official CLI runs always convert the checked-in WAST again.
Future<Map<String, Object?>> runComponentSpecManifest(
  File manifest, {
  String converter = '.toolchains/bin/wasm-tools',
  bool usePreparedInputs = false,
  Directory? sourceRoot,
  bool verifiedOnly = false,
}) async {
  final reports = <Map<String, Object?>>[];
  final result = <String, Object?>{
    'kind': 'component-assertion-execution',
    'engine': 'wasd',
    'runtime': 'dart-vm',
    'status': 'failed',
    'input_mode': usePreparedInputs ? 'verified-prepared' : 'fresh-conversion',
    'files': reports,
  };
  Directory? temporary;
  try {
    if ((sourceRoot != null && usePreparedInputs) ||
        (sourceRoot == null && verifiedOnly)) {
      throw ArgumentError('Select one Component input profile.');
    }
    final inventory = sourceRoot == null
        ? jsonDecode(manifest.readAsStringSync()) as Map
        : {
            'kind': 'wasd-component-execution-inputs',
            'revision': _revision,
            'repository': _repository,
            'files': componentSpecInputs(verifiedOnly: verifiedOnly),
          };
    result['profile'] = sourceRoot == null
        ? 'manifest'
        : verifiedOnly
        ? 'verified'
        : 'complete';
    final files = inventory['files'];
    if (inventory['kind'] != 'wasd-component-execution-inputs' ||
        inventory['revision'] != _revision ||
        files is! List ||
        files.isEmpty) {
      throw const FormatException(
        'Invalid or empty frozen Component inventory.',
      );
    }
    final base = sourceRoot?.absolute ?? manifest.absolute.parent;
    if (usePreparedInputs) {
      result['converter'] = inventory['converter'];
    } else {
      final version = await Process.run(converter, ['--version']);
      if (version.exitCode != 0 ||
          !'${version.stdout}'.trim().startsWith('wasm-tools 1.262.0 ')) {
        throw StateError(
          'Expected pinned wasm-tools 1.262.0: ${version.stdout}',
        );
      }
      result['converter'] = {
        'name': 'wasm-tools',
        'version': '${version.stdout}'.trim(),
        'command': 'json-from-wast',
        'executable_sha256': sha256
            .convert(File(converter).readAsBytesSync())
            .toString(),
      };
      temporary = await Directory.systemTemp.createTemp('wasd-component-spec-');
    }
    for (var i = 0; i < files.length; i++) {
      final report = <String, Object?>{'index': i, 'status': 'failed'};
      reports.add(report);
      try {
        final entry = files[i];
        if (entry is! Map) {
          throw const FormatException('File entry must be an object.');
        }
        report['path'] = entry['path'];
        final anchor = _frozenSources[entry['path']];
        if (inventory['repository'] != _repository ||
            anchor == null ||
            anchor.entries.any(
              (field) =>
                  field.key != 'counts' && entry[field.key] != field.value,
            )) {
          throw const FormatException(
            'Frozen Component source identity mismatch.',
          );
        }
        final source = _inputFile(base, entry['source']);
        _verifyHash(source, entry['sha256']);
        final bytes = source.readAsBytesSync();
        final prefix = utf8.encode('blob ${bytes.length}\u0000');
        final object = Uint8List(prefix.length + bytes.length)
          ..setAll(0, prefix)
          ..setAll(prefix.length, bytes);
        if (sha1.convert(object).toString() != entry['blob']) {
          throw StateError('Git blob mismatch: ${source.path}');
        }
        report['source'] = {
          'repository': inventory['repository'],
          'revision': _revision,
          'path': entry['path'],
          'git_blob': entry['blob'],
          'sha256': entry['sha256'],
        };
        final File prepared;
        if (usePreparedInputs) {
          final inputs = entry['inputs'];
          if (inputs is! List || inputs.isEmpty) {
            throw const FormatException('Missing prepared input hashes.');
          }
          for (final input in inputs) {
            _verifyHash(_inputFile(base, input['path']), input['sha256']);
          }
          prepared = _inputFile(base, entry['prepared']);
          if (!inputs.any((input) => input['path'] == entry['prepared'])) {
            throw const FormatException('Prepared JSON has no verified hash.');
          }
          final script = jsonDecode(prepared.readAsStringSync()) as Map;
          for (final command in script['commands'] as List) {
            if (!command.containsKey('filename')) {
              continue;
            }
            final binary = _inputFile(prepared.parent, command['filename']);
            if (!inputs.any(
              (input) =>
                  _inputFile(base, input['path']).absolute.path ==
                  binary.absolute.path,
            )) {
              throw FormatException(
                'Binary has no verified hash: ${binary.path}',
              );
            }
          }
        } else {
          final directory = Directory('${temporary!.path}/$i')..createSync();
          prepared = File('${directory.path}/script.json');
          final conversion = await Process.run(File(converter).absolute.path, [
            'json-from-wast',
            source.path,
            '-o',
            prepared.path,
          ], workingDirectory: directory.path);
          if (conversion.exitCode != 0 || !prepared.existsSync()) {
            throw StateError('WAST conversion failed: ${conversion.stderr}');
          }
        }
        final script =
            jsonDecode(prepared.readAsStringSync()) as Map<String, dynamic>;
        report['prepared_json_sha256'] = sha256
            .convert(prepared.readAsBytesSync())
            .toString();
        report.addAll(
          await executeComponentSpecScript(script, directory: prepared.parent),
        );
        if (sourceRoot != null) {
          final counts = <String, int>{};
          for (final command in script['commands'] as List) {
            counts.update(
              command['type'] as String,
              (n) => n + 1,
              ifAbsent: () => 1,
            );
          }
          final expected = anchor['counts'] as Map;
          if (counts.length != expected.length ||
              counts.entries.any((e) => expected[e.key] != e.value)) {
            throw StateError('Command kinds differ from the frozen inventory.');
          }
        }
        final totals = report['totals'] as Map;
        if (totals['commands_seen'] != entry['commands'] ||
            _counts.any((kind) => totals['${kind}_seen'] != entry[kind])) {
          report['status'] = 'failed';
          report['error'] =
              'Converted command counts differ from the frozen inventory.';
        }
      } catch (error) {
        report['status'] = 'failed';
        report['error'] = error.toString();
      }
    }
    result['status'] = reports.every((report) => report['status'] == 'passed')
        ? 'passed'
        : 'failed';
  } catch (error) {
    result['error'] = error.toString();
  } finally {
    if (temporary != null) {
      try {
        await temporary.delete(recursive: true);
      } catch (error) {
        result['status'] = 'failed';
        result['cleanup_error'] = error.toString();
      }
    }
  }
  final totals = <String, int>{
    'files_total': reports.length,
    'files_passed': reports
        .where((report) => report['status'] == 'passed')
        .length,
    'files_failed': reports
        .where((report) => report['status'] != 'passed')
        .length,
    ..._totals(const []),
  };
  for (final report in reports) {
    final counts = report['totals'];
    if (counts is! Map) continue;
    for (final key in _totals(const []).keys) {
      totals[key] = totals[key]! + (counts[key] as int);
    }
  }
  result['totals'] = totals;
  return result;
}

Future<void> main(List<String> args) async {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.writeln(
      'Usage: dart run tool/component_spec_runner.dart '
      '[--manifest=path | --source-root=path [--verified-only]] '
      '[--json-from-wast=path] [--output-json=path]',
    );
    return;
  }
  const options = [
    '--source-root=',
    '--manifest=',
    '--json-from-wast=',
    '--output-json=',
  ];
  final verified = args.contains('--verified-only');
  final upstream = args.any((arg) => arg.startsWith('--source-root='));
  if ((verified && !upstream) ||
      (upstream && args.any((arg) => arg.startsWith('--manifest='))) ||
      args.any(
        (arg) => arg != '--verified-only' && !options.any(arg.startsWith),
      )) {
    stderr.writeln('Unknown Component runner argument.');
    exitCode = 1;
    return;
  }
  String option(String key, String fallback) => args
      .firstWhere(
        (arg) => arg.startsWith('$key='),
        orElse: () => '$key=$fallback',
      )
      .substring(key.length + 1);
  final report = await runComponentSpecManifest(
    File(option('--manifest', _defaultManifest)),
    sourceRoot: upstream ? Directory(option('--source-root', '')) : null,
    verifiedOnly: verified,
    converter: option('--json-from-wast', '.toolchains/bin/wasm-tools'),
  );
  final file = File(
    option('--output-json', '.dart_tool/component_spec/values.json'),
  );
  await file.parent.create(recursive: true);
  await file.writeAsString(
    '${const JsonEncoder.withIndent('  ').convert(report)}\n',
  );
  final totals = report['totals'] as Map;
  stdout.writeln(
    'Component ${report['profile']}: ${report['status']}; '
    '${totals['files_passed']}/${totals['files_total']} files; '
    '${totals['commands_passed']}/${totals['commands_seen']} commands; '
    '${totals['commands_failed']} failed; ${totals['commands_unsupported']} unsupported; '
    '${totals['commands_not_executed']} blocked; ${totals['commands_skipped']} skipped.',
  );
  if (report['status'] != 'passed') exitCode = 1;
}
