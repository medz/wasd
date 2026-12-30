import 'dart:convert';
import 'dart:typed_data';

import 'package:wasd/src/wasm/backend/native/interpreter/byte_reader.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/execution_error.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/imports.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/instance.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/memory.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/module.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/predecode.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/runtime_global.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/table.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/validator.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/value.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/vm.dart'
    show WasmFunctionReference, WasmGuestException;
import 'package:wasd/src/wasm/features.dart';
import 'package:wasd/src/wasm/store.dart' show WasmLimitError;

import 'spec_v128_codec.dart' as spec_v128;

final class _SpecRunnerFailure implements Exception {
  _SpecRunnerFailure(this.reason, this.details);

  final String reason;
  final String details;

  @override
  String toString() => '$reason: $details';
}

final class _CommandResult {
  const _CommandResult._({
    required this.passed,
    required this.skipped,
    this.reason,
    this.details,
  });

  final bool passed;
  final bool skipped;
  final String? reason;
  final String? details;

  factory _CommandResult.pass() =>
      const _CommandResult._(passed: true, skipped: false);

  factory _CommandResult.skip(String reason, String details) =>
      _CommandResult._(
        passed: false,
        skipped: true,
        reason: reason,
        details: details,
      );

  factory _CommandResult.fail(String reason, String details) =>
      _CommandResult._(
        passed: false,
        skipped: false,
        reason: reason,
        details: details,
      );
}

final class _ExpectedValue {
  const _ExpectedValue.i32(int this.value)
    : type = 'i32',
      isNaN = false,
      floatBits = null,
      expectsRef = false,
      expectsNullRef = false,
      v128Raw = null,
      alternatives = null;
  const _ExpectedValue.i64(BigInt this.value)
    : type = 'i64',
      isNaN = false,
      floatBits = null,
      expectsRef = false,
      expectsNullRef = false,
      v128Raw = null,
      alternatives = null;
  const _ExpectedValue.f32(int this.floatBits)
    : type = 'f32',
      isNaN = false,
      value = null,
      expectsRef = false,
      expectsNullRef = false,
      v128Raw = null,
      alternatives = null;
  const _ExpectedValue.f64(BigInt this.floatBits)
    : type = 'f64',
      isNaN = false,
      value = null,
      expectsRef = false,
      expectsNullRef = false,
      v128Raw = null,
      alternatives = null;
  const _ExpectedValue.nan(this.type)
    : isNaN = true,
      value = null,
      floatBits = null,
      expectsRef = false,
      expectsNullRef = false,
      v128Raw = null,
      alternatives = null;
  _ExpectedValue.v128(WasmV128 this.value, {this.v128Raw})
    : type = 'v128',
      isNaN = false,
      floatBits = null,
      expectsRef = false,
      expectsNullRef = false,
      alternatives = null;
  _ExpectedValue.either(this.alternatives)
    : type = 'either',
      isNaN = false,
      value = null,
      floatBits = null,
      expectsRef = false,
      expectsNullRef = false,
      v128Raw = null;
  const _ExpectedValue.ref(this.type, {required this.expectsNullRef})
    : isNaN = false,
      value = null,
      floatBits = null,
      expectsRef = true,
      v128Raw = null,
      alternatives = null;

  final String type;
  final bool isNaN;
  final Object? value;
  final Object? floatBits;
  final bool expectsRef;
  final bool expectsNullRef;
  final Map<String, Object?>? v128Raw;
  final List<_ExpectedValue>? alternatives;
}

final class _ScriptExecutionState {
  _ScriptExecutionState({
    required Set<CoreFeature> features,
    required Uint8List Function(String filename) moduleLoader,
  }) : _features = features,
       _moduleLoader = moduleLoader;

  final Set<CoreFeature> _features;
  final Uint8List Function(String filename) _moduleLoader;

  final _moduleDefinitions = <String, ValidatedModule>{};
  ValidatedModule? _anonymousModuleDefinition;
  final Map<String, WasmInstance> _namedModules = <String, WasmInstance>{};
  final Map<String, WasmInstance> _registeredModules = <String, WasmInstance>{};
  final WasmMemory _spectestMemory = WasmMemory(minPages: 1, maxPages: 2);
  final WasmMemory _spectestSharedMemory = WasmMemory(
    minPages: 1,
    maxPages: 2,
    shared: true,
  );
  final WasmTable _spectestTable = WasmTable(
    refType: WasmRefType.funcref,
    min: 10,
    max: 20,
    refTypeSignature: '70',
  );
  final WasmTable _spectestTable64 = WasmTable(
    refType: WasmRefType.funcref,
    min: 10,
    max: 20,
    isTable64: true,
    refTypeSignature: '70',
  );

  WasmInstance? _currentInstance;

