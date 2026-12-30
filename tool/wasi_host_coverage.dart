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

Future<void> main(List<String> args) async {
  if (args.length > 1) {
    stderr.writeln(
      'Usage: dart run tool/wasi_host_coverage.dart [output.json]',
    );
    exitCode = 64;
    return;
  }
  final report = _HostReport();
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
  await report.checkBehaviors();
  final total = report.implementations.length;
  final covered = report.executed.length;
  stdout.writeln('$covered/$total distinct callback bodies executed');
  stdout.writeln(
    '${report.direct + report.shared}/${report.operations.length} imports '
    'checked by ${report.tests} passing tests '
    '(${report.direct} direct, ${report.shared} shared)',
  );
  if (args.isNotEmpty) {
    final output = File(args.last);
    output.parent.createSync(recursive: true);
    final result = {
      'runtime': 'Dart VM',
      'platform': Platform.operatingSystem,
      'coverage': 'isolated-test',
      'distinct_callbacks': total,
      'executed_callbacks': covered,
      'passing_tests': report.tests,
      'direct_checks': report.direct,
      'shared_checks': report.shared,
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

Map<_Location, int> _readHits(File input, Set<_Location> callbacks) {
  final hits = <_Location, int>{};
  String? path;
  for (final line in input.readAsLinesSync()) {
    if (line.startsWith('SF:')) {
      path = File(line.substring(3)).absolute.path;
    } else if (line.startsWith('DA:') && path != null) {
      final fields = line.substring(3).split(',');
      final location = (path: path, line: int.parse(fields.first));
      if (callbacks.contains(location)) hits[location] = int.parse(fields[1]);
    }
  }
  return hits;
}

/// Returns the source line only for an isolated, successful VM test run.
int hostTestLine(Iterable<String> events, String path, String name) {
  int? suite;
  int? test;
  int? source;
  var passed = false;
  var complete = false;
  for (final event in events) {
    switch (jsonDecode(event)) {
      case {
            'type': 'suite',
            'suite': {'id': final int id, 'platform': 'vm', 'path': final file},
          }
          when file == path:
        suite = id;
      case {
            'type': 'testStart',
            'test': {
              'id': final int id,
              'suiteID': final int owner,
              'name': final title,
              'line': final int line,
            },
          }
          when owner == suite && title == name:
        test = id;
        source = line;
      case {
        'type': 'testDone',
        'hidden': false,
        'testID': final int id,
        'result': final result,
        'skipped': final skipped,
      }:
        if (passed || id != test || result != 'success' || skipped != false) {
          throw StateError('Expected only "$name" in $path to run and pass.');
        }
        passed = true;
      case {'type': 'done', 'success': true}:
        complete = true;
    }
  }
  if (!complete || !passed) {
    throw StateError('No passing test for "$name" in $path.');
  }
  return source!;
}

typedef _Scenario = ({String path, String name, String expected});

final class _HostReport {
  _HostReport() {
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
    _loadChecks();
  }

  final locations = <String, _Location>{};
  final operations = <String, Map<String, Object?>>{};
  final missing = <String>[];
  final implementations = <_Location>{};
  final executed = <_Location>{};
  final _scenarios = <String, _Scenario>{};
  final _assigned = <_Scenario, Map<String, _Location>>{};
  int tests = 0;
  int direct = 0;
  int shared = 0;

  void _loadChecks() {
    final suites =
        jsonDecode(File('tool/wasi_host_checks.json').readAsStringSync())
            as Map;
    for (final suite in suites.entries) {
      for (final test in (suite.value as Map).entries) {
        final check = test.value as Map;
        final scenario = (
          path: suite.key as String,
          name: test.key as String,
          expected: check['expected'] as String,
        );
        _assigned[scenario] = {};
        for (final endpoint in (check['calls'] as Map).entries) {
          for (final method in endpoint.value as List) {
            final key = '${endpoint.key}.$method';
            if (_scenarios.containsKey(key)) {
              missing.add('$key: duplicate check');
            }
            _scenarios[key] = scenario;
          }
        }
      }
    }
  }

  void record(String operation, String implementation) {
    final location =
        locations[implementation] ??
        locations[implementation.replaceFirst(
          RegExp(r'@\d+\.\d+\.\d+\.'),
          '@*.',
        )];
    if (location == null) {
      missing.add('$operation: no callback body');
      return;
    }
    final key = _scenarios.containsKey(operation) ? operation : implementation;
    final scenario = _scenarios[key];
    if (scenario == null) {
      missing.add('$operation: no behavior check');
      return;
    }
    implementations.add(location);
    _assigned[scenario]![operation] = location;
    operations[operation] = {
      'implementation': implementation,
      'source': location.path.substring(Directory.current.path.length + 1),
      'line': location.line,
      'tested_import': key,
      'expected': scenario.expected,
    };
  }

  Future<void> checkBehaviors() async {
    final used = operations.values
        .map((entry) => entry['tested_import'])
        .toSet();
    for (final key in _scenarios.keys.where((key) => !used.contains(key))) {
      missing.add('$key: unused check');
    }
    if (missing.isNotEmpty) return;
    final queue = _assigned.entries.iterator;
    final temp = await Directory.systemTemp.createTemp('wasd-host-');
    Future<void> worker(int id) async {
      final lcov = File('${temp.path}/$id.lcov');
      final events = File('${temp.path}/$id.jsonl');
      while (queue.moveNext()) {
        final entry = queue.current;
        final scenario = entry.key;
        final result = await Process.run(Platform.resolvedExecutable, [
          'test',
          scenario.path,
          '--name',
          '^${RegExp.escape(scenario.name)}\$',
          // Guest stdout can include arbitrary bytes alongside the reporter.
          '--reporter=expanded',
          '--file-reporter=json:${events.path}',
          '--coverage-path=${lcov.path}',
        ]);
        if (result.exitCode != 0) {
          throw StateError(
            '${scenario.name} failed: ${result.stderr}\n${result.stdout}',
          );
        }
        final line = hostTestLine(
          events.readAsLinesSync(),
          scenario.path,
          scenario.name,
        );
        final hits = _readHits(lcov, implementations);
        events.deleteSync();
        lcov.deleteSync();
        tests++;
        for (final callback in entry.value.entries) {
          final op = callback.key;
          final count = hits[callback.value] ?? 0;
          final proof = operations[op]!;
          proof['test'] = {
            'path': scenario.path,
            'line': line,
            'name': scenario.name,
          };
          proof['hits'] = count;
          if (count == 0) {
            missing.add('$op: not executed by "${scenario.name}"');
          } else {
            executed.add(callback.value);
            if (proof['tested_import'] == op) {
              direct++;
            } else {
              shared++;
            }
          }
        }
      }
    }

    try {
      await Future.wait(
        List.generate(Platform.numberOfProcessors.clamp(1, 4), worker),
      );
    } finally {
      await temp.delete(recursive: true);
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
          final suffix = function.name;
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
// Preview1 the map binds each method directly in a FuncRef.
final class _ImportBodies extends RecursiveAstVisitor<void> {
  final entries = <String, Expression>{};
  final aliases = <String, String>{};
  final methods = <String, FunctionBody>{};

  @override
  void visitMapLiteralEntry(MapLiteralEntry node) {
    if (node.key case SimpleStringLiteral(:final value)) {
      if (value.startsWith('wasi:')) {
        entries[value] = node.value;
      } else if (node.value case MethodInvocation(
        methodName: SimpleIdentifier(name: 'FuncRef'),
        argumentList: ArgumentList(arguments: [final SimpleIdentifier method]),
      )) {
        entries[value] = method;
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
    return _entry(methods[aliases[name] ?? name]);
  }

  AstNode? _entry(FunctionBody? body) => switch (body) {
    ExpressionFunctionBody(:final expression) => expression,
    BlockFunctionBody(:final block) => block.statements.first,
    _ => null,
  };
}
