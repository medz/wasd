import 'dart:convert';

/// WIT document boundary model for Preview2/Preview3 adapters.
///
/// This parser intentionally stops at package/interface/world boundaries. It
/// gives adapter generation a structured, diagnosable input without claiming
/// full WIT semantic coverage.
final class WitDocument {
  /// Creates a parsed WIT document from already-normalized declarations.
  WitDocument({
    required List<WitInterface> interfaces,
    required List<WitWorld> worlds,
    this.package,
  }) : interfaces = List<WitInterface>.unmodifiable(interfaces),
       worlds = List<WitWorld>.unmodifiable(worlds);

  /// Parses [source] into the package/interface/world boundary model.
  factory WitDocument.parse(String source, {String sourceName = '<wit>'}) {
    return _WitParser(source, sourceName).parse();
  }

  /// Optional top-level WIT package declaration.
  final WitPackage? package;

  /// Top-level interfaces declared by this document.
  final List<WitInterface> interfaces;

  /// Top-level worlds declared by this document.
  final List<WitWorld> worlds;

  /// Returns the interface named [name], if this document declares one.
  WitInterface? interfaceNamed(String name) {
    for (final interface in interfaces) {
      if (interface.name == name) {
        return interface;
      }
    }
    return null;
  }

  /// Returns the world named [name], if this document declares one.
  WitWorld? worldNamed(String name) {
    for (final world in worlds) {
      if (world.name == name) {
        return world;
      }
    }
    return null;
  }
}

/// Top-level `package namespace:name@version;` declaration.
final class WitPackage {
  /// Creates a package declaration boundary.
  const WitPackage({
    required this.namespace,
    required this.name,
    required this.span,
    this.version,
  });

  /// Package namespace before `:`.
  final String namespace;

  /// Package name after `:`.
  final String name;

  /// Optional package version after `@`.
  final String? version;

  /// Source span for the package name boundary.
  final WitSpan span;

  /// Canonical text form of the package declaration target.
  String get text {
    final suffix = version == null ? '' : '@$version';
    return '$namespace:$name$suffix';
  }
}

/// Top-level WIT interface boundary.
final class WitInterface {
  /// Creates an interface declaration boundary.
  WitInterface({
    required this.name,
    required List<WitFunction> functions,
    required List<WitRecord> records,
    required List<WitVariant> variants,
    required List<WitFlags> flags,
    required List<WitEnum> enums,
    required List<WitResource> resources,
    required List<WitTypeAlias> typeAliases,
    required List<WitUse> uses,
    required this.span,
  }) : functions = List<WitFunction>.unmodifiable(functions),
       records = List<WitRecord>.unmodifiable(records),
       variants = List<WitVariant>.unmodifiable(variants),
       flags = List<WitFlags>.unmodifiable(flags),
       enums = List<WitEnum>.unmodifiable(enums),
       resources = List<WitResource>.unmodifiable(resources),
       typeAliases = List<WitTypeAlias>.unmodifiable(typeAliases),
       uses = List<WitUse>.unmodifiable(uses);

  /// Interface name.
  final String name;

  /// Function declarations captured directly in this interface.
  final List<WitFunction> functions;

  /// Record declarations captured directly in this interface.
  final List<WitRecord> records;

  /// Variant declarations captured directly in this interface.
  final List<WitVariant> variants;

  /// Flags declarations captured directly in this interface.
  final List<WitFlags> flags;

  /// Enum declarations captured directly in this interface.
  final List<WitEnum> enums;

  /// Resource declarations captured directly in this interface.
  final List<WitResource> resources;

  /// Type aliases declared directly in this interface.
  final List<WitTypeAlias> typeAliases;

  /// `use` declarations captured directly in this interface.
  final List<WitUse> uses;

  /// Source span for the interface name.
  final WitSpan span;

  /// Returns the record named [name], if this interface declares one.
  WitRecord? recordNamed(String name) {
    for (final record in records) {
      if (record.name == name) {
        return record;
      }
    }
    return null;
  }

  /// Returns the variant named [name], if this interface declares one.
  WitVariant? variantNamed(String name) {
    for (final variant in variants) {
      if (variant.name == name) {
        return variant;
      }
    }
    return null;
  }

  /// Returns the flags type named [name], if this interface declares one.
  WitFlags? flagsNamed(String name) {
    for (final flagsType in flags) {
      if (flagsType.name == name) {
        return flagsType;
      }
    }
    return null;
  }

  /// Returns the enum named [name], if this interface declares one.
  WitEnum? enumNamed(String name) {
    for (final enum_ in enums) {
      if (enum_.name == name) {
        return enum_;
      }
    }
    return null;
  }

  /// Returns the resource named [name], if this interface declares one.
  WitResource? resourceNamed(String name) {
    for (final resource in resources) {
      if (resource.name == name) {
        return resource;
      }
    }
    return null;
  }

  /// Returns the type alias named [name], if this interface declares one.
  WitTypeAlias? typeAliasNamed(String name) {
    for (final alias in typeAliases) {
      if (alias.name == name) {
        return alias;
      }
    }
    return null;
  }

  /// Returns the used type item aliased as [name], if this interface has one.
  WitUseItem? useItemNamed(String name) {
    for (final use in uses) {
      for (final item in use.items) {
        if (item.alias == name) {
          return item;
        }
      }
    }
    return null;
  }
}

/// Record type declared directly in a WIT interface.
final class WitRecord {
  /// Creates a WIT record declaration boundary.
  WitRecord({
    required this.name,
    required List<WitRecordField> fields,
    required this.span,
    this.externalId,
  }) : fields = List<WitRecordField>.unmodifiable(fields);

  /// Record name.
  final String name;

  /// Ordered record fields.
  final List<WitRecordField> fields;

  /// Source span for the record name.
  final WitSpan span;

  /// Optional platform identifier; the WIT name remains the linking key.
  final String? externalId;
}

/// Field declared directly in a WIT record.
final class WitRecordField {
  /// Creates a WIT record field boundary.
  const WitRecordField({
    required this.name,
    required this.type,
    required this.span,
  });

  /// Field name.
  final String name;

  /// Compact field type text.
  final String type;

  /// Source span for the field name.
  final WitSpan span;
}

/// Variant type declared directly in a WIT interface.
final class WitVariant {
  /// Creates a WIT variant declaration boundary.
  WitVariant({
    required this.name,
    required List<WitVariantCase> cases,
    required this.span,
    this.externalId,
  }) : cases = List<WitVariantCase>.unmodifiable(cases);

  /// Variant name.
  final String name;

  /// Ordered variant cases.
  final List<WitVariantCase> cases;

  /// Source span for the variant name.
  final WitSpan span;

