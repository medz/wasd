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

part 'core_linking.dart';
part 'layout.dart';
part 'names.dart';
part 'type_relation.dart';
part 'visibility.dart';

final class ComponentSection {
  const ComponentSection({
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

enum ComponentCoreSortKind {
  function,
  table,
  memory,
  global,
  tag,
  type,
  module,
  instance,
}

enum ComponentSortKind {
  core,
  function,
  value,
  componentType,
  component,
  instance,
}

enum ComponentExternKind {
  coreModule,
  function,
  value,
  componentType,
  component,
  instance,
}

enum ComponentExternBoundKind { none, equality, subtypeResource, valueType }

final class ComponentSortIndex {
  const ComponentSortIndex({
    required this.kind,
    required this.index,
    this.coreKind,
  });

  final ComponentSortKind kind;
  final int index;
  final ComponentCoreSortKind? coreKind;
}

final class ComponentSort {
  const ComponentSort({required this.kind, this.coreKind});

  final ComponentSortKind kind;
  final ComponentCoreSortKind? coreKind;
}

final class ComponentCoreSortIndex {
  const ComponentCoreSortIndex({required this.kind, required this.index});

  final ComponentCoreSortKind kind;
  final int index;
}

final class ComponentExternDescriptor {
  const ComponentExternDescriptor({
    required this.kind,
    this.boundKind = ComponentExternBoundKind.none,
    this.coreKind,
    this.typeIndex,
    this.valueIndex,
    this.valueType,
    this.valueTypeCode,
  });

  final ComponentExternKind kind;
  final ComponentExternBoundKind boundKind;
  final ComponentCoreSortKind? coreKind;
  final int? typeIndex;
  final int? valueIndex;
  final ComponentValueType? valueType;
  final int? valueTypeCode;
}

final class ComponentImport {
  const ComponentImport({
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
  final ComponentExternDescriptor descriptor;
}

final class ComponentExport {
  const ComponentExport({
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
  final ComponentSortIndex sort;
  final ComponentExternDescriptor? descriptor;
}

enum ComponentInstanceKind { instantiate, inlineExports }

final class ComponentInstance {
  const ComponentInstance.instantiate({
    required this.componentIndex,
    required this.arguments,
  }) : kind = ComponentInstanceKind.instantiate,
       exports = const <ComponentInlineExport>[];

  const ComponentInstance.inlineExports({required this.exports})
    : kind = ComponentInstanceKind.inlineExports,
      componentIndex = null,
      arguments = const <ComponentInstantiationArgument>[];

  final ComponentInstanceKind kind;
  final int? componentIndex;
  final List<ComponentInstantiationArgument> arguments;
  final List<ComponentInlineExport> exports;
}

final class ComponentInstantiationArgument {
  const ComponentInstantiationArgument({
    required this.name,
    required this.sort,
  });

  final String name;
  final ComponentSortIndex sort;
}

final class ComponentInlineExport {
  const ComponentInlineExport({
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
  final ComponentSortIndex sort;
}

enum ComponentCoreInstanceKind { instantiate, inlineExports }

final class ComponentCoreInstance {
  const ComponentCoreInstance.instantiate({
    required this.moduleIndex,
    required this.arguments,
  }) : kind = ComponentCoreInstanceKind.instantiate,
       exports = const <ComponentCoreInlineExport>[];

  const ComponentCoreInstance.inlineExports({required this.exports})
    : kind = ComponentCoreInstanceKind.inlineExports,
      moduleIndex = null,
      arguments = const <ComponentCoreInstantiationArgument>[];

  final ComponentCoreInstanceKind kind;
  final int? moduleIndex;
  final List<ComponentCoreInstantiationArgument> arguments;
  final List<ComponentCoreInlineExport> exports;
}

final class ComponentCoreInstantiationArgument {
  const ComponentCoreInstantiationArgument({
    required this.name,
    required this.instanceIndex,
  });

  final String name;
  final int instanceIndex;
}

final class ComponentCoreInlineExport {
  const ComponentCoreInlineExport({required this.name, required this.sort});

  final String name;
  final ComponentCoreSortIndex sort;
}

enum ComponentAliasTargetKind { export, coreExport, outer }

final class ComponentAlias {
  const ComponentAlias({required this.sort, required this.target});

  final ComponentSort sort;
  final ComponentAliasTarget target;
}

final class ComponentAliasTarget {
  const ComponentAliasTarget.export({
    required this.instanceIndex,
    required this.name,
  }) : kind = ComponentAliasTargetKind.export,
       coreInstanceIndex = null,
       componentDepth = null,
       index = null;

  const ComponentAliasTarget.coreExport({
    required this.coreInstanceIndex,
    required this.name,
  }) : kind = ComponentAliasTargetKind.coreExport,
       instanceIndex = null,
       componentDepth = null,
       index = null;

  const ComponentAliasTarget.outer({
    required this.componentDepth,
    required this.index,
  }) : kind = ComponentAliasTargetKind.outer,
       instanceIndex = null,
       coreInstanceIndex = null,
       name = null;

  final ComponentAliasTargetKind kind;
  final int? instanceIndex;
  final int? coreInstanceIndex;
  final String? name;
  final int? componentDepth;
  final int? index;
}

final class ComponentStart {
  const ComponentStart({
    required this.functionIndex,
    required this.arguments,
    required this.resultCount,
  });

  final int functionIndex;
  final List<int> arguments;
  final int resultCount;
}

enum ComponentPrimitiveValueType {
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

enum ComponentValueTypeKind { primitive, typeIndex }

final class ComponentValueType {
  const ComponentValueType.primitive(this.primitive)
    : kind = ComponentValueTypeKind.primitive,
      typeIndex = null;

  const ComponentValueType.typeIndex(this.typeIndex)
    : kind = ComponentValueTypeKind.typeIndex,
      primitive = null;

  final ComponentValueTypeKind kind;
  final ComponentPrimitiveValueType? primitive;
  final int? typeIndex;
}

final class ComponentCanonicalResult {
  const ComponentCanonicalResult.none() : valueType = null;

  const ComponentCanonicalResult.value(this.valueType);

  final ComponentValueType? valueType;
}

enum ComponentCanonicalOptionKind {
  stringEncodingUtf8,
  stringEncodingUtf16,
  stringEncodingLatin1Utf16,
  memory,
  realloc,
  postReturn,
  async,
  callback,
}

final class ComponentCanonicalOption {
  const ComponentCanonicalOption({required this.kind, this.index});

  final ComponentCanonicalOptionKind kind;
  final int? index;
}

enum ComponentCanonicalKind {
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
  streamForward,
  futureForward,
}

final class ComponentCanonicalDefinition {
  const ComponentCanonicalDefinition({
    required this.kind,
    this.coreFunctionIndex,
    this.functionIndex,
    this.typeIndex,
    this.tableIndex,
    this.memoryIndex,
    this.contextIndex,
    this.options = const <ComponentCanonicalOption>[],
    this.result,
    this.isAsync = false,
    this.isCancellable = false,
    this.isShared = false,
  });

  final ComponentCanonicalKind kind;
  final int? coreFunctionIndex;
  final int? functionIndex;
  final int? typeIndex;
  final int? tableIndex;
  final int? memoryIndex;
  final int? contextIndex;
  final List<ComponentCanonicalOption> options;
  final ComponentCanonicalResult? result;
  final bool isAsync;
  final bool isCancellable;
  final bool isShared;
}

enum ComponentTypeKind { definedValue, function, component, instance, resource }

final class ComponentTypeDefinition {
  const ComponentTypeDefinition({
    required this.kind,
    this.definedValue,
    this.function,
    this.component,
    this.instance,
    this.resource,
  });

  final ComponentTypeKind kind;
  final ComponentDefinedValueType? definedValue;
  final ComponentFunctionType? function;
  final ComponentSignature? component;
  final ComponentInstanceType? instance;
  final ComponentResourceDefinition? resource;
}

enum ComponentDefinedValueTypeKind {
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

final class ComponentDefinedValueType {
  const ComponentDefinedValueType({
    required this.kind,
    this.primitive,
    this.fields = const <ComponentLabeledValueType>[],
    this.cases = const <ComponentVariantCase>[],
    this.elementType,
    this.keyType,
    this.valueType,
    this.fixedLength,
    this.types = const <ComponentValueType>[],
    this.labels = const <String>[],
    this.okType,
    this.errorType,
    this.typeIndex,
  });

  final ComponentDefinedValueTypeKind kind;
  final ComponentPrimitiveValueType? primitive;
  final List<ComponentLabeledValueType> fields;
  final List<ComponentVariantCase> cases;
  final ComponentValueType? elementType;
  final ComponentValueType? keyType;
  final ComponentValueType? valueType;
  final int? fixedLength;
  final List<ComponentValueType> types;
  final List<String> labels;
  final ComponentValueType? okType;
  final ComponentValueType? errorType;
  final int? typeIndex;
}

final class ComponentLabeledValueType {
  const ComponentLabeledValueType({required this.label, required this.type});

  final String label;
  final ComponentValueType type;
}

final class ComponentVariantCase {
  const ComponentVariantCase({required this.label, this.type});

  final String label;
  final ComponentValueType? type;
}

final class ComponentFunctionType {
  const ComponentFunctionType({
    required this.params,
    this.result,
    this.isAsync = false,
  });

  final List<ComponentLabeledValueType> params;
  final ComponentValueType? result;
  final bool isAsync;
}

final class ComponentSignature {
  const ComponentSignature({required this.declarations});

  final List<ComponentTypeDeclaration> declarations;
}

final class ComponentInstanceType {
  const ComponentInstanceType({required this.declarations});

  final List<ComponentTypeDeclaration> declarations;
}

final class ComponentResourceDefinition {
  const ComponentResourceDefinition({
    required this.representationTypeCode,
    this.destructorFunctionIndex,
    this.callbackFunctionIndex,
    this.isAsync = false,
    this.isAbstract = false,
  });

  const ComponentResourceDefinition.abstract()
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

ComponentTypeDefinition _newAbstractResourceTypeDefinition() =>
    ComponentTypeDefinition(
      kind: ComponentTypeKind.resource,
      resource: const ComponentResourceDefinition.abstract(),
    );

enum ComponentTypeDeclarationKind { coreType, type, alias, import, export }

final class ComponentTypeDeclaration {
  const ComponentTypeDeclaration({
    required this.kind,
    this.coreType,
    this.type,
    this.alias,
    this.import,
    this.export,
  });

  final ComponentTypeDeclarationKind kind;
  final ComponentCoreType? coreType;
  final ComponentTypeDefinition? type;
  final ComponentAlias? alias;
  final ComponentImport? import;
  final ComponentTypeExport? export;
}

final class ComponentTypeExport {
  const ComponentTypeExport({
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
  final ComponentExternDescriptor descriptor;
}

enum ComponentCoreTypeKind {
  function,
  struct,
  array,
  recursive,
  subtype,
  module,
}

final class ComponentCoreType {
  const ComponentCoreType({
    required this.kind,
    this.types = const <ComponentCoreType>[],
    this.declarations = const <ComponentCoreTypeDeclaration>[],
    this.superTypeIndices = const <int>[],
    this.parameterTypeCodes = const <int>[],
    this.resultTypeCodes = const <int>[],
  });

  final ComponentCoreTypeKind kind;
  final List<ComponentCoreType> types;
  final List<ComponentCoreTypeDeclaration> declarations;
  final List<int> superTypeIndices;
  final List<int> parameterTypeCodes;
  final List<int> resultTypeCodes;
}

T? _entryAt<T>(List<T?> entries, int? index) =>
    index == null || index < 0 || index >= entries.length
    ? null
    : entries[index];

enum ComponentCoreTypeDeclarationKind { import, type, alias, export }

final class ComponentCoreTypeDeclaration {
  const ComponentCoreTypeDeclaration({
    required this.kind,
    this.module,
    this.name,
    this.coreType,
    this.descriptor,
    this.alias,
  });

  final ComponentCoreTypeDeclarationKind kind;
  final String? module;
  final String? name;
  final ComponentCoreType? coreType;
  final ComponentCoreExternDescriptor? descriptor;
  final ComponentAlias? alias;
}

final class ComponentCoreExternDescriptor {
  const ComponentCoreExternDescriptor({
    required this.kind,
    this.typeIndex,
    this.limits,
    this.mutable,
    this.valueTypeSignature,
  });

  final String? valueTypeSignature;
  final ComponentCoreSortKind kind;
  final int? typeIndex;
  final WasmLimits? limits;
  final bool? mutable;
}

enum ComponentValueDataKind {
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

final class ComponentValueData {
  ComponentValueData({
    required this.kind,
    required this.rawBytes,
    this.boolean,
    this.integer,
    this.floatingPoint,
    this.string,
    this.items = const <ComponentValueData>[],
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

  final ComponentValueDataKind kind;
  final Uint8List rawBytes;
  final bool? boolean;
  final Object? integer;
  final double? floatingPoint;
  final String? string;
  final List<ComponentValueData> items;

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
  final ComponentValueData? associatedValue;

  /// Nested runtime payload that cannot be represented by
  /// [ComponentValueData], such as a stream or future endpoint.
  final Object? associatedPayload;

  /// The nested payload regardless of whether it is static or runtime-only.
  Object? get payload => associatedPayload ?? associatedValue;

  final bool? isSome;
  final bool? isOk;
}

final class ComponentValueDefinition {
  const ComponentValueDefinition({
    required this.type,
    required this.payloadSize,
    required this.rawBytes,
    required this.value,
  });

  final ComponentValueType type;
  final int payloadSize;
  final Uint8List rawBytes;
  final ComponentValueData value;
}

final class ComponentValidationError {
  const ComponentValidationError({required this.path, required this.message});

  final String path;
  final String message;

  @override
  String toString() => '$path: $message';
}

enum _ComponentDefinitionEventKind {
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

enum ComponentDefinitionKind {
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

final class ComponentDefinitionEvent {
  const ComponentDefinitionEvent({required this.kind, required this.index});

  final ComponentDefinitionKind kind;
  final int index;
}

final class _ComponentDefinitionEvent {
  const _ComponentDefinitionEvent.import(this.index)
    : kind = _ComponentDefinitionEventKind.import;

  const _ComponentDefinitionEvent.export(this.index)
    : kind = _ComponentDefinitionEventKind.export;

  const _ComponentDefinitionEvent.coreType(this.index)
    : kind = _ComponentDefinitionEventKind.coreType;

  const _ComponentDefinitionEvent.coreModule(this.index)
    : kind = _ComponentDefinitionEventKind.coreModule;

  const _ComponentDefinitionEvent.coreInstance(this.index)
    : kind = _ComponentDefinitionEventKind.coreInstance;

  const _ComponentDefinitionEvent.component(this.index)
    : kind = _ComponentDefinitionEventKind.component;

  const _ComponentDefinitionEvent.instance(this.index)
    : kind = _ComponentDefinitionEventKind.instance;

  const _ComponentDefinitionEvent.typeCount(this.index)
    : kind = _ComponentDefinitionEventKind.typeCount;

  const _ComponentDefinitionEvent.type(this.index)
    : kind = _ComponentDefinitionEventKind.type;

  const _ComponentDefinitionEvent.alias(this.index)
    : kind = _ComponentDefinitionEventKind.alias;

  const _ComponentDefinitionEvent.canonical(this.index)
    : kind = _ComponentDefinitionEventKind.canonical;

  const _ComponentDefinitionEvent.start(this.index)
    : kind = _ComponentDefinitionEventKind.start;

  const _ComponentDefinitionEvent.value(this.index)
    : kind = _ComponentDefinitionEventKind.value;

  final _ComponentDefinitionEventKind kind;
  final int index;
}

final class _ComponentValueIndexEntry {
  _ComponentValueIndexEntry({
    required this.originPath,
    this.type,
    this.typeScope,
    this.requiresConsumption = true,
  });

  final String originPath;
  final ComponentValueType? type;
  final ComponentTypeScope? typeScope;
  bool consumed = false;
  final bool requiresConsumption;
}

final class _ComponentMaterializedIndexSpaces {
  const _ComponentMaterializedIndexSpaces({
    required this.coreTypes,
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
    required this.importedModules,
    required this.coreModules,
    required this.importedInstances,
  });

  final List<ComponentCoreType> coreTypes;
  final List<ComponentTypeDefinition> typeDefinitions;
  final ComponentTypeScope typeScope;
  final List<ComponentFunctionType?> functionTypes;
  final List<ComponentFunctionTypeContext?> functionTypeContexts;
  final List<ComponentValueType?> valueTypes;
  final List<ComponentTypeScope?> valueTypeScopes;
  final List<Component> nestedComponents;
  final List<Component?> components;
  final List<_ComponentInstanceExportMap?> instanceExports;
  final List<_ComponentSignature?> componentSignatures;
  final Map<String, ComponentTypeDefinition> importedTypes;
  final Map<String, _CoreModuleType?> importedModules;
  final List<_CoreModuleType?> coreModules;
  final Map<String, _ComponentInstanceExportMap?> importedInstances;
}

final class ComponentTypeScope {
  ComponentTypeScope._(this._definitions, [this._outerScopes = const []]);

  final List<ComponentTypeDefinitionContext> _definitions;
  final List<ComponentTypeScope> _outerScopes;
  final _instanceNames = <int>{};
  final _instanceAliases = <int, (ComponentTypeScope, int)>{};

  int get length => _definitions.length;

  ComponentTypeDefinitionContext? definitionContextAt(int? index) {
    if (index == null || index < 0 || index >= _definitions.length) {
      return null;
    }
    return _definitions[index];
  }

  ComponentTypeDefinition? definitionAt(int? index) =>
      definitionContextAt(index)?.definition;

  List<ComponentTypeDefinition> get definitions =>
      List<ComponentTypeDefinition>.unmodifiable(
        _definitions.map((context) => context.definition),
      );
}

final class ComponentTypeDefinitionContext {
  const ComponentTypeDefinitionContext({
    required this.definition,
    required this.typeScope,
  });

  final ComponentTypeDefinition definition;
  final ComponentTypeScope typeScope;

  /// Local type indexes of an instance definition, retaining outer aliases.
  ComponentTypeScope? get instanceTypeScope => definition.instance == null
      ? null
      : _componentInstanceTypeContext(
          definition.instance!,
          typeScope.definitions,
          outerTypeScope: typeScope,
        ).typeScope;
}

final class ComponentFunctionTypeContext {
  const ComponentFunctionTypeContext({
    required this.functionType,
    required this.typeDefinitions,
    this.typeScope,
  });

  final ComponentFunctionType functionType;
  final List<ComponentTypeDefinition> typeDefinitions;
  final ComponentTypeScope? typeScope;
}

final class _ComponentInstanceExportEntry {
  const _ComponentInstanceExportEntry({
    required this.sort,
    this.function,
    this.functionContext,
    this.value,
    this.valueTypeScope,
    this.typeDefinition,
    this.typeDefinitionContext,
    this.instanceExports,
    this.componentSignature,
    this.module,
    this.component,
  });

  final ComponentSortIndex sort;
  final ComponentFunctionType? function;
  final ComponentFunctionTypeContext? functionContext;
  final ComponentValueType? value;
  final ComponentTypeScope? valueTypeScope;
  final ComponentTypeDefinition? typeDefinition;
  final ComponentTypeDefinitionContext? typeDefinitionContext;
  final _ComponentInstanceExportMap? instanceExports;
  final _ComponentSignature? componentSignature;
  final _CoreModuleType? module;
  final Component? component;
}

typedef _ComponentInstanceExportMap =
    Map<String, _ComponentInstanceExportEntry>;

typedef _ComponentSignature = ({
  _ComponentInstanceExportMap imports,
  _ComponentInstanceExportMap exports,
});

final class _ComponentOuterAliasScope {
  const _ComponentOuterAliasScope({
    required this.typeDefinitions,
    required this.typeScope,
    required this.coreModules,
    required this.coreTypes,
    required this.componentCount,
    this.components = const [],
    this.componentSignatures = const [],
  });

  final List<ComponentTypeDefinition> typeDefinitions;
  final ComponentTypeScope typeScope;
  final List<_CoreModuleType?> coreModules;
  final _CoreTypeScope coreTypes;
  final int componentCount;
  final List<Component?> components;
  final List<_ComponentSignature?> componentSignatures;

  int? count(ComponentSort sort) {
    if (sort.kind == ComponentSortKind.componentType) {
      return typeDefinitions.length;
    }
    if (sort.kind == ComponentSortKind.component) {
      return componentCount;
    }
    if (sort.kind == ComponentSortKind.core &&
        sort.coreKind == ComponentCoreSortKind.module) {
      return coreModules.length;
    }
    if (sort.kind == ComponentSortKind.core &&
        sort.coreKind == ComponentCoreSortKind.type) {
      return coreTypes.types.length;
    }
    return null;
  }

  ComponentTypeDefinition? typeDefinitionAt(int? index) {
    if (index == null || index < 0 || index >= typeDefinitions.length) {
      return null;
    }
    return typeDefinitions[index];
  }
}

final class _ComponentTypeAliasScope {
  const _ComponentTypeAliasScope({
    required this.definitions,
    required this.crossesComponentBoundary,
    this.typeScope,
    this.coreTypes = const [],
  });

  final List<ComponentTypeDefinition> definitions;
  final bool crossesComponentBoundary;
  final List<ComponentCoreType> coreTypes;
  final ComponentTypeScope? typeScope;

  int get length => definitions.length;

  ComponentTypeDefinition operator [](int index) => definitions[index];
}

bool _componentTypeDefinitionNeedsFunctionIndexValidation(
  ComponentTypeDefinition type,
) {
  final resource = type.resource;
  return type.kind == ComponentTypeKind.resource &&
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
  late final _CoreModuleType moduleType = _CoreModuleType.fromModule(module);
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

extension ValidatedComponentModules on Component {
  ValidatedModule compiledCoreModule(int index) =>
      _coreDefinitions[index].compiled;
}

final class Component {
  Component._({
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
    required List<_ComponentDefinitionEvent> definitionEvents,
    List<_ComponentOuterAliasScope> outerAliasScopes = const [],
  }) : _coreDefinitions = coreDefinitions,
       _definitionEvents = definitionEvents,
       _outerAliasScopes = outerAliasScopes;

  final List<ComponentSection> sections;
  final List<ComponentImport> imports;
  final List<ComponentExport> exports;
  final List<Component> components;
  final List<_CoreDefinition> _coreDefinitions;

  /// Number of embedded Core definitions, including unvalidated modules.
  int get coreModuleCount => _coreDefinitions.length;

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

  final List<ComponentCoreType> coreTypes;
  final List<ComponentCoreInstance> coreInstances;
  final List<ComponentInstance> instances;
  final List<ComponentAlias> aliases;
  final List<ComponentStart> starts;
  final List<ComponentCanonicalDefinition> canonicalDefinitions;
  final List<ComponentTypeDefinition> typeDefinitions;
  final List<ComponentValueDefinition> valueDefinitions;
  final List<_ComponentDefinitionEvent> _definitionEvents;
  final List<_ComponentOuterAliasScope> _outerAliasScopes;

  Component _withOuterAliasScopes(List<_ComponentOuterAliasScope> scopes) =>
      Component._(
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
  List<ComponentDefinitionEvent> get definitionEvents =>
      List<ComponentDefinitionEvent>.unmodifiable(
        _definitionEvents.map(
          (event) => ComponentDefinitionEvent(
            kind: _publicDefinitionEventKind(event.kind),
            index: event.index,
          ),
        ),
      );

  late final _ComponentMaterializedIndexSpaces _indexSpaces =
      _buildComponentIndexSpaces();

  /// Locally materialized component type index definitions in definition order.
  ///
  /// This includes type-section definitions, component-type imports/exports,
  /// and component-type aliases of known instance exports that can be resolved
  /// without a parent component scope.
  List<ComponentTypeDefinition> get componentTypeIndexDefinitions =>
      _indexSpaces.typeDefinitions;

  /// Component type index entries paired with the scope used by their nested
  /// type references.
  ComponentTypeScope get componentTypeIndexScope => _indexSpaces.typeScope;

  /// Locally materialized component function index types in definition order.
  List<ComponentFunctionType?> get componentFunctionIndexTypes =>
      _indexSpaces.functionTypes;

  /// Component function types paired with the type scope that defines their
  /// parameter and result indexes.
  List<ComponentFunctionTypeContext?> get componentFunctionIndexTypeContexts =>
      _indexSpaces.functionTypeContexts;

  /// A decoded child paired with its lexical context at the definition point.
  ///
  /// Validation and adapter planning retain the captured outer type identities.
  Component nestedComponentInContext(int index) =>
      _indexSpaces.nestedComponents[index];

  /// Locally materialized component value index types in definition order.
  List<ComponentValueType?> get componentValueIndexTypes =>
      _indexSpaces.valueTypes;

  _ComponentMaterializedIndexSpaces _buildComponentIndexSpaces() {
    final importedTypes = <String, ComponentTypeDefinition>{};
    final importedModules = <String, _CoreModuleType?>{};
    final modules = <_CoreModuleType?>[];
    final importedInstances = <String, _ComponentInstanceExportMap?>{};
    final visibleTypeDefinitions = <ComponentTypeDefinition>[];
    final visibleTypeDefinitionContexts = <ComponentTypeDefinitionContext>[];
    final visibleTypeScope = ComponentTypeScope._(
      visibleTypeDefinitionContexts,
      [for (final scope in _outerAliasScopes) scope.typeScope],
    );
    final nestedComponents = <Component>[];
    final visibleComponentEntries = <Component?>[];
    final visibleComponentSignatures = <_ComponentSignature?>[];
    final functionTypes = <ComponentFunctionType?>[];
    final functionTypeContexts = <ComponentFunctionTypeContext?>[];
    final valueTypes = <ComponentValueType?>[];
    final valueTypeScopes = <ComponentTypeScope?>[];
    final instanceExportMaps = <_ComponentInstanceExportMap?>[];
    var decodedTypeDefinitionCount = 0;
    final coreTypeScope = _CoreTypeScope();

    void addVisibleType(
      ComponentTypeDefinition definition, {
      ComponentTypeDefinitionContext? context,
    }) {
      visibleTypeDefinitions.add(definition);
      visibleTypeDefinitionContexts.add(
        context ??
            ComponentTypeDefinitionContext(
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

    void addStartResults(ComponentStart start) {
      final functionType = _componentFunctionTypeAt(
        functionTypes,
        start.functionIndex,
      );
      if (functionType == null) {
        valueTypes.addAll(
          List<ComponentValueType?>.filled(start.resultCount, null),
        );
        valueTypeScopes.addAll(
          List<ComponentTypeScope?>.filled(start.resultCount, null),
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
      ComponentFunctionType? functionType,
      List<ComponentTypeDefinition>? definitions,
      ComponentTypeScope? typeScope,
    ) {
      functionTypes.add(functionType);
      functionTypeContexts.add(
        functionType == null || definitions == null
            ? null
            : ComponentFunctionTypeContext(
                functionType: functionType,
                typeDefinitions: List<ComponentTypeDefinition>.unmodifiable(
                  definitions,
                ),
                typeScope: typeScope,
              ),
      );
    }

    for (final event in _definitionEvents) {
      switch (event.kind) {
        case _ComponentDefinitionEventKind.import:
          final descriptor = imports[event.index].descriptor;
          if (descriptor.kind == ComponentExternKind.coreModule) {
            modules.add(coreTypeScope.module(descriptor.typeIndex));
            importedModules[imports[event.index].name] = modules.last;
          } else if (descriptor.kind == ComponentExternKind.function) {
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
          } else if (descriptor.kind == ComponentExternKind.value) {
            valueTypes.add(
              descriptor.boundKind == ComponentExternBoundKind.equality
                  ? _componentValueTypeAt(valueTypes, descriptor.valueIndex)
                  : descriptor.valueType,
            );
            valueTypeScopes.add(
              descriptor.boundKind == ComponentExternBoundKind.equality
                  ? _componentValueTypeScopeAt(
                      valueTypeScopes,
                      descriptor.valueIndex,
                    )
                  : visibleTypeScope,
            );
          } else if (descriptor.kind == ComponentExternKind.component) {
            visibleComponentEntries.add(null);
            visibleComponentSignatures.add(
              _componentImportSignature(descriptor, visibleTypeScope),
            );
          } else if (descriptor.kind == ComponentExternKind.instance) {
            instanceExportMaps.add(
              _componentImportInstanceExportTypeMap(
                descriptor,
                visibleTypeDefinitions,
                visibleTypeScope: visibleTypeScope,
              ),
            );
            importedInstances[imports[event.index].name] =
                instanceExportMaps.last;
          } else if (descriptor.kind == ComponentExternKind.componentType) {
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
                    descriptor.boundKind == ComponentExternBoundKind.equality
                    ? visibleTypeScope.definitionContextAt(descriptor.typeIndex)
                    : null,
              );
            }
          }
        case _ComponentDefinitionEventKind.export:
          final export = exports[event.index];
          if (export.sort.kind == ComponentSortKind.core &&
              export.sort.coreKind == ComponentCoreSortKind.module) {
            modules.add(_entryAt(modules, export.sort.index));
          } else if (export.sort.kind == ComponentSortKind.function) {
            final context = _exportFunctionContext(
              export,
              visibleTypeScope,
              functionTypeContexts,
            );
            addFunctionType(
              context?.functionType,
              context?.typeDefinitions,
              context?.typeScope,
            );
          } else if (export.sort.kind == ComponentSortKind.value) {
            valueTypes.add(
              _componentValueTypeAt(valueTypes, export.sort.index),
            );
            valueTypeScopes.add(
              _componentValueTypeScopeAt(valueTypeScopes, export.sort.index),
            );
          } else if (export.sort.kind == ComponentSortKind.component) {
            visibleComponentEntries.add(
              _componentAt(visibleComponentEntries, export.sort.index),
            );
            visibleComponentSignatures.add(
              _entryAt(visibleComponentSignatures, export.sort.index),
            );
          } else if (export.sort.kind == ComponentSortKind.instance) {
            instanceExportMaps.add(
              _ascribedInstance(export, visibleTypeScope) ??
                  _componentExportMapAt(instanceExportMaps, export.sort.index),
            );
          } else if (export.sort.kind == ComponentSortKind.componentType) {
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
        case _ComponentDefinitionEventKind.component:
          final child = components[event.index]._withOuterAliasScopes([
            _ComponentOuterAliasScope(
              typeDefinitions: List.unmodifiable(visibleTypeDefinitions),
              typeScope: ComponentTypeScope._(
                List.unmodifiable(visibleTypeDefinitionContexts),
                visibleTypeScope._outerScopes,
              ),
              coreModules: List.unmodifiable(modules),
              coreTypes: coreTypeScope.snapshot(),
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
        case _ComponentDefinitionEventKind.instance:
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
              modules,
            ),
          );
        case _ComponentDefinitionEventKind.alias:
          final alias = aliases[event.index];
          final aliasEntry = _componentInstanceExportAliasEntry(
            alias,
            instanceExportMaps,
          );
          if (alias.sort.kind == ComponentSortKind.core &&
              alias.sort.coreKind == ComponentCoreSortKind.module) {
            final depth = alias.target.componentDepth;
            final outer = depth == 0
                ? modules
                : depth == null
                ? null
                : _entryAt(_outerAliasScopes, depth - 1)?.coreModules;
            modules.add(
              aliasEntry?.module ??
                  _entryAt(outer ?? const [], alias.target.index),
            );
          } else if (alias.sort.coreKind == ComponentCoreSortKind.type &&
              alias.target.kind == ComponentAliasTargetKind.outer) {
            final depth = alias.target.componentDepth!;
            final source = depth == 0
                ? coreTypeScope
                : _entryAt(_outerAliasScopes, depth - 1)?.coreTypes;
            final index = alias.target.index!;
            if (source != null && index < source.types.length) {
              coreTypeScope.alias(source, index);
            }
          } else if (alias.sort.kind == ComponentSortKind.function) {
            addFunctionType(
              aliasEntry?.function,
              aliasEntry?.functionContext?.typeDefinitions,
              aliasEntry?.functionContext?.typeScope,
            );
          } else if (alias.sort.kind == ComponentSortKind.value) {
            valueTypes.add(aliasEntry?.value);
            valueTypeScopes.add(aliasEntry?.valueTypeScope);
          } else if (alias.sort.kind == ComponentSortKind.componentType) {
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
          } else if (alias.sort.kind == ComponentSortKind.component) {
            final depth = alias.target.componentDepth;
            final outer = alias.target.kind == ComponentAliasTargetKind.outer;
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
          } else if (alias.sort.kind == ComponentSortKind.instance) {
            instanceExportMaps.add(aliasEntry?.instanceExports);
          }
        case _ComponentDefinitionEventKind.canonical:
          final definition = canonicalDefinitions[event.index];
          if (definition.kind == ComponentCanonicalKind.lift) {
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
        case _ComponentDefinitionEventKind.start:
          addStartResults(starts[event.index]);
        case _ComponentDefinitionEventKind.value:
          valueTypes.add(valueDefinitions[event.index].type);
          valueTypeScopes.add(visibleTypeScope);
        case _ComponentDefinitionEventKind.typeCount:
          includeDecodedTypeDefinitionsTo(event.index);
        case _ComponentDefinitionEventKind.coreType:
          coreTypeScope.define(coreTypes[event.index]);
        case _ComponentDefinitionEventKind.coreModule:
          modules.add(_coreDefinitions[event.index].moduleType);
        default:
          break;
      }
    }

    return _ComponentMaterializedIndexSpaces(
      coreTypes: List.unmodifiable(coreTypeScope.types),
      typeDefinitions: List<ComponentTypeDefinition>.unmodifiable(
        visibleTypeDefinitions,
      ),
      typeScope: visibleTypeScope,
      functionTypes: List<ComponentFunctionType?>.unmodifiable(functionTypes),
      functionTypeContexts: List<ComponentFunctionTypeContext?>.unmodifiable(
        functionTypeContexts,
      ),
      valueTypes: List<ComponentValueType?>.unmodifiable(valueTypes),
      valueTypeScopes: List<ComponentTypeScope?>.unmodifiable(valueTypeScopes),
      nestedComponents: List.unmodifiable(nestedComponents),
      components: List.unmodifiable(visibleComponentEntries),
      instanceExports: List.unmodifiable(instanceExportMaps),
      componentSignatures: List.unmodifiable(visibleComponentSignatures),
      importedTypes: Map.unmodifiable(importedTypes),
      importedModules: Map.unmodifiable(importedModules),
      coreModules: List.unmodifiable(modules),
      importedInstances: Map.unmodifiable(importedInstances),
    );
  }

  /// Checks the entire component, including embedded modules and components.
  ///
  /// Set [allowNestedNames] to false for the base Component Model grammar,
  /// which permits one namespace and one interface projection.
  List<ComponentValidationError> validate({bool allowNestedNames = true}) =>
      _validate(allowNestedNames, _ElementSizes());

  List<ComponentValidationError> _validate(
    bool allowNestedNames,
    _ElementSizes sizes,
  ) {
    final errors = <ComponentValidationError>[];
    final context = _ComponentValidationContext(
      typeDefinitions: typeDefinitions,
      coreTypes: coreTypes,
      outerAliasScopes: _outerAliasScopes,
      allowNestedNames: allowNestedNames,
      sizes: sizes,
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

  /// Set [allowLegacyAsync] to false to reject the earlier draft's async
  /// resource destructor and nonzero cancellable immediates.
  static Component decode(
    Uint8List bytes, {
    WasmFeatureSet features = const WasmFeatureSet(componentModel: true),
    bool allowLegacyAsync = true,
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

    final version = reader.readBytes(4);
    if (version[0] == 1 &&
        version[1] == 0 &&
        version[2] == 0 &&
        version[3] == 0) {
      throw const FormatException('Expected a version header for a component.');
    }
    if (version[0] != 0x0d ||
        version[1] != 0 ||
        version[2] != 1 ||
        version[3] != 0) {
      throw const FormatException('Unknown component binary version.');
    }

    final sections = <ComponentSection>[];
    final imports = <ComponentImport>[];
    final exports = <ComponentExport>[];
    final components = <Component>[];
    final coreModules = <_CoreDefinition>[];
    final coreTypes = <ComponentCoreType>[];
    final coreInstances = <ComponentCoreInstance>[];
    final instances = <ComponentInstance>[];
    final aliases = <ComponentAlias>[];
    final starts = <ComponentStart>[];
    final canonicalDefinitions = <ComponentCanonicalDefinition>[];
    final typeDefinitions = <ComponentTypeDefinition>[];
    final valueDefinitions = <ComponentValueDefinition>[];
    final definitionEvents = <_ComponentDefinitionEvent>[];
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
        ComponentSection(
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
            _ComponentDefinitionEvent.coreModule(coreModules.length - 1),
          );
        case _coreInstanceSectionId:
          final decodedCoreInstances = _decodeCoreInstances(payload);
          for (final coreInstance in decodedCoreInstances) {
            coreInstances.add(coreInstance);
            definitionEvents.add(
              _ComponentDefinitionEvent.coreInstance(coreInstances.length - 1),
            );
          }
        case _coreTypeSectionId:
          final decodedCoreTypes = _decodeCoreTypes(payload);
          for (final coreType in decodedCoreTypes) {
            coreTypes.add(coreType);
            definitionEvents.add(
              _ComponentDefinitionEvent.coreType(coreTypes.length - 1),
            );
          }
        case _componentSectionId:
          components.add(
            Component.decode(
              payload,
              features: features,
              allowLegacyAsync: allowLegacyAsync,
            ),
          );
          definitionEvents.add(
            _ComponentDefinitionEvent.component(components.length - 1),
          );
        case _instanceSectionId:
          final decodedInstances = _decodeInstances(payload);
          for (final instance in decodedInstances) {
            instances.add(instance);
            definitionEvents.add(
              _ComponentDefinitionEvent.instance(instances.length - 1),
            );
          }
        case _aliasSectionId:
          final decodedAliases = _decodeAliases(payload);
          for (final alias in decodedAliases) {
            aliases.add(alias);
            definitionEvents.add(
              _ComponentDefinitionEvent.alias(aliases.length - 1),
            );
          }
        case _typeSectionId:
          final decodedTypeDefinitions = _decodeTypeDefinitions(
            payload,
            allowLegacyAsync,
          );
          for (final typeDefinition in decodedTypeDefinitions) {
            typeDefinitions.add(typeDefinition);
            if (_componentTypeDefinitionNeedsFunctionIndexValidation(
              typeDefinition,
            )) {
              definitionEvents.add(
                _ComponentDefinitionEvent.type(typeDefinitions.length - 1),
              );
            }
          }
          if (decodedTypeDefinitions.isNotEmpty) {
            definitionEvents.add(
              _ComponentDefinitionEvent.typeCount(typeDefinitions.length),
            );
          }
        case _canonicalSectionId:
          final decodedCanonicalDefinitions = _decodeCanonicalDefinitions(
            payload,
            allowLegacyAsync,
          );
          for (final canonicalDefinition in decodedCanonicalDefinitions) {
            canonicalDefinitions.add(canonicalDefinition);
            definitionEvents.add(
              _ComponentDefinitionEvent.canonical(
                canonicalDefinitions.length - 1,
              ),
            );
          }
        case _startSectionId:
          starts.add(_decodeStart(payload));
          definitionEvents.add(
            _ComponentDefinitionEvent.start(starts.length - 1),
          );
        case _importSectionId:
          final decodedImports = _decodeImports(payload);
          for (final import in decodedImports) {
            imports.add(import);
            definitionEvents.add(
              _ComponentDefinitionEvent.import(imports.length - 1),
            );
          }
        case _exportSectionId:
          final decodedExports = _decodeExports(payload);
          for (final export in decodedExports) {
            exports.add(export);
            definitionEvents.add(
              _ComponentDefinitionEvent.export(exports.length - 1),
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
              _ComponentDefinitionEvent.value(valueDefinitions.length - 1),
            );
          }
      }
    }

    return Component._(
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

ComponentDefinitionKind _publicDefinitionEventKind(
  _ComponentDefinitionEventKind kind,
) {
  return switch (kind) {
    _ComponentDefinitionEventKind.import => ComponentDefinitionKind.import,
    _ComponentDefinitionEventKind.export => ComponentDefinitionKind.export,
    _ComponentDefinitionEventKind.coreType => ComponentDefinitionKind.coreType,
    _ComponentDefinitionEventKind.coreModule =>
      ComponentDefinitionKind.coreModule,
    _ComponentDefinitionEventKind.coreInstance =>
      ComponentDefinitionKind.coreInstance,
    _ComponentDefinitionEventKind.component =>
      ComponentDefinitionKind.component,
    _ComponentDefinitionEventKind.instance => ComponentDefinitionKind.instance,
    _ComponentDefinitionEventKind.typeCount =>
      ComponentDefinitionKind.typeCount,
    _ComponentDefinitionEventKind.type => ComponentDefinitionKind.type,
    _ComponentDefinitionEventKind.alias => ComponentDefinitionKind.alias,
    _ComponentDefinitionEventKind.canonical =>
      ComponentDefinitionKind.canonical,
    _ComponentDefinitionEventKind.start => ComponentDefinitionKind.start,
    _ComponentDefinitionEventKind.value => ComponentDefinitionKind.value,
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

ComponentTypeDefinition? _componentTypeImportDefinitionIntroducedBy(
  ComponentExternDescriptor descriptor,
  List<ComponentTypeDefinition> visibleTypeDefinitions,
) {
  if (descriptor.kind != ComponentExternKind.componentType) {
    return null;
  }
  if (descriptor.boundKind == ComponentExternBoundKind.subtypeResource) {
    return _newAbstractResourceTypeDefinition();
  }
  if (descriptor.boundKind != ComponentExternBoundKind.equality) {
    return null;
  }
  return _componentTypeDefinitionAt(
    visibleTypeDefinitions,
    descriptor.typeIndex,
  );
}

ComponentTypeDefinition? _componentTypeDefinitionAt(
  List<ComponentTypeDefinition> definitions,
  int? typeIndex,
) {
  if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
    return null;
  }
  return definitions[typeIndex];
}

_ComponentInstanceExportMap? _componentInstanceExportTypeMap(
  ComponentInstance instance,
  List<ComponentTypeDefinition> visibleTypeDefinitions,
  List<Component?> visibleComponentEntries,
  List<ComponentFunctionType?> functionTypes,
  List<ComponentFunctionTypeContext?> functionTypeContexts,
  List<ComponentValueType?> valueTypes,
  List<ComponentTypeScope?> valueTypeScopes,
  ComponentTypeScope? visibleTypeScope,
  List<_ComponentInstanceExportMap?> instanceExportMaps,
  List<_ComponentSignature?> componentSignatures,
  List<_CoreModuleType?> modules,
) {
  switch (instance.kind) {
    case ComponentInstanceKind.inlineExports:
      return <String, _ComponentInstanceExportEntry>{
        for (final export in instance.exports)
          export.name: _ComponentInstanceExportEntry(
            sort: export.sort,
            module: _exportedModule(modules, export.sort),
            instanceExports: export.sort.kind == ComponentSortKind.instance
                ? _componentExportMapAt(instanceExportMaps, export.sort.index)
                : null,
            componentSignature: export.sort.kind == ComponentSortKind.component
                ? _entryAt(componentSignatures, export.sort.index)
                : null,
            component: export.sort.kind == ComponentSortKind.component
                ? _componentAt(visibleComponentEntries, export.sort.index)
                : null,
            function: export.sort.kind == ComponentSortKind.function
                ? _componentFunctionTypeAt(functionTypes, export.sort.index)
                : null,
            functionContext: export.sort.kind == ComponentSortKind.function
                ? _componentFunctionTypeContextAt(
                    functionTypeContexts,
                    export.sort.index,
                  )
                : null,
            value: export.sort.kind == ComponentSortKind.value
                ? _componentValueTypeAt(valueTypes, export.sort.index)
                : null,
            valueTypeScope: export.sort.kind == ComponentSortKind.value
                ? _componentValueTypeScopeAt(valueTypeScopes, export.sort.index)
                : null,
            typeDefinition: _componentTypeSortIndexDefinition(
              export.sort,
              visibleTypeDefinitions,
            ),
            typeDefinitionContext: visibleTypeScope?.definitionContextAt(
              export.sort.kind == ComponentSortKind.componentType
                  ? export.sort.index
                  : null,
            ),
          ),
      };
    case ComponentInstanceKind.instantiate:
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

_ComponentInstanceExportMap? _componentExportMapAt(
  List<_ComponentInstanceExportMap?> maps,
  int? index,
) => index != null && index >= 0 && index < maps.length ? maps[index] : null;

Component? _componentAt(List<Component?> components, int? componentIndex) {
  if (componentIndex == null ||
      componentIndex < 0 ||
      componentIndex >= components.length) {
    return null;
  }
  return components[componentIndex];
}

_ComponentSignature _componentSignature(Component component) {
  final scope = component.componentTypeIndexScope;
  return (
    imports: {
      for (final import in component.imports)
        import.name: _ComponentInstanceExportEntry(
          sort: _componentSortIndexForExternDescriptor(import.descriptor),
          typeDefinition: component._indexSpaces.importedTypes[import.name],
          module: component._indexSpaces.importedModules[import.name],
          typeDefinitionContext:
              import.descriptor.kind == ComponentExternKind.componentType &&
                  import.descriptor.boundKind ==
                      ComponentExternBoundKind.equality
              ? scope.definitionContextAt(import.descriptor.typeIndex)
              : null,
          functionContext:
              import.descriptor.kind == ComponentExternKind.function
              ? _componentFunctionTypeContextFromDefinitions(
                  scope.definitions,
                  import.descriptor.typeIndex,
                  typeScope: scope,
                )
              : null,
          instanceExports:
              component._indexSpaces.importedInstances[import.name],
          componentSignature:
              import.descriptor.kind == ComponentExternKind.component
              ? _componentImportSignature(import.descriptor, scope)
              : null,
          value: import.descriptor.valueType,
          valueTypeScope: scope,
        ),
    },
    exports: _componentExportTypeMap(component),
  );
}

_ComponentInstanceExportEntry? _instanceAliasEntry(
  ComponentAlias alias,
  List<_ComponentInstanceExportMap?> instances,
) => alias.target.kind == ComponentAliasTargetKind.export
    ? (_entryAt(instances, alias.target.instanceIndex)?[alias.target.name])
    : null;

ComponentTypeDefinitionContext? _exportTypeContext(
  ComponentExport export,
  ComponentTypeScope scope,
) {
  if (export.sort.kind != ComponentSortKind.componentType) return null;
  // An explicit sub bound hides equality with the internal resource. Clients
  // receive a fresh abstract identity, even for two exports of one definition.
  if (export.descriptor?.boundKind ==
      ComponentExternBoundKind.subtypeResource) {
    return ComponentTypeDefinitionContext(
      definition: _newAbstractResourceTypeDefinition(),
      typeScope: scope,
    );
  }
  return scope.definitionContextAt(export.sort.index);
}

ComponentFunctionTypeContext? _exportFunctionContext(
  ComponentExport export,
  ComponentTypeScope scope,
  List<ComponentFunctionTypeContext?> functions,
) {
  if (export.sort.kind != ComponentSortKind.function) return null;
  final descriptor = export.descriptor;
  return descriptor == null
      ? _entryAt(functions, export.sort.index)
      : _componentFunctionTypeContextFromDefinitions(
          scope.definitions,
          descriptor.typeIndex,
          typeScope: scope,
        );
}

_ComponentInstanceExportMap? _ascribedInstance(
  ComponentExport export,
  ComponentTypeScope scope,
) => export.descriptor == null
    ? null
    : _componentImportInstanceExportTypeMap(
        export.descriptor!,
        scope.definitions,
        visibleTypeScope: scope,
      );

/// The membership of an ascribed instance, after resolving its aliases.
final class ComponentInstanceProjection {
  ComponentInstanceProjection._(_ComponentInstanceExportMap exports)
    : names = exports.keys.toSet(),
      instances = {
        for (final entry in exports.entries)
          if (entry.value.instanceExports case final nested?)
            entry.key: ComponentInstanceProjection._(nested),
      };
  final Set<String> names;
  final Map<String, ComponentInstanceProjection> instances;
}

ComponentInstanceProjection componentInstanceProjection(
  Component component,
  ComponentExternDescriptor descriptor,
) => ComponentInstanceProjection._(
  _componentImportInstanceExportTypeMap(
    descriptor,
    component.componentTypeIndexDefinitions,
    visibleTypeScope: component.componentTypeIndexScope,
  )!,
);

_ComponentInstanceExportMap _componentExportTypeMap(Component component) {
  final entries = <String, _ComponentInstanceExportEntry>{};
  for (final export in component.exports) {
    final context = _exportTypeContext(
      export,
      component.componentTypeIndexScope,
    );
    final function = _exportFunctionContext(
      export,
      component.componentTypeIndexScope,
      component.componentFunctionIndexTypeContexts,
    );
    entries[export.name] = _ComponentInstanceExportEntry(
      sort: export.sort,
      module: _exportedModule(component._indexSpaces.coreModules, export.sort),
      component: export.sort.kind == ComponentSortKind.component
          ? _componentAt(component._indexSpaces.components, export.sort.index)
          : null,
      instanceExports: export.sort.kind == ComponentSortKind.instance
          ? _ascribedInstance(export, component.componentTypeIndexScope) ??
                _componentExportMapAt(
                  component._indexSpaces.instanceExports,
                  export.sort.index,
                )
          : null,
      componentSignature: export.sort.kind == ComponentSortKind.component
          ? _entryAt(
              component._indexSpaces.componentSignatures,
              export.sort.index,
            )
          : null,
      function: function?.functionType,
      functionContext: function,
      value: export.sort.kind == ComponentSortKind.value
          ? _componentValueTypeAt(
              component.componentValueIndexTypes,
              export.sort.index,
            )
          : null,
      valueTypeScope: export.sort.kind == ComponentSortKind.value
          ? _componentValueTypeScopeAt(
              component._indexSpaces.valueTypeScopes,
              export.sort.index,
            )
          : null,
      typeDefinition: context?.definition,
      typeDefinitionContext: context,
    );
  }
  return entries;
}

_ComponentInstanceExportMap _componentInstantiatedExportTypeMap(
  _ComponentSignature signature,
  ComponentInstance instance,
  List<ComponentTypeDefinition> visibleTypes,
  List<_ComponentInstanceExportMap?> visibleInstances,
) {
  final bindings = <ComponentTypeDefinition, ComponentTypeDefinition>{};
  void bindInstance(
    _ComponentInstanceExportMap? expected,
    _ComponentInstanceExportMap? actual,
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
    if (argument.sort.kind == ComponentSortKind.componentType) {
      final expected = signature.imports[argument.name]?.typeDefinition;
      final actual = _componentTypeDefinitionAt(
        visibleTypes,
        argument.sort.index,
      );
      if (expected != null && actual != null) {
        bindings[expected] = actual;
      }
    } else if (argument.sort.kind == ComponentSortKind.instance) {
      bindInstance(
        signature.imports[argument.name]?.instanceExports,
        _componentExportMapAt(visibleInstances, argument.sort.index),
      );
    }
  }
  void freshenExportedResources(_ComponentInstanceExportMap exports) {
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
  return _ComponentTypeSubstitution(bindings).exports(signature.exports);
}

/// One instantiation substitutes imported resources and freshens defined ones.
final class _ComponentTypeSubstitution {
  _ComponentTypeSubstitution(this.resources) {
    for (final actual in resources.values.toList()) {
      resources[actual] = actual;
    }
  }

  final Map<ComponentTypeDefinition, ComponentTypeDefinition> resources;
  final _scopes = <ComponentTypeScope, ComponentTypeScope>{};

  ComponentTypeDefinition definition(ComponentTypeDefinition original) {
    if (original.resource == null) return resources[original] ?? original;
    return resources.putIfAbsent(
      original,
      () => original.resource!.isAbstract
          ? original
          : ComponentTypeDefinition(
              kind: original.kind,
              resource: original.resource,
            ),
    );
  }

  ComponentTypeScope scope(ComponentTypeScope original) {
    final cached = _scopes[original];
    if (cached != null) return cached;
    final definitions = <ComponentTypeDefinitionContext>[];
    final outerScopes = <ComponentTypeScope>[];
    final result = ComponentTypeScope._(definitions, outerScopes);
    _scopes[original] = result;
    result._instanceNames.addAll(original._instanceNames);
    for (final entry in original._instanceAliases.entries) {
      result._instanceAliases[entry.key] = (
        scope(entry.value.$1),
        entry.value.$2,
      );
    }
    definitions.addAll(original._definitions.map(context));
    outerScopes.addAll(original._outerScopes.map(scope));
    return result;
  }

  ComponentTypeDefinitionContext context(
    ComponentTypeDefinitionContext original,
  ) => ComponentTypeDefinitionContext(
    definition: definition(original.definition),
    typeScope: scope(original.typeScope),
  );

  ComponentFunctionTypeContext? function(
    ComponentFunctionTypeContext? original,
  ) {
    if (original == null || original.typeScope == null) return original;
    final substituted = scope(original.typeScope!);
    return ComponentFunctionTypeContext(
      functionType: original.functionType,
      typeDefinitions: substituted.definitions,
      typeScope: substituted,
    );
  }

  _ComponentInstanceExportMap exports(_ComponentInstanceExportMap original) => {
    for (final entry in original.entries)
      entry.key: _ComponentInstanceExportEntry(
        sort: entry.value.sort,
        module: entry.value.module,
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

_ComponentSignature? _componentImportSignature(
  ComponentExternDescriptor descriptor,
  ComponentTypeScope scope,
) {
  final context = scope.definitionContextAt(descriptor.typeIndex);
  final type = context?.definition.component;
  if (type == null) return null;
  final signature = _componentInstanceTypeContext(
    ComponentInstanceType(declarations: type.declarations),
    context!.typeScope.definitions,
    outerTypeScope: context.typeScope,
  );
  return (imports: signature.imports, exports: signature.exports);
}

_ComponentInstanceExportMap? _componentImportInstanceExportTypeMap(
  ComponentExternDescriptor descriptor,
  List<ComponentTypeDefinition> visibleTypeDefinitions, {
  ComponentTypeScope? visibleTypeScope,
}) {
  if (descriptor.kind != ComponentExternKind.instance) {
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
  if (type.kind != ComponentTypeKind.instance || instance == null) {
    return null;
  }
  final outerTypeScope = definitionContext?.typeScope ?? visibleTypeScope;
  return _componentInstanceTypeExportTypeMap(
    instance,
    outerTypeScope?.definitions ?? visibleTypeDefinitions,
    outerTypeScope: outerTypeScope,
  );
}

_ComponentInstanceExportMap _componentInstanceTypeExportTypeMap(
  ComponentInstanceType instance,
  List<ComponentTypeDefinition> outerTypeDefinitions, {
  ComponentTypeScope? outerTypeScope,
}) => _componentInstanceTypeContext(
  instance,
  outerTypeDefinitions,
  outerTypeScope: outerTypeScope,
).exports;

({
  _ComponentInstanceExportMap imports,
  _ComponentInstanceExportMap exports,
  ComponentTypeScope typeScope,
})
_componentInstanceTypeContext(
  ComponentInstanceType instance,
  List<ComponentTypeDefinition> outerTypeDefinitions, {
  ComponentTypeScope? outerTypeScope,
}) {
  final localTypeDefinitions = <ComponentTypeDefinition>[];
  final localTypeDefinitionContexts = <ComponentTypeDefinitionContext>[];
  final outerTypeDefinitionContexts = <ComponentTypeDefinitionContext>[];
  final effectiveOuterTypeScope =
      outerTypeScope ?? ComponentTypeScope._(outerTypeDefinitionContexts);
  final localTypeScope = ComponentTypeScope._(localTypeDefinitionContexts, [
    effectiveOuterTypeScope,
    ...effectiveOuterTypeScope._outerScopes,
  ]);
  if (outerTypeScope == null) {
    for (final definition in outerTypeDefinitions) {
      outerTypeDefinitionContexts.add(
        ComponentTypeDefinitionContext(
          definition: definition,
          typeScope: effectiveOuterTypeScope,
        ),
      );
    }
  }
  final instances = <_ComponentInstanceExportMap?>[];
  final localFunctionTypeContexts = <ComponentFunctionTypeContext?>[];
  final localCoreTypes = _CoreTypeScope();
  final imports = <String, _ComponentInstanceExportEntry>{};
  final exports = <String, _ComponentInstanceExportEntry>{};
  final typeScopes = <_ComponentTypeAliasScope>[
    _ComponentTypeAliasScope(
      definitions: localTypeDefinitions,
      crossesComponentBoundary: false,
    ),
    _ComponentTypeAliasScope(
      definitions: effectiveOuterTypeScope.definitions,
      crossesComponentBoundary: true,
    ),
    for (final scope in effectiveOuterTypeScope._outerScopes)
      _ComponentTypeAliasScope(
        definitions: scope.definitions,
        crossesComponentBoundary: true,
        typeScope: scope,
      ),
  ];
  final contextScopes = <ComponentTypeScope>[
    localTypeScope,
    effectiveOuterTypeScope,
    ...effectiveOuterTypeScope._outerScopes,
  ];

  void addLocalType(
    ComponentTypeDefinition type, {
    ComponentFunctionTypeContext? functionContext,
    ComponentTypeDefinitionContext? definitionContext,
  }) {
    localTypeDefinitions.add(type);
    localTypeDefinitionContexts.add(
      definitionContext ??
          ComponentTypeDefinitionContext(
            definition: type,
            typeScope: localTypeScope,
          ),
    );
    localFunctionTypeContexts.add(
      functionContext ??
          (type.kind == ComponentTypeKind.function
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
      case ComponentTypeDeclarationKind.type:
        final type = declaration.type;
        if (type != null) {
          addLocalType(type);
        }
      case ComponentTypeDeclarationKind.alias:
        final alias = declaration.alias!;
        if (alias.target.kind == ComponentAliasTargetKind.export) {
          final entry = _instanceAliasEntry(alias, instances);
          if (alias.sort.kind == ComponentSortKind.instance) {
            instances.add(entry?.instanceExports);
          } else if (entry?.typeDefinition case final type?) {
            localTypeScope._instanceNames.add(localTypeDefinitions.length);
            addLocalType(type, definitionContext: entry?.typeDefinitionContext);
          }
          break;
        }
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
          localTypeScope._instanceAliases[localTypeDefinitions.length] = (
            contextScopes[alias.target.componentDepth!],
            alias.target.index!,
          );
          addLocalType(
            type,
            functionContext: functionContext,
            definitionContext: _componentTypeDeclarationAliasContext(
              declaration.alias,
              contextScopes,
            ),
          );
        }
      case ComponentTypeDeclarationKind.import:
      case ComponentTypeDeclarationKind.export:
        final isImport =
            declaration.kind == ComponentTypeDeclarationKind.import;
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
              descriptor.kind == ComponentExternKind.componentType &&
                  descriptor.boundKind == ComponentExternBoundKind.equality
              ? localTypeScope.definitionContextAt(descriptor.typeIndex)
              : introduced == null
              ? null
              : ComponentTypeDefinitionContext(
                  definition: introduced,
                  typeScope: localTypeScope,
                );
          final entry = _ComponentInstanceExportEntry(
            sort: sort,
            module: descriptor.kind == ComponentExternKind.coreModule
                ? localCoreTypes.module(descriptor.typeIndex)
                : null,
            instanceExports: descriptor.kind == ComponentExternKind.instance
                ? _componentImportInstanceExportTypeMap(
                    descriptor,
                    localTypeDefinitions,
                    visibleTypeScope: localTypeScope,
                  )
                : null,
            componentSignature: descriptor.kind == ComponentExternKind.component
                ? _componentImportSignature(descriptor, localTypeScope)
                : null,
            function: descriptor.kind == ComponentExternKind.function
                ? _componentFunctionTypeFromDefinitions(
                    localTypeDefinitions,
                    descriptor.typeIndex,
                  )
                : null,
            functionContext: descriptor.kind == ComponentExternKind.function
                ? _componentFunctionTypeContextAt(
                        localFunctionTypeContexts,
                        descriptor.typeIndex,
                      ) ??
                      _componentFunctionTypeContextFromDefinitions(
                        localTypeDefinitions,
                        descriptor.typeIndex,
                      )
                : null,
            value: descriptor.kind == ComponentExternKind.value
                ? descriptor.valueType
                : null,
            valueTypeScope: descriptor.kind == ComponentExternKind.value
                ? localTypeScope
                : null,
            typeDefinition: introduced,
            typeDefinitionContext: introducedContext,
          );
          (isImport ? imports : exports)[name] = entry;
          if (descriptor.kind == ComponentExternKind.instance) {
            instances.add(entry.instanceExports);
          }
          if (introduced != null) {
            localTypeScope._instanceNames.add(localTypeDefinitions.length);
            addLocalType(
              introduced,
              functionContext:
                  descriptor.kind == ComponentExternKind.componentType
                  ? _componentFunctionTypeContextAt(
                      localFunctionTypeContexts,
                      descriptor.typeIndex,
                    )
                  : null,
              definitionContext: introducedContext,
            );
          }
        }
      case ComponentTypeDeclarationKind.coreType:
        localCoreTypes.define(declaration.coreType!);
    }
  }

  return (
    imports: Map<String, _ComponentInstanceExportEntry>.unmodifiable(imports),
    exports: Map<String, _ComponentInstanceExportEntry>.unmodifiable(exports),
    typeScope: localTypeScope,
  );
}

ComponentFunctionTypeContext? _componentTypeDeclarationAliasFunctionContext(
  ComponentAlias? alias,
  List<_ComponentTypeAliasScope> typeScopes,
  List<ComponentTypeScope> contextScopes,
) {
  if (alias == null ||
      alias.sort.kind != ComponentSortKind.componentType ||
      alias.target.kind != ComponentAliasTargetKind.outer) {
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

ComponentTypeDefinitionContext? _componentTypeDeclarationAliasContext(
  ComponentAlias? alias,
  List<ComponentTypeScope> typeScopes,
) {
  if (alias == null ||
      alias.sort.kind != ComponentSortKind.componentType ||
      alias.target.kind != ComponentAliasTargetKind.outer) {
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

ComponentTypeDefinition? _componentTypeDeclarationAliasDefinition(
  ComponentAlias? alias,
  List<_ComponentTypeAliasScope> typeScopes,
) {
  if (alias == null ||
      alias.sort.kind != ComponentSortKind.componentType ||
      alias.target.kind != ComponentAliasTargetKind.outer) {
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

ComponentSortIndex _componentSortIndexForExternDescriptor(
  ComponentExternDescriptor descriptor,
) {
  return switch (descriptor.kind) {
    ComponentExternKind.function => ComponentSortIndex(
      kind: ComponentSortKind.function,
      index: descriptor.typeIndex ?? 0,
    ),
    ComponentExternKind.value => ComponentSortIndex(
      kind: ComponentSortKind.value,
      index: descriptor.valueIndex ?? 0,
    ),
    ComponentExternKind.componentType => ComponentSortIndex(
      kind: ComponentSortKind.componentType,
      index: descriptor.typeIndex ?? 0,
    ),
    ComponentExternKind.component => ComponentSortIndex(
      kind: ComponentSortKind.component,
      index: descriptor.typeIndex ?? 0,
    ),
    ComponentExternKind.instance => ComponentSortIndex(
      kind: ComponentSortKind.instance,
      index: descriptor.typeIndex ?? 0,
    ),
    ComponentExternKind.coreModule => ComponentSortIndex(
      kind: ComponentSortKind.core,
      coreKind: ComponentCoreSortKind.module,
      index: descriptor.typeIndex ?? 0,
    ),
  };
}

ComponentTypeDefinition? _componentTypeDefinitionIntroducedByTypeExport(
  ComponentExternDescriptor descriptor,
  List<ComponentTypeDefinition> localTypeDefinitions,
) {
  if (descriptor.kind != ComponentExternKind.componentType ||
      (descriptor.boundKind != ComponentExternBoundKind.equality &&
          descriptor.boundKind != ComponentExternBoundKind.subtypeResource)) {
    return null;
  }
  if (descriptor.boundKind == ComponentExternBoundKind.subtypeResource) {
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

ComponentTypeDefinition? _componentTypeSortIndexDefinition(
  ComponentSortIndex sort,
  List<ComponentTypeDefinition> visibleTypeDefinitions,
) {
  if (sort.kind != ComponentSortKind.componentType) {
    return null;
  }
  return _componentTypeDefinitionAt(visibleTypeDefinitions, sort.index);
}

ComponentFunctionType? _componentFunctionTypeFromDefinitions(
  List<ComponentTypeDefinition> definitions,
  int? typeIndex,
) {
  if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
    return null;
  }
  final definition = definitions[typeIndex];
  if (definition.kind != ComponentTypeKind.function) {
    return null;
  }
  return definition.function;
}

ComponentFunctionType? _componentFunctionTypeAt(
  List<ComponentFunctionType?> functionTypes,
  int? functionIndex,
) {
  if (functionIndex == null ||
      functionIndex < 0 ||
      functionIndex >= functionTypes.length) {
    return null;
  }
  return functionTypes[functionIndex];
}

ComponentFunctionTypeContext? _componentFunctionTypeContextAt(
  List<ComponentFunctionTypeContext?> functionTypeContexts,
  int? functionIndex,
) {
  if (functionIndex == null ||
      functionIndex < 0 ||
      functionIndex >= functionTypeContexts.length) {
    return null;
  }
  return functionTypeContexts[functionIndex];
}

ComponentTypeScope? _componentFunctionTypeScopeAt(
  List<ComponentFunctionTypeContext?> functionTypeContexts,
  int? functionIndex,
) => _componentFunctionTypeContextAt(
  functionTypeContexts,
  functionIndex,
)?.typeScope;

ComponentFunctionTypeContext? _componentFunctionTypeContextFromDefinitions(
  List<ComponentTypeDefinition> definitions,
  int? typeIndex, {
  ComponentTypeScope? typeScope,
}) {
  final definitionContext = typeScope?.definitionContextAt(typeIndex);
  final definingScope = definitionContext?.typeScope ?? typeScope;
  final functionType =
      definitionContext?.definition.function ??
      _componentFunctionTypeFromDefinitions(definitions, typeIndex);
  return functionType == null
      ? null
      : ComponentFunctionTypeContext(
          functionType: functionType,
          typeDefinitions: List<ComponentTypeDefinition>.unmodifiable(
            definingScope?.definitions ?? definitions,
          ),
          typeScope: definingScope,
        );
}

ComponentTypeScope? _componentValueTypeScopeAt(
  List<ComponentTypeScope?> scopes,
  int? valueIndex,
) => valueIndex == null || valueIndex < 0 || valueIndex >= scopes.length
    ? null
    : scopes[valueIndex];

ComponentValueType? _componentValueTypeAt(
  List<ComponentValueType?> valueTypes,
  int? valueIndex,
) {
  if (valueIndex == null || valueIndex < 0 || valueIndex >= valueTypes.length) {
    return null;
  }
  return valueTypes[valueIndex];
}

ComponentTypeDefinition? _componentInstanceExportAliasDefinition(
  ComponentAlias alias,
  List<_ComponentInstanceExportMap?> instanceExportMaps,
) {
  if (alias.sort.kind != ComponentSortKind.componentType) {
    return null;
  }
  return _componentInstanceExportAliasEntry(
    alias,
    instanceExportMaps,
  )?.typeDefinition;
}

_ComponentInstanceExportEntry? _componentInstanceExportAliasEntry(
  ComponentAlias alias,
  List<_ComponentInstanceExportMap?> instanceExportMaps,
) {
  if (alias.target.kind != ComponentAliasTargetKind.export) {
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

final class _ComponentValidationContext {
  _ComponentValidationContext({
    required this.typeDefinitions,
    required this.coreTypes,
    required this.outerAliasScopes,
    required this.errors,
    this.allowNestedNames = true,
    _ElementSizes? sizes,
  }) : sizes = sizes ?? _ElementSizes();

  final _ElementSizes sizes;
  final bool allowNestedNames;
  final List<ComponentTypeDefinition> typeDefinitions;
  final List<ComponentCoreType> coreTypes;
  final List<_ComponentOuterAliasScope> outerAliasScopes;
  final List<ComponentValidationError> errors;
  final Map<int, bool> _valueTypeContainsBorrowMemo = <int, bool>{};
  final Set<int> _valueTypeContainsBorrowVisiting = <int>{};
  final Map<Object, bool> _valueTypeContainsListOrStringMemo = <Object, bool>{};
  final Set<Object> _valueTypeContainsListOrStringVisiting = <Object>{};
  final Map<int, bool> _valueTypeContainsStreamOrFutureMemo = <int, bool>{};
  final Set<int> _valueTypeContainsStreamOrFutureVisiting = <int>{};

  void validateComponentTypeDefinition(
    ComponentTypeDefinition type,
    String path, {
    List<ComponentTypeDefinition>? scopedTypeDefinitions,
    List<_ComponentTypeAliasScope> outerTypeScopes =
        const <_ComponentTypeAliasScope>[],
  }) {
    final definedValue = type.definedValue;
    if (type.kind == ComponentTypeKind.definedValue && definedValue != null) {
      final size = sizes.define(
        definedValue,
        scopedTypeDefinitions ?? typeDefinitions,
      );
      if (size.byteLength >= _ElementSizes.maxSize) {
        errors.add(
          ComponentValidationError(
            path: path,
            message: 'Wasm component value type exceeds maximum byte size.',
          ),
        );
      }
      validateDefinedValueType(
        definedValue,
        path,
        scopedTypeDefinitions: scopedTypeDefinitions,
      );
      return;
    }

    final function = type.function;
    if (type.kind == ComponentTypeKind.function && function != null) {
      _validateLabels(
        function.params.map((p) => p.label),
        '$path.params',
        'function parameter',
        errors,
      );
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
    if (type.kind == ComponentTypeKind.resource && resource != null) {
      validateResourceType(resource, '$path.resource');
    }

    final component = type.component;
    if (type.kind == ComponentTypeKind.component && component != null) {
      validateComponentTypeDeclarations(
        component.declarations,
        path,
        isComponent: true,
        outerTypeScopes: outerTypeScopes,
      );
    }

    final instance = type.instance;
    if (type.kind == ComponentTypeKind.instance && instance != null) {
      validateComponentTypeDeclarations(
        instance.declarations,
        path,
        outerTypeScopes: outerTypeScopes,
      );
    }
  }

  void validateCoreTypeDefinition(
    ComponentCoreType type,
    String path, {
    List<ComponentCoreType> outerCoreTypes = const [],
  }) {
    if (type.kind == ComponentCoreTypeKind.module) {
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
    List<ComponentCoreTypeDeclaration> declarations,
    String path,
    List<ComponentCoreType> outerCoreTypes,
  ) {
    final localCoreTypeKinds = <ComponentCoreTypeKind>[];
    Map<String, Set<String>>? importNames;
    Set<String>? exportNames;
    for (var i = 0; i < declarations.length; i++) {
      final declaration = declarations[i];
      switch (declaration.kind) {
        case ComponentCoreTypeDeclarationKind.type:
          final coreType = declaration.coreType;
          if (coreType == null) {
            break;
          }
          if (coreType.kind == ComponentCoreTypeKind.module) {
            errors.add(
              ComponentValidationError(
                path: '$path.declarations[$i]',
                message:
                    'Wasm component core module type declarations cannot define core module types.',
              ),
            );
            break;
          }
          validateCoreTypeDefinition(coreType, '$path.declarations[$i]');
          if (coreType.kind == ComponentCoreTypeKind.recursive) {
            localCoreTypeKinds.addAll(coreType.types.map((t) => t.kind));
          } else {
            localCoreTypeKinds.add(coreType.kind);
          }
        case ComponentCoreTypeDeclarationKind.import:
          validateCoreModuleImportName(
            declaration.module!,
            declaration.name!,
            '$path.declarations[$i].name',
            importNames ??= <String, Set<String>>{},
          );
          validateCoreTypeDeclarationExternDescriptor(
            declaration.descriptor,
            '$path.declarations[$i].descriptor',
            localCoreTypeKinds,
          );
        case ComponentCoreTypeDeclarationKind.export:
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
        case ComponentCoreTypeDeclarationKind.alias:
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

  void validateCoreModuleImportName(
    String module,
    String name,
    String path,
    Map<String, Set<String>> seenImports,
  ) {
    final moduleImports = seenImports[module] ??= <String>{};
    if (!moduleImports.add(name)) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Wasm component duplicate core module import name $module:$name.',
        ),
      );
    }
  }

  void validateCoreModuleTypeExportName(
    ComponentCoreTypeDeclaration declaration,
    String path,
    Set<String> seenExports,
  ) {
    final name = declaration.name ?? '';
    if (!seenExports.add(name)) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Wasm component core module export name $name already defined.',
        ),
      );
    }
  }

  void validateCoreModuleTypeDeclarationAlias(
    ComponentAlias? alias,
    String path,
    List<ComponentCoreTypeKind> localCoreTypeKinds,
    List<ComponentCoreType> outerCoreTypes,
  ) {
    if (alias == null) {
      return;
    }

    if (alias.sort.kind != ComponentSortKind.core ||
        alias.sort.coreKind != ComponentCoreSortKind.type ||
        alias.target.kind != ComponentAliasTargetKind.outer) {
      return;
    }

    final typeIndex = alias.target.index;
    if (alias.target.componentDepth == 1) {
      final type = _entryAt(outerCoreTypes, typeIndex);
      if (type != null) {
        localCoreTypeKinds.add(type.kind);
      } else {
        errors.add(
          ComponentValidationError(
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
        ComponentValidationError(
          path: '$path.target',
          message: 'Unknown Wasm component core type index: $typeIndex.',
        ),
      );
      return;
    }

    localCoreTypeKinds.add(localCoreTypeKinds[typeIndex]);
  }

  void validateCoreTypeDeclarationExternDescriptor(
    ComponentCoreExternDescriptor? descriptor,
    String path,
    List<ComponentCoreTypeKind> localCoreTypeKinds,
  ) {
    final limits = descriptor?.limits;
    if (limits != null) {
      try {
        validateLimits(
          limits,
          memory: descriptor!.kind == ComponentCoreSortKind.memory,
        );
      } on FormatException catch (error) {
        errors.add(
          ComponentValidationError(
            path: path,
            message: 'Wasm component ${error.message}',
          ),
        );
      }
      return;
    }
    if (descriptor?.kind != ComponentCoreSortKind.function &&
        descriptor?.kind != ComponentCoreSortKind.tag) {
      return;
    }

    validateLocalCoreTypeIndex(
      descriptor!.typeIndex,
      path,
      localCoreTypeKinds,
      ComponentCoreTypeKind.function,
      indexDescription: 'core function type',
      targetDescription: 'a core function type',
    );
  }

  void validateLocalCoreTypeIndex(
    int? typeIndex,
    String path,
    List<ComponentCoreTypeKind> localCoreTypeKinds,
    ComponentCoreTypeKind expectedKind, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= localCoreTypeKinds.length) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Unknown Wasm component $indexDescription index: $typeIndex.',
        ),
      );
      return;
    }

    if (localCoreTypeKinds[typeIndex] != expectedKind) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Wasm component $indexDescription index $typeIndex does not refer to $targetDescription.',
        ),
      );
    }
  }

  void validateDefinedValueType(
    ComponentDefinedValueType type,
    String path, {
    List<ComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    switch (type.kind) {
      case ComponentDefinedValueTypeKind.record:
        validateNonEmptyDefinedValueType(
          type.fields.length,
          '$path.fields',
          'Wasm component record type must have at least one field.',
        );
        _validateLabels(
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
      case ComponentDefinedValueTypeKind.variant:
        validateNonEmptyDefinedValueType(
          type.cases.length,
          '$path.cases',
          'Wasm component variant type must have at least one case.',
        );
        _validateLabels(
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
      case ComponentDefinedValueTypeKind.list:
        validateComponentValueType(
          type.elementType,
          '$path.element',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
      case ComponentDefinedValueTypeKind.map:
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
            primitive == ComponentPrimitiveValueType.f32 ||
            primitive == ComponentPrimitiveValueType.f64 ||
            primitive == ComponentPrimitiveValueType.errorContext) {
          errors.add(
            ComponentValidationError(
              path: '$path.key',
              message:
                  'Wasm component map key must be bool, an integer, char, or string.',
            ),
          );
        }
        if (type.valueType == null) {
          errors.add(
            ComponentValidationError(
              path: '$path.value',
              message: 'Wasm component map value type is missing.',
            ),
          );
        }
      case ComponentDefinedValueTypeKind.fixedList:
        validateNonEmptyDefinedValueType(
          type.fixedLength!,
          '$path.length',
          'Wasm component fixed list length must be positive.',
        );
        validateComponentValueType(
          type.elementType,
          '$path.element',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
      case ComponentDefinedValueTypeKind.tuple:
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
      case ComponentDefinedValueTypeKind.flags:
        validateNonEmptyDefinedValueType(
          type.labels.length,
          '$path.flags',
          'Wasm component flags type must have at least one entry.',
        );
        validateFlagsEntryCount(type.labels.length, '$path.flags');
        _validateLabels(type.labels, '$path.flags', 'flag', errors);
      case ComponentDefinedValueTypeKind.enumeration:
        validateNonEmptyDefinedValueType(
          type.labels.length,
          '$path.enum',
          'Wasm component enum type must have at least one variant.',
        );
        _validateLabels(type.labels, '$path.enum', 'enum tag', errors);
      case ComponentDefinedValueTypeKind.option:
        validateComponentValueType(
          type.elementType,
          '$path.some',
          scopedTypeDefinitions: scopedTypeDefinitions,
        );
      case ComponentDefinedValueTypeKind.result:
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
      case ComponentDefinedValueTypeKind.stream:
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
      case ComponentDefinedValueTypeKind.future:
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
      case ComponentDefinedValueTypeKind.primitive:
        break;
      case ComponentDefinedValueTypeKind.own:
      case ComponentDefinedValueTypeKind.borrow:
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

    errors.add(ComponentValidationError(path: path, message: message));
  }

  void validateFlagsEntryCount(int length, String path) {
    if (length <= 32) {
      return;
    }

    errors.add(
      ComponentValidationError(
        path: path,
        message: 'Wasm component flags type cannot have more than 32 flags.',
      ),
    );
  }

  void validateComponentTypeDeclarations(
    List<ComponentTypeDeclaration> declarations,
    String path, {
    bool isComponent = false,
    List<_ComponentTypeAliasScope> outerTypeScopes =
        const <_ComponentTypeAliasScope>[],
  }) {
    final instances = <_ComponentInstanceExportMap?>[];
    final localTypeDefinitions = <ComponentTypeDefinition>[];
    final localCoreTypes = <ComponentCoreType>[];
    _ComponentExternNameSet? importNames;
    _ComponentExternNameSet? exportNames;
    final typeScopes = <_ComponentTypeAliasScope>[
      _ComponentTypeAliasScope(
        definitions: localTypeDefinitions,
        coreTypes: localCoreTypes,
        crossesComponentBoundary: false,
      ),
      ...outerTypeScopes,
    ];
    final contexts = <ComponentTypeDefinitionContext>[];
    final scope = ComponentTypeScope._(contexts);
    final visibility = _ExternVisibility(scope);
    void introduce(
      String name,
      ComponentExternDescriptor descriptor,
      _ComponentExternNameSet names,
      String path,
    ) {
      if (isComponent) {
        final origin = names == importNames
            ? _Exposure.imported
            : _Exposure.exported;
        switch (descriptor.kind) {
          case ComponentExternKind.componentType:
            visibility.check(
              origin,
              path,
              errors,
              type: scope.definitionContextAt(descriptor.typeIndex),
            );
            visibility.types[localTypeDefinitions.length] = origin;
          case ComponentExternKind.function:
            visibility.check(
              origin,
              path,
              errors,
              function: _componentFunctionTypeContextFromDefinitions(
                localTypeDefinitions,
                descriptor.typeIndex,
                typeScope: scope,
              ),
            );
          case ComponentExternKind.instance:
            visibility.instances[instances.length] = origin;
          default:
            break;
        }
      }
      names.validateAnnotation(
        name,
        path,
        descriptor.kind == ComponentExternKind.function
            ? _entryAt(localTypeDefinitions, descriptor.typeIndex)?.function
            : null,
        localTypeDefinitions,
        errors,
      );
      if (descriptor.kind == ComponentExternKind.instance) {
        instances.add(
          _componentImportInstanceExportTypeMap(
            descriptor,
            localTypeDefinitions,
          ),
        );
      } else if (descriptor.kind == ComponentExternKind.componentType) {
        introduceTypeDeclarationExport(descriptor, localTypeDefinitions);
        names.bind(name, localTypeDefinitions);
      }
    }

    for (var i = 0; i < declarations.length; i++) {
      final declaration = declarations[i];
      switch (declaration.kind) {
        case ComponentTypeDeclarationKind.type:
          final nestedType = declaration.type;
          if (nestedType == null) {
            break;
          }
          if (nestedType.kind == ComponentTypeKind.resource) {
            errors.add(
              ComponentValidationError(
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
        case ComponentTypeDeclarationKind.import:
          final import = declaration.import;
          if (import != null) {
            validateImportName(
              import,
              '$path.declarations[$i].import.name',
              importNames ??= _ComponentExternNameSet(),
            );
          }
          validateTypeDeclarationExternDescriptor(
            import?.descriptor,
            '$path.declarations[$i].import.descriptor',
            localTypeDefinitions,
            localCoreTypes,
          );
          if (import != null) {
            introduce(
              import.name,
              import.descriptor,
              importNames!,
              '$path.declarations[$i].import.name',
            );
          }
        case ComponentTypeDeclarationKind.export:
          final export = declaration.export;
          if (export != null) {
            validateTypeExportName(
              export,
              '$path.declarations[$i].export.name',
              exportNames ??= _ComponentExternNameSet(),
            );
          }
          final descriptor = export?.descriptor;
          validateTypeDeclarationExternDescriptor(
            descriptor,
            '$path.declarations[$i].export.descriptor',
            localTypeDefinitions,
            localCoreTypes,
          );
          if (export != null && descriptor != null) {
            introduce(
              export.name,
              descriptor,
              exportNames!,
              '$path.declarations[$i].export.name',
            );
          }
        case ComponentTypeDeclarationKind.coreType:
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
              in coreType.kind == ComponentCoreTypeKind.recursive
                  ? coreType.types
                  : [coreType]) {
            localCoreTypes.add(entry);
          }
        case ComponentTypeDeclarationKind.alias:
          final alias = declaration.alias;
          if (alias == null) {
            break;
          }
          visibility.alias(
            alias,
            localTypeDefinitions.length,
            instances.length,
          );
          validateTypeDeclarationAlias(
            alias,
            '$path.declarations[$i]',
            localTypeDefinitions,
            typeScopes,
            instances,
          );
          break;
      }
      if (isComponent && contexts.length < localTypeDefinitions.length) {
        contexts.add(
          ComponentTypeDefinitionContext(
            definition: localTypeDefinitions.last,
            typeScope: scope,
          ),
        );
      }
    }
  }

  void validateTypeDeclarationAlias(
    ComponentAlias alias,
    String path,
    List<ComponentTypeDefinition> localTypeDefinitions,
    List<_ComponentTypeAliasScope> typeScopes,
    List<_ComponentInstanceExportMap?> instances,
  ) {
    final coreType =
        alias.sort.coreKind == ComponentCoreSortKind.type &&
        alias.target.kind == ComponentAliasTargetKind.outer;
    if (!coreType &&
        alias.sort.kind != ComponentSortKind.componentType &&
        !(alias.sort.kind == ComponentSortKind.instance &&
            alias.target.kind == ComponentAliasTargetKind.export)) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Unsupported Wasm component type declaration alias sort: ${alias.sort.kind.name}.',
        ),
      );
      return;
    }

    if (alias.target.kind == ComponentAliasTargetKind.export) {
      validateComponentInstanceIndex(
        alias.target.instanceIndex,
        '$path.target',
        instances.length,
      );
      if (!validateKnownComponentInstanceExportAliasTarget(
        alias,
        path,
        instances,
      )) {
        return;
      }
      final entry = _instanceAliasEntry(alias, instances);
      if (alias.sort.kind == ComponentSortKind.instance) {
        instances.add(entry?.instanceExports);
      } else if (entry?.typeDefinition case final type?) {
        localTypeDefinitions.add(type);
      }
      return;
    }
    if (alias.target.kind != ComponentAliasTargetKind.outer) {
      return;
    }

    final componentDepth = alias.target.componentDepth;
    if (componentDepth == null ||
        componentDepth < 0 ||
        componentDepth >= typeScopes.length) {
      errors.add(
        ComponentValidationError(
          path: '$path.target',
          message: 'Unknown Wasm component type scope: $componentDepth.',
        ),
      );
      return;
    }

    final targetTypeScope = typeScopes[componentDepth];
    final typeIndex = alias.target.index;
    if (coreType) {
      final type = _entryAt(targetTypeScope.coreTypes, typeIndex);
      if (type == null) {
        errors.add(
          ComponentValidationError(
            path: '$path.target',
            message: 'Unknown Wasm component core type index: $typeIndex.',
          ),
        );
      } else {
        typeScopes.first.coreTypes.add(type);
      }
      return;
    }
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= targetTypeScope.length) {
      errors.add(
        ComponentValidationError(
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
        ComponentValidationError(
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
    _ComponentTypeAliasScope scope,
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
        : _ComponentTypeAliasScope(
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
    ComponentTypeDefinition definition,
    _ComponentTypeAliasScope scope,
    Map<(Object, int), bool> memo,
    Set<(Object, int)> visiting,
  ) {
    switch (definition.kind) {
      case ComponentTypeKind.resource:
        final resource = definition.resource;
        return resource != null;
      case ComponentTypeKind.definedValue:
        final definedValue = definition.definedValue;
        return definedValue != null &&
            componentDefinedValueTypeContainsResource(
              definedValue,
              scope,
              memo,
              visiting,
            );
      case ComponentTypeKind.function:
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
      case ComponentTypeKind.component:
        final component = definition.component;
        return component != null &&
            componentTypeDeclarationsContainResource(
              component.declarations,
              <_ComponentTypeAliasScope>[scope],
            );
      case ComponentTypeKind.instance:
        final instance = definition.instance;
        return instance != null &&
            componentTypeDeclarationsContainResource(
              instance.declarations,
              <_ComponentTypeAliasScope>[scope],
            );
    }
  }

  bool componentDefinedValueTypeContainsResource(
    ComponentDefinedValueType definedValue,
    _ComponentTypeAliasScope scope,
    Map<(Object, int), bool> memo,
    Set<(Object, int)> visiting,
  ) {
    switch (definedValue.kind) {
      case ComponentDefinedValueTypeKind.own:
      case ComponentDefinedValueTypeKind.borrow:
        return true;
      case ComponentDefinedValueTypeKind.record:
        return definedValue.fields.any(
          (field) => componentValueTypeContainsResource(
            field.type,
            scope,
            memo,
            visiting,
          ),
        );
      case ComponentDefinedValueTypeKind.variant:
        return definedValue.cases.any(
          (case_) => componentValueTypeContainsResource(
            case_.type,
            scope,
            memo,
            visiting,
          ),
        );
      case ComponentDefinedValueTypeKind.list:
      case ComponentDefinedValueTypeKind.fixedList:
      case ComponentDefinedValueTypeKind.option:
      case ComponentDefinedValueTypeKind.stream:
      case ComponentDefinedValueTypeKind.future:
        return componentValueTypeContainsResource(
          definedValue.elementType,
          scope,
          memo,
          visiting,
        );
      case ComponentDefinedValueTypeKind.tuple:
        return definedValue.types.any(
          (type) =>
              componentValueTypeContainsResource(type, scope, memo, visiting),
        );
      case ComponentDefinedValueTypeKind.map:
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
      case ComponentDefinedValueTypeKind.result:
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
      case ComponentDefinedValueTypeKind.primitive:
      case ComponentDefinedValueTypeKind.flags:
      case ComponentDefinedValueTypeKind.enumeration:
        return false;
    }
  }

  bool componentValueTypeContainsResource(
    ComponentValueType? valueType,
    _ComponentTypeAliasScope scope,
    Map<(Object, int), bool> memo,
    Set<(Object, int)> visiting,
  ) {
    if (valueType == null ||
        valueType.kind == ComponentValueTypeKind.primitive) {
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
    List<ComponentTypeDeclaration> declarations,
    List<_ComponentTypeAliasScope> outerScopes,
  ) {
    final localTypeDefinitions = <ComponentTypeDefinition>[];
    final localScope = _ComponentTypeAliasScope(
      definitions: localTypeDefinitions,
      crossesComponentBoundary: false,
    );
    final scopes = <_ComponentTypeAliasScope>[localScope, ...outerScopes];

    for (final declaration in declarations) {
      final nestedType = declaration.type;
      if (declaration.kind == ComponentTypeDeclarationKind.type &&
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
      if (declaration.kind == ComponentTypeDeclarationKind.alias &&
          alias != null &&
          alias.sort.kind == ComponentSortKind.componentType &&
          alias.target.kind == ComponentAliasTargetKind.outer) {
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
        ComponentTypeDeclarationKind.import => declaration.import?.descriptor,
        ComponentTypeDeclarationKind.export => declaration.export?.descriptor,
        _ => null,
      };
      if (componentExternDescriptorContainsResource(descriptor, localScope)) {
        return true;
      }
      if (declaration.kind == ComponentTypeDeclarationKind.import &&
          descriptor != null) {
        introduceComponentTypeImport(descriptor, localTypeDefinitions);
      } else {
        introduceTypeDeclarationExport(descriptor, localTypeDefinitions);
      }
    }

    return false;
  }

  _ComponentTypeAliasScope? typeAliasScopeAt(
    List<_ComponentTypeAliasScope> scopes,
    int componentDepth,
  ) {
    if (componentDepth < 0 || componentDepth >= scopes.length) {
      return null;
    }
    return scopes[componentDepth];
  }

  bool componentExternDescriptorContainsResource(
    ComponentExternDescriptor? descriptor,
    _ComponentTypeAliasScope localScope,
  ) {
    if (descriptor == null) {
      return false;
    }
    if (descriptor.kind == ComponentExternKind.componentType &&
        descriptor.boundKind == ComponentExternBoundKind.subtypeResource) {
      return true;
    }

    if (descriptor.kind == ComponentExternKind.value) {
      return componentValueTypeContainsResource(
        descriptor.valueType,
        localScope,
        <(Object, int), bool>{},
        <(Object, int)>{},
      );
    }

    final referencesComponentType =
        descriptor.kind == ComponentExternKind.function ||
        descriptor.kind == ComponentExternKind.component ||
        descriptor.kind == ComponentExternKind.instance ||
        (descriptor.kind == ComponentExternKind.componentType &&
            descriptor.boundKind == ComponentExternBoundKind.equality);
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
    ComponentExternDescriptor? descriptor,
    List<ComponentTypeDefinition> localTypeDefinitions,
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
    ComponentExternDescriptor descriptor,
    List<ComponentTypeDefinition> visibleTypeDefinitions,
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
    ComponentExternDescriptor? descriptor,
    String path,
    List<ComponentTypeDefinition> localTypeDefinitions,
    List<ComponentCoreType> localCoreTypes,
  ) {
    if (descriptor == null) {
      return;
    }

    switch (descriptor.kind) {
      case ComponentExternKind.function:
        validateLocalComponentTypeIndex(
          descriptor.typeIndex,
          path,
          localTypeDefinitions,
          ComponentTypeKind.function,
          indexDescription: 'function type',
          targetDescription: 'a function type',
        );
      case ComponentExternKind.component:
        validateLocalComponentTypeIndex(
          descriptor.typeIndex,
          path,
          localTypeDefinitions,
          ComponentTypeKind.component,
          indexDescription: 'component type',
          targetDescription: 'a component type',
        );
      case ComponentExternKind.instance:
        validateLocalComponentTypeIndex(
          descriptor.typeIndex,
          path,
          localTypeDefinitions,
          ComponentTypeKind.instance,
          indexDescription: 'instance type',
          targetDescription: 'an instance type',
        );
      case ComponentExternKind.coreModule:
        validateCoreModuleTypeIndex(descriptor.typeIndex, path, localCoreTypes);
      case ComponentExternKind.value:
      case ComponentExternKind.componentType:
        if (descriptor.boundKind == ComponentExternBoundKind.equality) {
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
    List<ComponentTypeDefinition> localTypeDefinitions,
  ) {
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= localTypeDefinitions.length) {
      errors.add(
        ComponentValidationError(
          path: path,
          message: 'Unknown Wasm component type index: $typeIndex.',
        ),
      );
    }
  }

  void validateLocalComponentTypeIndex(
    int? typeIndex,
    String path,
    List<ComponentTypeDefinition> localTypeDefinitions,
    ComponentTypeKind expectedKind, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= localTypeDefinitions.length) {
      errors.add(
        ComponentValidationError(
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
        ComponentValidationError(
          path: path,
          message:
              'Wasm component $indexDescription index $typeIndex does not refer to $targetDescription.',
        ),
      );
    }
  }

  void validateValueTypeDoesNotContainBorrow(
    ComponentValueType? valueType,
    String path,
    String description, {
    List<ComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    if (valueTypeContainsBorrow(
      valueType,
      scopedTypeDefinitions: scopedTypeDefinitions,
    )) {
      errors.add(
        ComponentValidationError(
          path: path,
          message: 'Wasm component $description cannot contain borrow.',
        ),
      );
    }
  }

  void validateValueTypeDoesNotContainNestedAsync(
    ComponentValueType? valueType,
    String path,
    String description, {
    List<ComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    if (valueTypeContainsStreamOrFuture(
      valueType,
      scopedTypeDefinitions: scopedTypeDefinitions,
    )) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Wasm component $description cannot contain nested async value.',
        ),
      );
    }
  }

  bool valueTypeContainsBorrow(
    ComponentValueType? valueType, {
    List<ComponentTypeDefinition>? scopedTypeDefinitions,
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
    ComponentValueType? valueType,
    List<ComponentTypeDefinition> definitions,
    Map<int, bool> memo,
    Set<int> visiting,
  ) {
    if (valueType == null ||
        valueType.kind == ComponentValueTypeKind.primitive) {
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
    if (definition.kind != ComponentTypeKind.definedValue ||
        definedValue == null) {
      visiting.remove(typeIndex);
      memo[typeIndex] = false;
      return false;
    }

    final contains = switch (definedValue.kind) {
      ComponentDefinedValueTypeKind.borrow => true,
      ComponentDefinedValueTypeKind.record => definedValue.fields.any(
        (field) => valueTypeContainsBorrowInDefinitions(
          field.type,
          definitions,
          memo,
          visiting,
        ),
      ),
      ComponentDefinedValueTypeKind.variant => definedValue.cases.any(
        (case_) => valueTypeContainsBorrowInDefinitions(
          case_.type,
          definitions,
          memo,
          visiting,
        ),
      ),
      ComponentDefinedValueTypeKind.list ||
      ComponentDefinedValueTypeKind.fixedList ||
      ComponentDefinedValueTypeKind.option ||
      ComponentDefinedValueTypeKind.stream ||
      ComponentDefinedValueTypeKind.future =>
        valueTypeContainsBorrowInDefinitions(
          definedValue.elementType,
          definitions,
          memo,
          visiting,
        ),
      ComponentDefinedValueTypeKind.tuple => definedValue.types.any(
        (type) => valueTypeContainsBorrowInDefinitions(
          type,
          definitions,
          memo,
          visiting,
        ),
      ),
      ComponentDefinedValueTypeKind.map =>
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
      ComponentDefinedValueTypeKind.result =>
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
      ComponentDefinedValueTypeKind.primitive ||
      ComponentDefinedValueTypeKind.flags ||
      ComponentDefinedValueTypeKind.enumeration ||
      ComponentDefinedValueTypeKind.own => false,
    };

    visiting.remove(typeIndex);
    memo[typeIndex] = contains;
    return contains;
  }

  bool valueTypeContainsStreamOrFuture(
    ComponentValueType? valueType, {
    List<ComponentTypeDefinition>? scopedTypeDefinitions,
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
    ComponentValueType? valueType,
    List<ComponentTypeDefinition> definitions,
    Map<int, bool> memo,
    Set<int> visiting,
  ) {
    if (valueType == null ||
        valueType.kind == ComponentValueTypeKind.primitive) {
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
    if (definition.kind != ComponentTypeKind.definedValue ||
        definedValue == null) {
      visiting.remove(typeIndex);
      memo[typeIndex] = false;
      return false;
    }

    final contains = switch (definedValue.kind) {
      ComponentDefinedValueTypeKind.stream ||
      ComponentDefinedValueTypeKind.future => true,
      ComponentDefinedValueTypeKind.record => definedValue.fields.any(
        (field) => valueTypeContainsStreamOrFutureInDefinitions(
          field.type,
          definitions,
          memo,
          visiting,
        ),
      ),
      ComponentDefinedValueTypeKind.variant => definedValue.cases.any(
        (case_) => valueTypeContainsStreamOrFutureInDefinitions(
          case_.type,
          definitions,
          memo,
          visiting,
        ),
      ),
      ComponentDefinedValueTypeKind.list ||
      ComponentDefinedValueTypeKind.fixedList ||
      ComponentDefinedValueTypeKind.option =>
        valueTypeContainsStreamOrFutureInDefinitions(
          definedValue.elementType,
          definitions,
          memo,
          visiting,
        ),
      ComponentDefinedValueTypeKind.tuple => definedValue.types.any(
        (type) => valueTypeContainsStreamOrFutureInDefinitions(
          type,
          definitions,
          memo,
          visiting,
        ),
      ),
      ComponentDefinedValueTypeKind.map =>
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
      ComponentDefinedValueTypeKind.result =>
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
      ComponentDefinedValueTypeKind.primitive ||
      ComponentDefinedValueTypeKind.flags ||
      ComponentDefinedValueTypeKind.enumeration ||
      ComponentDefinedValueTypeKind.own ||
      ComponentDefinedValueTypeKind.borrow => false,
    };

    visiting.remove(typeIndex);
    memo[typeIndex] = contains;
    return contains;
  }

  bool valueTypeContainsListOrString(
    ComponentValueType? valueType, {
    List<ComponentTypeDefinition>? scopedTypeDefinitions,
    ComponentTypeScope? typeScope,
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
    ComponentValueType? valueType,
    List<ComponentTypeDefinition> definitions,
    Map<Object, bool> memo,
    Set<Object> visiting,
    ComponentTypeScope? typeScope,
  ) {
    if (valueType == null) {
      return false;
    }

    if (valueType.kind == ComponentValueTypeKind.primitive) {
      return valueType.primitive == ComponentPrimitiveValueType.string;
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
    if (definition.kind != ComponentTypeKind.definedValue ||
        definedValue == null) {
      visiting.remove(key);
      memo[key] = false;
      return false;
    }

    final contains = switch (definedValue.kind) {
      ComponentDefinedValueTypeKind.primitive =>
        definedValue.primitive == ComponentPrimitiveValueType.string,
      ComponentDefinedValueTypeKind.list ||
      ComponentDefinedValueTypeKind.map => true,
      ComponentDefinedValueTypeKind.record => definedValue.fields.any(
        (field) => valueTypeContainsListOrStringInDefinitions(
          field.type,
          definitions,
          memo,
          visiting,
          referenceScope,
        ),
      ),
      ComponentDefinedValueTypeKind.variant => definedValue.cases.any(
        (case_) => valueTypeContainsListOrStringInDefinitions(
          case_.type,
          definitions,
          memo,
          visiting,
          referenceScope,
        ),
      ),
      ComponentDefinedValueTypeKind.fixedList ||
      ComponentDefinedValueTypeKind.option =>
        valueTypeContainsListOrStringInDefinitions(
          definedValue.elementType,
          definitions,
          memo,
          visiting,
          referenceScope,
        ),
      ComponentDefinedValueTypeKind.tuple => definedValue.types.any(
        (type) => valueTypeContainsListOrStringInDefinitions(
          type,
          definitions,
          memo,
          visiting,
          referenceScope,
        ),
      ),
      ComponentDefinedValueTypeKind.result =>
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
      ComponentDefinedValueTypeKind.flags ||
      ComponentDefinedValueTypeKind.enumeration ||
      ComponentDefinedValueTypeKind.own ||
      ComponentDefinedValueTypeKind.borrow ||
      ComponentDefinedValueTypeKind.stream ||
      ComponentDefinedValueTypeKind.future => false,
    };

    visiting.remove(key);
    memo[key] = contains;
    return contains;
  }

  void validateComponentValueType(
    ComponentValueType? valueType,
    String path, {
    List<ComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    if (valueType == null ||
        valueType.kind == ComponentValueTypeKind.primitive) {
      return;
    }

    if (scopedTypeDefinitions == null) {
      validateComponentTypeIndex(
        valueType.typeIndex,
        path,
        ComponentTypeKind.definedValue,
        indexDescription: 'value type',
        targetDescription: 'a value type',
      );
      return;
    }

    validateComponentTypeIndexInDefinitions(
      valueType.typeIndex,
      path,
      scopedTypeDefinitions,
      ComponentTypeKind.definedValue,
      indexDescription: 'value type',
      targetDescription: 'a value type',
    );
  }

  void validateComponentResourceTypeIndex(
    int? typeIndex,
    String path, {
    List<ComponentTypeDefinition>? scopedTypeDefinitions,
  }) {
    if (scopedTypeDefinitions == null) {
      validateComponentTypeIndex(
        typeIndex,
        path,
        ComponentTypeKind.resource,
        indexDescription: 'resource type',
        targetDescription: 'a resource type',
      );
      return;
    }

    validateComponentTypeIndexInDefinitions(
      typeIndex,
      path,
      scopedTypeDefinitions,
      ComponentTypeKind.resource,
      indexDescription: 'resource type',
      targetDescription: 'a resource type',
    );
  }

  void validateStreamElementType(ComponentValueType? valueType, String path) {
    if (valueType?.primitive == ComponentPrimitiveValueType.char) {
      errors.add(
        ComponentValidationError(
          path: path,
          message: 'Wasm component stream element type cannot be char.',
        ),
      );
    }
  }

  void validateResourceType(ComponentResourceDefinition type, String path) {
    final representationTypeCode = type.representationTypeCode;
    if (type.isAbstract ||
        _isSupportedResourceRepresentationTypeCode(representationTypeCode)) {
      return;
    }

    errors.add(
      ComponentValidationError(
        path: '$path.representation',
        message:
            'Unsupported Wasm component resource representation type: '
            '${_formatNullableByte(representationTypeCode)}.',
      ),
    );
  }

  void validateExternDescriptor(
    ComponentExternDescriptor? descriptor,
    String path, {
    List<ComponentTypeDefinition>? visibleTypeDefinitions,
    required List<ComponentCoreType> visibleCoreTypes,
  }) {
    if (descriptor == null) {
      return;
    }

    switch (descriptor.kind) {
      case ComponentExternKind.coreModule:
        validateCoreModuleTypeIndex(
          descriptor.typeIndex,
          '$path.type',
          visibleCoreTypes,
        );
      case ComponentExternKind.function:
        validateComponentTypeIndexInMaybeDefinitions(
          descriptor.typeIndex,
          '$path.type',
          ComponentTypeKind.function,
          visibleTypeDefinitions,
          indexDescription: 'function type',
          targetDescription: 'a function type',
        );
      case ComponentExternKind.value:
        if (descriptor.boundKind == ComponentExternBoundKind.valueType) {
          validateComponentValueType(
            descriptor.valueType,
            '$path.valueType',
            scopedTypeDefinitions: visibleTypeDefinitions,
          );
        }
      case ComponentExternKind.componentType:
        if (descriptor.boundKind == ComponentExternBoundKind.equality) {
          validateAnyComponentTypeIndexInMaybeDefinitions(
            descriptor.typeIndex,
            '$path.type',
            visibleTypeDefinitions,
          );
        }
      case ComponentExternKind.component:
        validateComponentTypeIndexInMaybeDefinitions(
          descriptor.typeIndex,
          '$path.type',
          ComponentTypeKind.component,
          visibleTypeDefinitions,
          indexDescription: 'component type',
          targetDescription: 'a component type',
        );
      case ComponentExternKind.instance:
        validateComponentTypeIndexInMaybeDefinitions(
          descriptor.typeIndex,
          '$path.type',
          ComponentTypeKind.instance,
          visibleTypeDefinitions,
          indexDescription: 'instance type',
          targetDescription: 'an instance type',
        );
    }
  }

  void validateAnyComponentTypeIndexInMaybeDefinitions(
    int? typeIndex,
    String path,
    List<ComponentTypeDefinition>? definitions,
  ) {
    if (definitions == null) {
      validateAnyComponentTypeIndex(typeIndex, path);
      return;
    }

    if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
      errors.add(
        ComponentValidationError(
          path: path,
          message: 'Unknown Wasm component type index: $typeIndex.',
        ),
      );
    }
  }

  void validateComponentTypeIndexInMaybeDefinitions(
    int? typeIndex,
    String path,
    ComponentTypeKind expectedKind,
    List<ComponentTypeDefinition>? definitions, {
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
        ComponentValidationError(
          path: path,
          message: 'Unknown Wasm component type index: $typeIndex.',
        ),
      );
    }
  }

  void validateComponentTypeIndex(
    int? typeIndex,
    String path,
    ComponentTypeKind expectedKind, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= typeDefinitions.length) {
      errors.add(
        ComponentValidationError(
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
        ComponentValidationError(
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
    List<ComponentTypeDefinition> definitions,
    ComponentTypeKind expectedKind, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Unknown Wasm component $indexDescription index: $typeIndex.',
        ),
      );
      return;
    }

    if (!componentTypeDefinitionMatches(definitions[typeIndex], expectedKind)) {
      errors.add(
        ComponentValidationError(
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
    ComponentTypeKind expectedKind,
    int typeCount, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= typeCount) {
      errors.add(
        ComponentValidationError(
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
        ComponentValidationError(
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
    ComponentDefinedValueTypeKind expectedKind,
    int typeCount, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= typeCount) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Unknown Wasm component $indexDescription index: $typeIndex.',
        ),
      );
      return;
    }

    final definition = typeDefinitions[typeIndex];
    if (definition.kind != ComponentTypeKind.definedValue ||
        definition.definedValue?.kind != expectedKind) {
      errors.add(
        ComponentValidationError(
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
    ComponentDefinedValueTypeKind expectedKind,
    List<ComponentTypeDefinition> definitions, {
    required String indexDescription,
    required String targetDescription,
  }) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Unknown Wasm component $indexDescription index: $typeIndex.',
        ),
      );
      return;
    }

    final definition = definitions[typeIndex];
    if (definition.kind != ComponentTypeKind.definedValue ||
        definition.definedValue?.kind != expectedKind) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Wasm component $indexDescription index $typeIndex does not refer to $targetDescription.',
        ),
      );
    }
  }

  bool componentTypeDefinitionMatches(
    ComponentTypeDefinition definition,
    ComponentTypeKind expectedKind,
  ) {
    return switch (expectedKind) {
      ComponentTypeKind.definedValue =>
        definition.kind == ComponentTypeKind.definedValue &&
            definition.definedValue != null,
      ComponentTypeKind.function =>
        definition.kind == ComponentTypeKind.function &&
            definition.function != null,
      ComponentTypeKind.component =>
        definition.kind == ComponentTypeKind.component &&
            definition.component != null,
      ComponentTypeKind.instance =>
        definition.kind == ComponentTypeKind.instance &&
            definition.instance != null,
      ComponentTypeKind.resource =>
        definition.kind == ComponentTypeKind.resource &&
            definition.resource != null,
    };
  }

  void validateCoreModuleTypeIndex(
    int? typeIndex,
    String path,
    List<ComponentCoreType> coreTypes,
  ) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= coreTypes.length) {
      errors.add(
        ComponentValidationError(
          path: path,
          message: 'Unknown Wasm component core module type index: $typeIndex.',
        ),
      );
      return;
    }

    if (coreTypes[typeIndex].kind != ComponentCoreTypeKind.module) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Wasm component core module type index $typeIndex does not refer to a core module type.',
        ),
      );
    }
  }

  void validateCanonicalDefinition(
    ComponentCanonicalDefinition definition,
    String path, {
    List<ComponentTypeDefinition>? visibleTypeDefinitions,
    ComponentTypeScope? visibleTypeScope,
  }) {
    if (definition.kind == ComponentCanonicalKind.lift) {
      validateComponentTypeIndexInMaybeDefinitions(
        definition.typeIndex,
        '$path.type',
        ComponentTypeKind.function,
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
      if (definition.kind == ComponentCanonicalKind.resourceNew ||
          definition.kind == ComponentCanonicalKind.resourceRep) {
        final resourceDefinition = _entryAt(
          visibleTypeDefinitions ?? typeDefinitions,
          definition.typeIndex,
        );
        if (resourceDefinition?.resource != null &&
            (resourceDefinition!.resource!.isAbstract ||
                !typeDefinitions.contains(resourceDefinition))) {
          errors.add(
            ComponentValidationError(
              path: '$path.type',
              message:
                  'Wasm component canonical ${definition.kind.name} requires a locally-defined resource type.',
            ),
          );
        }
      }
    }

    if (definition.kind == ComponentCanonicalKind.contextGet ||
        definition.kind == ComponentCanonicalKind.contextSet) {
      final contextIndex = definition.contextIndex;
      if (contextIndex == null || contextIndex >= 2) {
        errors.add(
          ComponentValidationError(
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
    );
    validateComponentValueType(
      definition.result?.valueType,
      '$path.result',
      scopedTypeDefinitions: visibleTypeDefinitions,
    );
    if (definition.kind == ComponentCanonicalKind.taskReturn) {
      validateValueTypeDoesNotContainBorrow(
        definition.result?.valueType,
        '$path.result',
        'task.return result type',
        scopedTypeDefinitions: visibleTypeDefinitions,
      );
    }
  }

  void validateCanonicalOptions(
    List<ComponentCanonicalOption> options,
    String path,
  ) {
    final seenKinds = <ComponentCanonicalOptionKind>{};
    ComponentCanonicalOptionKind? stringEncoding;

    for (var i = 0; i < options.length; i++) {
      final optionKind = options[i].kind;
      if (canonicalOptionIsStringEncoding(optionKind)) {
        if (stringEncoding == null) {
          stringEncoding = optionKind;
          continue;
        }

        errors.add(
          ComponentValidationError(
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
          ComponentValidationError(
            path: '$path[$i]',
            message:
                'Duplicate Wasm component canonical option: ${optionKind.name}.',
          ),
        );
      }
    }
  }

  void validateCanonicalAllowedOptions(
    ComponentCanonicalDefinition definition,
    String path,
  ) {
    for (var i = 0; i < definition.options.length; i++) {
      final optionKind = definition.options[i].kind;
      if (definition.kind == ComponentCanonicalKind.taskReturn &&
          !canonicalTaskReturnAllowsOption(optionKind)) {
        errors.add(
          ComponentValidationError(
            path: '$path.options[$i]',
            message:
                'Wasm component task.return cannot use ${optionKind.name} option.',
          ),
        );
      }

      if (definition.kind == ComponentCanonicalKind.lower &&
          canonicalLowerDisallowsOption(optionKind)) {
        errors.add(
          ComponentValidationError(
            path: '$path.options[$i]',
            message:
                'Wasm component canon lower cannot use ${optionKind.name} option.',
          ),
        );
      }

      if (canonicalDefinitionUsesStreamOrFutureCopy(definition.kind) &&
          !canonicalStreamOrFutureCopyAllowsOption(optionKind)) {
        errors.add(
          ComponentValidationError(
            path: '$path.options[$i]',
            message:
                'Wasm component stream or future copy cannot use ${optionKind.name} option.',
          ),
        );
      }
    }
  }

  bool canonicalTaskReturnAllowsOption(ComponentCanonicalOptionKind kind) {
    return canonicalOptionIsStringEncoding(kind) ||
        kind == ComponentCanonicalOptionKind.memory;
  }

  bool canonicalLowerDisallowsOption(ComponentCanonicalOptionKind kind) {
    return kind == ComponentCanonicalOptionKind.postReturn ||
        kind == ComponentCanonicalOptionKind.callback;
  }

  bool canonicalStreamOrFutureCopyAllowsOption(
    ComponentCanonicalOptionKind kind,
  ) {
    return canonicalOptionIsStringEncoding(kind) ||
        kind == ComponentCanonicalOptionKind.memory ||
        kind == ComponentCanonicalOptionKind.realloc ||
        kind == ComponentCanonicalOptionKind.async;
  }

  // Compute both sides from the same flattening. Only async lower uses the
  // smaller parameter limit and passes a result pointer for every result.
  _ComponentCoreFunctionType? validateCanonicalSignature(
    ComponentCanonicalDefinition definition,
    String path,
    List<ComponentFunctionTypeContext?> functionTypes,
    List<ComponentTypeDefinition> definitions,
    ComponentTypeScope typeScope,
    _CoreIndexSpace core,
  ) {
    final options = {
      for (final option in definition.options) option.kind: option.index,
    };
    final memory = options[ComponentCanonicalOptionKind.memory];
    final address = core.address(memory);
    final realloc = options[ComponentCanonicalOptionKind.realloc];
    final callback = options[ComponentCanonicalOptionKind.callback];
    final isAsync = definition.isAsync;
    final lift = definition.kind == ComponentCanonicalKind.lift;
    final lower = definition.kind == ComponentCanonicalKind.lower;
    void error(String field, String message) {
      errors.add(
        ComponentValidationError(
          path: '$path.$field',
          message: 'Wasm component $message.',
        ),
      );
    }

    void checkOption(
      int? index,
      String name,
      List<int> parameters,
      List<int> results,
    ) {
      final type = core.function(index);
      if (type != null &&
          (!_sameCoreCodes(type.params, parameters) ||
              !_sameCoreCodes(type.results, results))) {
        error(
          'options',
          'canonical option `$name` uses a core function with an incorrect signature',
        );
      }
    }

    if (realloc != null && address != null) {
      checkOption(
        realloc,
        'realloc',
        [address, address, address, address],
        [address],
      );
    }
    if (callback != null && lift) {
      if (!isAsync) error('options', 'callback requires the async option');
      checkOption(callback, 'callback', const [0x7f, 0x7f, 0x7f], const [0x7f]);
    }
    if (!lift && !lower) return null;
    final context = lift
        ? _componentFunctionTypeContextFromDefinitions(
            definitions,
            definition.typeIndex,
            typeScope: typeScope,
          )
        : _entryAt(functionTypes, definition.functionIndex);
    if (context == null) return null;
    final type = context.functionType;
    if (isAsync && !type.isAsync) {
      error('options', 'async option requires an async function type');
    }
    bool dynamicValue(ComponentValueType? value) =>
        valueTypeContainsListOrString(
          value,
          scopedTypeDefinitions: context.typeDefinitions,
          typeScope: context.typeScope,
        );
    final dynamicParams = type.params.any((p) => dynamicValue(p.type));
    final dynamicResult = dynamicValue(type.result);
    final params = <int>[];
    final paramLimit = lower && isAsync ? 4 : 16;
    List<int>? flatten(ComponentValueType value) => flatCoreTypeCodes(
      value,
      context.typeScope,
      definitions: context.typeDefinitions,
      addressTypeCode: address ?? 0x7f,
    );
    for (final param in type.params) {
      final codes = flatten(param.type);
      if (codes == null) return null;
      params.addAll(codes);
      if (params.length > paramLimit) break;
    }
    final results = type.result == null ? <int>[] : flatten(type.result!);
    if (results == null) return null;
    final indirectParams = params.length > paramLimit;
    final indirectResults = results.length > (isAsync ? (lift ? 16 : 0) : 1);
    final needsMemory =
        indirectParams || indirectResults || dynamicParams || dynamicResult;
    final needsAllocation = lift
        ? (indirectParams || dynamicParams)
        : dynamicResult;
    if (needsMemory && memory == null && realloc == null) {
      error(
        'options',
        lift && (dynamicResult || indirectResults)
            ? 'canon lift result lowering requires a memory option'
            : lower && (dynamicParams || indirectParams)
            ? 'canon lower parameter lowering requires a memory option'
            : 'canon ${definition.kind.name} requires a memory option',
      );
    }
    if (needsAllocation && realloc == null) {
      error(
        'options',
        lift
            ? 'canon lift parameter lifting requires a realloc option'
            : 'canon lower result lifting requires a realloc option',
      );
    }
    if (needsMemory && address == null) return null;
    final coreParams = indirectParams ? [address!] : params;
    if (lower) {
      if (indirectResults) coreParams.add(address!);
      return (
        params: coreParams,
        results: isAsync
            ? const [0x7f]
            : indirectResults
            ? const <int>[]
            : results,
      );
    }
    final coreResults = isAsync
        ? (callback == null ? const <int>[] : const [0x7f])
        : indirectResults
        ? [address!]
        : results;
    checkOption(
      options[ComponentCanonicalOptionKind.postReturn],
      'post-return',
      coreResults,
      const [],
    );
    final target = core.function(definition.coreFunctionIndex);
    if (target != null) {
      void match(String name, List<int> expected, List<int> actual) {
        if (!_sameCoreCodes(expected, actual)) {
          error(
            'coreFunction',
            'lowered $name types `${coreCodeNames(expected)}` do not match $name types `${coreCodeNames(actual)}`',
          );
        }
      }

      match('parameter', coreParams, target.params);
      match('result', coreResults, target.results);
    }
    return (params: coreParams, results: coreResults);
  }

  List<String> coreCodeNames(List<int> types) => [
    for (final t in types)
      switch (t) {
        0x7f => 'I32',
        0x7e => 'I64',
        0x7d => 'F32',
        0x7c => 'F64',
        0x7b => 'V128',
        _ => '0x${t.toRadixString(16)}',
      },
  ];

  bool canonicalStreamOrFutureReadRequiresRealloc(
    ComponentCanonicalDefinition definition,
    List<ComponentTypeDefinition> visibleTypeDefinitions,
    ComponentTypeScope? typeScope,
  ) {
    if (definition.kind != ComponentCanonicalKind.streamRead &&
        definition.kind != ComponentCanonicalKind.futureRead) {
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
    ComponentCanonicalDefinition definition,
    String path, {
    List<ComponentTypeDefinition>? visibleTypeDefinitions,
    ComponentTypeScope? visibleTypeScope,
  }) {
    final hasMemory = canonicalOptionsContain(
      definition.options,
      ComponentCanonicalOptionKind.memory,
    );
    final hasAsync = canonicalOptionsContain(
      definition.options,
      ComponentCanonicalOptionKind.async,
    );
    final hasPostReturn = canonicalOptionsContain(
      definition.options,
      ComponentCanonicalOptionKind.postReturn,
    );
    final hasRealloc = canonicalOptionsContain(
      definition.options,
      ComponentCanonicalOptionKind.realloc,
    );

    if (!hasMemory &&
        canonicalDefinitionRequiresMemoryOption(definition.kind)) {
      errors.add(
        ComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component ${canonicalDefinitionDescription(definition.kind)} requires a memory option.',
        ),
      );
    }

    final result = definition.result?.valueType;
    if (!hasMemory &&
        definition.kind == ComponentCanonicalKind.taskReturn &&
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
        ComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component task.return result type requires a memory option.',
        ),
      );
    }

    if (hasRealloc && !hasMemory) {
      errors.add(
        ComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component canonical definition with a realloc option requires a memory option.',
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
        ComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component stream or future read definition with a dynamic element type requires a realloc option.',
        ),
      );
    }

    if (!hasRealloc &&
        canonicalDefinitionRequiresReallocOption(definition.kind)) {
      errors.add(
        ComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component ${canonicalDefinitionDescription(definition.kind)} requires a realloc option.',
        ),
      );
    }

    if (hasAsync && canonicalDefinitionDisallowsAsyncOption(definition.kind)) {
      errors.add(
        ComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component ${canonicalDefinitionDescription(definition.kind)} cannot use async option.',
        ),
      );
    }

    if (hasAsync && hasPostReturn) {
      errors.add(
        ComponentValidationError(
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
        ComponentValidationError(
          path: '$path.options',
          message:
              'Wasm component stream or future copy definition with an element type requires a memory option.',
        ),
      );
    }
  }

  ComponentDefinedValueType? canonicalStreamOrFutureType(
    ComponentCanonicalDefinition definition,
    List<ComponentTypeDefinition> visibleTypeDefinitions,
  ) {
    final typeIndex = definition.typeIndex;
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= visibleTypeDefinitions.length) {
      return null;
    }

    final typeDefinition = visibleTypeDefinitions[typeIndex];
    if (typeDefinition.kind != ComponentTypeKind.definedValue) {
      return null;
    }

    final definedValue = typeDefinition.definedValue;
    if (definedValue == null) {
      return null;
    }

    final expectedKind = switch (definition.kind) {
      ComponentCanonicalKind.streamRead || ComponentCanonicalKind.streamWrite =>
        ComponentDefinedValueTypeKind.stream,
      ComponentCanonicalKind.futureRead || ComponentCanonicalKind.futureWrite =>
        ComponentDefinedValueTypeKind.future,
      _ => null,
    };
    if (definedValue.kind != expectedKind) {
      return null;
    }

    return definedValue;
  }

  bool canonicalOptionsContain(
    List<ComponentCanonicalOption> options,
    ComponentCanonicalOptionKind kind,
  ) {
    return options.any((option) => option.kind == kind);
  }

  String canonicalDefinitionDescription(ComponentCanonicalKind kind) {
    return switch (kind) {
      ComponentCanonicalKind.errorContextNew => 'error-context.new',
      ComponentCanonicalKind.errorContextDebugMessage =>
        'error-context.debug-message',
      _ => kind.name,
    };
  }

  bool canonicalOptionIsStringEncoding(
    ComponentCanonicalOptionKind optionKind,
  ) {
    return optionKind == ComponentCanonicalOptionKind.stringEncodingUtf8 ||
        optionKind == ComponentCanonicalOptionKind.stringEncodingUtf16 ||
        optionKind == ComponentCanonicalOptionKind.stringEncodingLatin1Utf16;
  }

  void validateDefinitionEvents(
    List<_ComponentDefinitionEvent> events, {
    required List<ComponentImport> imports,
    required List<ComponentExport> exports,
    required List<ComponentCoreInstance> coreInstances,
    required List<_CoreDefinition> coreModules,
    required List<ComponentInstance> instances,
    required List<ComponentAlias> aliases,
    required List<ComponentCanonicalDefinition> canonicalDefinitions,
    required List<Component> components,
    required List<ComponentStart> starts,
    required List<ComponentValueDefinition> valueDefinitions,
  }) {
    final functionTypes = <ComponentFunctionType?>[];
    final core = _CoreIndexSpace();
    final coreTypeScope = core.types;
    final visibleCoreTypes = coreTypeScope.types;
    final functionTypeContexts = <ComponentFunctionTypeContext?>[];
    final valueEntries = <_ComponentValueIndexEntry>[];
    final instanceExportMaps = <_ComponentInstanceExportMap?>[];
    final componentIndexEntries = <Component?>[];
    final componentSignatures = <_ComponentSignature?>[];
    _ComponentExternNameSet? importNames;
    _ComponentExternNameSet? exportNames;
    final visibleTypeDefinitions = <ComponentTypeDefinition>[];
    final visibleTypeDefinitionContexts = <ComponentTypeDefinitionContext>[];
    final visibleTypeScope = ComponentTypeScope._(
      visibleTypeDefinitionContexts,
      [for (final scope in outerAliasScopes) scope.typeScope],
    );
    final visibility = _ExternVisibility(visibleTypeScope);
    var decodedTypeDefinitionCount = 0;

    void addVisibleType(
      ComponentTypeDefinition definition, {
      ComponentTypeDefinitionContext? context,
    }) {
      visibleTypeDefinitions.add(definition);
      visibleTypeDefinitionContexts.add(
        context ??
            ComponentTypeDefinitionContext(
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
          outerTypeScopes: <_ComponentTypeAliasScope>[
            _ComponentTypeAliasScope(
              definitions: visibleTypeDefinitions,
              crossesComponentBoundary: false,
              typeScope: visibleTypeScope,
              coreTypes: visibleCoreTypes,
            ),
            for (final outerScope in outerAliasScopes)
              _ComponentTypeAliasScope(
                definitions: outerScope.typeDefinitions,
                crossesComponentBoundary: true,
                typeScope: outerScope.typeScope,
                coreTypes: outerScope.coreTypes.types,
              ),
          ],
        );
        addVisibleType(typeDefinitions[definitionIndex]);
        decodedTypeDefinitionCount++;
      }
    }

    var componentCount = 0;
    var instanceCount = 0;
    for (final event in events) {
      switch (event.kind) {
        case _ComponentDefinitionEventKind.import:
          final import = imports[event.index];
          validateImportName(
            import,
            'import[${event.index}].name',
            importNames ??= _ComponentExternNameSet(),
          );
          final descriptor = import.descriptor;
          validateExternDescriptor(
            descriptor,
            'import[${event.index}].descriptor',
            visibleCoreTypes: visibleCoreTypes,
            visibleTypeDefinitions: visibleTypeDefinitions,
          );
          importNames.validateAnnotation(
            import.name,
            'import[${event.index}].name',
            descriptor.kind == ComponentExternKind.function
                ? _entryAt(
                    visibleTypeDefinitions,
                    descriptor.typeIndex,
                  )?.function
                : null,
            visibleTypeDefinitions,
            errors,
          );
          ComponentValueType? equalityValueType;
          if (descriptor.kind == ComponentExternKind.value &&
              descriptor.boundKind == ComponentExternBoundKind.equality) {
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
          if (descriptor.kind == ComponentExternKind.function) {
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
          } else if (descriptor.kind == ComponentExternKind.value) {
            valueEntries.add(
              _ComponentValueIndexEntry(
                originPath: 'import[${event.index}]',
                type: descriptor.boundKind == ComponentExternBoundKind.equality
                    ? equalityValueType
                    : descriptor.valueType,
                typeScope:
                    descriptor.boundKind == ComponentExternBoundKind.equality &&
                        descriptor.valueIndex != null &&
                        descriptor.valueIndex! >= 0 &&
                        descriptor.valueIndex! < valueEntries.length
                    ? valueEntries[descriptor.valueIndex!].typeScope
                    : visibleTypeScope,
              ),
            );
          } else if (descriptor.kind == ComponentExternKind.coreModule) {
            core.modules.add(coreTypeScope.module(descriptor.typeIndex));
          } else if (descriptor.kind == ComponentExternKind.component) {
            componentIndexEntries.add(null);
            componentSignatures.add(
              _componentImportSignature(descriptor, visibleTypeScope),
            );
            componentCount++;
          } else if (descriptor.kind == ComponentExternKind.instance) {
            instanceExportMaps.add(
              _componentImportInstanceExportTypeMap(
                descriptor,
                visibleTypeDefinitions,
                visibleTypeScope: visibleTypeScope,
              ),
            );
            instanceCount++;
          } else if (descriptor.kind == ComponentExternKind.componentType) {
            final introduced = _componentTypeImportDefinitionIntroducedBy(
              descriptor,
              visibleTypeDefinitions,
            );
            if (introduced != null) {
              addVisibleType(
                introduced,
                context:
                    descriptor.boundKind == ComponentExternBoundKind.equality
                    ? visibleTypeScope.definitionContextAt(descriptor.typeIndex)
                    : null,
              );
              importNames.bind(import.name, visibleTypeDefinitions);
            }
          }
          final importPath = 'import[${event.index}]';
          if (descriptor.kind == ComponentExternKind.componentType) {
            visibility.check(
              _Exposure.imported,
              importPath,
              errors,
              type: visibleTypeScope.definitionContextAt(descriptor.typeIndex),
            );
            visibility.types[visibleTypeDefinitions.length - 1] =
                _Exposure.imported;
          } else if (descriptor.kind == ComponentExternKind.function) {
            visibility.check(
              _Exposure.imported,
              importPath,
              errors,
              function: functionTypeContexts.last,
            );
          } else if (descriptor.kind == ComponentExternKind.instance) {
            visibility.check(
              _Exposure.imported,
              importPath,
              errors,
              instance: instanceExportMaps.last,
            );
            visibility.expose(
              instanceCount - 1,
              _Exposure.imported,
              instanceExportMaps.last,
            );
          }
        case _ComponentDefinitionEventKind.export:
          final export = exports[event.index];
          validateExportName(
            export,
            'export[${event.index}].name',
            exportNames ??= _ComponentExternNameSet(),
          );
          validateExternDescriptor(
            export.descriptor,
            'export[${event.index}].descriptor',
            visibleCoreTypes: visibleCoreTypes,
            visibleTypeDefinitions: visibleTypeDefinitions,
          );
          final function = _exportFunctionContext(
            export,
            visibleTypeScope,
            functionTypeContexts,
          );
          final ascribed = _ascribedInstance(export, visibleTypeScope);
          final exportPath = 'export[${event.index}]';
          if (export.descriptor case final descriptor?) {
            final expected = _componentSortIndexForExternDescriptor(descriptor);
            final relation = _ComponentTypeRelation();
            final actual = _entryAt(functionTypeContexts, export.sort.index);
            final actualModule = _entryAt(core.modules, export.sort.index);
            final compatible =
                expected.kind == export.sort.kind &&
                expected.coreKind == export.sort.coreKind &&
                switch (expected.kind) {
                  ComponentSortKind.function =>
                    function?.typeScope == null ||
                        actual?.typeScope == null ||
                        relation.function(
                              function!.functionType,
                              actual!.functionType,
                              function.typeScope!,
                              actual.typeScope!,
                            ) ==
                            null,
                  ComponentSortKind.instance =>
                    relation.instance(
                          ascribed,
                          _componentExportMapAt(
                            instanceExportMaps,
                            export.sort.index,
                          ),
                        ) ==
                        null,
                  ComponentSortKind.componentType => relation.typeBound(
                    descriptor,
                    visibleTypeScope,
                    export.sort.index,
                  ),
                  ComponentSortKind.component =>
                    relation.component(
                          _componentImportSignature(
                            descriptor,
                            visibleTypeScope,
                          ),
                          _entryAt(componentSignatures, export.sort.index),
                        ) ==
                        null,
                  ComponentSortKind.core =>
                    actualModule == null ||
                        coreTypeScope
                                .module(descriptor.typeIndex)
                                ?.mismatch(actualModule) ==
                            null,
                  ComponentSortKind.value => true,
                };
            if (!compatible) {
              errors.add(
                ComponentValidationError(
                  path: '$exportPath.descriptor',
                  message:
                      'Wasm component ascribed type of export is not compatible.',
                ),
              );
            }
          }
          exportNames.validateAnnotation(
            export.name,
            '$exportPath.name',
            function?.functionType,
            visibleTypeDefinitions,
            errors,
          );
          validateExportDefinition(
            export,
            'export[${event.index}]',
            exportedFunction: function,
            functionTypes: functionTypes,
            functionTypeContexts: functionTypeContexts,
            valueEntries: valueEntries,
            core: core,
            visibleTypeDefinitions: visibleTypeDefinitions,
            componentCount: componentCount,
            instanceCount: instanceCount,
          );
          if (export.sort.kind == ComponentSortKind.component) {
            componentIndexEntries.add(
              _componentAt(componentIndexEntries, export.sort.index),
            );
            componentSignatures.add(
              _entryAt(componentSignatures, export.sort.index),
            );
            componentCount++;
          } else if (export.sort.kind == ComponentSortKind.instance) {
            final actual = _componentExportMapAt(
              instanceExportMaps,
              export.sort.index,
            );
            instanceExportMaps.add(ascribed ?? actual);
            instanceCount++;
          } else if (export.sort.kind == ComponentSortKind.core &&
              export.sort.coreKind != null) {
            core.reexport(export.sort.coreKind!, export.sort.index);
          } else if (export.sort.kind == ComponentSortKind.componentType) {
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
              exportNames.bind(export.name, visibleTypeDefinitions);
            }
          }
          if (export.sort.kind == ComponentSortKind.componentType) {
            visibility.check(
              _Exposure.exported,
              exportPath,
              errors,
              type: visibleTypeScope.definitionContextAt(export.sort.index),
            );
            visibility.types[visibleTypeDefinitions.length - 1] =
                _Exposure.exported;
          } else if (export.sort.kind == ComponentSortKind.function) {
            visibility.check(
              _Exposure.exported,
              exportPath,
              errors,
              function: function,
            );
          } else if (export.sort.kind == ComponentSortKind.instance) {
            visibility.check(
              _Exposure.exported,
              exportPath,
              errors,
              instance: instanceExportMaps.last,
            );
            visibility.expose(
              instanceCount - 1,
              _Exposure.exported,
              instanceExportMaps.last,
            );
          }
        case _ComponentDefinitionEventKind.coreType:
          final type = coreTypes[event.index];
          validateCoreTypeDefinition(
            type,
            'coreType[${event.index}]',
            outerCoreTypes: visibleCoreTypes,
          );
          coreTypeScope.define(type);
        case _ComponentDefinitionEventKind.coreModule:
          final definition = coreModules[event.index];
          final path = 'coreModule[${event.index}]';
          final importNames = <String, Set<String>>{};
          for (final import in definition.module.imports) {
            validateCoreModuleImportName(
              import.module,
              import.name,
              path,
              importNames,
            );
          }
          try {
            definition.compiled;
          } on FormatException catch (error) {
            errors.add(
              ComponentValidationError(path: path, message: error.message),
            );
          } on UnsupportedError catch (error) {
            errors.add(
              ComponentValidationError(path: path, message: error.toString()),
            );
          }
          core.modules.add(definition.moduleType);
        case _ComponentDefinitionEventKind.coreInstance:
          final coreInstance = coreInstances[event.index];
          validateCoreInstanceDefinition(
            coreInstance,
            'coreInstance[${event.index}]',
            core: core,
          );
        case _ComponentDefinitionEventKind.component:
          final childTypeScope = ComponentTypeScope._(
            List<ComponentTypeDefinitionContext>.unmodifiable(
              visibleTypeDefinitionContexts,
            ),
            visibleTypeScope._outerScopes,
          );
          final childOuterAliasScopes = <_ComponentOuterAliasScope>[
            _ComponentOuterAliasScope(
              typeDefinitions: List<ComponentTypeDefinition>.unmodifiable(
                visibleTypeDefinitions,
              ),
              typeScope: childTypeScope,
              coreTypes: coreTypeScope.snapshot(),
              coreModules: List.unmodifiable(core.modules),
              componentCount: componentCount,
              components: List.unmodifiable(componentIndexEntries),
              componentSignatures: List.unmodifiable(componentSignatures),
            ),
            ...outerAliasScopes,
          ];
          final child = components[event.index]._withOuterAliasScopes(
            childOuterAliasScopes,
          );
          for (final error in child._validate(allowNestedNames, sizes)) {
            errors.add(
              ComponentValidationError(
                path: 'component[${event.index}].${error.path}',
                message: error.message,
              ),
            );
          }
          componentIndexEntries.add(child);
          componentSignatures.add(_componentSignature(child));
          componentCount++;
        case _ComponentDefinitionEventKind.instance:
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
            core: core,
            componentIndexEntries: componentIndexEntries,
            componentSignatures: componentSignatures,
            componentCount: componentCount,
            instanceCount: instanceCount,
          );
          instanceExportMaps.add(
            componentInstanceExportMap(
              instance,
              modules: core.modules,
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
        case _ComponentDefinitionEventKind.typeCount:
          validateDecodedTypeDefinitionsTo(event.index);
        case _ComponentDefinitionEventKind.type:
          validateTypeDefinitionFunctionIndexes(
            typeDefinitions[event.index],
            'type[${event.index}]',
            core: core,
          );
        case _ComponentDefinitionEventKind.alias:
          final alias = aliases[event.index];
          final currentOuterAliasScope = _ComponentOuterAliasScope(
            typeDefinitions: visibleTypeDefinitions,
            typeScope: visibleTypeScope,
            coreTypes: coreTypeScope,
            coreModules: core.modules,
            componentCount: componentCount,
          );
          final aliasIsValid = validateAliasDefinition(
            alias,
            'alias[${event.index}]',
            core: core,
            instanceCount: instanceCount,
            instanceExportMaps: instanceExportMaps,
            currentOuterAliasScope: currentOuterAliasScope,
          );
          if (!aliasIsValid) {
            break;
          }
          visibility.alias(alias, visibleTypeDefinitions.length, instanceCount);
          final knownAliasEntry = _instanceAliasEntry(
            alias,
            instanceExportMaps,
          );
          final sort = alias.sort;
          if (sort.kind == ComponentSortKind.core && sort.coreKind != null) {
            if (sort.coreKind == ComponentCoreSortKind.type) {
              final source = outerAliasScopeAt(
                alias.target.componentDepth!,
                currentOuterAliasScope,
              )!;
              coreTypeScope.alias(source.coreTypes, alias.target.index!);
            } else if (sort.coreKind == ComponentCoreSortKind.module) {
              final source = alias.target.kind == ComponentAliasTargetKind.outer
                  ? outerAliasScopeAt(
                      alias.target.componentDepth!,
                      currentOuterAliasScope,
                    )
                  : null;
              core.modules.add(
                knownAliasEntry?.module ??
                    _entryAt(
                      source?.coreModules ?? const [],
                      alias.target.index,
                    ),
              );
            } else if (sort.coreKind == ComponentCoreSortKind.instance) {
              core.instances.add(null);
            } else {
              final exports = _entryAt(
                core.instances,
                alias.target.coreInstanceIndex,
              );
              final name = alias.target.name;
              final item = exports?[name];
              if (exports != null && item?.kind != sort.coreKind) {
                final index = alias.target.coreInstanceIndex;
                final kind = _coreKind(sort.coreKind!);
                final message = item == null
                    ? 'core instance $index has no export named `$name`'
                    : 'export `$name` for core instance $index is not a $kind';
                errors.add(
                  ComponentValidationError(
                    path: 'alias[${event.index}].target',
                    message: 'Wasm component $message.',
                  ),
                );
              }
              core.add(sort.coreKind!, item);
            }
          }
          if (sort.kind == ComponentSortKind.function) {
            functionTypes.add(knownAliasEntry?.function);
            functionTypeContexts.add(knownAliasEntry?.functionContext);
          } else if (sort.kind == ComponentSortKind.value) {
            valueEntries.add(
              _ComponentValueIndexEntry(
                originPath: 'alias[${event.index}]',
                type: knownAliasEntry?.value,
                typeScope: knownAliasEntry?.valueTypeScope,
              ),
            );
          } else if (sort.kind == ComponentSortKind.component) {
            final depth = alias.target.componentDepth;
            final outerComponents =
                alias.target.kind != ComponentAliasTargetKind.outer
                ? const <Component?>[]
                : depth == 0
                ? componentIndexEntries
                : depth != null && depth > 0 && depth <= outerAliasScopes.length
                ? outerAliasScopes[depth - 1].components
                : const <Component?>[];
            componentIndexEntries.add(
              knownAliasEntry?.component ??
                  _componentAt(outerComponents, alias.target.index),
            );
            final outerSignatures =
                alias.target.kind != ComponentAliasTargetKind.outer
                ? const <_ComponentSignature?>[]
                : depth == 0
                ? componentSignatures
                : depth != null && depth > 0 && depth <= outerAliasScopes.length
                ? outerAliasScopes[depth - 1].componentSignatures
                : const <_ComponentSignature?>[];
            componentSignatures.add(
              knownAliasEntry?.componentSignature ??
                  _entryAt(outerSignatures, alias.target.index),
            );
            componentCount++;
          } else if (sort.kind == ComponentSortKind.instance) {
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
        case _ComponentDefinitionEventKind.canonical:
          final definition = canonicalDefinitions[event.index];
          validateCanonicalDefinition(
            definition,
            'canonical[${event.index}]',
            visibleTypeDefinitions: visibleTypeDefinitions,
            visibleTypeScope: visibleTypeScope,
          );
          if (definition.kind == ComponentCanonicalKind.lift) {
            validateCoreSortIndex(
              definition.coreFunctionIndex,
              'canonical[${event.index}].coreFunction',
              ComponentCoreSortKind.function,
              core,
            );
          }
          if (definition.kind == ComponentCanonicalKind.lower) {
            validateComponentFunctionIndex(
              definition.functionIndex,
              'canonical[${event.index}].function',
              functionTypes.length,
            );
          }
          validateCanonicalOptionIndexSpaces(
            definition.options,
            'canonical[${event.index}].options',
            core,
          );
          validateCanonicalDirectCoreIndexSpaces(
            definition,
            'canonical[${event.index}]',
            core,
            visibleCoreTypes,
          );
          validateCanonicalDirectTypeIndexSpaces(
            definition,
            'canonical[${event.index}]',
            visibleTypeDefinitions,
          );
          final signature = validateCanonicalSignature(
            definition,
            'canonical[${event.index}]',
            functionTypeContexts,
            visibleTypeDefinitions,
            visibleTypeScope,
            core,
          );
          if (canonicalDefinitionIntroducesCoreFunction(definition.kind)) {
            core.add(
              ComponentCoreSortKind.function,
              _CoreItem(
                ComponentCoreSortKind.function,
                signature:
                    signature ??
                    canonicalCoreFunctionType(
                      definition,
                      visibleTypeDefinitions,
                      core,
                    ),
              ),
            );
          }
          if (definition.kind == ComponentCanonicalKind.lift) {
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
        case _ComponentDefinitionEventKind.start:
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
              (type) => _ComponentValueIndexEntry(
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
        case _ComponentDefinitionEventKind.value:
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
              ComponentValidationError(
                path: 'value[${event.index}].type',
                message:
                    'Wasm component static value type cannot contain own, borrow, future, stream, or error-context.',
              ),
            );
          }
          valueEntries.add(
            _ComponentValueIndexEntry(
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
    ComponentValueType? type,
    ComponentTypeScope scope, [
    Set<ComponentTypeDefinitionContext>? visiting,
  ]) {
    if (type == null) {
      return false;
    }
    if (type.primitive != null) {
      return type.primitive == ComponentPrimitiveValueType.errorContext;
    }
    final context = scope.definitionContextAt(type.typeIndex);
    final defined = context?.definition.definedValue;
    if (context == null || defined == null) {
      return false;
    }
    final active = visiting ?? <ComponentTypeDefinitionContext>{};
    if (!active.add(context)) {
      return false;
    }
    bool contains(ComponentValueType? child) =>
        staticValueTypeContainsRuntimeValue(child, context.typeScope, active);
    try {
      return switch (defined.kind) {
        ComponentDefinedValueTypeKind.own ||
        ComponentDefinedValueTypeKind.borrow ||
        ComponentDefinedValueTypeKind.stream ||
        ComponentDefinedValueTypeKind.future => true,
        ComponentDefinedValueTypeKind.primitive =>
          defined.primitive == ComponentPrimitiveValueType.errorContext,
        ComponentDefinedValueTypeKind.record => defined.fields.any(
          (field) => contains(field.type),
        ),
        ComponentDefinedValueTypeKind.variant => defined.cases.any(
          (case_) => contains(case_.type),
        ),
        ComponentDefinedValueTypeKind.list ||
        ComponentDefinedValueTypeKind.fixedList ||
        ComponentDefinedValueTypeKind.option => contains(defined.elementType),
        ComponentDefinedValueTypeKind.map =>
          contains(defined.keyType) || contains(defined.valueType),
        ComponentDefinedValueTypeKind.tuple => defined.types.any(contains),
        ComponentDefinedValueTypeKind.result =>
          contains(defined.okType) || contains(defined.errorType),
        ComponentDefinedValueTypeKind.flags ||
        ComponentDefinedValueTypeKind.enumeration => false,
      };
    } finally {
      active.remove(context);
    }
  }

  void validateImportName(
    ComponentImport import,
    String path,
    _ComponentExternNameSet seenImports,
  ) {
    validateNameAttributes(
      import.name,
      import.implementsInterface,
      import.versionSuffix,
      import.descriptor.kind == ComponentExternKind.instance,
      path,
    );
    final name = _ComponentExternNameSignature(
      import.name,
      import.versionSuffix,
    );
    final previousName = seenImports.add(name);
    if (previousName != null) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Wasm component import name ${name.displayName} conflicts with previous import name ${previousName.displayName}.',
        ),
      );
      return;
    }
  }

  void validateExportName(
    ComponentExport export,
    String path,
    _ComponentExternNameSet seenExports,
  ) {
    validateNameAttributes(
      export.name,
      export.implementsInterface,
      export.versionSuffix,
      export.sort.kind == ComponentSortKind.instance,
      path,
    );
    final name = _ComponentExternNameSignature(
      export.name,
      export.versionSuffix,
    );
    final previousName = seenExports.add(name);
    if (previousName != null) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Wasm component export name ${name.displayName} conflicts with previous export name ${previousName.displayName}.',
        ),
      );
      return;
    }
  }

  void validateTypeExportName(
    ComponentTypeExport export,
    String path,
    _ComponentExternNameSet seenExports,
  ) {
    validateNameAttributes(
      export.name,
      export.implementsInterface,
      export.versionSuffix,
      export.descriptor.kind == ComponentExternKind.instance,
      path,
    );
    final name = _ComponentExternNameSignature(
      export.name,
      export.versionSuffix,
    );
    final previousName = seenExports.add(name);
    if (previousName != null) {
      errors.add(
        ComponentValidationError(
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
    final problem = _externNameError(name, nested: allowNestedNames);
    if (problem != null) {
      errors.add(
        ComponentValidationError(
          path: path,
          message: 'Wasm component $problem.',
        ),
      );
    }
    if (versionSuffix != null) {
      final version = name.lastIndexOf('@');
      if (version < 0 ||
          !name.contains(':') ||
          problem != null ||
          !_componentCanonicalVersion.hasMatch(name.substring(version + 1)) ||
          !_componentSemanticVersion.hasMatch(
            '${name.substring(version + 1)}$versionSuffix',
          )) {
        errors.add(
          ComponentValidationError(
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
        ComponentValidationError(
          path: path,
          message: !isInstance
              ? 'Wasm component only instances can have an `implements` attribute.'
              : 'Wasm component name `$name` is not valid with `implements`.',
        ),
      );
    }
    if (_interfaceNameError(implementsInterface, nested: allowNestedNames) !=
        null) {
      errors.add(
        ComponentValidationError(
          path: path,
          message:
              'Wasm component implements attribute must name a valid interface: "$implementsInterface".',
        ),
      );
    }
  }

  void validateExportDefinition(
    ComponentExport export,
    String path, {
    required ComponentFunctionTypeContext? exportedFunction,
    required List<ComponentFunctionType?> functionTypes,
    required List<ComponentFunctionTypeContext?> functionTypeContexts,
    required List<_ComponentValueIndexEntry> valueEntries,
    required _CoreIndexSpace core,
    required List<ComponentTypeDefinition> visibleTypeDefinitions,
    required int componentCount,
    required int instanceCount,
  }) {
    switch (export.sort.kind) {
      case ComponentSortKind.function:
        validateComponentFunctionIndex(
          export.sort.index,
          '$path.sort',
          functionTypes.length,
        );
        functionTypes.add(exportedFunction?.functionType);
        functionTypeContexts.add(exportedFunction);
      case ComponentSortKind.value:
        final valueType = consumeComponentValueIndex(
          export.sort.index,
          '$path.sort',
          valueEntries,
        );
        valueEntries.add(
          _ComponentValueIndexEntry(
            originPath: path,
            type: valueType,
            typeScope: export.sort.index < valueEntries.length
                ? valueEntries[export.sort.index].typeScope
                : null,
            requiresConsumption: false,
          ),
        );
      case ComponentSortKind.core:
        final coreKind = export.sort.coreKind;
        if (coreKind != null) {
          validateCoreSortIndex(
            export.sort.index,
            '$path.sort',
            coreKind,
            core,
          );
        }
        break;
      case ComponentSortKind.componentType:
        validateAnyComponentTypeIndexInMaybeDefinitions(
          export.sort.index,
          '$path.sort',
          visibleTypeDefinitions,
        );
        break;
      case ComponentSortKind.component:
        validateComponentIndex(export.sort.index, '$path.sort', componentCount);
      case ComponentSortKind.instance:
        validateComponentInstanceIndex(
          export.sort.index,
          '$path.sort',
          instanceCount,
        );
    }
  }

  ComponentTypeDefinition? componentTypeDefinitionAt(
    List<ComponentTypeDefinition> definitions,
    int? typeIndex,
  ) {
    if (typeIndex == null || typeIndex < 0 || typeIndex >= definitions.length) {
      return null;
    }
    return definitions[typeIndex];
  }

  void validateInstanceDefinition(
    ComponentInstance instance,
    String path, {
    required List<ComponentFunctionType?> functionTypes,
    required List<ComponentFunctionTypeContext?> functionTypeContexts,
    required ComponentTypeScope visibleTypeScope,
    required List<_ComponentInstanceExportMap?> instanceExportMaps,
    required List<_ComponentValueIndexEntry> valueEntries,
    required List<ComponentTypeDefinition> visibleTypeDefinitions,
    required _CoreIndexSpace core,
    required List<Component?> componentIndexEntries,
    required List<_ComponentSignature?> componentSignatures,
    required int componentCount,
    required int instanceCount,
  }) {
    switch (instance.kind) {
      case ComponentInstanceKind.instantiate:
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
            core: core,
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
            core: core,
            functionTypeContexts: functionTypeContexts,
            visibleTypeScope: visibleTypeScope,
            instanceExportMaps: instanceExportMaps,
            componentSignatures: componentSignatures,
          );
        }
      case ComponentInstanceKind.inlineExports:
        _validateUniqueComponentExternNames(
          instance.exports.map(
            (export) => _ComponentExternNameSignature(
              export.name,
              export.versionSuffix,
            ),
          ),
          '$path.exports',
          'inline export',
          errors,
        );
        final names = _ComponentExternNameSet();
        for (var i = 0; i < instance.exports.length; i++) {
          final export = instance.exports[i];
          validateNameAttributes(
            export.name,
            export.implementsInterface,
            export.versionSuffix,
            export.sort.kind == ComponentSortKind.instance,
            '$path.exports[$i].name',
          );
          names.validateAnnotation(
            export.name,
            '$path.exports[$i].name',
            export.sort.kind == ComponentSortKind.function
                ? _entryAt(functionTypes, export.sort.index)
                : null,
            visibleTypeDefinitions,
            errors,
          );
          validateComponentSortIndex(
            export.sort,
            '$path.exports[$i].sort',
            functionTypes: functionTypes,
            valueEntries: valueEntries,
            visibleTypeDefinitions: visibleTypeDefinitions,
            core: core,
            componentCount: componentCount,
            instanceCount: instanceCount,
          );
        }
    }
  }

  void validateInstantiationArguments(
    ComponentInstance instance,
    Component component,
    String path, {
    required _CoreIndexSpace core,
    required List<ComponentFunctionTypeContext?> functionTypeContexts,
    required ComponentTypeScope visibleTypeScope,
    required List<_ComponentInstanceExportMap?> instanceExportMaps,
    required List<_ComponentSignature?> componentSignatures,
  }) {
    final importsByName = <String, ComponentImport>{};
    for (final import in component.imports) {
      importsByName.putIfAbsent(import.name, () => import);
    }
    final expectedScope = component.componentTypeIndexScope;
    final resourceBindings =
        <ComponentTypeDefinition, ComponentTypeDefinition>{};
    for (final argument in instance.arguments) {
      final descriptor = importsByName[argument.name]?.descriptor;
      if (argument.sort.kind == ComponentSortKind.componentType &&
          descriptor?.boundKind == ComponentExternBoundKind.subtypeResource) {
        final expected = component._indexSpaces.importedTypes[argument.name];
        final actual = visibleTypeScope.definitionAt(argument.sort.index);
        if (expected != null && actual?.resource != null) {
          resourceBindings[expected] = actual!;
        }
      }
    }

    final relation = _ComponentTypeRelation(resourceBindings);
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
          ComponentValidationError(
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
      String? issue;
      if (descriptor.kind == ComponentExternKind.coreModule) {
        final expected = component._indexSpaces.importedModules[import.name];
        final actual = _entryAt(core.modules, argument.sort.index);
        if (actual != null) issue = expected?.mismatch(actual);
      } else if (descriptor.kind == ComponentExternKind.componentType) {
        final actual = visibleTypeScope.definitionAt(argument.sort.index);
        if (descriptor.boundKind == ComponentExternBoundKind.subtypeResource) {
          if (actual?.resource == null) {
            issue = 'expected resource, found defined type';
          }
        } else if (descriptor.boundKind == ComponentExternBoundKind.equality) {
          final expected = expectedScope.definitionAt(descriptor.typeIndex);
          if (expected?.resource != null) {
            if (!identical(resourceBindings[expected] ?? expected, actual)) {
              issue = 'resource types are not the same';
            }
          } else if (expected?.definedValue != null) {
            issue = relation.value(
              ComponentValueType.typeIndex(descriptor.typeIndex!),
              ComponentValueType.typeIndex(argument.sort.index),
              expectedScope,
              visibleTypeScope,
            );
          }
        }
      } else if (descriptor.kind == ComponentExternKind.function) {
        final expected = expectedScope.definitionContextAt(
          descriptor.typeIndex,
        );
        final actual = _componentFunctionTypeContextAt(
          functionTypeContexts,
          argument.sort.index,
        );
        if (expected?.definition.function != null &&
            actual?.typeScope != null) {
          issue = relation.function(
            expected!.definition.function!,
            actual!.functionType,
            expected.typeScope,
            actual.typeScope!,
          );
        }
      } else if (descriptor.kind == ComponentExternKind.instance) {
        issue = relation.instance(
          component._indexSpaces.importedInstances[argument.name],
          _componentExportMapAt(instanceExportMaps, argument.sort.index),
        );
      } else if (descriptor.kind == ComponentExternKind.component) {
        issue = relation.component(
          _componentImportSignature(descriptor, expectedScope),
          _entryAt(componentSignatures, argument.sort.index),
        );
      }
      if (issue != null) {
        errors.add(
          ComponentValidationError(
            path: '$path.arguments[$i].type',
            message:
                'Wasm component instantiation argument "${argument.name}": $issue.',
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
        ComponentValidationError(
          path: '$path.arguments',
          message:
              'Missing Wasm component instantiation argument for import '
              '"$importName".',
        ),
      );
    }
  }

  bool componentSortMatchesExternDescriptor(
    ComponentSortIndex sort,
    ComponentExternDescriptor descriptor,
  ) {
    if (descriptor.kind == ComponentExternKind.coreModule) {
      return sort.kind == ComponentSortKind.core &&
          sort.coreKind == ComponentCoreSortKind.module;
    }

    return sort.kind ==
        switch (descriptor.kind) {
          ComponentExternKind.function => ComponentSortKind.function,
          ComponentExternKind.value => ComponentSortKind.value,
          ComponentExternKind.componentType => ComponentSortKind.componentType,
          ComponentExternKind.component => ComponentSortKind.component,
          ComponentExternKind.instance => ComponentSortKind.instance,
          ComponentExternKind.coreModule => ComponentSortKind.core,
        };
  }

  String externDescriptorSortDescription(ComponentExternDescriptor descriptor) {
    if (descriptor.kind == ComponentExternKind.coreModule) {
      return componentSortDescription(
        ComponentSortKind.core,
        ComponentCoreSortKind.module,
      );
    }

    return switch (descriptor.kind) {
      ComponentExternKind.function => 'function',
      ComponentExternKind.value => 'value',
      ComponentExternKind.componentType => 'component type',
      ComponentExternKind.component => 'component',
      ComponentExternKind.instance => 'instance',
      ComponentExternKind.coreModule => 'core module',
    };
  }

  String componentSortDescription(
    ComponentSortKind kind,
    ComponentCoreSortKind? coreKind,
  ) {
    return switch (kind) {
      ComponentSortKind.core =>
        coreKind == null ? 'core' : 'core ${coreKind.name}',
      ComponentSortKind.componentType => 'component type',
      _ => kind.name,
    };
  }

  _ComponentInstanceExportMap? componentInstanceExportMap(
    ComponentInstance instance, {
    required List<_CoreModuleType?> modules,
    required List<Component?> componentIndexEntries,
    required List<_ComponentSignature?> componentSignatures,
    required List<ComponentFunctionType?> functionTypes,
    required List<ComponentFunctionTypeContext?> functionTypeContexts,
    required List<_ComponentValueIndexEntry> valueEntries,
    required List<ComponentTypeDefinition> visibleTypeDefinitions,
    required ComponentTypeScope visibleTypeScope,
    required List<_ComponentInstanceExportMap?> instanceExportMaps,
  }) {
    switch (instance.kind) {
      case ComponentInstanceKind.instantiate:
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
      case ComponentInstanceKind.inlineExports:
        return <String, _ComponentInstanceExportEntry>{
          for (final export in instance.exports)
            export.name: _ComponentInstanceExportEntry(
              sort: export.sort,
              module: _exportedModule(modules, export.sort),
              instanceExports: export.sort.kind == ComponentSortKind.instance
                  ? _componentExportMapAt(instanceExportMaps, export.sort.index)
                  : null,
              componentSignature:
                  export.sort.kind == ComponentSortKind.component
                  ? _entryAt(componentSignatures, export.sort.index)
                  : null,
              component: export.sort.kind == ComponentSortKind.component
                  ? _componentAt(componentIndexEntries, export.sort.index)
                  : null,
              function: export.sort.kind == ComponentSortKind.function
                  ? componentFunctionTypeAt(functionTypes, export.sort.index)
                  : null,
              functionContext: export.sort.kind == ComponentSortKind.function
                  ? _componentFunctionTypeContextAt(
                      functionTypeContexts,
                      export.sort.index,
                    )
                  : null,
              value: export.sort.kind == ComponentSortKind.value
                  ? componentValueTypeAt(valueEntries, export.sort.index)
                  : null,
              valueTypeScope:
                  export.sort.kind == ComponentSortKind.value &&
                      export.sort.index < valueEntries.length
                  ? valueEntries[export.sort.index].typeScope
                  : null,
              typeDefinition: _componentTypeSortIndexDefinition(
                export.sort,
                visibleTypeDefinitions,
              ),
              typeDefinitionContext: visibleTypeScope.definitionContextAt(
                export.sort.kind == ComponentSortKind.componentType
                    ? export.sort.index
                    : null,
              ),
            ),
        };
    }
  }

  void validateComponentSortIndex(
    ComponentSortIndex sort,
    String path, {
    required List<ComponentFunctionType?> functionTypes,
    required List<_ComponentValueIndexEntry> valueEntries,
    required List<ComponentTypeDefinition> visibleTypeDefinitions,
    required _CoreIndexSpace core,
    required int componentCount,
    required int instanceCount,
  }) {
    switch (sort.kind) {
      case ComponentSortKind.function:
        validateComponentFunctionIndex(sort.index, path, functionTypes.length);
      case ComponentSortKind.value:
        consumeComponentValueIndex(sort.index, path, valueEntries);
      case ComponentSortKind.component:
        validateComponentIndex(sort.index, path, componentCount);
      case ComponentSortKind.instance:
        validateComponentInstanceIndex(sort.index, path, instanceCount);
      case ComponentSortKind.componentType:
        validateAnyComponentTypeIndexInMaybeDefinitions(
          sort.index,
          path,
          visibleTypeDefinitions,
        );
      case ComponentSortKind.core:
        final coreKind = sort.coreKind;
        if (coreKind != null) {
          validateCoreSortIndex(sort.index, path, coreKind, core);
        }
    }
  }

  void validateCoreInstanceDefinition(
    ComponentCoreInstance instance,
    String path, {
    required _CoreIndexSpace core,
  }) {
    switch (instance.kind) {
      case ComponentCoreInstanceKind.instantiate:
        validateCoreSortIndex(
          instance.moduleIndex,
          '$path.module',
          ComponentCoreSortKind.module,
          core,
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
            ComponentCoreSortKind.instance,
            core,
          );
        }
        final module = _entryAt(core.modules, instance.moduleIndex);
        if (module != null) {
          final arguments = {
            for (final arg in instance.arguments) arg.name: arg.instanceIndex,
          };
          for (final entry in module.imports.entries) {
            final (namespace, name) = entry.key;
            final index = arguments[namespace];
            final exports = _entryAt(core.instances, index);
            final item = exports?[name];
            final problem = index == null
                ? 'missing module instantiation argument'
                : exports == null
                ? null
                : item == null
                ? 'does not export an item named `$name`'
                : entry.value.mismatch(item);
            if (problem != null) {
              errors.add(
                ComponentValidationError(
                  path: '$path.arguments[$namespace::$name]',
                  message: 'Wasm component $problem.',
                ),
              );
            }
          }
        }
        core.instances.add(module?.exports);
      case ComponentCoreInstanceKind.inlineExports:
        _validateUniqueNames(
          instance.exports.map((export) => export.name),
          '$path.exports',
          'core inline export',
          errors,
        );
        final exports = <String, _CoreItem>{};
        for (var i = 0; i < instance.exports.length; i++) {
          final sort = instance.exports[i].sort;
          final item = core.item(sort.kind, sort.index);
          if (item != null) exports[instance.exports[i].name] = item;
          validateCoreSortIndex(
            sort.index,
            '$path.exports[$i].sort',
            sort.kind,
            core,
          );
        }
        core.instances.add(exports);
    }
  }

  bool validateAliasDefinition(
    ComponentAlias alias,
    String path, {
    required _CoreIndexSpace core,
    required int instanceCount,
    required List<_ComponentInstanceExportMap?> instanceExportMaps,
    required _ComponentOuterAliasScope currentOuterAliasScope,
  }) {
    if (alias.sort.coreKind == ComponentCoreSortKind.type &&
        alias.target.kind != ComponentAliasTargetKind.outer) {
      errors.add(
        ComponentValidationError(
          path: path,
          message: 'Wasm component core type aliases require an outer target.',
        ),
      );
      return false;
    }
    if (alias.target.kind == ComponentAliasTargetKind.export) {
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

    if (alias.sort.kind == ComponentSortKind.core &&
        alias.target.kind == ComponentAliasTargetKind.coreExport) {
      validateCoreSortIndex(
        alias.target.coreInstanceIndex,
        '$path.target.coreInstance',
        ComponentCoreSortKind.instance,
        core,
      );
    }

    if (alias.target.kind == ComponentAliasTargetKind.outer) {
      return validateOuterAliasDefinition(alias, path, currentOuterAliasScope);
    }

    return true;
  }

  bool validateKnownComponentInstanceExportAliasTarget(
    ComponentAlias alias,
    String path,
    List<_ComponentInstanceExportMap?> instanceExportMaps,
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
        ComponentValidationError(
          path: '$path.target.name',
          message:
              'Unknown Wasm component instance export: instance $instanceIndex has no export named `$name`.',
        ),
      );
      return false;
    }

    if (!componentAliasSortMatchesSortIndex(alias.sort, exportEntry.sort)) {
      errors.add(
        ComponentValidationError(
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

  bool componentAliasSortMatchesSortIndex(
    ComponentSort sort,
    ComponentSortIndex sortIndex,
  ) {
    if (sort.kind != sortIndex.kind) {
      return false;
    }
    if (sort.kind == ComponentSortKind.core) {
      return sort.coreKind == sortIndex.coreKind;
    }
    return true;
  }

  String componentAliasSortDescription(ComponentSort sort) {
    if (sort.kind == ComponentSortKind.core) {
      final coreKind = sort.coreKind;
      return coreKind == null ? 'core' : 'core ${coreKind.name}';
    }
    if (sort.kind == ComponentSortKind.componentType) {
      return 'type';
    }
    return sort.kind.name;
  }

  bool validateOuterAliasDefinition(
    ComponentAlias alias,
    String path,
    _ComponentOuterAliasScope currentOuterAliasScope,
  ) {
    final currentSortCount = currentOuterAliasScope.count(alias.sort);
    if (currentSortCount == null) {
      errors.add(
        ComponentValidationError(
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
        ComponentValidationError(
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
        ComponentValidationError(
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
        ComponentValidationError(
          path: '$path.target',
          message:
              'Unknown Wasm component outer alias '
              '${outerAliasSortDescription(alias.sort)} index: $index.',
        ),
      );
      return false;
    }

    if (componentDepth > 0 &&
        alias.sort.kind == ComponentSortKind.componentType &&
        componentTypeAliasScopeDefinitionContainsResource(
          _ComponentTypeAliasScope(
            definitions: targetScope.typeDefinitions,
            crossesComponentBoundary: true,
            typeScope: targetScope.typeScope,
          ),
          index,
        )) {
      errors.add(
        ComponentValidationError(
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

  ComponentTypeDefinition? outerAliasTypeDefinition(
    ComponentAlias alias,
    _ComponentOuterAliasScope currentOuterAliasScope,
  ) {
    return outerAliasTypeDefinitionContext(
      alias,
      currentOuterAliasScope,
    )?.definition;
  }

  ComponentTypeDefinitionContext? outerAliasTypeDefinitionContext(
    ComponentAlias alias,
    _ComponentOuterAliasScope currentOuterAliasScope,
  ) {
    if (alias.sort.kind != ComponentSortKind.componentType ||
        alias.target.kind != ComponentAliasTargetKind.outer) {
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
    return ComponentTypeDefinitionContext(
      definition: definition,
      typeScope: targetScope.typeScope,
    );
  }

  _ComponentOuterAliasScope? outerAliasScopeAt(
    int componentDepth,
    _ComponentOuterAliasScope currentOuterAliasScope,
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

  String outerAliasSortDescription(ComponentSort sort) {
    if (sort.kind == ComponentSortKind.core) {
      final coreKind = sort.coreKind;
      return coreKind == null ? 'core' : 'core ${coreKind.name}';
    }
    if (sort.kind == ComponentSortKind.componentType) {
      return 'type';
    }
    return sort.kind.name;
  }

  void validateCoreSortIndex(
    int? index,
    String path,
    ComponentCoreSortKind kind,
    _CoreIndexSpace core,
  ) {
    if (index == null || index < 0 || index >= core.count(kind)) {
      errors.add(
        ComponentValidationError(
          path: path,
          message: 'Unknown Wasm component core ${kind.name} index: $index.',
        ),
      );
    }
  }

  void validateTypeDefinitionFunctionIndexes(
    ComponentTypeDefinition type,
    String path, {
    required _CoreIndexSpace core,
  }) {
    final resource = type.resource;
    if (type.kind != ComponentTypeKind.resource || resource == null) {
      return;
    }

    final destructorFunctionIndex = resource.destructorFunctionIndex;
    if (destructorFunctionIndex != null) {
      validateCoreSortIndex(
        destructorFunctionIndex,
        '$path.resource.destructor',
        ComponentCoreSortKind.function,
        core,
      );
      final signature = core.function(destructorFunctionIndex);
      if (signature == null &&
          destructorFunctionIndex >= 0 &&
          destructorFunctionIndex <
              core.count(ComponentCoreSortKind.function)) {
        errors.add(
          ComponentValidationError(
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
          ComponentValidationError(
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
        ComponentCoreSortKind.function,
        core,
      );
    }
  }

  _ComponentCoreFunctionType? canonicalCoreFunctionType(
    ComponentCanonicalDefinition definition,
    List<ComponentTypeDefinition> definitions,
    _CoreIndexSpace core,
  ) {
    int? memoryIndex = definition.memoryIndex;
    for (final option in definition.options) {
      if (option.kind == ComponentCanonicalOptionKind.memory) {
        memoryIndex = option.index;
      }
    }
    final addressTypeCode = core.address(memoryIndex);
    switch (definition.kind) {
      case ComponentCanonicalKind.resourceNew:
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
      case ComponentCanonicalKind.resourceRep:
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
      case ComponentCanonicalKind.resourceDrop:
      case ComponentCanonicalKind.subtaskDrop:
      case ComponentCanonicalKind.streamDropReadable:
      case ComponentCanonicalKind.streamDropWritable:
      case ComponentCanonicalKind.futureDropReadable:
      case ComponentCanonicalKind.futureDropWritable:
      case ComponentCanonicalKind.errorContextDrop:
      case ComponentCanonicalKind.threadResumeLater:
        return (params: [0x7f], results: []);
      case ComponentCanonicalKind.backpressureInc:
      case ComponentCanonicalKind.backpressureDec:
      case ComponentCanonicalKind.taskCancel:
        return (params: [], results: []);
      case ComponentCanonicalKind.contextGet:
        return (
          params: [],
          results: [
            primitiveCoreTypeCode(definition.result?.valueType?.primitive),
          ],
        );
      case ComponentCanonicalKind.contextSet:
        return (
          params: [
            primitiveCoreTypeCode(definition.result?.valueType?.primitive),
          ],
          results: [],
        );
      case ComponentCanonicalKind.waitableSetNew:
      case ComponentCanonicalKind.threadIndex:
      case ComponentCanonicalKind.threadSuspend:
      case ComponentCanonicalKind.threadYield:
      case ComponentCanonicalKind.threadAvailableParallelism:
        return (params: [], results: [0x7f]);
      case ComponentCanonicalKind.streamForward:
      case ComponentCanonicalKind.futureForward:
      case ComponentCanonicalKind.waitableJoin:
        return (params: [0x7f, 0x7f], results: []);
      case ComponentCanonicalKind.waitableSetDrop:
        return (params: [0x7f], results: []);
      case ComponentCanonicalKind.subtaskCancel:
      case ComponentCanonicalKind.streamCancelRead:
      case ComponentCanonicalKind.streamCancelWrite:
      case ComponentCanonicalKind.futureCancelRead:
      case ComponentCanonicalKind.futureCancelWrite:
      case ComponentCanonicalKind.threadSuspendThenResume:
      case ComponentCanonicalKind.threadYieldThenResume:
      case ComponentCanonicalKind.threadSuspendThenPromote:
      case ComponentCanonicalKind.threadYieldThenPromote:
        return (params: [0x7f], results: [0x7f]);
      case ComponentCanonicalKind.streamNew:
      case ComponentCanonicalKind.futureNew:
        return (params: [], results: [0x7e]);
      case ComponentCanonicalKind.threadNewIndirect:
        final worker = _entryAt(core.types.types, definition.typeIndex);
        final table = core.item(
          ComponentCoreSortKind.table,
          definition.tableIndex,
        );
        if (worker == null ||
            worker.parameterTypeCodes.length != 1 ||
            table?.limits == null) {
          return null;
        }
        return (
          params: [
            table!.limits!.memory64 ? 0x7e : 0x7f,
            worker.parameterTypeCodes.single,
          ],
          results: [0x7f],
        );
      case ComponentCanonicalKind.taskReturn:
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

  int primitiveCoreTypeCode(ComponentPrimitiveValueType? primitive) =>
      switch (primitive) {
        ComponentPrimitiveValueType.s64 ||
        ComponentPrimitiveValueType.u64 => 0x7e,
        ComponentPrimitiveValueType.f32 => 0x7d,
        ComponentPrimitiveValueType.f64 => 0x7c,
        _ => 0x7f,
      };

  List<int>? flatCoreTypeCodes(
    ComponentValueType type,
    ComponentTypeScope? scope, {
    List<ComponentTypeDefinition>? definitions,
    Set<ComponentTypeDefinition>? visiting,
    int addressTypeCode = 0x7f,
  }) {
    final primitive = type.primitive;
    if (primitive != null) {
      return primitive == ComponentPrimitiveValueType.string
          ? [addressTypeCode, addressTypeCode]
          : [primitiveCoreTypeCode(primitive)];
    }
    final context = scope?.definitionContextAt(type.typeIndex);
    final definition =
        context?.definition ??
        _entryAt(definitions ?? typeDefinitions, type.typeIndex);
    final defined = definition?.definedValue;
    if (defined == null) return null;
    final active = visiting ?? <ComponentTypeDefinition>{};
    if (!active.add(definition!)) return null;
    List<int>? flatten(ComponentValueType value) => flatCoreTypeCodes(
      value,
      context?.typeScope ?? scope,
      definitions: definitions,
      visiting: active,
      addressTypeCode: addressTypeCode,
    );
    List<int>? concatenate(Iterable<ComponentValueType> values) {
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
        case ComponentDefinedValueTypeKind.primitive:
          return flatCoreTypeCodes(
            ComponentValueType.primitive(defined.primitive!),
            scope,
            addressTypeCode: addressTypeCode,
          );
        case ComponentDefinedValueTypeKind.record:
          return concatenate(defined.fields.map((field) => field.type));
        case ComponentDefinedValueTypeKind.tuple:
          return concatenate(defined.types);
        case ComponentDefinedValueTypeKind.fixedList:
          return concatenate(
            Iterable.generate(
              defined.fixedLength!,
              (_) => defined.elementType!,
            ),
          );
        case ComponentDefinedValueTypeKind.list:
        case ComponentDefinedValueTypeKind.map:
          return [addressTypeCode, addressTypeCode];
        case ComponentDefinedValueTypeKind.flags:
        case ComponentDefinedValueTypeKind.enumeration:
        case ComponentDefinedValueTypeKind.own:
        case ComponentDefinedValueTypeKind.borrow:
        case ComponentDefinedValueTypeKind.stream:
        case ComponentDefinedValueTypeKind.future:
          return [0x7f];
        case ComponentDefinedValueTypeKind.variant:
        case ComponentDefinedValueTypeKind.option:
        case ComponentDefinedValueTypeKind.result:
          final payloads = switch (defined.kind) {
            ComponentDefinedValueTypeKind.variant => defined.cases.map(
              (item) => item.type,
            ),
            ComponentDefinedValueTypeKind.option => [defined.elementType],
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
    List<ComponentCanonicalOption> options,
    String path,
    _CoreIndexSpace core,
  ) {
    for (var i = 0; i < options.length; i++) {
      final option = options[i];
      switch (option.kind) {
        case ComponentCanonicalOptionKind.memory:
          validateCoreSortIndex(
            option.index,
            '$path[$i]',
            ComponentCoreSortKind.memory,
            core,
          );
        case ComponentCanonicalOptionKind.realloc:
        case ComponentCanonicalOptionKind.postReturn:
        case ComponentCanonicalOptionKind.callback:
          validateCoreSortIndex(
            option.index,
            '$path[$i]',
            ComponentCoreSortKind.function,
            core,
          );
        case ComponentCanonicalOptionKind.stringEncodingUtf8:
        case ComponentCanonicalOptionKind.stringEncodingUtf16:
        case ComponentCanonicalOptionKind.stringEncodingLatin1Utf16:
        case ComponentCanonicalOptionKind.async:
          break;
      }
    }
  }

  void validateCanonicalDirectCoreIndexSpaces(
    ComponentCanonicalDefinition definition,
    String path,
    _CoreIndexSpace core,
    List<ComponentCoreType> visibleCoreTypes,
  ) {
    if (canonicalDefinitionUsesCoreFunctionType(definition.kind)) {
      final type = _entryAt(visibleCoreTypes, definition.typeIndex);
      if (type?.kind != ComponentCoreTypeKind.function) {
        errors.add(
          ComponentValidationError(
            path: '$path.type',
            message: type == null
                ? 'Unknown Wasm component core function type index: ${definition.typeIndex}.'
                : 'Wasm component core type index ${definition.typeIndex} does not refer to a function type.',
          ),
        );
      }
      if (definition.kind == ComponentCanonicalKind.threadNewIndirect &&
          type != null &&
          (type.parameterTypeCodes.length != 1 ||
              !const [0x7f, 0x7e].contains(type.parameterTypeCodes.first) ||
              type.resultTypeCodes.isNotEmpty)) {
        errors.add(
          ComponentValidationError(
            path: '$path.type',
            message:
                'Wasm component thread.new-indirect requires a function taking one i32 or i64 and returning no results.',
          ),
        );
      }
    }
    if (definition.memoryIndex != null) {
      validateCoreSortIndex(
        definition.memoryIndex,
        '$path.memory',
        ComponentCoreSortKind.memory,
        core,
      );
    }

    if (definition.tableIndex != null) {
      validateCoreSortIndex(
        definition.tableIndex,
        '$path.table',
        ComponentCoreSortKind.table,
        core,
      );
    }
  }

  void validateCanonicalDirectTypeIndexSpaces(
    ComponentCanonicalDefinition definition,
    String path,
    List<ComponentTypeDefinition> visibleTypeDefinitions,
  ) {
    if (canonicalDefinitionUsesStreamType(definition.kind)) {
      validateDefinedValueKindIndexInDefinitions(
        definition.typeIndex,
        '$path.type',
        ComponentDefinedValueTypeKind.stream,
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
        ComponentDefinedValueTypeKind.future,
        visibleTypeDefinitions,
        indexDescription: 'future type',
        targetDescription: 'a future type',
      );
      return;
    }
  }

  Iterable<ComponentValueType?> validateStartDefinition(
    ComponentStart start,
    String path, {
    required List<ComponentFunctionType?> functionTypes,
    required List<ComponentFunctionTypeContext?> functionTypeContexts,
    required List<_ComponentValueIndexEntry> valueEntries,
    required ComponentTypeScope visibleTypeScope,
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
      return List<ComponentValueType?>.filled(start.resultCount, null);
    }

    if (start.arguments.length != functionType.params.length) {
      errors.add(
        ComponentValidationError(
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
          !componentCanonicalValueTypesMatch(
            parameterType,
            valueType,
            expectedScope,
            valueEntries[start.arguments[i]].typeScope ?? visibleTypeScope,
          )) {
        errors.add(
          ComponentValidationError(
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
        ComponentValidationError(
          path: '$path.result',
          message:
              'Wasm component start result count does not match function result count: expected $expectedResultCount, got ${start.resultCount}.',
        ),
      );
      return List<ComponentValueType?>.filled(start.resultCount, null);
    }

    final resultType = functionType.result;
    return resultType == null
        ? const <ComponentValueType?>[]
        : <ComponentValueType?>[resultType];
  }

  ComponentFunctionType? componentFunctionType(
    int? typeIndex, {
    List<ComponentTypeDefinition>? definitions,
  }) {
    final resolvedDefinitions = definitions ?? typeDefinitions;
    if (typeIndex == null ||
        typeIndex < 0 ||
        typeIndex >= resolvedDefinitions.length) {
      return null;
    }
    final definition = resolvedDefinitions[typeIndex];
    if (definition.kind != ComponentTypeKind.function) {
      return null;
    }
    return definition.function;
  }

  ComponentFunctionType? componentFunctionTypeAt(
    List<ComponentFunctionType?> functionTypes,
    int? functionIndex,
  ) {
    if (functionIndex == null ||
        functionIndex < 0 ||
        functionIndex >= functionTypes.length) {
      return null;
    }
    return functionTypes[functionIndex];
  }

  ComponentValueType? componentValueTypeAt(
    List<_ComponentValueIndexEntry> valueEntries,
    int? valueIndex,
  ) {
    if (valueIndex == null ||
        valueIndex < 0 ||
        valueIndex >= valueEntries.length) {
      return null;
    }
    return valueEntries[valueIndex].type;
  }

  ComponentValueType? consumeComponentValueIndex(
    int? valueIndex,
    String path,
    List<_ComponentValueIndexEntry> valueEntries,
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
        ComponentValidationError(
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

  void validateConsumedValues(List<_ComponentValueIndexEntry> valueEntries) {
    for (var i = 0; i < valueEntries.length; i++) {
      final entry = valueEntries[i];
      if (entry.requiresConsumption && !entry.consumed) {
        errors.add(
          ComponentValidationError(
            path: entry.originPath,
            message: 'Wasm component value index $i was not consumed.',
          ),
        );
      }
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
        ComponentValidationError(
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
        ComponentValidationError(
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
        ComponentValidationError(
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
        ComponentValidationError(
          path: path,
          message: 'Unknown Wasm component instance index: $instanceIndex.',
        ),
      );
    }
  }

  bool canonicalDefinitionUsesResourceType(ComponentCanonicalKind kind) {
    return kind == ComponentCanonicalKind.resourceNew ||
        kind == ComponentCanonicalKind.resourceDrop ||
        kind == ComponentCanonicalKind.resourceRep;
  }

  bool canonicalDefinitionIntroducesCoreFunction(ComponentCanonicalKind kind) {
    return switch (kind) {
      ComponentCanonicalKind.lift => false,
      ComponentCanonicalKind.lower ||
      ComponentCanonicalKind.resourceNew ||
      ComponentCanonicalKind.resourceDrop ||
      ComponentCanonicalKind.resourceRep ||
      ComponentCanonicalKind.backpressureInc ||
      ComponentCanonicalKind.backpressureDec ||
      ComponentCanonicalKind.taskReturn ||
      ComponentCanonicalKind.taskCancel ||
      ComponentCanonicalKind.contextGet ||
      ComponentCanonicalKind.contextSet ||
      ComponentCanonicalKind.threadYield ||
      ComponentCanonicalKind.subtaskCancel ||
      ComponentCanonicalKind.subtaskDrop ||
      ComponentCanonicalKind.streamNew ||
      ComponentCanonicalKind.streamRead ||
      ComponentCanonicalKind.streamWrite ||
      ComponentCanonicalKind.streamCancelRead ||
      ComponentCanonicalKind.streamCancelWrite ||
      ComponentCanonicalKind.streamDropReadable ||
      ComponentCanonicalKind.streamForward ||
      ComponentCanonicalKind.streamDropWritable ||
      ComponentCanonicalKind.futureNew ||
      ComponentCanonicalKind.futureRead ||
      ComponentCanonicalKind.futureWrite ||
      ComponentCanonicalKind.futureCancelRead ||
      ComponentCanonicalKind.futureCancelWrite ||
      ComponentCanonicalKind.futureDropReadable ||
      ComponentCanonicalKind.futureForward ||
      ComponentCanonicalKind.futureDropWritable ||
      ComponentCanonicalKind.errorContextNew ||
      ComponentCanonicalKind.errorContextDebugMessage ||
      ComponentCanonicalKind.errorContextDrop ||
      ComponentCanonicalKind.waitableSetNew ||
      ComponentCanonicalKind.waitableSetWait ||
      ComponentCanonicalKind.waitableSetPoll ||
      ComponentCanonicalKind.waitableSetDrop ||
      ComponentCanonicalKind.waitableJoin ||
      ComponentCanonicalKind.threadIndex ||
      ComponentCanonicalKind.threadNewIndirect ||
      ComponentCanonicalKind.threadResumeLater ||
      ComponentCanonicalKind.threadSuspend ||
      ComponentCanonicalKind.threadSuspendThenResume ||
      ComponentCanonicalKind.threadYieldThenResume ||
      ComponentCanonicalKind.threadSuspendThenPromote ||
      ComponentCanonicalKind.threadYieldThenPromote ||
      ComponentCanonicalKind.threadSpawnRef ||
      ComponentCanonicalKind.threadSpawnIndirect ||
      ComponentCanonicalKind.threadAvailableParallelism => true,
    };
  }

  bool canonicalDefinitionUsesStreamType(ComponentCanonicalKind kind) {
    return kind == ComponentCanonicalKind.streamNew ||
        kind == ComponentCanonicalKind.streamRead ||
        kind == ComponentCanonicalKind.streamWrite ||
        kind == ComponentCanonicalKind.streamCancelRead ||
        kind == ComponentCanonicalKind.streamCancelWrite ||
        kind == ComponentCanonicalKind.streamDropReadable ||
        kind == ComponentCanonicalKind.streamForward ||
        kind == ComponentCanonicalKind.streamDropWritable;
  }

  bool canonicalDefinitionUsesFutureType(ComponentCanonicalKind kind) {
    return kind == ComponentCanonicalKind.futureNew ||
        kind == ComponentCanonicalKind.futureRead ||
        kind == ComponentCanonicalKind.futureWrite ||
        kind == ComponentCanonicalKind.futureCancelRead ||
        kind == ComponentCanonicalKind.futureCancelWrite ||
        kind == ComponentCanonicalKind.futureDropReadable ||
        kind == ComponentCanonicalKind.futureForward ||
        kind == ComponentCanonicalKind.futureDropWritable;
  }

  bool canonicalDefinitionUsesStreamOrFutureCopy(ComponentCanonicalKind kind) {
    return kind == ComponentCanonicalKind.streamRead ||
        kind == ComponentCanonicalKind.streamWrite ||
        kind == ComponentCanonicalKind.futureRead ||
        kind == ComponentCanonicalKind.futureWrite;
  }

  bool canonicalDefinitionRequiresMemoryOption(ComponentCanonicalKind kind) {
    return kind == ComponentCanonicalKind.errorContextNew ||
        kind == ComponentCanonicalKind.errorContextDebugMessage;
  }

  bool canonicalDefinitionRequiresReallocOption(ComponentCanonicalKind kind) {
    return kind == ComponentCanonicalKind.errorContextDebugMessage;
  }

  bool canonicalDefinitionDisallowsAsyncOption(ComponentCanonicalKind kind) {
    return kind == ComponentCanonicalKind.errorContextNew ||
        kind == ComponentCanonicalKind.errorContextDebugMessage;
  }

  bool canonicalDefinitionUsesCoreFunctionType(ComponentCanonicalKind kind) {
    return kind == ComponentCanonicalKind.threadNewIndirect ||
        kind == ComponentCanonicalKind.threadSpawnRef ||
        kind == ComponentCanonicalKind.threadSpawnIndirect;
  }
}

void _validateUniqueNames(
  Iterable<String> names,
  String path,
  String kind,
  List<ComponentValidationError> errors,
) {
  final seen = <String>{};
  for (final name in names) {
    if (!seen.add(name)) {
      errors.add(
        ComponentValidationError(
          path: path,
          message: 'Duplicate Wasm component $kind name: "$name".',
        ),
      );
    }
  }
}

void _validateUniqueComponentExternNames(
  Iterable<_ComponentExternNameSignature> names,
  String path,
  String kind,
  List<ComponentValidationError> errors,
) {
  final seen = _ComponentExternNameSet();
  for (final name in names) {
    final previousName = seen.add(name);
    if (previousName != null) {
      errors.add(
        ComponentValidationError(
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
  ComponentValueType expected,
  ComponentValueType actual,
  ComponentTypeScope expectedScope,
  ComponentTypeScope actualScope,
) =>
    _ComponentTypeRelation().value(
      expected,
      actual,
      expectedScope,
      actualScope,
    ) ==
    null;

List<ComponentImport> _decodeImports(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final imports = <ComponentImport>[];
  for (var i = 0; i < count; i++) {
    imports.add(
      _readExternWithName(
        reader,
        'import',
        (name, versionSuffix, implementsInterface, externalId) =>
            ComponentImport(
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

List<ComponentExport> _decodeExports(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final exports = <ComponentExport>[];
  for (var i = 0; i < count; i++) {
    exports.add(
      _readExternWithName(
        reader,
        'export',
        (name, versionSuffix, implementsInterface, externalId) =>
            ComponentExport(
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

List<ComponentInstance> _decodeInstances(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final instances = <ComponentInstance>[];
  for (var i = 0; i < count; i++) {
    instances.add(_readInstance(reader));
  }
  reader.expectEof();
  return instances;
}

List<ComponentCoreInstance> _decodeCoreInstances(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final instances = <ComponentCoreInstance>[];
  for (var i = 0; i < count; i++) {
    instances.add(_readCoreInstance(reader));
  }
  reader.expectEof();
  return instances;
}

List<ComponentCoreType> _decodeCoreTypes(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final types = <ComponentCoreType>[];
  for (var i = 0; i < count; i++) {
    types.add(_readComponentCoreType(reader));
  }
  reader.expectEof();
  return types;
}

ComponentCoreInstance _readCoreInstance(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      final moduleIndex = reader.readVarUint32();
      final argumentCount = reader.readVarUint32();
      final arguments = <ComponentCoreInstantiationArgument>[];
      for (var i = 0; i < argumentCount; i++) {
        arguments.add(_readCoreInstantiationArgument(reader));
      }
      return ComponentCoreInstance.instantiate(
        moduleIndex: moduleIndex,
        arguments: List.unmodifiable(arguments),
      );
    case 0x01:
      final exportCount = reader.readVarUint32();
      final exports = <ComponentCoreInlineExport>[];
      for (var i = 0; i < exportCount; i++) {
        exports.add(_readCoreInlineExport(reader));
      }
      return ComponentCoreInstance.inlineExports(
        exports: List.unmodifiable(exports),
      );
    default:
      _invalidLead(kind, 'core instance');
  }
}

ComponentCoreInstantiationArgument _readCoreInstantiationArgument(
  ByteReader reader,
) {
  final name = reader.readName();
  final sort = reader.readByte();
  if (sort != 0x12) {
    _invalidLead(sort, 'instantiation arg kind');
  }
  return ComponentCoreInstantiationArgument(
    name: name,
    instanceIndex: reader.readVarUint32(),
  );
}

ComponentCoreInlineExport _readCoreInlineExport(ByteReader reader) {
  return ComponentCoreInlineExport(
    name: reader.readName(),
    sort: _readCoreSortIndex(reader),
  );
}

List<ComponentAlias> _decodeAliases(Uint8List payload) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final aliases = <ComponentAlias>[];
  for (var i = 0; i < count; i++) {
    aliases.add(_readAlias(reader));
  }
  reader.expectEof();
  return aliases;
}

ComponentStart _decodeStart(Uint8List payload) {
  final reader = ByteReader(payload);
  final functionIndex = reader.readVarUint32();
  final argumentCount = reader.readVarUint32();
  final arguments = <int>[];
  for (var i = 0; i < argumentCount; i++) {
    arguments.add(reader.readVarUint32());
  }
  final resultCount = reader.readVarUint32();
  reader.expectEof();
  return ComponentStart(
    functionIndex: functionIndex,
    arguments: List.unmodifiable(arguments),
    resultCount: resultCount,
  );
}

List<ComponentValueDefinition> _decodeValueDefinitions(
  Uint8List payload,
  List<ComponentTypeDefinition> typeDefinitions,
) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final values = <ComponentValueDefinition>[];
  for (var i = 0; i < count; i++) {
    values.add(_readValueDefinition(reader, typeDefinitions));
  }
  reader.expectEof();
  return values;
}

ComponentValueDefinition _readValueDefinition(
  ByteReader reader,
  List<ComponentTypeDefinition> typeDefinitions,
) {
  final type = _readComponentValueType(reader);
  final payloadSize = reader.readVarUint32();
  final rawBytes = reader.readBytes(payloadSize);
  return ComponentValueDefinition(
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

ComponentValueData _decodeComponentValueDataOrRawForInvalidTypeReference(
  ComponentValueType type,
  Uint8List rawBytes,
  List<ComponentTypeDefinition> typeDefinitions,
) {
  try {
    return _decodeComponentValueData(type, rawBytes, typeDefinitions);
  } on FormatException {
    if (!_componentValueTypeHasInvalidTypeReference(type, typeDefinitions)) {
      rethrow;
    }
    return ComponentValueData(
      kind: ComponentValueDataKind.raw,
      rawBytes: rawBytes,
    );
  }
}

bool _componentValueTypeHasInvalidTypeReference(
  ComponentValueType? type,
  List<ComponentTypeDefinition> typeDefinitions, [
  Set<int>? visiting,
]) {
  if (type == null || type.kind == ComponentValueTypeKind.primitive) {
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
  if (definition.kind != ComponentTypeKind.definedValue ||
      definedValue == null) {
    active.remove(typeIndex);
    return true;
  }

  final hasInvalidReference = switch (definedValue.kind) {
    ComponentDefinedValueTypeKind.record => definedValue.fields.any(
      (field) => _componentValueTypeHasInvalidTypeReference(
        field.type,
        typeDefinitions,
        active,
      ),
    ),
    ComponentDefinedValueTypeKind.variant => definedValue.cases.any(
      (case_) => _componentValueTypeHasInvalidTypeReference(
        case_.type,
        typeDefinitions,
        active,
      ),
    ),
    ComponentDefinedValueTypeKind.list ||
    ComponentDefinedValueTypeKind.fixedList ||
    ComponentDefinedValueTypeKind.option ||
    ComponentDefinedValueTypeKind.stream ||
    ComponentDefinedValueTypeKind.future =>
      _componentValueTypeHasInvalidTypeReference(
        definedValue.elementType,
        typeDefinitions,
        active,
      ),
    ComponentDefinedValueTypeKind.tuple => definedValue.types.any(
      (item) => _componentValueTypeHasInvalidTypeReference(
        item,
        typeDefinitions,
        active,
      ),
    ),
    ComponentDefinedValueTypeKind.map =>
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
    ComponentDefinedValueTypeKind.result =>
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
    ComponentDefinedValueTypeKind.primitive ||
    ComponentDefinedValueTypeKind.flags ||
    ComponentDefinedValueTypeKind.enumeration ||
    ComponentDefinedValueTypeKind.own ||
    ComponentDefinedValueTypeKind.borrow => false,
  };

  active.remove(typeIndex);
  return hasInvalidReference;
}

ComponentValueData _decodeComponentValueData(
  ComponentValueType type,
  Uint8List rawBytes,
  List<ComponentTypeDefinition> typeDefinitions,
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

ComponentValueData _readComponentValueData(
  ByteReader reader,
  ComponentValueType type,
  List<ComponentTypeDefinition> typeDefinitions, {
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

ComponentDefinedValueType _resolveDefinedComponentValueType(
  ComponentValueType type,
  List<ComponentTypeDefinition> typeDefinitions,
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
  if (definition.kind != ComponentTypeKind.definedValue ||
      definedValue == null) {
    throw FormatException(
      'Wasm component value type index $typeIndex does not refer to a value type.',
    );
  }
  return definedValue;
}

ComponentValueData _readPrimitiveComponentValueData(
  ByteReader reader,
  ComponentPrimitiveValueType primitive, {
  required bool allowRemainderRaw,
}) {
  final start = reader.offset;

  switch (primitive) {
    case ComponentPrimitiveValueType.boolean:
      final byte = reader.readByte();
      if (byte != 0x00 && byte != 0x01) {
        throw FormatException(
          'Invalid Wasm component bool value: 0x${byte.toRadixString(16)}.',
        );
      }
      return ComponentValueData(
        kind: ComponentValueDataKind.boolean,
        rawBytes: _componentValueRawBytes(reader, start),
        boolean: byte == 0x01,
      );
    case ComponentPrimitiveValueType.s8:
      final value = reader.readByte().toSigned(8);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        value,
      );
    case ComponentPrimitiveValueType.u8:
      final value = reader.readByte();
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        value,
      );
    case ComponentPrimitiveValueType.s16:
      final rawBytes = reader.readBytes(2);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getInt16(0, Endian.little),
      );
    case ComponentPrimitiveValueType.u16:
      final rawBytes = reader.readBytes(2);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getUint16(0, Endian.little),
      );
    case ComponentPrimitiveValueType.s32:
      final rawBytes = reader.readBytes(4);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getInt32(0, Endian.little),
      );
    case ComponentPrimitiveValueType.u32:
      final rawBytes = reader.readBytes(4);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getUint32(0, Endian.little),
      );
    case ComponentPrimitiveValueType.s64:
      final rawBytes = reader.readBytes(8);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getInt64(0, Endian.little),
      );
    case ComponentPrimitiveValueType.u64:
      final rawBytes = reader.readBytes(8);
      return _componentIntegerValue(
        _componentValueRawBytes(reader, start),
        ByteData.sublistView(rawBytes).getUint64(0, Endian.little),
      );
    case ComponentPrimitiveValueType.f32:
      final rawBytes = reader.readBytes(4);
      return ComponentValueData(
        kind: ComponentValueDataKind.floatingPoint,
        rawBytes: _componentValueRawBytes(reader, start),
        floatingPoint: ByteData.sublistView(
          rawBytes,
        ).getFloat32(0, Endian.little),
      );
    case ComponentPrimitiveValueType.f64:
      final rawBytes = reader.readBytes(8);
      return ComponentValueData(
        kind: ComponentValueDataKind.floatingPoint,
        rawBytes: _componentValueRawBytes(reader, start),
        floatingPoint: ByteData.sublistView(
          rawBytes,
        ).getFloat64(0, Endian.little),
      );
    case ComponentPrimitiveValueType.char:
      final rawBytes = _readUtf8CodePointBytes(reader);
      final value = utf8.decode(rawBytes);
      if (value.runes.length != 1) {
        throw const FormatException(
          'Invalid Wasm component char value payload.',
        );
      }
      return ComponentValueData(
        kind: ComponentValueDataKind.string,
        rawBytes: _componentValueRawBytes(reader, start),
        string: value,
      );
    case ComponentPrimitiveValueType.string:
      final value = reader.readName();
      return ComponentValueData(
        kind: ComponentValueDataKind.string,
        rawBytes: _componentValueRawBytes(reader, start),
        string: value,
      );
    case ComponentPrimitiveValueType.errorContext:
      if (!allowRemainderRaw) {
        throw const FormatException(
          'Cannot decode nested Wasm component error-context value without an enclosing length.',
        );
      }
      reader.readRemainingBytes();
      return ComponentValueData(
        kind: ComponentValueDataKind.raw,
        rawBytes: _componentValueRawBytes(reader, start),
      );
  }
}

ComponentValueData _readDefinedComponentValueData(
  ByteReader reader,
  ComponentDefinedValueType type,
  List<ComponentTypeDefinition> typeDefinitions, {
  required bool allowRemainderRaw,
}) {
  final start = reader.offset;

  switch (type.kind) {
    case ComponentDefinedValueTypeKind.primitive:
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
    case ComponentDefinedValueTypeKind.tuple:
      return _readSequentialComponentValues(
        reader,
        start,
        type.types,
        typeDefinitions,
        ComponentValueDataKind.tuple,
      );
    case ComponentDefinedValueTypeKind.record:
      return _readSequentialComponentValues(
        reader,
        start,
        type.fields.map((field) => field.type).toList(growable: false),
        typeDefinitions,
        ComponentValueDataKind.record,
      );
    case ComponentDefinedValueTypeKind.list:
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
        ComponentValueDataKind.list,
      );
    case ComponentDefinedValueTypeKind.map:
      final keyType = type.keyType;
      final valueType = type.valueType;
      if (keyType == null || valueType == null) {
        throw const FormatException(
          'Wasm component map value type is missing its key or value type.',
        );
      }
      final count = reader.readVarUint32();
      final items = <ComponentValueData>[];
      final pairTypes = [keyType, valueType];
      for (var i = 0; i < count; i++) {
        items.add(
          _readSequentialComponentValues(
            reader,
            reader.offset,
            pairTypes,
            typeDefinitions,
            ComponentValueDataKind.tuple,
          ),
        );
      }
      return ComponentValueData(
        kind: ComponentValueDataKind.map,
        rawBytes: _componentValueRawBytes(reader, start),
        items: List.unmodifiable(items),
      );
    case ComponentDefinedValueTypeKind.fixedList:
      final elementType = type.elementType;
      final fixedLength = type.fixedLength;
      if (elementType == null || fixedLength == null) {
        throw const FormatException(
          'Wasm component fixed-list value type is missing its shape.',
        );
      }
      final items = <ComponentValueData>[];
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
      return ComponentValueData(
        kind: ComponentValueDataKind.fixedList,
        rawBytes: _componentValueRawBytes(reader, start),
        items: List.unmodifiable(items),
      );
    case ComponentDefinedValueTypeKind.variant:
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
      return ComponentValueData(
        kind: ComponentValueDataKind.variant,
        rawBytes: _componentValueRawBytes(reader, start),
        index: index,
        label: case_.label,
        associatedValue: value,
      );
    case ComponentDefinedValueTypeKind.flags:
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
      return ComponentValueData(
        kind: ComponentValueDataKind.flags,
        rawBytes: _componentValueRawBytes(reader, start),
        labels: List.unmodifiable(labels),
      );
    case ComponentDefinedValueTypeKind.enumeration:
      final index = _readComponentCoreU32Value(reader);
      if (index >= type.labels.length) {
        throw FormatException(
          'Invalid Wasm component enum case index: $index.',
        );
      }
      return ComponentValueData(
        kind: ComponentValueDataKind.enumeration,
        rawBytes: _componentValueRawBytes(reader, start),
        index: index,
        label: type.labels[index],
      );
    case ComponentDefinedValueTypeKind.option:
      final tag = reader.readByte();
      switch (tag) {
        case 0x00:
          return ComponentValueData(
            kind: ComponentValueDataKind.option,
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
          return ComponentValueData(
            kind: ComponentValueDataKind.option,
            rawBytes: _componentValueRawBytes(reader, start),
            associatedValue: value,
            isSome: true,
          );
        default:
          throw FormatException(
            'Invalid Wasm component option value tag: 0x${tag.toRadixString(16)}.',
          );
      }
    case ComponentDefinedValueTypeKind.result:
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
          return ComponentValueData(
            kind: ComponentValueDataKind.result,
            rawBytes: _componentValueRawBytes(reader, start),
            associatedValue: value,
            isOk: isOk,
          );
        default:
          throw FormatException(
            'Invalid Wasm component result value tag: 0x${tag.toRadixString(16)}.',
          );
      }
    case ComponentDefinedValueTypeKind.own:
    case ComponentDefinedValueTypeKind.borrow:
    case ComponentDefinedValueTypeKind.stream:
    case ComponentDefinedValueTypeKind.future:
      if (!allowRemainderRaw) {
        throw FormatException(
          'Cannot decode nested Wasm component ${type.kind.name} value without a supported payload shape.',
        );
      }
      reader.readRemainingBytes();
      return ComponentValueData(
        kind: ComponentValueDataKind.raw,
        rawBytes: _componentValueRawBytes(reader, start),
      );
  }
}

ComponentValueData _readSequentialComponentValues(
  ByteReader reader,
  int start,
  List<ComponentValueType> types,
  List<ComponentTypeDefinition> typeDefinitions,
  ComponentValueDataKind kind,
) {
  final items = <ComponentValueData>[];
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
  return ComponentValueData(
    kind: kind,
    rawBytes: _componentValueRawBytes(reader, start),
    items: List.unmodifiable(items),
  );
}

ComponentValueData _readListComponentValue(
  ByteReader reader,
  int start,
  ComponentValueType elementType,
  List<ComponentTypeDefinition> typeDefinitions,
  ComponentValueDataKind kind,
) {
  final count = reader.readVarUint32();
  final items = <ComponentValueData>[];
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
  return ComponentValueData(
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

ComponentValueData _componentIntegerValue(Uint8List rawBytes, Object value) {
  return ComponentValueData(
    kind: ComponentValueDataKind.integer,
    rawBytes: rawBytes,
    integer: value,
  );
}

List<ComponentTypeDefinition> _decodeTypeDefinitions(
  Uint8List payload,
  bool legacy,
) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final types = <ComponentTypeDefinition>[];
  for (var i = 0; i < count; i++) {
    types.add(_readComponentTypeDefinition(reader, legacy));
  }
  reader.expectEof();
  return types;
}

ComponentTypeDefinition _readComponentTypeDefinition(
  ByteReader reader,
  bool legacy,
) {
  final lead = reader.readByte();
  switch (lead) {
    case 0x40:
      return ComponentTypeDefinition(
        kind: ComponentTypeKind.function,
        function: _readComponentFunctionType(reader),
      );
    case 0x43:
      return ComponentTypeDefinition(
        kind: ComponentTypeKind.function,
        function: _readComponentFunctionType(reader, isAsync: true),
      );
    case 0x41:
      return ComponentTypeDefinition(
        kind: ComponentTypeKind.component,
        component: _readComponentType(reader, legacy),
      );
    case 0x42:
      return ComponentTypeDefinition(
        kind: ComponentTypeKind.instance,
        instance: _readInstanceType(reader, legacy),
      );
    case 0x3f:
    case 0x3e when legacy:
      return ComponentTypeDefinition(
        kind: ComponentTypeKind.resource,
        resource: _readResourceType(reader, lead),
      );
    default:
      return ComponentTypeDefinition(
        kind: ComponentTypeKind.definedValue,
        definedValue: _readDefinedValueTypeWithLead(reader, lead),
      );
  }
}

ComponentDefinedValueType _readDefinedValueTypeWithLead(
  ByteReader reader,
  int lead,
) {
  final primitive = _primitiveValueTypeForByte(lead);
  if (primitive != null) {
    return ComponentDefinedValueType(
      kind: ComponentDefinedValueTypeKind.primitive,
      primitive: primitive,
    );
  }

  switch (lead) {
    case 0x72:
      final fieldCount = reader.readVarUint32();
      final fields = <ComponentLabeledValueType>[];
      for (var i = 0; i < fieldCount; i++) {
        fields.add(_readLabelValueType(reader));
      }
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.record,
        fields: List.unmodifiable(fields),
      );
    case 0x71:
      final caseCount = reader.readVarUint32();
      final cases = <ComponentVariantCase>[];
      for (var i = 0; i < caseCount; i++) {
        cases.add(_readVariantCase(reader));
      }
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.variant,
        cases: List.unmodifiable(cases),
      );
    case 0x70:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.list,
        elementType: _readComponentValueType(reader),
      );
    case 0x63:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.map,
        keyType: _readComponentValueType(reader),
        valueType: _readComponentValueType(reader),
      );
    case 0x67:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.fixedList,
        elementType: _readComponentValueType(reader),
        fixedLength: reader.readVarUint32(),
      );
    case 0x6f:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.tuple,
        types: _readComponentValueTypeVector(reader),
      );
    case 0x6e:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.flags,
        labels: _readComponentLabels(reader),
      );
    case 0x6d:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.enumeration,
        labels: _readComponentLabels(reader),
      );
    case 0x6b:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.option,
        elementType: _readComponentValueType(reader),
      );
    case 0x6a:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.result,
        okType: _readOptionalComponentValueType(reader),
        errorType: _readOptionalComponentValueType(reader),
      );
    case 0x69:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.own,
        typeIndex: reader.readVarUint32(),
      );
    case 0x68:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.borrow,
        typeIndex: reader.readVarUint32(),
      );
    case 0x66:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.stream,
        elementType: _readOptionalComponentValueType(reader),
      );
    case 0x65:
      return ComponentDefinedValueType(
        kind: ComponentDefinedValueTypeKind.future,
        elementType: _readOptionalComponentValueType(reader),
      );
    default:
      _invalidLead(lead, 'component defined type');
  }
}

ComponentLabeledValueType _readLabelValueType(ByteReader reader) {
  return ComponentLabeledValueType(
    label: reader.readName(),
    type: _readComponentValueType(reader),
  );
}

ComponentVariantCase _readVariantCase(ByteReader reader) {
  final label = reader.readName();
  final type = _readOptionalComponentValueType(reader);
  final reserved = reader.readByte();
  if (reserved != 0x00) {
    _invalidLead(reserved, 'zero byte required');
  }
  return ComponentVariantCase(label: label, type: type);
}

List<ComponentValueType> _readComponentValueTypeVector(ByteReader reader) {
  final count = reader.readVarUint32();
  final types = <ComponentValueType>[];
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

ComponentValueType? _readOptionalComponentValueType(ByteReader reader) {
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

ComponentResourceDefinition _readResourceType(ByteReader reader, int lead) {
  final rep = _readResourceRepresentationTypeCode(reader);
  if (lead == 0x3f) {
    return ComponentResourceDefinition(
      representationTypeCode: rep,
      destructorFunctionIndex: _readOptionalComponentIndex(reader),
    );
  }
  return ComponentResourceDefinition(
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

ComponentFunctionType _readComponentFunctionType(
  ByteReader reader, {
  bool isAsync = false,
}) {
  final paramCount = reader.readVarUint32();
  final params = <ComponentLabeledValueType>[];
  for (var i = 0; i < paramCount; i++) {
    params.add(_readLabelValueType(reader));
  }
  return ComponentFunctionType(
    params: List.unmodifiable(params),
    result: _readComponentFunctionResult(reader),
    isAsync: isAsync,
  );
}

ComponentValueType? _readComponentFunctionResult(ByteReader reader) {
  final tag = reader.readByte();
  switch (tag) {
    case 0x00:
      return _readComponentValueType(reader);
    case 0x01:
      final empty = reader.readByte();
      if (empty != 0x00) {
        _invalidLead(empty, 'number of results');
      }
      return null;
    default:
      _invalidLead(tag, 'component function results');
  }
}

ComponentSignature _readComponentType(ByteReader reader, bool legacy) {
  final declarationCount = reader.readVarUint32();
  final declarations = <ComponentTypeDeclaration>[];
  for (var i = 0; i < declarationCount; i++) {
    declarations.add(_readComponentTypeDeclaration(reader, legacy));
  }
  return ComponentSignature(declarations: List.unmodifiable(declarations));
}

ComponentInstanceType _readInstanceType(ByteReader reader, bool legacy) {
  final declarationCount = reader.readVarUint32();
  final declarations = <ComponentTypeDeclaration>[];
  for (var i = 0; i < declarationCount; i++) {
    declarations.add(_readInstanceTypeDeclaration(reader, legacy));
  }
  return ComponentInstanceType(declarations: List.unmodifiable(declarations));
}

ComponentTypeDeclaration _readComponentTypeDeclaration(
  ByteReader reader,
  bool legacy,
) {
  final kind = reader.readByte();
  if (kind == 0x03) {
    return ComponentTypeDeclaration(
      kind: ComponentTypeDeclarationKind.import,
      import: _readExternWithName(
        reader,
        'type import',
        (name, versionSuffix, implementsInterface, externalId) =>
            ComponentImport(
              name: name,
              versionSuffix: versionSuffix,
              implementsInterface: implementsInterface,
              externalId: externalId,
              descriptor: _readExternDescriptor(reader),
            ),
      ),
    );
  }
  return _readInstanceTypeDeclarationWithLead(reader, legacy, kind);
}

ComponentTypeDeclaration _readInstanceTypeDeclaration(
  ByteReader reader,
  bool legacy,
) {
  return _readInstanceTypeDeclarationWithLead(
    reader,
    legacy,
    reader.readByte(),
  );
}

ComponentTypeDeclaration _readInstanceTypeDeclarationWithLead(
  ByteReader reader,
  bool legacy,
  int kind,
) {
  switch (kind) {
    case 0x00:
      return ComponentTypeDeclaration(
        kind: ComponentTypeDeclarationKind.coreType,
        coreType: _readComponentCoreType(reader),
      );
    case 0x01:
      return ComponentTypeDeclaration(
        kind: ComponentTypeDeclarationKind.type,
        type: _readComponentTypeDefinition(reader, legacy),
      );
    case 0x02:
      return ComponentTypeDeclaration(
        kind: ComponentTypeDeclarationKind.alias,
        alias: _readAlias(reader),
      );
    case 0x04:
      return ComponentTypeDeclaration(
        kind: ComponentTypeDeclarationKind.export,
        export: _readComponentTypeExport(reader),
      );
    default:
      _invalidLead(kind, 'component or instance type declaration');
  }
}

ComponentTypeExport _readComponentTypeExport(ByteReader reader) {
  return _readExternWithName(
    reader,
    'type export',
    (name, versionSuffix, implementsInterface, externalId) =>
        ComponentTypeExport(
          name: name,
          versionSuffix: versionSuffix,
          implementsInterface: implementsInterface,
          externalId: externalId,
          descriptor: _readExternDescriptor(reader),
        ),
  );
}

ComponentCoreType _readComponentCoreType(ByteReader reader) {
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

ComponentCoreType _readCoreModuleType(ByteReader reader) {
  final declarationCount = reader.readVarUint32();
  final declarations = <ComponentCoreTypeDeclaration>[];
  for (var i = 0; i < declarationCount; i++) {
    declarations.add(_readCoreModuleTypeDeclaration(reader));
  }
  return ComponentCoreType(
    kind: ComponentCoreTypeKind.module,
    declarations: List.unmodifiable(declarations),
  );
}

ComponentCoreTypeDeclaration _readCoreModuleTypeDeclaration(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      final module = reader.readName();
      final name = reader.readName();
      return ComponentCoreTypeDeclaration(
        kind: ComponentCoreTypeDeclarationKind.import,
        module: module,
        name: name,
        descriptor: _readCoreExternDescriptor(reader),
      );
    case 0x01:
      return ComponentCoreTypeDeclaration(
        kind: ComponentCoreTypeDeclarationKind.type,
        coreType: _readCoreRecursiveType(reader, reader.readByte()),
      );
    case 0x02:
      return ComponentCoreTypeDeclaration(
        kind: ComponentCoreTypeDeclarationKind.alias,
        alias: _readCoreTypeAlias(reader),
      );
    case 0x03:
      final name = reader.readName();
      return ComponentCoreTypeDeclaration(
        kind: ComponentCoreTypeDeclarationKind.export,
        name: name,
        descriptor: _readCoreExternDescriptor(reader),
      );
    default:
      _invalidLead(kind, 'type definition');
  }
}

ComponentAlias _readCoreTypeAlias(ByteReader reader) {
  final sort = reader.readByte();
  if (sort != 0x10) _invalidLead(sort, 'outer alias kind');
  return ComponentAlias(
    sort: const ComponentSort(
      kind: ComponentSortKind.core,
      coreKind: ComponentCoreSortKind.type,
    ),
    target: _readCoreOuterAliasTarget(reader),
  );
}

ComponentAliasTarget _readCoreOuterAliasTarget(ByteReader reader) {
  final kind = reader.readByte();
  if (kind != 0x01) {
    _invalidLead(kind, 'outer alias target');
  }
  return ComponentAliasTarget.outer(
    componentDepth: reader.readVarUint32(),
    index: reader.readVarUint32(),
  );
}

ComponentCoreType _readCoreRecursiveType(ByteReader reader, int lead) {
  if (lead == 0x4e) {
    final count = reader.readVarUint32();
    final types = <ComponentCoreType>[];
    for (var i = 0; i < count; i++) {
      types.add(_readCoreSubtype(reader, reader.readByte()));
    }
    return ComponentCoreType(
      kind: ComponentCoreTypeKind.recursive,
      types: List.unmodifiable(types),
    );
  }
  return _readCoreSubtype(reader, lead);
}

ComponentCoreType _readCoreSubtype(ByteReader reader, int lead) {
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
        return ComponentCoreType(
          kind: ComponentCoreTypeKind.subtype,
          types: <ComponentCoreType>[composite],
          superTypeIndices: List.unmodifiable(superTypeIndices),
        );
    }
  }
}

ComponentCoreType _readCoreCompositeType(ByteReader reader, int form) {
  switch (form) {
    case 0x60:
      final params = _readCoreValueTypeVector(reader);
      final results = _readCoreValueTypeVector(reader);
      return ComponentCoreType(
        kind: ComponentCoreTypeKind.function,
        parameterTypeCodes: params,
        resultTypeCodes: results,
      );
    case 0x5f:
      final fieldCount = reader.readVarUint32();
      for (var i = 0; i < fieldCount; i++) {
        _readCoreFieldType(reader);
      }
      return const ComponentCoreType(kind: ComponentCoreTypeKind.struct);
    case 0x5e:
      _readCoreFieldType(reader);
      return const ComponentCoreType(kind: ComponentCoreTypeKind.array);
    default:
      _invalidLead(form, 'core composite type');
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

ComponentCoreExternDescriptor _readCoreExternDescriptor(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
    case 0x20:
      return ComponentCoreExternDescriptor(
        kind: ComponentCoreSortKind.function,
        typeIndex: reader.readVarUint32(),
      );
    case 0x01:
      final start = reader.offset;
      _readCoreReferenceType(reader);
      return ComponentCoreExternDescriptor(
        kind: ComponentCoreSortKind.table,
        valueTypeSignature: _coreEncoding(reader, start),
        limits: reader.readLimits(),
      );
    case 0x02:
      final limits = reader.readLimits();
      return ComponentCoreExternDescriptor(
        kind: ComponentCoreSortKind.memory,
        limits: limits,
      );
    case 0x03:
      final start = reader.offset;
      _readCoreValueType(reader);
      return ComponentCoreExternDescriptor(
        kind: ComponentCoreSortKind.global,
        valueTypeSignature: _coreEncoding(reader, start),
        mutable: _readGlobalMutability(reader),
      );
    case 0x04:
      _readCoreTagType(reader);
      return ComponentCoreExternDescriptor(
        kind: ComponentCoreSortKind.tag,
        typeIndex: reader.readVarUint32(),
      );
    default:
      throw FormatException(
        'Unsupported Wasm component core extern descriptor: 0x${kind.toRadixString(16)}.',
      );
  }
}

String _coreEncoding(ByteReader reader, int start) => reader.bytes
    .getRange(start, reader.offset)
    .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
    .join();

bool _readGlobalMutability(ByteReader reader) {
  final mutability = reader.readByte();
  if (mutability != 0x00 && mutability != 0x01) {
    throw FormatException(
      'Unsupported Wasm component core global mutability: 0x${mutability.toRadixString(16)}.',
    );
  }
  return mutability == 1;
}

void _readCoreTagType(ByteReader reader) {
  final attribute = reader.readByte();
  if (attribute != 0x00) {
    throw FormatException(
      'Unsupported Wasm component core tag attribute: 0x${attribute.toRadixString(16)}.',
    );
  }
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

List<ComponentCanonicalDefinition> _decodeCanonicalDefinitions(
  Uint8List payload,
  bool legacy,
) {
  final reader = ByteReader(payload);
  final count = reader.readVarUint32();
  final definitions = <ComponentCanonicalDefinition>[];
  for (var i = 0; i < count; i++) {
    definitions.add(_readCanonicalDefinition(reader, legacy));
  }
  reader.expectEof();
  return definitions;
}

ComponentCanonicalDefinition _readCanonicalDefinition(
  ByteReader reader,
  bool legacy,
) {
  final opcode = reader.readByte();
  switch (opcode) {
    case 0x00:
      _expectCanonicalFunctionSort(reader, 'lift');
      final coreFunctionIndex = reader.readVarUint32();
      final options = _readCanonicalOptions(reader);
      return ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.lift,
        coreFunctionIndex: coreFunctionIndex,
        options: options,
        typeIndex: reader.readVarUint32(),
        isAsync: _canonicalOptionsUseAsync(options),
      );
    case 0x01:
      _expectCanonicalFunctionSort(reader, 'lower');
      final functionIndex = reader.readVarUint32();
      final options = _readCanonicalOptions(reader);
      return ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.lower,
        functionIndex: functionIndex,
        options: options,
        isAsync: _canonicalOptionsUseAsync(options),
      );
    case 0x02:
      return _readCanonicalTypeIndex(
        reader,
        ComponentCanonicalKind.resourceNew,
      );
    case 0x03:
      return _readCanonicalTypeIndex(
        reader,
        ComponentCanonicalKind.resourceDrop,
      );
    case 0x04:
      return _readCanonicalTypeIndex(
        reader,
        ComponentCanonicalKind.resourceRep,
      );
    case 0x24:
      return const ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.backpressureInc,
      );
    case 0x25:
      return const ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.backpressureDec,
      );
    case 0x09:
      return ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.taskReturn,
        result: _readCanonicalResult(reader),
        options: _readCanonicalOptions(reader),
      );
    case 0x05:
      return const ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.taskCancel,
      );
    case 0x0a:
      return _readContextCanonical(reader, ComponentCanonicalKind.contextGet);
    case 0x0b:
      return _readContextCanonical(reader, ComponentCanonicalKind.contextSet);
    case 0x0c:
      return _readCancellableCanonical(
        reader,
        legacy,
        ComponentCanonicalKind.threadYield,
      );
    case 0x06:
      return _readAsyncCanonical(reader, ComponentCanonicalKind.subtaskCancel);
    case 0x0d:
      return const ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.subtaskDrop,
      );
    case 0x0e:
      return _readCanonicalTypeIndex(reader, ComponentCanonicalKind.streamNew);
    case 0x0f:
      return _readTypedOptionsCanonical(
        reader,
        ComponentCanonicalKind.streamRead,
      );
    case 0x10:
      return _readTypedOptionsCanonical(
        reader,
        ComponentCanonicalKind.streamWrite,
      );
    case 0x11:
      return _readTypedAsyncCanonical(
        reader,
        ComponentCanonicalKind.streamCancelRead,
      );
    case 0x12:
      return _readTypedAsyncCanonical(
        reader,
        ComponentCanonicalKind.streamCancelWrite,
      );
    case 0x13:
      return _readCanonicalTypeIndex(
        reader,
        ComponentCanonicalKind.streamDropReadable,
      );
    case 0x14:
      return _readCanonicalTypeIndex(
        reader,
        ComponentCanonicalKind.streamDropWritable,
      );
    case 0x15:
      return _readCanonicalTypeIndex(reader, ComponentCanonicalKind.futureNew);
    case 0x16:
      return _readTypedOptionsCanonical(
        reader,
        ComponentCanonicalKind.futureRead,
      );
    case 0x17:
      return _readTypedOptionsCanonical(
        reader,
        ComponentCanonicalKind.futureWrite,
      );
    case 0x18:
      return _readTypedAsyncCanonical(
        reader,
        ComponentCanonicalKind.futureCancelRead,
      );
    case 0x19:
      return _readTypedAsyncCanonical(
        reader,
        ComponentCanonicalKind.futureCancelWrite,
      );
    case 0x1a:
      return _readCanonicalTypeIndex(
        reader,
        ComponentCanonicalKind.futureDropReadable,
      );
    case 0x1b:
      return _readCanonicalTypeIndex(
        reader,
        ComponentCanonicalKind.futureDropWritable,
      );
    case 0x1c:
      return ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.errorContextNew,
        options: _readCanonicalOptions(reader),
      );
    case 0x1d:
      return ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.errorContextDebugMessage,
        options: _readCanonicalOptions(reader),
      );
    case 0x1e:
      return const ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.errorContextDrop,
      );
    case 0x1f:
      return const ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.waitableSetNew,
      );
    case 0x20:
      return _readCancellableMemoryCanonical(
        reader,
        legacy,
        ComponentCanonicalKind.waitableSetWait,
      );
    case 0x21:
      return _readCancellableMemoryCanonical(
        reader,
        legacy,
        ComponentCanonicalKind.waitableSetPoll,
      );
    case 0x22:
      return const ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.waitableSetDrop,
      );
    case 0x23:
      return const ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.waitableJoin,
      );
    case 0x26:
      return const ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.threadIndex,
      );
    case 0x27:
      return ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.threadNewIndirect,
        typeIndex: reader.readVarUint32(),
        tableIndex: reader.readVarUint32(),
      );
    case 0x28:
      return const ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.threadResumeLater,
      );
    case 0x29:
      return _readCancellableCanonical(
        reader,
        legacy,
        ComponentCanonicalKind.threadSuspend,
      );
    case 0x2a:
      return _readCancellableCanonical(
        reader,
        legacy,
        ComponentCanonicalKind.threadSuspendThenResume,
      );
    case 0x2b:
      return _readCancellableCanonical(
        reader,
        legacy,
        ComponentCanonicalKind.threadYieldThenResume,
      );
    case 0x2c:
      return _readCancellableCanonical(
        reader,
        legacy,
        ComponentCanonicalKind.threadSuspendThenPromote,
      );
    case 0x2d:
      return _readCancellableCanonical(
        reader,
        legacy,
        ComponentCanonicalKind.threadYieldThenPromote,
      );
    case 0x2e:
      return _readCanonicalTypeIndex(
        reader,
        ComponentCanonicalKind.streamForward,
      );
    case 0x2f:
      return _readCanonicalTypeIndex(
        reader,
        ComponentCanonicalKind.futureForward,
      );
    case 0x40:
      return ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.threadSpawnRef,
        isShared: _readCanonicalFlag(reader, 'shared'),
        typeIndex: reader.readVarUint32(),
      );
    case 0x41:
      return ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.threadSpawnIndirect,
        isShared: _readCanonicalFlag(reader, 'shared'),
        typeIndex: reader.readVarUint32(),
        tableIndex: reader.readVarUint32(),
      );
    case 0x42:
      return ComponentCanonicalDefinition(
        kind: ComponentCanonicalKind.threadAvailableParallelism,
        isShared: _readCanonicalFlag(reader, 'shared'),
      );
    default:
      throw FormatException(
        'Unsupported Wasm component canonical definition: 0x${opcode.toRadixString(16)}.',
      );
  }
}

ComponentCanonicalDefinition _readCanonicalTypeIndex(
  ByteReader reader,
  ComponentCanonicalKind kind,
) {
  return ComponentCanonicalDefinition(
    kind: kind,
    typeIndex: reader.readVarUint32(),
  );
}

ComponentCanonicalDefinition _readTypedOptionsCanonical(
  ByteReader reader,
  ComponentCanonicalKind kind,
) {
  final typeIndex = reader.readVarUint32();
  final options = _readCanonicalOptions(reader);
  return ComponentCanonicalDefinition(
    kind: kind,
    typeIndex: typeIndex,
    options: options,
    isAsync: _canonicalOptionsUseAsync(options),
  );
}

bool _canonicalOptionsUseAsync(List<ComponentCanonicalOption> options) =>
    options.any((option) => option.kind == ComponentCanonicalOptionKind.async);

ComponentCanonicalDefinition _readTypedAsyncCanonical(
  ByteReader reader,
  ComponentCanonicalKind kind,
) {
  return ComponentCanonicalDefinition(
    kind: kind,
    typeIndex: reader.readVarUint32(),
    isAsync: _readCanonicalFlag(reader, 'async'),
  );
}

ComponentCanonicalDefinition _readContextCanonical(
  ByteReader reader,
  ComponentCanonicalKind kind,
) {
  final valueType = reader.readByte();
  if (valueType != 0x7f) {
    throw FormatException(
      'Unsupported Wasm component canonical context value type: 0x${valueType.toRadixString(16)}.',
    );
  }
  return ComponentCanonicalDefinition(
    kind: kind,
    contextIndex: reader.readVarUint32(),
  );
}

ComponentCanonicalDefinition _readAsyncCanonical(
  ByteReader reader,
  ComponentCanonicalKind kind,
) {
  return ComponentCanonicalDefinition(
    kind: kind,
    isAsync: _readCanonicalFlag(reader, 'async'),
  );
}

bool _readCancellation(ByteReader reader, bool legacy) {
  if (legacy) return _readCanonicalFlag(reader, 'cancel');
  final reserved = reader.readByte();
  if (reserved != 0) _invalidLead(reserved, 'zero byte');
  return false;
}

Never _invalidLead(int byte, String context) => throw FormatException(
  'Invalid leading byte (0x${byte.toRadixString(16)}) for $context.',
);

ComponentCanonicalDefinition _readCancellableCanonical(
  ByteReader reader,
  bool legacy,
  ComponentCanonicalKind kind,
) {
  return ComponentCanonicalDefinition(
    kind: kind,
    isCancellable: _readCancellation(reader, legacy),
  );
}

ComponentCanonicalDefinition _readCancellableMemoryCanonical(
  ByteReader reader,
  bool legacy,
  ComponentCanonicalKind kind,
) {
  return ComponentCanonicalDefinition(
    kind: kind,
    isCancellable: _readCancellation(reader, legacy),
    memoryIndex: reader.readVarUint32(),
  );
}

void _expectCanonicalFunctionSort(ByteReader reader, String kind) {
  final sort = reader.readByte();
  if (sort != 0x00) {
    _invalidLead(sort, 'canonical function $kind');
  }
}

List<ComponentCanonicalOption> _readCanonicalOptions(ByteReader reader) {
  final count = reader.readVarUint32();
  final options = <ComponentCanonicalOption>[];
  for (var i = 0; i < count; i++) {
    options.add(_readCanonicalOption(reader));
  }
  return List.unmodifiable(options);
}

ComponentCanonicalOption _readCanonicalOption(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      return const ComponentCanonicalOption(
        kind: ComponentCanonicalOptionKind.stringEncodingUtf8,
      );
    case 0x01:
      return const ComponentCanonicalOption(
        kind: ComponentCanonicalOptionKind.stringEncodingUtf16,
      );
    case 0x02:
      return const ComponentCanonicalOption(
        kind: ComponentCanonicalOptionKind.stringEncodingLatin1Utf16,
      );
    case 0x03:
      return ComponentCanonicalOption(
        kind: ComponentCanonicalOptionKind.memory,
        index: reader.readVarUint32(),
      );
    case 0x04:
      return ComponentCanonicalOption(
        kind: ComponentCanonicalOptionKind.realloc,
        index: reader.readVarUint32(),
      );
    case 0x05:
      return ComponentCanonicalOption(
        kind: ComponentCanonicalOptionKind.postReturn,
        index: reader.readVarUint32(),
      );
    case 0x06:
      return const ComponentCanonicalOption(
        kind: ComponentCanonicalOptionKind.async,
      );
    case 0x07:
      return ComponentCanonicalOption(
        kind: ComponentCanonicalOptionKind.callback,
        index: reader.readVarUint32(),
      );
    default:
      _invalidLead(kind, 'canonical option');
  }
}

ComponentCanonicalResult _readCanonicalResult(ByteReader reader) {
  final tag = reader.readByte();
  switch (tag) {
    case 0x00:
      return ComponentCanonicalResult.value(_readComponentValueType(reader));
    case 0x01:
      final empty = reader.readByte();
      if (empty != 0x00) {
        throw FormatException(
          'Unsupported Wasm component empty result list payload: 0x${empty.toRadixString(16)}.',
        );
      }
      return const ComponentCanonicalResult.none();
    default:
      throw FormatException(
        'Unsupported Wasm component result list tag: 0x${tag.toRadixString(16)}.',
      );
  }
}

ComponentValueType _readComponentValueType(ByteReader reader) {
  final offset = reader.offset;
  final lead = reader.readByte();
  final primitive = _primitiveValueTypeForByte(lead);
  if (primitive != null) {
    return ComponentValueType.primitive(primitive);
  }
  reader.offset = offset;
  return ComponentValueType.typeIndex(reader.readVarUint32());
}

ComponentPrimitiveValueType? _primitiveValueTypeForByte(int byte) {
  return switch (byte) {
    0x7f => ComponentPrimitiveValueType.boolean,
    0x7e => ComponentPrimitiveValueType.s8,
    0x7d => ComponentPrimitiveValueType.u8,
    0x7c => ComponentPrimitiveValueType.s16,
    0x7b => ComponentPrimitiveValueType.u16,
    0x7a => ComponentPrimitiveValueType.s32,
    0x79 => ComponentPrimitiveValueType.u32,
    0x78 => ComponentPrimitiveValueType.s64,
    0x77 => ComponentPrimitiveValueType.u64,
    0x76 => ComponentPrimitiveValueType.f32,
    0x75 => ComponentPrimitiveValueType.f64,
    0x74 => ComponentPrimitiveValueType.char,
    0x73 => ComponentPrimitiveValueType.string,
    0x64 => ComponentPrimitiveValueType.errorContext,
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

ComponentAlias _readAlias(ByteReader reader) {
  final sort = _readSort(reader, alias: true);
  final code = reader.bytes[reader.offset - 1];
  final target = _readAliasTarget(reader);
  if (target.kind == ComponentAliasTargetKind.outer &&
      sort.kind != ComponentSortKind.component &&
      sort.kind != ComponentSortKind.componentType &&
      sort.coreKind != ComponentCoreSortKind.module &&
      sort.coreKind != ComponentCoreSortKind.type) {
    _invalidLead(code, 'component outer alias kind');
  }
  return ComponentAlias(sort: sort, target: target);
}

ComponentAliasTarget _readAliasTarget(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      return ComponentAliasTarget.export(
        instanceIndex: reader.readVarUint32(),
        name: reader.readName(),
      );
    case 0x01:
      return ComponentAliasTarget.coreExport(
        coreInstanceIndex: reader.readVarUint32(),
        name: reader.readName(),
      );
    case 0x02:
      return ComponentAliasTarget.outer(
        componentDepth: reader.readVarUint32(),
        index: reader.readVarUint32(),
      );
    default:
      _invalidLead(kind, 'alias');
  }
}

ComponentInstance _readInstance(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      final componentIndex = reader.readVarUint32();
      final argumentCount = reader.readVarUint32();
      final arguments = <ComponentInstantiationArgument>[];
      for (var i = 0; i < argumentCount; i++) {
        arguments.add(_readInstantiationArgument(reader));
      }
      return ComponentInstance.instantiate(
        componentIndex: componentIndex,
        arguments: List.unmodifiable(arguments),
      );
    case 0x01:
      final exportCount = reader.readVarUint32();
      final exports = <ComponentInlineExport>[];
      for (var i = 0; i < exportCount; i++) {
        exports.add(_readInlineExport(reader));
      }
      return ComponentInstance.inlineExports(
        exports: List.unmodifiable(exports),
      );
    default:
      _invalidLead(kind, 'instance');
  }
}

ComponentInstantiationArgument _readInstantiationArgument(ByteReader reader) {
  return ComponentInstantiationArgument(
    name: reader.readName(),
    sort: _readSortIndex(reader),
  );
}

ComponentInlineExport _readInlineExport(ByteReader reader) {
  return _readExternWithName(
    reader,
    'inline export',
    (name, versionSuffix, implementsInterface, externalId) =>
        ComponentInlineExport(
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

ComponentSortIndex _readSortIndex(ByteReader reader) {
  final sort = _readSort(reader);
  return ComponentSortIndex(
    kind: sort.kind,
    coreKind: sort.coreKind,
    index: reader.readVarUint32(),
  );
}

ComponentCoreSortIndex _readCoreSortIndex(ByteReader reader) {
  return ComponentCoreSortIndex(
    kind: _readCoreSortKind(reader),
    index: reader.readVarUint32(),
  );
}

ComponentSort _readSort(ByteReader reader, {bool alias = false}) {
  final sort = reader.readByte();
  switch (sort) {
    case 0x00:
      return ComponentSort(
        kind: ComponentSortKind.core,
        coreKind: _readCoreSortKind(reader, alias: alias),
      );
    case 0x01:
      return const ComponentSort(kind: ComponentSortKind.function);
    case 0x02:
      return const ComponentSort(kind: ComponentSortKind.value);
    case 0x03:
      return const ComponentSort(kind: ComponentSortKind.componentType);
    case 0x04:
      return const ComponentSort(kind: ComponentSortKind.component);
    case 0x05:
      return const ComponentSort(kind: ComponentSortKind.instance);
    default:
      _invalidLead(
        sort,
        alias ? 'component outer alias kind' : 'component external kind',
      );
  }
}

ComponentCoreSortKind _readCoreSortKind(
  ByteReader reader, {
  bool alias = false,
}) {
  final sort = reader.readByte();
  switch (sort) {
    case 0x00:
      return ComponentCoreSortKind.function;
    case 0x01:
      return ComponentCoreSortKind.table;
    case 0x02:
      return ComponentCoreSortKind.memory;
    case 0x03:
      return ComponentCoreSortKind.global;
    case 0x04:
      return ComponentCoreSortKind.tag;
    case 0x10:
      return ComponentCoreSortKind.type;
    case 0x11:
      return ComponentCoreSortKind.module;
    case 0x12:
      return ComponentCoreSortKind.instance;
    default:
      _invalidLead(
        sort,
        alias ? 'component outer alias kind' : 'component external kind',
      );
  }
}

ComponentExternDescriptor? _readOptionalExternDescriptor(ByteReader reader) {
  final present = reader.readByte();
  switch (present) {
    case 0x00:
      return null;
    case 0x01:
      return _readExternDescriptor(reader);
    default:
      _invalidLead(present, 'optional component export type');
  }
}

ComponentExternDescriptor _readExternDescriptor(ByteReader reader) {
  final kind = reader.readByte();
  switch (kind) {
    case 0x00:
      final coreKind = _readCoreSortKind(reader);
      if (coreKind != ComponentCoreSortKind.module) {
        _invalidLead(
          reader.bytes[reader.offset - 1],
          'component external kind',
        );
      }
      return ComponentExternDescriptor(
        kind: ComponentExternKind.coreModule,
        coreKind: coreKind,
        typeIndex: reader.readVarUint32(),
      );
    case 0x01:
      return ComponentExternDescriptor(
        kind: ComponentExternKind.function,
        typeIndex: reader.readVarUint32(),
      );
    case 0x02:
      return _readValueExternDescriptor(reader);
    case 0x03:
      return _readTypeExternDescriptor(reader);
    case 0x04:
      return ComponentExternDescriptor(
        kind: ComponentExternKind.component,
        typeIndex: reader.readVarUint32(),
      );
    case 0x05:
      return ComponentExternDescriptor(
        kind: ComponentExternKind.instance,
        typeIndex: reader.readVarUint32(),
      );
    default:
      _invalidLead(kind, 'component external kind');
  }
}

ComponentExternDescriptor _readValueExternDescriptor(ByteReader reader) {
  final boundOffset = reader.offset;
  final bound = reader.readByte();
  switch (bound) {
    case 0x00:
      return ComponentExternDescriptor(
        kind: ComponentExternKind.value,
        boundKind: ComponentExternBoundKind.equality,
        valueIndex: reader.readVarUint32(),
      );
    case 0x01:
      final valueType = _readComponentValueType(reader);
      return ComponentExternDescriptor(
        kind: ComponentExternKind.value,
        boundKind: ComponentExternBoundKind.valueType,
        valueType: valueType,
        valueTypeCode: _valueTypeCode(valueType),
      );
    default:
      reader.offset = boundOffset;
      final valueType = _readComponentValueType(reader);
      return ComponentExternDescriptor(
        kind: ComponentExternKind.value,
        boundKind: ComponentExternBoundKind.valueType,
        valueType: valueType,
        valueTypeCode: _valueTypeCode(valueType),
      );
  }
}

int? _valueTypeCode(ComponentValueType valueType) {
  final primitive = valueType.primitive;
  if (primitive == null) {
    return valueType.typeIndex;
  }
  return switch (primitive) {
    ComponentPrimitiveValueType.boolean => 0x7f,
    ComponentPrimitiveValueType.s8 => 0x7e,
    ComponentPrimitiveValueType.u8 => 0x7d,
    ComponentPrimitiveValueType.s16 => 0x7c,
    ComponentPrimitiveValueType.u16 => 0x7b,
    ComponentPrimitiveValueType.s32 => 0x7a,
    ComponentPrimitiveValueType.u32 => 0x79,
    ComponentPrimitiveValueType.s64 => 0x78,
    ComponentPrimitiveValueType.u64 => 0x77,
    ComponentPrimitiveValueType.f32 => 0x76,
    ComponentPrimitiveValueType.f64 => 0x75,
    ComponentPrimitiveValueType.char => 0x74,
    ComponentPrimitiveValueType.string => 0x73,
    ComponentPrimitiveValueType.errorContext => 0x64,
  };
}

ComponentExternDescriptor _readTypeExternDescriptor(ByteReader reader) {
  final bound = reader.readByte();
  switch (bound) {
    case 0x00:
      return ComponentExternDescriptor(
        kind: ComponentExternKind.componentType,
        boundKind: ComponentExternBoundKind.equality,
        typeIndex: reader.readVarUint32(),
      );
    case 0x01:
      return const ComponentExternDescriptor(
        kind: ComponentExternKind.componentType,
        boundKind: ComponentExternBoundKind.subtypeResource,
      );
    default:
      _invalidLead(bound, 'type bound');
  }
}

/// Core type references resolved against the lexical component scope.
extension ComponentCoreTypes on Component {
  /// Looks up a validated worker signature, including outer aliases.
  int threadArgumentCode(int index) =>
      _indexSpaces.coreTypes[index].parameterTypeCodes.single;
}
