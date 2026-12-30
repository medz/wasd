// ignore_for_file: public_member_api_docs

import 'dart:typed_data';

import 'byte_reader.dart';
import '../../../features.dart';
import 'module.dart';
import 'opcode.dart';
import 'predecode.dart';

part 'function_validator.dart';

const _stackBottomSignature = '*';

/// Validation produces the exact code used by every instance of the module.
final class ValidatedModule {
  ValidatedModule._(this.module, this.features, this.functions);

  final WasmModule module;
  final WasmFeatureSet features;
  final List<PredecodedFunction> functions;
}

// A module has one index space per kind, with imports preceding definitions.
// Table initializers see only imported globals. Global initializers see earlier
// definitions as well, and segment expressions see every global.
final class _ValidationContext {
  _ValidationContext(this.module, this.customDescriptors) {
    for (final entry in module.imports) {
      switch (entry.kind) {
        case WasmImportKind.function:
        case WasmImportKind.exactFunction:
          declaredFunctions.add(importedFunctions.length);
          importedFunctions.add(entry);
        case WasmImportKind.global:
          globals.add(entry.globalType!);
        case WasmImportKind.table:
          tables.add(entry.tableType!);
        case WasmImportKind.memory:
          memory64.add(entry.memoryType!.isMemory64);
        case WasmImportKind.tag:
          tags.add(module.types[entry.tagType!.typeIndex]);
      }
    }
    tables.addAll(module.tables);
    memory64.addAll(module.memories.map((m) => m.isMemory64));
    tags.addAll(module.tags.map((t) => module.types[t.typeIndex]));
    for (final entry in module.exports) {
      if (entry.kind == WasmExportKind.function) {
        declaredFunctions.add(entry.index);
      }
    }
    for (final index in module.functionTypeIndices) {
      _checkIndex(index, module.types.length, 'function type');
      if (!module.types[index].isFunctionType) {
        throw FormatException(
          'Validation failed: type index $index is not a function type.',
        );
      }
    }
  }

  final WasmModule module;
  final bool customDescriptors;
  final importedFunctions = <WasmImport>[];
  final declaredFunctions = <int>{};
  final globals = <WasmGlobalType>[];
  final tables = <WasmTableType>[];
  final memory64 = <bool>[];
  final tags = <WasmFunctionType>[];

  int get functionCount =>
      importedFunctions.length + module.functionTypeIndices.length;

  int _typeIndex(int function) => function < importedFunctions.length
      ? importedFunctions[function].functionTypeIndex!
      : module.functionTypeIndices[function - importedFunctions.length];

  WasmFunctionType functionType(int function) =>
      module.types[_typeIndex(function)];

  String functionReference(int function) => _encodeRefSignature(
    nullable: false,
    exact:
        customDescriptors &&
        (function >= importedFunctions.length ||
            importedFunctions[function].isExactFunction),
    heapType: _typeIndex(function),
  );
}

abstract final class WasmValidator {
  static ValidatedModule validateModule(
    WasmModule module, {
    WasmFeatureSet features = const WasmFeatureSet(),
  }) {
    _validateTypeReferences(module);
    _validateTableArity(module, features: features);
    _validateMemoryArity(module, features: features);
    _validateImportTypes(module);
    _validateExportBindings(module);
    final context = _ValidationContext(
      module,
      features.isEnabled('custom-descriptors'),
    );
    _validateStartFunction(context);
    _validateInitializers(context);
    final functions = <PredecodedFunction>[];
    for (var i = 0; i < module.codes.length; i++) {
      final body = module.codes[i];
      final type = module.types[module.functionTypeIndices[i]];
      final validator = _FunctionValidator(context, type);
      try {
        validator.declareLocals(body);
        final function = WasmPredecoder.decode(
          body,
          module.types,
          features: features,
          memory64ByIndex: context.memory64,
        );
        validator.validate(function.instructions);
        functions.add(function);
      } on FormatException catch (error) {
        final index = module.importedFunctionCount + i;
        throw FormatException(
          'Validation failed in function $index: ${error.message}',
        );
      }
    }
    if (module.branchHintCustomSections.isNotEmpty) {
      _validateBranchHintCustomSections(module, functions);
    }
    return ValidatedModule._(module, features, List.unmodifiable(functions));
  }