  /// Optional platform identifier; the WIT name remains the linking key.
  final String? externalId;
}

/// Case declared directly in a WIT variant.
final class WitVariantCase {
  /// Creates a WIT variant case boundary.
  const WitVariantCase({
    required this.name,
    required this.type,
    required this.span,
  });

  /// Case name.
  final String name;

  /// Compact payload type text, if this case carries a payload.
  final String? type;

  /// Source span for the case name.
  final WitSpan span;
}

/// Flags type declared directly in a WIT interface.
final class WitFlags {
  /// Creates a WIT flags declaration boundary.
  WitFlags({
    required this.name,
    required List<WitLabel> labels,
    required this.span,
    this.externalId,
  }) : labels = List<WitLabel>.unmodifiable(labels);

  /// Flags type name.
  final String name;

  /// Ordered flag labels.
  final List<WitLabel> labels;

  /// Source span for the flags name.
  final WitSpan span;

  /// Optional platform identifier; the WIT name remains the linking key.
  final String? externalId;
}

/// Enum type declared directly in a WIT interface.
final class WitEnum {
  /// Creates a WIT enum declaration boundary.
  WitEnum({
    required this.name,
    required List<WitLabel> cases,
    required this.span,
    this.externalId,
  }) : cases = List<WitLabel>.unmodifiable(cases);

  /// Enum name.
  final String name;

  /// Ordered enum cases.
  final List<WitLabel> cases;

  /// Source span for the enum name.
  final WitSpan span;

  /// Optional platform identifier; the WIT name remains the linking key.
  final String? externalId;
}

/// Label declared in a WIT flags or enum type.
final class WitLabel {
  /// Creates a WIT label boundary.
  const WitLabel({required this.name, required this.span});

  /// Label name.
  final String name;

  /// Source span for the label name.
  final WitSpan span;
}

/// Resource type declared directly in a WIT interface.
final class WitResource {
  /// Creates a WIT resource declaration boundary.
  const WitResource({required this.name, required this.span, this.externalId});

  /// Resource name.
  final String name;

  /// Source span for the resource name.
  final WitSpan span;

  /// Optional platform identifier; the WIT name remains the linking key.
  final String? externalId;
}

/// Type alias declared directly in a WIT interface.
final class WitTypeAlias {
  /// Creates a WIT type alias boundary.
  const WitTypeAlias({
    required this.name,
    required this.target,
    required this.span,
    this.externalId,
  });

  /// Alias name.
  final String name;

  /// Compact aliased type text after `=`.
  final String target;

  /// Source span for the alias name.
  final WitSpan span;

  /// Optional platform identifier; the WIT name remains the linking key.
  final String? externalId;
}

/// WIT `use target.{items}` declaration captured in an interface.
final class WitUse {
  /// Creates a WIT use boundary.
  WitUse({
    required this.target,
    required List<WitUseItem> items,
    required this.span,
  }) : items = List<WitUseItem>.unmodifiable(items);

  /// Qualified interface target being used.
  final WitTarget target;

  /// Used items, preserving declaration order.
  final List<WitUseItem> items;

  /// Source span for the use declaration target.
  final WitSpan span;
}

/// One item inside a WIT `use` declaration.
final class WitUseItem {
  /// Creates a WIT use item boundary.
  const WitUseItem({
    required this.name,
    required this.alias,
    required this.target,
    required this.span,
  });

  /// Name exported by the used interface.
  final String name;

  /// Local alias available in the current interface.
  final String alias;

  /// Target interface containing [name].
  final WitTarget target;

  /// Source span for the item name.
  final WitSpan span;
}

/// Function boundary declared directly in a WIT interface.
final class WitFunction {
  /// Creates a WIT function boundary.
  const WitFunction({
    required this.name,
    required this.signature,
    required this.span,
    this.externalId,
    this.isConstructor = false,
  });

  /// Function name before `:`.
  final String name;

  /// Compact signature text after `:` and before `;`.
  final String signature;

  /// Whether this is resource constructor syntax rather than a named function.
  final bool isConstructor;

  /// Callback name, retaining the historical spelling of a resource method
  /// named `constructor` so it cannot alias the resource's constructor.
  String get callbackName => !isConstructor && name.endsWith('.constructor')
      ? '${name.substring(0, name.length - 'constructor'.length)}%constructor'
      : name;

  /// Source span for the function name.
  final WitSpan span;

  /// Optional platform identifier; the WIT name remains the linking key.
  final String? externalId;

  /// Whether the signature is an `async func`.
  bool get isAsync => signature.contains('asyncfunc');

  /// Whether this function uses Preview3-native async surface syntax.
  bool get usesPreview3AsyncFeatures =>
      isAsync || signature.contains('stream<') || signature.contains('future<');
}

/// Top-level WIT world boundary.
final class WitWorld {
  /// Creates a world declaration boundary.
  WitWorld({
    required this.name,
    required List<WitWorldItem> items,
    required this.span,
  }) : items = List<WitWorldItem>.unmodifiable(items);

  /// World name.
  final String name;

  /// Import/export items declared directly in this world.
  final List<WitWorldItem> items;

  /// Source span for the world name.
  final WitSpan span;

  /// Import items declared directly in this world.
  Iterable<WitWorldItem> get imports =>
      items.where((item) => item.direction == WitWorldItemDirection.import);

  /// Export items declared directly in this world.
  Iterable<WitWorldItem> get exports =>
      items.where((item) => item.direction == WitWorldItemDirection.export);

  /// Include items declared directly in this world.
  Iterable<WitWorldItem> get includes =>
      items.where((item) => item.direction == WitWorldItemDirection.include);
}

/// Direction of a WIT world boundary item.
enum WitWorldItemDirection {
  /// `import` world item.
  import,

  /// `export` world item.
  export,

  /// `include` world item.
  include,
}

/// Import or export target declared directly in a WIT world.
final class WitWorldItem {
  /// Creates a world item boundary.
  const WitWorldItem({
    required this.direction,
    required this.target,
    required this.span,
    this.name,
    this.externalId,
    this.renames = const <String, String>{},
  });

  /// Whether this item is an import or export.
  final WitWorldItemDirection direction;

  /// Plain binding label for an explicitly named import or export.
  final String? name;

  /// Optional platform identifier; it does not replace [name].
  final String? externalId;

  /// Plain-name substitutions on an `include ... with` item.
  final Map<String, String> renames;

  /// Parsed item target.
  final WitTarget target;

  /// Source span for the item target.
  final WitSpan span;

  /// Whether this item is an import.
  bool get isImport => direction == WitWorldItemDirection.import;

  /// Whether this item is an export.
  bool get isExport => direction == WitWorldItemDirection.export;
}

