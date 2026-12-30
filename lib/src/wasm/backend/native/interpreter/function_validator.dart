part of 'validator.dart';

final class _ControlFrame {
  _ControlFrame({
    required this.stackHeight,
    required this.labelSignatures,
    required this.resultSignatures,
    this.elseParameters,
  });

  final int stackHeight;
  final List<String> labelSignatures;
  final List<String> resultSignatures;
  List<String>? elseParameters;
  bool polymorphic = false;

  // Only writes to previously unset references need to be rolled back.
  List<int>? initialized;
}

/// Tracks one operand stack through every instruction, including unreachable
/// code. The block's entry height separates its operands from the parent.
final class _FunctionValidator {
  _FunctionValidator(this.context, WasmFunctionType type, this.body)
    : module = context.module,
      parameterCount = type.params.length,
      locals = [..._functionParamSignatures(type)],
      functionResultSignatures = _functionResultSignatures(type) {
    controlStack.add(
      _ControlFrame(
        stackHeight: 0,
        labelSignatures: functionResultSignatures,
        resultSignatures: functionResultSignatures,
      ),
    );
  }

  final _ValidationContext context;
  final WasmModule module;
  final WasmCodeBody body;
  final int parameterCount;
  final List<String> locals;
  late final slots = <int, int>{};
  final List<String> functionResultSignatures;
  final stack = <String>[];
  final controlStack = <_ControlFrame>[];
  final uninitialized = <int>{};

  DefinedRuntimeFunction compile(int typeIndex) {
    for (final group in body.locals) {
      _validateValueSignatureTypeReference(module, group.signature);
    }
    final instructions = WasmPredecoder.decode(
      body,
      module.types,
      features: module.features,
      memory64ByIndex: context.memory64,
      localSlot: localSlot,
    );
    validate(instructions);
    return DefinedRuntimeFunction(
      type: module.types[typeIndex],
      declaredTypeIndex: typeIndex,
      instructions: instructions,
      localZeroValues: locals.length == parameterCount
          ? const []
          : List.unmodifiable(
              locals.skip(parameterCount).map(WasmValue.defaultForSignature),
            ),
    );
  }

  // Parameters retain their calling convention. Each referenced local gets
  // one dense slot, so even a large declaration costs one entry per group.
  int localSlot(int index) {
    if (index < parameterCount) return index;
    return slots.putIfAbsent(index, () {
      final groups = body.locals;
      final relative = index - parameterCount;
      var lo = 0;
      var hi = groups.length;
      while (lo < hi) {
        final mid = (lo + hi) ~/ 2;
        if (relative < groups[mid].end) {
          hi = mid;
        } else {
          lo = mid + 1;
        }
      }
      if (lo == groups.length) {
        throw FormatException('Validation failed: invalid local index $index.');
      }
      final signature = groups[lo].signature;
      final slot = locals.length;
      if (WasmModule.parseReferenceSignature(signature)?.nullable == false) {
        uninitialized.add(slot);
      }
      locals.add(signature);
      return slot;
    });
  }

  Never mismatch(String reason) =>
      throw FormatException('type mismatch ($reason).');

  bool matches(String value, String expected) =>
      _isValueSignatureSubtype(module, value, expected);

  String popAny(String label) {
    final frame = controlStack.last;
    if (stack.length > frame.stackHeight) return stack.removeLast();
    if (frame.polymorphic) return _stackBottomSignature;
    mismatch('$label stack underflow');
  }

  String popExpected(String expected, String label) {
    final value = popAny(label);
    if (!matches(value, expected)) {
      mismatch('$label expected=$expected actual=$value');
    }
    return value;
  }

  void popTypes(List<String> types, String label, [int? count]) {
    for (var i = (count ?? types.length) - 1; i >= 0; i--) {
      popExpected(types[i], label);
    }
  }

  String popReference(String label) {
    final value = popAny(label);
    if (value != _stackBottomSignature && !_isReferenceValueSignature(value)) {
      mismatch('$label requires a reference');
    }
    return value;
  }

  String reference(int heap, {bool nullable = true, bool exact = false}) =>
      _encodeRefSignature(nullable: nullable, exact: exact, heapType: heap);

  String nonNullable(String value) {
    if (value == _stackBottomSignature) return value;
    final ref = WasmModule.parseReferenceSignature(value)!;
    return ref.nullable
        ? reference(ref.heapType, nullable: false, exact: ref.exact)
        : value;
  }

  String allocated(int type) =>
      reference(type, nullable: false, exact: context.customDescriptors);

  void markPolymorphic() {
    final frame = controlStack.last;
    stack.length = frame.stackHeight;
    frame.polymorphic = true;
  }

  List<String> labelTypes(int depth) {
    _checkIndex(depth, controlStack.length, 'label');
    return controlStack[controlStack.length - 1 - depth].labelSignatures;
  }

  void finish(_ControlFrame frame) {
    popTypes(frame.resultSignatures, 'block result');
    if (stack.length != frame.stackHeight) {
      mismatch('extra operands at block end');
    }
    if (frame.initialized case final indices?) {
      uninitialized.addAll(indices);
      frame.initialized = null;
    }
  }

  void checkResults(List<String> actual, List<String> expected, String label) {
    if (actual.length != expected.length) mismatch('$label result arity');
    for (var i = 0; i < actual.length; i++) {
      if (!matches(actual[i], expected[i])) mismatch('$label result[$i]');
    }
  }

  void enter(Instruction instruction) {
    final params = instruction.blockParameterTypeSignatures!;
    final results = instruction.resultTypeSignatures!;
    final isIf = instruction.opcode == Opcodes.if_;
    if (isIf) popExpected('7f', 'if condition');
    popTypes(params, 'block parameters');
    for (final clause in instruction.tryTableCatches) {
      checkResults(
        [
          if (clause.tagIndex case final tag?) ...tagParamSignatures(tag),
          if (clause.includeReference) reference(HeapType.exn, nullable: false),
        ],
        labelTypes(clause.labelDepth),
        'try_table catch',
      );
    }
    controlStack.add(
      _ControlFrame(
        stackHeight: stack.length,
        labelSignatures: instruction.opcode == Opcodes.loop ? params : results,
        resultSignatures: results,
        elseParameters: isIf ? params : null,
      ),
    );
    stack.addAll(params);
  }