  static void _validateBranchHintCustomSections(
    WasmModule module,
    List<PredecodedFunction> predecodedFunctions,
  ) {
    final hintedOffsetsByFunction = <int, Set<int>>{};
    for (final payload in module.branchHintCustomSections) {
      final reader = ByteReader(payload);
      final functionCount = reader.readVarUint32();
      for (var i = 0; i < functionCount; i++) {
        final functionIndex = reader.readVarUint32();
        final codeIndex = functionIndex - module.importedFunctionCount;
        if (codeIndex < 0 || codeIndex >= module.codes.length) {
          throw FormatException(
            'Invalid branch hint function index: $functionIndex.',
          );
        }

        final hintedOffsets = hintedOffsetsByFunction.putIfAbsent(
          functionIndex,
          () => <int>{},
        );
        final hintCount = reader.readVarUint32();
        for (var j = 0; j < hintCount; j++) {
          final bodyOffset = reader.readVarUint32();
          final hintLength = reader.readVarUint32();
          if (hintLength != 1) {
            throw FormatException(
              'Invalid branch hint payload length: $hintLength.',
            );
          }
          final hint = reader.readByte();
          if (hint != 0 && hint != 1) {
            throw FormatException('Invalid branch hint value: $hint.');
          }
          if (!hintedOffsets.add(bodyOffset)) {
            throw FormatException(
              'Duplicate branch hint for function $functionIndex at body '
              'offset $bodyOffset.',
            );
          }
          if (!_isBranchHintTarget(
            module.codes[codeIndex],
            predecodedFunctions[codeIndex],
            bodyOffset,
          )) {
            throw FormatException(
              'Invalid branch hint target for function $functionIndex at '
              'body offset $bodyOffset.',
            );
          }
        }
      }
      reader.expectEof();
    }
  }

  static bool _isBranchHintTarget(
    WasmCodeBody body,
    PredecodedFunction predecoded,
    int bodyOffset,
  ) {
    final instructionOffset = bodyOffset - body.instructionStartOffset;
    final startIndex = predecoded.instructionOffsets.indexOf(instructionOffset);
    if (startIndex < 0) {
      return false;
    }

    var controlDepth = 0;
    for (var i = startIndex; i < predecoded.instructions.length; i++) {
      final opcode = predecoded.instructions[i].opcode;
      if (controlDepth == 0 && opcode == Opcodes.if_) {
        return true;
      }

      switch (opcode) {
        case Opcodes.block:
        case Opcodes.loop:
        case Opcodes.if_:
        case Opcodes.tryTable:
          controlDepth++;
        case Opcodes.end:
          if (controlDepth == 0) {
            return false;
          }
          controlDepth--;
        case Opcodes.else_:
          if (controlDepth == 0) {
            return false;
          }
      }

      if (controlDepth == 0 && _terminatesBranchHintTargetScan(opcode)) {
        return false;
      }
    }
    return false;
  }

  static bool _terminatesBranchHintTargetScan(int opcode) {
    return opcode == Opcodes.br ||
        opcode == Opcodes.brTable ||
        opcode == Opcodes.return_ ||
        opcode == Opcodes.returnCall ||
        opcode == Opcodes.returnCallIndirect ||
        opcode == Opcodes.returnCallRef ||
        opcode == Opcodes.throwTag ||
        opcode == Opcodes.throwRef;
  }

