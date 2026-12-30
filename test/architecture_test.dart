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
  if (target.startsWith('dart:') || target.startsWith('package:ffi/')) {
    if (_layer(source) == 'preview1' &&
        (target == 'dart:io' || target.startsWith('dart:js'))) {
      return false;
    }
    if (target == 'dart:io' && source.endsWith('/native/sockets.dart')) {
      return _layer(source) == 'host';
    }
    if (target == 'dart:ffi' ||
        target.startsWith('package:ffi/') ||
        target == 'dart:isolate') {
      return !const {
        'preview1',
        'preview2',
        'preview3',
        'bindings',
      }.contains(_layer(source));
    }
    return true;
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
    'preview1' =>
      to == 'wasm' || to == 'host' || target == 'src/wasi/exit.dart',
    'preview2' || 'preview3' || 'bindings' =>
      const {'component', 'host', 'bindings'}.contains(to) ||
          target == 'src/wasi/exit.dart',
    'wasi' => true,
    _ => false,
  };
}

String _layer(String path) => switch (path.split('/')) {
  ['src', 'wasi', 'component', ...] => 'bindings',
  ['src', 'wasi', final profile, ...] when profile.startsWith('preview') =>
    profile,
  ['src', final layer, ...] => layer,
  [final entry] => entry.split('.').first,
  _ => throw StateError('Unknown layer for $path'),
};
