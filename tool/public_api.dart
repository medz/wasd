import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';

/// Checks all three package entrypoints, including native-only signatures.
Future<void> main(List<String> args) async {
  if (args.isNotEmpty && (args.length != 1 || args.single != '--update')) {
    stderr.writeln('Usage: dart run tool/public_api.dart [--update]');
    exitCode = 64;
    return;
  }
  final lib = Directory('lib').absolute.path;
  final contexts = AnalysisContextCollection(includedPaths: [lib]);
  try {
    final session = contexts
        .contextFor(File('lib/wasd.dart').absolute.path)
        .currentSession;
    Future<Map<String, Element>> symbols(String uri) async {
      final result = await session.getLibraryByUri(uri);
      if (result is! LibraryElementResult) {
        throw StateError('Could not resolve $uri');
      }
      return result.element.exportNamespace.definedNames2;
    }

    // Group re-exports by identity so each declaration appears only once.
    final exports = <Element, List<String>>{};
    for (final name in ['wasd', 'wasm', 'wasi']) {
      final namespace = await symbols('package:wasd/$name.dart');
      for (final element in namespace.values) {
        (exports[element] ??= []).add(name);
      }
    }
    final entries = <String>[];
    for (final MapEntry(key: element, value: libraries) in exports.entries) {
      final name = element.displayName;
      final prefix = '$name [${libraries.join(', ')}]';
      entries.add('$prefix\n${_signature(element)}');
      // Analysis selects the default branch of conditional exports.
      final uri = element.library!.uri.toString();
      if (uri.endsWith('_stub.dart')) {
        final native = await symbols(uri.replaceFirst('_stub.dart', '.dart'));
        entries.add('$prefix (dart:io)\n${_signature(native[name]!)}');
      }
    }
    final snapshot = '${(entries..sort()).join('\n\n')}\n';
    final file = File('tool/public_api.lock');
    if (args.isNotEmpty) {
      file.writeAsStringSync(snapshot);
    } else if (!file.existsSync() || file.readAsStringSync() != snapshot) {
      if (file.existsSync()) {
        final expected = file
            .readAsStringSync()
            .trimRight()
            .split('\n\n')
            .toSet();
        final actual = entries.toSet();
        for (final item in expected.difference(actual)) {
          stderr.writeln('- ${item.split('\n').first}');
        }
        for (final item in actual.difference(expected)) {
          stderr.writeln('+ ${item.split('\n').first}');
        }
      }
      stderr.writeln(
        'Public API changed. Run dart run tool/public_api.dart --update and review the diff.',
      );
      exitCode = 1;
      return;
    }
    stdout.writeln(
      '${exports.length} public symbols, ${entries.length - exports.length} native variants.',
    );
  } finally {
    await contexts.dispose();
  }
}

String _signature(Element element) {
  final members = <String>[];
  for (final child in element.children) {
    if (child.isPrivate ||
        child is TypeParameterElement ||
        child is FormalParameterElement) {
      continue;
    }
    if (child is PropertyAccessorElement && !child.isOriginDeclaration) {
      continue;
    }
    if (element is EnumElement &&
        child is ConstructorElement &&
        !child.isFactory) {
      continue;
    }
    if (child is FieldElement &&
        (child.isOriginGetterSetter ||
            child.isEnumConstant ||
            child.isOriginEnumValues)) {
      continue;
    }
    members.add('  ${_declaration(child)}');
  }
  return [
    _declaration(element),
    if (element is EnumElement)
      '  values: ${element.constants.map((c) => element.typeParameters.isEmpty ? c.displayName : c.displayString(preferTypeAlias: true)).join(', ')}',
    ...(members..sort()),
  ].join('\n');
}

String _declaration(Element element) {
  if (element is PropertyAccessorElement && element.isOriginVariable) {
    element = element.variable;
  }
  final modifiers = <String>[
    if (element.metadata.hasDeprecated) '@deprecated',
    if (element is ConstructorElement) ...[
      if (element.isConst) 'const',
      if (element.isFactory) 'factory',
    ] else if (element is ExecutableElement &&
        element.enclosingElement is InterfaceElement) ...[
      if (element.isStatic) 'static',
      if (element.isAbstract) 'abstract',
    ] else if (element is VariableElement) ...[
      if (element is FieldElement && element.isStatic) 'static',
      if (element.isLate) 'late',
      if (element.isConst) 'const' else if (element.isFinal) 'final',
    ],
  ];
  return [...modifiers, element.displayString(preferTypeAlias: true)].join(' ');
}