  _CommandResult executeCommand(Map<String, Object?> command) {
    final type = command['type'];
    if (type is! String) {
      return _CommandResult.fail(
        'invalid-command',
        'Missing string command type.',
      );
    }

    try {
      switch (type) {
        case 'module_instance':
          return _handleModuleInstance(command);
        case 'module_definition':
        case 'module':
          return _handleModule(command);
        case 'register':
          return _handleRegister(command);
        case 'action':
          _runAction(_readAction(command));
          return _CommandResult.pass();
        case 'assert_return':
          return _handleAssertReturn(command);
        case 'assert_trap':
        case 'assert_exhaustion':
        case 'assert_exception':
          return _assertActionFails(type, _readAction(command));
        case 'assert_invalid':
        case 'assert_unlinkable':
        case 'assert_uninstantiable':
          return _handleAssertModuleFails(command);
        case 'assert_invalid_custom':
          return _assertInvalidCustom(command);
        case 'assert_malformed':
        case 'assert_malformed_custom':
          return _handleAssertMalformed(command);
        default:
          return _CommandResult.skip(
            'unsupported-command',
            'Command type `$type` is not supported yet.',
          );
      }
    } on _SpecRunnerFailure catch (error) {
      return _CommandResult.fail(error.reason, error.details);
    } catch (error, trace) {
      return _CommandResult.fail('unhandled-exception', '$error\n$trace');
    }
  }

  ValidatedModule _compile(
    Uint8List bytes, {
    Map<String, List<Uint8List>>? customSections,
  }) => WasmValidator.validateModule(
    WasmModule.decode(
      bytes,
      features: _features,
      customSections: customSections,
    ),
  );

  _CommandResult _assertInvalidCustom(Map<String, Object?> command) {
    final filename = _resolveModuleFilename(command);
    if (filename == null)
      return _CommandResult.fail('assert-module-missing-filename', '$command');
    final sections = <String, List<Uint8List>>{};
    final WasmModule module;
    try {
      module = _compile(
        _readBinaryModule(filename),
        customSections: sections,
      ).module;
    } on FormatException catch (error) {
      return _CommandResult.fail('invalid-module-definition', '$error');
    }
    final hints = sections[_branchHintSection];
    if (hints == null) {
      return _CommandResult.fail('missing-branch-hints', '$command');
    }
    try {
      _checkBranchHints(module, hints);
    } on FormatException {
      return _CommandResult.pass();
    }
    return _CommandResult.fail('assert-custom-unexpected-success', '$command');
  }

  _CommandResult _handleModule(Map<String, Object?> command) {
    final filename = _resolveModuleFilename(command);
    if (filename == null) {
      return _CommandResult.fail('module-missing-filename', '$command');
    }
    final ValidatedModule compiled;
    try {
      final sections = <String, List<Uint8List>>{};
      compiled = _compile(
        _readBinaryModule(filename),
        customSections: sections,
      );
      if (sections[_branchHintSection] case final hints?) {
        _checkBranchHints(compiled.module, hints);
      }
    } on FormatException catch (error) {
      return _CommandResult.fail('invalid-module-definition', '$error');
    }
    final name = command['name'] as String?;
    if (command['type'] == 'module') return _instantiate(compiled, name);
    if (name != null && name.isNotEmpty) {
      _moduleDefinitions[name] = compiled;
    } else {
      _anonymousModuleDefinition = compiled;
    }
    return _CommandResult.pass();
  }

  _CommandResult _handleModuleInstance(Map<String, Object?> command) {
    final moduleName = command['module'];
    final module = switch (moduleName) {
      String() when moduleName.isNotEmpty => _moduleDefinitions[moduleName],
      _ => _anonymousModuleDefinition,
    };
    if (module == null) {
      if (moduleName is String && moduleName.isNotEmpty) {
        return _CommandResult.fail(
          'module-instance-definition-not-found',
          'Module definition `$moduleName` not found.',
        );
      }
      return _CommandResult.fail('module-instance-missing-module', '$command');
    }

    return _instantiate(module, command['instance'] as String?);
  }

  _CommandResult _instantiate(ValidatedModule compiled, String? instanceName) {
    final instance = WasmInstance.fromValidated(
      compiled,
      imports: _buildImports(),
    );
    _currentInstance = instance;
    if (instanceName != null && instanceName.isNotEmpty) {
      _namedModules[instanceName] = instance;
    }
    return _CommandResult.pass();
  }

  String? _resolveModuleFilename(Map<String, Object?> command) {
    final filename = command['filename'];
    if (filename is! String || filename.isEmpty) {
      return null;
    }
    final moduleType = command['module_type'];
    if (moduleType is String && moduleType != 'binary') {
      if (moduleType == 'text') {
        final binaryFilename = command['binary_filename'];
        if (binaryFilename is String && binaryFilename.isNotEmpty) {
          return binaryFilename;
        }
      }
      return null;
    }
    return filename;
  }

  _CommandResult _handleRegister(Map<String, Object?> command) {
    final alias = command['as'];
    if (alias is! String || alias.isEmpty) {
      return _CommandResult.fail('register-missing-alias', '$command');
    }

    final name = command['name'];
    final instance = switch (name) {
      String() when name.isNotEmpty => _namedModules[name],
      _ => _currentInstance,
    };
    if (instance == null) {
      return _CommandResult.fail(
        'register-module-not-found',
        'No module available for alias `$alias`.',
      );
    }
    _registeredModules[alias] = instance;
    return _CommandResult.pass();
  }