  static void _validateTypeReferences(WasmModule module) {
    for (var typeIndex = 0; typeIndex < module.types.length; typeIndex++) {
      final type = module.types[typeIndex];
      if (type.superTypeIndices.length > 1) {
        throw const FormatException('Validation failed: multiple supertypes.');
      }
      for (final superTypeIndex in type.superTypeIndices) {
        _checkIndex(superTypeIndex, module.types.length, 'type');
      }
      final descriptorType = type.descriptorTypeIndex;
      if (descriptorType != null) {
        _checkIndex(descriptorType, module.types.length, 'type');
      }
      final describesType = type.describesTypeIndex;
      if (describesType != null) {
        _checkIndex(describesType, module.types.length, 'type');
      }
    }

    for (final import in module.imports) {
      switch (import.kind) {
        case WasmImportKind.table:
          final signature = import.tableType?.refTypeSignature;
          if (signature != null && signature.isNotEmpty) {
            _validateValueSignatureTypeReference(module, signature);
          }
        case WasmImportKind.global:
          final signature = import.globalType?.valueTypeSignature;
          if (signature != null && signature.isNotEmpty) {
            _validateValueSignatureTypeReference(module, signature);
          }
        case WasmImportKind.tag:
          final typeIndex = import.tagType?.typeIndex;
          if (typeIndex != null) {
            _checkIndex(typeIndex, module.types.length, 'type');
            final tagType = module.types[typeIndex];
            if (!tagType.isFunctionType || tagType.results.isNotEmpty) {
              throw const FormatException('Validation failed: type mismatch.');
            }
          }
        default:
          break;
      }
    }

    for (final table in module.tables) {
      final signature = table.refTypeSignature;
      if (signature != null && signature.isNotEmpty) {
        _validateValueSignatureTypeReference(module, signature);
      }
    }

    for (final global in module.globals) {
      final signature = global.type.valueTypeSignature;
      if (signature != null && signature.isNotEmpty) {
        _validateValueSignatureTypeReference(module, signature);
      }
    }

    for (final element in module.elements) {
      _validateValueSignatureTypeReference(module, element.refTypeSignature);
    }

    for (final tag in module.tags) {
      _checkIndex(tag.typeIndex, module.types.length, 'type');
      final tagType = module.types[tag.typeIndex];
      if (!tagType.isFunctionType || tagType.results.isNotEmpty) {
        throw const FormatException('Validation failed: type mismatch.');
      }
    }
  }

  static void _validateTableArity(
    WasmModule module, {
    required WasmFeatureSet features,
  }) {
    final tableCount = module.importedTableCount + module.tables.length;
    if (tableCount > 1 && !features.isEnabled('multi-table')) {
      throw const FormatException(
        'Validation failed: multiple tables are not enabled.',
      );
    }
  }

  static void _validateMemoryArity(
    WasmModule module, {
    required WasmFeatureSet features,
  }) {
    final memoryCount = module.importedMemoryCount + module.memories.length;
    if (memoryCount > 1 && !features.isEnabled('multi-memory')) {
      throw const FormatException(
        'Validation failed: multiple memories are not enabled.',
      );
    }
  }

  static void _validateImportTypes(WasmModule module) {
    for (final import in module.imports) {
      switch (import.kind) {
        case WasmImportKind.function:
        case WasmImportKind.exactFunction:
          final typeIndex = import.functionTypeIndex;
          if (typeIndex == null ||
              typeIndex < 0 ||
              typeIndex >= module.types.length ||
              !module.types[typeIndex].isFunctionType) {
            throw FormatException(
              'Validation failed: invalid function import type index: $typeIndex',
            );
          }
        case WasmImportKind.table:
          if (import.tableType == null) {
            throw FormatException(
              'Validation failed: malformed table import `${import.key}`.',
            );
          }
        case WasmImportKind.memory:
          if (import.memoryType == null) {
            throw FormatException(
              'Validation failed: malformed memory import `${import.key}`.',
            );
          }
        case WasmImportKind.global:
          if (import.globalType == null) {
            throw FormatException(
              'Validation failed: malformed global import `${import.key}`.',
            );
          }
        case WasmImportKind.tag:
          final tagType = import.tagType;
          if (tagType == null ||
              tagType.typeIndex < 0 ||
              tagType.typeIndex >= module.types.length ||
              !module.types[tagType.typeIndex].isFunctionType ||
              module.types[tagType.typeIndex].results.isNotEmpty) {
            throw FormatException(
              'Validation failed: malformed tag import `${import.key}`.',
            );
          }
      }
    }
  }

