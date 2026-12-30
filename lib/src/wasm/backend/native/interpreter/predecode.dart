// ignore_for_file: public_member_api_docs

import 'dart:typed_data';

import 'byte_reader.dart';
import '../../../features.dart';
import 'module.dart';
import 'opcode.dart';
import 'value.dart';

final class MemArg {
  const MemArg({
    required this.align,
    required this.offset,
    this.memoryIndex = 0,
    this.isMemory64 = false,
  });

  final int align;
  final int offset;
  final int memoryIndex;
  final bool isMemory64;
}

final class TryTableCatchClause {
  const TryTableCatchClause({
    required this.includeReference,
    required this.labelDepth,
    this.tagIndex,
  });

  final bool includeReference;
  final int labelDepth;
  final int? tagIndex;
}

final class Instruction {
  Instruction({
    required this.opcode,
    this.immediate,
    this.constant,
    this.secondaryImmediate,
    this.lanes,
    this.memArg,
    this.tableDepths,
    this.blockParameterTypes,
    this.blockParameterTypeSignatures,
    this.blockResultTypes,
    this.blockResultTypeSignatures,
    this.gcRefType,
    this.gcBrOnCast,
    this.tryTableCatches = const [],
  });

  final int opcode;
  final int? immediate;
  final WasmValue? constant;
  final int? secondaryImmediate;
  final Uint8List? lanes;
  final MemArg? memArg;
  final List<int>? tableDepths;
  final List<WasmValueType>? blockParameterTypes;
  final List<String>? blockParameterTypeSignatures;
  final List<WasmValueType>? blockResultTypes;
  final List<String>? blockResultTypeSignatures;
  final GcRefTypeImmediate? gcRefType;
  final GcBrOnCastImmediate? gcBrOnCast;
  final List<TryTableCatchClause> tryTableCatches;
  // Only the decoder can backpatch structured control-flow targets.
  int? _endIndex;
  int? _elseIndex;
  int? get endIndex => _endIndex;
  int? get elseIndex => _elseIndex;
}

final class GcRefTypeImmediate {
  const GcRefTypeImmediate({
    required this.nullable,
    required this.exact,
    required this.heapType,
  });

  final bool nullable;
  final bool exact;
  final int heapType;
}

final class GcBrOnCastImmediate {
  const GcBrOnCastImmediate({
    required this.flags,
    required this.depth,
    required this.sourceType,
    required this.targetType,
  });

  final int flags;
  final int depth;
  final GcRefTypeImmediate sourceType;
  final GcRefTypeImmediate targetType;
}

final class PredecodedFunction {
  const PredecodedFunction({
    required this.localZeroValues,
    required this.instructions,
    required this.instructionOffsets,
  });

  final List<WasmValue> localZeroValues;
  final List<Instruction> instructions;
  final List<int> instructionOffsets;
}

abstract final class WasmPredecoder {
  static const int _maxSharedSmallImmediate = 0xff;

  static final Map<int, Instruction> _sharedPureInstructions =
      <int, Instruction>{};
  static final Map<int, Instruction> _sharedSmallImmediateInstructions =
      <int, Instruction>{};