  _CommandResult _handleAssertReturn(Map<String, Object?> command) {
    final action = _readAction(command);
    final expectedRaw = command['expected'];
    if (expectedRaw is! List) {
      return _CommandResult.fail(
        'assert-return-invalid-expected',
        'Expected value list is missing.',
      );
    }

    final expectedValues = <_ExpectedValue>[];
    for (final raw in expectedRaw) {
      if (raw is! Map) {
        return _CommandResult.fail(
          'assert-return-invalid-expected-entry',
          '$raw',
        );
      }
      expectedValues.add(_parseExpectedValue(raw.cast<String, Object?>()));
    }

    final actualValues = _runAction(action);
    if (actualValues.length != expectedValues.length) {
      return _CommandResult.fail(
        'assert-return-arity-mismatch',
        'expected=${expectedValues.length} actual=${actualValues.length}',
      );
    }

    for (var i = 0; i < expectedValues.length; i++) {
      final expected = expectedValues[i];
      final actual = actualValues[i];
      if (!_matchExpected(actual, expected)) {
        return _CommandResult.fail(
          'assert-return-mismatch',
          'index=$i expected=${_expectedToString(expected)} actual=$actual',
        );
      }
    }

    return _CommandResult.pass();
  }

  _CommandResult _assertActionFails(String type, Map<String, Object?> action) {
    try {
      _runAction(action);
    } on _SpecRunnerFailure {
      rethrow;
    } catch (error) {
      final matches = switch (type) {
        'assert_exception' => error is WasmGuestException,
        'assert_exhaustion' => error is WasmLimitError,
        _ => error is WasmExecutionErrorContext,
      };
      return matches
          ? _CommandResult.pass()
          : _CommandResult.fail('unexpected-action-error', '$type: $error');
    }
    return _CommandResult.fail(
      'assert-action-unexpected-success',
      '$type: $action',
    );
  }

  _CommandResult _handleAssertModuleFails(Map<String, Object?> command) {
    final filename = _resolveModuleFilename(command);
    if (filename == null) {
      final moduleType = command['module_type'];
      if (moduleType is String && moduleType != 'binary') {
        return _CommandResult.skip(
          'unsupported-module-type',
          'module_type `$moduleType` is not binary.',
        );
      }
      return _CommandResult.fail('assert-module-missing-filename', '$command');
    }

    final bytes = _readBinaryModule(filename);
    final type = command['type'];
    final linking = type == 'assert_unlinkable';
    final starting = type == 'assert_uninstantiable';
    late final ValidatedModule compiled;
    try {
      compiled = _compile(bytes);
    } catch (error) {
      if (!linking &&
          !starting &&
          (error is FormatException || error is UnsupportedError)) {
        return _CommandResult.pass();
      }
      return _CommandResult.fail('unexpected-module-error', '$type: $error');
    }

    if (linking || starting) {
      var linked = false;
      try {
        WasmInstance.fromValidated(
          compiled,
          imports: _buildImports(),
          onImportsValidated: () => linked = true,
        );
      } catch (error) {
        if (linking && !linked && error is StateError) {
          return _CommandResult.pass();
        }
        if (starting &&
            linked &&
            (error is WasmExecutionErrorContext ||
                error is WasmNullDescriptorTrap ||
                error is RangeError)) {
          return _CommandResult.pass();
        }
        return _CommandResult.fail('unexpected-module-error', '$type: $error');
      }
    }
    return _CommandResult.fail('assert-module-unexpected-success', '$command');
  }

  _CommandResult _handleAssertMalformed(Map<String, Object?> command) {
    final moduleType = command['module_type'];
    if (moduleType is String && moduleType == 'text') {
      final validated = command['wasd_text_malformed_validated'];
      if (validated is bool) {
        if (validated) {
          return _CommandResult.pass();
        }
        return _CommandResult.skip(
          'text-malformed-parser-divergence',
          'Text parser accepted malformed assertion: $command',
        );
      }
      return _CommandResult.skip(
        'unsupported-text-malformed',
        'Text malformed assertion was not prevalidated.',
      );
    }
    return _handleAssertModuleFails(command);
  }

  Map<String, Object?> _readAction(Map<String, Object?> command) {
    final action = command['action'];
    if (action is! Map) {
      throw _SpecRunnerFailure('command-missing-action', '$command');
    }
    return action.cast<String, Object?>();
  }

  Uint8List _readBinaryModule(String filename) {
    try {
      return _moduleLoader(filename);
    } catch (error) {
      throw _SpecRunnerFailure(
        'module-file-missing',
        'Cannot read $filename: $error',
      );
    }
  }

  List<Object?> _runAction(Map<String, Object?> action) {
    final type = action['type'];
    if (type is! String) {
      throw _SpecRunnerFailure('invalid-action', '$action');
    }

    final instance = _resolveActionInstance(action);
    switch (type) {
      case 'invoke':
        final field = action['field'];
        if (field is! String) {
          throw _SpecRunnerFailure('invoke-missing-field', '$action');
        }
        final rawArgs = action['args'];
        final args = <Object?>[];
        if (rawArgs is List) {
          for (final raw in rawArgs) {
            if (raw is! Map) {
              throw _SpecRunnerFailure('invoke-invalid-arg', '$raw');
            }
            args.add(_parseActionArg(raw.cast<String, Object?>()));
          }
        }
        return instance.invokeMulti(field, args);
      case 'get':
        final field = action['field'];
        if (field is! String) {
          throw _SpecRunnerFailure('get-missing-field', '$action');
        }
        return [instance.readGlobal(field)];
      default:
        throw _SpecRunnerFailure(
          'unsupported-action',
          'Action type `$type` is not supported.',
        );
    }
  }

