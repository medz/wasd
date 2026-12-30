import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const [player, manifest, output] = process.argv.slice(2);
if (!player || !manifest || !output) {
  throw new Error('Usage: node tool/run_spec_player.mjs <player.js|player.wasm> <manifest.json> <output.json>');
}

const arg = `--player-manifest=${path.resolve(manifest)}`;
globalThis.wasdSpecReadText = (file) => fs.readFileSync(file, 'utf8');
globalThis.wasdSpecReadBinary = (file) => new Uint8Array(fs.readFileSync(file));
const result = new Promise((resolve, reject) => {
  globalThis.wasdSpecSetResult = resolve;
  globalThis.wasdSpecSetError = (message) => reject(new Error(message));
});

if (player.endsWith('.wasm')) {
  const bridge = await import(pathToFileURL(player.slice(0, -5) + '.mjs').href);
  const compiled = await bridge.compile(fs.readFileSync(player));
  const app = await compiled.instantiate({});
  app.invokeMain(arg);
} else {
  globalThis.dartMainRunner = (main) => main([arg]);
  await import(pathToFileURL(player).href);
}

const data = await result;
fs.mkdirSync(path.dirname(output), { recursive: true });
fs.writeFileSync(output, data);
if (JSON.parse(data).status !== 'passed') process.exitCode = 1;