  static PredecodedFunction decode(
    WasmCodeBody body,
    List<WasmFunctionType> moduleTypes, {
    WasmFeatureSet features = const WasmFeatureSet(),
    List<bool> memory64ByIndex = const <bool>[],
  }) {
    final localZeroValues = <WasmValue>[];
    for (final local in body.locals) {
      final value = local.typeSignature == null
          ? WasmValue.zeroForType(local.type)
          : WasmValue.defaultForSignature(local.typeSignature!);
      for (var i = 0; i < local.count; i++) {
        localZeroValues.add(value);
      }
    }

    final reader = ByteReader(body.instructions);
    final instructions = <Instruction>[];
    final instructionOffsets = <int>[];
    final controlStack = <int>[];

    while (!reader.isEOF) {
      final instructionOffset = reader.offset;
      final instructionCountBefore = instructions.length;
      void recordInstructionOffsets() {
        for (var i = instructionCountBefore; i < instructions.length; i++) {
          instructionOffsets.add(instructionOffset);
        }
      }

      final opcode = reader.readByte();
      if (_isExceptionHandlingOpcode(opcode) && !features.exceptionHandling) {
        throw UnsupportedError(
          'Exception-handling opcode 0x${opcode.toRadixString(16)} encountered but `exceptionHandling` feature is disabled.',
        );
      }

      switch (opcode) {
        case Opcodes.unreachable:
        case Opcodes.nop:
        case Opcodes.throwRef:
        case Opcodes.return_:
        case Opcodes.drop:
        case Opcodes.select:
        case Opcodes.refIsNull:
        case Opcodes.refEq:
        case Opcodes.refAsNonNull:
        case Opcodes.i32Eqz:
        case Opcodes.i32Eq:
        case Opcodes.i32Ne:
        case Opcodes.i32LtS:
        case Opcodes.i32LtU:
        case Opcodes.i32GtS:
        case Opcodes.i32GtU:
        case Opcodes.i32LeS:
        case Opcodes.i32LeU:
        case Opcodes.i32GeS:
        case Opcodes.i32GeU:
        case Opcodes.i64Eqz:
        case Opcodes.i64Eq:
        case Opcodes.i64Ne:
        case Opcodes.i64LtS:
        case Opcodes.i64LtU:
        case Opcodes.i64GtS:
        case Opcodes.i64GtU:
        case Opcodes.i64LeS:
        case Opcodes.i64LeU:
        case Opcodes.i64GeS:
        case Opcodes.i64GeU:
        case Opcodes.f32Eq:
        case Opcodes.f32Ne:
        case Opcodes.f32Lt:
        case Opcodes.f32Gt:
        case Opcodes.f32Le:
        case Opcodes.f32Ge:
        case Opcodes.f64Eq:
        case Opcodes.f64Ne:
        case Opcodes.f64Lt:
        case Opcodes.f64Gt:
        case Opcodes.f64Le:
        case Opcodes.f64Ge:
        case Opcodes.i32Clz:
        case Opcodes.i32Ctz:
        case Opcodes.i32Popcnt:
        case Opcodes.i32Add:
        case Opcodes.i32Sub:
        case Opcodes.i32Mul:
        case Opcodes.i32DivS:
        case Opcodes.i32DivU:
        case Opcodes.i32RemS:
        case Opcodes.i32RemU:
        case Opcodes.i32And:
        case Opcodes.i32Or:
        case Opcodes.i32Xor:
        case Opcodes.i32Shl:
        case Opcodes.i32ShrS:
        case Opcodes.i32ShrU:
        case Opcodes.i32Rotl:
        case Opcodes.i32Rotr:
        case Opcodes.i64Clz:
        case Opcodes.i64Ctz:
        case Opcodes.i64Popcnt:
        case Opcodes.i64Add:
        case Opcodes.i64Sub:
        case Opcodes.i64Mul:
        case Opcodes.i64DivS:
        case Opcodes.i64DivU:
        case Opcodes.i64RemS:
        case Opcodes.i64RemU:
        case Opcodes.i64And:
        case Opcodes.i64Or:
        case Opcodes.i64Xor:
        case Opcodes.i64Shl:
        case Opcodes.i64ShrS:
        case Opcodes.i64ShrU:
        case Opcodes.i64Rotl:
        case Opcodes.i64Rotr:
        case Opcodes.f32Abs:
        case Opcodes.f32Neg:
        case Opcodes.f32Ceil:
        case Opcodes.f32Floor:
        case Opcodes.f32Trunc:
        case Opcodes.f32Nearest:
        case Opcodes.f32Sqrt:
        case Opcodes.f32Add:
        case Opcodes.f32Sub:
        case Opcodes.f32Mul:
        case Opcodes.f32Div:
        case Opcodes.f32Min:
        case Opcodes.f32Max:
        case Opcodes.f32CopySign:
        case Opcodes.f64Abs:
        case Opcodes.f64Neg:
        case Opcodes.f64Ceil:
        case Opcodes.f64Floor:
        case Opcodes.f64Trunc:
        case Opcodes.f64Nearest:
        case Opcodes.f64Sqrt:
        case Opcodes.f64Add:
        case Opcodes.f64Sub:
        case Opcodes.f64Mul:
        case Opcodes.f64Div:
        case Opcodes.f64Min:
        case Opcodes.f64Max:
        case Opcodes.f64CopySign:
        case Opcodes.i32WrapI64:
        case Opcodes.i32TruncF32S:
        case Opcodes.i32TruncF32U:
        case Opcodes.i32TruncF64S:
        case Opcodes.i32TruncF64U:
        case Opcodes.i64ExtendI32S:
        case Opcodes.i64ExtendI32U:
        case Opcodes.i64TruncF32S:
        case Opcodes.i64TruncF32U:
        case Opcodes.i64TruncF64S:
        case Opcodes.i64TruncF64U:
        case Opcodes.f32ConvertI32S:
        case Opcodes.f32ConvertI32U:
        case Opcodes.f32ConvertI64S:
        case Opcodes.f32ConvertI64U:
        case Opcodes.f32DemoteF64:
        case Opcodes.f64ConvertI32S:
        case Opcodes.f64ConvertI32U:
        case Opcodes.f64ConvertI64S:
        case Opcodes.f64ConvertI64U:
        case Opcodes.f64PromoteF32:
        case Opcodes.i32ReinterpretF32:
        case Opcodes.i64ReinterpretF64:
        case Opcodes.f32ReinterpretI32:
        case Opcodes.f64ReinterpretI64:
        case Opcodes.i32Extend8S:
        case Opcodes.i32Extend16S:
        case Opcodes.i64Extend8S:
        case Opcodes.i64Extend16S:
        case Opcodes.i64Extend32S:
          instructions.add(_pureInstruction(opcode));

        case Opcodes.block:
        case Opcodes.loop:
        case Opcodes.if_:
        case Opcodes.tryTable:
          final blockType = _readBlockTypeInfo(reader, moduleTypes);
          controlStack.add(instructions.length);
          instructions.add(
            Instruction(
              opcode: opcode,
              blockParameterTypes: blockType.paramTypes,
              blockParameterTypeSignatures: blockType.paramSignatures,
              blockResultTypes: blockType.resultTypes,
              blockResultTypeSignatures: blockType.resultSignatures,
              tryTableCatches: opcode == Opcodes.tryTable
                  ? List.generate(
                      reader.readVarUint32(),
                      (_) => _readTryTableCatchClause(reader),
                      growable: false,
                    )
                  : const [],
            ),
          );
        case Opcodes.else_:
          final start = controlStack.isEmpty
              ? null
              : instructions[controlStack.last];
          if (start == null ||
              start.opcode != Opcodes.if_ ||
              start.elseIndex != null) {
            throw const FormatException('`else` without matching `if`.');
          }
          start._elseIndex = instructions.length;
          instructions.add(Instruction(opcode: opcode));
        case Opcodes.end:
          final endIndex = instructions.length;
          instructions.add(Instruction(opcode: opcode));
          if (controlStack.isNotEmpty) {
            final start = instructions[controlStack.removeLast()];
            start._endIndex = endIndex;
            if (start.elseIndex case final index?) {
              instructions[index]._endIndex = endIndex;
            }
            recordInstructionOffsets();
            continue;
          }

          if (!reader.isEOF) {
            throw const FormatException(
              'Unexpected trailing instructions after function end.',
            );
          }

          recordInstructionOffsets();
          return PredecodedFunction(
            localZeroValues: List.unmodifiable(localZeroValues),
            instructions: List.unmodifiable(instructions),
            instructionOffsets: List.unmodifiable(instructionOffsets),
          );

        case Opcodes.br:
        case Opcodes.brIf:
        case Opcodes.brOnNull:
        case Opcodes.brOnNonNull:
        case Opcodes.localGet:
        case Opcodes.localSet:
        case Opcodes.localTee:
        case Opcodes.globalGet:
        case Opcodes.globalSet:
        case Opcodes.memorySize:
        case Opcodes.memoryGrow:
        case Opcodes.refFunc:
          instructions.add(
            _smallImmediateInstruction(opcode, reader.readVarUint32()),
          );

        case Opcodes.call:
        case Opcodes.callRef:
        case Opcodes.returnCall:
        case Opcodes.returnCallRef:
        case Opcodes.tableGet:
        case Opcodes.tableSet:
        case Opcodes.throwTag:
          instructions.add(
            Instruction(opcode: opcode, immediate: reader.readVarUint32()),
          );

        case Opcodes.callIndirect:
          instructions.add(
            Instruction(
              opcode: opcode,
              immediate: reader.readVarUint32(),
              secondaryImmediate: reader.readVarUint32(),
            ),
          );

        case Opcodes.returnCallIndirect:
          instructions.add(
            Instruction(
              opcode: opcode,
              immediate: reader.readVarUint32(),
              secondaryImmediate: reader.readVarUint32(),
            ),
          );

        case Opcodes.selectT:
          final arity = reader.readVarUint32();
          for (var i = 0; i < arity; i++) {
            _readSelectValueType(reader, moduleTypes);
          }
          instructions.add(Instruction(opcode: opcode, immediate: arity));

        case Opcodes.brTable:
          final targetCount = reader.readVarUint32();
          final depths = <int>[];
          for (var i = 0; i < targetCount + 1; i++) {
            depths.add(reader.readVarUint32());
          }
          instructions.add(
            Instruction(opcode: opcode, tableDepths: List.unmodifiable(depths)),
          );

        case Opcodes.i32Const:
        case Opcodes.i64Const:
        case Opcodes.f32Const:
        case Opcodes.f64Const:
          final constant = switch (opcode) {
            Opcodes.i32Const => WasmValue.i32(reader.readVarInt32()),
            Opcodes.i64Const => WasmValue.i64(reader.readVarInt64Value()),
            Opcodes.f32Const => WasmValue.readF32(reader),
            _ => WasmValue.readF64(reader),
          };
          instructions.add(Instruction(opcode: opcode, constant: constant));

        case Opcodes.refNull:
          final heapType = reader.readHeapType();
          instructions.add(
            Instruction(
              opcode: opcode,
              gcRefType: GcRefTypeImmediate(
                nullable: true,
                exact: heapType.exact,
                heapType: heapType.value,
              ),
            ),
          );

        case Opcodes.i32Load:
        case Opcodes.i64Load:
        case Opcodes.f32Load:
        case Opcodes.f64Load:
        case Opcodes.i32Load8S:
        case Opcodes.i32Load8U:
        case Opcodes.i32Load16S:
        case Opcodes.i32Load16U:
        case Opcodes.i64Load8S:
        case Opcodes.i64Load8U:
        case Opcodes.i64Load16S:
        case Opcodes.i64Load16U:
        case Opcodes.i64Load32S:
        case Opcodes.i64Load32U:
        case Opcodes.i32Store:
        case Opcodes.i64Store:
        case Opcodes.f32Store:
        case Opcodes.f64Store:
        case Opcodes.i32Store8:
        case Opcodes.i32Store16:
        case Opcodes.i64Store8:
        case Opcodes.i64Store16:
        case Opcodes.i64Store32:
          instructions.add(
            Instruction(
              opcode: opcode,
              memArg: _readMemArg(reader, memory64ByIndex),
            ),
          );

        case 0xfc:
          _decodePrefixedInstruction(reader, instructions);

        case 0xfd:
          if (!features.simd) {
            throw UnsupportedError(
              'SIMD opcode prefix (0xFD) encountered but `simd` feature is disabled.',
            );
          }
          _decodeSimdInstruction(reader, instructions, memory64ByIndex);

        case 0xfe:
          if (!features.threads) {
            throw UnsupportedError(
              'Threads/atomics opcode prefix (0xFE) encountered but `threads` feature is disabled.',
            );
          }
          _decodeThreadInstruction(reader, instructions, memory64ByIndex);

        case 0xfb:
          if (!features.gc) {
            throw UnsupportedError(
              'GC opcode prefix (0xFB) encountered but `gc` feature is disabled.',
            );
          }
          _decodeGcInstruction(reader, instructions);

        default:
          throw UnsupportedError(
            'Unsupported opcode in runtime: 0x${opcode.toRadixString(16)}',
          );
      }
      recordInstructionOffsets();
    }

    throw const FormatException('Function body ended without final `end`.');
  }