/// WIT world import/export target text.
final class WitTarget {
  /// Creates a target boundary.
  const WitTarget({required this.text, required this.span});

  /// Target text without trivia.
  final String text;

  /// Source span for the target start.
  final WitSpan span;

  /// Whether this target names an external package/interface path.
  bool get isQualified =>
      text.contains(':') || text.contains('/') || text.contains('@');

  /// Whether this target names a local interface in the same document.
  bool get isLocal => !isQualified;
}

/// Source span used for WIT diagnostics.
final class WitSpan {
  /// Creates a source span.
  const WitSpan({
    required this.sourceName,
    required this.offset,
    required this.line,
    required this.column,
    required this.length,
  });

  /// Human-readable source name.
  final String sourceName;

  /// Zero-based byte-like string offset in the Dart source string.
  final int offset;

  /// One-based line number.
  final int line;

  /// One-based column number.
  final int column;

  /// Span length in UTF-16 code units.
  final int length;

  /// `source:line:column` diagnostic location.
  String get location => '$sourceName:$line:$column';
}

/// Structured WIT parse diagnostic.
final class WitDiagnostic {
  /// Creates a parse diagnostic.
  const WitDiagnostic({
    required this.sourceName,
    required this.line,
    required this.column,
    required this.message,
  });

  /// Human-readable source name.
  final String sourceName;

  /// One-based line number.
  final int line;

  /// One-based column number.
  final int column;

  /// Diagnostic message.
  final String message;

  @override
  String toString() => '$sourceName:$line:$column: $message';
}

/// Exception thrown when WIT boundary parsing fails.
final class WitParseException implements Exception {
  /// Creates a WIT parse exception from [diagnostic].
  const WitParseException(this.diagnostic);

  /// Structured parse diagnostic.
  final WitDiagnostic diagnostic;

  @override
  String toString() => diagnostic.toString();
}

final class _WitParser {
  _WitParser(String source, String sourceName)
    : _lexer = _WitLexer(source, sourceName) {
    _advance();
  }

  final _WitLexer _lexer;
  final _interfacesByName = <String, WitInterface>{};
  final _worldsByName = <String, WitWorld>{};
  late _WitToken _current;

  WitDocument parse() {
    WitPackage? package;
    final interfaces = <WitInterface>[];
    final worlds = <WitWorld>[];

    while (!_checkKind(_WitTokenKind.eof)) {
      if (_checkSymbol('@')) {
        _skipAnnotation();
        continue;
      }
      if (_matchWord('package')) {
        if (package != null) {
          _fail(_current.span, 'duplicate package declaration');
        }
        package = _parsePackage();
        continue;
      }
      if (_matchWord('interface')) {
        final interface = _parseInterface();
        final first = _interfacesByName[interface.name];
        if (first != null) {
          _fail(
            interface.span,
            "duplicate interface '${interface.name}'; first declared at "
            '${first.span.location}',
          );
        }
        _interfacesByName[interface.name] = interface;
        interfaces.add(interface);
        continue;
      }
      if (_matchWord('world')) {
        final world = _parseWorld();
        final first = _worldsByName[world.name];
        if (first != null) {
          _fail(
            world.span,
            "duplicate world '${world.name}'; first declared at "
            '${first.span.location}',
          );
        }
        _worldsByName[world.name] = world;
        worlds.add(world);
        continue;
      }
      _fail(
        _current.span,
        "expected 'package', 'interface', or 'world', found "
        "'${_current.lexeme}'",
      );
    }

    for (final world in worlds) {
      _validateWorldReferences(world);
    }

    return WitDocument(
      package: package,
      interfaces: interfaces,
      worlds: worlds,
    );
  }

  WitPackage _parsePackage() {
    final namespace = _expectWord('package namespace');
    _expectSymbol(':');
    final name = _expectWord('package name');
    String? version;
    if (_matchSymbol('@')) {
      final versionStart = _current.span;
      final versionText = StringBuffer();
      while (!_checkSymbol(';') && !_checkKind(_WitTokenKind.eof)) {
        versionText.write(_current.lexeme);
        _advance();
      }
      if (versionText.isEmpty) {
        _fail(versionStart, 'expected package version after @');
      }
      version = versionText.toString();
    }
    _expectSymbol(';');
    return WitPackage(
      namespace: namespace.identifier,
      name: name.identifier,
      version: version,
      span: namespace.span,
    );
  }

  WitInterface _parseInterface() {
    final name = _expectWord('interface name');
    _expectSymbol('{');
    final functions = <WitFunction>[];
    final records = <WitRecord>[];
    final variants = <WitVariant>[];
    final flags = <WitFlags>[];
    final enums = <WitEnum>[];
    final resources = <WitResource>[];
    final typeAliases = <WitTypeAlias>[];
    final uses = <WitUse>[];
    _parseInterfaceBlock(
      functions,
      records,
      variants,
      flags,
      enums,
      resources,
      typeAliases: typeAliases,
      uses: uses,
      prefix: '',
      receiverResource: null,
    );
    return WitInterface(
      name: name.identifier,
      functions: functions,
      records: records,
      variants: variants,
      flags: flags,
      enums: enums,
      resources: resources,
      typeAliases: typeAliases,
      uses: uses,
      span: name.span,
    );
  }