  void branchTable(List<int> depths) {
    popExpected('7f', 'br_table index');
    final arity = labelTypes(depths.last).length;
    // A single stack suffix must be assignable to each target, even when
    // the target types are incomparable, such as structref and arrayref.
    final actual = List<String>.generate(arity, (_) => popAny('br_table'));
    for (final depth in depths) {
      final types = labelTypes(depth);
      if (types.length != arity) mismatch('br_table target arity');
      for (var i = 0; i < arity; i++) {
        if (!matches(actual[i], types[arity - i - 1])) {
          mismatch('br_table operand');
        }
      }
    }
    markPolymorphic();
  }

  void branchWithReference(int depth, String branch, String label) {
    final types = labelTypes(depth);
    if (types.isEmpty ||
        !_isReferenceValueSignature(types.last) ||
        !matches(branch, types.last)) {
      mismatch('$label branch type');
    }
    popTypes(types, label, types.length - 1);
    stack.addAll(types.take(types.length - 1));
  }

  WasmFunctionType typeAt(int index, WasmCompositeTypeKind kind) {
    _checkIndex(index, module.types.length, 'type');
    final type = module.types[index];
    if (type.kind != kind) mismatch('expected ${kind.name} type at $index');
    return type;
  }

  List<String> tagParamSignatures(int index) {
    _checkIndex(index, context.tags.length, 'tag');
    return _functionParamSignatures(context.tags[index]);
  }

  String addressSignatureForMemoryIndex(int index) {
    _checkIndex(index, context.memory64.length, 'memory');
    return context.memory64[index] ? '7e' : '7f';
  }

  String addressSignatureForMemArg(MemArg? memory) =>
      addressSignatureForMemoryIndex(memory!.memoryIndex);

  String copyLengthSignature(String destination, String source) =>
      destination == '7e' && source == '7e' ? '7e' : '7f';

  WasmTableType table(int index) {
    _checkIndex(index, context.tables.length, 'table');
    return context.tables[index];
  }

  String tableIndexSignature(int index) => table(index).isTable64 ? '7e' : '7f';

  String tableElementSignature(int index) => _tableValueSignature(table(index));

  String elementSignature(int index) {
    _checkIndex(index, module.elements.length, 'element segment');
    return module.elements[index].refTypeSignature;
  }

  void dataSegment(int index) {
    if (module.dataCount == null) {
      throw const FormatException('A data_count section is required.');
    }
    _checkIndex(index, module.dataSegments.length, 'data segment');
  }

  void call(Instruction instruction) {
    final index = instruction.immediate!;
    final opcode = instruction.opcode;
    final WasmFunctionType target;
    switch (opcode) {
      case Opcodes.call:
      case Opcodes.returnCall:
        _checkIndex(index, context.functionCount, 'function');
        target = context.functionType(index);
      case Opcodes.callIndirect:
      case Opcodes.returnCallIndirect:
        target = typeAt(index, WasmCompositeTypeKind.function);
        final tableIndex = instruction.secondaryImmediate!;
        if (!_tableAcceptsFunctionReferences(module, table(tableIndex))) {
          mismatch('call_indirect expects a function table');
        }
        popExpected(tableIndexSignature(tableIndex), 'call_indirect index');
      default:
        target = typeAt(index, WasmCompositeTypeKind.function);
        popExpected(reference(index), 'call_ref callee');
    }
    popTypes(_functionParamSignatures(target), 'call argument');
    final results = _functionResultSignatures(target);
    if (opcode == Opcodes.returnCall ||
        opcode == Opcodes.returnCallIndirect ||
        opcode == Opcodes.returnCallRef) {
      checkResults(results, functionResultSignatures, 'tail call');
      markPolymorphic();
    } else {
      stack.addAll(results);
    }
  }

  void struct(Instruction instruction) {
    final opcode = instruction.opcode;
    final index = instruction.immediate!;
    final type = typeAt(index, WasmCompositeTypeKind.struct);
    final descriptor = type.descriptorTypeIndex;
    switch (opcode) {
      case Opcodes.structNew:
      case Opcodes.structNewDefault:
      case Opcodes.structNewDesc:
      case Opcodes.structNewDefaultDesc:
        final withDescriptor =
            opcode == Opcodes.structNewDesc ||
            opcode == Opcodes.structNewDefaultDesc;
        if (withDescriptor != (descriptor != null)) {
          mismatch('struct descriptor');
        }
        if (descriptor != null) {
          popExpected(reference(descriptor, exact: true), 'struct descriptor');
        }
        for (final signature in type.fieldSignatures.reversed) {
          final field = _fieldStackSignature(signature);
          if (opcode == Opcodes.structNew || opcode == Opcodes.structNewDesc) {
            popExpected(field, 'struct.new field');
          } else {
            _requireDefaultable(field);
          }
        }
        stack.add(allocated(index));
      case Opcodes.refGetDesc:
        if (descriptor == null) mismatch('missing descriptor');
        final operand = popExpected(reference(index), 'ref.get_desc');
        final input = WasmModule.parseReferenceSignature(operand);
        final exact =
            input == null ||
            input.heapType == HeapType.none ||
            (input.exact && input.heapType == index);
        stack.add(reference(descriptor, nullable: false, exact: exact));
      default:
        final field = instruction.secondaryImmediate!;
        _checkIndex(field, type.fieldSignatures.length, 'field');
        final storage = WasmModule.parseFieldSignature(
          type.fieldSignatures[field],
        )!;
        final packed = _isPackedStorageSignature(storage.valueSignature);
        final signature = packed ? '7f' : storage.valueSignature;
        if (opcode == Opcodes.structSet) {
          if (storage.mutability == 0) mismatch('immutable field');
          popExpected(signature, 'struct.set value');
          popExpected(reference(index), 'struct.set object');
        } else {
          if (packed != (opcode != Opcodes.structGet)) {
            mismatch('struct field width');
          }
          popExpected(reference(index), 'struct.get object');
          stack.add(signature);
        }
    }
  }