  WasmInstance _resolveActionInstance(Map<String, Object?> action) {
    final moduleName = action['module'];
    if (moduleName is String && moduleName.isNotEmpty) {
      final named = _namedModules[moduleName] ?? _registeredModules[moduleName];
      if (named != null) {
        return named;
      }
      throw _SpecRunnerFailure(
        'action-module-not-found',
        'Unknown module reference `$moduleName`.',
      );
    }

    final current = _currentInstance;
    if (current == null) {
      throw _SpecRunnerFailure(
        'action-no-current-module',
        'Action requires a current module but none is active.',
      );
    }
    return current;
  }

  WasmImports _buildImports() {
    final functions = <String, WasmHostFunction>{
      WasmImports.key('spectest', 'print'): (_) => null,
      WasmImports.key('spectest', 'print_i32'): (_) => null,
      WasmImports.key('spectest', 'print_i64'): (_) => null,
      WasmImports.key('spectest', 'print_f32'): (_) => null,
      WasmImports.key('spectest', 'print_f64'): (_) => null,
      WasmImports.key('spectest', 'print_i32_f32'): (_) => null,
      WasmImports.key('spectest', 'print_f64_f64'): (_) => null,
      WasmImports.key('spectest', 'print_f32_f32'): (_) => null,
      WasmImports.key('spectest', 'print_i32_i32'): (_) => null,
    };
    final references = <String, WasmFunctionReference>{};
    final globals = <String, Object?>{
      WasmImports.key('spectest', 'global_i32'): 666,
      WasmImports.key('spectest', 'global_i64'): 666,
      WasmImports.key('spectest', 'global_f32'): 666.6,
      WasmImports.key('spectest', 'global_f64'): 666.6,
    };
    final globalTypes = <String, WasmGlobalType>{
      WasmImports.key('spectest', 'global_i32'): const WasmGlobalType(
        valueType: WasmValueType.i32,
        mutable: false,
        valueTypeSignature: '7f',
      ),
      WasmImports.key('spectest', 'global_i64'): const WasmGlobalType(
        valueType: WasmValueType.i64,
        mutable: false,
        valueTypeSignature: '7e',
      ),
      WasmImports.key('spectest', 'global_f32'): const WasmGlobalType(
        valueType: WasmValueType.f32,
        mutable: false,
        valueTypeSignature: '7d',
      ),
      WasmImports.key('spectest', 'global_f64'): const WasmGlobalType(
        valueType: WasmValueType.f64,
        mutable: false,
        valueTypeSignature: '7c',
      ),
    };
    final globalBindings = <String, RuntimeGlobal>{};
    final memories = <String, WasmMemory>{
      WasmImports.key('spectest', 'memory'): _spectestMemory,
      WasmImports.key('spectest', 'shared_memory'): _spectestSharedMemory,
    };
    final tables = <String, WasmTable>{
      WasmImports.key('spectest', 'table'): _spectestTable,
      WasmImports.key('spectest', 'table64'): _spectestTable64,
    };
    final tags = <String, WasmTagImport>{};

    // Bind the actual guest objects. The interpreter resolves recursive
    // types and checks each import against the defining module.
    for (final entry in _registeredModules.entries) {
      final alias = entry.key;
      final instance = entry.value;
      for (final export in instance.exportedFunctions) {
        final key = WasmImports.key(alias, export);
        references[key] = instance.exportedFunctionReference(export);
      }
      for (final export in instance.exportedGlobals) {
        final key = WasmImports.key(alias, export);
        globalTypes.remove(key);
        globalBindings[key] = instance.exportedGlobalBinding(export);
      }
      for (final export in instance.exportedMemories) {
        final key = WasmImports.key(alias, export);
        memories[key] = instance.exportedMemory(export);
      }
      for (final export in instance.exportedTables) {
        final key = WasmImports.key(alias, export);
        tables[key] = instance.exportedTable(export);
      }
      for (final export in instance.exportedTags) {
        final key = WasmImports.key(alias, export);
        tags[key] = instance.exportedTagImport(export);
      }
    }

    return WasmImports(
      functions: functions,
      functionReferences: references,
      globals: globals,
      globalTypes: globalTypes,
      globalBindings: globalBindings,
      memories: memories,
      tables: tables,
      tags: tags,
    );
  }