  void _parseInterfaceBlock(
    List<WitFunction> functions,
    List<WitRecord> records,
    List<WitVariant> variantTypes,
    List<WitFlags> flagsTypes,
    List<WitEnum> enumTypes,
    List<WitResource> resourceTypes, {
    required List<WitTypeAlias> typeAliases,
    required List<WitUse> uses,
    required String prefix,
    required String? receiverResource,
  }) {
    while (!_checkSymbol('}') && !_checkKind(_WitTokenKind.eof)) {
      final externalId = _parseAnnotations(allowExternalId: true);
      if (externalId != null && _checkWord('use')) {
        _fail(_current.span, 'external-id is not valid on a use declaration');
      }
      if (_matchWord('use')) {
        final use = _parseUse();
        _failDuplicateUseItems(
          use,
          records,
          variantTypes,
          flagsTypes,
          enumTypes,
          resourceTypes,
          typeAliases,
          uses,
        );
        uses.add(use);
        continue;
      }
      if (_matchWord('type')) {
        final alias = _parseTypeAlias(externalId: externalId);
        _failDuplicateInterfaceType(
          alias.name,
          alias.span,
          records,
          variantTypes,
          flagsTypes,
          enumTypes,
          resourceTypes,
          typeAliases,
          uses,
        );
        typeAliases.add(alias);
        continue;
      }
      if (_matchWord('record')) {
        final record = _parseRecord(externalId: externalId);
        _failDuplicateInterfaceType(
          record.name,
          record.span,
          records,
          variantTypes,
          flagsTypes,
          enumTypes,
          resourceTypes,
          typeAliases,
          uses,
        );
        records.add(record);
        continue;
      }
      if (_matchWord('variant')) {
        final variant = _parseVariant(externalId: externalId);
        _failDuplicateInterfaceType(
          variant.name,
          variant.span,
          records,
          variantTypes,
          flagsTypes,
          enumTypes,
          resourceTypes,
          typeAliases,
          uses,
        );
        variantTypes.add(variant);
        continue;
      }
      if (_matchWord('flags')) {
        final flags = _parseFlags(externalId: externalId);
        _failDuplicateInterfaceType(
          flags.name,
          flags.span,
          records,
          variantTypes,
          flagsTypes,
          enumTypes,
          resourceTypes,
          typeAliases,
          uses,
        );
        flagsTypes.add(flags);
        continue;
      }
      if (_matchWord('enum')) {
        final enum_ = _parseEnum(externalId: externalId);
        _failDuplicateInterfaceType(
          enum_.name,
          enum_.span,
          records,
          variantTypes,
          flagsTypes,
          enumTypes,
          resourceTypes,
          typeAliases,
          uses,
        );
        enumTypes.add(enum_);
        continue;
      }
      if (_matchWord('resource')) {
        _parseResource(
          functions,
          records,
          variantTypes,
          flagsTypes,
          enumTypes,
          resourceTypes,
          typeAliases: typeAliases,
          uses: uses,
          prefix: prefix,
          externalId: externalId,
        );
        continue;
      }
      if (_checkKind(_WitTokenKind.word)) {
        final item = _current;
        _advance();
        if (receiverResource != null &&
            item.lexeme == 'constructor' &&
            _checkSymbol('(')) {
          final params = _parseConstructorParams(item.span);
          _addInterfaceFunction(
            functions,
            WitFunction(
              name: '$prefix${item.identifier}',
              signature: 'func($params)->$receiverResource',
              span: item.span,
              externalId: externalId,
              isConstructor: true,
            ),
          );
          continue;
        }
        if (_matchSymbol(':')) {
          final parsedSignature = _parseInterfaceItemSignature(item.span);
          final signature = _normalizeResourceFunctionSignature(
            parsedSignature,
            receiverResource,
          );
          if (_isFunctionSignature(signature)) {
            _addInterfaceFunction(
              functions,
              WitFunction(
                name: '$prefix${item.identifier}',
                signature: signature,
                span: item.span,
                externalId: externalId,
              ),
            );
          }
          continue;
        }
        if (_checkSymbol('{')) {
          _advance();
          _parseInterfaceBlock(
            functions,
            records,
            variantTypes,
            flagsTypes,
            enumTypes,
            resourceTypes,
            typeAliases: typeAliases,
            uses: uses,
            prefix: '$prefix${item.identifier}.',
            receiverResource: receiverResource,
          );
          continue;
        }
        continue;
      }
      if (_checkSymbol('{')) {
        _advance();
        _parseInterfaceBlock(
          functions,
          records,
          variantTypes,
          flagsTypes,
          enumTypes,
          resourceTypes,
          typeAliases: typeAliases,
          uses: uses,
          prefix: prefix,
          receiverResource: receiverResource,
        );
        continue;
      }
      _advance();
    }
    _expectSymbol('}');
  }

  void _addInterfaceFunction(
    List<WitFunction> functions,
    WitFunction function,
  ) {
    for (final first in functions) {
      if (first.name == function.name &&
          first.isConstructor == function.isConstructor) {
        _fail(
          function.span,
          "duplicate function '${function.name}'; first declared at "
          '${first.span.location}',
        );
      }
    }
    functions.add(function);
  }

  String _parseConstructorParams(WitSpan start) {
    final text = StringBuffer();
    _expectSymbol('(');
    var parenDepth = 1;
    var angleDepth = 0;
    while (!_checkKind(_WitTokenKind.eof)) {
      if (_checkSymbol('(')) {
        parenDepth++;
      } else if (_checkSymbol(')') && angleDepth == 0) {
        parenDepth--;
        if (parenDepth == 0) {
          _advance();
          _expectSymbol(';');
          return text.toString();
        }
      } else if (_checkSymbol('<')) {
        angleDepth++;
      } else if (_checkSymbol('>') && angleDepth > 0) {
        angleDepth--;
      }
      text.write(_current.lexeme);
      _advance();
    }
    _fail(start, 'unterminated resource constructor');
  }

  WitUse _parseUse() {
    final targetStart = _current.span;
    final targetText = StringBuffer();
    while (!_checkKind(_WitTokenKind.eof)) {
      if (_checkSymbol('.')) {
        final dot = _current;
        _advance();
        if (_checkSymbol('{')) {
          break;
        }
        targetText.write(dot.lexeme);
        continue;
      }
      if (_checkSymbol(';') || _checkSymbol('}')) {
        _fail(targetStart, 'unterminated WIT use declaration');
      }
      targetText.write(_current.identifier);
      _advance();
    }
    if (targetText.isEmpty) {
      _fail(targetStart, 'expected WIT use target');
    }
    _expectSymbol('{');
    final target = WitTarget(text: targetText.toString(), span: targetStart);
    final items = <WitUseItem>[];
    while (!_checkSymbol('}') && !_checkKind(_WitTokenKind.eof)) {
      final item = _expectWord('use item name');
      var alias = item.identifier;
      if (_matchWord('as')) {
        alias = _expectWord('use item alias').identifier;
      }
      final first = _useItemNamed(items, alias);
      if (first != null) {
        _fail(
          item.span,
          "duplicate use item alias '$alias'; first declared at "
          '${first.span.location}',
        );
      }
      items.add(
        WitUseItem(
          name: item.identifier,
          alias: alias,
          target: target,
          span: item.span,
        ),
      );
      _matchSymbol(',');
    }
    _expectSymbol('}');
    _expectSymbol(';');
    if (items.isEmpty) {
      _fail(targetStart, 'WIT use declaration must name at least one item');
    }
    return WitUse(target: target, items: items, span: targetStart);
  }

  WitTypeAlias _parseTypeAlias({String? externalId}) {
    final name = _expectWord('type alias name');
    _expectSymbol('=');
    final target = _parseInterfaceItemSignature(name.span);
    if (target.isEmpty) {
      _fail(name.span, "type alias '${name.lexeme}' has empty target");
    }
    return WitTypeAlias(
      name: name.identifier,
      target: target,
      span: name.span,
      externalId: externalId,
    );
  }

