part of '../component_spec_runner.dart';

String? _malformedDiagnostic(Object error) {
  if (error is! FormatException) return null;
  final message = error.message;
  if (message.startsWith('Unexpected EOF while reading ')) {
    return 'unexpected end-of-file';
  }
  return switch (message) {
    'Invalid varuint32 encoding: integer too large.' => 'integer too large',
    'Invalid varuint32 encoding: integer representation too long.' =>
      'integer representation too long',
    'Invalid Wasm component magic number.' => 'magic header not detected',
    // Version/layer errors do not distinguish a nested Core header from an
    // unknown Component version, which require different spec diagnostics.
    _ => null,
  };
}

bool? _matchesInvalidDiagnostic(
  List<WasmComponentValidationError> errors,
  String expected,
) {
  if (expected.isNotEmpty &&
      errors.any((error) => error.message == 'Wasm component $expected.')) {
    return true;
  }
  final pattern = switch (expected) {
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
  final diagnostic = switch (expected) {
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
    '`stream<char>` is not valid' =>
      'Wasm component stream element type cannot be char.',
    _ => null,
  };
  if (diagnostic != null) {
    return errors.any((error) => error.message == diagnostic);
  }
  if (expected != '' && expected != 'type index out of bounds') return null;
  return errors.any(
    (error) =>
        error.path.startsWith('type[') &&
        RegExp(
          r'^Unknown Wasm component value type index: [0-9]+\.$',
        ).hasMatch(error.message),
  );
}