  ({String valueSignature, int mutability}) arrayField(int index) {
    final type = typeAt(index, WasmCompositeTypeKind.array);
    return WasmModule.parseFieldSignature(type.fieldSignatures.single)!;
  }

  void array(Instruction instruction) {
    final opcode = instruction.opcode;
    final index = instruction.immediate!;
    final field = arrayField(index);
    final storage = field.valueSignature;
    final packed = _isPackedStorageSignature(storage);
    final value = packed ? '7f' : storage;
    if (field.mutability == 0 &&
        (opcode == Opcodes.arraySet ||
            opcode == Opcodes.arrayFill ||
            opcode == Opcodes.arrayCopy ||
            opcode == Opcodes.arrayInitData ||
            opcode == Opcodes.arrayInitElem)) {
      throw const FormatException('Validation failed: immutable array.');
    }
    switch (opcode) {
      case Opcodes.arrayNew:
      case Opcodes.arrayNewDefault:
        popExpected('7f', 'array length');
        if (opcode == Opcodes.arrayNew) {
          popExpected(value, 'array initializer');
        } else {
          _requireDefaultable(value);
        }
        stack.add(allocated(index));
      case Opcodes.arrayNewFixed:
        final count = instruction.secondaryImmediate!;
        final frame = controlStack.last;
        final available = stack.length - frame.stackHeight;
        if (count > available && !frame.polymorphic) {
          mismatch('array.new_fixed underflow');
        }
        for (var i = 0; i < count && i < available; i++) {
          popExpected(value, 'array.new_fixed element');
        }
        stack.add(allocated(index));
      case Opcodes.arrayNewData:
      case Opcodes.arrayInitData:
      case Opcodes.arrayNewElem:
      case Opcodes.arrayInitElem:
        final segment = instruction.secondaryImmediate!;
        if (opcode == Opcodes.arrayNewData || opcode == Opcodes.arrayInitData) {
          dataSegment(segment);
          if (!_isNumericOrVectorValueSignature(value)) {
            mismatch('array data field type');
          }
        } else if (!matches(elementSignature(segment), value)) {
          mismatch('array element type');
        }
        popExpected('7f', 'array length');
        popExpected('7f', 'segment offset');
        if (opcode == Opcodes.arrayNewData || opcode == Opcodes.arrayNewElem) {
          stack.add(allocated(index));
        } else {
          popExpected('7f', 'array offset');
          popExpected(reference(index), 'array destination');
        }
      case Opcodes.arrayCopy:
        final source = instruction.secondaryImmediate!;
        if (!matches(arrayField(source).valueSignature, storage)) {
          mismatch('array.copy fields');
        }
        popExpected('7f', 'array.copy length');
        popExpected('7f', 'array.copy source offset');
        popExpected(reference(source), 'array.copy source');
        popExpected('7f', 'array.copy destination offset');
        popExpected(reference(index), 'array.copy destination');
      case Opcodes.arrayFill:
      case Opcodes.arraySet:
        if (opcode == Opcodes.arrayFill) popExpected('7f', 'array.fill length');
        popExpected(value, 'array value');
        popExpected('7f', 'array index');
        popExpected(reference(index), 'array destination');
      default:
        if (packed != (opcode != Opcodes.arrayGet)) {
          mismatch('array element width');
        }
        popExpected('7f', 'array index');
        popExpected(reference(index), 'array source');
        stack.add(value);
    }
  }

  int heapTop(int heap) {
    _validateHeapType(module, heap);
    if (_isFuncLikeHeap(module, heap)) return HeapType.func;
    return switch (heap) {
      HeapType.extern || HeapType.noextern => HeapType.extern,
      HeapType.exn || HeapType.noexn => HeapType.exn,
      _ => HeapType.any,
    };
  }

  void descriptorOperand(GcRefTypeImmediate target) {
    if (target.heapType < 0) {
      mismatch('expected a concrete type with a descriptor');
    }
    final descriptor = module.types[target.heapType].descriptorTypeIndex;
    if (descriptor == null) mismatch('missing descriptor');
    popExpected(reference(descriptor, exact: target.exact), 'descriptor');
  }

  void referenceCast(Instruction instruction) {
    final opcode = instruction.opcode;
    final target = instruction.gcRefType!;
    final top = heapTop(target.heapType);
    if (opcode == Opcodes.refCastDesc || opcode == Opcodes.refCastDescEq) {
      descriptorOperand(target);
    }
    popExpected(reference(top), 'cast operand');
    final test = opcode == Opcodes.refTest || opcode == Opcodes.refTestNullable;
    stack.add(test ? '7f' : _gcRefTypeToSignature(target));
  }

  void branchOnCast(Instruction instruction) {
    final cast = instruction.gcBrOnCast!;
    final opcode = instruction.opcode;
    final source = _gcRefTypeToSignature(cast.sourceType);
    final target = _gcRefTypeToSignature(cast.targetType);
    final sourceTop = heapTop(cast.sourceType.heapType);
    final targetTop = heapTop(cast.targetType.heapType);
    if (sourceTop != targetTop ||
        (!context.customDescriptors && !matches(target, source))) {
      mismatch('br_on_cast source and target');
    }
    if (opcode == Opcodes.brOnCastDescEq ||
        opcode == Opcodes.brOnCastDescEqFail) {
      descriptorOperand(cast.targetType);
    }
    popExpected(source, 'br_on_cast operand');
    final failure = cast.targetType.nullable ? nonNullable(source) : source;
    final onFail =
        opcode == Opcodes.brOnCastFail || opcode == Opcodes.brOnCastDescEqFail;
    branchWithReference(cast.depth, onFail ? failure : target, 'br_on_cast');
    stack.add(onFail ? target : failure);
  }

  void unary(String input, String output, String label) {
    popExpected(input, label);
    stack.add(output);
  }

  void binary(String input, String output, String label) {
    popExpected(input, '$label rhs');
    popExpected(input, '$label lhs');
    stack.add(output);
  }