  Object? _parseActionArg(Map<String, Object?> raw) {
    final type = raw['type'];
    final value = raw['value'];
    if (type is! String) {
      throw _SpecRunnerFailure('invalid-arg-type', '$raw');
    }
    final isReferenceArg =
        type == 'externref' ||
        type == 'funcref' ||
        type == 'structref' ||
        type == 'arrayref' ||
        type == 'eqref' ||
        type == 'i31ref' ||
        type == 'exnref' ||
        type == 'anyref' ||
        type == 'refnull' ||
        type == 'nullref' ||
        type == 'nullfuncref' ||
        type == 'nullexternref' ||
        type == 'nullexnref' ||
        type == 'nullstructref' ||
        type == 'nullarrayref';
    if (value is! String && !isReferenceArg && type != 'v128') {
      throw _SpecRunnerFailure('invalid-arg-value', '$raw');
    }

    switch (type) {
      case 'i32':
        final valueString = value as String;
        return BigInt.parse(valueString).toSigned(32).toInt();
      case 'i64':
        final valueString = value as String;
        return BigInt.parse(valueString).toSigned(64);
      case 'f32':
        final valueString = value as String;
        return WasmF32Bits(_parseF32Bits(valueString));
      case 'f64':
        final valueString = value as String;
        return WasmF64Bits(_parseF64Bits(valueString));
      case 'v128':
        return _parseV128(raw);
      case 'externref':
      case 'funcref':
      case 'structref':
      case 'arrayref':
      case 'eqref':
      case 'i31ref':
      case 'exnref':
      case 'anyref':
        if (value == null || value == 'null') {
          return -1;
        }
        final valueString = value as String;
        return BigInt.parse(valueString).toSigned(32).toInt();
      case 'nullref':
      case 'refnull':
      case 'nullfuncref':
      case 'nullexternref':
      case 'nullexnref':
      case 'nullstructref':
      case 'nullarrayref':
        return -1;
      default:
        throw _SpecRunnerFailure(
          'unsupported-arg-type',
          'Argument type `$type` is not supported yet.',
        );
    }
  }

  _ExpectedValue _parseExpectedValue(Map<String, Object?> raw) {
    final type = raw['type'];
    final value = raw['value'];
    if (type is! String) {
      throw _SpecRunnerFailure('invalid-expected-type', '$raw');
    }
    if (value is! String &&
        type != 'either' &&
        type != 'v128' &&
        type != 'funcref' &&
        type != 'externref' &&
        type != 'structref' &&
        type != 'arrayref' &&
        type != 'eqref' &&
        type != 'i31ref' &&
        type != 'exnref' &&
        type != 'anyref' &&
        type != 'nullref' &&
        type != 'refnull' &&
        type != 'nullfuncref' &&
        type != 'nullexternref' &&
        type != 'nullexnref' &&
        type != 'nullstructref' &&
        type != 'nullarrayref') {
      throw _SpecRunnerFailure('invalid-expected-value', '$raw');
    }

    switch (type) {
      case 'either':
        final valuesRaw = raw['values'];
        if (valuesRaw is! List || valuesRaw.isEmpty) {
          throw _SpecRunnerFailure('invalid-expected-value', '$raw');
        }
        final alternatives = <_ExpectedValue>[];
        for (final candidate in valuesRaw) {
          if (candidate is! Map) {
            throw _SpecRunnerFailure('invalid-expected-value', '$raw');
          }
          alternatives.add(
            _parseExpectedValue(candidate.cast<String, Object?>()),
          );
        }
        return _ExpectedValue.either(alternatives);
      case 'i32':
        final valueString = value as String;
        return _ExpectedValue.i32(
          BigInt.parse(valueString).toSigned(32).toInt(),
        );
      case 'i64':
        final valueString = value as String;
        return _ExpectedValue.i64(BigInt.parse(valueString).toSigned(64));
      case 'f32':
        final valueString = value as String;
        if (valueString.startsWith('nan:')) {
          return const _ExpectedValue.nan('f32');
        }
        return _ExpectedValue.f32(_parseF32Bits(valueString));
      case 'f64':
        final valueString = value as String;
        if (valueString.startsWith('nan:')) {
          return const _ExpectedValue.nan('f64');
        }
        return _ExpectedValue.f64(_parseF64Bits(valueString));
      case 'v128':
        return _ExpectedValue.v128(_parseV128(raw), v128Raw: raw);
      case 'funcref':
      case 'externref':
      case 'structref':
      case 'arrayref':
      case 'eqref':
      case 'i31ref':
      case 'exnref':
      case 'anyref':
        return _ExpectedValue.ref(type, expectsNullRef: value == 'null');
      case 'nullref':
      case 'refnull':
      case 'nullfuncref':
      case 'nullexternref':
      case 'nullexnref':
      case 'nullstructref':
      case 'nullarrayref':
        return _ExpectedValue.ref(type, expectsNullRef: true);
      default:
        throw _SpecRunnerFailure(
          'unsupported-expected-type',
          'Expected type `$type` is not supported yet.',
        );
    }
  }

  static bool _matchExpected(Object? actual, _ExpectedValue expected) {
    if (expected.expectsRef) {
      if (expected.expectsNullRef) {
        return actual == null || (actual is int && actual == -1);
      }
      return actual is WasmReference || (actual is int && actual != -1);
    }
    switch (expected.type) {
      case 'either':
        final alternatives = expected.alternatives;
        if (alternatives == null || alternatives.isEmpty) {
          return false;
        }
        for (final candidate in alternatives) {
          if (_matchExpected(actual, candidate)) {
            return true;
          }
        }
        return false;
      case 'i32':
        final expectedValue = expected.value;
        return actual is int &&
            expectedValue is int &&
            actual.toSigned(32) == expectedValue;
      case 'i64':
        final expectedValue = expected.value;
        if (expectedValue is! BigInt) {
          return false;
        }
        if (actual is BigInt) {
          return actual.toSigned(64) == expectedValue;
        }
        if (actual is int) {
          return BigInt.from(actual).toSigned(64) == expectedValue;
        }
        return false;
      case 'f32':
        if (actual is! double) {
          return false;
        }
        if (expected.isNaN) {
          return actual.isNaN;
        }
        final bits = expected.floatBits! as int;
        if (_isF32NaNBits(bits)) {
          return actual.isNaN;
        }
        return _f32Bits(actual) == bits;
      case 'f64':
        if (actual is! double) {
          return false;
        }
        if (expected.isNaN) {
          return actual.isNaN;
        }
        final bits = expected.floatBits! as BigInt;
        if (_isF64NaNBits(bits)) {
          return actual.isNaN;
        }
        return _f64Bits(actual) == bits;
      case 'v128':
        final expectedValue = expected.value;
        if (actual is! WasmV128 || expectedValue is! WasmV128) {
          return false;
        }
        if (spec_v128.equalBytes(actual.bytes, expectedValue.bytes)) {
          return true;
        }
        final raw = expected.v128Raw;
        if (raw == null) {
          return false;
        }
        return _matchV128NaNPattern(actual, expectedValue, raw);
      default:
        return false;
    }
  }

