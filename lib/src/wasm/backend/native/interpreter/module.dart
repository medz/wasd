// ignore_for_file: public_member_api_docs

import 'dart:typed_data';

import 'byte_reader.dart';
import '../../../features.dart';
import '../../../limits.dart';
import 'opcode.dart';

part 'type_relation.dart';

enum WasmValueType { i32, i64, f32, f64 }

enum WasmRefType { funcref, externref }

enum WasmElementMode { active, passive, declarative }

enum WasmCompositeTypeKind { function, struct, array }

// References and vectors occupy a single tagged slot. Their signature keeps
// the complete type for validation, linking and zero initialization.
WasmValueType storageType(int lead) => switch (lead) {
  0x7e => WasmValueType.i64,
  0x7d => WasmValueType.f32,
  0x7c => WasmValueType.f64,
  _ => WasmValueType.i32,
};

abstract final class WasmImportKind {
  static const int function = 0x00;
  static const int table = 0x01;
  static const int memory = 0x02;
  static const int global = 0x03;
  static const int tag = 0x04;
  static const int exactFunction = 0x20;
}

abstract final class WasmExportKind {
  static const int function = 0x00;
  static const int table = 0x01;
  static const int memory = 0x02;
  static const int global = 0x03;
  static const int tag = 0x04;
}

final class WasmFunctionType {
  const WasmFunctionType({
    required this.params,
    required this.results,
    required this.kind,
    this.paramTypeSignatures = const <String>[],
    this.resultTypeSignatures = const <String>[],
    this.fieldSignatures = const <String>[],
    this.superTypeIndices = const <int>[],
    this.descriptorTypeIndex,
    this.describesTypeIndex,
    this.recGroupSize = 1,
    this.recGroupPosition = 0,
    this.declaresSubtype = false,
    this.subtypeFinal = false,
  });

  const WasmFunctionType.nonFunction({
    required this.kind,
    required this.fieldSignatures,
    this.superTypeIndices = const <int>[],
    this.descriptorTypeIndex,
    this.describesTypeIndex,
    this.recGroupSize = 1,
    this.recGroupPosition = 0,
    this.declaresSubtype = false,
    this.subtypeFinal = false,
  }) : params = const <WasmValueType>[],
       results = const <WasmValueType>[],
       paramTypeSignatures = const <String>[],
       resultTypeSignatures = const <String>[];

  final List<WasmValueType> params;
  final List<WasmValueType> results;
  final WasmCompositeTypeKind kind;
  final List<String> paramTypeSignatures;
  final List<String> resultTypeSignatures;
  final List<String> fieldSignatures;
  final List<int> superTypeIndices;
  final int? descriptorTypeIndex;
  final int? describesTypeIndex;
  bool get isFunctionType => kind == WasmCompositeTypeKind.function;
  final int recGroupSize;
  final int recGroupPosition;
  final bool declaresSubtype;
  final bool subtypeFinal;
}

final class WasmMemoryType {
  const WasmMemoryType({
    required this.minPages,
    this.maxPages,
    this.shared = false,
    this.isMemory64 = false,
    this.pageSizeLog2 = 16,
  });

  final int minPages;
  final int? maxPages;
  final bool shared;
  final bool isMemory64;
  final int pageSizeLog2;
}

final class WasmTableType {
  const WasmTableType({
    required this.refType,
    required this.min,
    this.max,
    this.isTable64 = false,
    this.refTypeSignature,
    this.initExpr,
  });

  final WasmRefType refType;
  final int min;
  final int? max;
  final bool isTable64;
  final String? refTypeSignature;
  final Uint8List? initExpr;
}

final class WasmGlobalType {
  const WasmGlobalType({
    required this.valueType,
    required this.mutable,
    required this.valueTypeSignature,
  });

  final WasmValueType valueType;
  final bool mutable;
  final String valueTypeSignature;
}

final class WasmTagType {
  const WasmTagType({required this.attribute, required this.typeIndex});

  final int attribute;
  final int typeIndex;
}

final class WasmImport {
  const WasmImport({
    required this.module,
    required this.name,
    required this.kind,
    this.functionTypeIndex,
    this.tableType,
    this.memoryType,
    this.globalType,
    this.tagType,
  });

  final String module;
  final String name;
  final int kind;
  final int? functionTypeIndex;
  bool get isExactFunction => kind == WasmImportKind.exactFunction;
  final WasmTableType? tableType;
  final WasmMemoryType? memoryType;
  final WasmGlobalType? globalType;
  final WasmTagType? tagType;

  (String, String) get key => (module, name);
}

/// A run of locals with the same value type. The exclusive end is relative
/// to the first local after the parameters. Empty runs still carry a type.
final class WasmLocalDecl {
  const WasmLocalDecl(this.end, this.signature);

  final int end;
  final String signature;
}

final class WasmCodeBody {
  const WasmCodeBody({
    required this.locals,
    required this.instructions,
    this.instructionStartOffset = 0,
  });

  final List<WasmLocalDecl> locals;
  final Uint8List instructions;
  final int instructionStartOffset;
}

final class WasmGlobalDef {
  const WasmGlobalDef({required this.type, required this.initExpr});

  final WasmGlobalType type;
  final Uint8List initExpr;
}

final class WasmExport {
  const WasmExport({
    required this.name,
    required this.kind,
    required this.index,
  });

  final String name;
  final int kind;
  final int index;
}

final class WasmDataSegment {
  const WasmDataSegment.active({
    required this.memoryIndex,
    required this.offsetExpr,
    required this.bytes,
  }) : isPassive = false;

  const WasmDataSegment.passive({required this.bytes})
    : isPassive = true,
      memoryIndex = 0,
      offsetExpr = null;

  final bool isPassive;
  final int memoryIndex;
  final Uint8List? offsetExpr;
  final Uint8List bytes;
}