  void _parseResource(
    List<WitFunction> functions,
    List<WitRecord> records,
    List<WitVariant> variantTypes,
    List<WitFlags> flagsTypes,
    List<WitEnum> enumTypes,
    List<WitResource> resourceTypes, {
    required List<WitTypeAlias> typeAliases,
    required List<WitUse> uses,
    required String prefix,
    String? externalId,
  }) {
    final name = _expectWord('resource name');
    _failDuplicateInterfaceType(
      name.identifier,
      name.span,
      records,
      variantTypes,
      flagsTypes,
      enumTypes,
      resourceTypes,
      typeAliases,
      uses,
    );
    resourceTypes.add(
      WitResource(
        name: name.identifier,
        span: name.span,
        externalId: externalId,
      ),
    );
    if (_matchSymbol(';')) {
      return;
    }
    _expectSymbol('{');
    _parseInterfaceBlock(
      functions,
      records,
      variantTypes,
      flagsTypes,
      enumTypes,
      resourceTypes,
      typeAliases: typeAliases,
      uses: uses,
      prefix: '$prefix${name.identifier}.',
      receiverResource: name.lexeme,
    );
  }

  WitRecord _parseRecord({String? externalId}) {
    final name = _expectWord('record name');
    _expectSymbol('{');
    final fields = <WitRecordField>[];
    while (!_checkSymbol('}') && !_checkKind(_WitTokenKind.eof)) {
      if (_checkSymbol('@')) {
        _skipAnnotation();
        continue;
      }
      final field = _expectWord('record field name');
      _expectSymbol(':');
      final type = _parseInterfaceItemSignature(field.span);
      if (type.isEmpty) {
        _fail(field.span, "record field '${field.lexeme}' has empty type");
      }
      fields.add(
        WitRecordField(name: field.identifier, type: type, span: field.span),
      );
    }
    _expectSymbol('}');
    return WitRecord(
      name: name.identifier,
      fields: fields,
      span: name.span,
      externalId: externalId,
    );
  }

  WitVariant _parseVariant({String? externalId}) {
    final name = _expectWord('variant name');
    _expectSymbol('{');
    final cases = <WitVariantCase>[];
    while (!_checkSymbol('}') && !_checkKind(_WitTokenKind.eof)) {
      if (_checkSymbol('@')) {
        _skipAnnotation();
        continue;
      }
      final case_ = _expectWord('variant case name');
      final first = _variantCaseNamed(cases, case_.identifier);
      if (first != null) {
        _fail(
          case_.span,
          "duplicate variant case '${case_.lexeme}'; first declared at "
          '${first.span.location}',
        );
      }
      final type = _matchSymbol('(')
          ? _parseVariantCasePayloadType(case_.span)
          : null;
      cases.add(
        WitVariantCase(name: case_.identifier, type: type, span: case_.span),
      );
      _matchSymbol(',');
    }
    _expectSymbol('}');
    return WitVariant(
      name: name.identifier,
      cases: cases,
      span: name.span,
      externalId: externalId,
    );
  }

  String _parseVariantCasePayloadType(WitSpan start) {
    final text = StringBuffer();
    var parenDepth = 1;
    var angleDepth = 0;
    while (!_checkKind(_WitTokenKind.eof)) {
      if (_checkSymbol('(')) {
        parenDepth++;
      } else if (_checkSymbol(')') && angleDepth == 0) {
        parenDepth--;
        if (parenDepth == 0) {
          _advance();
          final result = text.toString();
          if (result.isEmpty) {
            _fail(start, 'variant case payload has empty type');
          }
          return result;
        }
      } else if (_checkSymbol('<')) {
        angleDepth++;
      } else if (_checkSymbol('>') && angleDepth > 0) {
        angleDepth--;
      }
      text.write(_current.lexeme);
      _advance();
    }
    _fail(start, 'unterminated variant case payload type');
  }

  WitFlags _parseFlags({String? externalId}) {
    final name = _expectWord('flags name');
    _expectSymbol('{');
    final labels = _parseLabels('flag');
    return WitFlags(
      name: name.identifier,
      labels: labels,
      span: name.span,
      externalId: externalId,
    );
  }

  WitEnum _parseEnum({String? externalId}) {
    final name = _expectWord('enum name');
    _expectSymbol('{');
    final cases = _parseLabels('enum case');
    return WitEnum(
      name: name.identifier,
      cases: cases,
      span: name.span,
      externalId: externalId,
    );
  }

  List<WitLabel> _parseLabels(String labelKind) {
    final labels = <WitLabel>[];
    while (!_checkSymbol('}') && !_checkKind(_WitTokenKind.eof)) {
      if (_checkSymbol('@')) {
        _skipAnnotation();
        continue;
      }
      final label = _expectWord(labelKind);
      final first = _labelNamed(labels, label.identifier);
      if (first != null) {
        _fail(
          label.span,
          "duplicate $labelKind '${label.lexeme}'; first declared at "
          '${first.span.location}',
        );
      }
      labels.add(WitLabel(name: label.identifier, span: label.span));
      _matchSymbol(',');
    }
    _expectSymbol('}');
    return labels;
  }

  WitRecord? _recordNamed(List<WitRecord> records, String name) {
    for (final record in records) {
      if (record.name == name) {
        return record;
      }
    }
    return null;
  }

  WitVariantCase? _variantCaseNamed(List<WitVariantCase> cases, String name) {
    for (final case_ in cases) {
      if (case_.name == name) {
        return case_;
      }
    }
    return null;
  }

  WitLabel? _labelNamed(List<WitLabel> labels, String name) {
    for (final label in labels) {
      if (label.name == name) {
        return label;
      }
    }
    return null;
  }

  WitUseItem? _useItemNamed(List<WitUseItem> items, String alias) {
    for (final item in items) {
      if (item.alias == alias) {
        return item;
      }
    }
    return null;
  }

  void _failDuplicateUseItems(
    WitUse use,
    List<WitRecord> records,
    List<WitVariant> variants,
    List<WitFlags> flags,
    List<WitEnum> enums,
    List<WitResource> resources,
    List<WitTypeAlias> aliases,
    List<WitUse> uses,
  ) {
    for (final item in use.items) {
      _failDuplicateInterfaceType(
        item.alias,
        item.span,
        records,
        variants,
        flags,
        enums,
        resources,
        aliases,
        uses,
      );
    }
  }

  void _failDuplicateInterfaceType(
    String name,
    WitSpan span,
    List<WitRecord> records,
    List<WitVariant> variants,
    List<WitFlags> flags,
    List<WitEnum> enums,
    List<WitResource> resources,
    List<WitTypeAlias> aliases,
    List<WitUse> uses,
  ) {
    final first = _interfaceTypeNamed(
      name,
      records,
      variants,
      flags,
      enums,
      resources,
      aliases,
      uses,
    );
    if (first == null) {
      return;
    }
    _fail(
      span,
      "duplicate interface type '$name'; first ${first.kind} declared at "
      '${first.span.location}',
    );
  }