  static bool _matchV128NaNPattern(
    WasmV128 actual,
    WasmV128 expected,
    Map<String, Object?> raw,
  ) {
    final laneType = raw['lane_type'];
    final lanesRaw = raw['value'];
    if (laneType is! String || lanesRaw is! List) {
      return false;
    }
    final data = ByteData.sublistView(actual.bytes);
    final expectedData = ByteData.sublistView(expected.bytes);
    switch (laneType) {
      case 'f32':
        if (lanesRaw.length != 4) {
          return false;
        }
        for (var lane = 0; lane < 4; lane++) {
          final expectedLane = lanesRaw[lane];
          final actualLaneBits = data.getUint32(lane * 4, Endian.little);
          final expectedLaneBits = expectedData.getUint32(
            lane * 4,
            Endian.little,
          );
          if (_isV128NaNPatternToken(expectedLane)) {
            if (!_matchF32NaNPattern(actualLaneBits, expectedLane)) {
              return false;
            }
            continue;
          }
          if (actualLaneBits != expectedLaneBits) {
            return false;
          }
        }
        return true;
      case 'f64':
        if (lanesRaw.length != 2) {
          return false;
        }
        for (var lane = 0; lane < 2; lane++) {
          final expectedLane = lanesRaw[lane];
          final actualLaneBits = _u64FromLane(data, lane * 8);
          final expectedLaneBits = _u64FromLane(expectedData, lane * 8);
          if (_isV128NaNPatternToken(expectedLane)) {
            if (!_matchF64NaNPattern(actualLaneBits, expectedLane)) {
              return false;
            }
            continue;
          }
          if (actualLaneBits != expectedLaneBits) {
            return false;
          }
        }
        return true;
      default:
        return false;
    }
  }

  static bool _isV128NaNPatternToken(Object? token) {
    if (token is! String) {
      return false;
    }
    final normalized = token.trim().toLowerCase();
    final unsignedText = _stripLeadingSign(normalized);
    return unsignedText == 'nan:canonical' || unsignedText == 'nan:arithmetic';
  }

  static bool _matchF32NaNPattern(int actualBits, Object? expectedLane) {
    if (expectedLane is! String) {
      return false;
    }
    final normalized = expectedLane.trim().toLowerCase();
    final signRequirement = _nanSignRequirement(normalized);
    final unsignedText = _stripLeadingSign(normalized);
    if (unsignedText != 'nan:canonical' && unsignedText != 'nan:arithmetic') {
      return false;
    }
    if (!_isF32NaNBits(actualBits)) {
      return false;
    }
    final signBitSet = (actualBits & 0x80000000) != 0;
    if (signRequirement == -1 && !signBitSet) {
      return false;
    }
    if (signRequirement == 1 && signBitSet) {
      return false;
    }
    if (unsignedText == 'nan:canonical') {
      return (actualBits & 0x7fffffff) == 0x7fc00000;
    }
    final fraction = actualBits & 0x007fffff;
    return (fraction & 0x00400000) != 0;
  }

  static bool _matchF64NaNPattern(BigInt actualBits, Object? expectedLane) {
    if (expectedLane is! String) {
      return false;
    }
    final normalized = expectedLane.trim().toLowerCase();
    final signRequirement = _nanSignRequirement(normalized);
    final unsignedText = _stripLeadingSign(normalized);
    if (unsignedText != 'nan:canonical' && unsignedText != 'nan:arithmetic') {
      return false;
    }
    if (!_isF64NaNBits(actualBits)) {
      return false;
    }
    final normalizedBits = actualBits & _u64Mask;
    final signBitSet = (normalizedBits & _u64SignBit) != BigInt.zero;
    if (signRequirement == -1 && !signBitSet) {
      return false;
    }
    if (signRequirement == 1 && signBitSet) {
      return false;
    }
    if (unsignedText == 'nan:canonical') {
      return (normalizedBits & _u64AbsMask) == _f64CanonicalAbsBits;
    }
    final fraction = normalizedBits & _f64FractionMask;
    return (fraction & _f64QuietBit) != BigInt.zero;
  }

  static int _nanSignRequirement(String text) {
    if (text.startsWith('-')) {
      return -1;
    }
    if (text.startsWith('+')) {
      return 1;
    }
    return 0;
  }

  static String _stripLeadingSign(String text) {
    if (text.startsWith('+') || text.startsWith('-')) {
      return text.substring(1);
    }
    return text;
  }