final class WasmElementSegment {
  const WasmElementSegment({
    required this.mode,
    required this.tableIndex,
    required this.offsetExpr,
    required this.functionIndices,
    required this.expressions,
    required this.refTypeSignature,
  });

  final WasmElementMode mode;
  final int tableIndex;
  final Uint8List? offsetExpr;
  final List<int> functionIndices;
  // Evaluate initializers at instantiation, when the imported globals and
  // function identities are known and each instance has its own GC objects.
  final List<Uint8List> expressions;
  final String refTypeSignature;

  bool get isActive => mode == WasmElementMode.active;
  bool get isPassive => mode == WasmElementMode.passive;
  bool get isDeclarative => mode == WasmElementMode.declarative;
}

typedef FunctionBinding = ({List<String> params, List<String> results});

typedef BindingTypes = ({
  Map<String, List<String>> tags,
  Set<String> memory64,
  Set<String> functionTables,
  Map<String, String> globals,
  Map<(String, String), List<FunctionBinding>> imports,
  Map<String, FunctionBinding> functions,
});

final class WasmModule {
  const WasmModule._({
    required this.features,
    required this.types,
    required this.imports,
    required this.functionTypeIndices,
    required this.codes,
    required this.tables,
    required this.tags,
    required this.globals,
    required this.exports,
    required this.memories,
    required this.elements,
    required this.dataSegments,
    required this.dataCount,
    required this.startFunctionIndex,
    required this.importedFunctionCount,
    required this.importedTableCount,
    required this.importedMemoryCount,
    required this.importedGlobalCount,
    required this.importedTagCount,
  });

  final Set<CoreFeature> features;
  final List<WasmFunctionType> types;
  final List<WasmImport> imports;
  final List<int> functionTypeIndices;
  final List<WasmCodeBody> codes;
  final List<WasmTableType> tables;
  final List<WasmTagType> tags;
  final List<WasmGlobalDef> globals;
  final List<WasmExport> exports;
  final List<WasmMemoryType> memories;
  final List<WasmElementSegment> elements;
  final List<WasmDataSegment> dataSegments;
  final int? dataCount;
  final int? startFunctionIndex;
  final int importedFunctionCount;
  final int importedTableCount;
  final int importedMemoryCount;
  final int importedGlobalCount;
  final int importedTagCount;

  static BindingTypes decodeBindingTypes(Map<int, Uint8List> sections) {
    final functions = <int>[];
    final tables = <WasmTableType>[];
    final globals = <WasmGlobalDef>[];
    final types = <WasmFunctionType>[];
    final imports = <WasmImport>[];
    final memories = <WasmMemoryType>[];
    final tags = <WasmTagType>[];
    final exports = <WasmExport>[];
    for (final entry in sections.entries) {
      final section = ByteReader.compiled(entry.value);
      switch (entry.key) {
        case 1:
          _parseTypeSection(section, types);
        case 2:
          _parseImportSection(section, imports);
        case 3:
          _parseFunctionSection(section, functions);
        case 4:
          _parseTableSection(section, tables);
        case 5:
          _parseMemorySection(section, memories);
        case 6:
          _parseGlobalSection(section, globals);
        case 7:
          _parseExportSection(section, exports);
        case 13:
          _parseTagSection(section, tags);
      }
    }
    final allTables = [for (final item in imports) ?item.tableType, ...tables];
    final allGlobals = [
      for (final item in imports) ?item.globalType,
      for (final global in globals) global.type,
    ];
    final allTags = [for (final item in imports) ?item.tagType, ...tags];
    final allMemories = [
      for (final item in imports) ?item.memoryType,
      ...memories,
    ];
    final bindings = <int, FunctionBinding>{};
    FunctionBinding binding(int index) => bindings[index] ??= (
      params: types[index].paramTypeSignatures
          .map(_bindingSignature)
          .toList(growable: false),
      results: types[index].resultTypeSignatures
          .map(_bindingSignature)
          .toList(growable: false),
    );
    final host = <(String, String), List<FunctionBinding>>{};
    final importedFunctions = <int>[];
    for (final item in imports) {
      if (item.functionTypeIndex case final index?) {
        (host[item.key] ??= []).add(binding(index));
        importedFunctions.add(index);
      }
    }
    int functionIndex(int index) => index < importedFunctions.length
        ? importedFunctions[index]
        : functions[index - importedFunctions.length];
    return (
      imports: host,
      functions: {
        for (final export in exports)
          if (export.kind == WasmExportKind.function)
            export.name: binding(functionIndex(export.index)),
      },
      functionTables: {
        for (final export in exports)
          if (export.kind == WasmExportKind.table &&
              allTables[export.index].refType == WasmRefType.funcref)
            export.name,
      },
      globals: {
        for (final export in exports)
          if (export.kind == WasmExportKind.global)
            export.name: _bindingSignature(
              allGlobals[export.index].valueTypeSignature,
            ),
      },
      memory64: {
        for (final export in exports)
          if (export.kind == WasmExportKind.memory &&
              allMemories[export.index].isMemory64)
            export.name,
      },
      tags: {
        for (final export in exports)
          if (export.kind == WasmExportKind.tag)
            export.name: types[allTags[export.index].typeIndex]
                .paramTypeSignatures
                .map(_bindingSignature)
                .toList(growable: false),
      },
    );
  }

  static String _bindingSignature(String value) {
    final ref = parseReferenceSignature(value);
    if (ref?.nullable ?? false) {
      if (ref!.heapType == HeapType.extern) return '6f';
      if (ref.heapType == HeapType.func) return '70';
    }
    return value;
  }