  static void _validateExportBindings(WasmModule module) {
    final functionCount =
        module.importedFunctionCount + module.functionTypeIndices.length;
    final tableCount = module.importedTableCount + module.tables.length;
    final memoryCount = module.importedMemoryCount + module.memories.length;
    final globalCount = module.importedGlobalCount + module.globals.length;
    final tagCount = module.importedTagCount + module.tags.length;

    final seenNames = <String>{};
    for (final export in module.exports) {
      if (!seenNames.add(export.name)) {
        throw FormatException(
          'Validation failed: duplicate export name `${export.name}`.',
        );
      }
      switch (export.kind) {
        case WasmExportKind.function:
          _checkIndex(export.index, functionCount, 'export function');
        case WasmExportKind.table:
          _checkIndex(export.index, tableCount, 'export table');
        case WasmExportKind.memory:
          _checkIndex(export.index, memoryCount, 'export memory');
        case WasmExportKind.global:
          _checkIndex(export.index, globalCount, 'export global');
        case WasmExportKind.tag:
          _checkIndex(export.index, tagCount, 'export tag');
        default:
          throw FormatException(
            'Validation failed: invalid export kind ${export.kind}.',
          );
      }
    }
  }

  static void _validateStartFunction(_ValidationContext context) {
    final start = context.module.startFunctionIndex;
    if (start == null) return;
    _checkIndex(start, context.functionCount, 'start function');
    final functionType = context.functionType(start);
    if (functionType.params.isNotEmpty || functionType.results.isNotEmpty) {
      throw const FormatException(
        'Validation failed: start function must have signature [] -> [].',
      );
    }
  }

  static void _validateInitializers(_ValidationContext context) {
    final module = context.module;
    for (final table in module.tables) {
      final expr = table.initExpr;
      final signature = _tableValueSignature(table);
      if (expr != null) {
        _validateConstExpr(context, expr, signature);
      } else {
        _requireDefaultable(signature);
      }
    }
    for (final global in module.globals) {
      _validateConstExpr(
        context,
        global.initExpr,
        _globalSignature(global.type),
      );
      context.globals.add(global.type);
    }
    for (final element in module.elements) {
      for (final function in element.functionIndices) {
        _checkIndex(function, context.functionCount, 'element function');
        context.declaredFunctions.add(function);
      }
      for (final expr in element.expressions) {
        _validateConstExpr(context, expr, element.refTypeSignature);
      }
      if (element.isActive) {
        _checkIndex(element.tableIndex, context.tables.length, 'element table');
        final table = context.tables[element.tableIndex];
        if (!_isValueSignatureSubtype(
          module,
          element.refTypeSignature,
          _tableValueSignature(table),
        )) {
          throw const FormatException('Validation failed: type mismatch.');
        }
        _validateConstExpr(
          context,
          element.offsetExpr!,
          table.isTable64 ? '7e' : '7f',
        );
      }
    }
    for (final data in module.dataSegments) {
      if (data.isPassive) continue;
      _checkIndex(data.memoryIndex, context.memory64.length, 'data memory');
      _validateConstExpr(
        context,
        data.offsetExpr!,
        context.memory64[data.memoryIndex] ? '7e' : '7f',
      );
    }
  }