  static BigInt _u64FromLane(ByteData data, int offset) {
    final low = BigInt.from(data.getUint32(offset, Endian.little));
    final high = BigInt.from(data.getUint32(offset + 4, Endian.little));
    return (low | (high << 32)) & _u64Mask;
  }

  WasmV128 _parseV128(Map<String, Object?> raw) {
    try {
      final bytes = spec_v128.parseV128LiteralBytes(raw);
      return WasmV128.owned(bytes);
    } on FormatException {
      throw _SpecRunnerFailure('invalid-v128-value', '$raw');
    }
  }

  static int _parseF32Bits(String text) =>
      BigInt.tryParse(text)?.toUnsigned(32).toInt() ??
      _f32Bits(_parseFloating(text));

  // Keep all 64 bits even when the runner itself is compiled to JavaScript.
  static BigInt _parseF64Bits(String text) =>
      BigInt.tryParse(text)?.toUnsigned(64) ?? _f64Bits(_parseFloating(text));

  static double _parseFloating(String value) {
    switch (value) {
      case 'inf':
      case '+inf':
      case 'infinity':
      case '+infinity':
        return double.infinity;
      case '-inf':
      case '-infinity':
        return double.negativeInfinity;
      case 'nan':
      case '+nan':
      case '-nan':
        return double.nan;
      default:
        return double.parse(value);
    }
  }

  static int _f32Bits(double value) {
    final data = ByteData(4)..setFloat32(0, value, Endian.little);
    return data.getUint32(0, Endian.little);
  }

  static BigInt _f64Bits(double value) {
    final data = ByteData(8)..setFloat64(0, value, Endian.little);
    return _u64FromLane(data, 0);
  }

  static final BigInt _u64Mask = (BigInt.one << 64) - BigInt.one;
  static final BigInt _u64SignBit = BigInt.one << 63;
  static final BigInt _u64AbsMask = _u64SignBit - BigInt.one;
  static final BigInt _f64CanonicalAbsBits = BigInt.parse(
    '7ff8000000000000',
    radix: 16,
  );
  static final BigInt _f64FractionMask = BigInt.parse(
    '000fffffffffffff',
    radix: 16,
  );
  static final BigInt _f64QuietBit = BigInt.parse(
    '0008000000000000',
    radix: 16,
  );

  static bool _isF32NaNBits(int bits) {
    final normalized = bits.toUnsigned(32);
    return (normalized & 0x7f800000) == 0x7f800000 &&
        (normalized & 0x007fffff) != 0;
  }

  static final _f64Infinity = BigInt.from(0x7ff) << 52;

  static bool _isF64NaNBits(BigInt bits) => (bits & _u64AbsMask) > _f64Infinity;

  static String _expectedToString(_ExpectedValue expected) {
    if (expected.expectsRef) {
      return expected.expectsNullRef ? '${expected.type}(null)' : expected.type;
    }
    if (expected.type == 'either') {
      final alternatives = expected.alternatives;
      if (alternatives == null || alternatives.isEmpty) {
        return 'either()';
      }
      return 'either(${alternatives.map(_expectedToString).join('|')})';
    }
    if (expected.isNaN) {
      return '${expected.type}(nan)';
    }
    if (expected.value != null) {
      return '${expected.type}(${expected.value})';
    }
    return '${expected.type}(bits=${expected.floatBits})';
  }
}

const _branchHintSection = 'metadata.code.branch_hint';

// Core treats the payload as opaque. Only the custom-section tests require
// checking its offsets against the boundaries of if and br_if instructions.
void _checkBranchHints(WasmModule module, List<Uint8List> hints) {
  if (hints.length != 1)
    throw const FormatException('Duplicate branch hint section.');
  final reader = ByteReader(hints.single);
  final memories = [
    for (final entry in module.imports)
      if (entry.memoryType case final memory?) memory.isMemory64,
    for (final memory in module.memories) memory.isMemory64,
  ];
  var lastFunction = -1;
  for (var count = reader.readVarUint32(); count > 0; count--) {
    final index = reader.readVarUint32();
    final code = index - module.importedFunctionCount;
    if (index <= lastFunction || code < 0 || code >= module.codes.length) {
      throw FormatException('Invalid branch hint function: $index.');
    }
    lastFunction = index;
    final targets = <int>{};
    WasmPredecoder.decode(
      module.codes[code],
      module.types,
      features: module.features,
      memory64ByIndex: memories,
      conditionalBranches: targets,
    );
    var lastOffset = -1;
    for (var n = reader.readVarUint32(); n > 0; n--) {
      final offset = reader.readVarUint32();
      if (offset <= lastOffset || !targets.contains(offset)) {
        throw FormatException('Invalid branch hint target: $index at $offset.');
      }
      lastOffset = offset;
      if (reader.readVarUint32() != 1 || reader.readVarUint32() > 1) {
        throw const FormatException('Invalid branch hint payload.');
      }
    }
  }
  reader.expectEof();
}

Set<CoreFeature> _featuresForGroup(String group) => {
  CoreFeature.simd,
  CoreFeature.gc,
  CoreFeature.exceptionHandling,
  if (group == 'threads') CoreFeature.threads,
  if (group == 'core' || group == 'legacy' || group == 'custom-page-sizes') ...{
    CoreFeature.multiMemory,
    CoreFeature.multiTable,
  },
  if (group == 'custom-descriptors') CoreFeature.customDescriptors,
  if (group == 'custom-page-sizes') CoreFeature.customPageSizes,
  if (group == 'wide-arithmetic') CoreFeature.wideArithmetic,
};