  static WasmModule decode(
    Uint8List wasmBytes, {
    Set<CoreFeature> features = const {},
    Map<String, List<Uint8List>>? customSections,
  }) {
    final options = Set<CoreFeature>.unmodifiable(features);
    final reader = ByteReader(wasmBytes, features: options);

    final magic = reader.readBytes(4);
    if (magic.length != 4 ||
        magic[0] != 0x00 ||
        magic[1] != 0x61 ||
        magic[2] != 0x73 ||
        magic[3] != 0x6d) {
      throw const FormatException('Invalid Wasm magic number.');
    }

    final version = reader.readBytes(4);
    if (version.length != 4 ||
        version[0] != 0x01 ||
        version[1] != 0x00 ||
        version[2] != 0x00 ||
        version[3] != 0x00) {
      throw const FormatException('Unsupported Wasm version.');
    }

    final types = <WasmFunctionType>[];
    final imports = <WasmImport>[];
    final functionTypeIndices = <int>[];
    final codes = <WasmCodeBody>[];
    final tables = <WasmTableType>[];
    final tags = <WasmTagType>[];
    final globals = <WasmGlobalDef>[];
    final exports = <WasmExport>[];
    final memories = <WasmMemoryType>[];
    final elements = <WasmElementSegment>[];
    final dataSegments = <WasmDataSegment>[];

    var importedFunctionCount = 0;
    var importedTableCount = 0;
    var importedMemoryCount = 0;
    var importedGlobalCount = 0;
    var importedTagCount = 0;
    int? startFunctionIndex;
    int? dataCount;
    final seenStandardSections = <int>{};
    var lastSectionOrder = 0;

    while (!reader.isEOF) {
      final sectionId = reader.readByte();
      final sectionSize = reader.readVarUint32();
      final sectionReader = reader.readSubReader(sectionSize);

      if (sectionId != 0) {
        if (!seenStandardSections.add(sectionId)) {
          throw const FormatException('Unexpected content after last section.');
        }
        final sectionOrder = _sectionOrder(sectionId);
        if (sectionOrder < lastSectionOrder) {
          throw const FormatException('Unexpected content after last section.');
        }
        lastSectionOrder = sectionOrder;
      }

      switch (sectionId) {
        case 0:
          final name = sectionReader.readName();
          if (customSections == null) continue;
          (customSections[name] ??= []).add(
            sectionReader.readRemainingBytes().asUnmodifiableView(),
          );
        case 1:
          _parseTypeSection(sectionReader, types);
        case 2:
          final counts = _parseImportSection(sectionReader, imports);
          importedFunctionCount += counts.$1;
          importedTableCount += counts.$2;
          importedMemoryCount += counts.$3;
          importedGlobalCount += counts.$4;
          importedTagCount += counts.$5;
        case 3:
          _parseFunctionSection(sectionReader, functionTypeIndices);
        case 4:
          _parseTableSection(sectionReader, tables);
        case 5:
          _parseMemorySection(sectionReader, memories);
        case 13:
          _parseTagSection(sectionReader, tags);
        case 6:
          _parseGlobalSection(sectionReader, globals);
        case 7:
          _parseExportSection(sectionReader, exports);
        case 8:
          if (startFunctionIndex != null) {
            throw const FormatException('Duplicate start section.');
          }
          startFunctionIndex = sectionReader.readVarUint32();
        case 9:
          _parseElementSection(sectionReader, elements);
        case 10:
          _parseCodeSection(sectionReader, codes);
        case 11:
          _parseDataSection(sectionReader, dataSegments);
        case 12:
          if (dataCount != null) {
            throw const FormatException('Duplicate data_count section.');
          }
          dataCount = sectionReader.readVarUint32();
        default:
          throw UnsupportedError(
            'Unsupported section id: 0x${sectionId.toRadixString(16)}',
          );
      }

      sectionReader.expectEof();
    }

    if (functionTypeIndices.length != codes.length) {
      throw FormatException(
        'Function/code count mismatch. functions=${functionTypeIndices.length}, '
        'codes=${codes.length}.',
      );
    }

    if (dataCount != null && dataCount != dataSegments.length) {
      throw FormatException(
        'data_count section mismatch. data_count=$dataCount '
        'data_segments=${dataSegments.length}.',
      );
    }
    _validateSuperTypeCompatibility(types);

    return WasmModule._(
      features: options,
      types: List.unmodifiable(types),
      imports: List.unmodifiable(imports),
      functionTypeIndices: List.unmodifiable(functionTypeIndices),
      codes: List.unmodifiable(codes),
      tables: List.unmodifiable(tables),
      tags: List.unmodifiable(tags),
      globals: List.unmodifiable(globals),
      exports: List.unmodifiable(exports),
      memories: List.unmodifiable(memories),
      elements: List.unmodifiable(elements),
      dataSegments: List.unmodifiable(dataSegments),
      dataCount: dataCount,
      startFunctionIndex: startFunctionIndex,
      importedFunctionCount: importedFunctionCount,
      importedTableCount: importedTableCount,
      importedMemoryCount: importedMemoryCount,
      importedGlobalCount: importedGlobalCount,
      importedTagCount: importedTagCount,
    );
  }

  static void _parseTypeSection(
    ByteReader reader,
    List<WasmFunctionType> sink,
  ) {
    final count = reader.readVarUint32();
    for (var i = 0; i < count; i++) {
      _parseRecursiveTypeEntry(reader, sink);
    }
  }

