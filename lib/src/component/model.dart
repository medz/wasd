// ignore_for_file: public_member_api_docs

import 'dart:convert';
import 'dart:typed_data';

import '../wasm/backend/native/interpreter/byte_reader.dart';
import '../wasm/backend/native/interpreter/module.dart';
import '../wasm/backend/native/interpreter/validator.dart';
import '../wasm/backend/native/module.dart' as interpreter;
import '../wasm/errors.dart';
import '../wasm/features.dart';
import '../wasm/limits.dart';
import '../wasm/module.dart' show Module;

final class WasmComponentSection {
  const WasmComponentSection({
    required this.id,
    required this.offset,
    required this.payloadOffset,
    required this.payloadSize,
    this.customName,
  });

  final int id;
  final int offset;
  final int payloadOffset;
  final int payloadSize;
  final String? customName;
}

enum WasmComponentCoreSortKind {
  function,
  table,
  memory,
  global,
  tag,
  type,
  module,
  instance,
}

enum WasmComponentSortKind {
  core,
  function,
  value,
  componentType,
  component,
  instance,
}

enum WasmComponentExternKind {
  coreModule,
  function,
  value,
  componentType,
  component,
  instance,
}

enum WasmComponentExternBoundKind { none, equality, subtypeResource, valueType }

final class WasmComponentSortIndex {
  const WasmComponentSortIndex({
    required this.kind,
    required this.index,
    this.coreKind,
  });

  final WasmComponentSortKind kind;
  final int index;
  final WasmComponentCoreSortKind? coreKind;
}

final class WasmComponentSort {
  const WasmComponentSort({required this.kind, this.coreKind});

  final WasmComponentSortKind kind;
  final WasmComponentCoreSortKind? coreKind;
}

final class WasmComponentCoreSortIndex {
  const WasmComponentCoreSortIndex({required this.kind, required this.index});

  final WasmComponentCoreSortKind kind;
  final int index;
}

final class WasmComponentExternDescriptor {
  const WasmComponentExternDescriptor({
    required this.kind,
    this.boundKind = WasmComponentExternBoundKind.none,
    this.coreKind,
    this.typeIndex,
    this.valueIndex,
    this.valueType,
    this.valueTypeCode,
  });

  final WasmComponentExternKind kind;
  final WasmComponentExternBoundKind boundKind;
  final WasmComponentCoreSortKind? coreKind;
  final int? typeIndex;
  final int? valueIndex;
  final WasmComponentValueType? valueType;
  final int? valueTypeCode;
}

final class WasmComponentImport {
  const WasmComponentImport({
    required this.name,
    required this.descriptor,
    this.versionSuffix,
    this.implementsInterface,
    this.externalId,
  });

  final String name;
  final String? versionSuffix;
  final String? implementsInterface;
  final String? externalId;
  final WasmComponentExternDescriptor descriptor;
}

final class WasmComponentExport {
  const WasmComponentExport({
    required this.name,
    required this.sort,
    this.versionSuffix,
    this.implementsInterface,
    this.externalId,
    this.descriptor,
  });

  final String name;
  final String? versionSuffix;
  final String? implementsInterface;
  final String? externalId;
  final WasmComponentSortIndex sort;
  final WasmComponentExternDescriptor? descriptor;
}

enum WasmComponentInstanceKind { instantiate, inlineExports }

final class WasmComponentInstance {
  const WasmComponentInstance.instantiate({
    required this.componentIndex,
    required this.arguments,
  }) : kind = WasmComponentInstanceKind.instantiate,
       exports = const <WasmComponentInlineExport>[];

  const WasmComponentInstance.inlineExports({required this.exports})
    : kind = WasmComponentInstanceKind.inlineExports,
      componentIndex = null,
      arguments = const <WasmComponentInstantiationArgument>[];

  final WasmComponentInstanceKind kind;
  final int? componentIndex;
  final List<WasmComponentInstantiationArgument> arguments;
  final List<WasmComponentInlineExport> exports;
}

final class WasmComponentInstantiationArgument {
  const WasmComponentInstantiationArgument({
    required this.name,
    required this.sort,
  });

  final String name;
  final WasmComponentSortIndex sort;
}

final class WasmComponentInlineExport {
  const WasmComponentInlineExport({
    required this.name,
    required this.sort,
    this.versionSuffix,
    this.implementsInterface,
    this.externalId,
  });

  final String name;
  final String? versionSuffix;
  final String? implementsInterface;
  final String? externalId;
  final WasmComponentSortIndex sort;
}

enum WasmComponentCoreInstanceKind { instantiate, inlineExports }

final class WasmComponentCoreInstance {
  const WasmComponentCoreInstance.instantiate({
    required this.moduleIndex,
    required this.arguments,
  }) : kind = WasmComponentCoreInstanceKind.instantiate,
       exports = const <WasmComponentCoreInlineExport>[];

  const WasmComponentCoreInstance.inlineExports({required this.exports})
    : kind = WasmComponentCoreInstanceKind.inlineExports,
      moduleIndex = null,
      arguments = const <WasmComponentCoreInstantiationArgument>[];

  final WasmComponentCoreInstanceKind kind;
  final int? moduleIndex;
  final List<WasmComponentCoreInstantiationArgument> arguments;
  final List<WasmComponentCoreInlineExport> exports;
}

final class WasmComponentCoreInstantiationArgument {
  const WasmComponentCoreInstantiationArgument({
    required this.name,
    required this.instanceIndex,
  });

  final String name;
  final int instanceIndex;
}

final class WasmComponentCoreInlineExport {
  const WasmComponentCoreInlineExport({required this.name, required this.sort});

  final String name;
  final WasmComponentCoreSortIndex sort;
}

enum WasmComponentAliasTargetKind { export, coreExport, outer }

final class WasmComponentAlias {
  const WasmComponentAlias({required this.sort, required this.target});

  final WasmComponentSort sort;
  final WasmComponentAliasTarget target;
}

final class WasmComponentAliasTarget {
  const WasmComponentAliasTarget.export({
    required this.instanceIndex,
    required this.name,
  }) : kind = WasmComponentAliasTargetKind.export,
       coreInstanceIndex = null,
       componentDepth = null,
       index = null;

  const WasmComponentAliasTarget.coreExport({
    required this.coreInstanceIndex,
    required this.name,
  }) : kind = WasmComponentAliasTargetKind.coreExport,
       instanceIndex = null,
       componentDepth = null,
       index = null;

  const WasmComponentAliasTarget.outer({
    required this.componentDepth,
    required this.index,
  }) : kind = WasmComponentAliasTargetKind.outer,
       instanceIndex = null,
       coreInstanceIndex = null,
       name = null;

  final WasmComponentAliasTargetKind kind;
  final int? instanceIndex;
  final int? coreInstanceIndex;
  final String? name;
  final int? componentDepth;
  final int? index;
}

final class WasmComponentStart {
  const WasmComponentStart({
    required this.functionIndex,
    required this.arguments,
    required this.resultCount,
  });

  final int functionIndex;
  final List<int> arguments;
  final int resultCount;
}

enum WasmComponentPrimitiveValueType {
  boolean,
  s8,
  u8,
  s16,
  u16,
  s32,
  u32,
  s64,
  u64,
  f32,
  f64,
  char,
  string,
  errorContext,
}

enum WasmComponentValueTypeKind { primitive, typeIndex }

final class WasmComponentValueType {
  const WasmComponentValueType.primitive(this.primitive)
    : kind = WasmComponentValueTypeKind.primitive,
      typeIndex = null;

  const WasmComponentValueType.typeIndex(this.typeIndex)
    : kind = WasmComponentValueTypeKind.typeIndex,
      primitive = null;

  final WasmComponentValueTypeKind kind;
  final WasmComponentPrimitiveValueType? primitive;
  final int? typeIndex;
}

final class WasmComponentCanonicalResult {
  const WasmComponentCanonicalResult.none() : valueType = null;

  const WasmComponentCanonicalResult.value(this.valueType);

  final WasmComponentValueType? valueType;
}

enum WasmComponentCanonicalOptionKind {
  stringEncodingUtf8,
  stringEncodingUtf16,
  stringEncodingLatin1Utf16,
  memory,
  realloc,
  postReturn,
  async,
  callback,
}

final class WasmComponentCanonicalOption {
  const WasmComponentCanonicalOption({required this.kind, this.index});

  final WasmComponentCanonicalOptionKind kind;
  final int? index;
}

enum WasmComponentCanonicalKind {
  lift,
  lower,
  resourceNew,
  resourceDrop,
  resourceRep,
  backpressureInc,
  backpressureDec,
  taskReturn,
  taskCancel,
  contextGet,
  contextSet,
  threadYield,
  subtaskCancel,
  subtaskDrop,
  streamNew,
  streamRead,
  streamWrite,
  streamCancelRead,
  streamCancelWrite,
  streamDropReadable,
  streamDropWritable,
  futureNew,
  futureRead,
  futureWrite,
  futureCancelRead,
  futureCancelWrite,
  futureDropReadable,
  futureDropWritable,
  errorContextNew,
  errorContextDebugMessage,
  errorContextDrop,
  waitableSetNew,
  waitableSetWait,
  waitableSetPoll,
  waitableSetDrop,
  waitableJoin,
  threadIndex,
  threadNewIndirect,
  threadResumeLater,
  threadSuspend,
  threadSuspendThenResume,
  threadYieldThenResume,
  threadSuspendThenPromote,
  threadYieldThenPromote,
  threadSpawnRef,
  threadSpawnIndirect,
  threadAvailableParallelism,
}

final class WasmComponentCanonicalDefinition {
  const WasmComponentCanonicalDefinition({
    required this.kind,
    this.coreFunctionIndex,
    this.functionIndex,
    this.typeIndex,
    this.tableIndex,
    this.memoryIndex,
    this.contextIndex,
    this.options = const <WasmComponentCanonicalOption>[],
    this.result,
    this.isAsync = false,
    this.isCancellable = false,
    this.isShared = false,
  });

  final WasmComponentCanonicalKind kind;
  final int? coreFunctionIndex;
  final int? functionIndex;
  final int? typeIndex;
  final int? tableIndex;
  final int? memoryIndex;
  final int? contextIndex;
  final List<WasmComponentCanonicalOption> options;
  final WasmComponentCanonicalResult? result;
  final bool isAsync;
  final bool isCancellable;
  final bool isShared;
}

enum WasmComponentTypeKind {
  definedValue,
  function,
  component,
  instance,
  resource,
}

final class WasmComponentTypeDefinition {
  const WasmComponentTypeDefinition({
    required this.kind,
    this.definedValue,
    this.function,
    this.component,
    this.instance,
    this.resource,
  });

  final WasmComponentTypeKind kind;
  final WasmComponentDefinedValueType? definedValue;
  final WasmComponentFunctionType? function;
  final WasmComponentComponentType? component;
  final WasmComponentInstanceType? instance;
  final WasmComponentResourceType? resource;
}

enum WasmComponentDefinedValueTypeKind {
  primitive,
  record,
  variant,
  list,
  map,
  fixedList,
  tuple,
  flags,
  enumeration,
  option,
  result,
  own,
  borrow,
  stream,
  future,
}

final class WasmComponentDefinedValueType {
  const WasmComponentDefinedValueType({
    required this.kind,
    this.primitive,
    this.fields = const <WasmComponentLabeledValueType>[],
    this.cases = const <WasmComponentVariantCase>[],
    this.elementType,
    this.keyType,
    this.valueType,
    this.fixedLength,
    this.types = const <WasmComponentValueType>[],
    this.labels = const <String>[],
    this.okType,
    this.errorType,
    this.typeIndex,
  });

  final WasmComponentDefinedValueTypeKind kind;
  final WasmComponentPrimitiveValueType? primitive;
  final List<WasmComponentLabeledValueType> fields;
  final List<WasmComponentVariantCase> cases;
  final WasmComponentValueType? elementType;
  final WasmComponentValueType? keyType;
  final WasmComponentValueType? valueType;
  final int? fixedLength;
  final List<WasmComponentValueType> types;
  final List<String> labels;
  final WasmComponentValueType? okType;
  final WasmComponentValueType? errorType;
  final int? typeIndex;
}

final class WasmComponentLabeledValueType {
  const WasmComponentLabeledValueType({
    required this.label,
    required this.type,
  });

  final String label;
  final WasmComponentValueType type;
}

final class WasmComponentVariantCase {
  const WasmComponentVariantCase({required this.label, this.type});

  final String label;
  final WasmComponentValueType? type;
}

final class WasmComponentFunctionType {
  const WasmComponentFunctionType({
    required this.params,
    this.result,
    this.isAsync = false,
  });

  final List<WasmComponentLabeledValueType> params;
  final WasmComponentValueType? result;
  final bool isAsync;
}

final class WasmComponentComponentType {
  const WasmComponentComponentType({required this.declarations});

  final List<WasmComponentTypeDeclaration> declarations;
}

final class WasmComponentInstanceType {
  const WasmComponentInstanceType({required this.declarations});

  final List<WasmComponentTypeDeclaration> declarations;
}

final class WasmComponentResourceType {
  const WasmComponentResourceType({
    required this.representationTypeCode,
    this.destructorFunctionIndex,
    this.callbackFunctionIndex,
    this.isAsync = false,
    this.isAbstract = false,
  });

  const WasmComponentResourceType.abstract()
    : representationTypeCode = null,
      destructorFunctionIndex = null,
      callbackFunctionIndex = null,
      isAsync = false,
      isAbstract = true;

  final int? representationTypeCode;
  final int? destructorFunctionIndex;
  final int? callbackFunctionIndex;
  final bool isAsync;
  final bool isAbstract;
}

WasmComponentTypeDefinition _newAbstractResourceTypeDefinition() =>
    WasmComponentTypeDefinition(
      kind: WasmComponentTypeKind.resource,
      resource: const WasmComponentResourceType.abstract(),
    );

enum WasmComponentTypeDeclarationKind { coreType, type, alias, import, export }

final class WasmComponentTypeDeclaration {
  const WasmComponentTypeDeclaration({
    required this.kind,
    this.coreType,
    this.type,
    this.alias,
    this.import,
    this.export,
  });

  final WasmComponentTypeDeclarationKind kind;
  final WasmComponentCoreType? coreType;
  final WasmComponentTypeDefinition? type;
  final WasmComponentAlias? alias;
  final WasmComponentImport? import;
  final WasmComponentTypeExport? export;
}

final class WasmComponentTypeExport {
  const WasmComponentTypeExport({
    required this.name,
    required this.descriptor,
    this.versionSuffix,
    this.implementsInterface,
    this.externalId,
  });

  final String name;
  final String? versionSuffix;
  final String? implementsInterface;
  final String? externalId;
  final WasmComponentExternDescriptor descriptor;
}

enum WasmComponentCoreTypeKind {
  function,
  struct,
  array,
  recursive,
  subtype,
  module,
}

final class WasmComponentCoreType {
  const WasmComponentCoreType({
    required this.kind,
    this.types = const <WasmComponentCoreType>[],
    this.declarations = const <WasmComponentCoreTypeDeclaration>[],
    this.superTypeIndices = const <int>[],
    this.parameterTypeCodes = const <int>[],
    this.resultTypeCodes = const <int>[],
  });

  final WasmComponentCoreTypeKind kind;
  final List<WasmComponentCoreType> types;
  final List<WasmComponentCoreTypeDeclaration> declarations;
  final List<int> superTypeIndices;
  final List<int> parameterTypeCodes;
  final List<int> resultTypeCodes;
}

typedef _WasmComponentCoreFunctionType = ({
  List<int> params,
  List<int> results,
});

typedef _WasmComponentCoreExportTypes = ({
  Map<String, _WasmComponentCoreFunctionType> functions,
  Map<String, int> memories,
});

T? _entryAt<T>(List<T?> entries, int? index) =>
    index == null || index < 0 || index >= entries.length
    ? null
    : entries[index];

enum WasmComponentCoreTypeDeclarationKind { import, type, alias, export }

final class WasmComponentCoreTypeDeclaration {
  const WasmComponentCoreTypeDeclaration({
    required this.kind,
    this.module,
    this.name,
    this.coreType,
    this.descriptor,
    this.alias,
  });

  final WasmComponentCoreTypeDeclarationKind kind;
  final String? module;
  final String? name;
  final WasmComponentCoreType? coreType;
  final WasmComponentCoreExternDescriptor? descriptor;
  final WasmComponentAlias? alias;
}

final class WasmComponentCoreExternDescriptor {
  const WasmComponentCoreExternDescriptor({
    required this.kind,
    this.typeIndex,
    this.limits,
    this.mutable,
  });

  final WasmComponentCoreSortKind kind;
  final int? typeIndex;
  final WasmLimits? limits;
  final bool? mutable;
}

enum WasmComponentValueDataKind {
  boolean,
  integer,
  floatingPoint,
  string,
  tuple,
  record,
  list,
  map,
  fixedList,
  variant,
  flags,
  enumeration,
  option,
  result,
  raw,
}

final class WasmComponentValueData {
  WasmComponentValueData({
    required this.kind,
    required this.rawBytes,
    this.boolean,
    this.integer,
    this.floatingPoint,
    this.string,
    this.items = const <WasmComponentValueData>[],
    this.runtimeItems,
    this.index,
    this.label,
    this.labels = const <String>[],
    this.associatedValue,
    this.associatedPayload,
    this.isSome,
    this.isOk,
  }) {
    if (associatedValue != null && associatedPayload != null) {
      throw ArgumentError(
        'A Wasm component value cannot have both associatedValue and '
        'associatedPayload.',
      );
    }
    if (runtimeItems != null && items.isNotEmpty) {
      throw ArgumentError(
        'A Wasm component value cannot have both static items and runtime '
        'items.',
      );
    }
  }

  final WasmComponentValueDataKind kind;
  final Uint8List rawBytes;
  final bool? boolean;
  final Object? integer;
  final double? floatingPoint;
  final String? string;
  final List<WasmComponentValueData> items;

  /// Composite items containing runtime-only values such as stream or future
  /// endpoints. Static composites continue to use [items].
  final List<Object?>? runtimeItems;

  /// Composite items regardless of whether they contain runtime-only values.
  List<Object?> get itemValues => runtimeItems ?? items;

  final int? index;
  final String? label;
  final List<String> labels;

  /// Nested statically representable component value data.
  ///
  /// Runtime-only payloads such as Component Model stream and future
  /// endpoints use [associatedPayload] instead.
  final WasmComponentValueData? associatedValue;

  /// Nested runtime payload that cannot be represented by
  /// [WasmComponentValueData], such as a stream or future endpoint.
  final Object? associatedPayload;

  /// The nested payload regardless of whether it is static or runtime-only.
  Object? get payload => associatedPayload ?? associatedValue;

  final bool? isSome;
  final bool? isOk;
}

final class WasmComponentValueDefinition {
  const WasmComponentValueDefinition({
    required this.type,
    required this.payloadSize,
    required this.rawBytes,
    required this.value,
  });

  final WasmComponentValueType type;
  final int payloadSize;
  final Uint8List rawBytes;
  final WasmComponentValueData value;
}

final class WasmComponentValidationError {
  const WasmComponentValidationError({
    required this.path,
    required this.message,
  });

  final String path;
  final String message;

  @override
  String toString() => '$path: $message';
}

enum _WasmComponentDefinitionEventKind {
  import,
  export,
  coreType,
  coreModule,
  coreInstance,
  component,
  instance,
  typeCount,
  type,
  alias,
  canonical,
  start,
  value,
}

enum WasmComponentDefinitionKind {
  import,
  export,
  coreType,
  coreModule,
  coreInstance,
  component,
  instance,
  typeCount,
  type,
  alias,
  canonical,
  start,
  value,
}

final class WasmComponentDefinitionEvent {
  const WasmComponentDefinitionEvent({required this.kind, required this.index});

  final WasmComponentDefinitionKind kind;
  final int index;
}

final class _WasmComponentDefinitionEvent {
  const _WasmComponentDefinitionEvent.import(this.index)
    : kind = _WasmComponentDefinitionEventKind.import;

  const _WasmComponentDefinitionEvent.export(this.index)
    : kind = _WasmComponentDefinitionEventKind.export;

  const _WasmComponentDefinitionEvent.coreType(this.index)
    : kind = _WasmComponentDefinitionEventKind.coreType;

  const _WasmComponentDefinitionEvent.coreModule(this.index)
    : kind = _WasmComponentDefinitionEventKind.coreModule;

  const _WasmComponentDefinitionEvent.coreInstance(this.index)
    : kind = _WasmComponentDefinitionEventKind.coreInstance;

  const _WasmComponentDefinitionEvent.component(this.index)
    : kind = _WasmComponentDefinitionEventKind.component;

  const _WasmComponentDefinitionEvent.instance(this.index)
    : kind = _WasmComponentDefinitionEventKind.instance;

  const _WasmComponentDefinitionEvent.typeCount(this.index)
    : kind = _WasmComponentDefinitionEventKind.typeCount;

  const _WasmComponentDefinitionEvent.type(this.index)
    : kind = _WasmComponentDefinitionEventKind.type;

  const _WasmComponentDefinitionEvent.alias(this.index)
    : kind = _WasmComponentDefinitionEventKind.alias;

  const _WasmComponentDefinitionEvent.canonical(this.index)
    : kind = _WasmComponentDefinitionEventKind.canonical;

  const _WasmComponentDefinitionEvent.start(this.index)
    : kind = _WasmComponentDefinitionEventKind.start;

  const _WasmComponentDefinitionEvent.value(this.index)
    : kind = _WasmComponentDefinitionEventKind.value;

  final _WasmComponentDefinitionEventKind kind;
  final int index;
}

final class _WasmComponentValueIndexEntry {
  _WasmComponentValueIndexEntry({
    required this.originPath,
    this.type,
    this.typeScope,
    this.requiresConsumption = true,
  });

  final String originPath;
  final WasmComponentValueType? type;
  final WasmComponentTypeScope? typeScope;
  bool consumed = false;
  final bool requiresConsumption;
}

final class _WasmComponentMaterializedIndexSpaces {
  const _WasmComponentMaterializedIndexSpaces({
    required this.typeDefinitions,
    required this.typeScope,
    required this.functionTypes,
    required this.functionTypeContexts,
    required this.valueTypes,
    required this.valueTypeScopes,
    required this.nestedComponents,
    required this.components,
    required this.instanceExports,
    required this.componentSignatures,
    required this.importedTypes,
    required this.importedInstances,
  });

  final List<WasmComponentTypeDefinition> typeDefinitions;
  final WasmComponentTypeScope typeScope;
  final List<WasmComponentFunctionType?> functionTypes;
  final List<WasmComponentFunctionTypeContext?> functionTypeContexts;
  final List<WasmComponentValueType?> valueTypes;
  final List<WasmComponentTypeScope?> valueTypeScopes;
  final List<WasmComponent> nestedComponents;
  final List<WasmComponent?> components;
  final List<_WasmComponentInstanceExportMap?> instanceExports;
  final List<_WasmComponentSignature?> componentSignatures;
  final Map<String, WasmComponentTypeDefinition> importedTypes;
  final Map<String, _WasmComponentInstanceExportMap?> importedInstances;
}

final class WasmComponentTypeScope {
  WasmComponentTypeScope._(this._definitions, [this._outerScopes = const []]);

  final List<WasmComponentTypeDefinitionContext> _definitions;
  final List<WasmComponentTypeScope> _outerScopes;

  int get length => _definitions.length;

  WasmComponentTypeDefinitionContext? definitionContextAt(int? index) {
    if (index == null || index < 0 || index >= _definitions.length) {
      return null;
    }
    return _definitions[index];
  }

  WasmComponentTypeDefinition? definitionAt(int? index) =>
      definitionContextAt(index)?.definition;

  List<WasmComponentTypeDefinition> get definitions =>
      List<WasmComponentTypeDefinition>.unmodifiable(
        _definitions.map((context) => context.definition),
      );
}

final class WasmComponentTypeDefinitionContext {
  const WasmComponentTypeDefinitionContext({
    required this.definition,
    required this.typeScope,
  });

  final WasmComponentTypeDefinition definition;
  final WasmComponentTypeScope typeScope;

  /// Local type indexes of an instance definition, retaining outer aliases.
  WasmComponentTypeScope? get instanceTypeScope => definition.instance == null
      ? null
      : _componentInstanceTypeContext(
          definition.instance!,
          typeScope.definitions,
          outerTypeScope: typeScope,
        ).typeScope;
}

final class WasmComponentFunctionTypeContext {
  const WasmComponentFunctionTypeContext({
    required this.functionType,
    required this.typeDefinitions,
    this.typeScope,
  });

  final WasmComponentFunctionType functionType;
  final List<WasmComponentTypeDefinition> typeDefinitions;
  final WasmComponentTypeScope? typeScope;
}

final class _WasmComponentInstanceExportEntry {
  const _WasmComponentInstanceExportEntry({
    required this.sort,
    this.function,
    this.functionContext,
    this.value,
    this.valueTypeScope,
    this.typeDefinition,
    this.typeDefinitionContext,
    this.instanceExports,
    this.componentSignature,
    this.component,
  });

  final WasmComponentSortIndex sort;
  final WasmComponentFunctionType? function;
  final WasmComponentFunctionTypeContext? functionContext;
  final WasmComponentValueType? value;
  final WasmComponentTypeScope? valueTypeScope;
  final WasmComponentTypeDefinition? typeDefinition;
  final WasmComponentTypeDefinitionContext? typeDefinitionContext;
  final _WasmComponentInstanceExportMap? instanceExports;
  final _WasmComponentSignature? componentSignature;
  final WasmComponent? component;
}

typedef _WasmComponentInstanceExportMap =
    Map<String, _WasmComponentInstanceExportEntry>;

typedef _WasmComponentSignature = ({
  _WasmComponentInstanceExportMap imports,
  _WasmComponentInstanceExportMap exports,
});

final class _WasmComponentCoreIndexCounts {
  var functions = 0;
  var tables = 0;
  var memories = 0;
  var globals = 0;
  var tags = 0;
  var types = 0;
  var modules = 0;
  var instances = 0;

  int count(WasmComponentCoreSortKind kind) {
    return switch (kind) {
      WasmComponentCoreSortKind.function => functions,
      WasmComponentCoreSortKind.table => tables,
      WasmComponentCoreSortKind.memory => memories,
      WasmComponentCoreSortKind.global => globals,
      WasmComponentCoreSortKind.tag => tags,
      WasmComponentCoreSortKind.type => types,
      WasmComponentCoreSortKind.module => modules,
      WasmComponentCoreSortKind.instance => instances,
    };
  }

  void add(WasmComponentCoreSortKind kind) {
    switch (kind) {
      case WasmComponentCoreSortKind.function:
        functions++;
      case WasmComponentCoreSortKind.table:
        tables++;
      case WasmComponentCoreSortKind.memory:
        memories++;
      case WasmComponentCoreSortKind.global:
        globals++;
      case WasmComponentCoreSortKind.tag:
        tags++;
      case WasmComponentCoreSortKind.type:
        types++;
      case WasmComponentCoreSortKind.module:
        modules++;
      case WasmComponentCoreSortKind.instance:
        instances++;
    }
  }
}

final class _WasmComponentOuterAliasScope {
  const _WasmComponentOuterAliasScope({
    required this.typeDefinitions,
    required this.typeScope,
    required this.coreModuleCount,
    required this.componentCount,
    this.components = const [],
    this.componentSignatures = const [],
  });

  final List<WasmComponentTypeDefinition> typeDefinitions;
  final WasmComponentTypeScope typeScope;
  final int coreModuleCount;
  final int componentCount;
  final List<WasmComponent?> components;
  final List<_WasmComponentSignature?> componentSignatures;

  int? count(WasmComponentSort sort) {
    if (sort.kind == WasmComponentSortKind.componentType) {
      return typeDefinitions.length;
    }
    if (sort.kind == WasmComponentSortKind.component) {
      return componentCount;
    }
    if (sort.kind == WasmComponentSortKind.core &&
        sort.coreKind == WasmComponentCoreSortKind.module) {
      return coreModuleCount;
    }
    return null;
  }

  WasmComponentTypeDefinition? typeDefinitionAt(int? index) {
    if (index == null || index < 0 || index >= typeDefinitions.length) {
      return null;
    }
    return typeDefinitions[index];
  }
}

final class _WasmComponentTypeAliasScope {
  const _WasmComponentTypeAliasScope({
    required this.definitions,
    required this.crossesComponentBoundary,
    this.typeScope,
  });

  final List<WasmComponentTypeDefinition> definitions;
  final bool crossesComponentBoundary;
  final WasmComponentTypeScope? typeScope;

  int get length => definitions.length;

  WasmComponentTypeDefinition operator [](int index) => definitions[index];
}

bool _componentTypeDefinitionNeedsFunctionIndexValidation(
  WasmComponentTypeDefinition type,
) {
  final resource = type.resource;
  return type.kind == WasmComponentTypeKind.resource &&
      resource != null &&
      (resource.destructorFunctionIndex != null ||
          resource.callbackFunctionIndex != null);
}

// Aliases and nested instances reuse the same validated code. A definition
// may be decoded for inspection before its function bodies are validated.
final class _CoreDefinition {
  _CoreDefinition(Uint8List bytes, WasmFeatureSet features) {
    module = WasmModule.decode(
      bytes,
      features: features,
      customSections: customSections,
    );
  }

  final customSections = <String, List<Uint8List>>{};
  late final WasmModule module;
  late final Module publicModule = interpreter.Module.fromValidated(
    compiled,
    customSections,
  );
  static final _features = WasmFeatureSet.layeredDefaults(
    profile: WasmFeatureProfile.full,
    additionalEnabled: const {'multi-memory', 'multi-table'},
  );
  late final ValidatedModule compiled = WasmValidator.validateModule(
    module,
    features: _features,
  );
}

extension ValidatedComponentModules on WasmComponent {
  ValidatedModule compiledCoreModule(int index) =>
      _coreDefinitions[index].compiled;
}

final class WasmComponent {
  WasmComponent._({
    required this.sections,
    required this.imports,
    required this.exports,
    required this.components,
    required List<_CoreDefinition> coreDefinitions,
    required this.coreTypes,
    required this.coreInstances,
    required this.instances,
    required this.aliases,
    required this.starts,
    required this.canonicalDefinitions,
    required this.typeDefinitions,
    required this.valueDefinitions,
    required List<_WasmComponentDefinitionEvent> definitionEvents,
    List<_WasmComponentOuterAliasScope> outerAliasScopes = const [],
  }) : _coreDefinitions = coreDefinitions,
       _definitionEvents = definitionEvents,
       _outerAliasScopes = outerAliasScopes;

  final List<WasmComponentSection> sections;
  final List<WasmComponentImport> imports;
  final List<WasmComponentExport> exports;
  final List<WasmComponent> components;
  final List<_CoreDefinition> _coreDefinitions;

  /// Returns the validated, reusable Core module at [index] in definition order.
  /// Throws [CompileError] for an invalid Core definition. Calling this method
  /// does not run any start functions or instantiate the enclosing component.
  Module coreModuleAt(int index) {
    try {
      return _coreDefinitions[index].publicModule;
    } on FormatException catch (error) {
      throw CompileError(error.message, cause: error);
    } on UnsupportedError catch (error) {
      throw CompileError(error.message ?? error.toString(), cause: error);
    }
  }

  /// Decoded interpreter metadata for inspection before validation.
  /// Use [coreModuleAt] to obtain a public [Module] for execution.
  late final List<WasmModule> coreModules = List.unmodifiable(
    _coreDefinitions.map((entry) => entry.module),
  );
  final List<WasmComponentCoreType> coreTypes;
  final List<WasmComponentCoreInstance> coreInstances;
  final List<WasmComponentInstance> instances;
  final List<WasmComponentAlias> aliases;
  final List<WasmComponentStart> starts;
  final List<WasmComponentCanonicalDefinition> canonicalDefinitions;
  final List<WasmComponentTypeDefinition> typeDefinitions;
  final List<WasmComponentValueDefinition> valueDefinitions;
  final List<_WasmComponentDefinitionEvent> _definitionEvents;
  final List<_WasmComponentOuterAliasScope> _outerAliasScopes;

  WasmComponent _withOuterAliasScopes(
    List<_WasmComponentOuterAliasScope> scopes,
  ) => WasmComponent._(
    sections: sections,
    imports: imports,
    exports: exports,
    components: components,
    coreDefinitions: _coreDefinitions,
    coreTypes: coreTypes,
    coreInstances: coreInstances,
    instances: instances,
    aliases: aliases,
    starts: starts,
    canonicalDefinitions: canonicalDefinitions,
    typeDefinitions: typeDefinitions,
    valueDefinitions: valueDefinitions,
    definitionEvents: _definitionEvents,
    outerAliasScopes: scopes,
  );

  /// Decoded definition events in component index-space order.
  List<WasmComponentDefinitionEvent> get definitionEvents =>
      List<WasmComponentDefinitionEvent>.unmodifiable(
        _definitionEvents.map(
          (event) => WasmComponentDefinitionEvent(
            kind: _publicDefinitionEventKind(event.kind),
            index: event.index,
          ),
        ),
      );

  late final _WasmComponentMaterializedIndexSpaces _indexSpaces =
      _buildComponentIndexSpaces();

  /// Locally materialized component type index definitions in definition order.
  ///
  /// This includes type-section definitions, component-type imports/exports,
  /// and component-type aliases of known instance exports that can be resolved
  /// without a parent component scope.
  List<WasmComponentTypeDefinition> get componentTypeIndexDefinitions =>
      _indexSpaces.typeDefinitions;

  /// Component type index entries paired with the scope used by their nested
  /// type references.
  WasmComponentTypeScope get componentTypeIndexScope => _indexSpaces.typeScope;

  /// Locally materialized component function index types in definition order.
  List<WasmComponentFunctionType?> get componentFunctionIndexTypes =>
      _indexSpaces.functionTypes;

  /// Component function types paired with the type scope that defines their
  /// parameter and result indexes.
  List<WasmComponentFunctionTypeContext?>
  get componentFunctionIndexTypeContexts => _indexSpaces.functionTypeContexts;

  /// A decoded child paired with its lexical context at the definition point.
  ///
  /// Validation and adapter planning retain the captured outer type identities.
  WasmComponent nestedComponentInContext(int index) =>
      _indexSpaces.nestedComponents[index];

  /// Locally materialized component value index types in definition order.
  List<WasmComponentValueType?> get componentValueIndexTypes =>
      _indexSpaces.valueTypes;

  _WasmComponentMaterializedIndexSpaces _buildComponentIndexSpaces() {
    final importedTypes = <String, WasmComponentTypeDefinition>{};
    final importedInstances = <String, _WasmComponentInstanceExportMap?>{};
    final visibleTypeDefinitions = <WasmComponentTypeDefinition>[];
    final visibleTypeDefinitionContexts =
        <WasmComponentTypeDefinitionContext>[];
    final visibleTypeScope = WasmComponentTypeScope._(
      visibleTypeDefinitionContexts,
      [for (final scope in _outerAliasScopes) scope.typeScope],
    );
    final nestedComponents = <WasmComponent>[];
    final visibleComponentEntries = <WasmComponent?>[];
    final visibleComponentSignatures = <_WasmComponentSignature?>[];
    final functionTypes = <WasmComponentFunctionType?>[];
    final functionTypeContexts = <WasmComponentFunctionTypeContext?>[];
    final valueTypes = <WasmComponentValueType?>[];
    final valueTypeScopes = <WasmComponentTypeScope?>[];
    final instanceExportMaps = <_WasmComponentInstanceExportMap?>[];
    var decodedTypeDefinitionCount = 0;
    var coreModuleCount = 0;

    void addVisibleType(
      WasmComponentTypeDefinition definition, {
      WasmComponentTypeDefinitionContext? context,
    }) {
      visibleTypeDefinitions.add(definition);
      visibleTypeDefinitionContexts.add(
        context ??
            WasmComponentTypeDefinitionContext(
              definition: definition,
              typeScope: visibleTypeScope,
            ),
      );
    }

    void includeDecodedTypeDefinitionsTo(int count) {
      if (count <= decodedTypeDefinitionCount) {
        return;
      }
      for (final definition in typeDefinitions.getRange(
        decodedTypeDefinitionCount,
        count,
      )) {
        addVisibleType(definition);
      }
      decodedTypeDefinitionCount = count;
    }

    void addStartResults(WasmComponentStart start) {
      final functionType = _componentFunctionTypeAt(
        functionTypes,
        start.functionIndex,
      );
      if (functionType == null) {
        valueTypes.addAll(
          List<WasmComponentValueType?>.filled(start.resultCount, null),
        );
        valueTypeScopes.addAll(
          List<WasmComponentTypeScope?>.filled(start.resultCount, null),
        );
        return;
      }
      final resultType = functionType.result;
      if (resultType != null) {
        valueTypes.add(resultType);
        valueTypeScopes.add(
          _componentFunctionTypeScopeAt(
            functionTypeContexts,
            start.functionIndex,
          ),
        );
      }
    }

    void addFunctionType(
      WasmComponentFunctionType? functionType,
      List<WasmComponentTypeDefinition>? definitions,
      WasmComponentTypeScope? typeScope,
    ) {
      functionTypes.add(functionType);
      functionTypeContexts.add(
        functionType == null || definitions == null
            ? null
            : WasmComponentFunctionTypeContext(
                functionType: functionType,
                typeDefinitions: List<WasmComponentTypeDefinition>.unmodifiable(
                  definitions,
                ),
                typeScope: typeScope,
              ),
      );
    }

    for (final event in _definitionEvents) {
      switch (event.kind) {
        case _WasmComponentDefinitionEventKind.import:
          final descriptor = imports[event.index].descriptor;
          if (descriptor.kind == WasmComponentExternKind.coreModule) {
            coreModuleCount++;
          } else if (descriptor.kind == WasmComponentExternKind.function) {
            final context = _componentFunctionTypeContextFromDefinitions(
              visibleTypeDefinitions,
              descriptor.typeIndex,
              typeScope: visibleTypeScope,
            );
            addFunctionType(
              context?.functionType,
              context?.typeDefinitions,
              context?.typeScope,
            );
          } else if (descriptor.kind == WasmComponentExternKind.value) {
            valueTypes.add(
              descriptor.boundKind == WasmComponentExternBoundKind.equality
                  ? _componentValueTypeAt(valueTypes, descriptor.valueIndex)
                  : descriptor.valueType,
            );
            valueTypeScopes.add(
              descriptor.boundKind == WasmComponentExternBoundKind.equality
                  ? _componentValueTypeScopeAt(
                      valueTypeScopes,
                      descriptor.valueIndex,
                    )
                  : visibleTypeScope,
            );
          } else if (descriptor.kind == WasmComponentExternKind.component) {
            visibleComponentEntries.add(null);
            visibleComponentSignatures.add(
              _componentImportSignature(descriptor, visibleTypeScope),
            );
          } else if (descriptor.kind == WasmComponentExternKind.instance) {
            instanceExportMaps.add(
              _componentImportInstanceExportTypeMap(
                descriptor,
                visibleTypeDefinitions,
                visibleTypeScope: visibleTypeScope,
              ),
            );
            importedInstances[imports[event.index].name] =
                instanceExportMaps.last;
          } else if (descriptor.kind == WasmComponentExternKind.componentType) {
            final introducedTypeDefinition =
                _componentTypeImportDefinitionIntroducedBy(
                  descriptor,
                  visibleTypeDefinitions,
                );
            if (introducedTypeDefinition != null) {
              importedTypes[imports[event.index].name] =
                  introducedTypeDefinition;
              addVisibleType(
                introducedTypeDefinition,
                context:
                    descriptor.boundKind ==
                        WasmComponentExternBoundKind.equality
                    ? visibleTypeScope.definitionContextAt(descriptor.typeIndex)
                    : null,
              );
            }
          }
        case _WasmComponentDefinitionEventKind.export:
          final export = exports[event.index];
          if (export.sort.kind == WasmComponentSortKind.core &&
              export.sort.coreKind == WasmComponentCoreSortKind.module) {
            coreModuleCount++;
          } else if (export.sort.kind == WasmComponentSortKind.function) {
            addFunctionType(
              _componentFunctionTypeAt(functionTypes, export.sort.index),
              _componentFunctionTypeDefinitionsAt(
                functionTypeContexts,
                export.sort.index,
              ),
              _componentFunctionTypeScopeAt(
                functionTypeContexts,
                export.sort.index,
              ),
            );
          } else if (export.sort.kind == WasmComponentSortKind.value) {
            valueTypes.add(
              _componentValueTypeAt(valueTypes, export.sort.index),
            );
            valueTypeScopes.add(
              _componentValueTypeScopeAt(valueTypeScopes, export.sort.index),
            );
          } else if (export.sort.kind == WasmComponentSortKind.component) {
            visibleComponentEntries.add(
              _componentAt(visibleComponentEntries, export.sort.index),
            );
            visibleComponentSignatures.add(
              _entryAt(visibleComponentSignatures, export.sort.index),
            );
          } else if (export.sort.kind == WasmComponentSortKind.instance) {
            instanceExportMaps.add(
              _componentExportMapAt(instanceExportMaps, export.sort.index),
            );
          } else if (export.sort.kind == WasmComponentSortKind.componentType) {
            final exportedTypeDefinition = _componentTypeDefinitionAt(
              visibleTypeDefinitions,
              export.sort.index,
            );
            if (exportedTypeDefinition != null) {
              addVisibleType(
                exportedTypeDefinition,
                context: visibleTypeScope.definitionContextAt(
                  export.sort.index,
                ),
              );
            }
          }
        case _WasmComponentDefinitionEventKind.component:
          final child = components[event.index]._withOuterAliasScopes([
            _WasmComponentOuterAliasScope(
              typeDefinitions: List.unmodifiable(visibleTypeDefinitions),
              typeScope: WasmComponentTypeScope._(
                List.unmodifiable(visibleTypeDefinitionContexts),
                visibleTypeScope._outerScopes,
              ),
              coreModuleCount: coreModuleCount,
              componentCount: visibleComponentEntries.length,
              components: List.unmodifiable(visibleComponentEntries),
              componentSignatures: List.unmodifiable(
                visibleComponentSignatures,
              ),
            ),
            ..._outerAliasScopes,
          ]);
          nestedComponents.add(child);
          visibleComponentEntries.add(child);
          visibleComponentSignatures.add(_componentSignature(child));
        case _WasmComponentDefinitionEventKind.instance:
          instanceExportMaps.add(
            _componentInstanceExportTypeMap(
              instances[event.index],
              visibleTypeDefinitions,
              visibleComponentEntries,
              functionTypes,
              functionTypeContexts,
              valueTypes,
              valueTypeScopes,
              visibleTypeScope,
              instanceExportMaps,
              visibleComponentSignatures,
            ),
          );
        case _WasmComponentDefinitionEventKind.alias:
          final alias = aliases[event.index];
          final aliasEntry = _componentInstanceExportAliasEntry(
            alias,
            instanceExportMaps,
          );
          if (alias.sort.kind == WasmComponentSortKind.core &&
              alias.sort.coreKind == WasmComponentCoreSortKind.module) {
            coreModuleCount++;
          } else if (alias.sort.kind == WasmComponentSortKind.function) {
            addFunctionType(
              aliasEntry?.function,
              aliasEntry?.functionContext?.typeDefinitions,
              aliasEntry?.functionContext?.typeScope,
            );
          } else if (alias.sort.kind == WasmComponentSortKind.value) {
            valueTypes.add(aliasEntry?.value);
            valueTypeScopes.add(aliasEntry?.valueTypeScope);
          } else if (alias.sort.kind == WasmComponentSortKind.componentType) {
            final typeDefinitionContext =
                aliasEntry?.typeDefinitionContext ??
                _componentTypeDeclarationAliasContext(alias, [
                  visibleTypeScope,
                  ...visibleTypeScope._outerScopes,
                ]);
            final typeDefinition =
                typeDefinitionContext?.definition ?? aliasEntry?.typeDefinition;
            if (typeDefinition != null) {
              addVisibleType(typeDefinition, context: typeDefinitionContext);
            }
          } else if (alias.sort.kind == WasmComponentSortKind.component) {
            final depth = alias.target.componentDepth;
            final outer =
                alias.target.kind == WasmComponentAliasTargetKind.outer;
            final scope =
                outer &&
                    depth != null &&
                    depth > 0 &&
                    depth <= _outerAliasScopes.length
                ? _outerAliasScopes[depth - 1]
                : null;
            visibleComponentEntries.add(
              outer
                  ? _componentAt(
                      depth == 0
                          ? visibleComponentEntries
                          : scope?.components ?? [],
                      alias.target.index,
                    )
                  : aliasEntry?.component,
            );
            visibleComponentSignatures.add(
              outer
                  ? _entryAt(
                      depth == 0
                          ? visibleComponentSignatures
                          : scope?.componentSignatures ?? [],
                      alias.target.index,
                    )
                  : aliasEntry?.componentSignature,
            );
          } else if (alias.sort.kind == WasmComponentSortKind.instance) {
            instanceExportMaps.add(aliasEntry?.instanceExports);
          }
        case _WasmComponentDefinitionEventKind.canonical:
          final definition = canonicalDefinitions[event.index];
          if (definition.kind == WasmComponentCanonicalKind.lift) {
            final context = _componentFunctionTypeContextFromDefinitions(
              visibleTypeDefinitions,
              definition.typeIndex,
              typeScope: visibleTypeScope,
            );
            addFunctionType(
              context?.functionType,
              context?.typeDefinitions,
              context?.typeScope,
            );
          }
        case _WasmComponentDefinitionEventKind.start:
          addStartResults(starts[event.index]);
        case _WasmComponentDefinitionEventKind.value:
          valueTypes.add(valueDefinitions[event.index].type);
          valueTypeScopes.add(visibleTypeScope);
        case _WasmComponentDefinitionEventKind.typeCount:
          includeDecodedTypeDefinitionsTo(event.index);
        case _WasmComponentDefinitionEventKind.coreModule:
          coreModuleCount++;
        default:
          break;
      }
    }

    return _WasmComponentMaterializedIndexSpaces(
      typeDefinitions: List<WasmComponentTypeDefinition>.unmodifiable(
        visibleTypeDefinitions,
      ),
      typeScope: visibleTypeScope,
      functionTypes: List<WasmComponentFunctionType?>.unmodifiable(
        functionTypes,
      ),
      functionTypeContexts:
          List<WasmComponentFunctionTypeContext?>.unmodifiable(
            functionTypeContexts,
          ),
      valueTypes: List<WasmComponentValueType?>.unmodifiable(valueTypes),
      valueTypeScopes: List<WasmComponentTypeScope?>.unmodifiable(
        valueTypeScopes,
      ),
      nestedComponents: List.unmodifiable(nestedComponents),
      components: List.unmodifiable(visibleComponentEntries),
      instanceExports: List.unmodifiable(instanceExportMaps),
      componentSignatures: List.unmodifiable(visibleComponentSignatures),
      importedTypes: Map.unmodifiable(importedTypes),
      importedInstances: Map.unmodifiable(importedInstances),
    );
  }

  List<WasmComponentValidationError> validate() =>
      _validate(outerAliasScopes: _outerAliasScopes);

  List<WasmComponentValidationError> _validate({
    List<_WasmComponentOuterAliasScope> outerAliasScopes =
        const <_WasmComponentOuterAliasScope>[],
  }) {
    final errors = <WasmComponentValidationError>[];
    final context = _WasmComponentValidationContext(
      typeDefinitions: typeDefinitions,
      coreTypes: coreTypes,
      outerAliasScopes: outerAliasScopes,
      errors: errors,
    );
    context.validateDefinitionEvents(
      _definitionEvents,
      imports: imports,
      exports: exports,
      coreInstances: coreInstances,
      coreModules: _coreDefinitions,
      instances: instances,
      aliases: aliases,
      canonicalDefinitions: canonicalDefinitions,
      components: components,
      starts: starts,
      valueDefinitions: valueDefinitions,
    );
    return List.unmodifiable(errors);
  }

  static bool hasComponentPreamble(List<int> bytes) {
    return bytes.length >= 8 &&
        bytes[0] == 0x00 &&
        bytes[1] == 0x61 &&
        bytes[2] == 0x73 &&
        bytes[3] == 0x6d &&
        bytes[4] == 0x0d &&
        bytes[5] == 0x00 &&
        bytes[6] == 0x01 &&
        bytes[7] == 0x00;
  }

  static WasmComponent decode(
    Uint8List bytes, {
    WasmFeatureSet features = const WasmFeatureSet(componentModel: true),
  }) {
    if (!features.componentModel) {
      throw UnsupportedError(
        'Component model decoding requires the component-model feature.',
      );
    }

    final reader = ByteReader(bytes);
    final magic = reader.readBytes(4);
    if (magic[0] != 0x00 ||
        magic[1] != 0x61 ||
        magic[2] != 0x73 ||
        magic[3] != 0x6d) {
      throw const FormatException('Invalid Wasm component magic number.');
    }

    final version = reader.readBytes(2);
    if (version[0] != 0x0d || version[1] != 0x00) {
      throw const FormatException('Unsupported Wasm component version.');
    }

    final layer = reader.readBytes(2);
    if (layer[0] != 0x01 || layer[1] != 0x00) {
      throw const FormatException('Unsupported Wasm component layer.');
    }

    final sections = <WasmComponentSection>[];
    final imports = <WasmComponentImport>[];
    final exports = <WasmComponentExport>[];
    final components = <WasmComponent>[];
    final coreModules = <_CoreDefinition>[];
    final coreTypes = <WasmComponentCoreType>[];
    final coreInstances = <WasmComponentCoreInstance>[];
    final instances = <WasmComponentInstance>[];
    final aliases = <WasmComponentAlias>[];
    final starts = <WasmComponentStart>[];
    final canonicalDefinitions = <WasmComponentCanonicalDefinition>[];
    final typeDefinitions = <WasmComponentTypeDefinition>[];
    final valueDefinitions = <WasmComponentValueDefinition>[];
    final definitionEvents = <_WasmComponentDefinitionEvent>[];
    while (!reader.isEOF) {
      final sectionOffset = reader.offset;
      final sectionId = reader.readByte();
      if (sectionId > 12) {
        throw FormatException(
          'Unsupported Wasm component section id: 0x${sectionId.toRadixString(16)}.',
        );
      }

      final payloadSize = reader.readVarUint32();
      final payloadOffset = reader.offset;
      final payload = reader.readBytes(payloadSize);
      sections.add(
        WasmComponentSection(
          id: sectionId,
          offset: sectionOffset,
          payloadOffset: payloadOffset,
          payloadSize: payloadSize,
          customName: sectionId == 0 ? _customSectionName(payload) : null,
        ),
      );
      switch (sectionId) {
        case _coreModuleSectionId:
          coreModules.add(_CoreDefinition(payload, features));
          definitionEvents.add(
            _WasmComponentDefinitionEvent.coreModule(coreModules.length - 1),
          );
        case _coreInstanceSectionId:
          final decodedCoreInstances = _decodeCoreInstances(payload);
          for (final coreInstance in decodedCoreInstances) {
            coreInstances.add(coreInstance);
            definitionEvents.add(
              _WasmComponentDefinitionEvent.coreInstance(
                coreInstances.length - 1,
              ),
            );
          }
        case _coreTypeSectionId:
          final decodedCoreTypes = _decodeCoreTypes(payload);
          for (final coreType in decodedCoreTypes) {
            coreTypes.add(coreType);
            definitionEvents.add(
              _WasmComponentDefinitionEvent.coreType(coreTypes.length - 1),
            );
          }
        case _componentSectionId:
          components.add(WasmComponent.decode(payload, features: features));
          definitionEvents.add(
            _WasmComponentDefinitionEvent.component(components.length - 1),
          );
        case _instanceSectionId:
          final decodedInstances = _decodeInstances(payload);
          for (final instance in decodedInstances) {
            instances.add(instance);
            definitionEvents.add(
              _WasmComponentDefinitionEvent.instance(instances.length - 1),
            );
          }
        case _aliasSectionId:
          final decodedAliases = _decodeAliases(payload);
          for (final alias in decodedAliases) {
            aliases.add(alias);
            definitionEvents.add(
              _WasmComponentDefinitionEvent.alias(aliases.length - 1),
            );
          }
        case _typeSectionId:
          final decodedTypeDefinitions = _decodeTypeDefinitions(payload);
          for (final typeDefinition in decodedTypeDefinitions) {
            typeDefinitions.add(typeDefinition);
            if (_componentTypeDefinitionNeedsFunctionIndexValidation(
              typeDefinition,
            )) {
              definitionEvents.add(
                _WasmComponentDefinitionEvent.type(typeDefinitions.length - 1),
              );
            }
          }
          if (decodedTypeDefinitions.isNotEmpty) {
            definitionEvents.add(
              _WasmComponentDefinitionEvent.typeCount(typeDefinitions.length),
            );
          }
        case _canonicalSectionId:
          final decodedCanonicalDefinitions = _decodeCanonicalDefinitions(
            payload,
          );
          for (final canonicalDefinition in decodedCanonicalDefinitions) {
            canonicalDefinitions.add(canonicalDefinition);
            definitionEvents.add(
              _WasmComponentDefinitionEvent.canonical(
                canonicalDefinitions.length - 1,
              ),
            );
          }
        case _startSectionId:
          starts.add(_decodeStart(payload));
          definitionEvents.add(
            _WasmComponentDefinitionEvent.start(starts.length - 1),
          );
        case _importSectionId:
          final decodedImports = _decodeImports(payload);
          for (final import in decodedImports) {
            imports.add(import);
            definitionEvents.add(
              _WasmComponentDefinitionEvent.import(imports.length - 1),
            );
          }
        case _exportSectionId:
          final decodedExports = _decodeExports(payload);
          for (final export in decodedExports) {
            exports.add(export);
            definitionEvents.add(
              _WasmComponentDefinitionEvent.export(exports.length - 1),
            );
          }
        case _valueSectionId:
          final decodedValueDefinitions = _decodeValueDefinitions(
            payload,
            typeDefinitions,
          );
          for (final valueDefinition in decodedValueDefinitions) {
            valueDefinitions.add(valueDefinition);
            definitionEvents.add(
              _WasmComponentDefinitionEvent.value(valueDefinitions.length - 1),
            );
          }
      }
    }

    return WasmComponent._(
      sections: List.unmodifiable(sections),
      imports: List.unmodifiable(imports),
      exports: List.unmodifiable(exports),
      components: List.unmodifiable(components),
      coreDefinitions: List.unmodifiable(coreModules),
      coreTypes: List.unmodifiable(coreTypes),
      coreInstances: List.unmodifiable(coreInstances),
      instances: List.unmodifiable(instances),
      aliases: List.unmodifiable(aliases),
      starts: List.unmodifiable(starts),
      canonicalDefinitions: List.unmodifiable(canonicalDefinitions),
      typeDefinitions: List.unmodifiable(typeDefinitions),
      valueDefinitions: List.unmodifiable(valueDefinitions),
      definitionEvents: List.unmodifiable(definitionEvents),
    );
  }

  static String _customSectionName(Uint8List payload) {
    final reader = ByteReader(payload);
    final name = reader.readName();
    reader.readRemainingBytes();
    return name;
  }
}

WasmComponentDefinitionKind _publicDefinitionEventKind(
  _WasmComponentDefinitionEventKind kind,
) {
  return switch (kind) {
    _WasmComponentDefinitionEventKind.import =>
      WasmComponentDefinitionKind.import,
    _WasmComponentDefinitionEventKind.export =>
      WasmComponentDefinitionKind.export,
    _WasmComponentDefinitionEventKind.coreType =>
      WasmComponentDefinitionKind.coreType,
    _WasmComponentDefinitionEventKind.coreModule =>
      WasmComponentDefinitionKind.coreModule,
    _WasmComponentDefinitionEventKind.coreInstance =>
      WasmComponentDefinitionKind.coreInstance,
    _WasmComponentDefinitionEventKind.component =>
      WasmComponentDefinitionKind.component,
    _WasmComponentDefinitionEventKind.instance =>
      WasmComponentDefinitionKind.instance,
    _WasmComponentDefinitionEventKind.typeCount =>
      WasmComponentDefinitionKind.typeCount,
    _WasmComponentDefinitionEventKind.type => WasmComponentDefinitionKind.type,
    _WasmComponentDefinitionEventKind.alias =>
      WasmComponentDefinitionKind.alias,
    _WasmComponentDefinitionEventKind.canonical =>
      WasmComponentDefinitionKind.canonical,
    _WasmComponentDefinitionEventKind.start =>
      WasmComponentDefinitionKind.start,
    _WasmComponentDefinitionEventKind.value =>
      WasmComponentDefinitionKind.value,
  };
}

const int _importSectionId = 10;
const int _exportSectionId = 11;
const int _componentSectionId = 4;
const int _coreModuleSectionId = 1;
const int _coreInstanceSectionId = 2;
const int _coreTypeSectionId = 3;
const int _instanceSectionId = 5;
const int _aliasSectionId = 6;
const int _typeSectionId = 7;
const int _canonicalSectionId = 8;
const int _startSectionId = 9;
const int _valueSectionId = 12;

WasmComponentTypeDefinition? _componentTypeImportDefinitionIntroducedBy(
  WasmComponentExternDescriptor descriptor,
  List<WasmComponentTypeDefinition> visibleTypeDefinitions,
) {
  if (descriptor.kind != WasmComponentExternKind.componentType) {
    return null;
  }
  if (descriptor.boundKind == WasmComponentExternBoundKind.subtypeResource) {
    return _newAbstractResourceTypeDefinition();
  }
  if (descriptor.boundKind != WasmComponentExternBoundKind.equality) {
    return null;
  }
  return _componentTypeDefinitionAt(
    visibleTypeDefinitions,
    descriptor.typeIndex,
  );
}

WasmComponentTypeDefinition? _componentTypeDefinitionAt(
  List<WasmComponentTypeDefinition> definitions,
  int? typeIndex,
) {
  if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
    return null;
  }
  return definitions[typeIndex];
}

_WasmComponentInstanceExportMap? _componentInstanceExportTypeMap(
  WasmComponentInstance instance,
  List<WasmComponentTypeDefinition> visibleTypeDefinitions,
  List<WasmComponent?> visibleComponentEntries,
  List<WasmComponentFunctionType?> functionTypes,
  List<WasmComponentFunctionTypeContext?> functionTypeContexts,
  List<WasmComponentValueType?> valueTypes,
  List<WasmComponentTypeScope?> valueTypeScopes,
  WasmComponentTypeScope? visibleTypeScope,
  List<_WasmComponentInstanceExportMap?> instanceExportMaps,
  List<_WasmComponentSignature?> componentSignatures,
) {
  switch (instance.kind) {
    case WasmComponentInstanceKind.inlineExports:
      return <String, _WasmComponentInstanceExportEntry>{
        for (final export in instance.exports)
          export.name: _WasmComponentInstanceExportEntry(
            sort: export.sort,
            instanceExports: export.sort.kind == WasmComponentSortKind.instance
                ? _componentExportMapAt(instanceExportMaps, export.sort.index)
                : null,
            componentSignature:
                export.sort.kind == WasmComponentSortKind.component
                ? _entryAt(componentSignatures, export.sort.index)
                : null,
            component: export.sort.kind == WasmComponentSortKind.component
                ? _componentAt(visibleComponentEntries, export.sort.index)
                : null,
            function: export.sort.kind == WasmComponentSortKind.function
                ? _componentFunctionTypeAt(functionTypes, export.sort.index)
                : null,
            functionContext: export.sort.kind == WasmComponentSortKind.function
                ? _componentFunctionTypeContextAt(
                    functionTypeContexts,
                    export.sort.index,
                  )
                : null,
            value: export.sort.kind == WasmComponentSortKind.value
                ? _componentValueTypeAt(valueTypes, export.sort.index)
                : null,
            valueTypeScope: export.sort.kind == WasmComponentSortKind.value
                ? _componentValueTypeScopeAt(valueTypeScopes, export.sort.index)
                : null,
            typeDefinition: _componentTypeSortIndexDefinition(
              export.sort,
              visibleTypeDefinitions,
            ),
            typeDefinitionContext: visibleTypeScope?.definitionContextAt(
              export.sort.kind == WasmComponentSortKind.componentType
                  ? export.sort.index
                  : null,
            ),
          ),
      };
    case WasmComponentInstanceKind.instantiate:
      final signature = _entryAt(componentSignatures, instance.componentIndex);
      if (signature == null) return null;
      return _componentInstantiatedExportTypeMap(
        signature,
        instance,
        visibleTypeDefinitions,
        instanceExportMaps,
      );
  }
}

_WasmComponentInstanceExportMap? _componentExportMapAt(
  List<_WasmComponentInstanceExportMap?> maps,
  int? index,
) => index != null && index >= 0 && index < maps.length ? maps[index] : null;

WasmComponent? _componentAt(
  List<WasmComponent?> components,
  int? componentIndex,
) {
  if (componentIndex == null ||
      componentIndex < 0 ||
      componentIndex >= components.length) {
    return null;
  }
  return components[componentIndex];
}

_WasmComponentSignature _componentSignature(WasmComponent component) {
  final scope = component.componentTypeIndexScope;
  return (
    imports: {
      for (final import in component.imports)
        import.name: _WasmComponentInstanceExportEntry(
          sort: _componentSortIndexForExternDescriptor(import.descriptor),
          typeDefinition: component._indexSpaces.importedTypes[import.name],
          typeDefinitionContext:
              import.descriptor.kind == WasmComponentExternKind.componentType &&
                  import.descriptor.boundKind ==
                      WasmComponentExternBoundKind.equality
              ? scope.definitionContextAt(import.descriptor.typeIndex)
              : null,
          functionContext:
              import.descriptor.kind == WasmComponentExternKind.function
              ? _componentFunctionTypeContextFromDefinitions(
                  scope.definitions,
                  import.descriptor.typeIndex,
                  typeScope: scope,
                )
              : null,
          instanceExports:
              component._indexSpaces.importedInstances[import.name],
          componentSignature:
              import.descriptor.kind == WasmComponentExternKind.component
              ? _componentImportSignature(import.descriptor, scope)
              : null,
          value: import.descriptor.valueType,
          valueTypeScope: scope,
        ),
    },
    exports: _componentExportTypeMap(component),
  );
}

_WasmComponentInstanceExportMap _componentExportTypeMap(
  WasmComponent component,
) {
  return <String, _WasmComponentInstanceExportEntry>{
    for (final export in component.exports)
      export.name: _WasmComponentInstanceExportEntry(
        sort: export.sort,
        component: export.sort.kind == WasmComponentSortKind.component
            ? _componentAt(component._indexSpaces.components, export.sort.index)
            : null,
        instanceExports: export.sort.kind == WasmComponentSortKind.instance
            ? _componentExportMapAt(
                component._indexSpaces.instanceExports,
                export.sort.index,
              )
            : null,
        componentSignature: export.sort.kind == WasmComponentSortKind.component
            ? _entryAt(
                component._indexSpaces.componentSignatures,
                export.sort.index,
              )
            : null,
        function: export.sort.kind == WasmComponentSortKind.function
            ? _componentFunctionTypeAt(
                component.componentFunctionIndexTypes,
                export.sort.index,
              )
            : null,
        functionContext: export.sort.kind == WasmComponentSortKind.function
            ? _componentFunctionTypeContextAt(
                component.componentFunctionIndexTypeContexts,
                export.sort.index,
              )
            : null,
        value: export.sort.kind == WasmComponentSortKind.value
            ? _componentValueTypeAt(
                component.componentValueIndexTypes,
                export.sort.index,
              )
            : null,
        valueTypeScope: export.sort.kind == WasmComponentSortKind.value
            ? _componentValueTypeScopeAt(
                component._indexSpaces.valueTypeScopes,
                export.sort.index,
              )
            : null,
        typeDefinition: _componentTypeSortIndexDefinition(
          export.sort,
          component.componentTypeIndexDefinitions,
        ),
        typeDefinitionContext: component.componentTypeIndexScope
            .definitionContextAt(
              export.sort.kind == WasmComponentSortKind.componentType
                  ? export.sort.index
                  : null,
            ),
      ),
  };
}

_WasmComponentInstanceExportMap _componentInstantiatedExportTypeMap(
  _WasmComponentSignature signature,
  WasmComponentInstance instance,
  List<WasmComponentTypeDefinition> visibleTypes,
  List<_WasmComponentInstanceExportMap?> visibleInstances,
) {
  final bindings = <WasmComponentTypeDefinition, WasmComponentTypeDefinition>{};
  void bindInstance(
    _WasmComponentInstanceExportMap? expected,
    _WasmComponentInstanceExportMap? actual,
  ) {
    if (expected == null || actual == null) return;
    for (final entry in expected.entries) {
      final supplied = actual[entry.key];
      final type = entry.value.typeDefinition;
      if (type?.resource != null &&
          supplied?.typeDefinition?.resource != null) {
        bindings[type!] = supplied!.typeDefinition!;
      }
      bindInstance(entry.value.instanceExports, supplied?.instanceExports);
    }
  }

  for (final argument in instance.arguments) {
    if (argument.sort.kind == WasmComponentSortKind.componentType) {
      final expected = signature.imports[argument.name]?.typeDefinition;
      final actual = _componentTypeDefinitionAt(
        visibleTypes,
        argument.sort.index,
      );
      if (expected?.resource != null && actual?.resource != null) {
        bindings[expected!] = actual!;
      }
    } else if (argument.sort.kind == WasmComponentSortKind.instance) {
      bindInstance(
        signature.imports[argument.name]?.instanceExports,
        _componentExportMapAt(visibleInstances, argument.sort.index),
      );
    }
  }
  void freshenExportedResources(_WasmComponentInstanceExportMap exports) {
    for (final entry in exports.values) {
      final type = entry.typeDefinition;
      if (type?.resource?.isAbstract ?? false) {
        bindings.putIfAbsent(type!, _newAbstractResourceTypeDefinition);
      }
      final nested = entry.instanceExports;
      if (nested != null) freshenExportedResources(nested);
    }
  }

  freshenExportedResources(signature.exports);
  return _WasmComponentTypeSubstitution(bindings).exports(signature.exports);
}

/// One instantiation substitutes imported resources and freshens defined ones.
final class _WasmComponentTypeSubstitution {
  _WasmComponentTypeSubstitution(this.resources) {
    for (final actual in resources.values.toList()) {
      resources[actual] = actual;
    }
  }

  final Map<WasmComponentTypeDefinition, WasmComponentTypeDefinition> resources;
  final _scopes = <WasmComponentTypeScope, WasmComponentTypeScope>{};

  WasmComponentTypeDefinition definition(WasmComponentTypeDefinition original) {
    if (original.resource == null) return original;
    return resources.putIfAbsent(
      original,
      () => original.resource!.isAbstract
          ? original
          : WasmComponentTypeDefinition(
              kind: original.kind,
              resource: original.resource,
            ),
    );
  }

  WasmComponentTypeScope scope(WasmComponentTypeScope original) {
    final cached = _scopes[original];
    if (cached != null) return cached;
    final definitions = <WasmComponentTypeDefinitionContext>[];
    final outerScopes = <WasmComponentTypeScope>[];
    final result = WasmComponentTypeScope._(definitions, outerScopes);
    _scopes[original] = result;
    definitions.addAll(original._definitions.map(context));
    outerScopes.addAll(original._outerScopes.map(scope));
    return result;
  }

  WasmComponentTypeDefinitionContext context(
    WasmComponentTypeDefinitionContext original,
  ) => WasmComponentTypeDefinitionContext(
    definition: definition(original.definition),
    typeScope: scope(original.typeScope),
  );

  WasmComponentFunctionTypeContext? function(
    WasmComponentFunctionTypeContext? original,
  ) {
    if (original == null || original.typeScope == null) return original;
    final substituted = scope(original.typeScope!);
    return WasmComponentFunctionTypeContext(
      functionType: original.functionType,
      typeDefinitions: substituted.definitions,
      typeScope: substituted,
    );
  }

  _WasmComponentInstanceExportMap exports(
    _WasmComponentInstanceExportMap original,
  ) => {
    for (final entry in original.entries)
      entry.key: _WasmComponentInstanceExportEntry(
        sort: entry.value.sort,
        function: entry.value.function,
        functionContext: function(entry.value.functionContext),
        value: entry.value.value,
        valueTypeScope: entry.value.valueTypeScope == null
            ? null
            : scope(entry.value.valueTypeScope!),
        typeDefinition: entry.value.typeDefinition == null
            ? null
            : definition(entry.value.typeDefinition!),
        typeDefinitionContext: entry.value.typeDefinitionContext == null
            ? null
            : context(entry.value.typeDefinitionContext!),
        instanceExports: entry.value.instanceExports == null
            ? null
            : exports(entry.value.instanceExports!),
        componentSignature: entry.value.componentSignature == null
            ? null
            : (
                imports: exports(entry.value.componentSignature!.imports),
                exports: exports(entry.value.componentSignature!.exports),
              ),
        component: entry.value.component,
      ),
  };
}

_WasmComponentSignature? _componentImportSignature(
  WasmComponentExternDescriptor descriptor,
  WasmComponentTypeScope scope,
) {
  final context = scope.definitionContextAt(descriptor.typeIndex);
  final type = context?.definition.component;
  if (type == null) return null;
  final signature = _componentInstanceTypeContext(
    WasmComponentInstanceType(declarations: type.declarations),
    context!.typeScope.definitions,
    outerTypeScope: context.typeScope,
  );
  return (imports: signature.imports, exports: signature.exports);
}

_WasmComponentInstanceExportMap? _componentImportInstanceExportTypeMap(
  WasmComponentExternDescriptor descriptor,
  List<WasmComponentTypeDefinition> visibleTypeDefinitions, {
  WasmComponentTypeScope? visibleTypeScope,
}) {
  if (descriptor.kind != WasmComponentExternKind.instance) {
    return null;
  }
  final typeIndex = descriptor.typeIndex;
  if (typeIndex == null ||
      typeIndex < 0 ||
      typeIndex >= visibleTypeDefinitions.length) {
    return null;
  }
  final definitionContext = visibleTypeScope?.definitionContextAt(typeIndex);
  final type =
      definitionContext?.definition ?? visibleTypeDefinitions[typeIndex];
  final instance = type.instance;
  if (type.kind != WasmComponentTypeKind.instance || instance == null) {
    return null;
  }
  final outerTypeScope = definitionContext?.typeScope ?? visibleTypeScope;
  return _componentInstanceTypeExportTypeMap(
    instance,
    outerTypeScope?.definitions ?? visibleTypeDefinitions,
    outerTypeScope: outerTypeScope,
  );
}

_WasmComponentInstanceExportMap _componentInstanceTypeExportTypeMap(
  WasmComponentInstanceType instance,
  List<WasmComponentTypeDefinition> outerTypeDefinitions, {
  WasmComponentTypeScope? outerTypeScope,
}) => _componentInstanceTypeContext(
  instance,
  outerTypeDefinitions,
  outerTypeScope: outerTypeScope,
).exports;

({
  _WasmComponentInstanceExportMap imports,
  _WasmComponentInstanceExportMap exports,
  WasmComponentTypeScope typeScope,
})
_componentInstanceTypeContext(
  WasmComponentInstanceType instance,
  List<WasmComponentTypeDefinition> outerTypeDefinitions, {
  WasmComponentTypeScope? outerTypeScope,
}) {
  final localTypeDefinitions = <WasmComponentTypeDefinition>[];
  final localTypeDefinitionContexts = <WasmComponentTypeDefinitionContext>[];
  final outerTypeDefinitionContexts = <WasmComponentTypeDefinitionContext>[];
  final effectiveOuterTypeScope =
      outerTypeScope ?? WasmComponentTypeScope._(outerTypeDefinitionContexts);
  final localTypeScope = WasmComponentTypeScope._(localTypeDefinitionContexts, [
    effectiveOuterTypeScope,
    ...effectiveOuterTypeScope._outerScopes,
  ]);
  if (outerTypeScope == null) {
    for (final definition in outerTypeDefinitions) {
      outerTypeDefinitionContexts.add(
        WasmComponentTypeDefinitionContext(
          definition: definition,
          typeScope: effectiveOuterTypeScope,
        ),
      );
    }
  }
  final localFunctionTypeContexts = <WasmComponentFunctionTypeContext?>[];
  final imports = <String, _WasmComponentInstanceExportEntry>{};
  final exports = <String, _WasmComponentInstanceExportEntry>{};
  final typeScopes = <_WasmComponentTypeAliasScope>[
    _WasmComponentTypeAliasScope(
      definitions: localTypeDefinitions,
      crossesComponentBoundary: false,
    ),
    _WasmComponentTypeAliasScope(
      definitions: effectiveOuterTypeScope.definitions,
      crossesComponentBoundary: true,
    ),
    for (final scope in effectiveOuterTypeScope._outerScopes)
      _WasmComponentTypeAliasScope(
        definitions: scope.definitions,
        crossesComponentBoundary: true,
        typeScope: scope,
      ),
  ];
  final contextScopes = <WasmComponentTypeScope>[
    localTypeScope,
    effectiveOuterTypeScope,
    ...effectiveOuterTypeScope._outerScopes,
  ];

  void addLocalType(
    WasmComponentTypeDefinition type, {
    WasmComponentFunctionTypeContext? functionContext,
    WasmComponentTypeDefinitionContext? definitionContext,
  }) {
    localTypeDefinitions.add(type);
    localTypeDefinitionContexts.add(
      definitionContext ??
          WasmComponentTypeDefinitionContext(
            definition: type,
            typeScope: localTypeScope,
          ),
    );
    localFunctionTypeContexts.add(
      functionContext ??
          (type.kind == WasmComponentTypeKind.function
              ? _componentFunctionTypeContextFromDefinitions(
                  localTypeDefinitions,
                  localTypeDefinitions.length - 1,
                  typeScope: localTypeScope,
                )
              : null),
    );
  }

  for (final declaration in instance.declarations) {
    switch (declaration.kind) {
      case WasmComponentTypeDeclarationKind.type:
        final type = declaration.type;
        if (type != null) {
          addLocalType(type);
        }
      case WasmComponentTypeDeclarationKind.alias:
        final functionContext = _componentTypeDeclarationAliasFunctionContext(
          declaration.alias,
          typeScopes,
          contextScopes,
        );
        final type = _componentTypeDeclarationAliasDefinition(
          declaration.alias,
          typeScopes,
        );
        if (type != null) {
          addLocalType(
            type,
            functionContext: functionContext,
            definitionContext: _componentTypeDeclarationAliasContext(
              declaration.alias,
              contextScopes,
            ),
          );
        }
      case WasmComponentTypeDeclarationKind.import:
      case WasmComponentTypeDeclarationKind.export:
        final isImport =
            declaration.kind == WasmComponentTypeDeclarationKind.import;
        final name = isImport
            ? declaration.import?.name
            : declaration.export?.name;
        final descriptor = isImport
            ? declaration.import?.descriptor
            : declaration.export?.descriptor;
        if (name != null && descriptor != null) {
          final sort = _componentSortIndexForExternDescriptor(descriptor);
          final introduced = _componentTypeDefinitionIntroducedByTypeExport(
            descriptor,
            localTypeDefinitions,
          );
          final introducedContext =
              descriptor.kind == WasmComponentExternKind.componentType &&
                  descriptor.boundKind == WasmComponentExternBoundKind.equality
              ? localTypeScope.definitionContextAt(descriptor.typeIndex)
              : introduced == null
              ? null
              : WasmComponentTypeDefinitionContext(
                  definition: introduced,
                  typeScope: localTypeScope,
                );
          (isImport
              ? imports
              : exports)[name] = _WasmComponentInstanceExportEntry(
            sort: sort,
            instanceExports: descriptor.kind == WasmComponentExternKind.instance
                ? _componentImportInstanceExportTypeMap(
                    descriptor,
                    localTypeDefinitions,
                    visibleTypeScope: localTypeScope,
                  )
                : null,
            componentSignature:
                descriptor.kind == WasmComponentExternKind.component
                ? _componentImportSignature(descriptor, localTypeScope)
                : null,
            function: descriptor.kind == WasmComponentExternKind.function
                ? _componentFunctionTypeFromDefinitions(
                    localTypeDefinitions,
                    descriptor.typeIndex,
                  )
                : null,
            functionContext: descriptor.kind == WasmComponentExternKind.function
                ? _componentFunctionTypeContextAt(
                        localFunctionTypeContexts,
                        descriptor.typeIndex,
                      ) ??
                      _componentFunctionTypeContextFromDefinitions(
                        localTypeDefinitions,
                        descriptor.typeIndex,
                      )
                : null,
            value: descriptor.kind == WasmComponentExternKind.value
                ? descriptor.valueType
                : null,
            valueTypeScope: descriptor.kind == WasmComponentExternKind.value
                ? localTypeScope
                : null,
            typeDefinition: introduced,
            typeDefinitionContext: introducedContext,
          );
          if (introduced != null) {
            addLocalType(
              introduced,
              functionContext:
                  descriptor.kind == WasmComponentExternKind.componentType
                  ? _componentFunctionTypeContextAt(
                      localFunctionTypeContexts,
                      descriptor.typeIndex,
                    )
                  : null,
              definitionContext: introducedContext,
            );
          }
        }
      case WasmComponentTypeDeclarationKind.coreType:
        break;
    }
  }

  return (
    imports: Map<String, _WasmComponentInstanceExportEntry>.unmodifiable(
      imports,
    ),
    exports: Map<String, _WasmComponentInstanceExportEntry>.unmodifiable(
      exports,
    ),
    typeScope: localTypeScope,
  );
}

WasmComponentFunctionTypeContext? _componentTypeDeclarationAliasFunctionContext(
  WasmComponentAlias? alias,
  List<_WasmComponentTypeAliasScope> typeScopes,
  List<WasmComponentTypeScope> contextScopes,
) {
  if (alias == null ||
      alias.sort.kind != WasmComponentSortKind.componentType ||
      alias.target.kind != WasmComponentAliasTargetKind.outer) {
    return null;
  }
  final componentDepth = alias.target.componentDepth;
  final typeIndex = alias.target.index;
  if (componentDepth == null ||
      componentDepth < 0 ||
      componentDepth >= typeScopes.length ||
      typeIndex == null) {
    return null;
  }
  final scope = typeScopes[componentDepth];
  final typeScope = contextScopes[componentDepth];
  return _componentFunctionTypeContextFromDefinitions(
    scope.definitions,
    typeIndex,
    typeScope: typeScope.definitionContextAt(typeIndex)?.typeScope ?? typeScope,
  );
}

WasmComponentTypeDefinitionContext? _componentTypeDeclarationAliasContext(
  WasmComponentAlias? alias,
  List<WasmComponentTypeScope> typeScopes,
) {
  if (alias == null ||
      alias.sort.kind != WasmComponentSortKind.componentType ||
      alias.target.kind != WasmComponentAliasTargetKind.outer) {
    return null;
  }
  final componentDepth = alias.target.componentDepth;
  if (componentDepth == null ||
      componentDepth < 0 ||
      componentDepth >= typeScopes.length) {
    return null;
  }
  return typeScopes[componentDepth].definitionContextAt(alias.target.index);
}

WasmComponentTypeDefinition? _componentTypeDeclarationAliasDefinition(
  WasmComponentAlias? alias,
  List<_WasmComponentTypeAliasScope> typeScopes,
) {
  if (alias == null ||
      alias.sort.kind != WasmComponentSortKind.componentType ||
      alias.target.kind != WasmComponentAliasTargetKind.outer) {
    return null;
  }
  final componentDepth = alias.target.componentDepth;
  final typeIndex = alias.target.index;
  if (componentDepth == null ||
      componentDepth < 0 ||
      componentDepth >= typeScopes.length ||
      typeIndex == null) {
    return null;
  }
  final scope = typeScopes[componentDepth];
  if (typeIndex < 0 || typeIndex >= scope.length) {
    return null;
  }
  return scope[typeIndex];
}

WasmComponentSortIndex _componentSortIndexForExternDescriptor(
  WasmComponentExternDescriptor descriptor,
) {
  return switch (descriptor.kind) {
    WasmComponentExternKind.function => WasmComponentSortIndex(
      kind: WasmComponentSortKind.function,
      index: descriptor.typeIndex ?? 0,
    ),
    WasmComponentExternKind.value => WasmComponentSortIndex(
      kind: WasmComponentSortKind.value,
      index: descriptor.valueIndex ?? 0,
    ),
    WasmComponentExternKind.componentType => WasmComponentSortIndex(
      kind: WasmComponentSortKind.componentType,
      index: descriptor.typeIndex ?? 0,
    ),
    WasmComponentExternKind.component => WasmComponentSortIndex(
      kind: WasmComponentSortKind.component,
      index: descriptor.typeIndex ?? 0,
    ),
    WasmComponentExternKind.instance => WasmComponentSortIndex(
      kind: WasmComponentSortKind.instance,
      index: descriptor.typeIndex ?? 0,
    ),
    WasmComponentExternKind.coreModule => WasmComponentSortIndex(
      kind: WasmComponentSortKind.core,
      coreKind: WasmComponentCoreSortKind.module,
      index: descriptor.typeIndex ?? 0,
    ),
  };
}

WasmComponentTypeDefinition? _componentTypeDefinitionIntroducedByTypeExport(
  WasmComponentExternDescriptor descriptor,
  List<WasmComponentTypeDefinition> localTypeDefinitions,
) {
  if (descriptor.kind != WasmComponentExternKind.componentType ||
      (descriptor.boundKind != WasmComponentExternBoundKind.equality &&
          descriptor.boundKind !=
              WasmComponentExternBoundKind.subtypeResource)) {
    return null;
  }
  if (descriptor.boundKind == WasmComponentExternBoundKind.subtypeResource) {
    return _newAbstractResourceTypeDefinition();
  }
  final typeIndex = descriptor.typeIndex;
  if (typeIndex == null ||
      typeIndex < 0 ||
      typeIndex >= localTypeDefinitions.length) {
    return null;
  }
  return localTypeDefinitions[typeIndex];
}

WasmComponentTypeDefinition? _componentTypeSortIndexDefinition(
  WasmComponentSortIndex sort,
  List<WasmComponentTypeDefinition> visibleTypeDefinitions,
) {
  if (sort.kind != WasmComponentSortKind.componentType) {
    return null;
  }
  return _componentTypeDefinitionAt(visibleTypeDefinitions, sort.index);
}

WasmComponentFunctionType? _componentFunctionTypeFromDefinitions(
  List<WasmComponentTypeDefinition> definitions,
  int? typeIndex,
) {
  if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
    return null;
  }
  final definition = definitions[typeIndex];
  if (definition.kind != WasmComponentTypeKind.function) {
    return null;
  }
  return definition.function;
}

WasmComponentFunctionType? _componentFunctionTypeAt(
  List<WasmComponentFunctionType?> functionTypes,
  int? functionIndex,
) {
  if (functionIndex == null ||
      functionIndex < 0 ||
      functionIndex >= functionTypes.length) {
    return null;
  }
  return functionTypes[functionIndex];
}

WasmComponentFunctionTypeContext? _componentFunctionTypeContextAt(
  List<WasmComponentFunctionTypeContext?> functionTypeContexts,
  int? functionIndex,
) {
  if (functionIndex == null ||
      functionIndex < 0 ||
      functionIndex >= functionTypeContexts.length) {
    return null;
  }
  return functionTypeContexts[functionIndex];
}

List<WasmComponentTypeDefinition>? _componentFunctionTypeDefinitionsAt(
  List<WasmComponentFunctionTypeContext?> functionTypeContexts,
  int? functionIndex,
) => _componentFunctionTypeContextAt(
  functionTypeContexts,
  functionIndex,
)?.typeDefinitions;

WasmComponentTypeScope? _componentFunctionTypeScopeAt(
  List<WasmComponentFunctionTypeContext?> functionTypeContexts,
  int? functionIndex,
) => _componentFunctionTypeContextAt(
  functionTypeContexts,
  functionIndex,
)?.typeScope;

WasmComponentFunctionTypeContext? _componentFunctionTypeContextFromDefinitions(
  List<WasmComponentTypeDefinition> definitions,
  int? typeIndex, {
  WasmComponentTypeScope? typeScope,
}) {
  final definitionContext = typeScope?.definitionContextAt(typeIndex);
  final definingScope = definitionContext?.typeScope ?? typeScope;
  final functionType =
      definitionContext?.definition.function ??
      _componentFunctionTypeFromDefinitions(definitions, typeIndex);
  return functionType == null
      ? null
      : WasmComponentFunctionTypeContext(
          functionType: functionType,
          typeDefinitions: List<WasmComponentTypeDefinition>.unmodifiable(
            definingScope?.definitions ?? definitions,
          ),
          typeScope: definingScope,
        );
}

WasmComponentTypeScope? _componentValueTypeScopeAt(
  List<WasmComponentTypeScope?> scopes,
  int? valueIndex,
) => valueIndex == null || valueIndex < 0 || valueIndex >= scopes.length
    ? null
    : scopes[valueIndex];

WasmComponentValueType? _componentValueTypeAt(
  List<WasmComponentValueType?> valueTypes,
  int? valueIndex,
) {
  if (valueIndex == null || valueIndex < 0 || valueIndex >= valueTypes.length) {
    return null;
  }
  return valueTypes[valueIndex];
}

WasmComponentTypeDefinition? _componentInstanceExportAliasDefinition(
  WasmComponentAlias alias,
  List<_WasmComponentInstanceExportMap?> instanceExportMaps,
) {
  if (alias.sort.kind != WasmComponentSortKind.componentType) {
    return null;
  }
  return _componentInstanceExportAliasEntry(
    alias,
    instanceExportMaps,
  )?.typeDefinition;
}

_WasmComponentInstanceExportEntry? _componentInstanceExportAliasEntry(
  WasmComponentAlias alias,
  List<_WasmComponentInstanceExportMap?> instanceExportMaps,
) {
  if (alias.target.kind != WasmComponentAliasTargetKind.export) {
    return null;
  }
  final instanceIndex = alias.target.instanceIndex;
  final name = alias.target.name;
  if (instanceIndex == null ||
      name == null ||
      instanceIndex < 0 ||
      instanceIndex >= instanceExportMaps.length) {
    return null;
  }
  return instanceExportMaps[instanceIndex]?[name];
}

final class _WasmComponentValidationContext {
  _WasmComponentValidationContext({
    required this.typeDefinitions,
    required this.coreTypes,
    required this.outerAliasScopes,
    required this.errors,
  });

  final List<WasmComponentTypeDefinition> typeDefinitions;
  final List<WasmComponentCoreType> coreTypes;
  final List<_WasmComponentOuterAliasScope> outerAliasScopes;
  final List<WasmComponentValidationError> errors;
  final Map<int, bool> _valueTypeContainsBorrowMemo = <int, bool>{};
  final Set<int> _valueTypeContainsBorrowVisiting = <int>{};
  final Map<Object, bool> _valueTypeContainsListOrStringMemo = <Object, bool>{};
  final Set<Object> _valueTypeContainsListOrStringVisiting = <Object>{};
  final Map<int, bool> _valueTypeContainsStreamOrFutureMemo = <int, bool>{};
  final Set<int> _valueTypeContainsStreamOrFutureVisiting = <int>{};

  void validateComponentTypeDefinition(
    WasmComponentTypeDefinition type,
    String path, {
    List<WasmComponentTypeDefinition>? scopedTypeDefinitions,
    List<_WasmComponentTypeAliasScope> outerTypeScopes =
        const <_WasmComponentTypeAliasScope>[],
  }) {
    final definedValue = type.definedValue;
    if (type.kind == WasmComponentTypeKind.definedValue &&
        definedValue != null) {
      validateDefinedValueType(
        definedValue,
        path,
        scopedTypeDefinitions: scopedTypeDefinitions,
      );
      return;
    }

    final function = type.function;
    if (type.kind == WasmComponentTypeKind.function && function != null) {
      validateComponentFunctionParameterNames(function.params, '$path.params');
      for (var i = 0; i < function.params.length; i++) {
        validateComponentValueType(
          function.params[i].type,
          '$path.params[$i]',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
      }
      validateComponentValueType(
        function.result,
        '$path.result',
        scopedTypeDefinitions: scopedTypeDefinitions,
      );
      validateValueTypeDoesNotContainBorrow(
        function.result,
        '$path.result',
        'function result type',
        scopedTypeDefinitions: scopedTypeDefinitions,
      );
    }

    final resource = type.resource;
    if (type.kind == WasmComponentTypeKind.resource && resource != null) {
      validateResourceType(resource, '$path.resource');
    }

    final component = type.component;
    if (type.kind == WasmComponentTypeKind.component && component != null) {
      validateComponentTypeDeclarations(
        component.declarations,
        path,
        outerTypeScopes: outerTypeScopes,
      );
    }

    final instance = type.instance;
    if (type.kind == WasmComponentTypeKind.instance && instance != null) {
      validateComponentTypeDeclarations(
        instance.declarations,
        path,
        outerTypeScopes: outerTypeScopes,
      );
    }
  }

  void validateCoreTypeDefinition(
    WasmComponentCoreType type,
    String path, {
    List<WasmComponentCoreType> outerCoreTypes = const [],
  }) {
    if (type.kind == WasmComponentCoreTypeKind.module) {
      validateCoreModuleTypeDeclarations(
        type.declarations,
        path,
        outerCoreTypes,
      );
      return;
    }

    for (var i = 0; i < type.types.length; i++) {
      validateCoreTypeDefinition(
        type.types[i],
        '$path.types[$i]',
        outerCoreTypes: outerCoreTypes,
      );
    }
  }

  void validateCoreModuleTypeDeclarations(
    List<WasmComponentCoreTypeDeclaration> declarations,
    String path,
    List<WasmComponentCoreType> outerCoreTypes,
  ) {
    final localCoreTypeKinds = <WasmComponentCoreTypeKind>[];
    Map<String, Set<String>>? importNames;
    Set<String>? exportNames;
    for (var i = 0; i < declarations.length; i++) {
      final declaration = declarations[i];
      switch (declaration.kind) {
        case WasmComponentCoreTypeDeclarationKind.type:
          final coreType = declaration.coreType;
          if (coreType == null) {
            break;
          }
          if (coreType.kind == WasmComponentCoreTypeKind.module) {
            errors.add(
              WasmComponentValidationError(
                path: '$path.declarations[$i]',
                message:
                    'Wasm component core module type declarations cannot define core module types.',
              ),
            );
            break;
          }
          validateCoreTypeDefinition(coreType, '$path.declarations[$i]');
          localCoreTypeKinds.add(coreType.kind);
        case WasmComponentCoreTypeDeclarationKind.import:
          validateCoreModuleTypeImportName(
            declaration,
            '$path.declarations[$i].name',
            importNames ??= <String, Set<String>>{},
          );
          validateCoreTypeDeclarationExternDescriptor(
            declaration.descriptor,
            '$path.declarations[$i].descriptor',
            localCoreTypeKinds,
          );
        case WasmComponentCoreTypeDeclarationKind.export:
          validateCoreModuleTypeExportName(
            declaration,
            '$path.declarations[$i].name',
            exportNames ??= <String>{},
          );
          validateCoreTypeDeclarationExternDescriptor(
            declaration.descriptor,
            '$path.declarations[$i].descriptor',
            localCoreTypeKinds,
          );
        case WasmComponentCoreTypeDeclarationKind.alias:
          validateCoreModuleTypeDeclarationAlias(
            declaration.alias,
            '$path.declarations[$i]',
            localCoreTypeKinds,
            outerCoreTypes,
          );
          break;
      }
    }
  }

  void validateCoreModuleTypeImportName(
    WasmComponentCoreTypeDeclaration declaration,
    String path,
    Map<String, Set<String>> seenImports,
  ) {
    final module = declaration.module ?? '';
    final name = declaration.name ?? '';
    final moduleImports = seenImports[module] ??= <String>{};
    if (!moduleImports.add(name)) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component duplicate core module import name $module:$name.',
        ),
      );
    }
  }

  void validateCoreModuleTypeExportName(
    WasmComponentCoreTypeDeclaration declaration,
    String path,
    Set<String> seenExports,
  ) {
    final name = declaration.name ?? '';
    if (!seenExports.add(name)) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component core module export name $name already defined.',
        ),
      );
    }
  }

  void validateCoreModuleTypeDeclarationAlias(
    WasmComponentAlias? alias,
    String path,
    List<WasmComponentCoreTypeKind> localCoreTypeKinds,
    List<WasmComponentCoreType> outerCoreTypes,
  ) {
    if (alias == null) {
      return;
    }

    if (alias.sort.kind != WasmComponentSortKind.core ||
        alias.sort.coreKind != WasmComponentCoreSortKind.type ||
        alias.target.kind != WasmComponentAliasTargetKind.outer) {
      return;
    }

    final typeIndex = alias.target.index;
    if (alias.target.componentDepth == 1) {
      final type = _entryAt(outerCoreTypes, typeIndex);
      if (type != null) {
        localCoreTypeKinds.add(type.kind);
      } else {
        errors.add(
          WasmComponentValidationError(
            path: '$path.target',
            message: 'Unknown Wasm component core type index: $typeIndex.',
          ),
        );
      }
      return;
    }
    if (alias.target.componentDepth != 0) return;
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= localCoreTypeKinds.length) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.target',
          message: 'Unknown Wasm component core type index: $typeIndex.',
        ),
      );
      return;
    }

    localCoreTypeKinds.add(localCoreTypeKinds[typeIndex]);
  }

  void validateCoreTypeDeclarationExternDescriptor(
    WasmComponentCoreExternDescriptor? descriptor,
    String path,
    List<WasmComponentCoreTypeKind> localCoreTypeKinds,
  ) {
    if (descriptor?.kind != WasmComponentCoreSortKind.function) {
      return;
    }

    validateLocalCoreTypeIndex(
      descriptor!.typeIndex,
      path,
      localCoreTypeKinds,
      WasmComponentCoreTypeKind.function,
      indexDescription: 'core function type',
      targetDescription: 'a core function type',
    );
  }

  void validateLocalCoreTypeIndex(
    int? typeIndex,
    String path,
    List<WasmComponentCoreTypeKind> localCoreTypeKinds,
    WasmComponentCoreTypeKind expectedKind, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= localCoreTypeKinds.length) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Unknown Wasm component $indexDescription index: $typeIndex.',
        ),
      );
      return;
    }

    if (localCoreTypeKinds[typeIndex] != expectedKind) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component $indexDescription index $typeIndex does not refer to $targetDescription.',
        ),
      );
    }
  }

  void validateComponentFunctionParameterNames(
    List<WasmComponentLabeledValueType> params,
    String path,
  ) {
    if (params.length <= 1) {
      if (params.length == 1 && params.single.label.isEmpty) {
        errors.add(
          WasmComponentValidationError(
            path: '$path[0].name',
            message: 'Wasm component function parameter name cannot be empty.',
          ),
        );
      }
      return;
    }

    final seenNames = <String, String>{};
    for (var i = 0; i < params.length; i++) {
      final name = params[i].label;
      if (name.isEmpty) {
        errors.add(
          WasmComponentValidationError(
            path: '$path[$i].name',
            message: 'Wasm component function parameter name cannot be empty.',
          ),
        );
        continue;
      }

      final foldedName = name.toLowerCase();
      final previousName = seenNames[foldedName];
      if (previousName != null) {
        errors.add(
          WasmComponentValidationError(
            path: '$path[$i].name',
            message:
                'Wasm component function parameter name $name conflicts with previous parameter name $previousName.',
          ),
        );
        continue;
      }
      seenNames[foldedName] = name;
    }
  }

  void validateDefinedValueType(
    WasmComponentDefinedValueType type,
    String path, {
    List<WasmComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    switch (type.kind) {
      case WasmComponentDefinedValueTypeKind.record:
        validateNonEmptyDefinedValueType(
          type.fields.length,
          '$path.fields',
          'Wasm component record type must have at least one field.',
        );
        _validateUniqueLabels(
          type.fields.map((field) => field.label),
          '$path.fields',
          'record field',
          errors,
        );
        for (var i = 0; i < type.fields.length; i++) {
          validateComponentValueType(
            type.fields[i].type,
            '$path.fields[$i]',
            scopedTypeDefinitions: scopedTypeDefinitions,
          );
        }
      case WasmComponentDefinedValueTypeKind.variant:
        validateNonEmptyDefinedValueType(
          type.cases.length,
          '$path.cases',
          'Wasm component variant type must have at least one case.',
        );
        _validateUniqueLabels(
          type.cases.map((case_) => case_.label),
          '$path.cases',
          'variant case',
          errors,
        );
        for (var i = 0; i < type.cases.length; i++) {
          validateComponentValueType(
            type.cases[i].type,
            '$path.cases[$i]',
            scopedTypeDefinitions: scopedTypeDefinitions,
          );
        }
      case WasmComponentDefinedValueTypeKind.list:
        validateComponentValueType(
          type.elementType,
          '$path.element',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
      case WasmComponentDefinedValueTypeKind.map:
        validateComponentValueType(
          type.keyType,
          '$path.key',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
        validateComponentValueType(
          type.valueType,
          '$path.value',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
        final key = type.keyType;
        final definitions = scopedTypeDefinitions ?? typeDefinitions;
        final keyIndex = key?.typeIndex;
        final primitive =
            key?.primitive ??
            (keyIndex != null && keyIndex >= 0 && keyIndex < definitions.length
                ? definitions[keyIndex].definedValue?.primitive
                : null);
        if (primitive == null ||
            primitive == WasmComponentPrimitiveValueType.f32 ||
            primitive == WasmComponentPrimitiveValueType.f64 ||
            primitive == WasmComponentPrimitiveValueType.errorContext) {
          errors.add(
            WasmComponentValidationError(
              path: '$path.key',
              message:
                  'Wasm component map key must be bool, an integer, char, or string.',
            ),
          );
        }
        if (type.valueType == null) {
          errors.add(
            WasmComponentValidationError(
              path: '$path.value',
              message: 'Wasm component map value type is missing.',
            ),
          );
        }
      case WasmComponentDefinedValueTypeKind.fixedList:
        validateComponentValueType(
          type.elementType,
          '$path.element',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
      case WasmComponentDefinedValueTypeKind.tuple:
        validateNonEmptyDefinedValueType(
          type.types.length,
          '$path.items',
          'Wasm component tuple type must have at least one type.',
        );
        for (var i = 0; i < type.types.length; i++) {
          validateComponentValueType(
            type.types[i],
            '$path.items[$i]',
            scopedTypeDefinitions: scopedTypeDefinitions,
          );
        }
      case WasmComponentDefinedValueTypeKind.flags:
        validateNonEmptyDefinedValueType(
          type.labels.length,
          '$path.flags',
          'Wasm component flags type must have at least one entry.',
        );
        validateFlagsEntryCount(type.labels.length, '$path.flags');
        _validateUniqueLabels(type.labels, '$path.flags', 'flags', errors);
      case WasmComponentDefinedValueTypeKind.enumeration:
        validateNonEmptyDefinedValueType(
          type.labels.length,
          '$path.enum',
          'Wasm component enum type must have at least one variant.',
        );
        _validateUniqueLabels(type.labels, '$path.enum', 'enum', errors);
      case WasmComponentDefinedValueTypeKind.option:
        validateComponentValueType(
          type.elementType,
          '$path.some',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
      case WasmComponentDefinedValueTypeKind.result:
        validateComponentValueType(
          type.okType,
          '$path.ok',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
        validateComponentValueType(
          type.errorType,
          '$path.error',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
      case WasmComponentDefinedValueTypeKind.stream:
        validateComponentValueType(
          type.elementType,
          '$path.stream',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
        validateStreamElementType(type.elementType, '$path.stream');
        validateValueTypeDoesNotContainBorrow(
          type.elementType,
          '$path.stream',
          'stream element type',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
        validateValueTypeDoesNotContainNestedAsync(
          type.elementType,
          '$path.stream',
          'stream element type',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
      case WasmComponentDefinedValueTypeKind.future:
        validateComponentValueType(
          type.elementType,
          '$path.future',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
        validateValueTypeDoesNotContainBorrow(
          type.elementType,
          '$path.future',
          'future element type',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
        validateValueTypeDoesNotContainNestedAsync(
          type.elementType,
          '$path.future',
          'future element type',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
      case WasmComponentDefinedValueTypeKind.primitive:
        break;
      case WasmComponentDefinedValueTypeKind.own:
      case WasmComponentDefinedValueTypeKind.borrow:
        validateComponentResourceTypeIndex(
          type.typeIndex,
          '$path.resource',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
    }
  }

  void validateNonEmptyDefinedValueType(
    int length,
    String path,
    String message,
  ) {
    if (length != 0) {
      return;
    }

    errors.add(WasmComponentValidationError(path: path, message: message));
  }

  void validateFlagsEntryCount(int length, String path) {
    if (length <= 32) {
      return;
    }

    errors.add(
      WasmComponentValidationError(
        path: path,
        message: 'Wasm component flags type cannot have more than 32 flags.',
      ),
    );
  }

  void validateComponentTypeDeclarations(
    List<WasmComponentTypeDeclaration> declarations,
    String path, {
    List<_WasmComponentTypeAliasScope> outerTypeScopes =
        const <_WasmComponentTypeAliasScope>[],
  }) {
    final localTypeDefinitions = <WasmComponentTypeDefinition>[];
    final localCoreTypes = <WasmComponentCoreType>[];
    final localCoreTypeKinds = <WasmComponentCoreTypeKind>[];
    _WasmComponentExternNameSet? importNames;
    _WasmComponentExternNameSet? exportNames;
    final typeScopes = <_WasmComponentTypeAliasScope>[
      _WasmComponentTypeAliasScope(
        definitions: localTypeDefinitions,
        crossesComponentBoundary: false,
      ),
      ...outerTypeScopes,
    ];
    for (var i = 0; i < declarations.length; i++) {
      final declaration = declarations[i];
      switch (declaration.kind) {
        case WasmComponentTypeDeclarationKind.type:
          final nestedType = declaration.type;
          if (nestedType == null) {
            break;
          }
          if (nestedType.kind == WasmComponentTypeKind.resource) {
            errors.add(
              WasmComponentValidationError(
                path: '$path.declarations[$i]',
                message:
                    'Wasm component component and instance types cannot define resource types.',
              ),
            );
            break;
          }
          validateComponentTypeDefinition(
            nestedType,
            '$path.declarations[$i]',
            scopedTypeDefinitions: localTypeDefinitions,
            outerTypeScopes: typeScopes,
          );
          localTypeDefinitions.add(nestedType);
        case WasmComponentTypeDeclarationKind.import:
          final import = declaration.import;
          if (import != null) {
            validateImportName(
              import,
              '$path.declarations[$i].import.name',
              importNames ??= _WasmComponentExternNameSet(),
            );
          }
          validateTypeDeclarationExternDescriptor(
            import?.descriptor,
            '$path.declarations[$i].import.descriptor',
            localTypeDefinitions,
            localCoreTypeKinds,
          );
          final descriptor = import?.descriptor;
          if (descriptor != null) {
            introduceComponentTypeImport(descriptor, localTypeDefinitions);
          }
        case WasmComponentTypeDeclarationKind.export:
          final export = declaration.export;
          if (export != null) {
            validateTypeExportName(
              export,
              '$path.declarations[$i].export.name',
              exportNames ??= _WasmComponentExternNameSet(),
            );
          }
          final descriptor = export?.descriptor;
          validateTypeDeclarationExternDescriptor(
            descriptor,
            '$path.declarations[$i].export.descriptor',
            localTypeDefinitions,
            localCoreTypeKinds,
          );
          introduceTypeDeclarationExport(descriptor, localTypeDefinitions);
        case WasmComponentTypeDeclarationKind.coreType:
          final coreType = declaration.coreType;
          if (coreType == null) {
            break;
          }
          validateCoreTypeDefinition(
            coreType,
            '$path.declarations[$i]',
            outerCoreTypes: localCoreTypes,
          );
          for (final entry
              in coreType.kind == WasmComponentCoreTypeKind.recursive
                  ? coreType.types
                  : [coreType]) {
            localCoreTypes.add(entry);
            localCoreTypeKinds.add(entry.kind);
          }
        case WasmComponentTypeDeclarationKind.alias:
          final alias = declaration.alias;
          if (alias == null) {
            break;
          }
          validateTypeDeclarationAlias(
            alias,
            '$path.declarations[$i]',
            localTypeDefinitions,
            typeScopes,
          );
          break;
      }
    }
  }

  void validateTypeDeclarationAlias(
    WasmComponentAlias alias,
    String path,
    List<WasmComponentTypeDefinition> localTypeDefinitions,
    List<_WasmComponentTypeAliasScope> typeScopes,
  ) {
    if (alias.sort.kind != WasmComponentSortKind.componentType &&
        alias.sort.kind != WasmComponentSortKind.instance) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Unsupported Wasm component type declaration alias sort: ${alias.sort.kind.name}.',
        ),
      );
      return;
    }

    if (alias.sort.kind != WasmComponentSortKind.componentType ||
        alias.target.kind != WasmComponentAliasTargetKind.outer) {
      return;
    }

    final componentDepth = alias.target.componentDepth;
    if (componentDepth == null ||
        componentDepth < 0 ||
        componentDepth >= typeScopes.length) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.target',
          message: 'Unknown Wasm component type scope: $componentDepth.',
        ),
      );
      return;
    }

    final targetTypeScope = typeScopes[componentDepth];
    final typeIndex = alias.target.index;
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= targetTypeScope.length) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.target',
          message: 'Unknown Wasm component type index: $typeIndex.',
        ),
      );
      return;
    }

    if (targetTypeScope.crossesComponentBoundary &&
        componentTypeAliasScopeDefinitionContainsResource(
          targetTypeScope,
          typeIndex,
        )) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.target',
          message:
              'Wasm component type declaration aliases cannot alias '
              'resource-containing types across component boundaries.',
        ),
      );
      return;
    }

    localTypeDefinitions.add(targetTypeScope[typeIndex]);
  }

  bool componentTypeAliasScopeDefinitionContainsResource(
    _WasmComponentTypeAliasScope scope,
    int typeIndex, {
    Map<(Object, int), bool>? memo,
    Set<(Object, int)>? visiting,
  }) {
    if (typeIndex < 0 || typeIndex >= scope.length) {
      return false;
    }

    final scopeKey = scope.typeScope ?? scope;
    final key = (scopeKey, typeIndex);
    final resolvedMemo = memo ?? <(Object, int), bool>{};
    final cached = resolvedMemo[key];
    if (cached != null) {
      return cached;
    }

    final resolvedVisiting = visiting ?? <(Object, int)>{};
    if (!resolvedVisiting.add(key)) {
      return false;
    }

    final definition = scope[typeIndex];
    final candidateContext = scope.typeScope?.definitionContextAt(typeIndex);
    final definitionContext =
        candidateContext != null &&
            identical(candidateContext.definition, definition)
        ? candidateContext
        : null;
    final definingTypeScope = definitionContext?.typeScope;
    final referenceScope =
        definingTypeScope == null ||
            identical(definingTypeScope, scope.typeScope)
        ? scope
        : _WasmComponentTypeAliasScope(
            definitions: definingTypeScope.definitions,
            crossesComponentBoundary: scope.crossesComponentBoundary,
            typeScope: definingTypeScope,
          );
    final contains = componentTypeDefinitionContainsResource(
      definition,
      referenceScope,
      resolvedMemo,
      resolvedVisiting,
    );
    resolvedVisiting.remove(key);
    resolvedMemo[key] = contains;
    return contains;
  }

  bool componentTypeDefinitionContainsResource(
    WasmComponentTypeDefinition definition,
    _WasmComponentTypeAliasScope scope,
    Map<(Object, int), bool> memo,
    Set<(Object, int)> visiting,
  ) {
    switch (definition.kind) {
      case WasmComponentTypeKind.resource:
        final resource = definition.resource;
        return resource != null;
      case WasmComponentTypeKind.definedValue:
        final definedValue = definition.definedValue;
        return definedValue != null &&
            componentDefinedValueTypeContainsResource(
              definedValue,
              scope,
              memo,
              visiting,
            );
      case WasmComponentTypeKind.function:
        final function = definition.function;
        return function != null &&
            (function.params.any(
                  (param) => componentValueTypeContainsResource(
                    param.type,
                    scope,
                    memo,
                    visiting,
                  ),
                ) ||
                componentValueTypeContainsResource(
                  function.result,
                  scope,
                  memo,
                  visiting,
                ));
      case WasmComponentTypeKind.component:
        final component = definition.component;
        return component != null &&
            componentTypeDeclarationsContainResource(
              component.declarations,
              <_WasmComponentTypeAliasScope>[scope],
            );
      case WasmComponentTypeKind.instance:
        final instance = definition.instance;
        return instance != null &&
            componentTypeDeclarationsContainResource(
              instance.declarations,
              <_WasmComponentTypeAliasScope>[scope],
            );
    }
  }

  bool componentDefinedValueTypeContainsResource(
    WasmComponentDefinedValueType definedValue,
    _WasmComponentTypeAliasScope scope,
    Map<(Object, int), bool> memo,
    Set<(Object, int)> visiting,
  ) {
    switch (definedValue.kind) {
      case WasmComponentDefinedValueTypeKind.own:
      case WasmComponentDefinedValueTypeKind.borrow:
        return true;
      case WasmComponentDefinedValueTypeKind.record:
        return definedValue.fields.any(
          (field) => componentValueTypeContainsResource(
            field.type,
            scope,
            memo,
            visiting,
          ),
        );
      case WasmComponentDefinedValueTypeKind.variant:
        return definedValue.cases.any(
          (case_) => componentValueTypeContainsResource(
            case_.type,
            scope,
            memo,
            visiting,
          ),
        );
      case WasmComponentDefinedValueTypeKind.list:
      case WasmComponentDefinedValueTypeKind.fixedList:
      case WasmComponentDefinedValueTypeKind.option:
      case WasmComponentDefinedValueTypeKind.stream:
      case WasmComponentDefinedValueTypeKind.future:
        return componentValueTypeContainsResource(
          definedValue.elementType,
          scope,
          memo,
          visiting,
        );
      case WasmComponentDefinedValueTypeKind.tuple:
        return definedValue.types.any(
          (type) =>
              componentValueTypeContainsResource(type, scope, memo, visiting),
        );
      case WasmComponentDefinedValueTypeKind.map:
        return componentValueTypeContainsResource(
              definedValue.keyType,
              scope,
              memo,
              visiting,
            ) ||
            componentValueTypeContainsResource(
              definedValue.valueType,
              scope,
              memo,
              visiting,
            );
      case WasmComponentDefinedValueTypeKind.result:
        return componentValueTypeContainsResource(
              definedValue.okType,
              scope,
              memo,
              visiting,
            ) ||
            componentValueTypeContainsResource(
              definedValue.errorType,
              scope,
              memo,
              visiting,
            );
      case WasmComponentDefinedValueTypeKind.primitive:
      case WasmComponentDefinedValueTypeKind.flags:
      case WasmComponentDefinedValueTypeKind.enumeration:
        return false;
    }
  }

  bool componentValueTypeContainsResource(
    WasmComponentValueType? valueType,
    _WasmComponentTypeAliasScope scope,
    Map<(Object, int), bool> memo,
    Set<(Object, int)> visiting,
  ) {
    if (valueType == null ||
        valueType.kind == WasmComponentValueTypeKind.primitive) {
      return false;
    }

    final typeIndex = valueType.typeIndex;
    return typeIndex != null &&
        componentTypeAliasScopeDefinitionContainsResource(
          scope,
          typeIndex,
          memo: memo,
          visiting: visiting,
        );
  }

  bool componentTypeDeclarationsContainResource(
    List<WasmComponentTypeDeclaration> declarations,
    List<_WasmComponentTypeAliasScope> outerScopes,
  ) {
    final localTypeDefinitions = <WasmComponentTypeDefinition>[];
    final localScope = _WasmComponentTypeAliasScope(
      definitions: localTypeDefinitions,
      crossesComponentBoundary: false,
    );
    final scopes = <_WasmComponentTypeAliasScope>[localScope, ...outerScopes];

    for (final declaration in declarations) {
      final nestedType = declaration.type;
      if (declaration.kind == WasmComponentTypeDeclarationKind.type &&
          nestedType != null) {
        if (componentTypeDefinitionContainsResource(
          nestedType,
          localScope,
          <(Object, int), bool>{},
          <(Object, int)>{},
        )) {
          return true;
        }
        localTypeDefinitions.add(nestedType);
        continue;
      }

      final alias = declaration.alias;
      if (declaration.kind == WasmComponentTypeDeclarationKind.alias &&
          alias != null &&
          alias.sort.kind == WasmComponentSortKind.componentType &&
          alias.target.kind == WasmComponentAliasTargetKind.outer) {
        final componentDepth = alias.target.componentDepth;
        final typeIndex = alias.target.index;
        if (componentDepth == null || typeIndex == null) {
          continue;
        }
        final targetScope = typeAliasScopeAt(scopes, componentDepth);
        if (targetScope == null || typeIndex >= targetScope.length) {
          continue;
        }
        if (componentTypeAliasScopeDefinitionContainsResource(
          targetScope,
          typeIndex,
        )) {
          return true;
        }
        localTypeDefinitions.add(targetScope[typeIndex]);
        continue;
      }

      final descriptor = switch (declaration.kind) {
        WasmComponentTypeDeclarationKind.import =>
          declaration.import?.descriptor,
        WasmComponentTypeDeclarationKind.export =>
          declaration.export?.descriptor,
        _ => null,
      };
      if (componentExternDescriptorContainsResource(descriptor, localScope)) {
        return true;
      }
      if (declaration.kind == WasmComponentTypeDeclarationKind.import &&
          descriptor != null) {
        introduceComponentTypeImport(descriptor, localTypeDefinitions);
      } else {
        introduceTypeDeclarationExport(descriptor, localTypeDefinitions);
      }
    }

    return false;
  }

  _WasmComponentTypeAliasScope? typeAliasScopeAt(
    List<_WasmComponentTypeAliasScope> scopes,
    int componentDepth,
  ) {
    if (componentDepth < 0 || componentDepth >= scopes.length) {
      return null;
    }
    return scopes[componentDepth];
  }

  bool componentExternDescriptorContainsResource(
    WasmComponentExternDescriptor? descriptor,
    _WasmComponentTypeAliasScope localScope,
  ) {
    if (descriptor == null) {
      return false;
    }
    if (descriptor.kind == WasmComponentExternKind.componentType &&
        descriptor.boundKind == WasmComponentExternBoundKind.subtypeResource) {
      return true;
    }

    if (descriptor.kind == WasmComponentExternKind.value) {
      return componentValueTypeContainsResource(
        descriptor.valueType,
        localScope,
        <(Object, int), bool>{},
        <(Object, int)>{},
      );
    }

    final referencesComponentType =
        descriptor.kind == WasmComponentExternKind.function ||
        descriptor.kind == WasmComponentExternKind.component ||
        descriptor.kind == WasmComponentExternKind.instance ||
        (descriptor.kind == WasmComponentExternKind.componentType &&
            descriptor.boundKind == WasmComponentExternBoundKind.equality);
    if (!referencesComponentType) {
      return false;
    }
    final typeIndex = descriptor.typeIndex;
    if (typeIndex == null) {
      return false;
    }
    return componentTypeAliasScopeDefinitionContainsResource(
      localScope,
      typeIndex,
    );
  }

  void introduceTypeDeclarationExport(
    WasmComponentExternDescriptor? descriptor,
    List<WasmComponentTypeDefinition> localTypeDefinitions,
  ) {
    if (descriptor == null) {
      return;
    }
    final introduced = _componentTypeDefinitionIntroducedByTypeExport(
      descriptor,
      localTypeDefinitions,
    );
    if (introduced != null) {
      localTypeDefinitions.add(introduced);
    }
  }

  void introduceComponentTypeImport(
    WasmComponentExternDescriptor descriptor,
    List<WasmComponentTypeDefinition> visibleTypeDefinitions,
  ) {
    final introducedTypeDefinition = _componentTypeImportDefinitionIntroducedBy(
      descriptor,
      visibleTypeDefinitions,
    );
    if (introducedTypeDefinition == null) {
      return;
    }
    visibleTypeDefinitions.add(introducedTypeDefinition);
  }

  void validateTypeDeclarationExternDescriptor(
    WasmComponentExternDescriptor? descriptor,
    String path,
    List<WasmComponentTypeDefinition> localTypeDefinitions,
    List<WasmComponentCoreTypeKind> localCoreTypeKinds,
  ) {
    if (descriptor == null) {
      return;
    }

    switch (descriptor.kind) {
      case WasmComponentExternKind.function:
        validateLocalComponentTypeIndex(
          descriptor.typeIndex,
          path,
          localTypeDefinitions,
          WasmComponentTypeKind.function,
          indexDescription: 'function type',
          targetDescription: 'a function type',
        );
      case WasmComponentExternKind.component:
        validateLocalComponentTypeIndex(
          descriptor.typeIndex,
          path,
          localTypeDefinitions,
          WasmComponentTypeKind.component,
          indexDescription: 'component type',
          targetDescription: 'a component type',
        );
      case WasmComponentExternKind.instance:
        validateLocalComponentTypeIndex(
          descriptor.typeIndex,
          path,
          localTypeDefinitions,
          WasmComponentTypeKind.instance,
          indexDescription: 'instance type',
          targetDescription: 'an instance type',
        );
      case WasmComponentExternKind.coreModule:
        validateLocalCoreTypeIndex(
          descriptor.typeIndex,
          path,
          localCoreTypeKinds,
          WasmComponentCoreTypeKind.module,
          indexDescription: 'core module type',
          targetDescription: 'a core module type',
        );
      case WasmComponentExternKind.value:
      case WasmComponentExternKind.componentType:
        if (descriptor.boundKind == WasmComponentExternBoundKind.equality) {
          validateAnyLocalComponentTypeIndex(
            descriptor.typeIndex,
            path,
            localTypeDefinitions,
          );
        }
        break;
    }
  }

  void validateAnyLocalComponentTypeIndex(
    int? typeIndex,
    String path,
    List<WasmComponentTypeDefinition> localTypeDefinitions,
  ) {
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= localTypeDefinitions.length) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Unknown Wasm component type index: $typeIndex.',
        ),
      );
    }
  }

  void validateLocalComponentTypeIndex(
    int? typeIndex,
    String path,
    List<WasmComponentTypeDefinition> localTypeDefinitions,
    WasmComponentTypeKind expectedKind, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= localTypeDefinitions.length) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Unknown Wasm component $indexDescription index: $typeIndex.',
        ),
      );
      return;
    }

    if (!componentTypeDefinitionMatches(
      localTypeDefinitions[typeIndex],
      expectedKind,
    )) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component $indexDescription index $typeIndex does not refer to $targetDescription.',
        ),
      );
    }
  }

  void validateValueTypeDoesNotContainBorrow(
    WasmComponentValueType? valueType,
    String path,
    String description, {
    List<WasmComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    if (valueTypeContainsBorrow(
      valueType,
      scopedTypeDefinitions: scopedTypeDefinitions,
    )) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Wasm component $description cannot contain borrow.',
        ),
      );
    }
  }

  void validateValueTypeDoesNotContainNestedAsync(
    WasmComponentValueType? valueType,
    String path,
    String description, {
    List<WasmComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    if (valueTypeContainsStreamOrFuture(
      valueType,
      scopedTypeDefinitions: scopedTypeDefinitions,
    )) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component $description cannot contain nested async value.',
        ),
      );
    }
  }

  bool valueTypeContainsBorrow(
    WasmComponentValueType? valueType, {
    List<WasmComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    if (scopedTypeDefinitions != null) {
      return valueTypeContainsBorrowInDefinitions(
        valueType,
        scopedTypeDefinitions,
        <int, bool>{},
        <int>{},
      );
    }

    return valueTypeContainsBorrowInDefinitions(
      valueType,
      typeDefinitions,
      _valueTypeContainsBorrowMemo,
      _valueTypeContainsBorrowVisiting,
    );
  }

  bool valueTypeContainsBorrowInDefinitions(
    WasmComponentValueType? valueType,
    List<WasmComponentTypeDefinition> definitions,
    Map<int, bool> memo,
    Set<int> visiting,
  ) {
    if (valueType == null ||
        valueType.kind == WasmComponentValueTypeKind.primitive) {
      return false;
    }

    final typeIndex = valueType.typeIndex;
    if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
      return false;
    }

    final cached = memo[typeIndex];
    if (cached != null) {
      return cached;
    }
    if (!visiting.add(typeIndex)) {
      return false;
    }

    final definition = definitions[typeIndex];
    final definedValue = definition.definedValue;
    if (definition.kind != WasmComponentTypeKind.definedValue ||
        definedValue == null) {
      visiting.remove(typeIndex);
      memo[typeIndex] = false;
      return false;
    }

    final contains = switch (definedValue.kind) {
      WasmComponentDefinedValueTypeKind.borrow => true,
      WasmComponentDefinedValueTypeKind.record => definedValue.fields.any(
        (field) => valueTypeContainsBorrowInDefinitions(
          field.type,
          definitions,
          memo,
          visiting,
        ),
      ),
      WasmComponentDefinedValueTypeKind.variant => definedValue.cases.any(
        (case_) => valueTypeContainsBorrowInDefinitions(
          case_.type,
          definitions,
          memo,
          visiting,
        ),
      ),
      WasmComponentDefinedValueTypeKind.list ||
      WasmComponentDefinedValueTypeKind.fixedList ||
      WasmComponentDefinedValueTypeKind.option ||
      WasmComponentDefinedValueTypeKind.stream ||
      WasmComponentDefinedValueTypeKind.future =>
        valueTypeContainsBorrowInDefinitions(
          definedValue.elementType,
          definitions,
          memo,
          visiting,
        ),
      WasmComponentDefinedValueTypeKind.tuple => definedValue.types.any(
        (type) => valueTypeContainsBorrowInDefinitions(
          type,
          definitions,
          memo,
          visiting,
        ),
      ),
      WasmComponentDefinedValueTypeKind.map =>
        valueTypeContainsBorrowInDefinitions(
              definedValue.keyType,
              definitions,
              memo,
              visiting,
            ) ||
            valueTypeContainsBorrowInDefinitions(
              definedValue.valueType,
              definitions,
              memo,
              visiting,
            ),
      WasmComponentDefinedValueTypeKind.result =>
        valueTypeContainsBorrowInDefinitions(
              definedValue.okType,
              definitions,
              memo,
              visiting,
            ) ||
            valueTypeContainsBorrowInDefinitions(
              definedValue.errorType,
              definitions,
              memo,
              visiting,
            ),
      WasmComponentDefinedValueTypeKind.primitive ||
      WasmComponentDefinedValueTypeKind.flags ||
      WasmComponentDefinedValueTypeKind.enumeration ||
      WasmComponentDefinedValueTypeKind.own => false,
    };

    visiting.remove(typeIndex);
    memo[typeIndex] = contains;
    return contains;
  }

  bool valueTypeContainsStreamOrFuture(
    WasmComponentValueType? valueType, {
    List<WasmComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    if (scopedTypeDefinitions != null) {
      return valueTypeContainsStreamOrFutureInDefinitions(
        valueType,
        scopedTypeDefinitions,
        <int, bool>{},
        <int>{},
      );
    }

    return valueTypeContainsStreamOrFutureInDefinitions(
      valueType,
      typeDefinitions,
      _valueTypeContainsStreamOrFutureMemo,
      _valueTypeContainsStreamOrFutureVisiting,
    );
  }

  bool valueTypeContainsStreamOrFutureInDefinitions(
    WasmComponentValueType? valueType,
    List<WasmComponentTypeDefinition> definitions,
    Map<int, bool> memo,
    Set<int> visiting,
  ) {
    if (valueType == null ||
        valueType.kind == WasmComponentValueTypeKind.primitive) {
      return false;
    }

    final typeIndex = valueType.typeIndex;
    if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
      return false;
    }

    final cached = memo[typeIndex];
    if (cached != null) {
      return cached;
    }
    if (!visiting.add(typeIndex)) {
      return false;
    }

    final definition = definitions[typeIndex];
    final definedValue = definition.definedValue;
    if (definition.kind != WasmComponentTypeKind.definedValue ||
        definedValue == null) {
      visiting.remove(typeIndex);
      memo[typeIndex] = false;
      return false;
    }

    final contains = switch (definedValue.kind) {
      WasmComponentDefinedValueTypeKind.stream ||
      WasmComponentDefinedValueTypeKind.future => true,
      WasmComponentDefinedValueTypeKind.record => definedValue.fields.any(
        (field) => valueTypeContainsStreamOrFutureInDefinitions(
          field.type,
          definitions,
          memo,
          visiting,
        ),
      ),
      WasmComponentDefinedValueTypeKind.variant => definedValue.cases.any(
        (case_) => valueTypeContainsStreamOrFutureInDefinitions(
          case_.type,
          definitions,
          memo,
          visiting,
        ),
      ),
      WasmComponentDefinedValueTypeKind.list ||
      WasmComponentDefinedValueTypeKind.fixedList ||
      WasmComponentDefinedValueTypeKind.option =>
        valueTypeContainsStreamOrFutureInDefinitions(
          definedValue.elementType,
          definitions,
          memo,
          visiting,
        ),
      WasmComponentDefinedValueTypeKind.tuple => definedValue.types.any(
        (type) => valueTypeContainsStreamOrFutureInDefinitions(
          type,
          definitions,
          memo,
          visiting,
        ),
      ),
      WasmComponentDefinedValueTypeKind.map =>
        valueTypeContainsStreamOrFutureInDefinitions(
              definedValue.keyType,
              definitions,
              memo,
              visiting,
            ) ||
            valueTypeContainsStreamOrFutureInDefinitions(
              definedValue.valueType,
              definitions,
              memo,
              visiting,
            ),
      WasmComponentDefinedValueTypeKind.result =>
        valueTypeContainsStreamOrFutureInDefinitions(
              definedValue.okType,
              definitions,
              memo,
              visiting,
            ) ||
            valueTypeContainsStreamOrFutureInDefinitions(
              definedValue.errorType,
              definitions,
              memo,
              visiting,
            ),
      WasmComponentDefinedValueTypeKind.primitive ||
      WasmComponentDefinedValueTypeKind.flags ||
      WasmComponentDefinedValueTypeKind.enumeration ||
      WasmComponentDefinedValueTypeKind.own ||
      WasmComponentDefinedValueTypeKind.borrow => false,
    };

    visiting.remove(typeIndex);
    memo[typeIndex] = contains;
    return contains;
  }

  bool valueTypeContainsListOrString(
    WasmComponentValueType? valueType, {
    List<WasmComponentTypeDefinition>? scopedTypeDefinitions,
    WasmComponentTypeScope? typeScope,
  }) {
    if (scopedTypeDefinitions != null) {
      return valueTypeContainsListOrStringInDefinitions(
        valueType,
        scopedTypeDefinitions,
        <Object, bool>{},
        <Object>{},
        typeScope,
      );
    }

    return valueTypeContainsListOrStringInDefinitions(
      valueType,
      typeDefinitions,
      _valueTypeContainsListOrStringMemo,
      _valueTypeContainsListOrStringVisiting,
      typeScope,
    );
  }

  bool valueTypeContainsListOrStringInDefinitions(
    WasmComponentValueType? valueType,
    List<WasmComponentTypeDefinition> definitions,
    Map<Object, bool> memo,
    Set<Object> visiting,
    WasmComponentTypeScope? typeScope,
  ) {
    if (valueType == null) {
      return false;
    }

    if (valueType.kind == WasmComponentValueTypeKind.primitive) {
      return valueType.primitive == WasmComponentPrimitiveValueType.string;
    }

    final typeIndex = valueType.typeIndex;
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= (typeScope?.length ?? definitions.length)) {
      return false;
    }

    final context = typeScope?.definitionContextAt(typeIndex);
    final key = context ?? (definitions, typeIndex);
    final cached = memo[key];
    if (cached != null) {
      return cached;
    }
    if (!visiting.add(key)) {
      return false;
    }

    final definition = context?.definition ?? definitions[typeIndex];
    final referenceScope = context?.typeScope ?? typeScope;
    final definedValue = definition.definedValue;
    if (definition.kind != WasmComponentTypeKind.definedValue ||
        definedValue == null) {
      visiting.remove(key);
      memo[key] = false;
      return false;
    }

    final contains = switch (definedValue.kind) {
      WasmComponentDefinedValueTypeKind.primitive =>
        definedValue.primitive == WasmComponentPrimitiveValueType.string,
      WasmComponentDefinedValueTypeKind.list ||
      WasmComponentDefinedValueTypeKind.map => true,
      WasmComponentDefinedValueTypeKind.record => definedValue.fields.any(
        (field) => valueTypeContainsListOrStringInDefinitions(
          field.type,
          definitions,
          memo,
          visiting,
          referenceScope,
        ),
      ),
      WasmComponentDefinedValueTypeKind.variant => definedValue.cases.any(
        (case_) => valueTypeContainsListOrStringInDefinitions(
          case_.type,
          definitions,
          memo,
          visiting,
          referenceScope,
        ),
      ),
      WasmComponentDefinedValueTypeKind.fixedList ||
      WasmComponentDefinedValueTypeKind.option =>
        valueTypeContainsListOrStringInDefinitions(
          definedValue.elementType,
          definitions,
          memo,
          visiting,
          referenceScope,
        ),
      WasmComponentDefinedValueTypeKind.tuple => definedValue.types.any(
        (type) => valueTypeContainsListOrStringInDefinitions(
          type,
          definitions,
          memo,
          visiting,
          referenceScope,
        ),
      ),
      WasmComponentDefinedValueTypeKind.result =>
        valueTypeContainsListOrStringInDefinitions(
              definedValue.okType,
              definitions,
              memo,
              visiting,
              referenceScope,
            ) ||
            valueTypeContainsListOrStringInDefinitions(
              definedValue.errorType,
              definitions,
              memo,
              visiting,
              referenceScope,
            ),
      WasmComponentDefinedValueTypeKind.flags ||
      WasmComponentDefinedValueTypeKind.enumeration ||
      WasmComponentDefinedValueTypeKind.own ||
      WasmComponentDefinedValueTypeKind.borrow ||
      WasmComponentDefinedValueTypeKind.stream ||
      WasmComponentDefinedValueTypeKind.future => false,
    };

    visiting.remove(key);
    memo[key] = contains;
    return contains;
  }

  void validateComponentValueType(
    WasmComponentValueType? valueType,
    String path, {
    List<WasmComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    if (valueType == null ||
        valueType.kind == WasmComponentValueTypeKind.primitive) {
      return;
    }

    if (scopedTypeDefinitions == null) {
      validateComponentTypeIndex(
        valueType.typeIndex,
        path,
        WasmComponentTypeKind.definedValue,
        indexDescription: 'value type',
        targetDescription: 'a value type',
      );
      return;
    }

    validateComponentTypeIndexInDefinitions(
      valueType.typeIndex,
      path,
      scopedTypeDefinitions,
      WasmComponentTypeKind.definedValue,
      indexDescription: 'value type',
      targetDescription: 'a value type',
    );
  }

  void validateComponentResourceTypeIndex(
    int? typeIndex,
    String path, {
    List<WasmComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    if (scopedTypeDefinitions == null) {
      validateComponentTypeIndex(
        typeIndex,
        path,
        WasmComponentTypeKind.resource,
        indexDescription: 'resource type',
        targetDescription: 'a resource type',
      );
      return;
    }

    validateComponentTypeIndexInDefinitions(
      typeIndex,
      path,
      scopedTypeDefinitions,
      WasmComponentTypeKind.resource,
      indexDescription: 'resource type',
      targetDescription: 'a resource type',
    );
  }

  void validateStreamElementType(
    WasmComponentValueType? valueType,
    String path,
  ) {
    if (valueType?.primitive == WasmComponentPrimitiveValueType.char) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Wasm component stream element type cannot be char.',
        ),
      );
    }
  }

  void validateResourceType(WasmComponentResourceType type, String path) {
    final representationTypeCode = type.representationTypeCode;
    if (type.isAbstract ||
        _isSupportedResourceRepresentationTypeCode(representationTypeCode)) {
      return;
    }

    errors.add(
      WasmComponentValidationError(
        path: '$path.representation',
        message:
            'Unsupported Wasm component resource representation type: '
            '${_formatNullableByte(representationTypeCode)}.',
      ),
    );
  }

  void validateExternDescriptor(
    WasmComponentExternDescriptor? descriptor,
    String path, {
    List<WasmComponentTypeDefinition>? visibleTypeDefinitions,
  }) {
    if (descriptor == null) {
      return;
    }

    switch (descriptor.kind) {
      case WasmComponentExternKind.coreModule:
        validateCoreModuleTypeIndex(descriptor.typeIndex, '$path.type');
      case WasmComponentExternKind.function:
        validateComponentTypeIndexInMaybeDefinitions(
          descriptor.typeIndex,
          '$path.type',
          WasmComponentTypeKind.function,
          visibleTypeDefinitions,
          indexDescription: 'function type',
          targetDescription: 'a function type',
        );
      case WasmComponentExternKind.value:
        if (descriptor.boundKind == WasmComponentExternBoundKind.valueType) {
          validateComponentValueType(
            descriptor.valueType,
            '$path.valueType',
            scopedTypeDefinitions: visibleTypeDefinitions,
          );
        }
      case WasmComponentExternKind.componentType:
        if (descriptor.boundKind == WasmComponentExternBoundKind.equality) {
          validateAnyComponentTypeIndexInMaybeDefinitions(
            descriptor.typeIndex,
            '$path.type',
            visibleTypeDefinitions,
          );
        }
      case WasmComponentExternKind.component:
        validateComponentTypeIndexInMaybeDefinitions(
          descriptor.typeIndex,
          '$path.type',
          WasmComponentTypeKind.component,
          visibleTypeDefinitions,
          indexDescription: 'component type',
          targetDescription: 'a component type',
        );
      case WasmComponentExternKind.instance:
        validateComponentTypeIndexInMaybeDefinitions(
          descriptor.typeIndex,
          '$path.type',
          WasmComponentTypeKind.instance,
          visibleTypeDefinitions,
          indexDescription: 'instance type',
          targetDescription: 'an instance type',
        );
    }
  }

  void validateAnyComponentTypeIndexInMaybeDefinitions(
    int? typeIndex,
    String path,
    List<WasmComponentTypeDefinition>? definitions,
  ) {
    if (definitions == null) {
      validateAnyComponentTypeIndex(typeIndex, path);
      return;
    }

    if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Unknown Wasm component type index: $typeIndex.',
        ),
      );
    }
  }

  void validateComponentTypeIndexInMaybeDefinitions(
    int? typeIndex,
    String path,
    WasmComponentTypeKind expectedKind,
    List<WasmComponentTypeDefinition>? definitions, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (definitions == null) {
      validateComponentTypeIndex(
        typeIndex,
        path,
        expectedKind,
        indexDescription: indexDescription,
        targetDescription: targetDescription,
      );
      return;
    }

    validateComponentTypeIndexInDefinitions(
      typeIndex,
      path,
      definitions,
      expectedKind,
      indexDescription: indexDescription,
      targetDescription: targetDescription,
    );
  }

  void validateAnyComponentTypeIndex(int? typeIndex, String path) {
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= typeDefinitions.length) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Unknown Wasm component type index: $typeIndex.',
        ),
      );
    }
  }

  void validateComponentTypeIndex(
    int? typeIndex,
    String path,
    WasmComponentTypeKind expectedKind, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= typeDefinitions.length) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Unknown Wasm component $indexDescription index: $typeIndex.',
        ),
      );
      return;
    }

    if (!componentTypeDefinitionMatches(
      typeDefinitions[typeIndex],
      expectedKind,
    )) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component $indexDescription index $typeIndex does not refer to $targetDescription.',
        ),
      );
    }
  }

  void validateComponentTypeIndexInDefinitions(
    int? typeIndex,
    String path,
    List<WasmComponentTypeDefinition> definitions,
    WasmComponentTypeKind expectedKind, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Unknown Wasm component $indexDescription index: $typeIndex.',
        ),
      );
      return;
    }

    if (!componentTypeDefinitionMatches(definitions[typeIndex], expectedKind)) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component $indexDescription index $typeIndex does not refer to $targetDescription.',
        ),
      );
    }
  }

  void validateComponentTypeIndexInCount(
    int? typeIndex,
    String path,
    WasmComponentTypeKind expectedKind,
    int typeCount, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= typeCount) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Unknown Wasm component $indexDescription index: $typeIndex.',
        ),
      );
      return;
    }

    if (!componentTypeDefinitionMatches(
      typeDefinitions[typeIndex],
      expectedKind,
    )) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component $indexDescription index $typeIndex does not refer to $targetDescription.',
        ),
      );
    }
  }

  void validateDefinedValueKindIndex(
    int? typeIndex,
    String path,
    WasmComponentDefinedValueTypeKind expectedKind,
    int typeCount, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= typeCount) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Unknown Wasm component $indexDescription index: $typeIndex.',
        ),
      );
      return;
    }

    final definition = typeDefinitions[typeIndex];
    if (definition.kind != WasmComponentTypeKind.definedValue ||
        definition.definedValue?.kind != expectedKind) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component $indexDescription index $typeIndex does not refer to $targetDescription.',
        ),
      );
    }
  }

  void validateDefinedValueKindIndexInDefinitions(
    int? typeIndex,
    String path,
    WasmComponentDefinedValueTypeKind expectedKind,
    List<WasmComponentTypeDefinition> definitions, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Unknown Wasm component $indexDescription index: $typeIndex.',
        ),
      );
      return;
    }

    final definition = definitions[typeIndex];
    if (definition.kind != WasmComponentTypeKind.definedValue ||
        definition.definedValue?.kind != expectedKind) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component $indexDescription index $typeIndex does not refer to $targetDescription.',
        ),
      );
    }
  }

  bool componentTypeDefinitionMatches(
    WasmComponentTypeDefinition definition,
    WasmComponentTypeKind expectedKind,
  ) {
    return switch (expectedKind) {
      WasmComponentTypeKind.definedValue =>
        definition.kind == WasmComponentTypeKind.definedValue &&
            definition.definedValue != null,
      WasmComponentTypeKind.function =>
        definition.kind == WasmComponentTypeKind.function &&
            definition.function != null,
      WasmComponentTypeKind.component =>
        definition.kind == WasmComponentTypeKind.component &&
            definition.component != null,
      WasmComponentTypeKind.instance =>
        definition.kind == WasmComponentTypeKind.instance &&
            definition.instance != null,
      WasmComponentTypeKind.resource =>
        definition.kind == WasmComponentTypeKind.resource &&
            definition.resource != null,
    };
  }

  void validateCoreModuleTypeIndex(int? typeIndex, String path) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= coreTypes.length) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Unknown Wasm component core module type index: $typeIndex.',
        ),
      );
      return;
    }

    if (coreTypes[typeIndex].kind != WasmComponentCoreTypeKind.module) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component core module type index $typeIndex does not refer to a core module type.',
        ),
      );
    }
  }

  void validateCanonicalDefinition(
    WasmComponentCanonicalDefinition definition,
    String path, {
    List<WasmComponentTypeDefinition>? visibleTypeDefinitions,
    WasmComponentTypeScope? visibleTypeScope,
    List<WasmComponentFunctionType?>? functionTypes,
    List<WasmComponentFunctionTypeContext?>? functionTypeContexts,
  }) {
    if (definition.kind == WasmComponentCanonicalKind.lift) {
      validateComponentTypeIndexInMaybeDefinitions(
        definition.typeIndex,
        '$path.type',
        WasmComponentTypeKind.function,
        visibleTypeDefinitions,
        indexDescription: 'function type',
        targetDescription: 'a function type',
      );
    }

    if (canonicalDefinitionUsesResourceType(definition.kind)) {
      validateComponentResourceTypeIndex(
        definition.typeIndex,
        '$path.type',
        scopedTypeDefinitions: visibleTypeDefinitions,
      );
      if (definition.kind == WasmComponentCanonicalKind.resourceNew ||
          definition.kind == WasmComponentCanonicalKind.resourceRep) {
        final resourceDefinition = _entryAt(
          visibleTypeDefinitions ?? typeDefinitions,
          definition.typeIndex,
        );
        if (resourceDefinition?.resource != null &&
            (resourceDefinition!.resource!.isAbstract ||
                !typeDefinitions.contains(resourceDefinition))) {
          errors.add(
            WasmComponentValidationError(
              path: '$path.type',
              message:
                  'Wasm component canonical ${definition.kind.name} requires a locally-defined resource type.',
            ),
          );
        }
      }
    }

    if (definition.kind == WasmComponentCanonicalKind.contextGet ||
        definition.kind == WasmComponentCanonicalKind.contextSet) {
      final contextIndex = definition.contextIndex;
      if (contextIndex == null || contextIndex >= 2) {
        errors.add(
          WasmComponentValidationError(
            path: '$path.context',
            message:
                'Wasm component ${canonicalDefinitionDescription(definition.kind)} context index must be less than 2.',
          ),
        );
      }
    }

    validateCanonicalOptions(definition.options, '$path.options');
    validateCanonicalAllowedOptions(definition, path);
    validateCanonicalOptionRequirements(
      definition,
      path,
      visibleTypeDefinitions: visibleTypeDefinitions,
      visibleTypeScope: visibleTypeScope,
      functionTypes: functionTypes,
      functionTypeContexts: functionTypeContexts,
    );
    validateComponentValueType(
      definition.result?.valueType,
      '$path.result',
      scopedTypeDefinitions: visibleTypeDefinitions,
    );
    if (definition.kind == WasmComponentCanonicalKind.taskReturn) {
      validateValueTypeDoesNotContainBorrow(
        definition.result?.valueType,
        '$path.result',
        'task.return result type',
        scopedTypeDefinitions: visibleTypeDefinitions,
      );
    }
  }

  void validateCanonicalOptions(
    List<WasmComponentCanonicalOption> options,
    String path,
  ) {
    final seenKinds = <WasmComponentCanonicalOptionKind>{};
    WasmComponentCanonicalOptionKind? stringEncoding;

    for (var i = 0; i < options.length; i++) {
      final optionKind = options[i].kind;
      if (canonicalOptionIsStringEncoding(optionKind)) {
        if (stringEncoding == null) {
          stringEncoding = optionKind;
          continue;
        }

        errors.add(
          WasmComponentValidationError(
            path: '$path[$i]',
            message: stringEncoding == optionKind
                ? 'Duplicate Wasm component canonical string encoding option: ${optionKind.name}.'
                : 'Conflicting Wasm component canonical string encoding option: ${stringEncoding.name} and ${optionKind.name}.',
          ),
        );
        continue;
      }

      if (!seenKinds.add(optionKind)) {
        errors.add(
          WasmComponentValidationError(
            path: '$path[$i]',
            message:
                'Duplicate Wasm component canonical option: ${optionKind.name}.',
          ),
        );
      }
    }
  }

  void validateCanonicalAllowedOptions(
    WasmComponentCanonicalDefinition definition,
    String path,
  ) {
    for (var i = 0; i < definition.options.length; i++) {
      final optionKind = definition.options[i].kind;
      if (definition.kind == WasmComponentCanonicalKind.taskReturn &&
          !canonicalTaskReturnAllowsOption(optionKind)) {
        errors.add(
          WasmComponentValidationError(
            path: '$path.options[$i]',
            message:
                'Wasm component task.return cannot use ${optionKind.name} option.',
          ),
        );
      }

      if (definition.kind == WasmComponentCanonicalKind.lower &&
          canonicalLowerDisallowsOption(optionKind)) {
        errors.add(
          WasmComponentValidationError(
            path: '$path.options[$i]',
            message:
                'Wasm component canon lower cannot use ${optionKind.name} option.',
          ),
        );
      }

      if (canonicalDefinitionUsesStreamOrFutureCopy(definition.kind) &&
          !canonicalStreamOrFutureCopyAllowsOption(optionKind)) {
        errors.add(
          WasmComponentValidationError(
            path: '$path.options[$i]',
            message:
                'Wasm component stream or future copy cannot use ${optionKind.name} option.',
          ),
        );
      }
    }
  }

  bool canonicalTaskReturnAllowsOption(WasmComponentCanonicalOptionKind kind) {
    return canonicalOptionIsStringEncoding(kind) ||
        kind == WasmComponentCanonicalOptionKind.memory;
  }

  bool canonicalLowerDisallowsOption(WasmComponentCanonicalOptionKind kind) {
    return kind == WasmComponentCanonicalOptionKind.postReturn ||
        kind == WasmComponentCanonicalOptionKind.callback;
  }

  bool canonicalStreamOrFutureCopyAllowsOption(
    WasmComponentCanonicalOptionKind kind,
  ) {
    return canonicalOptionIsStringEncoding(kind) ||
        kind == WasmComponentCanonicalOptionKind.memory ||
        kind == WasmComponentCanonicalOptionKind.realloc ||
        kind == WasmComponentCanonicalOptionKind.async;
  }

  bool canonicalLowerParametersRequireMemory(
    WasmComponentCanonicalDefinition definition, {
    List<WasmComponentTypeDefinition>? visibleTypeDefinitions,
    List<WasmComponentFunctionType?>? functionTypes,
    WasmComponentTypeScope? typeScope,
  }) {
    if (definition.kind != WasmComponentCanonicalKind.lower ||
        functionTypes == null) {
      return false;
    }

    final functionType = componentFunctionTypeAt(
      functionTypes,
      definition.functionIndex,
    );
    if (functionType == null) {
      return false;
    }

    return functionType.params.any(
      (param) => valueTypeContainsListOrString(
        param.type,
        scopedTypeDefinitions: visibleTypeDefinitions,
        typeScope: typeScope,
      ),
    );
  }

  bool canonicalLowerResultRequiresRealloc(
    WasmComponentCanonicalDefinition definition, {
    List<WasmComponentTypeDefinition>? visibleTypeDefinitions,
    List<WasmComponentFunctionType?>? functionTypes,
    WasmComponentTypeScope? typeScope,
  }) {
    if (definition.kind != WasmComponentCanonicalKind.lower ||
        functionTypes == null) {
      return false;
    }

    final functionType = componentFunctionTypeAt(
      functionTypes,
      definition.functionIndex,
    );
    if (functionType == null) {
      return false;
    }

    return valueTypeContainsListOrString(
      functionType.result,
      scopedTypeDefinitions: visibleTypeDefinitions,
      typeScope: typeScope,
    );
  }

  bool canonicalLiftParametersRequireRealloc(
    WasmComponentCanonicalDefinition definition, {
    List<WasmComponentTypeDefinition>? visibleTypeDefinitions,
    WasmComponentTypeScope? typeScope,
  }) {
    if (definition.kind != WasmComponentCanonicalKind.lift) {
      return false;
    }

    final functionType = componentFunctionType(
      definition.typeIndex,
      definitions: visibleTypeDefinitions,
    );
    if (functionType == null) {
      return false;
    }

    return functionType.params.any(
      (param) => valueTypeContainsListOrString(
        param.type,
        scopedTypeDefinitions: visibleTypeDefinitions,
        typeScope: typeScope,
      ),
    );
  }

  bool canonicalLiftResultRequiresMemory(
    WasmComponentCanonicalDefinition definition, {
    List<WasmComponentTypeDefinition>? visibleTypeDefinitions,
    WasmComponentTypeScope? typeScope,
  }) {
    if (definition.kind != WasmComponentCanonicalKind.lift) {
      return false;
    }

    final functionType = componentFunctionType(
      definition.typeIndex,
      definitions: visibleTypeDefinitions,
    );
    if (functionType == null) {
      return false;
    }

    return valueTypeContainsListOrString(
      functionType.result,
      scopedTypeDefinitions: visibleTypeDefinitions,
      typeScope: typeScope,
    );
  }

  bool canonicalStreamOrFutureReadRequiresRealloc(
    WasmComponentCanonicalDefinition definition,
    List<WasmComponentTypeDefinition> visibleTypeDefinitions,
    WasmComponentTypeScope? typeScope,
  ) {
    if (definition.kind != WasmComponentCanonicalKind.streamRead &&
        definition.kind != WasmComponentCanonicalKind.futureRead) {
      return false;
    }

    final asyncType = canonicalStreamOrFutureType(
      definition,
      visibleTypeDefinitions,
    );
    return valueTypeContainsListOrString(
      asyncType?.elementType,
      scopedTypeDefinitions: visibleTypeDefinitions,
      typeScope:
          typeScope?.definitionContextAt(definition.typeIndex)?.typeScope ??
          typeScope,
    );
  }

  void validateCanonicalOptionRequirements(
    WasmComponentCanonicalDefinition definition,
    String path, {
    List<WasmComponentTypeDefinition>? visibleTypeDefinitions,
    WasmComponentTypeScope? visibleTypeScope,
    List<WasmComponentFunctionType?>? functionTypes,
    List<WasmComponentFunctionTypeContext?>? functionTypeContexts,
  }) {
    final functionTypeScope =
        definition.kind == WasmComponentCanonicalKind.lower
        ? _entryAt(
                functionTypeContexts ??
                    const <WasmComponentFunctionTypeContext?>[],
                definition.functionIndex,
              )?.typeScope ??
              visibleTypeScope
        : visibleTypeScope
                  ?.definitionContextAt(definition.typeIndex)
                  ?.typeScope ??
              visibleTypeScope;
    final hasMemory = canonicalOptionsContain(
      definition.options,
      WasmComponentCanonicalOptionKind.memory,
    );
    final hasAsync = canonicalOptionsContain(
      definition.options,
      WasmComponentCanonicalOptionKind.async,
    );
    final hasPostReturn = canonicalOptionsContain(
      definition.options,
      WasmComponentCanonicalOptionKind.postReturn,
    );
    final hasRealloc = canonicalOptionsContain(
      definition.options,
      WasmComponentCanonicalOptionKind.realloc,
    );

    if (!hasMemory &&
        canonicalDefinitionRequiresMemoryOption(definition.kind)) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component ${canonicalDefinitionDescription(definition.kind)} requires a memory option.',
        ),
      );
    }

    final result = definition.result?.valueType;
    if (!hasMemory &&
        definition.kind == WasmComponentCanonicalKind.taskReturn &&
        result != null &&
        (valueTypeContainsListOrString(
              result,
              scopedTypeDefinitions: visibleTypeDefinitions,
              typeScope: visibleTypeScope,
            ) ||
            (flatCoreTypeCodes(
                      result,
                      visibleTypeScope,
                      definitions: visibleTypeDefinitions,
                    )?.length ??
                    0) >
                16)) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component task.return result type requires a memory option.',
        ),
      );
    }

    if (hasRealloc && !hasMemory) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component canonical definition with a realloc option requires a memory option.',
        ),
      );
    }

    if (!hasMemory &&
        canonicalLiftResultRequiresMemory(
          definition,
          visibleTypeDefinitions: visibleTypeDefinitions,
          typeScope: functionTypeScope,
        )) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component canon lift result lowering requires a memory option.',
        ),
      );
    }

    if (!hasMemory &&
        canonicalLowerParametersRequireMemory(
          definition,
          visibleTypeDefinitions: visibleTypeDefinitions,
          functionTypes: functionTypes,
          typeScope: functionTypeScope,
        )) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component canon lower parameter lowering requires a memory option.',
        ),
      );
    }

    if (!hasRealloc &&
        canonicalLiftParametersRequireRealloc(
          definition,
          visibleTypeDefinitions: visibleTypeDefinitions,
          typeScope: functionTypeScope,
        )) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component canon lift parameter lifting requires a realloc option.',
        ),
      );
    }

    if (!hasRealloc &&
        canonicalLowerResultRequiresRealloc(
          definition,
          visibleTypeDefinitions: visibleTypeDefinitions,
          functionTypes: functionTypes,
          typeScope: functionTypeScope,
        )) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component canon lower result lifting requires a realloc option.',
        ),
      );
    }

    if (!hasRealloc &&
        visibleTypeDefinitions != null &&
        canonicalStreamOrFutureReadRequiresRealloc(
          definition,
          visibleTypeDefinitions,
          visibleTypeScope,
        )) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component stream or future read definition with a dynamic element type requires a realloc option.',
        ),
      );
    }

    if (!hasRealloc &&
        canonicalDefinitionRequiresReallocOption(definition.kind)) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component ${canonicalDefinitionDescription(definition.kind)} requires a realloc option.',
        ),
      );
    }

    if (hasAsync && canonicalDefinitionDisallowsAsyncOption(definition.kind)) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component ${canonicalDefinitionDescription(definition.kind)} cannot use async option.',
        ),
      );
    }

    if (hasAsync) {
      final type = switch (definition.kind) {
        WasmComponentCanonicalKind.lift => componentFunctionType(
          definition.typeIndex,
          definitions: visibleTypeDefinitions,
        ),
        WasmComponentCanonicalKind.lower when functionTypes != null =>
          componentFunctionTypeAt(functionTypes, definition.functionIndex),
        _ => null,
      };
      if (type != null && !type.isAsync) {
        errors.add(
          WasmComponentValidationError(
            path: '$path.options',
            message:
                'Wasm component async option requires an async function type.',
          ),
        );
      }
    }
    if (hasAsync && hasPostReturn) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component ${canonicalDefinitionDescription(definition.kind)} cannot use async with postReturn option.',
        ),
      );
    }

    if (!hasMemory &&
        visibleTypeDefinitions != null &&
        canonicalDefinitionUsesStreamOrFutureCopy(definition.kind) &&
        canonicalStreamOrFutureType(
              definition,
              visibleTypeDefinitions,
            )?.elementType !=
            null) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component stream or future copy definition with an element type requires a memory option.',
        ),
      );
    }
  }

  WasmComponentDefinedValueType? canonicalStreamOrFutureType(
    WasmComponentCanonicalDefinition definition,
    List<WasmComponentTypeDefinition> visibleTypeDefinitions,
  ) {
    final typeIndex = definition.typeIndex;
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= visibleTypeDefinitions.length) {
      return null;
    }

    final typeDefinition = visibleTypeDefinitions[typeIndex];
    if (typeDefinition.kind != WasmComponentTypeKind.definedValue) {
      return null;
    }

    final definedValue = typeDefinition.definedValue;
    if (definedValue == null) {
      return null;
    }

    final expectedKind = switch (definition.kind) {
      WasmComponentCanonicalKind.streamRead ||
      WasmComponentCanonicalKind.streamWrite =>
        WasmComponentDefinedValueTypeKind.stream,
      WasmComponentCanonicalKind.futureRead ||
      WasmComponentCanonicalKind.futureWrite =>
        WasmComponentDefinedValueTypeKind.future,
      _ => null,
    };
    if (definedValue.kind != expectedKind) {
      return null;
    }

    return definedValue;
  }

  bool canonicalOptionsContain(
    List<WasmComponentCanonicalOption> options,
    WasmComponentCanonicalOptionKind kind,
  ) {
    return options.any((option) => option.kind == kind);
  }

  String canonicalDefinitionDescription(WasmComponentCanonicalKind kind) {
    return switch (kind) {
      WasmComponentCanonicalKind.errorContextNew => 'error-context.new',
      WasmComponentCanonicalKind.errorContextDebugMessage =>
        'error-context.debug-message',
      _ => kind.name,
    };
  }

  bool canonicalOptionIsStringEncoding(
    WasmComponentCanonicalOptionKind optionKind,
  ) {
    return optionKind == WasmComponentCanonicalOptionKind.stringEncodingUtf8 ||
        optionKind == WasmComponentCanonicalOptionKind.stringEncodingUtf16 ||
        optionKind ==
            WasmComponentCanonicalOptionKind.stringEncodingLatin1Utf16;
  }

  void validateDefinitionEvents(
    List<_WasmComponentDefinitionEvent> events, {
    required List<WasmComponentImport> imports,
    required List<WasmComponentExport> exports,
    required List<WasmComponentCoreInstance> coreInstances,
    required List<_CoreDefinition> coreModules,
    required List<WasmComponentInstance> instances,
    required List<WasmComponentAlias> aliases,
    required List<WasmComponentCanonicalDefinition> canonicalDefinitions,
    required List<WasmComponent> components,
    required List<WasmComponentStart> starts,
    required List<WasmComponentValueDefinition> valueDefinitions,
  }) {
    final functionTypes = <WasmComponentFunctionType?>[];
    final collectCoreFunctionTypes = typeDefinitions.any(
      _componentTypeDefinitionNeedsFunctionIndexValidation,
    );
    final coreFunctionTypes = <_WasmComponentCoreFunctionType?>[];
    final coreMemoryAddressTypeCodes = <int?>[];
    final visibleCoreTypes = <WasmComponentCoreType>[];
    final coreModuleTypeExports = <_WasmComponentCoreExportTypes?>[];
    final coreModuleExportsByIndex = <_WasmComponentCoreExportTypes?>[];
    final coreInstanceExportsByIndex = <_WasmComponentCoreExportTypes?>[];
    final functionTypeContexts = <WasmComponentFunctionTypeContext?>[];
    final valueEntries = <_WasmComponentValueIndexEntry>[];
    final instanceExportMaps = <_WasmComponentInstanceExportMap?>[];
    final componentIndexEntries = <WasmComponent?>[];
    final componentSignatures = <_WasmComponentSignature?>[];
    _WasmComponentExternNameSet? importNames;
    _WasmComponentExternNameSet? exportNames;
    final visibleTypeDefinitions = <WasmComponentTypeDefinition>[];
    final visibleTypeDefinitionContexts =
        <WasmComponentTypeDefinitionContext>[];
    final visibleTypeScope = WasmComponentTypeScope._(
      visibleTypeDefinitionContexts,
      [for (final scope in outerAliasScopes) scope.typeScope],
    );
    var decodedTypeDefinitionCount = 0;

    void addVisibleType(
      WasmComponentTypeDefinition definition, {
      WasmComponentTypeDefinitionContext? context,
    }) {
      visibleTypeDefinitions.add(definition);
      visibleTypeDefinitionContexts.add(
        context ??
            WasmComponentTypeDefinitionContext(
              definition: definition,
              typeScope: visibleTypeScope,
            ),
      );
    }

    void validateDecodedTypeDefinitionsTo(int count) {
      while (decodedTypeDefinitionCount < count) {
        final definitionIndex = decodedTypeDefinitionCount;
        validateComponentTypeDefinition(
          typeDefinitions[definitionIndex],
          'type[$definitionIndex]',
          scopedTypeDefinitions: visibleTypeDefinitions,
          outerTypeScopes: <_WasmComponentTypeAliasScope>[
            _WasmComponentTypeAliasScope(
              definitions: visibleTypeDefinitions,
              crossesComponentBoundary: false,
              typeScope: visibleTypeScope,
            ),
            for (final outerScope in outerAliasScopes)
              _WasmComponentTypeAliasScope(
                definitions: outerScope.typeDefinitions,
                crossesComponentBoundary: true,
                typeScope: outerScope.typeScope,
              ),
          ],
        );
        addVisibleType(typeDefinitions[definitionIndex]);
        decodedTypeDefinitionCount++;
      }
    }

    final coreCounts = _WasmComponentCoreIndexCounts();
    var componentCount = 0;
    var instanceCount = 0;
    for (final event in events) {
      switch (event.kind) {
        case _WasmComponentDefinitionEventKind.import:
          final import = imports[event.index];
          validateImportName(
            import,
            'import[${event.index}].name',
            importNames ??= _WasmComponentExternNameSet(),
          );
          final descriptor = import.descriptor;
          validateExternDescriptor(
            descriptor,
            'import[${event.index}].descriptor',
            visibleTypeDefinitions: visibleTypeDefinitions,
          );
          WasmComponentValueType? equalityValueType;
          if (descriptor.kind == WasmComponentExternKind.value &&
              descriptor.boundKind == WasmComponentExternBoundKind.equality) {
            validateComponentValueIndex(
              descriptor.valueIndex,
              'import[${event.index}].descriptor.value',
              valueEntries.length,
            );
            equalityValueType = componentValueTypeAt(
              valueEntries,
              descriptor.valueIndex,
            );
          }
          if (descriptor.kind == WasmComponentExternKind.function) {
            functionTypes.add(
              componentFunctionType(
                descriptor.typeIndex,
                definitions: visibleTypeDefinitions,
              ),
            );
            functionTypeContexts.add(
              _componentFunctionTypeContextFromDefinitions(
                visibleTypeDefinitions,
                descriptor.typeIndex,
                typeScope: visibleTypeScope,
              ),
            );
          } else if (descriptor.kind == WasmComponentExternKind.value) {
            valueEntries.add(
              _WasmComponentValueIndexEntry(
                originPath: 'import[${event.index}]',
                type:
                    descriptor.boundKind ==
                        WasmComponentExternBoundKind.equality
                    ? equalityValueType
                    : descriptor.valueType,
                typeScope:
                    descriptor.boundKind ==
                            WasmComponentExternBoundKind.equality &&
                        descriptor.valueIndex != null &&
                        descriptor.valueIndex! >= 0 &&
                        descriptor.valueIndex! < valueEntries.length
                    ? valueEntries[descriptor.valueIndex!].typeScope
                    : visibleTypeScope,
              ),
            );
          } else if (descriptor.kind == WasmComponentExternKind.coreModule) {
            final typeIndex = descriptor.typeIndex;
            if (collectCoreFunctionTypes) {
              coreModuleExportsByIndex.add(
                _entryAt(coreModuleTypeExports, typeIndex),
              );
            }
            coreCounts.add(WasmComponentCoreSortKind.module);
          } else if (descriptor.kind == WasmComponentExternKind.component) {
            componentIndexEntries.add(null);
            componentSignatures.add(
              _componentImportSignature(descriptor, visibleTypeScope),
            );
            componentCount++;
          } else if (descriptor.kind == WasmComponentExternKind.instance) {
            instanceExportMaps.add(
              _componentImportInstanceExportTypeMap(
                descriptor,
                visibleTypeDefinitions,
                visibleTypeScope: visibleTypeScope,
              ),
            );
            instanceCount++;
          } else if (descriptor.kind == WasmComponentExternKind.componentType) {
            final introduced = _componentTypeImportDefinitionIntroducedBy(
              descriptor,
              visibleTypeDefinitions,
            );
            if (introduced != null) {
              addVisibleType(
                introduced,
                context:
                    descriptor.boundKind ==
                        WasmComponentExternBoundKind.equality
                    ? visibleTypeScope.definitionContextAt(descriptor.typeIndex)
                    : null,
              );
            }
          }
        case _WasmComponentDefinitionEventKind.export:
          final export = exports[event.index];
          validateExportName(
            export,
            'export[${event.index}].name',
            exportNames ??= _WasmComponentExternNameSet(),
          );
          validateExternDescriptor(
            export.descriptor,
            'export[${event.index}].descriptor',
            visibleTypeDefinitions: visibleTypeDefinitions,
          );
          validateExportDefinition(
            export,
            'export[${event.index}]',
            functionTypes: functionTypes,
            functionTypeContexts: functionTypeContexts,
            valueEntries: valueEntries,
            coreCounts: coreCounts,
            visibleTypeDefinitions: visibleTypeDefinitions,
            componentCount: componentCount,
            instanceCount: instanceCount,
          );
          if (export.sort.kind == WasmComponentSortKind.component) {
            componentIndexEntries.add(
              _componentAt(componentIndexEntries, export.sort.index),
            );
            componentSignatures.add(
              _entryAt(componentSignatures, export.sort.index),
            );
            componentCount++;
          } else if (export.sort.kind == WasmComponentSortKind.instance) {
            instanceExportMaps.add(
              _componentExportMapAt(instanceExportMaps, export.sort.index),
            );
            instanceCount++;
          } else if (export.sort.kind == WasmComponentSortKind.core &&
              export.sort.coreKind != null) {
            if (collectCoreFunctionTypes &&
                export.sort.coreKind == WasmComponentCoreSortKind.module) {
              coreModuleExportsByIndex.add(
                _entryAt(coreModuleExportsByIndex, export.sort.index),
              );
            } else if (collectCoreFunctionTypes &&
                export.sort.coreKind == WasmComponentCoreSortKind.function) {
              coreFunctionTypes.add(
                _entryAt(coreFunctionTypes, export.sort.index),
              );
            } else if (collectCoreFunctionTypes &&
                export.sort.coreKind == WasmComponentCoreSortKind.instance) {
              coreInstanceExportsByIndex.add(
                _entryAt(coreInstanceExportsByIndex, export.sort.index),
              );
            } else if (collectCoreFunctionTypes &&
                export.sort.coreKind == WasmComponentCoreSortKind.memory) {
              coreMemoryAddressTypeCodes.add(
                _entryAt(coreMemoryAddressTypeCodes, export.sort.index),
              );
            }
            coreCounts.add(export.sort.coreKind!);
          } else if (export.sort.kind == WasmComponentSortKind.componentType) {
            final exportedTypeDefinition = componentTypeDefinitionAt(
              visibleTypeDefinitions,
              export.sort.index,
            );
            if (exportedTypeDefinition != null) {
              addVisibleType(
                exportedTypeDefinition,
                context: visibleTypeScope.definitionContextAt(
                  export.sort.index,
                ),
              );
            }
          }
        case _WasmComponentDefinitionEventKind.coreType:
          final type = coreTypes[event.index];
          validateCoreTypeDefinition(
            type,
            'coreType[${event.index}]',
            outerCoreTypes: visibleCoreTypes,
          );
          for (final entry
              in type.kind == WasmComponentCoreTypeKind.recursive
                  ? type.types
                  : [type]) {
            if (collectCoreFunctionTypes) {
              coreModuleTypeExports.add(
                coreModuleTypeFunctionExports(entry, visibleCoreTypes),
              );
            }
            visibleCoreTypes.add(entry);
            coreCounts.add(WasmComponentCoreSortKind.type);
          }
        case _WasmComponentDefinitionEventKind.coreModule:
          final definition = coreModules[event.index];
          final path = 'coreModule[${event.index}]';
          try {
            definition.compiled;
          } on FormatException catch (error) {
            errors.add(
              WasmComponentValidationError(path: path, message: error.message),
            );
          } on UnsupportedError catch (error) {
            errors.add(
              WasmComponentValidationError(
                path: path,
                message: error.toString(),
              ),
            );
          }
          if (collectCoreFunctionTypes) {
            coreModuleExportsByIndex.add(coreModuleExports(definition.module));
          }
          coreCounts.add(WasmComponentCoreSortKind.module);
        case _WasmComponentDefinitionEventKind.coreInstance:
          final coreInstance = coreInstances[event.index];
          validateCoreInstanceDefinition(
            coreInstance,
            'coreInstance[${event.index}]',
            coreCounts: coreCounts,
          );
          if (collectCoreFunctionTypes) {
            coreInstanceExportsByIndex.add(
              coreInstance.kind == WasmComponentCoreInstanceKind.instantiate
                  ? _entryAt(coreModuleExportsByIndex, coreInstance.moduleIndex)
                  : (
                      functions: {
                        for (final export in coreInstance.exports)
                          if (export.sort.kind ==
                                  WasmComponentCoreSortKind.function &&
                              _entryAt(coreFunctionTypes, export.sort.index) !=
                                  null)
                            export.name: coreFunctionTypes[export.sort.index]!,
                      },
                      memories: {
                        for (final export in coreInstance.exports)
                          if (export.sort.kind ==
                                  WasmComponentCoreSortKind.memory &&
                              _entryAt(
                                    coreMemoryAddressTypeCodes,
                                    export.sort.index,
                                  ) !=
                                  null)
                            export.name:
                                coreMemoryAddressTypeCodes[export.sort.index]!,
                      },
                    ),
            );
          }
          coreCounts.add(WasmComponentCoreSortKind.instance);
        case _WasmComponentDefinitionEventKind.component:
          final childTypeScope = WasmComponentTypeScope._(
            List<WasmComponentTypeDefinitionContext>.unmodifiable(
              visibleTypeDefinitionContexts,
            ),
            visibleTypeScope._outerScopes,
          );
          final childOuterAliasScopes = <_WasmComponentOuterAliasScope>[
            _WasmComponentOuterAliasScope(
              typeDefinitions: List<WasmComponentTypeDefinition>.unmodifiable(
                visibleTypeDefinitions,
              ),
              typeScope: childTypeScope,
              coreModuleCount: coreCounts.count(
                WasmComponentCoreSortKind.module,
              ),
              componentCount: componentCount,
              components: List.unmodifiable(componentIndexEntries),
              componentSignatures: List.unmodifiable(componentSignatures),
            ),
            ...outerAliasScopes,
          ];
          final child = components[event.index]._withOuterAliasScopes(
            childOuterAliasScopes,
          );
          for (final error in child.validate()) {
            errors.add(
              WasmComponentValidationError(
                path: 'component[${event.index}].${error.path}',
                message: error.message,
              ),
            );
          }
          componentIndexEntries.add(child);
          componentSignatures.add(_componentSignature(child));
          componentCount++;
        case _WasmComponentDefinitionEventKind.instance:
          final instance = instances[event.index];
          validateInstanceDefinition(
            instance,
            'instance[${event.index}]',
            functionTypes: functionTypes,
            functionTypeContexts: functionTypeContexts,
            visibleTypeScope: visibleTypeScope,
            instanceExportMaps: instanceExportMaps,
            valueEntries: valueEntries,
            visibleTypeDefinitions: visibleTypeDefinitions,
            coreCounts: coreCounts,
            componentIndexEntries: componentIndexEntries,
            componentSignatures: componentSignatures,
            componentCount: componentCount,
            instanceCount: instanceCount,
          );
          instanceExportMaps.add(
            componentInstanceExportMap(
              instance,
              componentIndexEntries: componentIndexEntries,
              componentSignatures: componentSignatures,
              functionTypes: functionTypes,
              functionTypeContexts: functionTypeContexts,
              valueEntries: valueEntries,
              visibleTypeDefinitions: visibleTypeDefinitions,
              visibleTypeScope: visibleTypeScope,
              instanceExportMaps: instanceExportMaps,
            ),
          );
          instanceCount++;
        case _WasmComponentDefinitionEventKind.typeCount:
          validateDecodedTypeDefinitionsTo(event.index);
        case _WasmComponentDefinitionEventKind.type:
          validateTypeDefinitionFunctionIndexes(
            typeDefinitions[event.index],
            'type[${event.index}]',
            coreCounts: coreCounts,
            coreFunctionTypes: coreFunctionTypes,
          );
        case _WasmComponentDefinitionEventKind.alias:
          final alias = aliases[event.index];
          final currentOuterAliasScope = _WasmComponentOuterAliasScope(
            typeDefinitions: visibleTypeDefinitions,
            typeScope: visibleTypeScope,
            coreModuleCount: coreCounts.count(WasmComponentCoreSortKind.module),
            componentCount: componentCount,
          );
          final aliasIsValid = validateAliasDefinition(
            alias,
            'alias[${event.index}]',
            coreCounts: coreCounts,
            instanceCount: instanceCount,
            instanceExportMaps: instanceExportMaps,
            currentOuterAliasScope: currentOuterAliasScope,
          );
          if (!aliasIsValid) {
            break;
          }
          final sort = alias.sort;
          if (sort.kind == WasmComponentSortKind.core &&
              sort.coreKind != null) {
            if (collectCoreFunctionTypes &&
                sort.coreKind == WasmComponentCoreSortKind.function) {
              coreFunctionTypes.add(
                _entryAt(
                  coreInstanceExportsByIndex,
                  alias.target.coreInstanceIndex,
                )?.functions[alias.target.name],
              );
            } else if (collectCoreFunctionTypes &&
                sort.coreKind == WasmComponentCoreSortKind.module) {
              coreModuleExportsByIndex.add(null);
            } else if (collectCoreFunctionTypes &&
                sort.coreKind == WasmComponentCoreSortKind.instance) {
              coreInstanceExportsByIndex.add(null);
            } else if (collectCoreFunctionTypes &&
                sort.coreKind == WasmComponentCoreSortKind.memory) {
              coreMemoryAddressTypeCodes.add(
                _entryAt(
                  coreInstanceExportsByIndex,
                  alias.target.coreInstanceIndex,
                )?.memories[alias.target.name],
              );
            }
            coreCounts.add(sort.coreKind!);
          }
          final knownAliasEntry = knownComponentInstanceExportAliasEntry(
            alias,
            instanceExportMaps,
          );
          if (sort.kind == WasmComponentSortKind.function) {
            functionTypes.add(knownAliasEntry?.function);
            functionTypeContexts.add(knownAliasEntry?.functionContext);
          } else if (sort.kind == WasmComponentSortKind.value) {
            valueEntries.add(
              _WasmComponentValueIndexEntry(
                originPath: 'alias[${event.index}]',
                type: knownAliasEntry?.value,
                typeScope: knownAliasEntry?.valueTypeScope,
              ),
            );
          } else if (sort.kind == WasmComponentSortKind.component) {
            final depth = alias.target.componentDepth;
            final outerComponents =
                alias.target.kind != WasmComponentAliasTargetKind.outer
                ? const <WasmComponent?>[]
                : depth == 0
                ? componentIndexEntries
                : depth != null && depth > 0 && depth <= outerAliasScopes.length
                ? outerAliasScopes[depth - 1].components
                : const <WasmComponent?>[];
            componentIndexEntries.add(
              knownAliasEntry?.component ??
                  _componentAt(outerComponents, alias.target.index),
            );
            final outerSignatures =
                alias.target.kind != WasmComponentAliasTargetKind.outer
                ? const <_WasmComponentSignature?>[]
                : depth == 0
                ? componentSignatures
                : depth != null && depth > 0 && depth <= outerAliasScopes.length
                ? outerAliasScopes[depth - 1].componentSignatures
                : const <_WasmComponentSignature?>[];
            componentSignatures.add(
              knownAliasEntry?.componentSignature ??
                  _entryAt(outerSignatures, alias.target.index),
            );
            componentCount++;
          } else if (sort.kind == WasmComponentSortKind.instance) {
            instanceExportMaps.add(knownAliasEntry?.instanceExports);
            instanceCount++;
          }
          final outerAliasContext = outerAliasTypeDefinitionContext(
            alias,
            currentOuterAliasScope,
          );
          final aliasedTypeContext =
              knownAliasEntry?.typeDefinitionContext ?? outerAliasContext;
          final aliasedTypeDefinition =
              aliasedTypeContext?.definition ??
              knownAliasEntry?.typeDefinition ??
              _componentInstanceExportAliasDefinition(
                alias,
                instanceExportMaps,
              ) ??
              outerAliasTypeDefinition(alias, currentOuterAliasScope);
          if (aliasedTypeDefinition != null) {
            addVisibleType(aliasedTypeDefinition, context: aliasedTypeContext);
          }
        case _WasmComponentDefinitionEventKind.canonical:
          final definition = canonicalDefinitions[event.index];
          validateCanonicalDefinition(
            definition,
            'canonical[${event.index}]',
            visibleTypeDefinitions: visibleTypeDefinitions,
            visibleTypeScope: visibleTypeScope,
            functionTypes: functionTypes,
            functionTypeContexts: functionTypeContexts,
          );
          if (definition.kind == WasmComponentCanonicalKind.lift) {
            validateCoreSortIndex(
              definition.coreFunctionIndex,
              'canonical[${event.index}].coreFunction',
              WasmComponentCoreSortKind.function,
              coreCounts,
            );
          }
          if (definition.kind == WasmComponentCanonicalKind.lower) {
            validateComponentFunctionIndex(
              definition.functionIndex,
              'canonical[${event.index}].function',
              functionTypes.length,
            );
          }
          validateCanonicalOptionIndexSpaces(
            definition.options,
            'canonical[${event.index}].options',
            coreCounts,
          );
          validateCanonicalDirectCoreIndexSpaces(
            definition,
            'canonical[${event.index}]',
            coreCounts,
            visibleCoreTypes,
          );
          validateCanonicalDirectTypeIndexSpaces(
            definition,
            'canonical[${event.index}]',
            visibleTypeDefinitions,
          );
          if (canonicalDefinitionIntroducesCoreFunction(definition.kind)) {
            if (collectCoreFunctionTypes) {
              coreFunctionTypes.add(
                canonicalCoreFunctionType(
                  definition,
                  functionTypeContexts,
                  visibleTypeDefinitions,
                  coreMemoryAddressTypeCodes,
                ),
              );
            }
            coreCounts.add(WasmComponentCoreSortKind.function);
          }
          if (definition.kind == WasmComponentCanonicalKind.lift) {
            functionTypes.add(
              componentFunctionType(
                definition.typeIndex,
                definitions: visibleTypeDefinitions,
              ),
            );
            functionTypeContexts.add(
              _componentFunctionTypeContextFromDefinitions(
                visibleTypeDefinitions,
                definition.typeIndex,
                typeScope: visibleTypeScope,
              ),
            );
          }
        case _WasmComponentDefinitionEventKind.start:
          final start = starts[event.index];
          valueEntries.addAll(
            validateStartDefinition(
              start,
              'start[${event.index}]',
              functionTypes: functionTypes,
              functionTypeContexts: functionTypeContexts,
              valueEntries: valueEntries,
              visibleTypeScope: visibleTypeScope,
            ).map(
              (type) => _WasmComponentValueIndexEntry(
                originPath: 'start[${event.index}].result',
                type: type,
                typeScope:
                    _componentFunctionTypeScopeAt(
                      functionTypeContexts,
                      start.functionIndex,
                    ) ??
                    visibleTypeScope,
              ),
            ),
          );
        case _WasmComponentDefinitionEventKind.value:
          final valueDefinition = valueDefinitions[event.index];
          validateComponentValueType(
            valueDefinition.type,
            'value[${event.index}].type',
            scopedTypeDefinitions: visibleTypeDefinitions,
          );
          if (staticValueTypeContainsRuntimeValue(
            valueDefinition.type,
            visibleTypeScope,
          )) {
            errors.add(
              WasmComponentValidationError(
                path: 'value[${event.index}].type',
                message:
                    'Wasm component static value type cannot contain own, borrow, future, stream, or error-context.',
              ),
            );
          }
          valueEntries.add(
            _WasmComponentValueIndexEntry(
              originPath: 'value[${event.index}]',
              type: valueDefinition.type,
              typeScope: visibleTypeScope,
            ),
          );
      }
    }

    if (errors.isEmpty) {
      validateConsumedValues(valueEntries);
    }
  }

  bool staticValueTypeContainsRuntimeValue(
    WasmComponentValueType? type,
    WasmComponentTypeScope scope, [
    Set<WasmComponentTypeDefinitionContext>? visiting,
  ]) {
    if (type == null) {
      return false;
    }
    if (type.primitive != null) {
      return type.primitive == WasmComponentPrimitiveValueType.errorContext;
    }
    final context = scope.definitionContextAt(type.typeIndex);
    final defined = context?.definition.definedValue;
    if (context == null || defined == null) {
      return false;
    }
    final active = visiting ?? <WasmComponentTypeDefinitionContext>{};
    if (!active.add(context)) {
      return false;
    }
    bool contains(WasmComponentValueType? child) =>
        staticValueTypeContainsRuntimeValue(child, context.typeScope, active);
    try {
      return switch (defined.kind) {
        WasmComponentDefinedValueTypeKind.own ||
        WasmComponentDefinedValueTypeKind.borrow ||
        WasmComponentDefinedValueTypeKind.stream ||
        WasmComponentDefinedValueTypeKind.future => true,
        WasmComponentDefinedValueTypeKind.primitive =>
          defined.primitive == WasmComponentPrimitiveValueType.errorContext,
        WasmComponentDefinedValueTypeKind.record => defined.fields.any(
          (field) => contains(field.type),
        ),
        WasmComponentDefinedValueTypeKind.variant => defined.cases.any(
          (case_) => contains(case_.type),
        ),
        WasmComponentDefinedValueTypeKind.list ||
        WasmComponentDefinedValueTypeKind.fixedList ||
        WasmComponentDefinedValueTypeKind.option => contains(
          defined.elementType,
        ),
        WasmComponentDefinedValueTypeKind.map =>
          contains(defined.keyType) || contains(defined.valueType),
        WasmComponentDefinedValueTypeKind.tuple => defined.types.any(contains),
        WasmComponentDefinedValueTypeKind.result =>
          contains(defined.okType) || contains(defined.errorType),
        WasmComponentDefinedValueTypeKind.flags ||
        WasmComponentDefinedValueTypeKind.enumeration => false,
      };
    } finally {
      active.remove(context);
    }
  }

  void validateImportName(
    WasmComponentImport import,
    String path,
    _WasmComponentExternNameSet seenImports,
  ) {
    validateNameAttributes(
      import.name,
      import.implementsInterface,
      import.versionSuffix,
      import.descriptor.kind == WasmComponentExternKind.instance,
      path,
    );
    final name = _WasmComponentExternNameSignature(
      import.name,
      import.versionSuffix,
    );
    final previousName = seenImports.add(name);
    if (previousName != null) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component import name ${name.displayName} conflicts with previous import name ${previousName.displayName}.',
        ),
      );
      return;
    }
  }

  void validateExportName(
    WasmComponentExport export,
    String path,
    _WasmComponentExternNameSet seenExports,
  ) {
    validateNameAttributes(
      export.name,
      export.implementsInterface,
      export.versionSuffix,
      export.sort.kind == WasmComponentSortKind.instance,
      path,
    );
    final name = _WasmComponentExternNameSignature(
      export.name,
      export.versionSuffix,
    );
    final previousName = seenExports.add(name);
    if (previousName != null) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component export name ${name.displayName} conflicts with previous export name ${previousName.displayName}.',
        ),
      );
      return;
    }
  }

  void validateTypeExportName(
    WasmComponentTypeExport export,
    String path,
    _WasmComponentExternNameSet seenExports,
  ) {
    validateNameAttributes(
      export.name,
      export.implementsInterface,
      export.versionSuffix,
      export.descriptor.kind == WasmComponentExternKind.instance,
      path,
    );
    final name = _WasmComponentExternNameSignature(
      export.name,
      export.versionSuffix,
    );
    final previousName = seenExports.add(name);
    if (previousName != null) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component export name ${name.displayName} conflicts with previous export name ${previousName.displayName}.',
        ),
      );
      return;
    }
  }

  void validateNameAttributes(
    String name,
    String? implementsInterface,
    String? versionSuffix,
    bool isInstance,
    String path,
  ) {
    if (versionSuffix != null) {
      final version = name.lastIndexOf('@');
      if (version < 0 ||
          !_isComponentInterfaceName(name) ||
          !_componentCanonicalVersion.hasMatch(name.substring(version + 1)) ||
          !_componentSemanticVersion.hasMatch(
            '${name.substring(version + 1)}$versionSuffix',
          )) {
        errors.add(
          WasmComponentValidationError(
            path: path,
            message:
                'Wasm component version suffix requires a canonical interface version and a valid complete semantic version.',
          ),
        );
      }
    }
    if (implementsInterface == null) {
      return;
    }
    if (!isInstance || !_componentPlainLabel.hasMatch(name)) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component implements attribute requires an instance with a plain name.',
        ),
      );
    }
    if (!_isComponentInterfaceName(implementsInterface)) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component implements attribute must name a valid interface: "$implementsInterface".',
        ),
      );
    }
  }

  void validateExportDefinition(
    WasmComponentExport export,
    String path, {
    required List<WasmComponentFunctionType?> functionTypes,
    required List<WasmComponentFunctionTypeContext?> functionTypeContexts,
    required List<_WasmComponentValueIndexEntry> valueEntries,
    required _WasmComponentCoreIndexCounts coreCounts,
    required List<WasmComponentTypeDefinition> visibleTypeDefinitions,
    required int componentCount,
    required int instanceCount,
  }) {
    switch (export.sort.kind) {
      case WasmComponentSortKind.function:
        validateComponentFunctionIndex(
          export.sort.index,
          '$path.sort',
          functionTypes.length,
        );
        functionTypes.add(
          componentFunctionTypeAt(functionTypes, export.sort.index),
        );
        functionTypeContexts.add(
          _componentFunctionTypeContextAt(
            functionTypeContexts,
            export.sort.index,
          ),
        );
      case WasmComponentSortKind.value:
        final valueType = consumeComponentValueIndex(
          export.sort.index,
          '$path.sort',
          valueEntries,
        );
        valueEntries.add(
          _WasmComponentValueIndexEntry(
            originPath: path,
            type: valueType,
            typeScope: export.sort.index < valueEntries.length
                ? valueEntries[export.sort.index].typeScope
                : null,
            requiresConsumption: false,
          ),
        );
      case WasmComponentSortKind.core:
        final coreKind = export.sort.coreKind;
        if (coreKind != null) {
          validateCoreSortIndex(
            export.sort.index,
            '$path.sort',
            coreKind,
            coreCounts,
          );
        }
        break;
      case WasmComponentSortKind.componentType:
        validateAnyComponentTypeIndexInMaybeDefinitions(
          export.sort.index,
          '$path.sort',
          visibleTypeDefinitions,
        );
        break;
      case WasmComponentSortKind.component:
        validateComponentIndex(export.sort.index, '$path.sort', componentCount);
      case WasmComponentSortKind.instance:
        validateComponentInstanceIndex(
          export.sort.index,
          '$path.sort',
          instanceCount,
        );
    }
  }

  WasmComponentTypeDefinition? componentTypeDefinitionAt(
    List<WasmComponentTypeDefinition> definitions,
    int? typeIndex,
  ) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
      return null;
    }
    return definitions[typeIndex];
  }

  void validateInstanceDefinition(
    WasmComponentInstance instance,
    String path, {
    required List<WasmComponentFunctionType?> functionTypes,
    required List<WasmComponentFunctionTypeContext?> functionTypeContexts,
    required WasmComponentTypeScope visibleTypeScope,
    required List<_WasmComponentInstanceExportMap?> instanceExportMaps,
    required List<_WasmComponentValueIndexEntry> valueEntries,
    required List<WasmComponentTypeDefinition> visibleTypeDefinitions,
    required _WasmComponentCoreIndexCounts coreCounts,
    required List<WasmComponent?> componentIndexEntries,
    required List<_WasmComponentSignature?> componentSignatures,
    required int componentCount,
    required int instanceCount,
  }) {
    switch (instance.kind) {
      case WasmComponentInstanceKind.instantiate:
        validateComponentIndex(
          instance.componentIndex,
          '$path.component',
          componentCount,
        );
        _validateUniqueNames(
          instance.arguments.map((argument) => argument.name),
          '$path.arguments',
          'instantiation argument',
          errors,
        );
        for (var i = 0; i < instance.arguments.length; i++) {
          validateComponentSortIndex(
            instance.arguments[i].sort,
            '$path.arguments[$i].sort',
            functionTypes: functionTypes,
            valueEntries: valueEntries,
            visibleTypeDefinitions: visibleTypeDefinitions,
            coreCounts: coreCounts,
            componentCount: componentCount,
            instanceCount: instanceCount,
          );
        }
        final component = _componentAt(
          componentIndexEntries,
          instance.componentIndex,
        );
        if (component != null) {
          validateInstantiationArguments(
            instance,
            component,
            path,
            functionTypeContexts: functionTypeContexts,
            visibleTypeScope: visibleTypeScope,
            instanceExportMaps: instanceExportMaps,
            componentSignatures: componentSignatures,
          );
        }
      case WasmComponentInstanceKind.inlineExports:
        _validateUniqueComponentExternNames(
          instance.exports.map(
            (export) => _WasmComponentExternNameSignature(
              export.name,
              export.versionSuffix,
            ),
          ),
          '$path.exports',
          'inline export',
          errors,
        );
        for (var i = 0; i < instance.exports.length; i++) {
          final export = instance.exports[i];
          validateNameAttributes(
            export.name,
            export.implementsInterface,
            export.versionSuffix,
            export.sort.kind == WasmComponentSortKind.instance,
            '$path.exports[$i].name',
          );
          validateComponentSortIndex(
            export.sort,
            '$path.exports[$i].sort',
            functionTypes: functionTypes,
            valueEntries: valueEntries,
            visibleTypeDefinitions: visibleTypeDefinitions,
            coreCounts: coreCounts,
            componentCount: componentCount,
            instanceCount: instanceCount,
          );
        }
    }
  }

  void validateInstantiationArguments(
    WasmComponentInstance instance,
    WasmComponent component,
    String path, {
    required List<WasmComponentFunctionTypeContext?> functionTypeContexts,
    required WasmComponentTypeScope visibleTypeScope,
    required List<_WasmComponentInstanceExportMap?> instanceExportMaps,
    required List<_WasmComponentSignature?> componentSignatures,
  }) {
    final importsByName = <String, WasmComponentImport>{};
    for (final import in component.imports) {
      importsByName.putIfAbsent(import.name, () => import);
    }
    final expectedScope = component.componentTypeIndexScope;
    final resourceBindings =
        <WasmComponentTypeDefinition, WasmComponentTypeDefinition>{};
    for (final argument in instance.arguments) {
      final descriptor = importsByName[argument.name]?.descriptor;
      if (argument.sort.kind == WasmComponentSortKind.componentType &&
          descriptor?.boundKind ==
              WasmComponentExternBoundKind.subtypeResource) {
        final expected = component._indexSpaces.importedTypes[argument.name];
        final actual = visibleTypeScope.definitionAt(argument.sort.index);
        if (expected != null && actual?.resource != null) {
          resourceBindings[expected] = actual!;
        }
      }
    }

    final providedNames = <String>{};
    final argumentIndexes = {
      for (var i = 0; i < instance.arguments.length; i++)
        instance.arguments[i].name: i,
    };
    for (final import in component.imports) {
      final i = argumentIndexes[import.name];
      if (i == null) continue;
      final argument = instance.arguments[i];

      providedNames.add(argument.name);
      if (!componentSortMatchesExternDescriptor(
        argument.sort,
        import.descriptor,
      )) {
        errors.add(
          WasmComponentValidationError(
            path: '$path.arguments[$i].sort',
            message:
                'Wasm component instantiation argument "${argument.name}" '
                'has sort ${componentSortDescription(argument.sort.kind, argument.sort.coreKind)} '
                'but import expects '
                '${externDescriptorSortDescription(import.descriptor)}.',
          ),
        );
        continue;
      }
      final descriptor = import.descriptor;
      var matches = true;
      if (descriptor.kind == WasmComponentExternKind.componentType) {
        final actual = visibleTypeScope.definitionAt(argument.sort.index);
        if (descriptor.boundKind ==
            WasmComponentExternBoundKind.subtypeResource) {
          matches = actual?.resource != null;
        } else if (descriptor.boundKind ==
            WasmComponentExternBoundKind.equality) {
          final expected = expectedScope.definitionAt(descriptor.typeIndex);
          if (expected?.resource != null) {
            matches = identical(resourceBindings[expected] ?? expected, actual);
          } else if (expected?.definedValue != null) {
            matches = componentValueTypesMatch(
              WasmComponentValueType.typeIndex(descriptor.typeIndex!),
              WasmComponentValueType.typeIndex(argument.sort.index),
              expectedScope,
              visibleTypeScope,
              null,
              resourceBindings,
            );
          }
        }
      } else if (descriptor.kind == WasmComponentExternKind.function) {
        final expected = expectedScope.definitionContextAt(
          descriptor.typeIndex,
        );
        final actual = _componentFunctionTypeContextAt(
          functionTypeContexts,
          argument.sort.index,
        );
        if (expected?.definition.function != null &&
            actual?.typeScope != null) {
          matches = componentFunctionTypesMatch(
            expected!.definition.function!,
            actual!.functionType,
            expected.typeScope,
            actual.typeScope!,
            resourceBindings,
          );
        }
      } else if (descriptor.kind == WasmComponentExternKind.instance) {
        matches = componentInstanceTypesMatch(
          component._indexSpaces.importedInstances[argument.name],
          _componentExportMapAt(instanceExportMaps, argument.sort.index),
          resourceBindings,
        );
      } else if (descriptor.kind == WasmComponentExternKind.component) {
        matches = componentTypesMatch(
          _componentImportSignature(descriptor, expectedScope),
          _entryAt(componentSignatures, argument.sort.index),
          resourceBindings,
        );
      }
      if (!matches) {
        errors.add(
          WasmComponentValidationError(
            path: '$path.arguments[$i].type',
            message:
                'Wasm component instantiation argument "${argument.name}" '
                'does not match the imported ${externDescriptorSortDescription(descriptor)} type.',
          ),
        );
      }
    }

    for (final import in component.imports) {
      final importName = import.name;
      if (providedNames.contains(importName)) {
        continue;
      }
      errors.add(
        WasmComponentValidationError(
          path: '$path.arguments',
          message:
              'Missing Wasm component instantiation argument for import '
              '"$importName".',
        ),
      );
    }
  }

  bool componentFunctionTypesMatch(
    WasmComponentFunctionType expected,
    WasmComponentFunctionType actual,
    WasmComponentTypeScope expectedScope,
    WasmComponentTypeScope actualScope,
    Map<WasmComponentTypeDefinition, WasmComponentTypeDefinition>
    resourceBindings,
  ) {
    if (expected.isAsync != actual.isAsync ||
        expected.params.length != actual.params.length ||
        (expected.result == null) != (actual.result == null)) {
      return false;
    }
    bool matches(WasmComponentValueType left, WasmComponentValueType right) =>
        componentValueTypesMatch(
          left,
          right,
          expectedScope,
          actualScope,
          null,
          resourceBindings,
        );
    for (var i = 0; i < expected.params.length; i++) {
      final left = expected.params[i];
      final right = actual.params[i];
      if (left.label != right.label || !matches(left.type, right.type)) {
        return false;
      }
    }
    return expected.result == null || matches(expected.result!, actual.result!);
  }

  bool componentTypesMatch(
    _WasmComponentSignature? expected,
    _WasmComponentSignature? actual,
    Map<WasmComponentTypeDefinition, WasmComponentTypeDefinition>
    resourceBindings,
  ) {
    if (expected == null || actual == null) return true;
    // Imports are contravariant. Normalize supplied exports to the expected
    // resources: multiple supplied imports may bind to one expected resource.
    final imports = {
      for (final binding in resourceBindings.entries)
        binding.value: binding.key,
    };
    if (!componentInstanceTypesMatch(
      actual.imports,
      expected.imports,
      imports,
    )) {
      return false;
    }
    return componentInstanceTypesMatch(
      expected.exports,
      _WasmComponentTypeSubstitution(imports).exports(actual.exports),
      {for (final resource in imports.values) resource: resource},
    );
  }

  bool componentInstanceTypesMatch(
    _WasmComponentInstanceExportMap? expected,
    _WasmComponentInstanceExportMap? actual,
    Map<WasmComponentTypeDefinition, WasmComponentTypeDefinition>
    resourceBindings,
  ) {
    // Index checks are separate; only materialized signatures are comparable.
    if (expected == null || actual == null) return true;
    for (final entry in expected.entries) {
      final left = entry.value;
      final right = actual[entry.key];
      if (right == null ||
          left.sort.kind != right.sort.kind ||
          left.sort.coreKind != right.sort.coreKind) {
        return false;
      }
      final expectedType = left.typeDefinition;
      final actualType = right.typeDefinition;
      if (expectedType?.resource != null) {
        if (actualType?.resource == null) return false;
        if (expectedType!.resource!.isAbstract &&
            !resourceBindings.containsKey(expectedType)) {
          resourceBindings[expectedType] = actualType!;
        } else if (!identical(
          resourceBindings[expectedType] ?? expectedType,
          actualType,
        )) {
          return false;
        }
      } else if (expectedType?.definedValue != null) {
        final leftContext = left.typeDefinitionContext;
        final rightContext = right.typeDefinitionContext;
        if (leftContext != null &&
            rightContext != null &&
            !componentValueTypesMatch(
              const WasmComponentValueType.typeIndex(0),
              const WasmComponentValueType.typeIndex(0),
              WasmComponentTypeScope._([leftContext]),
              WasmComponentTypeScope._([rightContext]),
              null,
              resourceBindings,
            )) {
          return false;
        }
      } else if (left.sort.kind == WasmComponentSortKind.instance &&
          !componentInstanceTypesMatch(
            left.instanceExports,
            right.instanceExports,
            resourceBindings,
          )) {
        return false;
      } else if (left.sort.kind == WasmComponentSortKind.component &&
          !componentTypesMatch(
            left.componentSignature,
            right.componentSignature,
            resourceBindings,
          )) {
        return false;
      }
    }
    for (final entry in expected.entries) {
      final left = entry.value.functionContext;
      final right = actual[entry.key]?.functionContext;
      if (left?.typeScope != null &&
          right?.typeScope != null &&
          !componentFunctionTypesMatch(
            left!.functionType,
            right!.functionType,
            left.typeScope!,
            right.typeScope!,
            resourceBindings,
          )) {
        return false;
      }
    }
    return true;
  }

  bool componentSortMatchesExternDescriptor(
    WasmComponentSortIndex sort,
    WasmComponentExternDescriptor descriptor,
  ) {
    if (descriptor.kind == WasmComponentExternKind.coreModule) {
      return sort.kind == WasmComponentSortKind.core &&
          sort.coreKind == WasmComponentCoreSortKind.module;
    }

    return sort.kind ==
        switch (descriptor.kind) {
          WasmComponentExternKind.function => WasmComponentSortKind.function,
          WasmComponentExternKind.value => WasmComponentSortKind.value,
          WasmComponentExternKind.componentType =>
            WasmComponentSortKind.componentType,
          WasmComponentExternKind.component => WasmComponentSortKind.component,
          WasmComponentExternKind.instance => WasmComponentSortKind.instance,
          WasmComponentExternKind.coreModule => WasmComponentSortKind.core,
        };
  }

  String externDescriptorSortDescription(
    WasmComponentExternDescriptor descriptor,
  ) {
    if (descriptor.kind == WasmComponentExternKind.coreModule) {
      return componentSortDescription(
        WasmComponentSortKind.core,
        WasmComponentCoreSortKind.module,
      );
    }

    return switch (descriptor.kind) {
      WasmComponentExternKind.function => 'function',
      WasmComponentExternKind.value => 'value',
      WasmComponentExternKind.componentType => 'component type',
      WasmComponentExternKind.component => 'component',
      WasmComponentExternKind.instance => 'instance',
      WasmComponentExternKind.coreModule => 'core module',
    };
  }

  String componentSortDescription(
    WasmComponentSortKind kind,
    WasmComponentCoreSortKind? coreKind,
  ) {
    return switch (kind) {
      WasmComponentSortKind.core =>
        coreKind == null ? 'core' : 'core ${coreKind.name}',
      WasmComponentSortKind.componentType => 'component type',
      _ => kind.name,
    };
  }

  _WasmComponentInstanceExportMap? componentInstanceExportMap(
    WasmComponentInstance instance, {
    required List<WasmComponent?> componentIndexEntries,
    required List<_WasmComponentSignature?> componentSignatures,
    required List<WasmComponentFunctionType?> functionTypes,
    required List<WasmComponentFunctionTypeContext?> functionTypeContexts,
    required List<_WasmComponentValueIndexEntry> valueEntries,
    required List<WasmComponentTypeDefinition> visibleTypeDefinitions,
    required WasmComponentTypeScope visibleTypeScope,
    required List<_WasmComponentInstanceExportMap?> instanceExportMaps,
  }) {
    switch (instance.kind) {
      case WasmComponentInstanceKind.instantiate:
        final signature = _entryAt(
          componentSignatures,
          instance.componentIndex,
        );
        if (signature == null) return null;
        return _componentInstantiatedExportTypeMap(
          signature,
          instance,
          visibleTypeDefinitions,
          instanceExportMaps,
        );
      case WasmComponentInstanceKind.inlineExports:
        return <String, _WasmComponentInstanceExportEntry>{
          for (final export in instance.exports)
            export.name: _WasmComponentInstanceExportEntry(
              sort: export.sort,
              instanceExports:
                  export.sort.kind == WasmComponentSortKind.instance
                  ? _componentExportMapAt(instanceExportMaps, export.sort.index)
                  : null,
              componentSignature:
                  export.sort.kind == WasmComponentSortKind.component
                  ? _entryAt(componentSignatures, export.sort.index)
                  : null,
              component: export.sort.kind == WasmComponentSortKind.component
                  ? _componentAt(componentIndexEntries, export.sort.index)
                  : null,
              function: export.sort.kind == WasmComponentSortKind.function
                  ? componentFunctionTypeAt(functionTypes, export.sort.index)
                  : null,
              functionContext:
                  export.sort.kind == WasmComponentSortKind.function
                  ? _componentFunctionTypeContextAt(
                      functionTypeContexts,
                      export.sort.index,
                    )
                  : null,
              value: export.sort.kind == WasmComponentSortKind.value
                  ? componentValueTypeAt(valueEntries, export.sort.index)
                  : null,
              valueTypeScope:
                  export.sort.kind == WasmComponentSortKind.value &&
                      export.sort.index < valueEntries.length
                  ? valueEntries[export.sort.index].typeScope
                  : null,
              typeDefinition: _componentTypeSortIndexDefinition(
                export.sort,
                visibleTypeDefinitions,
              ),
              typeDefinitionContext: visibleTypeScope.definitionContextAt(
                export.sort.kind == WasmComponentSortKind.componentType
                    ? export.sort.index
                    : null,
              ),
            ),
        };
    }
  }

  void validateComponentSortIndex(
    WasmComponentSortIndex sort,
    String path, {
    required List<WasmComponentFunctionType?> functionTypes,
    required List<_WasmComponentValueIndexEntry> valueEntries,
    required List<WasmComponentTypeDefinition> visibleTypeDefinitions,
    required _WasmComponentCoreIndexCounts coreCounts,
    required int componentCount,
    required int instanceCount,
  }) {
    switch (sort.kind) {
      case WasmComponentSortKind.function:
        validateComponentFunctionIndex(sort.index, path, functionTypes.length);
      case WasmComponentSortKind.value:
        consumeComponentValueIndex(sort.index, path, valueEntries);
      case WasmComponentSortKind.component:
        validateComponentIndex(sort.index, path, componentCount);
      case WasmComponentSortKind.instance:
        validateComponentInstanceIndex(sort.index, path, instanceCount);
      case WasmComponentSortKind.componentType:
        validateAnyComponentTypeIndexInMaybeDefinitions(
          sort.index,
          path,
          visibleTypeDefinitions,
        );
      case WasmComponentSortKind.core:
        final coreKind = sort.coreKind;
        if (coreKind != null) {
          validateCoreSortIndex(sort.index, path, coreKind, coreCounts);
        }
    }
  }

  void validateCoreInstanceDefinition(
    WasmComponentCoreInstance instance,
    String path, {
    required _WasmComponentCoreIndexCounts coreCounts,
  }) {
    switch (instance.kind) {
      case WasmComponentCoreInstanceKind.instantiate:
        validateCoreSortIndex(
          instance.moduleIndex,
          '$path.module',
          WasmComponentCoreSortKind.module,
          coreCounts,
        );
        _validateUniqueNames(
          instance.arguments.map((argument) => argument.name),
          '$path.arguments',
          'core instantiation argument',
          errors,
        );
        for (var i = 0; i < instance.arguments.length; i++) {
          validateCoreSortIndex(
            instance.arguments[i].instanceIndex,
            '$path.arguments[$i].instance',
            WasmComponentCoreSortKind.instance,
            coreCounts,
          );
        }
      case WasmComponentCoreInstanceKind.inlineExports:
        _validateUniqueNames(
          instance.exports.map((export) => export.name),
          '$path.exports',
          'core inline export',
          errors,
        );
        for (var i = 0; i < instance.exports.length; i++) {
          final sort = instance.exports[i].sort;
          validateCoreSortIndex(
            sort.index,
            '$path.exports[$i].sort',
            sort.kind,
            coreCounts,
          );
        }
    }
  }

  bool validateAliasDefinition(
    WasmComponentAlias alias,
    String path, {
    required _WasmComponentCoreIndexCounts coreCounts,
    required int instanceCount,
    required List<_WasmComponentInstanceExportMap?> instanceExportMaps,
    required _WasmComponentOuterAliasScope currentOuterAliasScope,
  }) {
    if (alias.target.kind == WasmComponentAliasTargetKind.export) {
      validateComponentInstanceIndex(
        alias.target.instanceIndex,
        '$path.target.instance',
        instanceCount,
      );
      if (!validateKnownComponentInstanceExportAliasTarget(
        alias,
        path,
        instanceExportMaps,
      )) {
        return false;
      }
    }

    if (alias.sort.kind == WasmComponentSortKind.core &&
        alias.target.kind == WasmComponentAliasTargetKind.coreExport) {
      validateCoreSortIndex(
        alias.target.coreInstanceIndex,
        '$path.target.coreInstance',
        WasmComponentCoreSortKind.instance,
        coreCounts,
      );
    }

    if (alias.target.kind == WasmComponentAliasTargetKind.outer) {
      return validateOuterAliasDefinition(alias, path, currentOuterAliasScope);
    }

    return true;
  }

  bool validateKnownComponentInstanceExportAliasTarget(
    WasmComponentAlias alias,
    String path,
    List<_WasmComponentInstanceExportMap?> instanceExportMaps,
  ) {
    final instanceIndex = alias.target.instanceIndex;
    final name = alias.target.name;
    if (instanceIndex == null ||
        name == null ||
        instanceIndex < 0 ||
        instanceIndex >= instanceExportMaps.length) {
      return true;
    }

    final exports = instanceExportMaps[instanceIndex];
    if (exports == null) {
      return true;
    }

    final exportEntry = exports[name];
    if (exportEntry == null) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.target.name',
          message: 'Unknown Wasm component instance export: $name.',
        ),
      );
      return false;
    }

    if (!componentAliasSortMatchesSortIndex(alias.sort, exportEntry.sort)) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component instance export "$name" does not refer to a '
              '${componentAliasSortDescription(alias.sort)} export.',
        ),
      );
      return false;
    }

    return true;
  }

  _WasmComponentInstanceExportEntry? knownComponentInstanceExportAliasEntry(
    WasmComponentAlias alias,
    List<_WasmComponentInstanceExportMap?> instanceExportMaps,
  ) {
    if (alias.target.kind != WasmComponentAliasTargetKind.export) {
      return null;
    }
    final instanceIndex = alias.target.instanceIndex;
    final name = alias.target.name;
    if (instanceIndex == null ||
        name == null ||
        instanceIndex < 0 ||
        instanceIndex >= instanceExportMaps.length) {
      return null;
    }
    return instanceExportMaps[instanceIndex]?[name];
  }

  bool componentAliasSortMatchesSortIndex(
    WasmComponentSort sort,
    WasmComponentSortIndex sortIndex,
  ) {
    if (sort.kind != sortIndex.kind) {
      return false;
    }
    if (sort.kind == WasmComponentSortKind.core) {
      return sort.coreKind == sortIndex.coreKind;
    }
    return true;
  }

  String componentAliasSortDescription(WasmComponentSort sort) {
    if (sort.kind == WasmComponentSortKind.core) {
      final coreKind = sort.coreKind;
      return coreKind == null ? 'core' : 'core ${coreKind.name}';
    }
    if (sort.kind == WasmComponentSortKind.componentType) {
      return 'type';
    }
    return sort.kind.name;
  }

  bool validateOuterAliasDefinition(
    WasmComponentAlias alias,
    String path,
    _WasmComponentOuterAliasScope currentOuterAliasScope,
  ) {
    final currentSortCount = currentOuterAliasScope.count(alias.sort);
    if (currentSortCount == null) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Unsupported Wasm component outer alias sort: '
              '${outerAliasSortDescription(alias.sort)}.',
        ),
      );
      return false;
    }

    final componentDepth = alias.target.componentDepth;
    if (componentDepth == null || componentDepth < 0) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.target',
          message: 'Unknown Wasm component outer alias scope: $componentDepth.',
        ),
      );
      return false;
    }

    final targetScope = outerAliasScopeAt(
      componentDepth,
      currentOuterAliasScope,
    );
    if (targetScope == null) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.target',
          message: 'Unknown Wasm component outer alias scope: $componentDepth.',
        ),
      );
      return false;
    }

    final targetSortCount = targetScope.count(alias.sort);
    final index = alias.target.index;
    if (targetSortCount == null ||
        index == null ||
        index < 0 ||
        index >= targetSortCount) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.target',
          message:
              'Unknown Wasm component outer alias '
              '${outerAliasSortDescription(alias.sort)} index: $index.',
        ),
      );
      return false;
    }

    if (componentDepth > 0 &&
        alias.sort.kind == WasmComponentSortKind.componentType &&
        componentTypeAliasScopeDefinitionContainsResource(
          _WasmComponentTypeAliasScope(
            definitions: targetScope.typeDefinitions,
            crossesComponentBoundary: true,
            typeScope: targetScope.typeScope,
          ),
          index,
        )) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.target',
          message:
              'Wasm component outer aliases cannot alias '
              'resource-containing types across component boundaries.',
        ),
      );
      return false;
    }

    return true;
  }

  WasmComponentTypeDefinition? outerAliasTypeDefinition(
    WasmComponentAlias alias,
    _WasmComponentOuterAliasScope currentOuterAliasScope,
  ) {
    return outerAliasTypeDefinitionContext(
      alias,
      currentOuterAliasScope,
    )?.definition;
  }

  WasmComponentTypeDefinitionContext? outerAliasTypeDefinitionContext(
    WasmComponentAlias alias,
    _WasmComponentOuterAliasScope currentOuterAliasScope,
  ) {
    if (alias.sort.kind != WasmComponentSortKind.componentType ||
        alias.target.kind != WasmComponentAliasTargetKind.outer) {
      return null;
    }

    final componentDepth = alias.target.componentDepth;
    if (componentDepth == null) {
      return null;
    }

    final targetScope = outerAliasScopeAt(
      componentDepth,
      currentOuterAliasScope,
    );
    final definition = targetScope?.typeDefinitionAt(alias.target.index);
    final context = targetScope?.typeScope.definitionContextAt(
      alias.target.index,
    );
    if (definition == null || targetScope == null) {
      return null;
    }
    if (context != null && identical(context.definition, definition)) {
      return context;
    }
    return WasmComponentTypeDefinitionContext(
      definition: definition,
      typeScope: targetScope.typeScope,
    );
  }

  _WasmComponentOuterAliasScope? outerAliasScopeAt(
    int componentDepth,
    _WasmComponentOuterAliasScope currentOuterAliasScope,
  ) {
    if (componentDepth == 0) {
      return currentOuterAliasScope;
    }

    final outerIndex = componentDepth - 1;
    if (outerIndex < 0 || outerIndex >= outerAliasScopes.length) {
      return null;
    }
    return outerAliasScopes[outerIndex];
  }

  String outerAliasSortDescription(WasmComponentSort sort) {
    if (sort.kind == WasmComponentSortKind.core) {
      final coreKind = sort.coreKind;
      return coreKind == null ? 'core' : 'core ${coreKind.name}';
    }
    if (sort.kind == WasmComponentSortKind.componentType) {
      return 'type';
    }
    return sort.kind.name;
  }

  void validateCoreSortIndex(
    int? index,
    String path,
    WasmComponentCoreSortKind kind,
    _WasmComponentCoreIndexCounts coreCounts,
  ) {
    if (index == null || index < 0 || index >= coreCounts.count(kind)) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Unknown Wasm component core ${kind.name} index: $index.',
        ),
      );
    }
  }

  void validateTypeDefinitionFunctionIndexes(
    WasmComponentTypeDefinition type,
    String path, {
    required _WasmComponentCoreIndexCounts coreCounts,
    required List<_WasmComponentCoreFunctionType?> coreFunctionTypes,
  }) {
    final resource = type.resource;
    if (type.kind != WasmComponentTypeKind.resource || resource == null) {
      return;
    }

    final destructorFunctionIndex = resource.destructorFunctionIndex;
    if (destructorFunctionIndex != null) {
      validateCoreSortIndex(
        destructorFunctionIndex,
        '$path.resource.destructor',
        WasmComponentCoreSortKind.function,
        coreCounts,
      );
      final signature = _entryAt(coreFunctionTypes, destructorFunctionIndex);
      if (signature == null &&
          destructorFunctionIndex >= 0 &&
          destructorFunctionIndex < coreCounts.functions) {
        errors.add(
          WasmComponentValidationError(
            path: '$path.resource.destructor',
            message:
                'Wasm component resource destructor core signature is not supported for this function source.',
          ),
        );
      } else if (signature != null &&
          (!resource.isAsync || resource.callbackFunctionIndex == null) &&
          (signature.params.length != 1 ||
              signature.params.single != 0x7f ||
              signature.results.isNotEmpty)) {
        errors.add(
          WasmComponentValidationError(
            path: '$path.resource.destructor',
            message:
                'Wasm component resource destructor must have core type [i32] -> [].',
          ),
        );
      }
    }

    final callbackFunctionIndex = resource.callbackFunctionIndex;
    if (callbackFunctionIndex != null) {
      validateCoreSortIndex(
        callbackFunctionIndex,
        '$path.resource.callback',
        WasmComponentCoreSortKind.function,
        coreCounts,
      );
    }
  }

  _WasmComponentCoreExportTypes coreModuleExports(WasmModule module) {
    final functionTypeIndexes = [
      for (final import in module.imports)
        if (import.kind == WasmImportKind.function ||
            import.kind == WasmImportKind.exactFunction)
          import.functionTypeIndex!,
      ...module.functionTypeIndices,
    ];
    final exports = <String, _WasmComponentCoreFunctionType>{};
    for (final export in module.exports) {
      if (export.kind != WasmExportKind.function) continue;
      final index = _entryAt(functionTypeIndexes, export.index);
      final type = _entryAt(module.types, index);
      if (type == null) continue;
      exports[export.name] = (
        params: [
          for (final code in type.paramTypeSignatures)
            int.parse(code.substring(0, 2), radix: 16),
        ],
        results: [
          for (final code in type.resultTypeSignatures)
            int.parse(code.substring(0, 2), radix: 16),
        ],
      );
    }
    final memoryTypes = [
      for (final import in module.imports)
        if (import.kind == WasmImportKind.memory) import.memoryType!,
      ...module.memories,
    ];
    return (
      functions: exports,
      memories: {
        for (final export in module.exports)
          if (export.kind == WasmExportKind.memory &&
              _entryAt(memoryTypes, export.index) != null)
            export.name: memoryTypes[export.index].isMemory64 ? 0x7e : 0x7f,
      },
    );
  }

  _WasmComponentCoreFunctionType? coreFunctionType(
    WasmComponentCoreType? type,
  ) {
    if (type == null) return null;
    if (type.kind == WasmComponentCoreTypeKind.subtype) {
      return coreFunctionType(_entryAt(type.types, 0));
    }
    return type.kind == WasmComponentCoreTypeKind.function
        ? (params: type.parameterTypeCodes, results: type.resultTypeCodes)
        : null;
  }

  _WasmComponentCoreExportTypes? coreModuleTypeFunctionExports(
    WasmComponentCoreType type,
    List<WasmComponentCoreType> outerCoreTypes,
  ) {
    if (type.kind != WasmComponentCoreTypeKind.module) return null;
    final types = <WasmComponentCoreType?>[];
    final exports = <String, _WasmComponentCoreFunctionType>{};
    final memories = <String, int>{};
    for (final declaration in type.declarations) {
      switch (declaration.kind) {
        case WasmComponentCoreTypeDeclarationKind.type:
          final type = declaration.coreType;
          if (type?.kind == WasmComponentCoreTypeKind.recursive) {
            types.addAll(type!.types);
          } else {
            types.add(type);
          }
        case WasmComponentCoreTypeDeclarationKind.alias:
          final target = declaration.alias?.target;
          types.add(switch (target?.componentDepth) {
            0 => _entryAt(types, target?.index),
            1 => _entryAt(outerCoreTypes, target?.index),
            _ => null,
          });
        case WasmComponentCoreTypeDeclarationKind.export:
          final descriptor = declaration.descriptor;
          if (descriptor?.kind == WasmComponentCoreSortKind.function) {
            final signature = coreFunctionType(
              _entryAt(types, descriptor?.typeIndex),
            );
            if (signature != null) exports[declaration.name!] = signature;
          } else if (descriptor?.kind == WasmComponentCoreSortKind.memory) {
            memories[declaration.name!] = descriptor?.limits?.memory64 == true
                ? 0x7e
                : 0x7f;
          }
        case WasmComponentCoreTypeDeclarationKind.import:
          break;
      }
    }
    return (functions: exports, memories: memories);
  }

  _WasmComponentCoreFunctionType? canonicalCoreFunctionType(
    WasmComponentCanonicalDefinition definition,
    List<WasmComponentFunctionTypeContext?> functionTypes,
    List<WasmComponentTypeDefinition> definitions,
    List<int?> memoryAddressTypeCodes,
  ) {
    int? memoryIndex = definition.memoryIndex;
    for (final option in definition.options) {
      if (option.kind == WasmComponentCanonicalOptionKind.memory) {
        memoryIndex = option.index;
      }
    }
    final addressTypeCode = _entryAt(memoryAddressTypeCodes, memoryIndex);
    switch (definition.kind) {
      case WasmComponentCanonicalKind.lower:
        final context = _entryAt(functionTypes, definition.functionIndex);
        if (context == null) return null;
        if (definition.options.any(
          (option) => option.kind == WasmComponentCanonicalOptionKind.async,
        )) {
          // An async lower always returns a subtask status, so cannot be a
          // synchronous destructor. Its complete parameter ABI is unrelated.
          return (params: const [], results: const [0x7f]);
        }
        final params = <int>[];
        for (final param in context.functionType.params) {
          final flat = flatCoreTypeCodes(
            param.type,
            context.typeScope,
            definitions: context.typeDefinitions,
          );
          if (flat == null) return null;
          params.addAll(flat);
        }
        final resultType = context.functionType.result;
        final results = resultType == null
            ? <int>[]
            : flatCoreTypeCodes(
                resultType,
                context.typeScope,
                definitions: context.typeDefinitions,
              );
        if (results == null) return null;
        // Indirect parameters/results depend on the selected memory's address
        // width. Do not treat an unresolved address type as an i32 destructor.
        if ((params.length > 16 || results.length > 1) &&
            addressTypeCode == null) {
          return null;
        }
        final coreParams = params.length > 16
            ? <int>[addressTypeCode!]
            : params;
        if (results.length > 1) coreParams.add(addressTypeCode!);
        return (params: coreParams, results: results.length > 1 ? [] : results);
      case WasmComponentCanonicalKind.resourceNew:
        return (
          params: [
            _entryAt(
                  definitions,
                  definition.typeIndex,
                )?.resource?.representationTypeCode ??
                0x7f,
          ],
          results: [0x7f],
        );
      case WasmComponentCanonicalKind.resourceRep:
        return (
          params: [0x7f],
          results: [
            _entryAt(
                  definitions,
                  definition.typeIndex,
                )?.resource?.representationTypeCode ??
                0x7f,
          ],
        );
      case WasmComponentCanonicalKind.resourceDrop:
      case WasmComponentCanonicalKind.subtaskDrop:
      case WasmComponentCanonicalKind.streamDropReadable:
      case WasmComponentCanonicalKind.streamDropWritable:
      case WasmComponentCanonicalKind.futureDropReadable:
      case WasmComponentCanonicalKind.futureDropWritable:
      case WasmComponentCanonicalKind.errorContextDrop:
      case WasmComponentCanonicalKind.threadResumeLater:
        return (params: [0x7f], results: []);
      case WasmComponentCanonicalKind.backpressureInc:
      case WasmComponentCanonicalKind.backpressureDec:
      case WasmComponentCanonicalKind.taskCancel:
        return (params: [], results: []);
      case WasmComponentCanonicalKind.contextGet:
        return (
          params: [],
          results: [
            primitiveCoreTypeCode(definition.result?.valueType?.primitive),
          ],
        );
      case WasmComponentCanonicalKind.contextSet:
        return (
          params: [
            primitiveCoreTypeCode(definition.result?.valueType?.primitive),
          ],
          results: [],
        );
      case WasmComponentCanonicalKind.waitableSetNew:
      case WasmComponentCanonicalKind.threadIndex:
      case WasmComponentCanonicalKind.threadSuspend:
      case WasmComponentCanonicalKind.threadYield:
      case WasmComponentCanonicalKind.threadAvailableParallelism:
        return (params: [], results: [0x7f]);
      case WasmComponentCanonicalKind.waitableJoin:
        return (params: [0x7f, 0x7f], results: []);
      case WasmComponentCanonicalKind.waitableSetDrop:
        return (params: [0x7f], results: []);
      case WasmComponentCanonicalKind.subtaskCancel:
      case WasmComponentCanonicalKind.streamCancelRead:
      case WasmComponentCanonicalKind.streamCancelWrite:
      case WasmComponentCanonicalKind.futureCancelRead:
      case WasmComponentCanonicalKind.futureCancelWrite:
      case WasmComponentCanonicalKind.threadSuspendThenResume:
      case WasmComponentCanonicalKind.threadYieldThenResume:
      case WasmComponentCanonicalKind.threadSuspendThenPromote:
      case WasmComponentCanonicalKind.threadYieldThenPromote:
        return (params: [0x7f], results: [0x7f]);
      case WasmComponentCanonicalKind.streamNew:
      case WasmComponentCanonicalKind.futureNew:
        return (params: [], results: [0x7e]);
      case WasmComponentCanonicalKind.taskReturn:
        final resultType = definition.result?.valueType;
        final params = resultType == null
            ? <int>[]
            : flatCoreTypeCodes(resultType, null, definitions: definitions);
        if (params == null || (params.length > 16 && addressTypeCode == null)) {
          return null;
        }
        return (
          params: params.length > 16 ? [addressTypeCode!] : params,
          results: [],
        );
      // Memory/table-dependent signatures are not guessed from an index.
      default:
        return null;
    }
  }

  int primitiveCoreTypeCode(WasmComponentPrimitiveValueType? primitive) =>
      switch (primitive) {
        WasmComponentPrimitiveValueType.s64 ||
        WasmComponentPrimitiveValueType.u64 => 0x7e,
        WasmComponentPrimitiveValueType.f32 => 0x7d,
        WasmComponentPrimitiveValueType.f64 => 0x7c,
        _ => 0x7f,
      };

  List<int>? flatCoreTypeCodes(
    WasmComponentValueType type,
    WasmComponentTypeScope? scope, {
    List<WasmComponentTypeDefinition>? definitions,
    Set<WasmComponentTypeDefinition>? visiting,
  }) {
    final primitive = type.primitive;
    if (primitive != null) {
      return primitive == WasmComponentPrimitiveValueType.string
          ? [0x7f, 0x7f]
          : [primitiveCoreTypeCode(primitive)];
    }
    final context = scope?.definitionContextAt(type.typeIndex);
    final definition =
        context?.definition ??
        _entryAt(definitions ?? typeDefinitions, type.typeIndex);
    final defined = definition?.definedValue;
    if (defined == null) return null;
    final active = visiting ?? <WasmComponentTypeDefinition>{};
    if (!active.add(definition!)) return null;
    List<int>? flatten(WasmComponentValueType value) => flatCoreTypeCodes(
      value,
      context?.typeScope ?? scope,
      definitions: definitions,
      visiting: active,
    );
    List<int>? concatenate(Iterable<WasmComponentValueType> values) {
      final codes = <int>[];
      for (final value in values) {
        final flat = flatten(value);
        if (flat == null) return null;
        codes.addAll(flat);
        if (codes.length > 16) return codes.sublist(0, 17);
      }
      return codes;
    }

    try {
      switch (defined.kind) {
        case WasmComponentDefinedValueTypeKind.primitive:
          return flatCoreTypeCodes(
            WasmComponentValueType.primitive(defined.primitive!),
            scope,
          );
        case WasmComponentDefinedValueTypeKind.record:
          return concatenate(defined.fields.map((field) => field.type));
        case WasmComponentDefinedValueTypeKind.tuple:
          return concatenate(defined.types);
        case WasmComponentDefinedValueTypeKind.fixedList:
          return concatenate(
            Iterable.generate(
              defined.fixedLength!,
              (_) => defined.elementType!,
            ),
          );
        case WasmComponentDefinedValueTypeKind.list:
        case WasmComponentDefinedValueTypeKind.map:
          return [0x7f, 0x7f];
        case WasmComponentDefinedValueTypeKind.flags:
        case WasmComponentDefinedValueTypeKind.enumeration:
        case WasmComponentDefinedValueTypeKind.own:
        case WasmComponentDefinedValueTypeKind.borrow:
        case WasmComponentDefinedValueTypeKind.stream:
        case WasmComponentDefinedValueTypeKind.future:
          return [0x7f];
        case WasmComponentDefinedValueTypeKind.variant:
        case WasmComponentDefinedValueTypeKind.option:
        case WasmComponentDefinedValueTypeKind.result:
          final payloads = switch (defined.kind) {
            WasmComponentDefinedValueTypeKind.variant => defined.cases.map(
              (item) => item.type,
            ),
            WasmComponentDefinedValueTypeKind.option => [defined.elementType],
            _ => [defined.okType, defined.errorType],
          };
          final joined = <int>[];
          for (final payload in payloads) {
            if (payload == null) continue;
            final flat = flatten(payload);
            if (flat == null) return null;
            for (var i = 0; i < flat.length; i++) {
              if (i == joined.length) {
                joined.add(flat[i]);
              } else if (joined[i] != flat[i]) {
                joined[i] =
                    joined[i] == 0x7e ||
                        joined[i] == 0x7c ||
                        flat[i] == 0x7e ||
                        flat[i] == 0x7c
                    ? 0x7e
                    : 0x7f;
              }
            }
          }
          return [0x7f, ...joined];
      }
    } finally {
      active.remove(definition);
    }
  }

  void validateCanonicalOptionIndexSpaces(
    List<WasmComponentCanonicalOption> options,
    String path,
    _WasmComponentCoreIndexCounts coreCounts,
  ) {
    for (var i = 0; i < options.length; i++) {
      final option = options[i];
      switch (option.kind) {
        case WasmComponentCanonicalOptionKind.memory:
          validateCoreSortIndex(
            option.index,
            '$path[$i]',
            WasmComponentCoreSortKind.memory,
            coreCounts,
          );
        case WasmComponentCanonicalOptionKind.realloc:
        case WasmComponentCanonicalOptionKind.postReturn:
        case WasmComponentCanonicalOptionKind.callback:
          validateCoreSortIndex(
            option.index,
            '$path[$i]',
            WasmComponentCoreSortKind.function,
            coreCounts,
          );
        case WasmComponentCanonicalOptionKind.stringEncodingUtf8:
        case WasmComponentCanonicalOptionKind.stringEncodingUtf16:
        case WasmComponentCanonicalOptionKind.stringEncodingLatin1Utf16:
        case WasmComponentCanonicalOptionKind.async:
          break;
      }
    }
  }

  void validateCanonicalDirectCoreIndexSpaces(
    WasmComponentCanonicalDefinition definition,
    String path,
    _WasmComponentCoreIndexCounts coreCounts,
    List<WasmComponentCoreType> visibleCoreTypes,
  ) {
    if (canonicalDefinitionUsesCoreFunctionType(definition.kind)) {
      final type = _entryAt(visibleCoreTypes, definition.typeIndex);
      if (type?.kind != WasmComponentCoreTypeKind.function) {
        errors.add(
          WasmComponentValidationError(
            path: '$path.type',
            message: type == null
                ? 'Unknown Wasm component core function type index: ${definition.typeIndex}.'
                : 'Wasm component core type index ${definition.typeIndex} does not refer to a function type.',
          ),
        );
      }
    }
    if (definition.memoryIndex != null) {
      validateCoreSortIndex(
        definition.memoryIndex,
        '$path.memory',
        WasmComponentCoreSortKind.memory,
        coreCounts,
      );
    }

    if (definition.tableIndex != null) {
      validateCoreSortIndex(
        definition.tableIndex,
        '$path.table',
        WasmComponentCoreSortKind.table,
        coreCounts,
      );
    }
  }

  void validateCanonicalDirectTypeIndexSpaces(
    WasmComponentCanonicalDefinition definition,
    String path,
    List<WasmComponentTypeDefinition> visibleTypeDefinitions,
  ) {
    if (canonicalDefinitionUsesStreamType(definition.kind)) {
      validateDefinedValueKindIndexInDefinitions(
        definition.typeIndex,
        '$path.type',
        WasmComponentDefinedValueTypeKind.stream,
        visibleTypeDefinitions,
        indexDescription: 'stream type',
        targetDescription: 'a stream type',
      );
      return;
    }

    if (canonicalDefinitionUsesFutureType(definition.kind)) {
      validateDefinedValueKindIndexInDefinitions(
        definition.typeIndex,
        '$path.type',
        WasmComponentDefinedValueTypeKind.future,
        visibleTypeDefinitions,
        indexDescription: 'future type',
        targetDescription: 'a future type',
      );
      return;
    }
  }

  Iterable<WasmComponentValueType?> validateStartDefinition(
    WasmComponentStart start,
    String path, {
    required List<WasmComponentFunctionType?> functionTypes,
    required List<WasmComponentFunctionTypeContext?> functionTypeContexts,
    required List<_WasmComponentValueIndexEntry> valueEntries,
    required WasmComponentTypeScope visibleTypeScope,
  }) {
    validateComponentFunctionIndex(
      start.functionIndex,
      '$path.function',
      functionTypes.length,
    );

    for (var i = 0; i < start.arguments.length; i++) {
      consumeComponentValueIndex(
        start.arguments[i],
        '$path.arguments[$i]',
        valueEntries,
      );
    }

    final functionType = componentFunctionTypeAt(
      functionTypes,
      start.functionIndex,
    );
    if (functionType == null) {
      return List<WasmComponentValueType?>.filled(start.resultCount, null);
    }

    if (start.arguments.length != functionType.params.length) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.arguments',
          message:
              'Wasm component start argument count does not match function parameter count: expected ${functionType.params.length}, got ${start.arguments.length}.',
        ),
      );
    }

    final comparableArgumentCount =
        start.arguments.length < functionType.params.length
        ? start.arguments.length
        : functionType.params.length;
    final expectedScope =
        _componentFunctionTypeScopeAt(
          functionTypeContexts,
          start.functionIndex,
        ) ??
        visibleTypeScope;
    for (var i = 0; i < comparableArgumentCount; i++) {
      final valueType = componentValueTypeAt(valueEntries, start.arguments[i]);
      final parameterType = functionType.params[i].type;
      if (valueType != null &&
          !componentValueTypesMatch(
            parameterType,
            valueType,
            expectedScope,
            valueEntries[start.arguments[i]].typeScope ?? visibleTypeScope,
          )) {
        errors.add(
          WasmComponentValidationError(
            path: '$path.arguments[$i]',
            message:
                'Wasm component start argument type does not match function parameter type.',
          ),
        );
      }
    }

    final expectedResultCount = functionType.result == null ? 0 : 1;
    if (start.resultCount != expectedResultCount) {
      errors.add(
        WasmComponentValidationError(
          path: '$path.result',
          message:
              'Wasm component start result count does not match function result count: expected $expectedResultCount, got ${start.resultCount}.',
        ),
      );
      return List<WasmComponentValueType?>.filled(start.resultCount, null);
    }

    final resultType = functionType.result;
    return resultType == null
        ? const <WasmComponentValueType?>[]
        : <WasmComponentValueType?>[resultType];
  }

  WasmComponentFunctionType? componentFunctionType(
    int? typeIndex, {
    List<WasmComponentTypeDefinition>? definitions,
  }) {
    final resolvedDefinitions = definitions ?? typeDefinitions;
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= resolvedDefinitions.length) {
      return null;
    }
    final definition = resolvedDefinitions[typeIndex];
    if (definition.kind != WasmComponentTypeKind.function) {
      return null;
    }
    return definition.function;
  }

  WasmComponentFunctionType? componentFunctionTypeAt(
    List<WasmComponentFunctionType?> functionTypes,
    int? functionIndex,
  ) {
    if (functionIndex == null ||
        functionIndex < 0 ||
        functionIndex >= functionTypes.length) {
      return null;
    }
    return functionTypes[functionIndex];
  }

  WasmComponentValueType? componentValueTypeAt(
    List<_WasmComponentValueIndexEntry> valueEntries,
    int? valueIndex,
  ) {
    if (valueIndex == null ||
        valueIndex < 0 ||
        valueIndex >= valueEntries.length) {
      return null;
    }
    return valueEntries[valueIndex].type;
  }

  WasmComponentValueType? consumeComponentValueIndex(
    int? valueIndex,
    String path,
    List<_WasmComponentValueIndexEntry> valueEntries,
  ) {
    validateComponentValueIndex(valueIndex, path, valueEntries.length);
    if (valueIndex == null ||
        valueIndex < 0 ||
        valueIndex >= valueEntries.length) {
      return null;
    }

    final entry = valueEntries[valueIndex];
    if (entry.consumed) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Wasm component value index $valueIndex was already consumed.',
        ),
      );
    } else {
      entry.consumed = true;
    }
    return entry.type;
  }

  void validateConsumedValues(
    List<_WasmComponentValueIndexEntry> valueEntries,
  ) {
    for (var i = 0; i < valueEntries.length; i++) {
      final entry = valueEntries[i];
      if (entry.requiresConsumption && !entry.consumed) {
        errors.add(
          WasmComponentValidationError(
            path: entry.originPath,
            message: 'Wasm component value index $i was not consumed.',
          ),
        );
      }
    }
  }

  bool componentValueTypesMatch(
    WasmComponentValueType expected,
    WasmComponentValueType actual,
    WasmComponentTypeScope expectedScope,
    WasmComponentTypeScope actualScope, [
    Set<
      (WasmComponentTypeDefinitionContext, WasmComponentTypeDefinitionContext)
    >?
    visiting,
    Map<WasmComponentTypeDefinition, WasmComponentTypeDefinition>
        resourceBindings =
        const {},
  ]) {
    if (identical(expectedScope, actualScope) &&
        expected.kind == actual.kind &&
        expected.primitive == actual.primitive &&
        expected.typeIndex == actual.typeIndex) {
      return true;
    }
    final expectedContext = expectedScope.definitionContextAt(
      expected.typeIndex,
    );
    final actualContext = actualScope.definitionContextAt(actual.typeIndex);
    final expectedDefinition = expectedContext?.definition.definedValue;
    final actualDefinition = actualContext?.definition.definedValue;
    final expectedPrimitive =
        expected.primitive ?? expectedDefinition?.primitive;
    final actualPrimitive = actual.primitive ?? actualDefinition?.primitive;
    if (expectedPrimitive != null || actualPrimitive != null) {
      return expectedPrimitive == actualPrimitive;
    }
    if (expectedDefinition == null ||
        actualDefinition == null ||
        expectedDefinition.kind != actualDefinition.kind ||
        expectedDefinition.fixedLength != actualDefinition.fixedLength ||
        expectedDefinition.labels.length != actualDefinition.labels.length ||
        expectedDefinition.fields.length != actualDefinition.fields.length ||
        expectedDefinition.cases.length != actualDefinition.cases.length ||
        expectedDefinition.types.length != actualDefinition.types.length) {
      return false;
    }
    if (expectedDefinition.kind == WasmComponentDefinedValueTypeKind.own ||
        expectedDefinition.kind == WasmComponentDefinedValueTypeKind.borrow) {
      final expectedResource = expectedContext!.typeScope.definitionAt(
        expectedDefinition.typeIndex,
      );
      return identical(
        resourceBindings[expectedResource] ?? expectedResource,
        actualContext!.typeScope.definitionAt(actualDefinition.typeIndex),
      );
    }
    final active =
        visiting ??
        <
          (
            WasmComponentTypeDefinitionContext,
            WasmComponentTypeDefinitionContext,
          )
        >{};
    final pair = (expectedContext!, actualContext!);
    if (!active.add(pair)) {
      return false;
    }
    bool matches(WasmComponentValueType? left, WasmComponentValueType? right) =>
        left == null || right == null
        ? left == right
        : componentValueTypesMatch(
            left,
            right,
            expectedContext.typeScope,
            actualContext.typeScope,
            active,
            resourceBindings,
          );
    try {
      if (!matches(
            expectedDefinition.elementType,
            actualDefinition.elementType,
          ) ||
          !matches(expectedDefinition.keyType, actualDefinition.keyType) ||
          !matches(expectedDefinition.valueType, actualDefinition.valueType) ||
          !matches(expectedDefinition.okType, actualDefinition.okType) ||
          !matches(expectedDefinition.errorType, actualDefinition.errorType)) {
        return false;
      }
      for (var i = 0; i < expectedDefinition.labels.length; i++) {
        if (expectedDefinition.labels[i] != actualDefinition.labels[i]) {
          return false;
        }
      }
      for (var i = 0; i < expectedDefinition.fields.length; i++) {
        final left = expectedDefinition.fields[i];
        final right = actualDefinition.fields[i];
        if (left.label != right.label || !matches(left.type, right.type)) {
          return false;
        }
      }
      for (var i = 0; i < expectedDefinition.cases.length; i++) {
        final left = expectedDefinition.cases[i];
        final right = actualDefinition.cases[i];
        if (left.label != right.label || !matches(left.type, right.type)) {
          return false;
        }
      }
      for (var i = 0; i < expectedDefinition.types.length; i++) {
        if (!matches(expectedDefinition.types[i], actualDefinition.types[i])) {
          return false;
        }
      }
      return true;
    } finally {
      active.remove(pair);
    }
  }

  void validateComponentFunctionIndex(
    int? functionIndex,
    String path,
    int functionCount,
  ) {
    if (functionIndex == null ||
        functionIndex < 0 ||
        functionIndex >= functionCount) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Unknown Wasm component function index: $functionIndex.',
        ),
      );
    }
  }

  void validateComponentValueIndex(
    int? valueIndex,
    String path,
    int valueCount,
  ) {
    if (valueIndex == null || valueIndex < 0 || valueIndex >= valueCount) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Unknown Wasm component value index: $valueIndex.',
        ),
      );
    }
  }

  void validateComponentIndex(
    int? componentIndex,
    String path,
    int componentCount,
  ) {
    if (componentIndex == null ||
        componentIndex < 0 ||
        componentIndex >= componentCount) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Unknown Wasm component component index: $componentIndex.',
        ),
      );
    }
  }

  void validateComponentInstanceIndex(
    int? instanceIndex,
    String path,
    int instanceCount,
  ) {
    if (instanceIndex == null ||
        instanceIndex < 0 ||
        instanceIndex >= instanceCount) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Unknown Wasm component instance index: $instanceIndex.',
        ),
      );
    }
  }

  bool canonicalDefinitionUsesResourceType(WasmComponentCanonicalKind kind) {
    return kind == WasmComponentCanonicalKind.resourceNew ||
        kind == WasmComponentCanonicalKind.resourceDrop ||
        kind == WasmComponentCanonicalKind.resourceRep;
  }

  bool canonicalDefinitionIntroducesCoreFunction(
    WasmComponentCanonicalKind kind,
  ) {
    return switch (kind) {
      WasmComponentCanonicalKind.lift => false,
      WasmComponentCanonicalKind.lower ||
      WasmComponentCanonicalKind.resourceNew ||
      WasmComponentCanonicalKind.resourceDrop ||
      WasmComponentCanonicalKind.resourceRep ||
      WasmComponentCanonicalKind.backpressureInc ||
      WasmComponentCanonicalKind.backpressureDec ||
      WasmComponentCanonicalKind.taskReturn ||
      WasmComponentCanonicalKind.taskCancel ||
      WasmComponentCanonicalKind.contextGet ||
      WasmComponentCanonicalKind.contextSet ||
      WasmComponentCanonicalKind.threadYield ||
      WasmComponentCanonicalKind.subtaskCancel ||
      WasmComponentCanonicalKind.subtaskDrop ||
      WasmComponentCanonicalKind.streamNew ||
      WasmComponentCanonicalKind.streamRead ||
      WasmComponentCanonicalKind.streamWrite ||
      WasmComponentCanonicalKind.streamCancelRead ||
      WasmComponentCanonicalKind.streamCancelWrite ||
      WasmComponentCanonicalKind.streamDropReadable ||
      WasmComponentCanonicalKind.streamDropWritable ||
      WasmComponentCanonicalKind.futureNew ||
      WasmComponentCanonicalKind.futureRead ||
      WasmComponentCanonicalKind.futureWrite ||
      WasmComponentCanonicalKind.futureCancelRead ||
      WasmComponentCanonicalKind.futureCancelWrite ||
      WasmComponentCanonicalKind.futureDropReadable ||
      WasmComponentCanonicalKind.futureDropWritable ||
      WasmComponentCanonicalKind.errorContextNew ||
      WasmComponentCanonicalKind.errorContextDebugMessage ||
      WasmComponentCanonicalKind.errorContextDrop ||
      WasmComponentCanonicalKind.waitableSetNew ||
      WasmComponentCanonicalKind.waitableSetWait ||
      WasmComponentCanonicalKind.waitableSetPoll ||
      WasmComponentCanonicalKind.waitableSetDrop ||
      WasmComponentCanonicalKind.waitableJoin ||
      WasmComponentCanonicalKind.threadIndex ||
      WasmComponentCanonicalKind.threadNewIndirect ||
      WasmComponentCanonicalKind.threadResumeLater ||
      WasmComponentCanonicalKind.threadSuspend ||
      WasmComponentCanonicalKind.threadSuspendThenResume ||
      WasmComponentCanonicalKind.threadYieldThenResume ||
      WasmComponentCanonicalKind.threadSuspendThenPromote ||
      WasmComponentCanonicalKind.threadYieldThenPromote ||
      WasmComponentCanonicalKind.threadSpawnRef ||
      WasmComponentCanonicalKind.threadSpawnIndirect ||
      WasmComponentCanonicalKind.threadAvailableParallelism => true,
    };
  }

  bool canonicalDefinitionUsesStreamType(WasmComponentCanonicalKind kind) {
    return kind == WasmComponentCanonicalKind.streamNew ||
        kind == WasmComponentCanonicalKind.streamRead ||
        kind == WasmComponentCanonicalKind.streamWrite ||
        kind == WasmComponentCanonicalKind.streamCancelRead ||
        kind == WasmComponentCanonicalKind.streamCancelWrite ||
        kind == WasmComponentCanonicalKind.streamDropReadable ||
        kind == WasmComponentCanonicalKind.streamDropWritable;
  }

  bool canonicalDefinitionUsesFutureType(WasmComponentCanonicalKind kind) {
    return kind == WasmComponentCanonicalKind.futureNew ||
        kind == WasmComponentCanonicalKind.futureRead ||
        kind == WasmComponentCanonicalKind.futureWrite ||
        kind == WasmComponentCanonicalKind.futureCancelRead ||
        kind == WasmComponentCanonicalKind.futureCancelWrite ||
        kind == WasmComponentCanonicalKind.futureDropReadable ||
        kind == WasmComponentCanonicalKind.futureDropWritable;
  }

  bool canonicalDefinitionUsesStreamOrFutureCopy(
    WasmComponentCanonicalKind kind,
  ) {
    return kind == WasmComponentCanonicalKind.streamRead ||
        kind == WasmComponentCanonicalKind.streamWrite ||
        kind == WasmComponentCanonicalKind.futureRead ||
        kind == WasmComponentCanonicalKind.futureWrite;
  }

  bool canonicalDefinitionRequiresMemoryOption(
    WasmComponentCanonicalKind kind,
  ) {
    return kind == WasmComponentCanonicalKind.errorContextNew ||
        kind == WasmComponentCanonicalKind.errorContextDebugMessage;
  }

  bool canonicalDefinitionRequiresReallocOption(
    WasmComponentCanonicalKind kind,
  ) {
    return kind == WasmComponentCanonicalKind.errorContextDebugMessage;
  }

  bool canonicalDefinitionDisallowsAsyncOption(
    WasmComponentCanonicalKind kind,
  ) {
    return kind == WasmComponentCanonicalKind.errorContextNew ||
        kind == WasmComponentCanonicalKind.errorContextDebugMessage;
  }

  bool canonicalDefinitionUsesCoreFunctionType(
    WasmComponentCanonicalKind kind,
  ) {
    return kind == WasmComponentCanonicalKind.threadNewIndirect ||
        kind == WasmComponentCanonicalKind.threadSpawnRef ||
        kind == WasmComponentCanonicalKind.threadSpawnIndirect;
  }
}

void _validateUniqueLabels(
  Iterable<String> labels,
  String path,
  String kind,
  List<WasmComponentValidationError> errors,
) {
  final seen = <String>{};
  for (final label in labels) {
    if (!seen.add(label)) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Duplicate Wasm component $kind label: "$label".',
        ),
      );
    }
  }
}

void _validateUniqueNames(
  Iterable<String> names,
  String path,
  String kind,
  List<WasmComponentValidationError> errors,
) {
  final seen = <String>{};
  for (final name in names) {
    if (!seen.add(name)) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Duplicate Wasm component $kind name: "$name".',
        ),
      );
    }
  }
}

void _validateUniqueComponentExternNames(
  Iterable<_WasmComponentExternNameSignature> names,
  String path,
  String kind,
  List<WasmComponentValidationError> errors,
) {
  final seen = _WasmComponentExternNameSet();
  for (final name in names) {
    final previousName = seen.add(name);
    if (previousName != null) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message:
              'Duplicate Wasm component $kind name "${name.displayName}" conflicts with "${previousName.displayName}".',
        ),
      );
    }
  }
}

String _componentExternName(String name, String? versionSuffix) {
  return versionSuffix == null ? name : '$name$versionSuffix';
}

/// Compares resolved value types for dynamic Canonical ABI checks.
///
/// Uses the validator's structural and nominal rules without changing a store.
bool componentCanonicalValueTypesMatch(
  WasmComponentValueType expected,
  WasmComponentValueType actual,
  WasmComponentTypeScope expectedScope,
  WasmComponentTypeScope actualScope,
) => _WasmComponentValidationContext(
  typeDefinitions: const [],
  coreTypes: const [],
  outerAliasScopes: const [],
  errors: [],
).componentValueTypesMatch(expected, actual, expectedScope, actualScope);

final class _WasmComponentExternNameSet {
  final _byFoldedStrippedName =
      <String, List<_WasmComponentExternNameSignature>>{};
  final _plainLabels = <String, _WasmComponentExternNameSignature>{};
  final _dottedRepeatedLabels = <String, _WasmComponentExternNameSignature>{};

  _WasmComponentExternNameSignature? add(
    _WasmComponentExternNameSignature name,
  ) {
    final sameFolded = _byFoldedStrippedName[name.foldedStrippedName];
    if (sameFolded != null) {
      for (final previous in sameFolded) {
        if (!_isConstructorPair(previous, name)) {
          return previous;
        }
      }
    }

    final dottedRepeatedLabel = name.dottedRepeatedLabelKey;
    if (dottedRepeatedLabel != null) {
      final previousPlain = _plainLabels[dottedRepeatedLabel];
      if (previousPlain != null) {
        return previousPlain;
      }
    }

    final plainLabel = name.plainLabelKey;
    if (plainLabel != null) {
      final previousDotted = _dottedRepeatedLabels[plainLabel];
      if (previousDotted != null) {
        return previousDotted;
      }
    }

    _byFoldedStrippedName
        .putIfAbsent(name.foldedStrippedName, () {
          return <_WasmComponentExternNameSignature>[];
        })
        .add(name);
    if (plainLabel != null) {
      _plainLabels.putIfAbsent(plainLabel, () => name);
    }
    if (dottedRepeatedLabel != null) {
      _dottedRepeatedLabels.putIfAbsent(dottedRepeatedLabel, () => name);
    }
    return null;
  }

  bool _isConstructorPair(
    _WasmComponentExternNameSignature a,
    _WasmComponentExternNameSignature b,
  ) {
    return _isPlainAndConstructorPair(a, b) || _isPlainAndConstructorPair(b, a);
  }

  bool _isPlainAndConstructorPair(
    _WasmComponentExternNameSignature plain,
    _WasmComponentExternNameSignature constructor,
  ) {
    return plain.annotation == null &&
        constructor.annotation == 'constructor' &&
        plain.rawName == constructor.strippedName;
  }
}

final class _WasmComponentExternNameSignature {
  _WasmComponentExternNameSignature(this.rawName, this.versionSuffix)
    : displayName = _componentExternName(rawName, versionSuffix) {
    final bracketEnd = rawName.startsWith('[') ? rawName.indexOf(']') : -1;
    if (bracketEnd > 0) {
      annotation = rawName.substring(1, bracketEnd);
      strippedName = rawName.substring(bracketEnd + 1);
    } else {
      annotation = null;
      strippedName = rawName;
    }
    foldedStrippedName = _foldComponentExternName(strippedName);
  }

  final String rawName;
  final String? versionSuffix;
  final String displayName;
  late final String? annotation;
  late final String strippedName;
  late final String foldedStrippedName;

  String? get plainLabelKey {
    if (annotation != null || rawName.isEmpty || rawName.contains('.')) {
      return null;
    }
    return _foldComponentExternName(rawName);
  }

  String? get dottedRepeatedLabelKey {
    if (annotation == null) {
      return null;
    }
    final separator = strippedName.indexOf('.');
    if (separator <= 0 || separator != strippedName.lastIndexOf('.')) {
      return null;
    }
    final first = strippedName.substring(0, separator);
    final second = strippedName.substring(separator + 1);
    if (first.isEmpty || second.isEmpty) {
      return null;
    }
    final foldedFirst = _foldComponentExternName(first);
    if (foldedFirst != _foldComponentExternName(second)) {
      return null;
    }
    return foldedFirst;
  }
}

String _foldComponentExternName(String name) {
  return name.toLowerCase();
}

final _componentPlainLabel = RegExp(
  r'^(?:[a-z][a-z0-9]*|[A-Z][A-Z0-9]*)(?:-(?:[a-z0-9]+|[A-Z0-9]+))*$',
);
final _componentPackageWord = RegExp(r'^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$');
final _componentCanonicalVersion = RegExp(
  r'^(?:[1-9][0-9]*|0\.[1-9][0-9]*|0\.0\.[1-9][0-9]*|0\.0\.0)$',
);
final _componentSemanticVersion = RegExp(
  r'^(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)'
  r'(?:-(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)'
  r'(?:\.(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*)?'
  r'(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
);

bool _isComponentInterfaceName(String name) {
  final version = name.indexOf('@');
  if (version >= 0 &&
      !_componentSemanticVersion.hasMatch(name.substring(version + 1)) &&
      !_componentCanonicalVersion.hasMatch(name.substring(version + 1))) {
    return false;
  }
  final path = (version < 0 ? name : name.substring(0, version)).split('/');
  if (path.length < 2 || !path.skip(1).every(_componentPlainLabel.hasMatch)) {
    return false;
  }
  final package = path[0].split(':');
  return package.length >= 2 && package.every(_componentPackageWord.hasMatch);
}

List<WasmComponentImport> _decodeImports(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final imports = <WasmComponentImport>[];
  for (var i = 0; i < count; i++) {
    imports.add(
      _readExternWithName(
        reader,
        'import',
        (name, versionSuffix, implementsInterface, externalId) =>
            WasmComponentImport(
              name: name,
              versionSuffix: versionSuffix,
              implementsInterface: implementsInterface,
              externalId: externalId,
              descriptor: _readExternDescriptor(reader),
            ),
      ),
    );
  }
  reader.expectEof();
  return imports;
}

List<WasmComponentExport> _decodeExports(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final exports = <WasmComponentExport>[];
  for (var i = 0; i < count; i++) {
    exports.add(
      _readExternWithName(
        reader,
        'export',
        (name, versionSuffix, implementsInterface, externalId) =>
            WasmComponentExport(
              name: name,
              versionSuffix: versionSuffix,
              implementsInterface: implementsInterface,
              externalId: externalId,
              sort: _readSortIndex(reader),
              descriptor: _readOptionalExternDescriptor(reader),
            ),
      ),
    );
  }
  reader.expectEof();
  return exports;
}

List<WasmComponentInstance> _decodeInstances(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final instances = <WasmComponentInstance>[];
  for (var i = 0; i < count; i++) {
    instances.add(_readInstance(reader));
  }
  reader.expectEof();
  return instances;
}

List<WasmComponentCoreInstance> _decodeCoreInstances(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final instances = <WasmComponentCoreInstance>[];
  for (var i = 0; i < count; i++) {
    instances.add(_readCoreInstance(reader));
  }
  reader.expectEof();
  return instances;
}

List<WasmComponentCoreType> _decodeCoreTypes(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final types = <WasmComponentCoreType>[];
  for (var i = 0; i < count; i++) {
    types.add(_readComponentCoreType(reader));
  }
  reader.expectEof();
  return types;
}

WasmComponentCoreInstance _readCoreInstance(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      final moduleIndex = reader.readVarUint32();
      final argumentCount = reader.readVarUint32();
      final arguments = <WasmComponentCoreInstantiationArgument>[];
      for (var i = 0; i < argumentCount; i++) {
        arguments.add(_readCoreInstantiationArgument(reader));
      }
      return WasmComponentCoreInstance.instantiate(
        moduleIndex: moduleIndex,
        arguments: List.unmodifiable(arguments),
      );
    case 0x01:
      final exportCount = reader.readVarUint32();
      final exports = <WasmComponentCoreInlineExport>[];
      for (var i = 0; i < exportCount; i++) {
        exports.add(_readCoreInlineExport(reader));
      }
      return WasmComponentCoreInstance.inlineExports(
        exports: List.unmodifiable(exports),
      );
    default:
      throw FormatException(
        'Unsupported Wasm component core instance expression: 0x${kind.toRadixString(16)}.',
      );
  }
}

WasmComponentCoreInstantiationArgument _readCoreInstantiationArgument(
  ByteReader reader,
) {
  final name = reader.readName();
  final sort = reader.readByte();
  if (sort != 0x12) {
    throw FormatException(
      'Unsupported Wasm component core instantiation argument sort: 0x${sort.toRadixString(16)}.',
    );
  }
  return WasmComponentCoreInstantiationArgument(
    name: name,
    instanceIndex: reader.readVarUint32(),
  );
}

WasmComponentCoreInlineExport _readCoreInlineExport(ByteReader reader) {
  return WasmComponentCoreInlineExport(
    name: reader.readName(),
    sort: _readCoreSortIndex(reader),
  );
}

List<WasmComponentAlias> _decodeAliases(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final aliases = <WasmComponentAlias>[];
  for (var i = 0; i < count; i++) {
    aliases.add(_readAlias(reader));
  }
  reader.expectEof();
  return aliases;
}

WasmComponentStart _decodeStart(Uint8List payload) {
  final reader = ByteReader(payload);
  final functionIndex = reader.readVarUint32();
  final argumentCount = reader.readVarUint32();
  final arguments = <int>[];
  for (var i = 0; i < argumentCount; i++) {
    arguments.add(reader.readVarUint32());
  }
  final resultCount = reader.readVarUint32();
  reader.expectEof();
  return WasmComponentStart(
    functionIndex: functionIndex,
    arguments: List.unmodifiable(arguments),
    resultCount: resultCount,
  );
}

List<WasmComponentValueDefinition> _decodeValueDefinitions(
  Uint8List payload,
  List<WasmComponentTypeDefinition> typeDefinitions,
) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final values = <WasmComponentValueDefinition>[];
  for (var i = 0; i < count; i++) {
    values.add(_readValueDefinition(reader, typeDefinitions));
  }
  reader.expectEof();
  return values;
}

WasmComponentValueDefinition _readValueDefinition(
  ByteReader reader,
  List<WasmComponentTypeDefinition> typeDefinitions,
) {
  final type = _readComponentValueType(reader);
  final payloadSize = reader.readVarUint32();
  final rawBytes = reader.readBytes(payloadSize);
  return WasmComponentValueDefinition(
    type: type,
    payloadSize: payloadSize,
    rawBytes: rawBytes,
    value: _decodeComponentValueDataOrRawForInvalidTypeReference(
      type,
      rawBytes,
      typeDefinitions,
    ),
  );
}

WasmComponentValueData _decodeComponentValueDataOrRawForInvalidTypeReference(
  WasmComponentValueType type,
  Uint8List rawBytes,
  List<WasmComponentTypeDefinition> typeDefinitions,
) {
  try {
    return _decodeComponentValueData(type, rawBytes, typeDefinitions);
  } on FormatException {
    if (!_componentValueTypeHasInvalidTypeReference(type, typeDefinitions)) {
      rethrow;
    }
    return WasmComponentValueData(
      kind: WasmComponentValueDataKind.raw,
      rawBytes: rawBytes,
    );
  }
}

bool _componentValueTypeHasInvalidTypeReference(
  WasmComponentValueType? type,
  List<WasmComponentTypeDefinition> typeDefinitions, [
  Set<int>? visiting,
]) {
  if (type == null || type.kind == WasmComponentValueTypeKind.primitive) {
    return false;
  }

  final typeIndex = type.typeIndex;
  if (typeIndex == null ||
      typeIndex < 0 ||
      typeIndex >= typeDefinitions.length) {
    return true;
  }

  final active = visiting ?? <int>{};
  if (!active.add(typeIndex)) {
    return false;
  }

  final definition = typeDefinitions[typeIndex];
  final definedValue = definition.definedValue;
  if (definition.kind != WasmComponentTypeKind.definedValue ||
      definedValue == null) {
    active.remove(typeIndex);
    return true;
  }

  final hasInvalidReference = switch (definedValue.kind) {
    WasmComponentDefinedValueTypeKind.record => definedValue.fields.any(
      (field) => _componentValueTypeHasInvalidTypeReference(
        field.type,
        typeDefinitions,
        active,
      ),
    ),
    WasmComponentDefinedValueTypeKind.variant => definedValue.cases.any(
      (case_) => _componentValueTypeHasInvalidTypeReference(
        case_.type,
        typeDefinitions,
        active,
      ),
    ),
    WasmComponentDefinedValueTypeKind.list ||
    WasmComponentDefinedValueTypeKind.fixedList ||
    WasmComponentDefinedValueTypeKind.option ||
    WasmComponentDefinedValueTypeKind.stream ||
    WasmComponentDefinedValueTypeKind.future =>
      _componentValueTypeHasInvalidTypeReference(
        definedValue.elementType,
        typeDefinitions,
        active,
      ),
    WasmComponentDefinedValueTypeKind.tuple => definedValue.types.any(
      (item) => _componentValueTypeHasInvalidTypeReference(
        item,
        typeDefinitions,
        active,
      ),
    ),
    WasmComponentDefinedValueTypeKind.map =>
      _componentValueTypeHasInvalidTypeReference(
            definedValue.keyType,
            typeDefinitions,
            active,
          ) ||
          _componentValueTypeHasInvalidTypeReference(
            definedValue.valueType,
            typeDefinitions,
            active,
          ),
    WasmComponentDefinedValueTypeKind.result =>
      _componentValueTypeHasInvalidTypeReference(
            definedValue.okType,
            typeDefinitions,
            active,
          ) ||
          _componentValueTypeHasInvalidTypeReference(
            definedValue.errorType,
            typeDefinitions,
            active,
          ),
    WasmComponentDefinedValueTypeKind.primitive ||
    WasmComponentDefinedValueTypeKind.flags ||
    WasmComponentDefinedValueTypeKind.enumeration ||
    WasmComponentDefinedValueTypeKind.own ||
    WasmComponentDefinedValueTypeKind.borrow => false,
  };

  active.remove(typeIndex);
  return hasInvalidReference;
}

WasmComponentValueData _decodeComponentValueData(
  WasmComponentValueType type,
  Uint8List rawBytes,
  List<WasmComponentTypeDefinition> typeDefinitions,
) {
  final reader = ByteReader(rawBytes);
  final value = _readComponentValueData(
    reader,
    type,
    typeDefinitions,
    allowRemainderRaw: true,
  );
  reader.expectEof();
  return value;
}

WasmComponentValueData _readComponentValueData(
  ByteReader reader,
  WasmComponentValueType type,
  List<WasmComponentTypeDefinition> typeDefinitions, {
  required bool allowRemainderRaw,
}) {
  final primitive = type.primitive;
  if (primitive == null) {
    return _readDefinedComponentValueData(
      reader,
      _resolveDefinedComponentValueType(type, typeDefinitions),
      typeDefinitions,
      allowRemainderRaw: allowRemainderRaw,
    );
  }

  return _readPrimitiveComponentValueData(
    reader,
    primitive,
    allowRemainderRaw: allowRemainderRaw,
  );
}

WasmComponentDefinedValueType _resolveDefinedComponentValueType(
  WasmComponentValueType type,
  List<WasmComponentTypeDefinition> typeDefinitions,
) {
  final typeIndex = type.typeIndex;
  if (typeIndex == null ||
      typeIndex < 0 ||
      typeIndex >= typeDefinitions.length) {
    throw FormatException(
      'Unknown Wasm component value type index: $typeIndex.',
    );
  }
  final definition = typeDefinitions[typeIndex];
  final definedValue = definition.definedValue;
  if (definition.kind != WasmComponentTypeKind.definedValue ||
      definedValue == null) {
    throw FormatException(
      'Wasm component value type index $typeIndex does not refer to a value type.',
    );
  }
  return definedValue;
}

WasmComponentValueData _readPrimitiveComponentValueData(
  ByteReader reader,
  WasmComponentPrimitiveValueType primitive, {
  required bool allowRemainderRaw,
}) {
  final start = reader.offset;

  switch (primitive) {
    case WasmComponentPrimitiveValueType.boolean:
      final byte = reader.readByte();
      if (byte != 0x00 && byte != 0x01) {
        throw FormatException(
          'Invalid Wasm component bool value: 0x${byte.toRadixString(16)}.',
        );
      }
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.boolean,
        rawBytes: _componentValueRawBytes(reader, start),
        boolean: byte == 0x01,
      );
    case WasmComponentPrimitiveValueType.s8:
      final value = reader.readByte().toSigned(8);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        value,
      );
    case WasmComponentPrimitiveValueType.u8:
      final value = reader.readByte();
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        value,
      );
    case WasmComponentPrimitiveValueType.s16:
      final rawBytes = reader.readBytes(2);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getInt16(0, Endian.little),
      );
    case WasmComponentPrimitiveValueType.u16:
      final rawBytes = reader.readBytes(2);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getUint16(0, Endian.little),
      );
    case WasmComponentPrimitiveValueType.s32:
      final rawBytes = reader.readBytes(4);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getInt32(0, Endian.little),
      );
    case WasmComponentPrimitiveValueType.u32:
      final rawBytes = reader.readBytes(4);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getUint32(0, Endian.little),
      );
    case WasmComponentPrimitiveValueType.s64:
      final rawBytes = reader.readBytes(8);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getInt64(0, Endian.little),
      );
    case WasmComponentPrimitiveValueType.u64:
      final rawBytes = reader.readBytes(8);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getUint64(0, Endian.little),
      );
    case WasmComponentPrimitiveValueType.f32:
      final rawBytes = reader.readBytes(4);
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.floatingPoint,
        rawBytes: _componentValueRawBytes(reader, start),
        floatingPoint: ByteData.sublistView(
          rawBytes,
        ).getFloat32(0, Endian.little),
      );
    case WasmComponentPrimitiveValueType.f64:
      final rawBytes = reader.readBytes(8);
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.floatingPoint,
        rawBytes: _componentValueRawBytes(reader, start),
        floatingPoint: ByteData.sublistView(
          rawBytes,
        ).getFloat64(0, Endian.little),
      );
    case WasmComponentPrimitiveValueType.char:
      final rawBytes = _readUtf8CodePointBytes(reader);
      final value = utf8.decode(rawBytes);
      if (value.runes.length != 1) {
        throw const FormatException(
          'Invalid Wasm component char value payload.',
        );
      }
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.string,
        rawBytes: _componentValueRawBytes(reader, start),
        string: value,
      );
    case WasmComponentPrimitiveValueType.string:
      final value = reader.readName();
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.string,
        rawBytes: _componentValueRawBytes(reader, start),
        string: value,
      );
    case WasmComponentPrimitiveValueType.errorContext:
      if (!allowRemainderRaw) {
        throw const FormatException(
          'Cannot decode nested Wasm component error-context value without an enclosing length.',
        );
      }
      reader.readRemainingBytes();
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.raw,
        rawBytes: _componentValueRawBytes(reader, start),
      );
  }
}

WasmComponentValueData _readDefinedComponentValueData(
  ByteReader reader,
  WasmComponentDefinedValueType type,
  List<WasmComponentTypeDefinition> typeDefinitions, {
  required bool allowRemainderRaw,
}) {
  final start = reader.offset;

  switch (type.kind) {
    case WasmComponentDefinedValueTypeKind.primitive:
      final primitive = type.primitive;
      if (primitive == null) {
        throw const FormatException(
          'Wasm component primitive value type is missing its primitive kind.',
        );
      }
      return _readPrimitiveComponentValueData(
        reader,
        primitive,
        allowRemainderRaw: allowRemainderRaw,
      );
    case WasmComponentDefinedValueTypeKind.tuple:
      return _readSequentialComponentValues(
        reader,
        start,
        type.types,
        typeDefinitions,
        WasmComponentValueDataKind.tuple,
      );
    case WasmComponentDefinedValueTypeKind.record:
      return _readSequentialComponentValues(
        reader,
        start,
        type.fields.map((field) => field.type).toList(growable: false),
        typeDefinitions,
        WasmComponentValueDataKind.record,
      );
    case WasmComponentDefinedValueTypeKind.list:
      final elementType = type.elementType;
      if (elementType == null) {
        throw const FormatException(
          'Wasm component list value type is missing its element type.',
        );
      }
      return _readListComponentValue(
        reader,
        start,
        elementType,
        typeDefinitions,
        WasmComponentValueDataKind.list,
      );
    case WasmComponentDefinedValueTypeKind.map:
      final keyType = type.keyType;
      final valueType = type.valueType;
      if (keyType == null || valueType == null) {
        throw const FormatException(
          'Wasm component map value type is missing its key or value type.',
        );
      }
      final count = reader.readVarUint32();
      final items = <WasmComponentValueData>[];
      final pairTypes = [keyType, valueType];
      for (var i = 0; i < count; i++) {
        items.add(
          _readSequentialComponentValues(
            reader,
            reader.offset,
            pairTypes,
            typeDefinitions,
            WasmComponentValueDataKind.tuple,
          ),
        );
      }
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.map,
        rawBytes: _componentValueRawBytes(reader, start),
        items: List.unmodifiable(items),
      );
    case WasmComponentDefinedValueTypeKind.fixedList:
      final elementType = type.elementType;
      final fixedLength = type.fixedLength;
      if (elementType == null || fixedLength == null) {
        throw const FormatException(
          'Wasm component fixed-list value type is missing its shape.',
        );
      }
      final items = <WasmComponentValueData>[];
      for (var i = 0; i < fixedLength; i++) {
        items.add(
          _readComponentValueData(
            reader,
            elementType,
            typeDefinitions,
            allowRemainderRaw: false,
          ),
        );
      }
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.fixedList,
        rawBytes: _componentValueRawBytes(reader, start),
        items: List.unmodifiable(items),
      );
    case WasmComponentDefinedValueTypeKind.variant:
      final index = _readComponentCoreU32Value(reader);
      if (index >= type.cases.length) {
        throw FormatException(
          'Invalid Wasm component variant case index: $index.',
        );
      }
      final case_ = type.cases[index];
      final caseType = case_.type;
      final value = caseType == null
          ? null
          : _readComponentValueData(
              reader,
              caseType,
              typeDefinitions,
              allowRemainderRaw: false,
            );
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.variant,
        rawBytes: _componentValueRawBytes(reader, start),
        index: index,
        label: case_.label,
        associatedValue: value,
      );
    case WasmComponentDefinedValueTypeKind.flags:
      final bytes = reader.readBytes((type.labels.length + 7) ~/ 8);
      if (bytes.isNotEmpty) {
        final unusedBits = bytes.length * 8 - type.labels.length;
        if (unusedBits > 0) {
          final unusedMask = (0xff << (8 - unusedBits)) & 0xff;
          if ((bytes.last & unusedMask) != 0) {
            throw const FormatException(
              'Invalid Wasm component flags value: unused bits are set.',
            );
          }
        }
      }
      final labels = <String>[];
      for (var i = 0; i < type.labels.length; i++) {
        if ((bytes[i ~/ 8] & (1 << (i % 8))) != 0) {
          labels.add(type.labels[i]);
        }
      }
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.flags,
        rawBytes: _componentValueRawBytes(reader, start),
        labels: List.unmodifiable(labels),
      );
    case WasmComponentDefinedValueTypeKind.enumeration:
      final index = _readComponentCoreU32Value(reader);
      if (index >= type.labels.length) {
        throw FormatException(
          'Invalid Wasm component enum case index: $index.',
        );
      }
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.enumeration,
        rawBytes: _componentValueRawBytes(reader, start),
        index: index,
        label: type.labels[index],
      );
    case WasmComponentDefinedValueTypeKind.option:
      final tag = reader.readByte();
      switch (tag) {
        case 0x00:
          return WasmComponentValueData(
            kind: WasmComponentValueDataKind.option,
            rawBytes: _componentValueRawBytes(reader, start),
            isSome: false,
          );
        case 0x01:
          final elementType = type.elementType;
          if (elementType == null) {
            throw const FormatException(
              'Wasm component option value type is missing its element type.',
            );
          }
          final value = _readComponentValueData(
            reader,
            elementType,
            typeDefinitions,
            allowRemainderRaw: false,
          );
          return WasmComponentValueData(
            kind: WasmComponentValueDataKind.option,
            rawBytes: _componentValueRawBytes(reader, start),
            associatedValue: value,
            isSome: true,
          );
        default:
          throw FormatException(
            'Invalid Wasm component option value tag: 0x${tag.toRadixString(16)}.',
          );
      }
    case WasmComponentDefinedValueTypeKind.result:
      final tag = reader.readByte();
      switch (tag) {
        case 0x00:
        case 0x01:
          final isOk = tag == 0x00;
          final valueType = isOk ? type.okType : type.errorType;
          final value = valueType == null
              ? null
              : _readComponentValueData(
                  reader,
                  valueType,
                  typeDefinitions,
                  allowRemainderRaw: false,
                );
          return WasmComponentValueData(
            kind: WasmComponentValueDataKind.result,
            rawBytes: _componentValueRawBytes(reader, start),
            associatedValue: value,
            isOk: isOk,
          );
        default:
          throw FormatException(
            'Invalid Wasm component result value tag: 0x${tag.toRadixString(16)}.',
          );
      }
    case WasmComponentDefinedValueTypeKind.own:
    case WasmComponentDefinedValueTypeKind.borrow:
    case WasmComponentDefinedValueTypeKind.stream:
    case WasmComponentDefinedValueTypeKind.future:
      if (!allowRemainderRaw) {
        throw FormatException(
          'Cannot decode nested Wasm component ${type.kind.name} value without a supported payload shape.',
        );
      }
      reader.readRemainingBytes();
      return WasmComponentValueData(
        kind: WasmComponentValueDataKind.raw,
        rawBytes: _componentValueRawBytes(reader, start),
      );
  }
}

WasmComponentValueData _readSequentialComponentValues(
  ByteReader reader,
  int start,
  List<WasmComponentValueType> types,
  List<WasmComponentTypeDefinition> typeDefinitions,
  WasmComponentValueDataKind kind,
) {
  final items = <WasmComponentValueData>[];
  for (final type in types) {
    items.add(
      _readComponentValueData(
        reader,
        type,
        typeDefinitions,
        allowRemainderRaw: false,
      ),
    );
  }
  return WasmComponentValueData(
    kind: kind,
    rawBytes: _componentValueRawBytes(reader, start),
    items: List.unmodifiable(items),
  );
}

WasmComponentValueData _readListComponentValue(
  ByteReader reader,
  int start,
  WasmComponentValueType elementType,
  List<WasmComponentTypeDefinition> typeDefinitions,
  WasmComponentValueDataKind kind,
) {
  final count = reader.readVarUint32();
  final items = <WasmComponentValueData>[];
  for (var i = 0; i < count; i++) {
    items.add(
      _readComponentValueData(
        reader,
        elementType,
        typeDefinitions,
        allowRemainderRaw: false,
      ),
    );
  }
  return WasmComponentValueData(
    kind: kind,
    rawBytes: _componentValueRawBytes(reader, start),
    items: List.unmodifiable(items),
  );
}

Uint8List _componentValueRawBytes(ByteReader reader, int start) {
  return reader.bytes.sublist(start, reader.offset);
}

int _readComponentCoreU32Value(ByteReader reader) {
  final rawBytes = reader.readBytes(4);
  return ByteData.sublistView(rawBytes).getUint32(0, Endian.little);
}

Uint8List _readUtf8CodePointBytes(ByteReader reader) {
  final lead = reader.readByte();
  final length = switch (lead) {
    <= 0x7f => 1,
    >= 0xc2 && <= 0xdf => 2,
    >= 0xe0 && <= 0xef => 3,
    >= 0xf0 && <= 0xf4 => 4,
    _ => throw FormatException(
      'Invalid Wasm component char UTF-8 leading byte: 0x${lead.toRadixString(16)}.',
    ),
  };
  if (length == 1) {
    return Uint8List.fromList(<int>[lead]);
  }
  return Uint8List.fromList(<int>[lead, ...reader.readBytes(length - 1)]);
}

WasmComponentValueData _componentIntegerValue(
  Uint8List rawBytes,
  Object value,
) {
  return WasmComponentValueData(
    kind: WasmComponentValueDataKind.integer,
    rawBytes: rawBytes,
    integer: value,
  );
}

List<WasmComponentTypeDefinition> _decodeTypeDefinitions(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final types = <WasmComponentTypeDefinition>[];
  for (var i = 0; i < count; i++) {
    types.add(_readComponentTypeDefinition(reader));
  }
  reader.expectEof();
  return types;
}

WasmComponentTypeDefinition _readComponentTypeDefinition(ByteReader reader) {
  final lead = reader.readByte();
  switch (lead) {
    case 0x40:
      return WasmComponentTypeDefinition(
        kind: WasmComponentTypeKind.function,
        function: _readComponentFunctionType(reader),
      );
    case 0x43:
      return WasmComponentTypeDefinition(
        kind: WasmComponentTypeKind.function,
        function: _readComponentFunctionType(reader, isAsync: true),
      );
    case 0x41:
      return WasmComponentTypeDefinition(
        kind: WasmComponentTypeKind.component,
        component: _readComponentType(reader),
      );
    case 0x42:
      return WasmComponentTypeDefinition(
        kind: WasmComponentTypeKind.instance,
        instance: _readInstanceType(reader),
      );
    case 0x3f:
    case 0x3e:
      return WasmComponentTypeDefinition(
        kind: WasmComponentTypeKind.resource,
        resource: _readResourceType(reader, lead),
      );
    default:
      return WasmComponentTypeDefinition(
        kind: WasmComponentTypeKind.definedValue,
        definedValue: _readDefinedValueTypeWithLead(reader, lead),
      );
  }
}

WasmComponentDefinedValueType _readDefinedValueTypeWithLead(
  ByteReader reader,
  int lead,
) {
  final primitive = _primitiveValueTypeForByte(lead);
  if (primitive != null) {
    return WasmComponentDefinedValueType(
      kind: WasmComponentDefinedValueTypeKind.primitive,
      primitive: primitive,
    );
  }

  switch (lead) {
    case 0x72:
      final fieldCount = reader.readVarUint32();
      final fields = <WasmComponentLabeledValueType>[];
      for (var i = 0; i < fieldCount; i++) {
        fields.add(_readLabelValueType(reader));
      }
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.record,
        fields: List.unmodifiable(fields),
      );
    case 0x71:
      final caseCount = reader.readVarUint32();
      final cases = <WasmComponentVariantCase>[];
      for (var i = 0; i < caseCount; i++) {
        cases.add(_readVariantCase(reader));
      }
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.variant,
        cases: List.unmodifiable(cases),
      );
    case 0x70:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.list,
        elementType: _readComponentValueType(reader),
      );
    case 0x63:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.map,
        keyType: _readComponentValueType(reader),
        valueType: _readComponentValueType(reader),
      );
    case 0x67:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.fixedList,
        elementType: _readComponentValueType(reader),
        fixedLength: reader.readVarUint32(),
      );
    case 0x6f:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.tuple,
        types: _readComponentValueTypeVector(reader),
      );
    case 0x6e:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.flags,
        labels: _readComponentLabels(reader),
      );
    case 0x6d:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.enumeration,
        labels: _readComponentLabels(reader),
      );
    case 0x6b:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.option,
        elementType: _readComponentValueType(reader),
      );
    case 0x6a:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.result,
        okType: _readOptionalComponentValueType(reader),
        errorType: _readOptionalComponentValueType(reader),
      );
    case 0x69:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.own,
        typeIndex: reader.readVarUint32(),
      );
    case 0x68:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.borrow,
        typeIndex: reader.readVarUint32(),
      );
    case 0x66:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.stream,
        elementType: _readOptionalComponentValueType(reader),
      );
    case 0x65:
      return WasmComponentDefinedValueType(
        kind: WasmComponentDefinedValueTypeKind.future,
        elementType: _readOptionalComponentValueType(reader),
      );
    default:
      throw FormatException(
        'Unsupported Wasm component defined value type: 0x${lead.toRadixString(16)}.',
      );
  }
}

WasmComponentLabeledValueType _readLabelValueType(ByteReader reader) {
  return WasmComponentLabeledValueType(
    label: reader.readName(),
    type: _readComponentValueType(reader),
  );
}

WasmComponentVariantCase _readVariantCase(ByteReader reader) {
  final label = reader.readName();
  final type = _readOptionalComponentValueType(reader);
  final reserved = reader.readByte();
  if (reserved != 0x00) {
    throw FormatException(
      'Unsupported Wasm component variant case reserved byte: 0x${reserved.toRadixString(16)}.',
    );
  }
  return WasmComponentVariantCase(label: label, type: type);
}

List<WasmComponentValueType> _readComponentValueTypeVector(ByteReader reader) {
  final count = reader.readVarUint32();
  final types = <WasmComponentValueType>[];
  for (var i = 0; i < count; i++) {
    types.add(_readComponentValueType(reader));
  }
  return List.unmodifiable(types);
}

List<String> _readComponentLabels(ByteReader reader) {
  final count = reader.readVarUint32();
  final labels = <String>[];
  for (var i = 0; i < count; i++) {
    labels.add(reader.readName());
  }
  return List.unmodifiable(labels);
}

WasmComponentValueType? _readOptionalComponentValueType(ByteReader reader) {
  final tag = reader.readByte();
  switch (tag) {
    case 0x00:
      return null;
    case 0x01:
      return _readComponentValueType(reader);
    default:
      throw FormatException(
        'Unsupported Wasm component optional value type tag: 0x${tag.toRadixString(16)}.',
      );
  }
}

WasmComponentResourceType _readResourceType(ByteReader reader, int lead) {
  final rep = _readResourceRepresentationTypeCode(reader);
  if (lead == 0x3f) {
    return WasmComponentResourceType(
      representationTypeCode: rep,
      destructorFunctionIndex: _readOptionalComponentIndex(reader),
    );
  }
  return WasmComponentResourceType(
    representationTypeCode: rep,
    isAsync: true,
    destructorFunctionIndex: reader.readVarUint32(),
    callbackFunctionIndex: _readOptionalComponentIndex(reader),
  );
}

int _readResourceRepresentationTypeCode(ByteReader reader) {
  final lead = reader.readByte();
  if (lead == 0x63 || lead == 0x64 || lead == 0x62 || lead == 0x61) {
    _readCoreHeapType(reader);
  }
  return lead;
}

int? _readOptionalComponentIndex(ByteReader reader) {
  final tag = reader.readByte();
  switch (tag) {
    case 0x00:
      return null;
    case 0x01:
      return reader.readVarUint32();
    default:
      throw FormatException(
        'Unsupported Wasm component optional index tag: 0x${tag.toRadixString(16)}.',
      );
  }
}

WasmComponentFunctionType _readComponentFunctionType(
  ByteReader reader, {
  bool isAsync = false,
}) {
  final paramCount = reader.readVarUint32();
  final params = <WasmComponentLabeledValueType>[];
  for (var i = 0; i < paramCount; i++) {
    params.add(_readLabelValueType(reader));
  }
  return WasmComponentFunctionType(
    params: List.unmodifiable(params),
    result: _readComponentFunctionResult(reader),
    isAsync: isAsync,
  );
}

WasmComponentValueType? _readComponentFunctionResult(ByteReader reader) {
  final tag = reader.readByte();
  switch (tag) {
    case 0x00:
      return _readComponentValueType(reader);
    case 0x01:
      final empty = reader.readByte();
      if (empty != 0x00) {
        throw FormatException(
          'Unsupported Wasm component function result payload: 0x${empty.toRadixString(16)}.',
        );
      }
      return null;
    default:
      throw FormatException(
        'Unsupported Wasm component function result tag: 0x${tag.toRadixString(16)}.',
      );
  }
}

WasmComponentComponentType _readComponentType(ByteReader reader) {
  final declarationCount = reader.readVarUint32();
  final declarations = <WasmComponentTypeDeclaration>[];
  for (var i = 0; i < declarationCount; i++) {
    declarations.add(_readComponentTypeDeclaration(reader));
  }
  return WasmComponentComponentType(
    declarations: List.unmodifiable(declarations),
  );
}

WasmComponentInstanceType _readInstanceType(ByteReader reader) {
  final declarationCount = reader.readVarUint32();
  final declarations = <WasmComponentTypeDeclaration>[];
  for (var i = 0; i < declarationCount; i++) {
    declarations.add(_readInstanceTypeDeclaration(reader));
  }
  return WasmComponentInstanceType(
    declarations: List.unmodifiable(declarations),
  );
}

WasmComponentTypeDeclaration _readComponentTypeDeclaration(ByteReader reader) {
  final kind = reader.readByte();
  if (kind == 0x03) {
    return WasmComponentTypeDeclaration(
      kind: WasmComponentTypeDeclarationKind.import,
      import: _readExternWithName(
        reader,
        'type import',
        (name, versionSuffix, implementsInterface, externalId) =>
            WasmComponentImport(
              name: name,
              versionSuffix: versionSuffix,
              implementsInterface: implementsInterface,
              externalId: externalId,
              descriptor: _readExternDescriptor(reader),
            ),
      ),
    );
  }
  return _readInstanceTypeDeclarationWithLead(reader, kind);
}

WasmComponentTypeDeclaration _readInstanceTypeDeclaration(ByteReader reader) {
  return _readInstanceTypeDeclarationWithLead(reader, reader.readByte());
}

WasmComponentTypeDeclaration _readInstanceTypeDeclarationWithLead(
  ByteReader reader,
  int kind,
) {
  switch (kind) {
    case 0x00:
      return WasmComponentTypeDeclaration(
        kind: WasmComponentTypeDeclarationKind.coreType,
        coreType: _readComponentCoreType(reader),
      );
    case 0x01:
      return WasmComponentTypeDeclaration(
        kind: WasmComponentTypeDeclarationKind.type,
        type: _readComponentTypeDefinition(reader),
      );
    case 0x02:
      return WasmComponentTypeDeclaration(
        kind: WasmComponentTypeDeclarationKind.alias,
        alias: _readAlias(reader),
      );
    case 0x04:
      return WasmComponentTypeDeclaration(
        kind: WasmComponentTypeDeclarationKind.export,
        export: _readComponentTypeExport(reader),
      );
    default:
      throw FormatException(
        'Unsupported Wasm component type declaration: 0x${kind.toRadixString(16)}.',
      );
  }
}

WasmComponentTypeExport _readComponentTypeExport(ByteReader reader) {
  return _readExternWithName(
    reader,
    'type export',
    (name, versionSuffix, implementsInterface, externalId) =>
        WasmComponentTypeExport(
          name: name,
          versionSuffix: versionSuffix,
          implementsInterface: implementsInterface,
          externalId: externalId,
          descriptor: _readExternDescriptor(reader),
        ),
  );
}

WasmComponentCoreType _readComponentCoreType(ByteReader reader) {
  final lead = reader.readByte();
  if (lead == 0x50) {
    return _readCoreModuleType(reader);
  }
  if (lead == 0x00) {
    final subtype = reader.readByte();
    if (subtype != 0x50) {
      throw FormatException(
        'Unsupported Wasm component prefixed core type: 0x${subtype.toRadixString(16)}.',
      );
    }
    return _readCoreSubtype(reader, subtype);
  }
  return _readCoreRecursiveType(reader, lead);
}

WasmComponentCoreType _readCoreModuleType(ByteReader reader) {
  final declarationCount = reader.readVarUint32();
  final declarations = <WasmComponentCoreTypeDeclaration>[];
  for (var i = 0; i < declarationCount; i++) {
    declarations.add(_readCoreModuleTypeDeclaration(reader));
  }
  return WasmComponentCoreType(
    kind: WasmComponentCoreTypeKind.module,
    declarations: List.unmodifiable(declarations),
  );
}

WasmComponentCoreTypeDeclaration _readCoreModuleTypeDeclaration(
  ByteReader reader,
) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      final module = reader.readName();
      final name = reader.readName();
      return WasmComponentCoreTypeDeclaration(
        kind: WasmComponentCoreTypeDeclarationKind.import,
        module: module,
        name: name,
        descriptor: _readCoreExternDescriptor(reader),
      );
    case 0x01:
      return WasmComponentCoreTypeDeclaration(
        kind: WasmComponentCoreTypeDeclarationKind.type,
        coreType: _readComponentCoreType(reader),
      );
    case 0x02:
      return WasmComponentCoreTypeDeclaration(
        kind: WasmComponentCoreTypeDeclarationKind.alias,
        alias: _readCoreTypeAlias(reader),
      );
    case 0x03:
      final name = reader.readName();
      return WasmComponentCoreTypeDeclaration(
        kind: WasmComponentCoreTypeDeclarationKind.export,
        name: name,
        descriptor: _readCoreExternDescriptor(reader),
      );
    default:
      throw FormatException(
        'Unsupported Wasm component core module type declaration: 0x${kind.toRadixString(16)}.',
      );
  }
}

WasmComponentAlias _readCoreTypeAlias(ByteReader reader) {
  return WasmComponentAlias(
    sort: WasmComponentSort(
      kind: WasmComponentSortKind.core,
      coreKind: _readCoreSortKind(reader),
    ),
    target: _readCoreOuterAliasTarget(reader),
  );
}

WasmComponentAliasTarget _readCoreOuterAliasTarget(ByteReader reader) {
  final kind = reader.readByte();
  if (kind != 0x01) {
    throw FormatException(
      'Unsupported Wasm component core alias target: 0x${kind.toRadixString(16)}.',
    );
  }
  return WasmComponentAliasTarget.outer(
    componentDepth: reader.readVarUint32(),
    index: reader.readVarUint32(),
  );
}

WasmComponentCoreType _readCoreRecursiveType(ByteReader reader, int lead) {
  if (lead == 0x4e) {
    final count = reader.readVarUint32();
    final types = <WasmComponentCoreType>[];
    for (var i = 0; i < count; i++) {
      types.add(_readCoreSubtype(reader, reader.readByte()));
    }
    return WasmComponentCoreType(
      kind: WasmComponentCoreTypeKind.recursive,
      types: List.unmodifiable(types),
    );
  }
  return _readCoreSubtype(reader, lead);
}

WasmComponentCoreType _readCoreSubtype(ByteReader reader, int lead) {
  var form = lead;
  final superTypeIndices = <int>[];
  while (true) {
    switch (form) {
      case 0x50:
      case 0x4f:
        final superCount = reader.readVarUint32();
        for (var i = 0; i < superCount; i++) {
          superTypeIndices.add(reader.readVarUint32());
        }
        form = reader.readByte();
        continue;
      case 0x4c:
      case 0x4d:
        reader.readVarUint32();
        form = reader.readByte();
        continue;
      default:
        final composite = _readCoreCompositeType(reader, form);
        if (superTypeIndices.isEmpty) {
          return composite;
        }
        return WasmComponentCoreType(
          kind: WasmComponentCoreTypeKind.subtype,
          types: <WasmComponentCoreType>[composite],
          superTypeIndices: List.unmodifiable(superTypeIndices),
        );
    }
  }
}

WasmComponentCoreType _readCoreCompositeType(ByteReader reader, int form) {
  switch (form) {
    case 0x60:
      final params = _readCoreValueTypeVector(reader);
      final results = _readCoreValueTypeVector(reader);
      return WasmComponentCoreType(
        kind: WasmComponentCoreTypeKind.function,
        parameterTypeCodes: params,
        resultTypeCodes: results,
      );
    case 0x5f:
      final fieldCount = reader.readVarUint32();
      for (var i = 0; i < fieldCount; i++) {
        _readCoreFieldType(reader);
      }
      return const WasmComponentCoreType(
        kind: WasmComponentCoreTypeKind.struct,
      );
    case 0x5e:
      _readCoreFieldType(reader);
      return const WasmComponentCoreType(kind: WasmComponentCoreTypeKind.array);
    default:
      throw FormatException(
        'Unsupported Wasm component core composite type: 0x${form.toRadixString(16)}.',
      );
  }
}

List<int> _readCoreValueTypeVector(ByteReader reader) {
  final count = reader.readVarUint32();
  final codes = <int>[];
  for (var i = 0; i < count; i++) {
    final lead = reader.readByte();
    codes.add(lead);
    _readCoreValueTypeWithLead(reader, lead);
  }
  return List<int>.unmodifiable(codes);
}

void _readCoreFieldType(ByteReader reader) {
  final lead = reader.readByte();
  if (lead != 0x78 && lead != 0x77) {
    _readCoreValueTypeWithLead(reader, lead);
  }
  final mutability = reader.readByte();
  if (mutability != 0x00 && mutability != 0x01) {
    throw FormatException(
      'Unsupported Wasm component core field mutability: 0x${mutability.toRadixString(16)}.',
    );
  }
}

WasmComponentCoreExternDescriptor _readCoreExternDescriptor(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
    case 0x20:
      return WasmComponentCoreExternDescriptor(
        kind: WasmComponentCoreSortKind.function,
        typeIndex: reader.readVarUint32(),
      );
    case 0x01:
      _readCoreTableType(reader);
      return const WasmComponentCoreExternDescriptor(
        kind: WasmComponentCoreSortKind.table,
      );
    case 0x02:
      final limits = _readCoreMemoryType(reader);
      return WasmComponentCoreExternDescriptor(
        kind: WasmComponentCoreSortKind.memory,
        limits: limits,
      );
    case 0x03:
      _readCoreGlobalType(reader);
      return const WasmComponentCoreExternDescriptor(
        kind: WasmComponentCoreSortKind.global,
      );
    case 0x04:
      _readCoreTagType(reader);
      return const WasmComponentCoreExternDescriptor(
        kind: WasmComponentCoreSortKind.tag,
      );
    default:
      throw FormatException(
        'Unsupported Wasm component core extern descriptor: 0x${kind.toRadixString(16)}.',
      );
  }
}

void _readCoreTableType(ByteReader reader) {
  _readCoreReferenceType(reader);
  _readCoreLimits(reader);
}

WasmLimits _readCoreMemoryType(ByteReader reader) => _readCoreLimits(reader);

void _readCoreGlobalType(ByteReader reader) {
  _readCoreValueType(reader);
  final mutability = reader.readByte();
  if (mutability != 0x00 && mutability != 0x01) {
    throw FormatException(
      'Unsupported Wasm component core global mutability: 0x${mutability.toRadixString(16)}.',
    );
  }
}

void _readCoreTagType(ByteReader reader) {
  final attribute = reader.readByte();
  if (attribute != 0x00) {
    throw FormatException(
      'Unsupported Wasm component core tag attribute: 0x${attribute.toRadixString(16)}.',
    );
  }
  reader.readVarUint32();
}

WasmLimits _readCoreLimits(ByteReader reader) {
  final flags = reader.readByte();
  if ((flags & ~0x0f) != 0) {
    throw FormatException(
      'Unsupported Wasm component core limits flags: 0x${flags.toRadixString(16)}.',
    );
  }
  final hasMax = (flags & 0x01) != 0;
  final shared = (flags & 0x02) != 0;
  final memory64 = (flags & 0x04) != 0;
  final hasPageSize = (flags & 0x08) != 0;
  final min = memory64 ? reader.readVarUint64() : reader.readVarUint32();
  final max = hasMax
      ? (memory64 ? reader.readVarUint64() : reader.readVarUint32())
      : null;
  return WasmLimits(
    min: min,
    max: max,
    shared: shared,
    memory64: memory64,
    pageSizeLog2: hasPageSize ? reader.readVarUint32() : 16,
  );
}

void _readCoreValueType(ByteReader reader) {
  _readCoreValueTypeWithLead(reader, reader.readByte());
}

void _readCoreValueTypeWithLead(ByteReader reader, int lead) {
  switch (lead) {
    case 0x7f:
    case 0x7e:
    case 0x7d:
    case 0x7c:
    case 0x7b:
      return;
    case 0x63:
    case 0x64:
    case 0x62:
    case 0x61:
      _readCoreHeapType(reader);
      return;
    default:
      if (_isCoreLegacyHeapType(lead)) {
        return;
      }
      if (lead <= 0x60 || lead >= 0x80) {
        _readSignedLebContinuation(reader, lead);
        return;
      }
      throw FormatException(
        'Unsupported Wasm component core value type: 0x${lead.toRadixString(16)}.',
      );
  }
}

void _readCoreReferenceType(ByteReader reader) {
  final lead = reader.readByte();
  if (_isCoreLegacyHeapType(lead)) {
    return;
  }
  if (lead == 0x63 || lead == 0x64 || lead == 0x62 || lead == 0x61) {
    _readCoreHeapType(reader);
    return;
  }
  if (lead <= 0x60 || lead >= 0x80) {
    _readSignedLebContinuation(reader, lead);
    return;
  }
  throw FormatException(
    'Unsupported Wasm component core reference type: 0x${lead.toRadixString(16)}.',
  );
}

void _readCoreHeapType(ByteReader reader) {
  var lead = reader.readByte();
  if (lead == 0x62 || lead == 0x61) {
    lead = reader.readByte();
  }
  if (_isCoreLegacyHeapType(lead)) {
    return;
  }
  _readSignedLebContinuation(reader, lead);
}

bool _isCoreLegacyHeapType(int code) {
  return switch (code & 0xff) {
    0x65 ||
    0x66 ||
    0x67 ||
    0x68 ||
    0x69 ||
    0x6a ||
    0x6b ||
    0x6c ||
    0x6d ||
    0x6e ||
    0x6f ||
    0x70 ||
    0x71 ||
    0x72 ||
    0x73 ||
    0x74 ||
    0x75 => true,
    _ => false,
  };
}

bool _isSupportedResourceRepresentationTypeCode(int? code) {
  return code == 0x7f;
}

String _formatNullableByte(int? value) =>
    value == null ? 'null' : '0x${value.toRadixString(16)}';

void _readSignedLebContinuation(ByteReader reader, int firstByte) {
  var byte = firstByte;
  var count = 1;
  while ((byte & 0x80) != 0) {
    if (count >= 5) {
      throw const FormatException('Invalid signed LEB encoding.');
    }
    byte = reader.readByte();
    count++;
  }
}

List<WasmComponentCanonicalDefinition> _decodeCanonicalDefinitions(
  Uint8List payload,
) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final definitions = <WasmComponentCanonicalDefinition>[];
  for (var i = 0; i < count; i++) {
    definitions.add(_readCanonicalDefinition(reader));
  }
  reader.expectEof();
  return definitions;
}

WasmComponentCanonicalDefinition _readCanonicalDefinition(ByteReader reader) {
  final opcode = reader.readByte();
  switch (opcode) {
    case 0x00:
      _expectCanonicalFunctionSort(reader);
      final coreFunctionIndex = reader.readVarUint32();
      final options = _readCanonicalOptions(reader);
      return WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.lift,
        coreFunctionIndex: coreFunctionIndex,
        options: options,
        typeIndex: reader.readVarUint32(),
        isAsync: _canonicalOptionsUseAsync(options),
      );
    case 0x01:
      _expectCanonicalFunctionSort(reader);
      final functionIndex = reader.readVarUint32();
      final options = _readCanonicalOptions(reader);
      return WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.lower,
        functionIndex: functionIndex,
        options: options,
        isAsync: _canonicalOptionsUseAsync(options),
      );
    case 0x02:
      return _readCanonicalTypeIndex(
        reader,
        WasmComponentCanonicalKind.resourceNew,
      );
    case 0x03:
      return _readCanonicalTypeIndex(
        reader,
        WasmComponentCanonicalKind.resourceDrop,
      );
    case 0x04:
      return _readCanonicalTypeIndex(
        reader,
        WasmComponentCanonicalKind.resourceRep,
      );
    case 0x24:
      return const WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.backpressureInc,
      );
    case 0x25:
      return const WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.backpressureDec,
      );
    case 0x09:
      return WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.taskReturn,
        result: _readCanonicalResult(reader),
        options: _readCanonicalOptions(reader),
      );
    case 0x05:
      return const WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.taskCancel,
      );
    case 0x0a:
      return _readContextCanonical(
        reader,
        WasmComponentCanonicalKind.contextGet,
      );
    case 0x0b:
      return _readContextCanonical(
        reader,
        WasmComponentCanonicalKind.contextSet,
      );
    case 0x0c:
      return _readCancellableCanonical(
        reader,
        WasmComponentCanonicalKind.threadYield,
      );
    case 0x06:
      return _readAsyncCanonical(
        reader,
        WasmComponentCanonicalKind.subtaskCancel,
      );
    case 0x0d:
      return const WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.subtaskDrop,
      );
    case 0x0e:
      return _readCanonicalTypeIndex(
        reader,
        WasmComponentCanonicalKind.streamNew,
      );
    case 0x0f:
      return _readTypedOptionsCanonical(
        reader,
        WasmComponentCanonicalKind.streamRead,
      );
    case 0x10:
      return _readTypedOptionsCanonical(
        reader,
        WasmComponentCanonicalKind.streamWrite,
      );
    case 0x11:
      return _readTypedAsyncCanonical(
        reader,
        WasmComponentCanonicalKind.streamCancelRead,
      );
    case 0x12:
      return _readTypedAsyncCanonical(
        reader,
        WasmComponentCanonicalKind.streamCancelWrite,
      );
    case 0x13:
      return _readCanonicalTypeIndex(
        reader,
        WasmComponentCanonicalKind.streamDropReadable,
      );
    case 0x14:
      return _readCanonicalTypeIndex(
        reader,
        WasmComponentCanonicalKind.streamDropWritable,
      );
    case 0x15:
      return _readCanonicalTypeIndex(
        reader,
        WasmComponentCanonicalKind.futureNew,
      );
    case 0x16:
      return _readTypedOptionsCanonical(
        reader,
        WasmComponentCanonicalKind.futureRead,
      );
    case 0x17:
      return _readTypedOptionsCanonical(
        reader,
        WasmComponentCanonicalKind.futureWrite,
      );
    case 0x18:
      return _readTypedAsyncCanonical(
        reader,
        WasmComponentCanonicalKind.futureCancelRead,
      );
    case 0x19:
      return _readTypedAsyncCanonical(
        reader,
        WasmComponentCanonicalKind.futureCancelWrite,
      );
    case 0x1a:
      return _readCanonicalTypeIndex(
        reader,
        WasmComponentCanonicalKind.futureDropReadable,
      );
    case 0x1b:
      return _readCanonicalTypeIndex(
        reader,
        WasmComponentCanonicalKind.futureDropWritable,
      );
    case 0x1c:
      return WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.errorContextNew,
        options: _readCanonicalOptions(reader),
      );
    case 0x1d:
      return WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.errorContextDebugMessage,
        options: _readCanonicalOptions(reader),
      );
    case 0x1e:
      return const WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.errorContextDrop,
      );
    case 0x1f:
      return const WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.waitableSetNew,
      );
    case 0x20:
      return _readCancellableMemoryCanonical(
        reader,
        WasmComponentCanonicalKind.waitableSetWait,
      );
    case 0x21:
      return _readCancellableMemoryCanonical(
        reader,
        WasmComponentCanonicalKind.waitableSetPoll,
      );
    case 0x22:
      return const WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.waitableSetDrop,
      );
    case 0x23:
      return const WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.waitableJoin,
      );
    case 0x26:
      return const WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.threadIndex,
      );
    case 0x27:
      return WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.threadNewIndirect,
        typeIndex: reader.readVarUint32(),
        tableIndex: reader.readVarUint32(),
      );
    case 0x28:
      return const WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.threadResumeLater,
      );
    case 0x29:
      return _readCancellableCanonical(
        reader,
        WasmComponentCanonicalKind.threadSuspend,
      );
    case 0x2a:
      return _readCancellableCanonical(
        reader,
        WasmComponentCanonicalKind.threadSuspendThenResume,
      );
    case 0x2b:
      return _readCancellableCanonical(
        reader,
        WasmComponentCanonicalKind.threadYieldThenResume,
      );
    case 0x2c:
      return _readCancellableCanonical(
        reader,
        WasmComponentCanonicalKind.threadSuspendThenPromote,
      );
    case 0x2d:
      return _readCancellableCanonical(
        reader,
        WasmComponentCanonicalKind.threadYieldThenPromote,
      );
    case 0x40:
      return WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.threadSpawnRef,
        isShared: _readCanonicalFlag(reader, 'shared'),
        typeIndex: reader.readVarUint32(),
      );
    case 0x41:
      return WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.threadSpawnIndirect,
        isShared: _readCanonicalFlag(reader, 'shared'),
        typeIndex: reader.readVarUint32(),
        tableIndex: reader.readVarUint32(),
      );
    case 0x42:
      return WasmComponentCanonicalDefinition(
        kind: WasmComponentCanonicalKind.threadAvailableParallelism,
        isShared: _readCanonicalFlag(reader, 'shared'),
      );
    default:
      throw FormatException(
        'Unsupported Wasm component canonical definition: 0x${opcode.toRadixString(16)}.',
      );
  }
}

WasmComponentCanonicalDefinition _readCanonicalTypeIndex(
  ByteReader reader,
  WasmComponentCanonicalKind kind,
) {
  return WasmComponentCanonicalDefinition(
    kind: kind,
    typeIndex: reader.readVarUint32(),
  );
}

WasmComponentCanonicalDefinition _readTypedOptionsCanonical(
  ByteReader reader,
  WasmComponentCanonicalKind kind,
) {
  final typeIndex = reader.readVarUint32();
  final options = _readCanonicalOptions(reader);
  return WasmComponentCanonicalDefinition(
    kind: kind,
    typeIndex: typeIndex,
    options: options,
    isAsync: _canonicalOptionsUseAsync(options),
  );
}

bool _canonicalOptionsUseAsync(List<WasmComponentCanonicalOption> options) =>
    options.any(
      (option) => option.kind == WasmComponentCanonicalOptionKind.async,
    );

WasmComponentCanonicalDefinition _readTypedAsyncCanonical(
  ByteReader reader,
  WasmComponentCanonicalKind kind,
) {
  return WasmComponentCanonicalDefinition(
    kind: kind,
    typeIndex: reader.readVarUint32(),
    isAsync: _readCanonicalFlag(reader, 'async'),
  );
}

WasmComponentCanonicalDefinition _readContextCanonical(
  ByteReader reader,
  WasmComponentCanonicalKind kind,
) {
  final valueType = reader.readByte();
  if (valueType != 0x7f) {
    throw FormatException(
      'Unsupported Wasm component canonical context value type: 0x${valueType.toRadixString(16)}.',
    );
  }
  return WasmComponentCanonicalDefinition(
    kind: kind,
    contextIndex: reader.readVarUint32(),
  );
}

WasmComponentCanonicalDefinition _readAsyncCanonical(
  ByteReader reader,
  WasmComponentCanonicalKind kind,
) {
  return WasmComponentCanonicalDefinition(
    kind: kind,
    isAsync: _readCanonicalFlag(reader, 'async'),
  );
}

WasmComponentCanonicalDefinition _readCancellableCanonical(
  ByteReader reader,
  WasmComponentCanonicalKind kind,
) {
  return WasmComponentCanonicalDefinition(
    kind: kind,
    isCancellable: _readCanonicalFlag(reader, 'cancel'),
  );
}

WasmComponentCanonicalDefinition _readCancellableMemoryCanonical(
  ByteReader reader,
  WasmComponentCanonicalKind kind,
) {
  return WasmComponentCanonicalDefinition(
    kind: kind,
    isCancellable: _readCanonicalFlag(reader, 'cancel'),
    memoryIndex: reader.readVarUint32(),
  );
}

void _expectCanonicalFunctionSort(ByteReader reader) {
  final sort = reader.readByte();
  if (sort != 0x00) {
    throw FormatException(
      'Unsupported Wasm component canonical function sort: 0x${sort.toRadixString(16)}.',
    );
  }
}

List<WasmComponentCanonicalOption> _readCanonicalOptions(ByteReader reader) {
  final count = reader.readVarUint32();
  final options = <WasmComponentCanonicalOption>[];
  for (var i = 0; i < count; i++) {
    options.add(_readCanonicalOption(reader));
  }
  return List.unmodifiable(options);
}

WasmComponentCanonicalOption _readCanonicalOption(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      return const WasmComponentCanonicalOption(
        kind: WasmComponentCanonicalOptionKind.stringEncodingUtf8,
      );
    case 0x01:
      return const WasmComponentCanonicalOption(
        kind: WasmComponentCanonicalOptionKind.stringEncodingUtf16,
      );
    case 0x02:
      return const WasmComponentCanonicalOption(
        kind: WasmComponentCanonicalOptionKind.stringEncodingLatin1Utf16,
      );
    case 0x03:
      return WasmComponentCanonicalOption(
        kind: WasmComponentCanonicalOptionKind.memory,
        index: reader.readVarUint32(),
      );
    case 0x04:
      return WasmComponentCanonicalOption(
        kind: WasmComponentCanonicalOptionKind.realloc,
        index: reader.readVarUint32(),
      );
    case 0x05:
      return WasmComponentCanonicalOption(
        kind: WasmComponentCanonicalOptionKind.postReturn,
        index: reader.readVarUint32(),
      );
    case 0x06:
      return const WasmComponentCanonicalOption(
        kind: WasmComponentCanonicalOptionKind.async,
      );
    case 0x07:
      return WasmComponentCanonicalOption(
        kind: WasmComponentCanonicalOptionKind.callback,
        index: reader.readVarUint32(),
      );
    default:
      throw FormatException(
        'Unsupported Wasm component canonical option: 0x${kind.toRadixString(16)}.',
      );
  }
}

WasmComponentCanonicalResult _readCanonicalResult(ByteReader reader) {
  final tag = reader.readByte();
  switch (tag) {
    case 0x00:
      return WasmComponentCanonicalResult.value(
        _readComponentValueType(reader),
      );
    case 0x01:
      final empty = reader.readByte();
      if (empty != 0x00) {
        throw FormatException(
          'Unsupported Wasm component empty result list payload: 0x${empty.toRadixString(16)}.',
        );
      }
      return const WasmComponentCanonicalResult.none();
    default:
      throw FormatException(
        'Unsupported Wasm component result list tag: 0x${tag.toRadixString(16)}.',
      );
  }
}

WasmComponentValueType _readComponentValueType(ByteReader reader) {
  final offset = reader.offset;
  final lead = reader.readByte();
  final primitive = _primitiveValueTypeForByte(lead);
  if (primitive != null) {
    return WasmComponentValueType.primitive(primitive);
  }
  reader.offset = offset;
  return WasmComponentValueType.typeIndex(reader.readVarUint32());
}

WasmComponentPrimitiveValueType? _primitiveValueTypeForByte(int byte) {
  return switch (byte) {
    0x7f => WasmComponentPrimitiveValueType.boolean,
    0x7e => WasmComponentPrimitiveValueType.s8,
    0x7d => WasmComponentPrimitiveValueType.u8,
    0x7c => WasmComponentPrimitiveValueType.s16,
    0x7b => WasmComponentPrimitiveValueType.u16,
    0x7a => WasmComponentPrimitiveValueType.s32,
    0x79 => WasmComponentPrimitiveValueType.u32,
    0x78 => WasmComponentPrimitiveValueType.s64,
    0x77 => WasmComponentPrimitiveValueType.u64,
    0x76 => WasmComponentPrimitiveValueType.f32,
    0x75 => WasmComponentPrimitiveValueType.f64,
    0x74 => WasmComponentPrimitiveValueType.char,
    0x73 => WasmComponentPrimitiveValueType.string,
    0x64 => WasmComponentPrimitiveValueType.errorContext,
    _ => null,
  };
}

bool _readCanonicalFlag(ByteReader reader, String context) {
  final flag = reader.readByte();
  switch (flag) {
    case 0x00:
      return false;
    case 0x01:
      return true;
    default:
      throw FormatException(
        'Unsupported Wasm component canonical $context flag: 0x${flag.toRadixString(16)}.',
      );
  }
}

WasmComponentAlias _readAlias(ByteReader reader) {
  return WasmComponentAlias(
    sort: _readSort(reader),
    target: _readAliasTarget(reader),
  );
}

WasmComponentAliasTarget _readAliasTarget(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      return WasmComponentAliasTarget.export(
        instanceIndex: reader.readVarUint32(),
        name: reader.readName(),
      );
    case 0x01:
      return WasmComponentAliasTarget.coreExport(
        coreInstanceIndex: reader.readVarUint32(),
        name: reader.readName(),
      );
    case 0x02:
      return WasmComponentAliasTarget.outer(
        componentDepth: reader.readVarUint32(),
        index: reader.readVarUint32(),
      );
    default:
      throw FormatException(
        'Unsupported Wasm component alias target: 0x${kind.toRadixString(16)}.',
      );
  }
}

WasmComponentInstance _readInstance(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      final componentIndex = reader.readVarUint32();
      final argumentCount = reader.readVarUint32();
      final arguments = <WasmComponentInstantiationArgument>[];
      for (var i = 0; i < argumentCount; i++) {
        arguments.add(_readInstantiationArgument(reader));
      }
      return WasmComponentInstance.instantiate(
        componentIndex: componentIndex,
        arguments: List.unmodifiable(arguments),
      );
    case 0x01:
      final exportCount = reader.readVarUint32();
      final exports = <WasmComponentInlineExport>[];
      for (var i = 0; i < exportCount; i++) {
        exports.add(_readInlineExport(reader));
      }
      return WasmComponentInstance.inlineExports(
        exports: List.unmodifiable(exports),
      );
    default:
      throw FormatException(
        'Unsupported Wasm component instance expression: 0x${kind.toRadixString(16)}.',
      );
  }
}

WasmComponentInstantiationArgument _readInstantiationArgument(
  ByteReader reader,
) {
  return WasmComponentInstantiationArgument(
    name: reader.readName(),
    sort: _readSortIndex(reader),
  );
}

WasmComponentInlineExport _readInlineExport(ByteReader reader) {
  return _readExternWithName(
    reader,
    'inline export',
    (name, versionSuffix, implementsInterface, externalId) =>
        WasmComponentInlineExport(
          name: name,
          versionSuffix: versionSuffix,
          implementsInterface: implementsInterface,
          externalId: externalId,
          sort: _readSortIndex(reader),
        ),
  );
}

T _readExternWithName<T>(
  ByteReader reader,
  String context,
  T Function(
    String name,
    String? versionSuffix,
    String? implementsInterface,
    String? externalId,
  )
  readRemainder,
) {
  final tag = reader.readByte();
  if (tag == 0x00 || tag == 0x01) {
    return readRemainder(reader.readName(), null, null, null);
  }
  if (tag != 0x02) {
    throw FormatException(
      'Unsupported Wasm component $context name tag: 0x${tag.toRadixString(16)}.',
    );
  }
  final name = reader.readName();
  final attributeCount = reader.readVarUint32();
  var seen = 0;
  String? versionSuffix;
  String? implementsInterface;
  String? externalId;
  for (var i = 0; i < attributeCount; i++) {
    final kind = reader.readByte();
    if (kind > 0x02) {
      throw FormatException(
        'Unsupported Wasm component name attribute: 0x${kind.toRadixString(16)}.',
      );
    }
    final bit = 1 << kind;
    if ((seen & bit) != 0) {
      throw FormatException(
        'Duplicate Wasm component name attribute: 0x${kind.toRadixString(16)}.',
      );
    }
    seen |= bit;
    final value = reader.readName();
    switch (kind) {
      case 0x00:
        implementsInterface = value;
      case 0x01:
        versionSuffix = value;
      case 0x02:
        externalId = value;
    }
  }
  return readRemainder(name, versionSuffix, implementsInterface, externalId);
}

WasmComponentSortIndex _readSortIndex(ByteReader reader) {
  final sort = _readSort(reader);
  return WasmComponentSortIndex(
    kind: sort.kind,
    coreKind: sort.coreKind,
    index: reader.readVarUint32(),
  );
}

WasmComponentCoreSortIndex _readCoreSortIndex(ByteReader reader) {
  return WasmComponentCoreSortIndex(
    kind: _readCoreSortKind(reader),
    index: reader.readVarUint32(),
  );
}

WasmComponentSort _readSort(ByteReader reader) {
  final sort = reader.readByte();
  switch (sort) {
    case 0x00:
      return WasmComponentSort(
        kind: WasmComponentSortKind.core,
        coreKind: _readCoreSortKind(reader),
      );
    case 0x01:
      return const WasmComponentSort(kind: WasmComponentSortKind.function);
    case 0x02:
      return const WasmComponentSort(kind: WasmComponentSortKind.value);
    case 0x03:
      return const WasmComponentSort(kind: WasmComponentSortKind.componentType);
    case 0x04:
      return const WasmComponentSort(kind: WasmComponentSortKind.component);
    case 0x05:
      return const WasmComponentSort(kind: WasmComponentSortKind.instance);
    default:
      throw FormatException(
        'Unsupported Wasm component sort: 0x${sort.toRadixString(16)}.',
      );
  }
}

WasmComponentCoreSortKind _readCoreSortKind(ByteReader reader) {
  final sort = reader.readByte();
  switch (sort) {
    case 0x00:
      return WasmComponentCoreSortKind.function;
    case 0x01:
      return WasmComponentCoreSortKind.table;
    case 0x02:
      return WasmComponentCoreSortKind.memory;
    case 0x03:
      return WasmComponentCoreSortKind.global;
    case 0x04:
      return WasmComponentCoreSortKind.tag;
    case 0x10:
      return WasmComponentCoreSortKind.type;
    case 0x11:
      return WasmComponentCoreSortKind.module;
    case 0x12:
      return WasmComponentCoreSortKind.instance;
    default:
      throw FormatException(
        'Unsupported Wasm component core sort: 0x${sort.toRadixString(16)}.',
      );
  }
}

WasmComponentExternDescriptor? _readOptionalExternDescriptor(
  ByteReader reader,
) {
  final present = reader.readByte();
  switch (present) {
    case 0x00:
      return null;
    case 0x01:
      return _readExternDescriptor(reader);
    default:
      throw FormatException(
        'Unsupported Wasm component optional extern descriptor tag: 0x${present.toRadixString(16)}.',
      );
  }
}

WasmComponentExternDescriptor _readExternDescriptor(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      final coreKind = _readCoreSortKind(reader);
      if (coreKind != WasmComponentCoreSortKind.module) {
        throw FormatException(
          'Unsupported Wasm component core extern descriptor kind: $coreKind.',
        );
      }
      return WasmComponentExternDescriptor(
        kind: WasmComponentExternKind.coreModule,
        coreKind: coreKind,
        typeIndex: reader.readVarUint32(),
      );
    case 0x01:
      return WasmComponentExternDescriptor(
        kind: WasmComponentExternKind.function,
        typeIndex: reader.readVarUint32(),
      );
    case 0x02:
      return _readValueExternDescriptor(reader);
    case 0x03:
      return _readTypeExternDescriptor(reader);
    case 0x04:
      return WasmComponentExternDescriptor(
        kind: WasmComponentExternKind.component,
        typeIndex: reader.readVarUint32(),
      );
    case 0x05:
      return WasmComponentExternDescriptor(
        kind: WasmComponentExternKind.instance,
        typeIndex: reader.readVarUint32(),
      );
    default:
      throw FormatException(
        'Unsupported Wasm component extern descriptor: 0x${kind.toRadixString(16)}.',
      );
  }
}

WasmComponentExternDescriptor _readValueExternDescriptor(ByteReader reader) {
  final boundOffset = reader.offset;
  final bound = reader.readByte();
  switch (bound) {
    case 0x00:
      return WasmComponentExternDescriptor(
        kind: WasmComponentExternKind.value,
        boundKind: WasmComponentExternBoundKind.equality,
        valueIndex: reader.readVarUint32(),
      );
    case 0x01:
      final valueType = _readComponentValueType(reader);
      return WasmComponentExternDescriptor(
        kind: WasmComponentExternKind.value,
        boundKind: WasmComponentExternBoundKind.valueType,
        valueType: valueType,
        valueTypeCode: _valueTypeCode(valueType),
      );
    default:
      reader.offset = boundOffset;
      final valueType = _readComponentValueType(reader);
      return WasmComponentExternDescriptor(
        kind: WasmComponentExternKind.value,
        boundKind: WasmComponentExternBoundKind.valueType,
        valueType: valueType,
        valueTypeCode: _valueTypeCode(valueType),
      );
  }
}

int? _valueTypeCode(WasmComponentValueType valueType) {
  final primitive = valueType.primitive;
  if (primitive == null) {
    return valueType.typeIndex;
  }
  return switch (primitive) {
    WasmComponentPrimitiveValueType.boolean => 0x7f,
    WasmComponentPrimitiveValueType.s8 => 0x7e,
    WasmComponentPrimitiveValueType.u8 => 0x7d,
    WasmComponentPrimitiveValueType.s16 => 0x7c,
    WasmComponentPrimitiveValueType.u16 => 0x7b,
    WasmComponentPrimitiveValueType.s32 => 0x7a,
    WasmComponentPrimitiveValueType.u32 => 0x79,
    WasmComponentPrimitiveValueType.s64 => 0x78,
    WasmComponentPrimitiveValueType.u64 => 0x77,
    WasmComponentPrimitiveValueType.f32 => 0x76,
    WasmComponentPrimitiveValueType.f64 => 0x75,
    WasmComponentPrimitiveValueType.char => 0x74,
    WasmComponentPrimitiveValueType.string => 0x73,
    WasmComponentPrimitiveValueType.errorContext => 0x64,
  };
}

WasmComponentExternDescriptor _readTypeExternDescriptor(ByteReader reader) {
  final bound = reader.readByte();
  switch (bound) {
    case 0x00:
      return WasmComponentExternDescriptor(
        kind: WasmComponentExternKind.componentType,
        boundKind: WasmComponentExternBoundKind.equality,
        typeIndex: reader.readVarUint32(),
      );
    case 0x01:
      return const WasmComponentExternDescriptor(
        kind: WasmComponentExternKind.componentType,
        boundKind: WasmComponentExternBoundKind.subtypeResource,
      );
    default:
      throw FormatException(
        'Unsupported Wasm component type bound: 0x${bound.toRadixString(16)}.',
      );
  }
}