  ({String kind, WitSpan span})? _interfaceTypeNamed(
    String name,
    List<WitRecord> records,
    List<WitVariant> variants,
    List<WitFlags> flags,
    List<WitEnum> enums,
    List<WitResource> resources,
    List<WitTypeAlias> aliases,
    List<WitUse> uses,
  ) {
    final record = _recordNamed(records, name);
    if (record != null) {
      return (kind: 'record', span: record.span);
    }
    for (final variant in variants) {
      if (variant.name == name) {
        return (kind: 'variant', span: variant.span);
      }
    }
    for (final flagsType in flags) {
      if (flagsType.name == name) {
        return (kind: 'flags', span: flagsType.span);
      }
    }
    for (final enum_ in enums) {
      if (enum_.name == name) {
        return (kind: 'enum', span: enum_.span);
      }
    }
    for (final resource in resources) {
      if (resource.name == name) {
        return (kind: 'resource', span: resource.span);
      }
    }
    for (final alias in aliases) {
      if (alias.name == name) {
        return (kind: 'type alias', span: alias.span);
      }
    }
    for (final use in uses) {
      for (final item in use.items) {
        if (item.alias == name) {
          return (kind: 'use item', span: item.span);
        }
      }
    }
    return null;
  }

  WitWorld _parseWorld() {
    final name = _expectWord('world name');
    _expectSymbol('{');
    final items = <WitWorldItem>[];
    while (!_checkSymbol('}') && !_checkKind(_WitTokenKind.eof)) {
      final externalId = _parseAnnotations(allowExternalId: true);
      if (_matchWord('import')) {
        items.add(
          _parseWorldItem(WitWorldItemDirection.import, externalId: externalId),
        );
        continue;
      }
      if (_matchWord('export')) {
        items.add(
          _parseWorldItem(WitWorldItemDirection.export, externalId: externalId),
        );
        continue;
      }
      if (externalId != null) {
        _fail(_current.span, 'external-id requires a named import or export');
      }
      if (_matchWord('include')) {
        items.add(_parseWorldItem(WitWorldItemDirection.include));
        continue;
      }
      _skipWorldDeclaration();
    }
    _expectSymbol('}');
    return WitWorld(name: name.identifier, items: items, span: name.span);
  }

  WitWorldItem _parseWorldItem(
    WitWorldItemDirection direction, {
    String? externalId,
  }) {
    final tokens = <_WitToken>[];
    final targetStart = _current.span;
    final renames = <String, String>{};
    var terminated = false;
    while (!_checkSymbol(';') && !_checkKind(_WitTokenKind.eof)) {
      if (_checkSymbol('}')) break;
      if (direction == WitWorldItemDirection.include && _matchWord('with')) {
        _expectSymbol('{');
        while (!_checkSymbol('}') && !_checkKind(_WitTokenKind.eof)) {
          final from = _expectWord('included plain name');
          if (!_matchWord('as')) _fail(_current.span, "expected 'as'");
          final to = _expectWord('included plain name replacement');
          if (renames.containsKey(from.identifier)) {
            _fail(from.span, "duplicate include rename '${from.lexeme}'");
          }
          renames[from.identifier] = to.identifier;
          if (!_matchSymbol(',')) break;
        }
        _expectSymbol('}');
        _matchSymbol(';');
        terminated = true;
        break;
      }
      if (_checkSymbol('{')) {
        _advance();
        _skipBalancedBlock();
        _matchSymbol(';');
        terminated = true;
        break;
      }
      tokens.add(_current);
      _advance();
    }
    if (_matchSymbol(';')) terminated = true;
    if (tokens.isEmpty) {
      _fail(targetStart, 'expected world ${direction.name} target');
    }
    if (!terminated) {
      _fail(targetStart, 'unterminated world ${direction.name} target');
    }
    String? name;
    var targetTokens = tokens;
    if (direction != WitWorldItemDirection.include &&
        tokens.length >= 3 &&
        tokens[0].kind == _WitTokenKind.word &&
        tokens[1].lexeme == ':' &&
        (tokens[0].span.offset + tokens[0].span.length <
                tokens[1].span.offset ||
            tokens[1].span.offset + tokens[1].span.length <
                tokens[2].span.offset)) {
      name = tokens[0].identifier;
      // Function and inline-interface boundaries keep their existing compact
      // target spelling; only named interface references are expanded here.
      if (tokens[2].lexeme != 'interface' &&
          tokens[2].lexeme != 'func' &&
          tokens[2].lexeme != 'async') {
        targetTokens = tokens.sublist(2);
      }
    }
    if (externalId != null && name == null) {
      _fail(targetStart, 'external-id requires a plain binding name');
    }
    final target = WitTarget(
      text: targetTokens.map((token) => token.identifier).join(),
      span: targetTokens.first.span,
    );
    if (name == null &&
        target.text.contains(':') &&
        !target.text.contains('/')) {
      _fail(target.span, 'expected an interface path or a spaced plain label');
    }
    return WitWorldItem(
      direction: direction,
      name: name,
      target: target,
      span: targetStart,
      externalId: externalId,
      renames: Map<String, String>.unmodifiable(renames),
    );
  }

  void _validateWorldReferences(WitWorld world) {
    for (final item in world.items) {
      if (!item.target.isLocal) {
        continue;
      }
      final found = item.direction == WitWorldItemDirection.include
          ? _worldsByName.containsKey(item.target.text)
          : _interfacesByName.containsKey(item.target.text);
      if (found) {
        continue;
      }
      final direction = item.direction.name;
      final boundary = item.direction == WitWorldItemDirection.include
          ? 'world'
          : 'interface';
      _fail(
        item.target.span,
        "world '${world.name}' $direction references unknown local $boundary "
        "'${item.target.text}'",
      );
    }
  }

  String _parseInterfaceItemSignature(WitSpan start) {
    final text = StringBuffer();
    var parenDepth = 0;
    var angleDepth = 0;
    while (!_checkKind(_WitTokenKind.eof)) {
      if (parenDepth == 0 && angleDepth == 0 && _checkSymbol(';')) {
        _advance();
        return text.toString();
      }
      if (parenDepth == 0 && angleDepth == 0 && _checkSymbol(',')) {
        _advance();
        return text.toString();
      }
      if (parenDepth == 0 && angleDepth == 0 && _checkSymbol('}')) {
        return text.toString();
      }
      if (_checkSymbol('}')) {
        _fail(start, 'unterminated interface item signature');
      }
      if (_checkSymbol('{')) {
        _advance();
        _skipBalancedBlock();
        continue;
      }
      if (_checkSymbol('(')) {
        parenDepth++;
      } else if (_checkSymbol(')') && parenDepth > 0) {
        parenDepth--;
      } else if (_checkSymbol('<')) {
        angleDepth++;
      } else if (_checkSymbol('>') && angleDepth > 0) {
        angleDepth--;
      }
      text.write(_current.lexeme);
      _advance();
    }
    _fail(start, 'unterminated interface item signature');
  }

