@TestOn('vm')
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:test/test.dart';

void main() {
  test('library dependencies follow the runtime layers', () {
    final violations = <String>[];
    final lib = Directory('lib').absolute;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.uri.path.substring(lib.uri.path.length);
      final unit = parseString(
        content: file.readAsStringSync(),
        path: file.path,
      ).unit;
      for (final target in _dependencies(unit, source)) {
        if (!_allows(source, target)) violations.add('$source -> $target');
      }
    }
    expect(violations..sort(), isEmpty);
  });
}

// Include conditional exports and parts even when the current platform
// doesn't load them. Resolve relative and package imports identically.
Iterable<String> _dependencies(CompilationUnit unit, String source) sync* {
  final base = Uri.parse('package:wasd/$source');
  for (final directive in unit.directives) {
    final uris = [
      if (directive is UriBasedDirective) directive.uri,
      if (directive is PartOfDirective && directive.uri != null) directive.uri!,
      if (directive is NamespaceDirective)
        for (final alternative in directive.configurations) alternative.uri,
    ];
    for (final uri in uris) {
      final target = base.resolve(uri.stringValue!);
      if (target.scheme == 'dart' || target.path.startsWith('ffi/')) {
        yield target.toString();
      }
      if (target.scheme == 'package' && target.path.startsWith('wasd/')) {
        yield target.path.substring('wasd/'.length);
      }
    }
  }
}

bool _allows(String source, String target) {
  if (target.startsWith('dart:js')) {
    return source.startsWith('src/host/js/') ||
        source.startsWith('src/wasm/backend/js/');
  }
  if (target == 'dart:io' ||
      target == 'dart:ffi' ||
      target == 'dart:isolate' ||
      target.startsWith('package:ffi/')) {
    return source.startsWith('src/host/native/');
  }
  if (target.startsWith('dart:')) return true;
  if (source == 'wasi_io.dart') {
    return target.startsWith('src/wasi/preview') &&
        target.endsWith('/native/http.dart');
  }
  if (source == 'wasd.dart') {
    return const {'wasm.dart', 'component.dart', 'wasi.dart'}.contains(target);
  }
  if (!target.startsWith('src/')) return false;
  final from = _layer(source);
  final to = _layer(target);
  if (from == to) return true;
  return switch (from) {
    'component' => to == 'wasm',
    'exit' => target == 'src/wasm/host_control_flow.dart',
    'preview1' => const {'wasm', 'host', 'exit'}.contains(to),
    'preview2' ||
    'preview3' ||
    'bindings' => const {'component', 'host', 'bindings', 'exit'}.contains(to),
    'wasi' => const {
      'component',
      'host',
      'bindings',
      'preview1',
      'preview2',
      'preview3',
      'exit',
    }.contains(to),
    _ => false,
  };
}

String _layer(String path) => switch (path.split('/')) {
  ['src', 'wasi', 'exit.dart'] => 'exit',
  ['src', 'wasi', 'component', ...] => 'bindings',
  ['src', 'wasi', final profile, ...] when profile.startsWith('preview') =>
    profile,
  ['src', final layer, ...] => layer,
  [final entry] => entry.split('.').first,
  _ => throw StateError('Unknown layer for $path'),
};