  static void _parseRecursiveTypeEntry(
    ByteReader reader,
    List<WasmFunctionType> sink,
  ) {
    final form = reader.readByte();
    if (form == 0x4e) {
      final groupStart = sink.length;
      final subgroupCount = reader.readVarUint32();
      for (var i = 0; i < subgroupCount; i++) {
        _parseSubTypeWithLeadingForm(
          reader.readByte(),
          reader,
          sink,
          currentTypeIndex: sink.length,
          insideRecGroup: true,
          recGroupSize: subgroupCount,
          recGroupPosition: i,
        );
      }
      _validateRecGroupDescriptorLinks(
        sink,
        groupStart: groupStart,
        groupLength: subgroupCount,
      );
      return;
    }
    _parseSubTypeWithLeadingForm(
      form,
      reader,
      sink,
      currentTypeIndex: sink.length,
      insideRecGroup: false,
      recGroupSize: 1,
      recGroupPosition: 0,
    );
  }

  static void _parseSubTypeWithLeadingForm(
    int leadingForm,
    ByteReader reader,
    List<WasmFunctionType> sink, {
    required int currentTypeIndex,
    required bool insideRecGroup,
    required int recGroupSize,
    required int recGroupPosition,
  }) {
    final superTypeIndices = <int>[];
    var form = leadingForm;
    final declaresSubtype = form == 0x50 || form == 0x4f;
    final subtypeFinal = form == 0x4f;
    if (declaresSubtype) {
      final count = reader.readVarUint32();
      for (var i = 0; i < count; i++) {
        superTypeIndices.add(reader.readVarUint32());
      }
      form = reader.readByte();
    }
    int? describesTypeIndex;
    int? descriptorTypeIndex;
    if (form == 0x4c || form == 0x4d) {
      reader.requireCustomDescriptors();
      if (!insideRecGroup) {
        throw const FormatException('Malformed type descriptor wrapper.');
      }
      if (form == 0x4c) {
        describesTypeIndex = reader.readVarUint32();
        if (describesTypeIndex >= currentTypeIndex) {
          throw const FormatException('Forward use of described type.');
        }
        form = reader.readByte();
      }
      if (form == 0x4d) {
        descriptorTypeIndex = reader.readVarUint32();
        form = reader.readByte();
      }
    }
    _parseCompositeType(
      form: form,
      reader: reader,
      sink: sink,
      superTypeIndices: superTypeIndices,
      descriptorTypeIndex: descriptorTypeIndex,
      describesTypeIndex: describesTypeIndex,
      declaresSubtype: declaresSubtype,
      subtypeFinal: subtypeFinal,
      recGroupSize: recGroupSize,
      recGroupPosition: recGroupPosition,
    );
  }

  static void _parseCompositeType({
    required int form,
    required ByteReader reader,
    required List<WasmFunctionType> sink,
    required List<int> superTypeIndices,
    required int? descriptorTypeIndex,
    required int? describesTypeIndex,
    required bool declaresSubtype,
    required bool subtypeFinal,
    required int recGroupSize,
    required int recGroupPosition,
  }) {
    if ((descriptorTypeIndex != null || describesTypeIndex != null) &&
        form != 0x5f) {
      throw const FormatException('Descriptor type must be a struct.');
    }
    // Every type in the current recursive group is visible, including
    // forward references. Later groups are outside the current scope.
    final typeCount = sink.length - recGroupPosition + recGroupSize;
    switch (form) {
      case 0x60:
        final params = _readValueTypeVector(reader, typeCount);
        final results = _readValueTypeVector(reader, typeCount);
        sink.add(
          WasmFunctionType(
            params: params.$1,
            paramTypeSignatures: params.$2,
            results: results.$1,
            resultTypeSignatures: results.$2,
            kind: WasmCompositeTypeKind.function,
            superTypeIndices: List.unmodifiable(superTypeIndices),
            descriptorTypeIndex: descriptorTypeIndex,
            describesTypeIndex: describesTypeIndex,
            recGroupSize: recGroupSize,
            recGroupPosition: recGroupPosition,
            declaresSubtype: declaresSubtype,
            subtypeFinal: subtypeFinal,
          ),
        );
      case 0x5e:
        final fieldSignature = _readFieldType(reader, typeCount);
        sink.add(
          WasmFunctionType.nonFunction(
            kind: WasmCompositeTypeKind.array,
            fieldSignatures: List.unmodifiable(<String>[fieldSignature]),
            superTypeIndices: List.unmodifiable(superTypeIndices),
            descriptorTypeIndex: descriptorTypeIndex,
            describesTypeIndex: describesTypeIndex,
            recGroupSize: recGroupSize,
            recGroupPosition: recGroupPosition,
            declaresSubtype: declaresSubtype,
            subtypeFinal: subtypeFinal,
          ),
        );
      case 0x5f:
        final fieldCount = reader.readVarUint32();
        final fieldSignatures = <String>[];
        for (var i = 0; i < fieldCount; i++) {
          fieldSignatures.add(_readFieldType(reader, typeCount));
        }
        sink.add(
          WasmFunctionType.nonFunction(
            kind: WasmCompositeTypeKind.struct,
            fieldSignatures: List.unmodifiable(fieldSignatures),
            superTypeIndices: List.unmodifiable(superTypeIndices),
            descriptorTypeIndex: descriptorTypeIndex,
            describesTypeIndex: describesTypeIndex,
            recGroupSize: recGroupSize,
            recGroupPosition: recGroupPosition,
            declaresSubtype: declaresSubtype,
            subtypeFinal: subtypeFinal,
          ),
        );
      default:
        throw UnsupportedError(
          'Unsupported type form: 0x${form.toRadixString(16)}',
        );
    }
  }

  static void _validateRecGroupDescriptorLinks(
    List<WasmFunctionType> types, {
    required int groupStart,
    required int groupLength,
  }) {
    final groupEnd = groupStart + groupLength;
    bool inGroup(int index) => index >= groupStart && index < groupEnd;

    for (var i = groupStart; i < groupEnd; i++) {
      final type = types[i];
      final descriptor = type.descriptorTypeIndex;
      final describes = type.describesTypeIndex;

      if (descriptor != null && !inGroup(descriptor)) {
        throw const FormatException('Descriptor type is outside rec group.');
      }
      if (describes != null && !inGroup(describes)) {
        throw const FormatException('Described type is outside rec group.');
      }
      if (descriptor != null && types[descriptor].describesTypeIndex != i) {
        throw const FormatException('Type is not described by its descriptor.');
      }
      if (describes != null && types[describes].descriptorTypeIndex != i) {
        throw const FormatException(
          'Described type is not described by descriptor.',
        );
      }
    }
  }

