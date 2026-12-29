import 'dart:convert';

import 'package:crypto/crypto.dart';

const preview1ContractPath = 'tool/wasi_preview1_contract.lock.json';
const _contractSha256 =
    '33c7d3e98cfc2ae57de7230331ef75a0273aaf0b5677ac248610af7a71db8951';
const _wasiCommit = 'fae981bae14809d91f9bc2d63852d461f331d161';
const _runnerCommit = '6600796756adce3632409d7e207a9834c9d99ff8';
const _fixtureCommit = 'c63d52e69316d1aa2c9e7db6251892775204e7e0';

/// Verifies the frozen Preview1 contract before interpreting its inputs.
Map<String, dynamic> decodePreview1Contract(List<int> bytes) {
  if (sha256.convert(bytes).toString() != _contractSha256) {
    throw StateError('Preview1 lock differs from the frozen contract.');
  }
  final contract = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  if (contract['kind'] != 'wasd-preview1-contract' ||
      contract['abi']['module'] != 'wasi_snapshot_preview1' ||
      contract['abi']['commit'] != _wasiCommit ||
      contract['testsuite']['source_commit'] != _runnerCommit ||
      contract['testsuite']['fixture_commit'] != _fixtureCommit ||
      contract['testsuite']['target'] != 'wasm32-wasip1' ||
      contract['testsuite']['fixture_count'] != 72 ||
      (contract['testsuite']['inputs'] as List).length != 137) {
    throw StateError('Invalid Preview1 contract.');
  }
  preview1ExpectedCases(contract);
  return contract;
}

/// Returns the exact case names for each official suite, rejecting duplicates.
Map<String, Set<String>> preview1ExpectedCases(Map<String, dynamic> contract) {
  final suites = contract['testsuite']['suites'];
  final expected = <String, Set<String>>{};
  if (suites is! List || suites.isEmpty) {
    throw StateError('Missing Preview1 suite inventory.');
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
      throw StateError('Invalid or duplicate Preview1 suite: $name.');
    }
    final names = <String>{};
    for (final name in cases) {
      if (name is! String || name.isEmpty || !names.add(name)) {
        throw StateError('Invalid or duplicate Preview1 case: $name.');
      }
    }
    expected[name] = names;
    count += names.length;
  }
  if (count != contract['testsuite']['fixture_count']) {
    throw StateError('Preview1 case count differs from its frozen inventory.');
  }
  return expected;
}