  String _normalizeResourceFunctionSignature(
    String signature,
    String? resourceName,
  ) {
    if (signature.startsWith('staticfunc')) {
      return signature.replaceFirst('staticfunc', 'func');
    }
    if (resourceName == null) {
      return signature;
    }
    return _withResourceReceiver(signature, resourceName);
  }

  String _withResourceReceiver(String signature, String resourceName) {
    if (!_isFunctionSignature(signature) || signature.contains('self:')) {
      return signature;
    }
    final receiver = 'self:borrow<$resourceName>';
    final open = signature.indexOf('(');
    if (open < 0) {
      return '$signature($receiver)';
    }
    var depth = 0;
    var angleDepth = 0;
    for (var i = open; i < signature.length; i++) {
      final code = signature.codeUnitAt(i);
      final char = String.fromCharCode(code);
      if (char == '<') {
        angleDepth++;
      } else if (char == '>' && angleDepth > 0) {
        angleDepth--;
      } else if (char == '(' && angleDepth == 0) {
        depth++;
      } else if (char == ')' && angleDepth == 0) {
        depth--;
        if (depth == 0) {
          final params = signature.substring(open + 1, i);
          final withReceiver = params.isEmpty ? receiver : '$receiver,$params';
          return '${signature.substring(0, open + 1)}$withReceiver'
              '${signature.substring(i)}';
        }
      }
    }
    return signature;
  }

  bool _isFunctionSignature(String signature) {
    return signature == 'func' ||
        signature.startsWith('func(') ||
        signature.contains('func(') ||
        signature.contains('asyncfunc(');
  }

  String? _parseAnnotations({required bool allowExternalId}) {
    String? externalId;
    while (_checkSymbol('@')) {
      final start = _current.span;
      _advance();
      final name = _expectWord('annotation name');
      if (name.lexeme == 'external-id') {
        if (!allowExternalId) {
          _fail(start, 'external-id is not valid on this declaration');
        }
        if (externalId != null) {
          _fail(start, 'duplicate external-id annotation');
        }
        _expectSymbol('(');
        if (!_checkKind(_WitTokenKind.string)) {
          _fail(_current.span, 'expected external-id string literal');
        }
        externalId = _current.lexeme;
        _advance();
        _expectSymbol(')');
      } else if (_matchSymbol('(')) {
        var depth = 1;
        while (depth > 0) {
          if (_checkKind(_WitTokenKind.eof)) {
            _fail(_current.span, 'unterminated WIT annotation');
          }
          if (_checkSymbol('(')) depth++;
          if (_checkSymbol(')')) depth--;
          _advance();
        }
      }
    }
    return externalId;
  }

  void _skipAnnotation() {
    _parseAnnotations(allowExternalId: false);
  }

  void _skipBalancedBlock() {
    var depth = 1;
    while (depth > 0) {
      if (_checkKind(_WitTokenKind.eof)) {
        _fail(_current.span, 'unterminated WIT block');
      }
      if (_checkSymbol('{')) {
        depth++;
      } else if (_checkSymbol('}')) {
        depth--;
      }
      _advance();
    }
  }

  void _skipWorldDeclaration() {
    while (!_checkKind(_WitTokenKind.eof)) {
      if (_checkSymbol(';')) {
        _advance();
        return;
      }
      if (_checkSymbol('}')) {
        return;
      }
      if (_checkSymbol('{')) {
        _advance();
        _skipBalancedBlock();
        continue;
      }
      _advance();
    }
  }

  _WitToken _expectWord(String context) {
    if (_checkKind(_WitTokenKind.word)) {
      final token = _current;
      _advance();
      return token;
    }
    _fail(_current.span, 'expected $context');
  }

  void _expectSymbol(String symbol) {
    if (_matchSymbol(symbol)) {
      return;
    }
    _fail(_current.span, "expected '$symbol'");
  }

  bool _matchWord(String word) {
    if (!_checkWord(word)) {
      return false;
    }
    _advance();
    return true;
  }

  bool _matchSymbol(String symbol) {
    if (!_checkSymbol(symbol)) {
      return false;
    }
    _advance();
    return true;
  }

  bool _checkWord(String word) =>
      _current.kind == _WitTokenKind.word && _current.lexeme == word;

  bool _checkSymbol(String symbol) =>
      _current.kind == _WitTokenKind.symbol && _current.lexeme == symbol;

  bool _checkKind(_WitTokenKind kind) => _current.kind == kind;

  void _advance() {
    _current = _lexer.next();
  }

  Never _fail(WitSpan span, String message) {
    throw WitParseException(
      WitDiagnostic(
        sourceName: span.sourceName,
        line: span.line,
        column: span.column,
        message: message,
      ),
    );
  }
}

enum _WitTokenKind { word, string, symbol, eof }

final class _WitToken {
  const _WitToken({
    required this.kind,
    required this.lexeme,
    required this.span,
  });

  final _WitTokenKind kind;
  final String lexeme;
  final WitSpan span;

  String get identifier => kind == _WitTokenKind.word && lexeme.startsWith('%')
      ? lexeme.substring(1)
      : lexeme;
}

final class _WitLexer {
  _WitLexer(this._source, this._sourceName);

  final String _source;
  final String _sourceName;
  int _offset = 0;
  int _line = 1;
  int _column = 1;

  _WitToken next() {
    _skipTrivia();
    if (_isAtEnd) {
      return _WitToken(
        kind: _WitTokenKind.eof,
        lexeme: '',
        span: _spanAtCurrent(0),
      );
    }

    final startOffset = _offset;
    final startLine = _line;
    final startColumn = _column;
    final code = _source.codeUnitAt(_offset);
    if (code == 34) {
      return _stringToken(startOffset, startLine, startColumn);
    }
    if (_isWordStart(code)) {
      final text = StringBuffer();
      while (!_isAtEnd && _isWordPart(_source.codeUnitAt(_offset))) {
        text.writeCharCode(_source.codeUnitAt(_offset));
        _advanceChar();
      }
      return _WitToken(
        kind: _WitTokenKind.word,
        lexeme: text.toString(),
        span: _span(startOffset, startLine, startColumn),
      );
    }

    final lexeme = String.fromCharCode(code);
    _advanceChar();
    return _WitToken(
      kind: _WitTokenKind.symbol,
      lexeme: lexeme,
      span: _span(startOffset, startLine, startColumn),
    );
  }

