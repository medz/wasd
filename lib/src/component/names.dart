part of 'model.dart';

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

void _validateLabels(
  Iterable<String> labels,
  String path,
  String kind,
  List<WasmComponentValidationError> errors,
) {
  final seen = <String, String>{};
  var index = 0;
  for (final label in labels) {
    String? message;
    if (label.isEmpty) {
      message = 'Wasm component $kind name cannot be empty.';
    } else if (!_componentPlainLabel.hasMatch(label)) {
      message = 'Wasm component $kind name `$label` is not in kebab case.';
    } else {
      final key = label.toLowerCase();
      final previous = seen[key];
      if (previous == null) {
        seen[key] = label;
      } else if (kind == 'function parameter') {
        message =
            'Wasm component function parameter name $label conflicts with previous parameter name $previous.';
      } else {
        message =
            'Duplicate Wasm component $kind name `$label` conflicts with previous ${kind.split(' ').last} name `$previous`.';
      }
    }
    if (message != null) {
      errors.add(
        WasmComponentValidationError(
          path: '$path[$index].name',
          message: message,
        ),
      );
    }
    index++;
  }
}

// Strong uniqueness applies to the name as stored, before any version suffix.
// Constructors use their own namespace. [method]r.r has the same key as r.
final class _WasmComponentExternNameSet {
  final _seen = <String, _WasmComponentExternNameSignature>{};

  final _resourceNames = <int, String>{};

  // Only the index introduced by this import or export acquires a name.
  // Import and export namespaces are independent, even for equal resources.
  void bind(String name, List<WasmComponentTypeDefinition> types) {
    if (types.isNotEmpty && types.last.resource != null) {
      _resourceNames[types.length - 1] = name;
    }
  }

  void validateAnnotation(
    String name,
    String path,
    WasmComponentFunctionType? function,
    List<WasmComponentTypeDefinition> types,
    List<WasmComponentValidationError> errors,
  ) {
    if (!name.startsWith('[') || errors.isNotEmpty) return;
    final problem = _annotationError(name, function, types);
    if (problem != null) {
      errors.add(
        WasmComponentValidationError(
          path: path,
          message: 'Wasm component $problem.',
        ),
      );
    }
  }

  String? _annotationError(
    String name,
    WasmComponentFunctionType? function,
    List<WasmComponentTypeDefinition> types,
  ) {
    if (function == null) return 'is not a func';
    final resource = name.substring(name.indexOf(']') + 1).split('.').first;
    if (name.startsWith('[static]')) {
      return _resourceNames.containsValue(resource)
          ? null
          : 'static resource name is not known in this context';
    }
    WasmComponentDefinedValueType? defined(WasmComponentValueType? type) =>
        _entryAt(types, type?.typeIndex)?.definedValue;
    final WasmComponentDefinedValueType? handle;
    if (name.startsWith('[constructor]')) {
      if (function.result == null) return 'should return one value';
      final result = defined(function.result);
      handle = result?.kind == WasmComponentDefinedValueTypeKind.result
          ? defined(result?.okType)
          : result;
      if (handle?.kind != WasmComponentDefinedValueTypeKind.own) {
        return r'function should return `(own $T)` or `(result (own $T))`';
      }
    } else {
      if (function.params.isEmpty) return 'should have at least one argument';
      final first = function.params.first;
      if (first.label != 'self') {
        return 'should have a first argument called `self`';
      }
      handle = defined(first.type);
      if (handle?.kind != WasmComponentDefinedValueTypeKind.borrow) {
        return r'should take a first argument of `(borrow $T)`';
      }
    }
    final expected = _resourceNames[handle?.typeIndex];
    if (expected == null) {
      return 'resource used in function does not have a name in this context';
    }
    return resource == expected
        ? null
        : 'function does not match expected resource name `$expected`';
  }

  _WasmComponentExternNameSignature? add(
    _WasmComponentExternNameSignature name,
  ) {
    final key = name.key;
    final previous = _seen[key];
    if (previous == null) _seen[key] = name;
    return previous;
  }
}

final class _WasmComponentExternNameSignature {
  _WasmComponentExternNameSignature(this.rawName, String? versionSuffix)
    : displayName = _componentExternName(rawName, versionSuffix);

  final String rawName;
  final String displayName;

  String get key {
    final folded = rawName.toLowerCase().replaceAll('-', '');
    if (!folded.startsWith('[') || folded.startsWith('[constructor]')) {
      return folded;
    }
    final base = folded.substring(folded.lastIndexOf(']') + 1);
    final dot = base.indexOf('.');
    if (dot < 0) return base;
    final resource = base.substring(0, dot);
    return resource == base.substring(dot + 1) ? resource : base;
  }
}

String? _labelError(String label) => _componentPlainLabel.hasMatch(label)
    ? null
    : '`$label` is not in kebab case';

String? _externNameError(String name, {required bool nested}) {
  if (name.contains(':')) return _interfaceNameError(name, nested: nested);
  if (name.startsWith('[constructor]')) {
    return _labelError(name.substring('[constructor]'.length));
  }
  if (name.startsWith('[method]') || name.startsWith('[static]')) {
    final body = name.substring(name.indexOf(']') + 1);
    final dot = body.indexOf('.');
    if (dot < 0) return 'failed to find `.` character';
    return _labelError(body.substring(0, dot)) ??
        _labelError(body.substring(dot + 1));
  }
  return _labelError(name);
}

String? _interfaceNameError(String name, {required bool nested}) {
  final at = name.indexOf('@');
  final path = (at < 0 ? name : name.substring(0, at)).split('/');
  final words = path.first.split(':');
  if (words.length < 2) return 'is not a valid extern name';
  if (!nested && words.length > 2) return 'expected `/` after package name';
  for (final word in words) {
    if (!_componentPackageWord.hasMatch(word)) {
      return _labelError(word) ?? 'is not a valid extern name';
    }
  }
  if (path.length < 2) return 'expected `/` after package name';
  if (!nested && path.length > 2) {
    return 'trailing characters found: `/${path.skip(2).join('/')}`';
  }
  for (final projection in path.skip(1)) {
    final error = _labelError(projection);
    if (error != null) return error;
  }
  if (at < 0) return null;
  final version = name.substring(at + 1);
  if (_componentCanonicalVersion.hasMatch(version) ||
      _componentSemanticVersion.hasMatch(version)) {
    return null;
  }
  if (version.isEmpty) return 'empty string';
  var cursor = 0;
  for (var i = 0; i < 3; i++) {
    if (i > 0 && cursor < version.length) {
      if (version[cursor] != '.') {
        return "unexpected character '${version[cursor]}'";
      }
      cursor++;
    }
    if (cursor == version.length) return 'unexpected end of input';
    final digits = _versionNumber.matchAsPrefix(version, cursor);
    if (digits == null) return "unexpected character '${version[cursor]}'";
    if (version[cursor] == '0' && digits.end > cursor + 1) {
      return 'leading zero in version number';
    }
    cursor = digits.end;
  }
  if (cursor < version.length &&
      version[cursor] != '-' &&
      version[cursor] != '+') {
    return "unexpected character '${version[cursor]}'";
  }
  final suffix = version.substring(cursor);
  if (suffix == '-' ||
      suffix.endsWith('+') ||
      suffix.endsWith('.') ||
      suffix.contains('..') ||
      suffix.startsWith('-.') ||
      suffix.contains('+.')) {
    return 'empty identifier segment';
  }
  return 'invalid semantic version';
}

final _versionNumber = RegExp(r'[0-9]+');
