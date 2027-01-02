// Pure regression tests for image aspect-ratio fitting and safe inline sizing.
const fs = require('fs');
const path = require('path');
const Module = require('module');
const assert = require('assert');
const root = path.resolve(__dirname, '..');
const ts = require(path.join(root, '.toolchain', 'command-line-tools', 'hvigor', 'hvigor', 'node_modules', 'typescript'));
const filename = path.join(root, 'entry', 'src', 'main', 'ets', 'reader', 'ImageLayoutRule.ets');
require.extensions['.ets'] = function (module, file) {
  const out = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  });
  module._compile(out.outputText, file);
};
const { ImageDisplayMode, chooseImageLayout, fitBlockImage, inlineImageSize } = require(filename);

const wide = fitBlockImage(2400, 1200, 360, 480);
assert.strictEqual(wide.mode, ImageDisplayMode.BLOCK);
assert.strictEqual(wide.displayWidth, 360);
assert.strictEqual(wide.displayHeight, 180, 'wide illustration keeps source aspect ratio');
assert.ok(wide.wasDownscaled);

const tall = fitBlockImage(600, 2400, 360, 480);
assert.strictEqual(tall.displayHeight, 480, 'portrait illustration respects viewport height cap');
assert.strictEqual(tall.displayWidth, 120, 'portrait illustration keeps source aspect ratio');

const smaller = fitBlockImage(240, 120, 360, 480);
assert.strictEqual(smaller.displayWidth, 240, 'small image is not enlarged');
assert.strictEqual(smaller.displayHeight, 120);

const icon = inlineImageSize(900, 450, 48);
assert.strictEqual(icon.displayWidth, 48);
assert.strictEqual(icon.displayHeight, 24);

const selected = chooseImageLayout({
  width: 1600, height: 900, containerWidth: 360, maxHeight: 420,
  inlineMaxPx: 96, isComic: false, allowInline: true
});
assert.strictEqual(selected.mode, ImageDisplayMode.BLOCK);
assert.ok(selected.displayWidth <= 360 && selected.displayHeight <= 420);
console.log(JSON.stringify({ passed: 5, checks: [
  'wide image scales to reader width without distortion',
  'portrait image scales to height cap without distortion',
  'small images are not upscaled',
  'inline icon respects max side and aspect ratio',
  'layout selection respects container constraints'
] }));
