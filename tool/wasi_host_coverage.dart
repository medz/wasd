// Checks invocation of host callbacks independently of guest conformance.
// A WIT declaration, an allocated closure or a passing linker is not a hit.
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:wasd/component.dart';
import 'package:wasd/src/wasi/component/standard_wit.dart';
import 'package:wasd/wasi.dart';

const _packages = [
  'cli',
  'clocks',
  'filesystem',
  'http',
  'io',
  'random',
  'sockets',
];

void main(List<String> args) {
  if (args.isEmpty || args.length > 2) {
    stderr.writeln(
      'Usage: dart run tool/wasi_host_coverage.dart input.lcov [output.json]',
    );
    exitCode = 64;
    return;
  }

  final report = _HostReport(_readHits(File(args.first)));
  final p1 = WASI.preview1().imports['wasi_snapshot_preview1']!;
  if (p1.length != 46) {
    report.missing.add('Preview1: unexpected operation count ${p1.length}');
  }
  for (final name in p1.keys) {
    report.record('wasi_snapshot_preview1.$name', name);
  }
  final p2 = WASI.preview2();
  final p3 = WASI.preview3();
  try {
    report.components('0.2.12', p2.standardImports);
    for (final version in ['0.3.0', '0.3.1', '0.3.2']) {
      report.components(version, p3.standardImports);
    }
  } finally {
    p2.close(force: true);
    p3.close(force: true);
  }
  final total = report.implementations.length;
  final covered = report.implementations
      .where((entry) => (report.hits[entry] ?? 0) > 0)
      .length;
  stdout.writeln('$covered/$total distinct callback bodies executed');
  if (args.length == 2) {
    final output = File(args.last);
    output.parent.createSync(recursive: true);
    final result = {
      'runtime': 'Dart VM',
      'platform': Platform.operatingSystem,
      'distinct_callbacks': total,
      'executed_callbacks': covered,
      'operations': report.operations,
    };
    output.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(result)}\n',
    );
  }
  if (report.missing.isNotEmpty) {
    for (final missing in report.missing) {
      stderr.writeln(missing);
    }
    exitCode = 1;
  }
}

typedef _Location = ({String path, int line});

Map<_Location, int> _readHits(File input) {
  final hits = <_Location, int>{};
  String? path;
  for (final line in input.readAsLinesSync()) {
    if (line.startsWith('SF:')) {
      path = File(line.substring(3)).absolute.path;
    } else if (line.startsWith('DA:') && path != null) {
      final fields = line.substring(3).split(',');
      final location = (path: path, line: int.parse(fields.first));
      hits[location] = (hits[location] ?? 0) + int.parse(fields[1]);
    }
  }
  return hits;
}

final class _HostReport {
  _HostReport(this.hits) {
    for (final path in [
      'preview1/common',
      'component',
      'preview2',
      'preview3',
    ]) {
      for (final file in Directory(
        'lib/src/wasi/$path',
      ).listSync().whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final parsed = parseString(
          content: file.readAsStringSync(),
          path: file.path,
        );
        final visitor = _ImportBodies();
        parsed.unit.accept(visitor);
        for (final entry in visitor.entries.entries) {
          final body = visitor.body(entry.value);
          if (body == null) continue;
          final line = parsed.lineInfo.getLocation(body.offset).lineNumber;
          locations[entry.key] = (path: file.absolute.path, line: line);
        }
      }
    }
  }
  final Map<_Location, int> hits;
  final locations = <String, _Location>{};
  final operations = <String, Map<String, Object?>>{};
  final missing = <String>[];
  final implementations = <_Location>{};

  void record(String operation, String implementation) {
    final location =
        locations[implementation] ??
        locations[implementation.replaceFirst(
          RegExp(r'@\d+\.\d+\.\d+\.'),
          '@*.',
        )];
    final count = hits[location] ?? 0;
    if (location != null) implementations.add(location);
    operations[operation] = {
      'implementation': implementation,
      if (location != null) ...{
        'source': location.path.substring(Directory.current.path.length + 1),
        'line': location.line,
      },
      'hits': count,
    };
    if (count == 0) {
      missing.add('$operation: ${location ?? 'no callback body'}');
    }
  }

  void components(String version, Map<String, WitAdapterCallback> imports) {
    final preview2 = version == '0.2.12';
    final baseline = preview2 ? '0.2.0' : '0.3.0';
    final before = operations.length;
    for (final pkg in _packages) {
      if (!preview2 && pkg == 'io') continue;
      final document = resolveWASIComponentStandardWitTarget(
        'wasi:$pkg/imports@$version',
        features: preview2 ? {'informational-outbound-responses'} : {},
      )!.document;
      for (final interface in document.interfaces) {
        final name = 'wasi:$pkg/${interface.name}';
        // These are exclusively guest exports. The Preview3 service handler
        // is also available to guests as an import.
        if (name == 'wasi:cli/run' ||
            (preview2 && name == 'wasi:http/incoming-handler')) {
          continue;
        }
        for (final function in interface.functions) {
          final suffix = function.callbackName;
          final key = '$name@$version.$suffix';
          final callback = imports[key];
          if (callback == null) missing.add('$key: unbound');
          final shared = '$name@$baseline.$suffix';
          final source = identical(callback, imports[shared]) ? shared : key;
          record(key, source);
        }
      }
    }
    final count = operations.length - before;
    if (count != (preview2 ? 176 : 126)) {
      missing.add('$version: unexpected operation count $count');
    }
    stdout.writeln('$version: $count host operations');
  }
}

// Use the first executable expression inside each import callback. For
// Preview1 the map refers to getters that wrap the callback in a Core import.
final class _ImportBodies extends RecursiveAstVisitor<void> {
  final entries = <String, Expression>{};
  final aliases = <String, String>{};
  final methods = <String, FunctionBody>{};

  @override
  void visitMapLiteralEntry(MapLiteralEntry node) {
    if (node.key case SimpleStringLiteral(:final value)) {
      final callback = node.value;
      if (value.startsWith('wasi:') ||
          (callback is SimpleIdentifier && callback.name.endsWith('Import'))) {
        entries[value] = callback;
      }
    } else if (node.key
        case StringInterpolation(
          elements: [
            InterpolationString(value: final prefix),
            InterpolationExpression(),
            InterpolationString(value: final suffix),
          ],
        )
        when prefix.startsWith('wasi:') &&
            prefix.endsWith('@') &&
            suffix.startsWith('.')) {
      // Shared interfaces interpolate only the package version. Operation
      // names remain literal, and the actual binding is checked at runtime.
      entries['$prefix*$suffix'] = node.value;
    }
    super.visitMapLiteralEntry(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    methods[node.name.lexeme] = node.body;
    super.visitMethodDeclaration(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.initializer case final SimpleIdentifier alias) {
      aliases[node.name.lexeme] = alias.name;
    }
    super.visitVariableDeclaration(node);
  }

  AstNode? body(Expression expression) {
    if (expression is FunctionExpression) return _entry(expression.body);
    if (expression is! SimpleIdentifier) return null;
    final name = expression.name;
    final method = methods[aliases[name] ?? name];
    if (method case ExpressionFunctionBody(
      expression: MethodInvocation(:final argumentList),
    )) {
      if (argumentList.arguments case [final FunctionExpression callback]) {
        return _entry(callback.body);
      }
    }
    return _entry(method);
  }

  AstNode? _entry(FunctionBody? body) => switch (body) {
    ExpressionFunctionBody(:final expression) => expression,
    BlockFunctionBody(:final block) => block.statements.first,
    _ => null,
  };
}