  static void _validateConstExpr(
    _ValidationContext context,
    Uint8List expr,
    String expectedResult,
  ) {
    final module = context.module;
    final reader = ByteReader(
      expr,
      customDescriptors: context.customDescriptors,
    );
    final stack = <String>[];

    Never mismatch() => throw const FormatException(
      'Validation failed: constant expression type mismatch.',
    );

    String pop(String expected) {
      if (stack.isEmpty) mismatch();
      final actual = stack.removeLast();
      if (!_isValueSignatureSubtype(module, actual, expected)) mismatch();
      return actual;
    }

    void binary(String signature) {
      pop(signature);
      pop(signature);
      stack.add(signature);
    }

    (int, WasmFunctionType) readType(WasmCompositeTypeKind kind) {
      final index = reader.readVarUint32();
      _checkIndex(index, module.types.length, 'type');
      final type = module.types[index];
      if (type.kind != kind) mismatch();
      return (index, type);
    }

    while (!reader.isEOF) {
      final lead = reader.readByte();
      final opcode = lead == 0xfb || lead == 0xfd
          ? Opcodes.prefixed(lead, reader.readVarUint32())
          : lead;
      switch (opcode) {
        case Opcodes.i32Const:
          reader.readVarInt32();
          stack.add('7f');
        case Opcodes.i64Const:
          reader.readVarInt64();
          stack.add('7e');
        case Opcodes.f32Const:
          reader.readBytesView(4);
          stack.add('7d');
        case Opcodes.f64Const:
          reader.readBytesView(8);
          stack.add('7c');
        case Opcodes.v128Const:
          reader.readBytesView(16);
          stack.add('7b');
        case Opcodes.i32Add:
        case Opcodes.i32Sub:
        case Opcodes.i32Mul:
          binary('7f');
        case Opcodes.i64Add:
        case Opcodes.i64Sub:
        case Opcodes.i64Mul:
          binary('7e');
        case Opcodes.f32Add:
        case Opcodes.f32Sub:
        case Opcodes.f32Mul:
        case Opcodes.f32Div:
          binary('7d');
        case Opcodes.f64Add:
        case Opcodes.f64Sub:
        case Opcodes.f64Mul:
        case Opcodes.f64Div:
          binary('7c');
        case Opcodes.globalGet:
          final index = reader.readVarUint32();
          _checkIndex(index, context.globals.length, 'constant global');
          final global = context.globals[index];
          if (global.mutable) {
            throw const FormatException(
              'Validation failed: mutable global in constant expression.',
            );
          }
          stack.add(_globalSignature(global));
        case Opcodes.refNull:
          final heap = reader.readHeapType();
          _validateHeapType(module, heap.value);
          stack.add(
            _encodeRefSignature(
              nullable: true,
              exact: heap.exact,
              heapType: heap.value,
            ),
          );
        case Opcodes.refFunc:
          final index = reader.readVarUint32();
          _checkIndex(index, context.functionCount, 'constant function');
          context.declaredFunctions.add(index);
          stack.add(context.functionReference(index));
        case Opcodes.refI31:
          pop('7f');
          stack.add(
            _encodeRefSignature(
              nullable: false,
              exact: false,
              heapType: HeapType.i31,
            ),
          );
        case Opcodes.anyConvertExtern:
        case Opcodes.externConvertAny:
          final toAny = opcode == Opcodes.anyConvertExtern;
          final input = pop(toAny ? '6f' : '6e');
          stack.add(
            _encodeRefSignature(
              nullable: WasmModule.parseReferenceSignature(input)!.nullable,
              exact: false,
              heapType: toAny ? HeapType.any : HeapType.extern,
            ),
          );
        case Opcodes.structNew:
        case Opcodes.structNewDefault:
        case Opcodes.structNewDesc:
        case Opcodes.structNewDefaultDesc:
          final (index, type) = readType(WasmCompositeTypeKind.struct);
          final descriptor = type.descriptorTypeIndex;
          final hasDescriptor =
              opcode == Opcodes.structNewDesc ||
              opcode == Opcodes.structNewDefaultDesc;
          if (hasDescriptor != (descriptor != null)) mismatch();
          if (descriptor != null) {
            pop(
              _encodeRefSignature(
                nullable: true,
                exact: true,
                heapType: descriptor,
              ),
            );
          }
          for (final field in type.fieldSignatures.reversed) {
            final value = _fieldStackSignature(field);
            if (opcode == Opcodes.structNew ||
                opcode == Opcodes.structNewDesc) {
              pop(value);
            } else {
              _requireDefaultable(value);
            }
          }
          stack.add(
            _encodeRefSignature(
              nullable: false,
              exact: context.customDescriptors,
              heapType: index,
            ),
          );
        case Opcodes.arrayNew:
        case Opcodes.arrayNewDefault:
        case Opcodes.arrayNewFixed:
          final (index, type) = readType(WasmCompositeTypeKind.array);
          final field = _fieldStackSignature(type.fieldSignatures.single);
          if (opcode == Opcodes.arrayNewFixed) {
            final count = reader.readVarUint32();
            for (var i = 0; i < count; i++) {
              pop(field);
            }
          } else {
            pop('7f');
            if (opcode == Opcodes.arrayNew) {
              pop(field);
            } else {
              _requireDefaultable(field);
            }
          }
          stack.add(
            _encodeRefSignature(
              nullable: false,
              exact: context.customDescriptors,
              heapType: index,
            ),
          );
        case Opcodes.end:
          if (!reader.isEOF || stack.length != 1) mismatch();
          pop(expectedResult);
          return;
        default:
          throw const FormatException(
            'Invalid constant expression instruction.',
          );
      }
    }
    throw const FormatException('Validation failed: const expr missing end.');
  }
}