String? specArgument(List<String> args, String key) {
  for (var i = 0; i < args.length; i++) {
    final current = args[i];
    if (current == key && i + 1 < args.length) {
      return args[i + 1];
    }
    if (current.startsWith('$key=')) {
      return current.substring(key.length + 1);
    }
  }
  return null;
}

final class _FileResult {
  _FileResult(this.path, this.group);
  final String path;
  final String group;
  final skips = <String, int>{};
  int seen = 0;
  int passed = 0;
  int skipped = 0;
  int external = 0;
  int notRun = 0;
  int failed = 0;
  int durationMs = 0;
  int? line;
  String? reason;
  String? details;

  bool get success => reason == null;

  Map<String, Object?> toJson() => {
    'path': path,
    'group': group,
    'passed': success,
    'commands_seen': seen,
    'commands_passed': passed,
    'commands_failed': failed,
    'commands_skipped': skipped,
    'commands_not_run': notRun,
    'external_text_assertions': external,
    'duration_ms': durationMs,
    'skip_reason_counts': skips,
    'first_failure_line': line,
    'first_failure_reason': reason,
    'first_failure_details': details,
  };

  void execute(List commands, Uint8List Function(String) load) {
    final timer = Stopwatch()..start();
    final state = _ScriptExecutionState(
      features: _featuresForGroup(group),
      moduleLoader: load,
    );
    for (final raw in commands) {
      seen++;
      if (raw is! Map) {
        reason = 'invalid-command-entry';
        details = 'Non-object command entry: $raw';
        failed++;
        break;
      }
      final command = raw.cast<String, Object?>();
      final outcome = state.executeCommand(command);
      if (outcome.skipped) {
        skipped++;
        skips.update(outcome.reason!, (n) => n + 1, ifAbsent: () => 1);
      } else if (outcome.passed) {
        passed++;
        if (command['module_type'] == 'text' &&
            command['wasd_text_malformed_validated'] == true) {
          external++;
        }
      } else {
        failed++;
        line = command['line'] as int?;
        reason = outcome.reason;
        details = outcome.details;
        break;
      }
    }
    notRun = commands.length - seen;
    if (commands.isEmpty) reason = 'no-wast-commands';
    if (skipped > 0) reason ??= 'commands-skipped';
    durationMs = timer.elapsedMilliseconds;
  }
}

Map<String, Object?> executeSpecManifest(
  Map<String, Object?> manifest, {
  required String Function(String path) readText,
  required Uint8List Function(String path) readBytes,
}) {
  final entries = manifest['entries'] as List;
  if (entries.isEmpty) {
    throw const FormatException('Player manifest has no entries.');
  }
  final startedAt = DateTime.now().toUtc();
  final groups = <String, Map<String, int>>{};
  final reasons = <String, int>{};
  final skips = <String, int>{};
  final results = <_FileResult>[];
  for (final entry in entries.cast<Map>()) {
    final result = _FileResult(
      entry['path'] as String,
      entry['group'] as String,
    );
    if (entry['conversion_error'] case final String error) {
      result.reason = 'wast-convert-failed';
      result.details = error;
    } else {
      final script =
          jsonDecode(readText(entry['script_json_path'] as String)) as Map;
      final dir = entry['wasm_dir'] as String;
      result.execute(
        script['commands'] as List,
        (name) => readBytes('$dir/$name'),
      );
    }
    results.add(result);
    final group = groups.putIfAbsent(
      result.group,
      () => {'total': 0, 'passed': 0, 'failed': 0},
    );
    group.update('total', (n) => n + 1);
    group.update(result.success ? 'passed' : 'failed', (n) => n + 1);
    if (result.reason case final reason?) {
      reasons.update(reason, (n) => n + 1, ifAbsent: () => 1);
    }
    for (final skip in result.skips.entries) {
      skips.update(skip.key, (n) => n + skip.value, ifAbsent: () => skip.value);
    }
  }
  int total(int Function(_FileResult) count) =>
      results.fold(0, (sum, r) => sum + count(r));
  final passed = results.where((r) => r.success).length;
  return {
    'status': passed == results.length ? 'passed' : 'failed',
    'started_at_utc': startedAt.toIso8601String(),
    'ended_at_utc': DateTime.now().toUtc().toIso8601String(),
    for (final key in [
      'suite',
      'testsuite_dir',
      'testsuite_revision',
      'wast_converter',
      'wast_converter_binary',
      'core_specification',
    ])
      if (manifest.containsKey(key)) key: manifest[key],
    'totals': {
      'files_total': results.length,
      'files_passed': passed,
      'files_failed': results.length - passed,
      'commands_seen': total((r) => r.seen),
      'commands_passed': total((r) => r.passed),
      'commands_failed': total((r) => r.failed),
      'commands_skipped': total((r) => r.skipped),
      'commands_not_run': total((r) => r.notRun),
      'external_text_assertions': total((r) => r.external),
    },
    'group_stats': groups,
    'reason_counts': reasons,
    'skip_reason_counts': skips,
    'files': results.map((r) => r.toJson()).toList(),
  };
}
