#!/usr/bin/env bash
# Exercise the published library layout and examples from a separate package.
set -euo pipefail

cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/wasd-consumer.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/wasd" "$work/app/example" "$work/app/test/support" "$work/app/test/fixtures"
cp -R lib pubspec.yaml "$work/wasd/"
cp example/wasm_cli.dart "$work/app/example/"
cp test/wasi_node_preopen.dart test/{readme_snippets,wasm_core_features,wasm_store,component_public_api,wasi_component_public_api,wasi_component_native_http,wasi_preview3_native_http,wasi_preview2_conformance,wasi_preview2_http_proxy_conformance,wasi_preview3_worlds}_test.dart "$work/app/test/"
cp test/support/{core_multi_memory_fixtures,host_tag_fixtures,public_api_sentinels,wasm_fixtures,fixture*,host_fs*,node_host_fs*,runtime_environment*}.dart "$work/app/test/support/"
cp -R test/fixtures/wasi_preview{2,3} "$work/app/test/fixtures/"

cd "$work/app"
if grep -rn 'package:wasd/src/' test example; then
  echo 'Consumer suites must use public entrypoints.' >&2
  exit 1
fi
cat >pubspec.yaml <<'YAML'
name: wasd_consumer
publish_to: none
environment:
  sdk: ^3.11.0
dependencies:
  wasd:
    path: ../wasd
dev_dependencies:
  crypto: ^3.0.7
  test: ^1.26.3
YAML
# Reuse the dependencies fetched by the repository's dart pub get.
dart pub get --offline
dart analyze
dart compile exe example/wasm_cli.dart -o wasm_cli
./wasm_cli 3 9 | grep -Fx 'WASM add result: 3 + 9 = 12'
dart compile js -O2 example/wasm_cli.dart -o wasm_cli.js
# dart2js schedules microtasks through the browser global self.
node -e 'globalThis.self = globalThis; require("./wasm_cli.js")' | grep -Fx 'WASM add result: 3 + 9 = 12'
# Use the SDK's ES module loader without a global CommonJS require.
mkdir preopen
printf wasd > preopen/input.txt
dart compile wasm test/wasi_node_preopen.dart -o preopen.wasm
node --input-type=module <<'JS' | grep -Fx 'Preview1 preopen read passed'
import {readFileSync} from 'node:fs';
import {compile} from './preopen.mjs';
const module = await compile(readFileSync('preopen.wasm'));
const app = await module.instantiate({});
app.invokeMain();
JS
dart test --compiler=exe --reporter=expanded
dart test -p vm -p node -p chrome --reporter=expanded