  _WitToken _stringToken(int startOffset, int startLine, int startColumn) {
    final start = _spanAtCurrent(1);
    Never fail(String message) {
      throw WitParseException(
        WitDiagnostic(
          sourceName: start.sourceName,
          line: start.line,
          column: start.column,
          message: message,
        ),
      );
    }

    final bytes = <int>[];
    _advanceChar();
    while (!_isAtEnd) {
      final code = _source.codeUnitAt(_offset);
      if (code == 34) {
        _advanceChar();
        String value;
        try {
          value = utf8.decode(bytes);
        } on FormatException {
          fail('WIT string literal is not valid UTF-8');
        }
        return _WitToken(
          kind: _WitTokenKind.string,
          lexeme: value,
          span: _span(startOffset, startLine, startColumn),
        );
      }
      if (code == 92) {
        _advanceChar();
        if (_isAtEnd) fail('unterminated WIT string literal');
        final escaped = _source.codeUnitAt(_offset);
        _advanceChar();
        const simple = <int, int>{
          110: 10,
          114: 13,
          116: 9,
          34: 34,
          39: 39,
          92: 92,
        };
        if (simple.containsKey(escaped)) {
          bytes.add(simple[escaped]!);
          continue;
        }
        if (escaped == 117 && _startsWith('{')) {
          _advanceChar();
          final digits = StringBuffer();
          var previousWasDigit = false;
          while (!_isAtEnd && !_startsWith('}')) {
            final digit = _source[_offset];
            if (digit == '_') {
              if (!previousWasDigit) fail('invalid Unicode escape separator');
              previousWasDigit = false;
            } else {
              if (int.tryParse(digit, radix: 16) == null) {
                fail('invalid Unicode escape in WIT string literal');
              }
              digits.write(digit);
              previousWasDigit = true;
            }
            _advanceChar();
          }
          if (_isAtEnd) {
            fail('unterminated Unicode escape in WIT string literal');
          }
          if (!previousWasDigit) fail('invalid Unicode escape separator');
          _advanceChar();
          final scalar = int.tryParse(digits.toString(), radix: 16);
          if (scalar == null ||
              scalar > 0x10ffff ||
              (scalar >= 0xd800 && scalar <= 0xdfff)) {
            fail('invalid Unicode scalar in WIT string literal');
          }
          bytes.addAll(utf8.encode(String.fromCharCode(scalar)));
          continue;
        }
        final high = int.tryParse(String.fromCharCode(escaped), radix: 16);
        final low = _isAtEnd ? null : int.tryParse(_source[_offset], radix: 16);
        if (high == null || low == null) fail('invalid WIT string escape');
        bytes.add(high * 16 + low);
        _advanceChar();
        continue;
      }
      if (code < 0x20 || code == 0x7f) {
        fail('unescaped control in WIT string literal');
      }
      var text = String.fromCharCode(code);
      _advanceChar();
      if (code >= 0xd800 && code <= 0xdbff) {
        if (_isAtEnd ||
            _source.codeUnitAt(_offset) < 0xdc00 ||
            _source.codeUnitAt(_offset) > 0xdfff) {
          fail('invalid Unicode scalar in WIT string literal');
        }
        text += _source[_offset];
        _advanceChar();
      } else if (code >= 0xdc00 && code <= 0xdfff) {
        fail('invalid Unicode scalar in WIT string literal');
      }
      bytes.addAll(utf8.encode(text));
    }
    fail('unterminated WIT string literal');
  }

  void _skipTrivia() {
    while (!_isAtEnd) {
      final code = _source.codeUnitAt(_offset);
      if (_isWhitespace(code)) {
        _advanceChar();
        continue;
      }
      if (_startsWith('//')) {
        while (!_isAtEnd && _source.codeUnitAt(_offset) != 10) {
          _advanceChar();
        }
        continue;
      }
      if (_startsWith('/*')) {
        _skipBlockComment();
        continue;
      }
      return;
    }
  }

  void _skipBlockComment() {
    final start = _spanAtCurrent(2);
    _advanceChar();
    _advanceChar();
    while (!_isAtEnd) {
      if (_startsWith('*/')) {
        _advanceChar();
        _advanceChar();
        return;
      }
      _advanceChar();
    }
    throw WitParseException(
      WitDiagnostic(
        sourceName: start.sourceName,
        line: start.line,
        column: start.column,
        message: 'unterminated block comment',
      ),
    );
  }

  bool _startsWith(String value) => _source.startsWith(value, _offset);

  bool get _isAtEnd => _offset >= _source.length;

  WitSpan _spanAtCurrent(int length) {
    return WitSpan(
      sourceName: _sourceName,
      offset: _offset,
      line: _line,
      column: _column,
      length: length,
    );
  }

  WitSpan _span(int offset, int line, int column) {
    return WitSpan(
      sourceName: _sourceName,
      offset: offset,
      line: line,
      column: column,
      length: _offset - offset,
    );
  }

  void _advanceChar() {
    if (_isAtEnd) {
      return;
    }
    final code = _source.codeUnitAt(_offset);
    // Check source characters while consuming them. Escaped string values are
    // decoded separately and may contain any Unicode scalar.
    if ((code < 0x20 && code != 9 && code != 10 && code != 13) ||
        (code >= 0x7f && code <= 0x9f) ||
        (code >= 0x202a && code <= 0x202e) ||
        (code >= 0x2066 && code <= 0x2069) ||
        code == 0x061c ||
        code == 0x200e ||
        code == 0x200f) {
      throw WitParseException(
        WitDiagnostic(
          sourceName: _sourceName,
          line: _line,
          column: _column,
          message:
              'forbidden raw WIT source character U+${code.toRadixString(16)}',
        ),
      );
    }
    _offset++;
    if (code == 10) {
      _line++;
      _column = 1;
      return;
    }
    _column++;
  }
}

bool _isWhitespace(int code) =>
    code == 9 || code == 10 || code == 13 || code == 32;

bool _isWordStart(int code) =>
    _isAsciiLetter(code) || _isDigit(code) || code == 37;

bool _isWordPart(int code) =>
    _isAsciiLetter(code) ||
    _isDigit(code) ||
    code == 37 ||
    code == 45 ||
    code == 95;

bool _isAsciiLetter(int code) =>
    (code >= 65 && code <= 90) || (code >= 97 && code <= 122);

bool _isDigit(int code) => code >= 48 && code <= 57;
