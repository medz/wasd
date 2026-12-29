part of '../component_spec_runner.dart';

// Quoted text assertions exercise the same pinned WAT parser as json-from-wast.
// A process failure or an unrecognized parser error is never an assertion match.
String? _textDiagnostic(ProcessResult result) {
  if (result.exitCode != 1) return null;
  final firstLine = result.stderr.toString().split('\n').first;
  if (firstLine.startsWith('error: invalid string escape '))
    return 'invalid string escape';
  if (firstLine.startsWith('error: unexpected token,'))
    return 'unexpected token';
  if (firstLine.startsWith('error: outer item `') &&
      firstLine.endsWith('` is not a module, type, or component')) {
    return firstLine.substring('error: '.length);
  }
  return null;
}

String? _malformedDiagnostic(Object error) {
  if (error is! FormatException) return null;
  final message = error.message;
  if (message.startsWith('Unexpected EOF while reading ')) {
    return 'unexpected end-of-file';
  }
  if (message.startsWith('Invalid leading byte (0x')) {
    if (message.endsWith(' for core composite type.'))
      return 'invalid leading byte';
    return 'i${message.substring(1, message.length - 1)}';
  }
  if (message.startsWith('Invalid UTF-8')) return 'malformed UTF-8 encoding';
  if (message.startsWith('Unsupported Wasm component section id: ')) {
    return 'malformed section id';
  }
  final lead = RegExp(
    r'^Unsupported Wasm component (.+): (0x[0-9a-f]+)\.$',
  ).firstMatch(message);
  if (lead != null) {
    final kind = switch (lead[1]) {
      'import name tag' ||
      'export name tag' ||
      'type import name tag' ||
      'type export name tag' => 'component name',
      'name attribute' => 'name option',
      'canonical definition' => 'canonical function',
      _ => null,
    };
    if (kind != null) return 'invalid leading byte (${lead[2]}) for $kind';
  }
  return switch (message) {
    'Invalid varuint32 encoding: integer too large.' => 'integer too large',
    'Invalid varuint32 encoding: integer representation too long.' =>
      'integer representation too long',
    'Invalid Wasm component magic number.' => 'magic header not detected',
    'Unknown component binary version.' => 'unknown binary version',
    'Expected a version header for a component.' =>
      'expected a version header for a component',
    'Unsupported Wasm version.' => 'expected a version header for a module',
    'Unexpected content after last section.' => 'section out of order',
    'Duplicate Wasm component name attribute: 0x0.' =>
      "duplicate 'implements' option in name",
    _ => null,
  };
}