  static void _validateSuperTypeCompatibility(List<WasmFunctionType> types) {
    for (var i = 0; i < types.length; i++) {
      final subType = types[i];
      for (final superTypeIndex in subType.superTypeIndices) {
        if (superTypeIndex < 0 || superTypeIndex >= types.length) {
          throw FormatException('Invalid super type index: $superTypeIndex');
        }
        final superType = types[superTypeIndex];
        if (!superType.declaresSubtype || superType.subtypeFinal) {
          throw FormatException(
            'Sub type $i does not match super type $superTypeIndex',
          );
        }
        if (subType.kind != superType.kind) {
          throw FormatException(
            'Sub type $i does not match super type $superTypeIndex',
          );
        }
        if (!subType.isFunctionType) {
          switch (subType.kind) {
            case WasmCompositeTypeKind.array:
              if (subType.fieldSignatures.length !=
                  superType.fieldSignatures.length) {
                throw FormatException(
                  'Sub type $i does not match super type $superTypeIndex',
                );
              }
            case WasmCompositeTypeKind.struct:
              if (subType.fieldSignatures.length <
                  superType.fieldSignatures.length) {
                throw FormatException(
                  'Sub type $i does not match super type $superTypeIndex',
                );
              }
            case WasmCompositeTypeKind.function:
              break;
          }
        }
        if (!_isCompositeSubtypeShapeCompatible(types, subType, superType)) {
          throw FormatException(
            'Sub type $i does not match super type $superTypeIndex',
          );
        }
        final superHasDescriptor = superType.descriptorTypeIndex != null;
        final subHasDescriptor = subType.descriptorTypeIndex != null;
        if (superHasDescriptor && !subHasDescriptor) {
          throw FormatException(
            'Sub type $i does not match super type $superTypeIndex',
          );
        }
        final superHasDescribes = superType.describesTypeIndex != null;
        final subHasDescribes = subType.describesTypeIndex != null;
        if (superHasDescribes != subHasDescribes) {
          throw FormatException(
            'Sub type $i does not match super type $superTypeIndex',
          );
        }
        if (superHasDescriptor &&
            !_isSubType(
              types,
              subType.descriptorTypeIndex!,
              superType.descriptorTypeIndex!,
            )) {
          throw FormatException(
            'Descriptor type ${subType.descriptorTypeIndex} does not match',
          );
        }
        if (superHasDescribes &&
            !_isSubType(
              types,
              subType.describesTypeIndex!,
              superType.describesTypeIndex!,
            )) {
          throw FormatException(
            'Described type ${subType.describesTypeIndex} does not match',
          );
        }
      }
    }
  }

  static bool _isCompositeSubtypeShapeCompatible(
    List<WasmFunctionType> types,
    WasmFunctionType subType,
    WasmFunctionType superType,
  ) {
    if (subType.kind != superType.kind) {
      return false;
    }
    if (subType.isFunctionType != superType.isFunctionType) {
      return false;
    }
    if (subType.isFunctionType) {
      return _isFunctionSubtypeShapeCompatible(types, subType, superType);
    }
    switch (subType.kind) {
      case WasmCompositeTypeKind.array:
        if (subType.fieldSignatures.length != 1 ||
            superType.fieldSignatures.length != 1) {
          return false;
        }
        return _isFieldSubtypeCompatible(
          types,
          subType.fieldSignatures.single,
          superType.fieldSignatures.single,
        );
      case WasmCompositeTypeKind.struct:
        if (subType.fieldSignatures.length < superType.fieldSignatures.length) {
          return false;
        }
        for (var i = 0; i < superType.fieldSignatures.length; i++) {
          if (!_isFieldSubtypeCompatible(
            types,
            subType.fieldSignatures[i],
            superType.fieldSignatures[i],
          )) {
            return false;
          }
        }
        return true;
      case WasmCompositeTypeKind.function:
        return true;
    }
  }

  static bool _isFunctionSubtypeShapeCompatible(
    List<WasmFunctionType> types,
    WasmFunctionType subType,
    WasmFunctionType superType,
  ) {
    if (subType.paramTypeSignatures.length !=
            superType.paramTypeSignatures.length ||
        subType.resultTypeSignatures.length !=
            superType.resultTypeSignatures.length) {
      return false;
    }
    // Function subtyping is contravariant in params and covariant in results.
    for (var i = 0; i < subType.paramTypeSignatures.length; i++) {
      if (!TypeRelation.within(types).matchesValue(
        superType.paramTypeSignatures[i],
        subType.paramTypeSignatures[i],
      )) {
        return false;
      }
    }
    for (var i = 0; i < subType.resultTypeSignatures.length; i++) {
      if (!TypeRelation.within(types).matchesValue(
        subType.resultTypeSignatures[i],
        superType.resultTypeSignatures[i],
      )) {
        return false;
      }
    }
    return true;
  }

  static bool _isFieldSubtypeCompatible(
    List<WasmFunctionType> types,
    String subFieldSignature,
    String superFieldSignature,
  ) {
    final subField = parseFieldSignature(subFieldSignature);
    final superField = parseFieldSignature(superFieldSignature);
    if (subField == null || superField == null) {
      return false;
    }
    if (subField.mutability == 1 || superField.mutability == 1) {
      if (subField.mutability != superField.mutability) {
        return false;
      }
      return TypeRelation.within(types).matchesValue(
        subField.valueSignature,
        superField.valueSignature,
        invariant: true,
      );
    }
    return TypeRelation.within(
      types,
    ).matchesValue(subField.valueSignature, superField.valueSignature);
  }