List<String> _functionParamSignatures(WasmFunctionType functionType) {
  if (functionType.paramTypeSignatures.length == functionType.params.length) {
    return functionType.paramTypeSignatures;
  }
  return functionType.params
      .map(_signatureForValueType)
      .toList(growable: false);
}

List<String> _functionResultSignatures(WasmFunctionType functionType) {
  if (functionType.resultTypeSignatures.length == functionType.results.length) {
    return functionType.resultTypeSignatures;
  }
  return functionType.results
      .map(_signatureForValueType)
      .toList(growable: false);
}

String _signatureForValueType(WasmValueType type) {
  return switch (type) {
    WasmValueType.i32 => '7f',
    WasmValueType.i64 => '7e',
    WasmValueType.f32 => '7d',
    WasmValueType.f64 => '7c',
  };
}

String _gcRefTypeToSignature(GcRefTypeImmediate refType) {
  return _encodeRefSignature(
    nullable: refType.nullable,
    exact: refType.exact,
    heapType: refType.heapType,
  );
}

String _encodeRefSignature({
  required bool nullable,
  required bool exact,
  required int heapType,
}) {
  final bytes = <int>[nullable ? 0x63 : 0x64, if (exact) 0x62];
  // Exact indices are u32. Ordinary concrete indices are signed s33 and
  // need an extra zero byte when the final payload has its sign bit set.
  if (heapType < 0) {
    bytes.add(128 + heapType);
  } else {
    var value = heapType;
    while (value >= (exact ? 128 : 64)) {
      bytes.add((value & 0x7f) | 0x80);
      value ~/= 128;
    }
    bytes.add(value);
  }
  return _bytesToSignature(bytes);
}

bool _isValueSignatureSubtype(
  WasmModule module,
  String sourceSignature,
  String targetSignature,
) {
  if (sourceSignature == _stackBottomSignature ||
      targetSignature == _stackBottomSignature) {
    return true;
  }
  return TypeRelation.within(
    module.types,
  ).matchesValue(sourceSignature, targetSignature);
}

bool _isFuncLikeHeap(WasmModule module, int heapType) {
  if (heapType == HeapType.func || heapType == HeapType.nofunc) {
    return true;
  }
  if (heapType < 0 || heapType >= module.types.length) {
    return false;
  }
  return module.types[heapType].kind == WasmCompositeTypeKind.function;
}

bool _isPackedStorageSignature(String signature) {
  final lead = _signatureLeadByte(signature);
  return lead == 0x78 || lead == 0x77;
}

bool _isNumericOrVectorValueSignature(String signature) {
  return switch (_signatureLeadByte(signature)) {
    0x78 || // i8
    0x77 || // i16
    0x7f || // i32
    0x7e || // i64
    0x7d || // f32
    0x7c || // f64
    0x7b => true, // v128
    _ => false,
  };
}

bool _isReferenceValueSignature(String signature) {
  final lead = _signatureLeadByte(signature);
  return lead != null && ByteReader.isReferenceType(lead);
}

String _tableValueSignature(WasmTableType tableType) {
  final explicitSignature = tableType.refTypeSignature;
  if (explicitSignature != null &&
      explicitSignature.isNotEmpty &&
      WasmModule.parseReferenceSignature(explicitSignature) != null) {
    return explicitSignature;
  }
  return switch (tableType.refType) {
    WasmRefType.funcref => _encodeRefSignature(
      nullable: true,
      exact: false,
      heapType: HeapType.func,
    ),
    WasmRefType.externref => _encodeRefSignature(
      nullable: true,
      exact: false,
      heapType: HeapType.extern,
    ),
  };
}

bool _tableAcceptsFunctionReferences(
  WasmModule module,
  WasmTableType tableType,
) {
  final signature = _tableValueSignature(tableType);
  final parsed = WasmModule.parseReferenceSignature(signature);
  if (parsed == null) {
    return false;
  }
  return _isFuncLikeHeap(module, parsed.heapType);
}