bool? _matchesInvalidDiagnostic(
  List<WasmComponentValidationError> errors,
  String expected,
) {
  if (expected.isNotEmpty &&
      errors.any(
        (error) =>
            error.message == 'Wasm component $expected.' ||
            error.message == 'Duplicate Wasm component $expected.',
      )) {
    return true;
  }
  // Nested link failures retain each cause, down to the first differing
  // field. Match complete causes, not arbitrary substrings or guest names.
  for (final error in errors) {
    if (error.path.endsWith('.type') &&
        error.message.startsWith('Wasm component instantiation argument "')) {
      final separator = error.message.indexOf('": ');
      final reason = error.message.substring(
        separator + 3,
        error.message.length - 1,
      );
      final causes = reason.split(': ');
      if (causes.contains(expected)) return true;
      // The upstream result-presence diagnostic describes the supplied
      // function's expectation when the imported type has no result.
      if (expected == 'expected a result, found none' &&
          causes.last == 'expected no result, found a result')
        return true;
    }
  }
  final missingExport = RegExp(
    r'^(?:instance ([0-9]+) has )?no export named `([^`]*)`$',
  ).firstMatch(expected);
  if (missingExport != null) {
    return errors.any(
      (e) =>
          e.message.startsWith('Unknown Wasm component instance export: ') &&
          e.message.endsWith('$expected.'),
    );
  }
  final duplicate = RegExp(
    r'^(duplicate module instantiation argument named|instantiation argument) `([^`]+)`(?: conflicts with previous argument `([^`]+)`)?$',
  ).firstMatch(expected);
  if (duplicate != null) {
    final name = duplicate[2];
    final core = duplicate[1] != 'instantiation argument';
    if (!core && duplicate[3] != name) return false;
    final kind = core ? 'core instantiation' : 'instantiation';
    return errors.any(
      (e) =>
          e.message == 'Duplicate Wasm component $kind argument name: "$name".',
    );
  }
  if (expected == r'should return `(own $T)`') {
    return errors.any(
      (e) =>
          e.message ==
          r'Wasm component function should return `(own $T)` or `(result (own $T))`.',
    );
  }
  if (expected == 'does not match expected resource name') {
    return errors.any(
      (e) => e.message.startsWith(
        'Wasm component function does not match expected resource name `',
      ),
    );
  }
  final wrongSort = RegExp(
    r'^expected (component|instance|func), found (component|instance|func)$',
  ).firstMatch(expected);
  if (wrongSort != null) {
    String sort(String? name) => name == 'func' ? 'function' : name!;
    return errors.any(
      (e) =>
          e.path.endsWith('.sort') &&
          e.message.endsWith(
            'has sort ${sort(wrongSort[2])} but import expects ${sort(wrongSort[1])}.',
          ),
    );
  }
  final conflict = RegExp(
    r'^(import|export|function parameter) name `([^`]*)` conflicts with previous (parameter )?name `([^`]*)`$',
  ).firstMatch(expected);
  if (conflict != null) {
    final kind = conflict[1]!;
    if (kind == 'export' &&
        errors.any(
          (e) =>
              e.message ==
              'Duplicate Wasm component inline export name "${conflict[2]}" conflicts with "${conflict[4]}".',
        ))
      return true;
    final previousKind = kind == 'function parameter' ? 'parameter' : kind;
    // Some WAST assertions use the folded case of a conflicting name.
    final message =
        'Wasm component $kind name ${conflict[2]} conflicts with previous $previousKind name ${conflict[4]}.';
    return errors.any((e) => e.message.toLowerCase() == message.toLowerCase());
  }
  final type = RegExp(
    r'^(core )?type index ([0-9]+) is not (an? (defined|module|function|instance|resource) type)$',
  ).firstMatch(expected);
  if (type != null) {
    final prefix = type[1] ?? '';
    final kind = type[4] == 'defined' ? 'value' : type[4];
    final target = type[3]!
        .replaceFirst('defined', 'value')
        .replaceFirst('module', 'core module');
    final message =
        'Wasm component $prefix$kind type index ${type[2]} does not refer to $target.';
    return errors.any((e) => e.message == message);
  }
  if (expected == 'is not a valid extern name') {
    return errors.any(
      (e) =>
          e.path.endsWith('.name') &&
          RegExp(
            r'^Wasm component `[^`]*` is not in kebab case\.$',
          ).hasMatch(e.message),
    );
  }
  final missing = RegExp(
    r'^missing import named `([^`]+)`$',
  ).firstMatch(expected);
  if (missing != null) {
    return errors.any(
      (e) =>
          e.message ==
          'Missing Wasm component instantiation argument for import "${missing[1]}".',
    );
  }
  final depth = RegExp(
    r'^invalid outer alias count of ([0-9]+)$',
  ).firstMatch(expected);
  if (depth != null) {
    return errors.any(
      (e) =>
          e.message == 'Unknown Wasm component outer alias scope: ${depth[1]}.',
    );
  }
  final duplicateImport = RegExp(
    r'^duplicate import name `([^`]*)`$',
  ).firstMatch(expected);
  if (duplicateImport != null) {
    return errors.any(
      (e) =>
          e.message ==
          'Wasm component duplicate core module import name ${duplicateImport[1]}.',
    );
  }
  final duplicateExport = RegExp(
    r'^(?:export )?name `([^`]*)` already defined$',
  ).firstMatch(expected);
  if (duplicateExport != null) {
    final name = duplicateExport[1];
    return errors.any(
      (e) =>
          e.message ==
              'Wasm component core module export name $name already defined.' ||
          e.message ==
              'Duplicate Wasm component core inline export name: "$name".',
    );
  }
  final unknownTag = RegExp(
    r'^unknown tag ([0-9]+): tag index out of bounds$',
  ).firstMatch(expected);
  if (unknownTag != null) {
    return errors.any(
      (e) =>
          e.message ==
          'Unknown Wasm component core tag index: ${unknownTag[1]}.',
    );
  }
  final pattern = switch (expected) {
    'unknown module' => r'Unknown Wasm component core module index: [0-9]+',
    'unknown component' => r'Unknown Wasm component component index: [0-9]+',
    'is not a module' =>
      r'Wasm component instance export "[^"]*" does not refer to a core module export',
    'not a resource type' =>
      r'Wasm component resource type index [0-9]+ does not refer to a resource type',
    'not a local resource' =>
      r'Wasm component canonical resource(New|Rep) requires a locally-defined resource type',
    'function index out of bounds' =>
      r'Unknown Wasm component (core )?function index: [0-9]+',
    'expected: (func)' =>
      r'Wasm component expected: \(func\), found: \(func .+\)',
    'type mismatch' =>
      r'Validation failed in function [0-9]+: Validation failed: type mismatch \(.+\)',
    'memory size must be at most' =>
      r'Wasm component memory size must be at most [0-9]+ pages',
    'transitively refers to resources' =>
      r'Wasm component (outer|type declaration) aliases cannot alias resource-containing types across component boundaries',
    'may only refer to types or instances' =>
      r'Unsupported Wasm component type declaration alias sort: (function|component|core|value)',
    'invalid outer alias count' =>
      r'Unknown Wasm component outer alias scope: [0-9]+',
    'index out of bounds' =>
      r'Unknown Wasm component (outer alias )?(core )?(type|module|component|function|instance|table|global|memory) index: [0-9]+',
    'is not in kebab case' ||
    'not in kebab case' => r'Wasm component `[^`]*` is not in kebab case',
    'conflicts with previous name' =>
      r'Wasm component (import|export) name (.+) conflicts with previous \1 name .+',
    'must be an interface' =>
      r'Wasm component implements attribute must name a valid interface: "[^"]+"',
    'module index out of bounds' =>
      r'Unknown Wasm component core module index: [0-9]+',
    'instance index out of bounds' =>
      r'Unknown Wasm component instance index: [0-9]+',
    'type index out of bounds' =>
      r'Unknown Wasm component ((value|function|instance|component|resource|core function|core module) )?type index: [0-9]+',
    'canonical option `memory` is required' =>
      r'Wasm component canon (lift( result lowering)?|lower( parameter lowering)?) requires a memory option',
    'canonical option `realloc` is required' =>
      r'Wasm component canon (lift parameter|lower result) lifting requires a realloc option',
    'memory index out of bounds' =>
      r'Unknown Wasm component core memory index: [0-9]+',
    'not a function type' =>
      r'Wasm component function type index [0-9]+ does not refer to a function type',
    _ => null,
  };
  if (pattern != null) {
    final regex = RegExp(
      '^$pattern'
      r'\.$',
    );
    return errors.any((e) => regex.hasMatch(e.message));
  }
  for (final kind in const ['stream', 'future']) {
    if (expected == '`$kind.forward` requires a $kind type') {
      return errors.any(
        (error) =>
            error.message.startsWith('Wasm component $kind type index ') &&
            error.message.endsWith(' does not refer to a $kind type.'),
      );
    }
  }
  final diagnostic = switch (expected) {
    'function result cannot contain a `borrow` type' =>
      'Wasm component function result type cannot contain borrow.',
    'resources can only be defined within a concrete component' =>
      'Wasm component component and instance types cannot define resource types.',
    'wrong signature for a destructor' =>
      'Wasm component resource destructor must have core type [i32] -> [].',
    'exceeds maximum byte size' =>
      'Wasm component value type exceeds maximum byte size.',
    'only instances' || 'only instances can have an `implements`' =>
      'Wasm component only instances can have an `implements` attribute.',
    'not a valid name' =>
      'Wasm component implements attribute must name a valid interface: "".',
    'flags must have at least one entry' =>
      'Wasm component flags type must have at least one entry.',
    'cannot have more than 32 flags' =>
      'Wasm component flags type cannot have more than 32 flags.',
    'canonical option `realloc` requires `memory` to also be specified' =>
      'Wasm component canonical definition with a realloc option requires a memory option.',
    'canonical option `post-return` cannot be specified for lowerings' =>
      'Wasm component canon lower cannot use postReturn option.',
    '`memory` is specified more than once' =>
      'Duplicate Wasm component canonical option: memory.',
    'canonical option `realloc` is specified more than once' =>
      'Duplicate Wasm component canonical option: realloc.',
    'canonical option `post-return` is specified more than once' =>
      'Duplicate Wasm component canonical option: postReturn.',
    'canonical encoding option `utf8` conflicts with option `utf16`' =>
      'Conflicting Wasm component canonical string encoding option: stringEncodingUtf8 and stringEncodingUtf16.',
    'canonical encoding option `utf8` conflicts with option `latin1-utf16`' =>
      'Conflicting Wasm component canonical string encoding option: stringEncodingUtf8 and stringEncodingLatin1Utf16.',
    'canonical encoding option `utf16` conflicts with option `latin1-utf16`' =>
      'Conflicting Wasm component canonical string encoding option: stringEncodingUtf16 and stringEncodingLatin1Utf16.',
    'the `async` canonical option requires an async function type' =>
      'Wasm component async option requires an async function type.',
    '`task.return` result cannot contain a `borrow` type' =>
      'Wasm component task.return result type cannot contain borrow.',
    '`stream<char>` is not valid' || 'is not valid at this time' =>
      'Wasm component stream element type cannot be char.',
    _ => null,
  };
  if (diagnostic != null) {
    return errors.any((error) => error.message == diagnostic);
  }
  if (expected.isNotEmpty) return null;
  return errors.any(
    (error) =>
        error.path.startsWith('type[') &&
        RegExp(
          r'^Unknown Wasm component value type index: [0-9]+\.$',
        ).hasMatch(error.message),
  );
}