  static void _decodePrefixedInstruction(
    ByteReader reader,
    List<Instruction> instructions,
  ) {
    final subOpcode = reader.readVarUint32();
    final pseudoOpcode = Opcodes.prefixed(0xfc, subOpcode);

    switch (pseudoOpcode) {
      case Opcodes.i32TruncSatF32S:
      case Opcodes.i32TruncSatF32U:
      case Opcodes.i32TruncSatF64S:
      case Opcodes.i32TruncSatF64U:
      case Opcodes.i64TruncSatF32S:
      case Opcodes.i64TruncSatF32U:
      case Opcodes.i64TruncSatF64S:
      case Opcodes.i64TruncSatF64U:
      case Opcodes.i64Add128:
      case Opcodes.i64Sub128:
      case Opcodes.i64MulWideS:
      case Opcodes.i64MulWideU:
        instructions.add(_pureInstruction(pseudoOpcode));

      case Opcodes.dataDrop:
      case Opcodes.elemDrop:
      case Opcodes.tableGrow:
      case Opcodes.tableSize:
      case Opcodes.tableFill:
        instructions.add(
          Instruction(opcode: pseudoOpcode, immediate: reader.readVarUint32()),
        );

      case Opcodes.memoryInit:
      case Opcodes.memoryCopy:
      case Opcodes.tableInit:
      case Opcodes.tableCopy:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            immediate: reader.readVarUint32(),
            secondaryImmediate: reader.readVarUint32(),
          ),
        );