int? _signatureLeadByte(String signature) {
  if (signature.isEmpty || signature.length.isOdd) {
    return null;
  }
  return _hexByteAt(signature, 0);
}

int _hexByteAt(String value, int offset) {
  final high = _hexNibble(value.codeUnitAt(offset));
  final low = _hexNibble(value.codeUnitAt(offset + 1));
  if (high < 0 || low < 0) {
    throw const FormatException('Invalid hexadecimal signature byte.');
  }
  return (high << 4) | low;
}

int _hexNibble(int codeUnit) {
  if (codeUnit >= 0x30 && codeUnit <= 0x39) {
    return codeUnit - 0x30;
  }
  if (codeUnit >= 0x61 && codeUnit <= 0x66) {
    return codeUnit - 0x61 + 10;
  }
  if (codeUnit >= 0x41 && codeUnit <= 0x46) {
    return codeUnit - 0x41 + 10;
  }
  return -1;
}

String _bytesToSignature(List<int> bytes) {
  final buffer = StringBuffer();
  for (final byte in bytes) {
    buffer.write((byte & 0xff).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

void _checkIndex(int index, int count, String what) {
  if (index < 0 || index >= count) {
    throw FormatException(
      'Validation failed: invalid $what index $index (count=$count).',
    );
  }
}

void _validateMemArgAlignment(Instruction instruction) {
  final memArg = instruction.memArg;
  if (memArg == null) {
    return;
  }
  if (Opcodes.isAtomicMemory(instruction.opcode)) {
    if (memArg.align != Opcodes.atomicAlignment(instruction.opcode)) {
      throw const FormatException(
        'Validation failed: atomic memory alignment must be natural.',
      );
    }
    return;
  }

  final naturalAlign = _naturalMemArgAlignment(instruction.opcode);
  if (naturalAlign != null && memArg.align > naturalAlign) {
    throw const FormatException(
      'Validation failed: alignment must not be larger than natural.',
    );
  }
}

int? _naturalMemArgAlignment(int opcode) {
  switch (opcode) {
    case Opcodes.i32Load:
    case Opcodes.f32Load:
    case Opcodes.i32Store:
    case Opcodes.f32Store:
      return 2;
    case Opcodes.i64Load:
    case Opcodes.f64Load:
    case Opcodes.i64Store:
    case Opcodes.f64Store:
      return 3;
    case Opcodes.i32Load8S:
    case Opcodes.i32Load8U:
    case Opcodes.i64Load8S:
    case Opcodes.i64Load8U:
    case Opcodes.i32Store8:
    case Opcodes.i64Store8:
      return 0;
    case Opcodes.i32Load16S:
    case Opcodes.i32Load16U:
    case Opcodes.i64Load16S:
    case Opcodes.i64Load16U:
    case Opcodes.i32Store16:
    case Opcodes.i64Store16:
      return 1;
    case Opcodes.i64Load32S:
    case Opcodes.i64Load32U:
    case Opcodes.i64Store32:
      return 2;
    default:
      return null;
  }
}

void _validateValueSignatureTypeReference(WasmModule module, String signature) {
  final ref = WasmModule.parseReferenceSignature(signature);
  if (ref != null) _validateHeapType(module, ref.heapType);
}

String _fieldStackSignature(String signature) {
  final field = WasmModule.parseFieldSignature(signature);
  if (field == null) throw const FormatException('Invalid field signature.');
  final value = field.valueSignature;
  return _isPackedStorageSignature(value) ? '7f' : value;
}

void _requireDefaultable(String signature) {
  final reference = WasmModule.parseReferenceSignature(signature);
  if (reference != null && !reference.nullable) {
    throw const FormatException(
      'Validation failed: non-defaultable reference.',
    );
  }
}

String _globalSignature(WasmGlobalType type) =>
    type.valueTypeSignature ?? _signatureForValueType(type.valueType);

void _validateHeapType(WasmModule module, int heapType) {
  if (heapType >= 0) {
    _checkIndex(heapType, module.types.length, 'heap type');
  }
}