  static ({bool nullable, bool exact, int heapType})? parseReferenceSignature(
    String signature,
  ) {
    if (signature.length < 2 || signature.length.isOdd) return null;
    final lead = int.parse(signature.substring(0, 2), radix: 16);
    if (!ByteReader.isReferenceType(lead)) return null;
    if (signature.length == 2) {
      if (!ByteReader.isAbstractHeapType(lead)) return null;
      return (nullable: true, exact: false, heapType: lead - 128);
    }
    final bytes = Uint8List(signature.length ~/ 2);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = int.parse(signature.substring(2 * i, 2 * i + 2), radix: 16);
    }
    final reader = ByteReader.compiled(bytes);
    final ref = reader.readReferenceType();
    return reader.isEOF ? ref : null;
  }

  static ({String valueSignature, int mutability})? parseFieldSignature(
    String signature,
  ) {
    if (signature.length < 4 || signature.length.isOdd) return null;
    final end = signature.length - 2;
    final mutability = int.parse(signature.substring(end), radix: 16);
    if (mutability > 1) return null;
    return (
      valueSignature: signature.substring(0, end),
      mutability: mutability,
    );
  }

  static bool _isSubType(
    List<WasmFunctionType> types,
    int subTypeIndex,
    int superTypeIndex,
  ) {
    if (subTypeIndex == superTypeIndex) {
      return true;
    }
    return _isSubTypeRecursive(types, subTypeIndex, superTypeIndex, <int>{});
  }

  static bool _isSubTypeRecursive(
    List<WasmFunctionType> types,
    int subTypeIndex,
    int superTypeIndex,
    Set<int> visiting,
  ) {
    if (!visiting.add(subTypeIndex)) {
      return false;
    }
    if (subTypeIndex < 0 || subTypeIndex >= types.length) {
      return false;
    }
    final subType = types[subTypeIndex];
    for (final parent in subType.superTypeIndices) {
      if (parent == superTypeIndex) {
        return true;
      }
      if (_isSubTypeRecursive(types, parent, superTypeIndex, visiting)) {
        return true;
      }
    }
    return false;
  }

  static String _readFieldType(ByteReader reader, int typeCount) {
    final startOffset = reader.offset;
    final typeByte = reader.readByte();
    if (typeByte == 0x78 || typeByte == 0x77) {
      // Packed i8/i16 storage types.
    } else {
      reader.readValueType(first: typeByte, typeCount: typeCount);
    }
    final mutability = reader.readByte();
    if (mutability != 0 && mutability != 1) {
      throw FormatException('Invalid field mutability: $mutability');
    }
    final encoded = reader.bytes.sublist(startOffset, reader.offset);
    return _typeEncodingSignature(encoded);
  }

  static String _typeEncodingSignature(List<int> bytes) {
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write((byte & 0xff).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static (int, int, int, int, int) _parseImportSection(
    ByteReader reader,
    List<WasmImport> sink,
  ) {
    var importedFunctions = 0;
    var importedTables = 0;
    var importedMemories = 0;
    var importedGlobals = 0;
    var importedTags = 0;

    final count = reader.readVarUint32();
    for (var i = 0; i < count; i++) {
      final moduleName = reader.readName();
      final fieldName = reader.readName();
      final kind = reader.readByte();

      switch (kind) {
        case WasmImportKind.function:
        case WasmImportKind.exactFunction:
          if (kind == WasmImportKind.exactFunction) {
            reader.requireCustomDescriptors();
          }
          importedFunctions++;
          sink.add(
            WasmImport(
              module: moduleName,
              name: fieldName,
              kind: kind,
              functionTypeIndex: reader.readVarUint32(),
            ),
          );

        case WasmImportKind.table:
          importedTables++;
          sink.add(
            WasmImport(
              module: moduleName,
              name: fieldName,
              kind: kind,
              tableType: _readTableType(reader, allowInitExpression: false),
            ),
          );

        case WasmImportKind.memory:
          importedMemories++;
          sink.add(
            WasmImport(
              module: moduleName,
              name: fieldName,
              kind: kind,
              memoryType: _readMemoryType(reader),
            ),
          );

        case WasmImportKind.global:
          importedGlobals++;
          sink.add(
            WasmImport(
              module: moduleName,
              name: fieldName,
              kind: kind,
              globalType: _readGlobalType(reader),
            ),
          );

        case WasmImportKind.tag:
          importedTags++;
          sink.add(
            WasmImport(
              module: moduleName,
              name: fieldName,
              kind: kind,
              tagType: _readTagType(reader),
            ),
          );

        default:
          throw UnsupportedError(
            'Unsupported import kind: 0x${kind.toRadixString(16)}',
          );
      }
    }

    return (
      importedFunctions,
      importedTables,
      importedMemories,
      importedGlobals,
      importedTags,
    );
  }

  static void _parseFunctionSection(ByteReader reader, List<int> sink) {
    final count = reader.readVarUint32();
    for (var i = 0; i < count; i++) {
      sink.add(reader.readVarUint32());
    }
  }

  static void _parseTableSection(ByteReader reader, List<WasmTableType> sink) {
    final count = reader.readVarUint32();
    for (var i = 0; i < count; i++) {
      sink.add(_readTableType(reader, allowInitExpression: true));
    }
  }

  static void _parseMemorySection(
    ByteReader reader,
    List<WasmMemoryType> sink,
  ) {
    final count = reader.readVarUint32();
    for (var i = 0; i < count; i++) {
      sink.add(_readMemoryType(reader));
    }
  }

  static void _parseTagSection(ByteReader reader, List<WasmTagType> sink) {
    final count = reader.readVarUint32();
    for (var i = 0; i < count; i++) {
      sink.add(_readTagType(reader));
    }
  }

  static void _parseGlobalSection(ByteReader reader, List<WasmGlobalDef> sink) {
    final count = reader.readVarUint32();
    for (var i = 0; i < count; i++) {
      sink.add(
        WasmGlobalDef(
          type: _readGlobalType(reader),
          initExpr: _readInitExpression(reader),
        ),
      );
    }
  }

  static void _parseExportSection(ByteReader reader, List<WasmExport> sink) {
    final count = reader.readVarUint32();
    for (var i = 0; i < count; i++) {
      sink.add(
        WasmExport(
          name: reader.readName(),
          kind: reader.readByte(),
          index: reader.readVarUint32(),
        ),
      );
    }
  }

  static void _parseElementSection(
    ByteReader reader,
    List<WasmElementSegment> sink,
  ) {
    final count = reader.readVarUint32();
    for (var i = 0; i < count; i++) {
      final flags = reader.readVarUint32();
      if (flags > 7) {
        throw const FormatException('Invalid element segment flags.');
      }
      final mode = switch (flags & 3) {
        1 => WasmElementMode.passive,
        3 => WasmElementMode.declarative,
        _ => WasmElementMode.active,
      };
      final tableIndex = (flags & 3) == 2 ? reader.readVarUint32() : 0;
      final offset = mode == WasmElementMode.active
          ? _readInitExpression(reader)
          : null;
      // Function indices denote non-null (ref func). Expression segments
      // without a type annotation use the nullable funcref shorthand.
      final indices = flags < 4;
      var signature = indices ? '6470' : '70';
      if ((flags & 3) != 0) {
        if (indices) {
          _readElemKind(reader);
        } else {
          final start = reader.offset;
          reader.readReferenceType();
          signature = _typeEncodingSignature(
            reader.bytes.sublist(start, reader.offset),
          );
        }
      }
      sink.add(
        WasmElementSegment(
          mode: mode,
          tableIndex: tableIndex,
          offsetExpr: offset,
          functionIndices: indices
              ? _readFunctionIndexVector(reader)
              : const [],
          expressions: indices ? const [] : _readElementExpressions(reader),
          refTypeSignature: signature,
        ),
      );
    }
  }

  static void _parseCodeSection(ByteReader reader, List<WasmCodeBody> sink) {
    final count = reader.readVarUint32();
    for (var i = 0; i < count; i++) {
      final bodySize = reader.readVarUint32();
      final bodyReader = reader.readSubReader(bodySize);

      final localDeclCount = bodyReader.readVarUint32();
      final locals = <WasmLocalDecl>[];
      var end = 0;
      for (var j = 0; j < localDeclCount; j++) {
        end += bodyReader.readVarUint32();
        if (end > 0xffffffff) {
          throw const FormatException('Too many locals.');
        }
        final typeStart = bodyReader.offset;
        bodyReader.readValueType();
        locals.add(
          WasmLocalDecl(
            end,
            _typeEncodingSignature(
              bodyReader.bytes.sublist(typeStart, bodyReader.offset),
            ),
          ),
        );
      }

      final instructionStartOffset = bodyReader.offset;
      final instructions = bodyReader.readRemainingBytes();
      if (instructions.isEmpty || instructions.last != Opcodes.end) {
        throw const FormatException(
          'Function body must end with `end` opcode.',
        );
      }

      sink.add(
        WasmCodeBody(
          locals: List.unmodifiable(locals),
          instructions: instructions.asUnmodifiableView(),
          instructionStartOffset: instructionStartOffset,
        ),
      );
    }
  }

  static void _parseDataSection(ByteReader reader, List<WasmDataSegment> sink) {
    final count = reader.readVarUint32();
    for (var i = 0; i < count; i++) {
      final flag = reader.readVarUint32();
      switch (flag) {
        case 0:
          sink.add(
            WasmDataSegment.active(
              memoryIndex: 0,
              offsetExpr: _readInitExpression(reader),
              bytes: reader
                  .readBytes(reader.readVarUint32())
                  .asUnmodifiableView(),
            ),
          );

        case 1:
          sink.add(
            WasmDataSegment.passive(
              bytes: reader
                  .readBytes(reader.readVarUint32())
                  .asUnmodifiableView(),
            ),
          );

        case 2:
          sink.add(
            WasmDataSegment.active(
              memoryIndex: reader.readVarUint32(),
              offsetExpr: _readInitExpression(reader),
              bytes: reader
                  .readBytes(reader.readVarUint32())
                  .asUnmodifiableView(),
            ),
          );

        default:
          throw UnsupportedError('Unsupported data segment flag: $flag');
      }
    }
  }

  static Uint8List _readInitExpression(ByteReader reader) {
    final start = reader.offset;

    while (true) {
      final opcode = reader.readByte();
      switch (opcode) {
        case Opcodes.end:
          return reader.bytes
              .sublist(start, reader.offset)
              .asUnmodifiableView();
        case Opcodes.i32Const:
          reader.readVarInt32();
        case Opcodes.i64Const:
          reader.readVarInt64();
        case Opcodes.f32Const:
          reader.readBytes(4);
        case Opcodes.f64Const:
          reader.readBytes(8);
        case Opcodes.globalGet:
          reader.readVarUint32();
        case Opcodes.refNull:
          reader.readHeapType();
        case Opcodes.refFunc:
          reader.readVarUint32();
        case 0xfd:
          final subOpcode = reader.readVarUint32();
          final pseudoOpcode = Opcodes.prefixed(0xfd, subOpcode);
          switch (pseudoOpcode) {
            case Opcodes.v128Const:
              reader.readBytes(16);
            default:
              throw UnsupportedError(
                'Unsupported init expression opcode: 0xFD${subOpcode.toRadixString(16).padLeft(2, '0')}',
              );
          }
        case 0xfb:
          final subOpcode = reader.readVarUint32();
          final pseudoOpcode = Opcodes.gc(subOpcode, reader.customDescriptors);
          switch (pseudoOpcode) {
            case Opcodes.structNew:
            case Opcodes.structNewDefault:
            case Opcodes.structNewDesc:
            case Opcodes.structNewDefaultDesc:
            case Opcodes.arrayNew:
            case Opcodes.arrayNewDefault:
              reader.readVarUint32();
            case Opcodes.arrayNewFixed:
              reader.readVarUint32();
              reader.readVarUint32();
            case Opcodes.anyConvertExtern:
            case Opcodes.externConvertAny:
            case Opcodes.refI31:
              break;
            default:
              throw UnsupportedError(
                'Unsupported init expression opcode: 0xFB${subOpcode.toRadixString(16).padLeft(2, '0')}',
              );
          }
        case Opcodes.i32Add:
        case Opcodes.i32Sub:
        case Opcodes.i32Mul:
        case Opcodes.i64Add:
        case Opcodes.i64Sub:
        case Opcodes.i64Mul:
        case Opcodes.f32Add:
        case Opcodes.f32Sub:
        case Opcodes.f32Mul:
        case Opcodes.f32Div:
        case Opcodes.f64Add:
        case Opcodes.f64Sub:
        case Opcodes.f64Mul:
        case Opcodes.f64Div:
          continue;
        default:
          throw UnsupportedError(
            'Unsupported init expression opcode: 0x${opcode.toRadixString(16)}',
          );
      }
    }
  }

  static (List<WasmValueType>, List<String>) _readValueTypeVector(
    ByteReader reader,
    int typeCount,
  ) {
    final count = reader.readVarUint32();
    final valueTypes = <WasmValueType>[];
    final signatures = <String>[];
    for (var i = 0; i < count; i++) {
      final startOffset = reader.offset;
      valueTypes.add(storageType(reader.readValueType(typeCount: typeCount)));
      signatures.add(
        _typeEncodingSignature(
          reader.bytes.sublist(startOffset, reader.offset),
        ),
      );
    }
    return (List.unmodifiable(valueTypes), List.unmodifiable(signatures));
  }

  static void _readElemKind(ByteReader reader) {
    final kind = reader.readByte();
    if (kind != 0x00) {
      throw UnsupportedError('Only elemkind 0x00 (funcref) is supported.');
    }
  }

  static List<int> _readFunctionIndexVector(ByteReader reader) =>
      List.unmodifiable(
        Iterable.generate(
          reader.readVarUint32(),
          (_) => reader.readVarUint32(),
        ),
      );

  static List<Uint8List> _readElementExpressions(ByteReader reader) =>
      List.unmodifiable(
        Iterable.generate(
          reader.readVarUint32(),
          (_) => _readInitExpression(reader),
        ),
      );

  static WasmTableType _readTableType(
    ByteReader reader, {
    required bool allowInitExpression,
  }) {
    final first = reader.readByte();
    final hasInit = allowInitExpression && first == 0x40;
    if (hasInit && reader.readByte() != 0) {
      throw const FormatException('Invalid table initializer flags.');
    }
    final start = hasInit ? reader.offset : reader.offset - 1;
    final ref = reader.readReferenceType(hasInit ? null : first);
    final signature = _typeEncodingSignature(
      reader.bytes.sublist(start, reader.offset),
    );
    final limits = reader.readLimits(memory: false);
    validateLimits(limits, memory: false);
    return WasmTableType(
      refType: ref.heapType == HeapType.func
          ? WasmRefType.funcref
          : WasmRefType.externref,
      min: limits.min,
      max: limits.max,
      isTable64: limits.memory64,
      refTypeSignature: signature,
      initExpr: hasInit ? _readInitExpression(reader) : null,
    );
  }

  static WasmMemoryType _readMemoryType(ByteReader reader) {
    final limits = reader.readLimits(memory: true);
    validateLimits(limits, memory: true);
    return WasmMemoryType(
      minPages: limits.min,
      maxPages: limits.max,
      shared: limits.shared,
      isMemory64: limits.memory64,
      pageSizeLog2: limits.pageSizeLog2,
    );
  }

  static WasmTagType _readTagType(ByteReader reader) {
    final attribute = reader.readByte();
    if (attribute != 0x00) {
      throw UnsupportedError(
        'Unsupported tag attribute: 0x${attribute.toRadixString(16)}',
      );
    }
    return WasmTagType(attribute: attribute, typeIndex: reader.readVarUint32());
  }

  static WasmGlobalType _readGlobalType(ByteReader reader) {
    final typeStart = reader.offset;
    final valueType = storageType(reader.readValueType());
    final valueTypeSignature = _typeEncodingSignature(
      reader.bytes.sublist(typeStart, reader.offset),
    );
    final mutability = reader.readByte();
    if (mutability != 0 && mutability != 1) {
      throw UnsupportedError('Invalid global mutability: $mutability');
    }

    return WasmGlobalType(
      valueType: valueType,
      mutable: mutability == 1,
      valueTypeSignature: valueTypeSignature,
    );
  }

  static int _sectionOrder(int sectionId) {
    // Data count section (id=12) is validated before code (id=10) and data (id=11).
    return switch (sectionId) {
      1 => 1,
      2 => 2,
      3 => 3,
      4 => 4,
      5 => 5,
      13 => 6,
      6 => 7,
      7 => 8,
      8 => 9,
      9 => 10,
      12 => 11,
      10 => 12,
      11 => 13,
      _ => sectionId + 100,
    };
  }
}