      case Opcodes.memoryFill:
        instructions.add(
          Instruction(opcode: pseudoOpcode, immediate: reader.readVarUint32()),
        );

      default:
        throw UnsupportedError(
          'Unsupported 0xFC sub-opcode: 0x${subOpcode.toRadixString(16)}',
        );
    }
  }

  static void _decodeGcInstruction(
    ByteReader reader,
    List<Instruction> instructions,
  ) {
    final subOpcode = reader.readVarUint32();
    final pseudoOpcode = Opcodes.prefixed(0xfb, subOpcode);
    switch (pseudoOpcode) {
      case Opcodes.structNew:
      case Opcodes.structNewDefault:
      case Opcodes.structNewDesc:
      case Opcodes.structNewDefaultDesc:
      case Opcodes.arrayNew:
      case Opcodes.arrayNewDefault:
      case Opcodes.arrayGet:
      case Opcodes.arrayGetS:
      case Opcodes.arrayGetU:
      case Opcodes.arraySet:
      case Opcodes.arrayFill:
      case Opcodes.refGetDesc:
        instructions.add(
          Instruction(opcode: pseudoOpcode, immediate: reader.readVarUint32()),
        );
      case Opcodes.structSet:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            immediate: reader.readVarUint32(),
            secondaryImmediate: reader.readVarUint32(),
          ),
        );
      case Opcodes.structGet:
      case Opcodes.structGetU:
      case Opcodes.structGetS:
      case Opcodes.arrayNewData:
      case Opcodes.arrayNewElem:
      case Opcodes.arrayInitElem:
      case Opcodes.arrayInitData:
      case Opcodes.arrayCopy:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            immediate: reader.readVarUint32(),
            secondaryImmediate: reader.readVarUint32(),
          ),
        );
      case Opcodes.arrayNewFixed:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            immediate: reader.readVarUint32(),
            secondaryImmediate: reader.readVarUint32(),
          ),
        );
      case Opcodes.arrayLen:
      case Opcodes.anyConvertExtern:
      case Opcodes.externConvertAny:
      case Opcodes.refI31:
      case Opcodes.i31GetS:
      case Opcodes.i31GetU:
        instructions.add(Instruction(opcode: pseudoOpcode));
      case Opcodes.refTest:
      case Opcodes.refTestNullable:
      case Opcodes.refCast:
      case Opcodes.refCastNullable:
      case Opcodes.refCastDesc:
      case Opcodes.refCastDescEq:
        final baseRefType = _readGcRefType(reader);
        final nullable = switch (pseudoOpcode) {
          Opcodes.refTest => false,
          Opcodes.refTestNullable => true,
          Opcodes.refCast => false,
          Opcodes.refCastNullable => true,
          Opcodes.refCastDesc => false,
          Opcodes.refCastDescEq => true,
          _ => baseRefType.nullable,
        };
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            gcRefType: GcRefTypeImmediate(
              nullable: nullable,
              exact: baseRefType.exact,
              heapType: baseRefType.heapType,
            ),
          ),
        );
      case Opcodes.brOnCast:
      case Opcodes.brOnCastFail:
      case Opcodes.brOnCastDescEq:
      case Opcodes.brOnCastDescEqFail:
        final flags = reader.readVarUint32();
        final depth = reader.readVarUint32();
        final sourceBase = _readGcRefType(reader);
        final targetBase = _readGcRefType(reader);
        final sourceType = GcRefTypeImmediate(
          nullable: (flags & 0x01) != 0,
          exact: sourceBase.exact,
          heapType: sourceBase.heapType,
        );
        final targetType = GcRefTypeImmediate(
          nullable: (flags & 0x02) != 0,
          exact: targetBase.exact,
          heapType: targetBase.heapType,
        );
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            gcBrOnCast: GcBrOnCastImmediate(
              flags: flags,
              depth: depth,
              sourceType: sourceType,
              targetType: targetType,
            ),
          ),
        );
      default:
        throw UnsupportedError(
          'Unsupported 0xFB sub-opcode: 0x${subOpcode.toRadixString(16)}',
        );
    }
  }

  static void _decodeThreadInstruction(
    ByteReader reader,
    List<Instruction> instructions,
    List<bool> memory64ByIndex,
  ) {
    final subOpcode = reader.readVarUint32();
    final pseudoOpcode = Opcodes.prefixed(0xfe, subOpcode);

    if (Opcodes.isAtomicMemory(pseudoOpcode)) {
      instructions.add(
        Instruction(
          opcode: pseudoOpcode,
          memArg: _readMemArg(reader, memory64ByIndex),
        ),
      );
    } else if (pseudoOpcode == Opcodes.atomicFence) {
      if (reader.readByte() != 0) {
        throw const FormatException(
          'Invalid atomic.fence immediate: expected 0.',
        );
      }
      instructions.add(_pureInstruction(pseudoOpcode));
    } else {
      throw UnsupportedError(
        'Unsupported 0xFE sub-opcode: 0x${subOpcode.toRadixString(16)}',
      );
    }
  }

  static void _decodeSimdInstruction(
    ByteReader reader,
    List<Instruction> instructions,
    List<bool> memory64ByIndex,
  ) {
    final subOpcode = reader.readVarUint32();
    final pseudoOpcode = Opcodes.prefixed(0xfd, subOpcode);
    switch (pseudoOpcode) {
      case Opcodes.v128Load:
      case Opcodes.v128Store:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            memArg: _readSimdMemArg(
              reader,
              memory64ByIndex,
              maxAlign: 4,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.v128Load8x8S:
      case Opcodes.v128Load8x8U:
      case Opcodes.v128Load16x4S:
      case Opcodes.v128Load16x4U:
      case Opcodes.v128Load32x2S:
      case Opcodes.v128Load32x2U:
      case Opcodes.v128Load64Splat:
      case Opcodes.v128Load64Zero:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            memArg: _readSimdMemArg(
              reader,
              memory64ByIndex,
              maxAlign: 3,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.v128Load32Splat:
      case Opcodes.v128Load32Zero:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            memArg: _readSimdMemArg(
              reader,
              memory64ByIndex,
              maxAlign: 2,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.v128Load16Splat:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            memArg: _readSimdMemArg(
              reader,
              memory64ByIndex,
              maxAlign: 1,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.v128Load8Splat:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            memArg: _readSimdMemArg(
              reader,
              memory64ByIndex,
              maxAlign: 0,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.f32x4DemoteF64x2Zero:
      case Opcodes.f64x2PromoteLowF32x4:
        instructions.add(Instruction(opcode: pseudoOpcode));
      case Opcodes.v128Const:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            constant: WasmValue.vector(WasmV128.owned(reader.readBytes(16))),
          ),
        );
      case Opcodes.i8x16Shuffle:
        final lanes = reader.readBytes(16);
        for (var lane = 0; lane < lanes.length; lane++) {
          if (lanes[lane] > 31) {
            throw FormatException(
              'Invalid i8x16.shuffle lane index ${lanes[lane]}.',
            );
          }
        }
        instructions.add(
          Instruction(opcode: pseudoOpcode, lanes: lanes.asUnmodifiableView()),
        );
      case Opcodes.i8x16Splat:
      case Opcodes.i16x8Splat:
      case Opcodes.i32x4Splat:
      case Opcodes.i64x2Splat:
      case Opcodes.f32x4Splat:
      case Opcodes.f64x2Splat:
      case Opcodes.i8x16Swizzle:
      case Opcodes.i8x16Abs:
      case Opcodes.i8x16Neg:
      case Opcodes.i8x16Popcnt:
      case Opcodes.i8x16NarrowI16x8S:
      case Opcodes.i8x16NarrowI16x8U:
      case Opcodes.i16x8NarrowI32x4S:
      case Opcodes.i16x8NarrowI32x4U:
      case Opcodes.i16x8Abs:
      case Opcodes.i16x8Neg:
      case Opcodes.i32x4Abs:
      case Opcodes.i32x4Neg:
      case Opcodes.i64x2Abs:
      case Opcodes.i64x2Neg:
      case Opcodes.i8x16Eq:
      case Opcodes.i8x16Ne:
      case Opcodes.i8x16LtS:
      case Opcodes.i8x16LtU:
      case Opcodes.i8x16GtS:
      case Opcodes.i8x16GtU:
      case Opcodes.i8x16LeS:
      case Opcodes.i8x16LeU:
      case Opcodes.i8x16GeS:
      case Opcodes.i8x16GeU:
      case Opcodes.i16x8Eq:
      case Opcodes.i16x8Ne:
      case Opcodes.i16x8LtS:
      case Opcodes.i16x8LtU:
      case Opcodes.i16x8GtS:
      case Opcodes.i16x8GtU:
      case Opcodes.i16x8LeS:
      case Opcodes.i16x8LeU:
      case Opcodes.i16x8GeS:
      case Opcodes.i16x8GeU:
      case Opcodes.i32x4Eq:
      case Opcodes.i32x4Ne:
      case Opcodes.i32x4LtS:
      case Opcodes.i32x4LtU:
      case Opcodes.i32x4GtS:
      case Opcodes.i32x4GtU:
      case Opcodes.i32x4LeS:
      case Opcodes.i32x4LeU:
      case Opcodes.i32x4GeS:
      case Opcodes.i32x4GeU:
      case Opcodes.i64x2Eq:
      case Opcodes.i64x2Ne:
      case Opcodes.i64x2LtS:
      case Opcodes.i64x2GtS:
      case Opcodes.i64x2LeS:
      case Opcodes.i64x2GeS:
      case Opcodes.f32x4Eq:
      case Opcodes.f32x4Ne:
      case Opcodes.f32x4Lt:
      case Opcodes.f32x4Gt:
      case Opcodes.f32x4Le:
      case Opcodes.f32x4Ge:
      case Opcodes.f64x2Eq:
      case Opcodes.f64x2Ne:
      case Opcodes.f64x2Lt:
      case Opcodes.f64x2Gt:
      case Opcodes.f64x2Le:
      case Opcodes.f64x2Ge:
      case Opcodes.v128Not:
      case Opcodes.v128And:
      case Opcodes.v128Andnot:
      case Opcodes.v128Or:
      case Opcodes.v128Xor:
      case Opcodes.v128Bitselect:
      case Opcodes.v128AnyTrue:
      case Opcodes.i8x16AllTrue:
      case Opcodes.i8x16Bitmask:
      case Opcodes.i8x16Shl:
      case Opcodes.i8x16ShrS:
      case Opcodes.i8x16ShrU:
      case Opcodes.i8x16Add:
      case Opcodes.i8x16AddSatS:
      case Opcodes.i8x16AddSatU:
      case Opcodes.i8x16Sub:
      case Opcodes.i8x16SubSatS:
      case Opcodes.i8x16SubSatU:
      case Opcodes.i8x16MinS:
      case Opcodes.i8x16MinU:
      case Opcodes.i8x16MaxS:
      case Opcodes.i8x16MaxU:
      case Opcodes.i8x16AvgrU:
      case Opcodes.i16x8ExtAddPairwiseI8x16S:
      case Opcodes.i16x8ExtAddPairwiseI8x16U:
      case Opcodes.i32x4ExtAddPairwiseI16x8S:
      case Opcodes.i32x4ExtAddPairwiseI16x8U:
      case Opcodes.i16x8AllTrue:
      case Opcodes.i16x8Bitmask:
      case Opcodes.i16x8ExtendHighI8x16S:
      case Opcodes.i16x8ExtendLowI8x16S:
      case Opcodes.i16x8ExtendHighI8x16U:
      case Opcodes.i16x8ExtendLowI8x16U:
      case Opcodes.i16x8Shl:
      case Opcodes.i16x8ShrS:
      case Opcodes.i16x8ShrU:
      case Opcodes.i16x8Add:
      case Opcodes.i16x8AddSatS:
      case Opcodes.i16x8AddSatU:
      case Opcodes.i16x8Sub:
      case Opcodes.i16x8SubSatS:
      case Opcodes.i16x8SubSatU:
      case Opcodes.i16x8Q15MulrSatS:
      case Opcodes.i16x8Mul:
      case Opcodes.i16x8MinS:
      case Opcodes.i16x8MinU:
      case Opcodes.i16x8MaxS:
      case Opcodes.i16x8MaxU:
      case Opcodes.i16x8AvgrU:
      case Opcodes.i16x8ExtmulLowI8x16S:
      case Opcodes.i16x8ExtmulHighI8x16S:
      case Opcodes.i16x8ExtmulLowI8x16U:
      case Opcodes.i16x8ExtmulHighI8x16U:
      case Opcodes.i32x4AllTrue:
      case Opcodes.i32x4Bitmask:
      case Opcodes.i32x4ExtendLowI16x8S:
      case Opcodes.i32x4ExtendHighI16x8S:
      case Opcodes.i32x4ExtendLowI16x8U:
      case Opcodes.i32x4ExtendHighI16x8U:
      case Opcodes.i32x4Shl:
      case Opcodes.i32x4ShrS:
      case Opcodes.i32x4ShrU:
      case Opcodes.i32x4Add:
      case Opcodes.i32x4Sub:
      case Opcodes.i32x4Mul:
      case Opcodes.i32x4MinS:
      case Opcodes.i32x4MinU:
      case Opcodes.i32x4MaxS:
      case Opcodes.i32x4MaxU:
      case Opcodes.i32x4DotI16x8S:
      case Opcodes.i32x4ExtmulLowI16x8S:
      case Opcodes.i32x4ExtmulHighI16x8S:
      case Opcodes.i32x4ExtmulLowI16x8U:
      case Opcodes.i32x4ExtmulHighI16x8U:
      case Opcodes.i64x2AllTrue:
      case Opcodes.i64x2Bitmask:
      case Opcodes.i64x2Shl:
      case Opcodes.i64x2ShrS:
      case Opcodes.i64x2ShrU:
      case Opcodes.i64x2Add:
      case Opcodes.i64x2Sub:
      case Opcodes.i64x2Mul:
      case Opcodes.i64x2ExtmulLowI32x4S:
      case Opcodes.i64x2ExtmulHighI32x4S:
      case Opcodes.i64x2ExtmulLowI32x4U:
      case Opcodes.i64x2ExtmulHighI32x4U:
      case Opcodes.i64x2ExtendLowI32x4S:
      case Opcodes.i64x2ExtendHighI32x4S:
      case Opcodes.i64x2ExtendLowI32x4U:
      case Opcodes.i64x2ExtendHighI32x4U:
      case Opcodes.f32x4Ceil:
      case Opcodes.f32x4Floor:
      case Opcodes.f32x4Trunc:
      case Opcodes.f32x4Nearest:
      case Opcodes.f32x4Abs:
      case Opcodes.f32x4Neg:
      case Opcodes.f32x4Sqrt:
      case Opcodes.f32x4Add:
      case Opcodes.f32x4Sub:
      case Opcodes.f32x4Mul:
      case Opcodes.f32x4Div:
      case Opcodes.f32x4Min:
      case Opcodes.f32x4Max:
      case Opcodes.f32x4Pmin:
      case Opcodes.f32x4Pmax:
      case Opcodes.f64x2Ceil:
      case Opcodes.f64x2Floor:
      case Opcodes.f64x2Trunc:
      case Opcodes.f64x2Nearest:
      case Opcodes.f64x2Abs:
      case Opcodes.f64x2Neg:
      case Opcodes.f64x2Sqrt:
      case Opcodes.f64x2Add:
      case Opcodes.f64x2Sub:
      case Opcodes.f64x2Mul:
      case Opcodes.f64x2Div:
      case Opcodes.f64x2Min:
      case Opcodes.f64x2Max:
      case Opcodes.f64x2Pmin:
      case Opcodes.f64x2Pmax:
      case Opcodes.i32x4TruncSatF32x4S:
      case Opcodes.i32x4TruncSatF32x4U:
      case Opcodes.f32x4ConvertI32x4S:
      case Opcodes.f32x4ConvertI32x4U:
      case Opcodes.i32x4TruncSatF64x2SZero:
      case Opcodes.i32x4TruncSatF64x2UZero:
      case Opcodes.f64x2ConvertLowI32x4S:
      case Opcodes.f64x2ConvertLowI32x4U:
      case Opcodes.i8x16RelaxedSwizzle:
      case Opcodes.i32x4RelaxedTruncF32x4S:
      case Opcodes.i32x4RelaxedTruncF32x4U:
      case Opcodes.i32x4RelaxedTruncF64x2SZero:
      case Opcodes.i32x4RelaxedTruncF64x2UZero:
      case Opcodes.f32x4RelaxedMadd:
      case Opcodes.f32x4RelaxedNmadd:
      case Opcodes.f64x2RelaxedMadd:
      case Opcodes.f64x2RelaxedNmadd:
      case Opcodes.i8x16RelaxedLaneselect:
      case Opcodes.i16x8RelaxedLaneselect:
      case Opcodes.i32x4RelaxedLaneselect:
      case Opcodes.i64x2RelaxedLaneselect:
      case Opcodes.f32x4RelaxedMin:
      case Opcodes.f32x4RelaxedMax:
      case Opcodes.f64x2RelaxedMin:
      case Opcodes.f64x2RelaxedMax:
      case Opcodes.i16x8RelaxedQ15mulrS:
      case Opcodes.i16x8RelaxedDotI8x16I7x16S:
      case Opcodes.i32x4RelaxedDotI8x16I7x16AddS:
        instructions.add(Instruction(opcode: pseudoOpcode));
      case Opcodes.v128Load8Lane:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            memArg: _readSimdMemArg(
              reader,
              memory64ByIndex,
              maxAlign: 0,
              opcode: pseudoOpcode,
            ),
            immediate: _readSimdLaneImmediate(
              reader,
              laneCount: 16,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.v128Load16Lane:
      case Opcodes.v128Store16Lane:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            memArg: _readSimdMemArg(
              reader,
              memory64ByIndex,
              maxAlign: 1,
              opcode: pseudoOpcode,
            ),
            immediate: _readSimdLaneImmediate(
              reader,
              laneCount: 8,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.v128Load32Lane:
      case Opcodes.v128Store32Lane:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            memArg: _readSimdMemArg(
              reader,
              memory64ByIndex,
              maxAlign: 2,
              opcode: pseudoOpcode,
            ),
            immediate: _readSimdLaneImmediate(
              reader,
              laneCount: 4,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.v128Load64Lane:
      case Opcodes.v128Store64Lane:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            memArg: _readSimdMemArg(
              reader,
              memory64ByIndex,
              maxAlign: 3,
              opcode: pseudoOpcode,
            ),
            immediate: _readSimdLaneImmediate(
              reader,
              laneCount: 2,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.v128Store8Lane:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            memArg: _readSimdMemArg(
              reader,
              memory64ByIndex,
              maxAlign: 0,
              opcode: pseudoOpcode,
            ),
            immediate: _readSimdLaneImmediate(
              reader,
              laneCount: 16,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.i8x16ExtractLaneS:
      case Opcodes.i8x16ExtractLaneU:
      case Opcodes.i8x16ReplaceLane:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            immediate: _readSimdLaneImmediate(
              reader,
              laneCount: 16,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.i16x8ExtractLaneS:
      case Opcodes.i16x8ExtractLaneU:
      case Opcodes.i16x8ReplaceLane:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            immediate: _readSimdLaneImmediate(
              reader,
              laneCount: 8,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.i32x4ExtractLane:
      case Opcodes.f32x4ExtractLane:
      case Opcodes.i32x4ReplaceLane:
      case Opcodes.f32x4ReplaceLane:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            immediate: _readSimdLaneImmediate(
              reader,
              laneCount: 4,
              opcode: pseudoOpcode,
            ),
          ),
        );
      case Opcodes.i64x2ExtractLane:
      case Opcodes.f64x2ExtractLane:
      case Opcodes.i64x2ReplaceLane:
      case Opcodes.f64x2ReplaceLane:
        instructions.add(
          Instruction(
            opcode: pseudoOpcode,
            immediate: _readSimdLaneImmediate(
              reader,
              laneCount: 2,
              opcode: pseudoOpcode,
            ),
          ),
        );
      default:
        throw UnsupportedError(
          'Unsupported 0xFD sub-opcode: 0x${subOpcode.toRadixString(16)}',
        );
    }
  }

  static MemArg _readSimdMemArg(
    ByteReader reader,
    List<bool> memory64ByIndex, {
    required int maxAlign,
    required int opcode,
  }) {
    final memArg = _readMemArg(reader, memory64ByIndex);
    if (memArg.align > maxAlign) {
      throw FormatException(
        'Invalid SIMD memarg alignment ${memArg.align} for opcode '
        '0x${opcode.toRadixString(16)}.',
      );
    }
    return memArg;
  }

  static int _readSimdLaneImmediate(
    ByteReader reader, {
    required int laneCount,
    required int opcode,
  }) {
    final lane = reader.readByte();
    if (lane < 0 || lane >= laneCount) {
      throw FormatException(
        'Invalid SIMD lane index $lane for opcode 0x${opcode.toRadixString(16)}.',
      );
    }
    return lane;
  }

  static TryTableCatchClause _readTryTableCatchClause(ByteReader reader) {
    final kind = reader.readByte();
    if (kind > 3) {
      throw FormatException(
        'Invalid try_table catch kind: 0x${kind.toRadixString(16)}',
      );
    }
    // The low bit selects catch_ref. Kinds 2 and 3 catch every tag.
    return TryTableCatchClause(
      includeReference: kind.isOdd,
      tagIndex: kind < 2 ? reader.readVarUint32() : null,
      labelDepth: reader.readVarUint32(),
    );
  }

  static GcRefTypeImmediate _readGcRefType(ByteReader reader) {
    final lead = reader.readByte();
    switch (lead) {
      case 0x63:
      case 0x64:
        final nullable = lead == 0x63;
        final heapType = reader.readHeapType();
        return GcRefTypeImmediate(
          nullable: nullable,
          exact: heapType.exact,
          heapType: heapType.value,
        );
      case 0x62:
      case 0x61:
        final nested = reader.readByte();
        return GcRefTypeImmediate(
          nullable: false,
          exact: lead == 0x62,
          heapType: reader.readVarInt33(nested),
        );
      default:
        final heapType = reader.readVarInt33(lead);
        return GcRefTypeImmediate(
          nullable: true,
          exact: false,
          heapType: heapType,
        );
    }
  }

  static MemArg _readMemArg(ByteReader reader, List<bool> memory64ByIndex) {
    final encodedAlign = reader.readVarUint32();
    if ((encodedAlign & ~0x7f) != 0) {
      throw const FormatException('Malformed memop flags.');
    }
    // Multi-memory encodes a memory-index-present flag in bit 6.
    final align = encodedAlign & 0x3f;
    final hasMemoryIndex = (encodedAlign & 0x40) != 0;
    final memoryIndex = hasMemoryIndex ? reader.readVarUint32() : 0;
    final isMemory64 =
        memoryIndex >= 0 &&
        memoryIndex < memory64ByIndex.length &&
        memory64ByIndex[memoryIndex];
    return MemArg(
      align: align,
      isMemory64: isMemory64,
      offset: isMemory64 ? reader.readVarUint64() : reader.readVarUint32(),
      memoryIndex: memoryIndex,
    );
  }

  static ({
    List<WasmValueType> paramTypes,
    List<String> paramSignatures,
    List<WasmValueType> resultTypes,
    List<String> resultSignatures,
  })
  _readBlockTypeInfo(ByteReader reader, List<WasmFunctionType> moduleTypes) {
    final first = reader.readByte();

    if (first == 0x40) {
      return (
        paramTypes: const <WasmValueType>[],
        paramSignatures: const <String>[],
        resultTypes: const <WasmValueType>[],
        resultSignatures: const <String>[],
      );
    }

    if (_isInlineBlockValueType(first)) {
      final inlineType = _readInlineBlockValueTypeWithSignature(reader, first);
      return (
        paramTypes: const <WasmValueType>[],
        paramSignatures: const <String>[],
        resultTypes: List<WasmValueType>.unmodifiable(<WasmValueType>[
          inlineType.type,
        ]),
        resultSignatures: List<String>.unmodifiable(<String>[
          inlineType.signature,
        ]),
      );
    }

    final typeIndex = reader.readVarInt33(first);
    if (typeIndex < 0 || typeIndex >= moduleTypes.length) {
      throw FormatException('Invalid block type index: $typeIndex');
    }
    if (!moduleTypes[typeIndex].isFunctionType) {
      throw FormatException(
        'Block type index is not a function type: $typeIndex',
      );
    }

    final functionType = moduleTypes[typeIndex];
    final resultSignatures =
        functionType.resultTypeSignatures.isNotEmpty ||
            functionType.results.isEmpty
        ? functionType.resultTypeSignatures
        : functionType.results
              .map(_signatureForValueType)
              .toList(growable: false);
    final paramSignatures =
        functionType.paramTypeSignatures.isNotEmpty ||
            functionType.params.isEmpty
        ? functionType.paramTypeSignatures
        : functionType.params
              .map(_signatureForValueType)
              .toList(growable: false);

    return (
      paramTypes: functionType.params,
      paramSignatures: paramSignatures,
      resultTypes: functionType.results,
      resultSignatures: resultSignatures,
    );
  }

  static void _readSelectValueType(
    ByteReader reader,
    List<WasmFunctionType> moduleTypes,
  ) {
    final typeByte = reader.readByte();
    if (typeByte == 0x63 || typeByte == 0x64) {
      final heapType = reader.readHeapType().value;
      if (heapType >= moduleTypes.length) {
        throw FormatException('Invalid select type index: $heapType');
      }
      return;
    }
    if (_isInlineBlockValueType(typeByte)) {
      _readInlineBlockValueTypeWithSignature(reader, typeByte);
      return;
    }
    throw UnsupportedError(
      'Unsupported select type: 0x${typeByte.toRadixString(16)}',
    );
  }

  static bool _isInlineBlockValueType(int value) {
    switch (value) {
      case 0x7f:
      case 0x7e:
      case 0x7d:
      case 0x7c:
      case 0x7b:
      case 0x70:
      case 0x71:
      case 0x72:
      case 0x73:
      case 0x74:
      case 0x6f:
      case 0x6e:
      case 0x6d:
      case 0x6c:
      case 0x6b:
      case 0x6a:
      case 0x69:
      case 0x68:
      case 0x67:
      case 0x66:
      case 0x65:
      case 0x64:
      case 0x63:
      case 0x62:
      case 0x61:
      case 0x60:
        return true;
      default:
        return false;
    }
  }

  static ({WasmValueType type, String signature})
  _readInlineBlockValueTypeWithSignature(ByteReader reader, int first) {
    switch (first) {
      case 0x7f:
        return (type: WasmValueType.i32, signature: '7f');
      case 0x7e:
        return (type: WasmValueType.i64, signature: '7e');
      case 0x7d:
        return (type: WasmValueType.f32, signature: '7d');
      case 0x7c:
        return (type: WasmValueType.f64, signature: '7c');
      case 0x63:
      case 0x64:
        final start = reader.offset - 1;
        reader.readHeapType();
        return (
          type: WasmValueType.i32,
          signature: _bytesToSignature(
            Uint8List.sublistView(reader.bytes, start, reader.offset),
          ),
        );
      case 0x7b:
      case 0x70:
      case 0x71:
      case 0x72:
      case 0x73:
      case 0x74:
      case 0x6f:
      case 0x6e:
      case 0x6d:
      case 0x6c:
      case 0x6b:
      case 0x6a:
      case 0x69:
      case 0x68:
      case 0x67:
      case 0x66:
      case 0x65:
      case 0x62:
      case 0x61:
      case 0x60:
        return (
          type: WasmValueType.i32,
          signature: _bytesToSignature(<int>[first]),
        );
      default:
        throw UnsupportedError(
          'Unsupported inline block type: 0x${first.toRadixString(16)}',
        );
    }
  }

  static String _signatureForValueType(WasmValueType type) {
    return switch (type) {
      WasmValueType.i32 => '7f',
      WasmValueType.i64 => '7e',
      WasmValueType.f32 => '7d',
      WasmValueType.f64 => '7c',
    };
  }

  static String _bytesToSignature(List<int> bytes) {
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write((byte & 0xff).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static Instruction _pureInstruction(int opcode) =>
      _sharedPureInstructions[opcode] ??= Instruction(opcode: opcode);

  // Only share opcodes whose validation and VM paths never mutate Instruction.
  static Instruction _smallImmediateInstruction(int opcode, int immediate) {
    if (immediate < 0 || immediate > _maxSharedSmallImmediate) {
      return Instruction(opcode: opcode, immediate: immediate);
    }
    final key = (opcode << 8) | immediate;
    return _sharedSmallImmediateInstructions[key] ??= Instruction(
      opcode: opcode,
      immediate: immediate,
    );
  }

  static bool _isExceptionHandlingOpcode(int opcode) {
    return switch (opcode) {
      Opcodes.throwTag || Opcodes.throwRef || Opcodes.tryTable => true,
      _ => false,
    };
  }
}
