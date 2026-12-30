import 'dart:convert';

import 'package:crypto/crypto.dart';

enum WasiTarget {
  preview1(
    '1',
    72,
    137,
    'b2ac0565bac04b4458be438f827d6b3b5f630d632a418e96d1e7d3b43b83116f',
    'tool/wasi_testsuite_preview1_runner.dart',
  ),
  preview3(
    '3',
    45,
    85,
    '191e8a1e1fea19e33ab76e6048f0092eb173071f9b2a5b478fd78380af85aff3',
    'tool/wasi_testsuite_preview3_component_runner.dart',
  );

  const WasiTarget(
    this.number,
    this.cases,
    this.files,
    this.digest,
    this.entrypoint,
  );
  final String number;
  final int cases;
  final int files;
  final String digest;
  final String entrypoint;

  String get path => 'tool/wasi_${name}_contract.lock.json';
  String get runnerVariable => 'WASD_${name.toUpperCase()}_RUNNER';
}

const runnerLock = 'tool/wasi_testsuite_runner.lock.json';
const runnerDigest =
    '51b3fe8e9120f4583ca9580b7bcb7f9c4261ecd8f0d5410c678e12a87470ce20';
const _wasiCommit = 'fae981bae14809d91f9bc2d63852d461f331d161';
const _runnerCommit = '6600796756adce3632409d7e207a9834c9d99ff8';
const _fixtureCommit = 'c63d52e69316d1aa2c9e7db6251892775204e7e0';

Map<String, dynamic> decodeLock(List<int> bytes, String digest) {
  if (sha256.convert(bytes).toString() != digest) {
    throw StateError('WASI input lock differs from the frozen contract.');
  }
  return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
}

Map<String, dynamic> decodeContract(WasiTarget target, List<int> bytes) {
  final contract = decodeLock(bytes, target.digest);
  final suite = contract['testsuite'];
  if (suite['source_commit'] != _runnerCommit ||
      suite['fixture_commit'] != _fixtureCommit ||
      suite['target'] != 'wasm32-wasip${target.number}' ||
      suite['fixture_count'] != target.cases ||
      (suite['inputs'] as List).length != target.files) {
    throw StateError('Invalid ${target.name} inventory.');
  }
  switch (target) {
    case WasiTarget.preview1:
      if (contract['kind'] != 'wasd-preview1-contract' ||
          contract['abi']['module'] != 'wasi_snapshot_preview1' ||
          contract['abi']['commit'] != _wasiCommit) {
        throw StateError('Invalid Preview1 WITX contract.');
      }
    case WasiTarget.preview3:
      if (contract['wasi']['version'] != '0.3.0') {
        throw StateError('Official Preview3 guests target WASI 0.3.0.');
      }
  }
  expectedCases(contract);
  return contract;
}

/// Returns the exact case names for each official suite, rejecting duplicates.
Map<String, Set<String>> expectedCases(Map<String, dynamic> contract) {
  final suites = contract['testsuite']['suites'];
  final expected = <String, Set<String>>{};
  if (suites is! List || suites.isEmpty) {
    throw StateError('Missing WASI suite inventory.');
  }
  var count = 0;
  for (final suite in suites) {
    final name = suite['name'];
    final cases = suite['cases'];
    if (name is! String ||
        name.isEmpty ||
        expected.containsKey(name) ||
        cases is! List ||
        cases.isEmpty) {
      throw StateError('Invalid or duplicate WASI suite: $name.');
    }
    final names = <String>{};
    for (final name in cases) {
      if (name is! String || name.isEmpty || !names.add(name)) {
        throw StateError('Invalid or duplicate WASI case: $name.');
      }
    }
    expected[name] = names;
    count += names.length;
  }
  if (count != contract['testsuite']['fixture_count']) {
    throw StateError('WASI case count differs from its frozen inventory.');
  }
  return expected;
}