  void validate(List<Instruction> instructions) {
    for (final instruction in instructions) {
      final opcode = instruction.opcode;
      if (instruction.memArg != null) _validateMemArgAlignment(instruction);
      if (Opcodes.isAtomicMemory(opcode)) {
        final address = addressSignatureForMemArg(instruction.memArg);
        if (opcode == Opcodes.memoryAtomicNotify) {
          popExpected('7f', 'atomic.notify count');
          popExpected(address, 'atomic.notify address');
          stack.add('7f');
        } else if (opcode < Opcodes.i32AtomicLoad) {
          popExpected('7e', 'atomic.wait timeout');
          popExpected(
            opcode == Opcodes.memoryAtomicWait64 ? '7e' : '7f',
            'atomic.wait expected',
          );
          popExpected(address, 'atomic.wait address');
          stack.add('7f');
        } else {
          final lane = Opcodes.atomicLane(opcode);
          final value = lane == 1 || lane >= 4 ? '7e' : '7f';
          if (opcode >= Opcodes.i32AtomicRmwCmpxchg) {
            popExpected(value, 'atomic.cmpxchg replacement');
          }
          if (opcode >= Opcodes.i32AtomicStore) {
            popExpected(value, 'atomic value');
          }
          popExpected(address, 'atomic address');
          if (opcode < Opcodes.i32AtomicStore ||
              opcode >= Opcodes.i32AtomicRmwAdd) {
            stack.add(value);
          }
        }
        continue;
      }
      switch (instruction.opcode) {
        case Opcodes.block:
        case Opcodes.loop:
        case Opcodes.if_:
        case Opcodes.tryTable:
          enter(instruction);
        case Opcodes.else_:
          final frame = controlStack.last;
          finish(frame);
          stack.addAll(frame.elseParameters!);
          frame.elseParameters = null;
          frame.polymorphic = false;
        case Opcodes.end:
          final frame = controlStack.last;
          finish(frame);
          if (frame.elseParameters case final params?) {
            checkResults(params, frame.resultSignatures, 'implicit else');
          }
          controlStack.removeLast();
          if (controlStack.isEmpty) return;
          stack.addAll(frame.resultSignatures);
        case Opcodes.unreachable:
          markPolymorphic();
        case Opcodes.br:
          popTypes(labelTypes(instruction.immediate!), 'br');
          markPolymorphic();
        case Opcodes.brIf:
          final types = labelTypes(instruction.immediate!);
          popExpected('7f', 'br_if condition');
          popTypes(types, 'br_if operand');
          stack.addAll(types);
        case Opcodes.brTable:
          branchTable(instruction.tableDepths!);
        case Opcodes.brOnNull:
          final types = labelTypes(instruction.immediate!);
          final operand = popReference('br_on_null');
          popTypes(types, 'br_on_null');
          stack.addAll(types);
          stack.add(nonNullable(operand));
        case Opcodes.brOnNonNull:
          final operand = popReference('br_on_non_null');
          branchWithReference(
            instruction.immediate!,
            nonNullable(operand),
            'br_on_non_null',
          );
        case Opcodes.brOnCast:
        case Opcodes.brOnCastFail:
        case Opcodes.brOnCastDescEq:
        case Opcodes.brOnCastDescEqFail:
          branchOnCast(instruction);
        case Opcodes.return_:
          popTypes(functionResultSignatures, 'return');
          markPolymorphic();
        case Opcodes.throwTag:
          popTypes(tagParamSignatures(instruction.immediate!), 'throw');
          markPolymorphic();
        case Opcodes.throwRef:
          popExpected('69', 'throw_ref');
          markPolymorphic();
        case Opcodes.call:
        case Opcodes.callRef:
        case Opcodes.callIndirect:
        case Opcodes.returnCall:
        case Opcodes.returnCallRef:
        case Opcodes.returnCallIndirect:
          call(instruction);
        case Opcodes.localGet:
        case Opcodes.localSet:
        case Opcodes.localTee:
          final local = instruction.immediate!;
          if (opcode == Opcodes.localGet) {
            if (uninitialized.contains(local)) {
              throw const FormatException(
                'Validation failed: uninitialized local.',
              );
            }
          } else {
            popExpected(locals[local], 'local value');
            if (uninitialized.remove(local)) {
              (controlStack.last.initialized ??= []).add(local);
            }
          }
          if (opcode != Opcodes.localSet) stack.add(locals[local]);
        case Opcodes.globalGet:
        case Opcodes.globalSet:
          final global = instruction.immediate!;
          _checkIndex(global, context.globals.length, 'global');
          final type = context.globals[global];
          if (opcode == Opcodes.globalSet) {
            if (!type.mutable) mismatch('global.set requires mutable global');
            popExpected(type.valueTypeSignature, 'global.set value');
          } else {
            stack.add(type.valueTypeSignature);
          }
        case Opcodes.structGet:
        case Opcodes.structGetS:
        case Opcodes.structGetU:
        case Opcodes.structSet:
        case Opcodes.structNew:
        case Opcodes.structNewDefault:
        case Opcodes.structNewDesc:
        case Opcodes.structNewDefaultDesc:
        case Opcodes.refGetDesc:
          struct(instruction);
        case Opcodes.arrayNew:
        case Opcodes.arrayNewDefault:
        case Opcodes.arrayNewFixed:
        case Opcodes.arrayNewData:
        case Opcodes.arrayNewElem:
        case Opcodes.arrayInitData:
        case Opcodes.arrayInitElem:
        case Opcodes.arrayGet:
        case Opcodes.arrayGetS:
        case Opcodes.arrayGetU:
        case Opcodes.arraySet:
        case Opcodes.arrayCopy:
        case Opcodes.arrayFill:
          array(instruction);
        case Opcodes.arrayLen:
          unary('6a', '7f', 'array.len');
        case Opcodes.refNull:
          _validateHeapType(module, instruction.gcRefType!.heapType);
          stack.add(_gcRefTypeToSignature(instruction.gcRefType!));
        case Opcodes.refFunc:
          final index = instruction.immediate!;
          _checkIndex(index, context.functionCount, 'function');
          if (!context.declaredFunctions.contains(index)) {
            throw const FormatException(
              'Validation failed: undeclared function reference.',
            );
          }
          stack.add(context.functionReference(index));
        case Opcodes.refIsNull:
          popReference('ref.is_null');
          stack.add('7f');
        case Opcodes.refEq:
          binary('6d', '7f', 'ref.eq');
        case Opcodes.refI31:
          unary('7f', '646c', 'ref.i31');
        case Opcodes.i31GetS:
        case Opcodes.i31GetU:
          unary('6c', '7f', 'i31.get');
        case Opcodes.refAsNonNull:
          stack.add(nonNullable(popReference('ref.as_non_null')));
        case Opcodes.refCast:
        case Opcodes.refCastNullable:
        case Opcodes.refTest:
        case Opcodes.refTestNullable:
        case Opcodes.refCastDesc:
        case Opcodes.refCastDescEq:
          referenceCast(instruction);
        case Opcodes.anyConvertExtern:
        case Opcodes.externConvertAny:
          final toAny = opcode == Opcodes.anyConvertExtern;
          final input = popExpected(toAny ? '6f' : '6e', 'extern conversion');
          final ref = WasmModule.parseReferenceSignature(input);
          stack.add(
            reference(
              toAny ? HeapType.any : HeapType.extern,
              nullable: ref?.nullable ?? false,
            ),
          );
        case Opcodes.drop:
          popAny('drop');
        case Opcodes.selectT:
          final signature = instruction.resultTypeSignatures!.single;
          popExpected('7f', 'select condition');
          binary(signature, signature, 'select');
        case Opcodes.select:
          popExpected('7f', 'select condition');
          final rhs = popAny('select rhs');
          final lhs = popAny('select lhs');
          final result = rhs == _stackBottomSignature ? lhs : rhs;
          if (result != _stackBottomSignature &&
              (!matches(lhs, rhs) ||
                  !_isNumericOrVectorValueSignature(result))) {
            mismatch(
              'untyped select requires matching numeric or vector operands',
            );
          }
          stack.add(result);
        case Opcodes.i64Add128:
        case Opcodes.i64Sub128:
        case Opcodes.i64MulWideS:
        case Opcodes.i64MulWideU:
          final count =
              opcode == Opcodes.i64Add128 || opcode == Opcodes.i64Sub128
              ? 4
              : 2;
          for (var i = 0; i < count; i++) {
            popExpected('7e', 'wide arithmetic');
          }
          stack
            ..add('7e')
            ..add('7e');

        case Opcodes.i32Const:
          stack.add('7f');
        case Opcodes.i64Const:
          stack.add('7e');
        case Opcodes.f32Const:
          stack.add('7d');
        case Opcodes.f64Const:
          stack.add('7c');
        case Opcodes.v128Const:
          stack.add('7b');

        case Opcodes.v128Load:
        case Opcodes.v128Load8x8S:
        case Opcodes.v128Load8x8U:
        case Opcodes.v128Load16x4S:
        case Opcodes.v128Load16x4U:
        case Opcodes.v128Load32x2S:
        case Opcodes.v128Load32x2U:
        case Opcodes.v128Load8Splat:
        case Opcodes.v128Load16Splat:
        case Opcodes.v128Load32Splat:
        case Opcodes.v128Load64Splat:
        case Opcodes.v128Load32Zero:
        case Opcodes.v128Load64Zero:
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'v128.load',
          );
          stack.add('7b');

        case Opcodes.v128Load8Lane:
        case Opcodes.v128Load16Lane:
        case Opcodes.v128Load32Lane:
        case Opcodes.v128Load64Lane:
          popExpected('7b', 'v128.load_lane vector');
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'v128.load_lane address',
          );
          stack.add('7b');

        case Opcodes.i32Load:
        case Opcodes.i32Load8S:
        case Opcodes.i32Load8U:
        case Opcodes.i32Load16S:
        case Opcodes.i32Load16U:
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'i32.load',
          );
          stack.add('7f');
        case Opcodes.i64Load:
        case Opcodes.i64Load8S:
        case Opcodes.i64Load8U:
        case Opcodes.i64Load16S:
        case Opcodes.i64Load16U:
        case Opcodes.i64Load32S:
        case Opcodes.i64Load32U:
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'i64.load',
          );
          stack.add('7e');
        case Opcodes.f32Load:
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'f32.load',
          );
          stack.add('7d');
        case Opcodes.f64Load:
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'f64.load',
          );
          stack.add('7c');

        case Opcodes.i32Store:
        case Opcodes.i32Store8:
        case Opcodes.i32Store16:
          popExpected('7f', 'i32.store value');
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'i32.store address',
          );
        case Opcodes.i64Store:
        case Opcodes.i64Store8:
        case Opcodes.i64Store16:
        case Opcodes.i64Store32:
          popExpected('7e', 'i64.store value');
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'i64.store address',
          );
        case Opcodes.f32Store:
          popExpected('7d', 'f32.store value');
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'f32.store address',
          );
        case Opcodes.f64Store:
          popExpected('7c', 'f64.store value');
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'f64.store address',
          );
        case Opcodes.v128Store:
          popExpected('7b', 'v128.store value');
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'v128.store address',
          );
        case Opcodes.v128Store8Lane:
        case Opcodes.v128Store16Lane:
        case Opcodes.v128Store32Lane:
        case Opcodes.v128Store64Lane:
          popExpected('7b', 'v128.store_lane value');
          popExpected(
            addressSignatureForMemArg(instruction.memArg),
            'v128.store_lane address',
          );

        case Opcodes.memorySize:
          stack.add(addressSignatureForMemoryIndex(instruction.immediate!));
        case Opcodes.memoryGrow:
          final address = addressSignatureForMemoryIndex(
            instruction.immediate!,
          );
          popExpected(address, 'memory.grow delta');
          stack.add(address);
        case Opcodes.memoryInit:
          dataSegment(instruction.immediate!);
          final memoryIndex = instruction.secondaryImmediate!;
          popExpected('7f', 'memory.init length');
          popExpected('7f', 'memory.init source offset');
          popExpected(
            addressSignatureForMemoryIndex(memoryIndex),
            'memory.init destination offset',
          );
        case Opcodes.dataDrop:
          dataSegment(instruction.immediate!);
        case Opcodes.memoryCopy:
          final destinationMemoryIndex = instruction.immediate!;
          final sourceMemoryIndex = instruction.secondaryImmediate!;
          final destinationAddressSignature = addressSignatureForMemoryIndex(
            destinationMemoryIndex,
          );
          final sourceAddressSignature = addressSignatureForMemoryIndex(
            sourceMemoryIndex,
          );
          popExpected(
            copyLengthSignature(
              destinationAddressSignature,
              sourceAddressSignature,
            ),
            'memory.copy length',
          );
          popExpected(sourceAddressSignature, 'memory.copy source offset');
          popExpected(
            destinationAddressSignature,
            'memory.copy destination offset',
          );
        case Opcodes.memoryFill:
          final memoryIndex = instruction.immediate!;
          final addressSignature = addressSignatureForMemoryIndex(memoryIndex);
          popExpected(addressSignature, 'memory.fill length');
          popExpected('7f', 'memory.fill value');
          popExpected(addressSignature, 'memory.fill destination offset');
        case Opcodes.tableGet:
          final tableIndex = instruction.immediate!;
          popExpected(tableIndexSignature(tableIndex), 'table.get index');
          stack.add(tableElementSignature(tableIndex));
        case Opcodes.tableSet:
          final tableIndex = instruction.immediate!;
          popExpected(tableElementSignature(tableIndex), 'table.set value');
          popExpected(tableIndexSignature(tableIndex), 'table.set index');
        case Opcodes.tableInit:
          final elementIndex = instruction.immediate!;
          final tableIndex = instruction.secondaryImmediate!;
          popExpected('7f', 'table.init length');
          popExpected('7f', 'table.init source offset');
          popExpected(
            tableIndexSignature(tableIndex),
            'table.init destination offset',
          );
          if (!matches(
            elementSignature(elementIndex),
            tableElementSignature(tableIndex),
          )) {
            mismatch('table.init element/table type mismatch');
          }
        case Opcodes.elemDrop:
          elementSignature(instruction.immediate!);
        case Opcodes.tableCopy:
          final destinationTableIndex = instruction.immediate!;
          final sourceTableIndex = instruction.secondaryImmediate!;
          final destinationIndexSignature = tableIndexSignature(
            destinationTableIndex,
          );
          final sourceIndexSignature = tableIndexSignature(sourceTableIndex);
          if (!_isValueSignatureSubtype(
            module,
            tableElementSignature(sourceTableIndex),
            tableElementSignature(destinationTableIndex),
          )) {
            mismatch('table.copy table type mismatch');
          }
          popExpected(
            copyLengthSignature(
              destinationIndexSignature,
              sourceIndexSignature,
            ),
            'table.copy length',
          );
          popExpected(sourceIndexSignature, 'table.copy source offset');
          popExpected(
            destinationIndexSignature,
            'table.copy destination offset',
          );
        case Opcodes.tableGrow:
          final tableIndex = instruction.immediate!;
          final indexSignature = tableIndexSignature(tableIndex);
          popExpected(indexSignature, 'table.grow delta');
          popExpected(tableElementSignature(tableIndex), 'table.grow value');
          stack.add(indexSignature);
        case Opcodes.tableSize:
          final tableIndex = instruction.immediate!;
          stack.add(tableIndexSignature(tableIndex));
        case Opcodes.tableFill:
          final tableIndex = instruction.immediate!;
          final indexSignature = tableIndexSignature(tableIndex);
          popExpected(indexSignature, 'table.fill length');
          popExpected(tableElementSignature(tableIndex), 'table.fill value');
          popExpected(indexSignature, 'table.fill destination offset');

        case Opcodes.i32Eqz:
          unary('7f', '7f', 'i32.eqz');
        case Opcodes.i64Eqz:
          unary('7e', '7f', 'i64.eqz');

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
          binary('7f', '7f', 'i32.compare');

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
          binary('7e', '7f', 'i64.compare');

        case Opcodes.f32Eq:
        case Opcodes.f32Ne:
        case Opcodes.f32Lt:
        case Opcodes.f32Gt:
        case Opcodes.f32Le:
        case Opcodes.f32Ge:
          binary('7d', '7f', 'f32.compare');

        case Opcodes.f64Eq:
        case Opcodes.f64Ne:
        case Opcodes.f64Lt:
        case Opcodes.f64Gt:
        case Opcodes.f64Le:
        case Opcodes.f64Ge:
          binary('7c', '7f', 'f64.compare');

        case Opcodes.i32Clz:
        case Opcodes.i32Ctz:
        case Opcodes.i32Popcnt:
        case Opcodes.i32Extend8S:
        case Opcodes.i32Extend16S:
          unary('7f', '7f', 'i32.unary');

        case Opcodes.i64Clz:
        case Opcodes.i64Ctz:
        case Opcodes.i64Popcnt:
        case Opcodes.i64Extend8S:
        case Opcodes.i64Extend16S:
        case Opcodes.i64Extend32S:
          unary('7e', '7e', 'i64.unary');

        case Opcodes.f32Abs:
        case Opcodes.f32Neg:
        case Opcodes.f32Ceil:
        case Opcodes.f32Floor:
        case Opcodes.f32Trunc:
        case Opcodes.f32Nearest:
        case Opcodes.f32Sqrt:
          unary('7d', '7d', 'f32.unary');

        case Opcodes.f64Abs:
        case Opcodes.f64Neg:
        case Opcodes.f64Ceil:
        case Opcodes.f64Floor:
        case Opcodes.f64Trunc:
        case Opcodes.f64Nearest:
        case Opcodes.f64Sqrt:
          unary('7c', '7c', 'f64.unary');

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
          binary('7f', '7f', 'i32.binary');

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
          binary('7e', '7e', 'i64.binary');

        case Opcodes.f32Add:
        case Opcodes.f32Sub:
        case Opcodes.f32Mul:
        case Opcodes.f32Div:
        case Opcodes.f32Min:
        case Opcodes.f32Max:
        case Opcodes.f32CopySign:
          binary('7d', '7d', 'f32.binary');

        case Opcodes.f64Add:
        case Opcodes.f64Sub:
        case Opcodes.f64Mul:
        case Opcodes.f64Div:
        case Opcodes.f64Min:
        case Opcodes.f64Max:
        case Opcodes.f64CopySign:
          binary('7c', '7c', 'f64.binary');

        case Opcodes.i32WrapI64:
          unary('7e', '7f', 'i32.wrap_i64');
        case Opcodes.i32TruncF32S:
        case Opcodes.i32TruncF32U:
        case Opcodes.i32TruncSatF32S:
        case Opcodes.i32TruncSatF32U:
          unary('7d', '7f', 'i32.trunc_f32');
        case Opcodes.i32TruncF64S:
        case Opcodes.i32TruncF64U:
        case Opcodes.i32TruncSatF64S:
        case Opcodes.i32TruncSatF64U:
          unary('7c', '7f', 'i32.trunc_f64');
        case Opcodes.i64ExtendI32S:
        case Opcodes.i64ExtendI32U:
          unary('7f', '7e', 'i64.extend_i32');
        case Opcodes.i64TruncF32S:
        case Opcodes.i64TruncF32U:
        case Opcodes.i64TruncSatF32S:
        case Opcodes.i64TruncSatF32U:
          unary('7d', '7e', 'i64.trunc_f32');
        case Opcodes.i64TruncF64S:
        case Opcodes.i64TruncF64U:
        case Opcodes.i64TruncSatF64S:
        case Opcodes.i64TruncSatF64U:
          unary('7c', '7e', 'i64.trunc_f64');
        case Opcodes.f32ConvertI32S:
        case Opcodes.f32ConvertI32U:
          unary('7f', '7d', 'f32.convert_i32');
        case Opcodes.f32ConvertI64S:
        case Opcodes.f32ConvertI64U:
          unary('7e', '7d', 'f32.convert_i64');
        case Opcodes.f32DemoteF64:
          unary('7c', '7d', 'f32.demote_f64');
        case Opcodes.f64ConvertI32S:
        case Opcodes.f64ConvertI32U:
          unary('7f', '7c', 'f64.convert_i32');
        case Opcodes.f64ConvertI64S:
        case Opcodes.f64ConvertI64U:
          unary('7e', '7c', 'f64.convert_i64');
        case Opcodes.f64PromoteF32:
          unary('7d', '7c', 'f64.promote_f32');
        case Opcodes.i32ReinterpretF32:
          unary('7d', '7f', 'i32.reinterpret_f32');
        case Opcodes.i64ReinterpretF64:
          unary('7c', '7e', 'i64.reinterpret_f64');
        case Opcodes.f32ReinterpretI32:
          unary('7f', '7d', 'f32.reinterpret_i32');
        case Opcodes.f64ReinterpretI64:
          unary('7e', '7c', 'f64.reinterpret_i64');

        case Opcodes.i8x16Splat:
        case Opcodes.i16x8Splat:
        case Opcodes.i32x4Splat:
          unary('7f', '7b', 'v128.splat');
        case Opcodes.i64x2Splat:
          unary('7e', '7b', 'v128.splat');
        case Opcodes.f32x4Splat:
          unary('7d', '7b', 'v128.splat');
        case Opcodes.f64x2Splat:
          unary('7c', '7b', 'v128.splat');
        case Opcodes.f32x4DemoteF64x2Zero:
        case Opcodes.f64x2PromoteLowF32x4:
          unary('7b', '7b', 'v128.convert');
        case Opcodes.i8x16Shuffle:
          binary('7b', '7b', 'i8x16.shuffle');
        case Opcodes.i8x16Swizzle:
          binary('7b', '7b', 'i8x16.swizzle');
        case Opcodes.i8x16ExtractLaneS:
        case Opcodes.i8x16ExtractLaneU:
        case Opcodes.i16x8ExtractLaneS:
        case Opcodes.i16x8ExtractLaneU:
        case Opcodes.i32x4ExtractLane:
          unary('7b', '7f', 'v128.extract_lane');
        case Opcodes.i64x2ExtractLane:
          unary('7b', '7e', 'v128.extract_lane');
        case Opcodes.f32x4ExtractLane:
          unary('7b', '7d', 'v128.extract_lane');
        case Opcodes.f64x2ExtractLane:
          unary('7b', '7c', 'v128.extract_lane');
        case Opcodes.i8x16ReplaceLane:
        case Opcodes.i16x8ReplaceLane:
        case Opcodes.i32x4ReplaceLane:
          popExpected('7f', 'v128.replace_lane value');
          popExpected('7b', 'v128.replace_lane vector');
          stack.add('7b');
        case Opcodes.i64x2ReplaceLane:
          popExpected('7e', 'i64x2.replace_lane value');
          popExpected('7b', 'i64x2.replace_lane vector');
          stack.add('7b');
        case Opcodes.f32x4ReplaceLane:
          popExpected('7d', 'f32x4.replace_lane value');
          popExpected('7b', 'f32x4.replace_lane vector');
          stack.add('7b');
        case Opcodes.f64x2ReplaceLane:
          popExpected('7c', 'f64x2.replace_lane value');
          popExpected('7b', 'f64x2.replace_lane vector');
          stack.add('7b');
        case Opcodes.i8x16AllTrue:
        case Opcodes.i16x8AllTrue:
        case Opcodes.i32x4AllTrue:
        case Opcodes.i64x2AllTrue:
        case Opcodes.i8x16Bitmask:
        case Opcodes.i16x8Bitmask:
        case Opcodes.i32x4Bitmask:
        case Opcodes.i64x2Bitmask:
          unary('7b', '7f', 'v128.all_true');
        case Opcodes.v128Not:
          unary('7b', '7b', 'v128.not');
        case Opcodes.i8x16Abs:
        case Opcodes.i8x16Neg:
        case Opcodes.i8x16Popcnt:
        case Opcodes.i16x8Abs:
        case Opcodes.i16x8Neg:
        case Opcodes.i32x4ExtendLowI16x8S:
        case Opcodes.i32x4ExtendHighI16x8S:
        case Opcodes.i32x4ExtendLowI16x8U:
        case Opcodes.i32x4ExtendHighI16x8U:
        case Opcodes.i16x8ExtendLowI8x16S:
        case Opcodes.i16x8ExtendHighI8x16S:
        case Opcodes.i16x8ExtendHighI8x16U:
        case Opcodes.i16x8ExtendLowI8x16U:
        case Opcodes.i16x8ExtAddPairwiseI8x16S:
        case Opcodes.i16x8ExtAddPairwiseI8x16U:
        case Opcodes.i32x4Abs:
        case Opcodes.i32x4Neg:
        case Opcodes.i32x4ExtAddPairwiseI16x8S:
        case Opcodes.i32x4ExtAddPairwiseI16x8U:
        case Opcodes.i64x2Abs:
        case Opcodes.i64x2Neg:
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
        case Opcodes.f64x2Ceil:
        case Opcodes.f64x2Floor:
        case Opcodes.f64x2Trunc:
        case Opcodes.f64x2Nearest:
        case Opcodes.f64x2Abs:
        case Opcodes.f64x2Neg:
        case Opcodes.f64x2Sqrt:
        case Opcodes.f32x4ConvertI32x4S:
        case Opcodes.f32x4ConvertI32x4U:
        case Opcodes.f64x2ConvertLowI32x4S:
        case Opcodes.f64x2ConvertLowI32x4U:
        case Opcodes.i32x4TruncSatF32x4S:
        case Opcodes.i32x4TruncSatF32x4U:
        case Opcodes.i32x4TruncSatF64x2SZero:
        case Opcodes.i32x4TruncSatF64x2UZero:
        case Opcodes.i32x4RelaxedTruncF32x4S:
        case Opcodes.i32x4RelaxedTruncF32x4U:
        case Opcodes.i32x4RelaxedTruncF64x2SZero:
        case Opcodes.i32x4RelaxedTruncF64x2UZero:
          unary('7b', '7b', 'v128.unary');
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
          binary('7b', '7b', 'v128.eq');
        case Opcodes.v128And:
        case Opcodes.v128Andnot:
        case Opcodes.v128Or:
        case Opcodes.v128Xor:
        case Opcodes.i8x16Add:
        case Opcodes.i16x8NarrowI32x4S:
        case Opcodes.i16x8NarrowI32x4U:
        case Opcodes.i8x16NarrowI16x8S:
        case Opcodes.i8x16NarrowI16x8U:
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
        case Opcodes.i64x2Add:
        case Opcodes.i64x2Sub:
        case Opcodes.i64x2Mul:
        case Opcodes.i64x2ExtmulLowI32x4S:
        case Opcodes.i64x2ExtmulHighI32x4S:
        case Opcodes.i64x2ExtmulLowI32x4U:
        case Opcodes.i64x2ExtmulHighI32x4U:
        case Opcodes.f32x4Add:
        case Opcodes.f32x4Sub:
        case Opcodes.f32x4Mul:
        case Opcodes.f32x4Div:
        case Opcodes.f32x4Min:
        case Opcodes.f32x4Max:
        case Opcodes.f32x4Pmin:
        case Opcodes.f32x4Pmax:
        case Opcodes.f32x4RelaxedMin:
        case Opcodes.f32x4RelaxedMax:
        case Opcodes.f64x2Add:
        case Opcodes.f64x2Sub:
        case Opcodes.f64x2Mul:
        case Opcodes.f64x2Div:
        case Opcodes.f64x2Min:
        case Opcodes.f64x2Max:
        case Opcodes.f64x2Pmin:
        case Opcodes.f64x2Pmax:
        case Opcodes.f64x2RelaxedMin:
        case Opcodes.f64x2RelaxedMax:
        case Opcodes.i8x16RelaxedSwizzle:
        case Opcodes.i16x8RelaxedQ15mulrS:
        case Opcodes.i16x8RelaxedDotI8x16I7x16S:
          binary('7b', '7b', 'v128.binary');
        case Opcodes.i8x16Shl:
        case Opcodes.i8x16ShrS:
        case Opcodes.i8x16ShrU:
        case Opcodes.i16x8Shl:
        case Opcodes.i16x8ShrS:
        case Opcodes.i16x8ShrU:
        case Opcodes.i32x4Shl:
        case Opcodes.i32x4ShrS:
        case Opcodes.i32x4ShrU:
        case Opcodes.i64x2Shl:
        case Opcodes.i64x2ShrS:
        case Opcodes.i64x2ShrU:
          popExpected('7f', 'v128.shift amount');
          popExpected('7b', 'v128.shift input');
          stack.add('7b');
        case Opcodes.v128Bitselect:
        case Opcodes.i8x16RelaxedLaneselect:
        case Opcodes.i16x8RelaxedLaneselect:
        case Opcodes.i32x4RelaxedLaneselect:
        case Opcodes.i64x2RelaxedLaneselect:
        case Opcodes.f32x4RelaxedMadd:
        case Opcodes.f32x4RelaxedNmadd:
        case Opcodes.f64x2RelaxedMadd:
        case Opcodes.f64x2RelaxedNmadd:
        case Opcodes.i32x4RelaxedDotI8x16I7x16AddS:
          popExpected('7b', 'v128.bitselect mask');
          popExpected('7b', 'v128.bitselect rhs');
          popExpected('7b', 'v128.bitselect lhs');
          stack.add('7b');
        case Opcodes.v128AnyTrue:
          unary('7b', '7f', 'v128.any_true');

        case Opcodes.atomicFence:
        case Opcodes.nop:
          break;

        default:
          throw FormatException(
            'Unknown instruction 0x${opcode.toRadixString(16)}.',
          );
      }
    }
    mismatch('function ended without final end');
  }
}
