// Regression guards for NotePopup's stale note body (same ArkUI @Builder
// by-value trap as earlier pages) and for annotation color support.
const fs = require('fs');
const path = require('path');
const assert = require('assert');
const root = path.resolve(__dirname, '..');
const ts = require(path.join(root, '.toolchain', 'command-line-tools', 'hvigor', 'hvigor', 'node_modules', 'typescript'));
const ets = (rel) => path.join(root, 'entry', 'src', 'main', 'ets', rel);
require.extensions['.ets'] = function (module, filename) {
  const out = ts.transpileModule(fs.readFileSync(filename, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020, esModuleInterop: true }
  });
  module._compile(out.outputText, filename);
};
const read = (rel) => fs.readFileSync(ets(rel), 'utf8');
const checks = [];
const ok = (name) => checks.push(name);

const notePopup = read('components/NotePopup.ets');
assert.ok(notePopup.includes('private currentNote(): NoteItem'));
assert.ok(notePopup.includes('private panel()'));
assert.ok(notePopup.includes("Text(this.iconReference ? '注释' : this.currentNote().title)"));
assert.ok(notePopup.includes('Text(this.currentNote().body)'));
assert.ok(notePopup.includes('this.panel()'));
assert.ok(!notePopup.includes('private panel(note: NoteItem)'), 'note must not be captured by value');
assert.ok(!notePopup.includes('this.panel(this.noteAt('), 'build must not pass stale note snapshot');
ok('NotePopup derives current title/body from live index and notes props');

const reader = read('pages/Reader.ets');
assert.ok(reader.includes('ImageSpan(uriForPath(this.inlineImagePath(piece.source)))'));
assert.ok(reader.includes('event.windowY, span.imageId !== undefined'));
assert.ok(notePopup.includes('this.anchorY + 16') && notePopup.includes('this.viewportHeight - this.anchorY + 16'));
ok('image footnotes render inline and open the nearby floating note card');
const panel = read('components/AnnotationPanel.ets');
const service = read('services/AppService.ets');
const models = read('model/Models.ets');
const style = read('common/AnnotationStyle.ets');
const manual = read('manual/ManualBook.ets');
assert.ok(models.includes('color?: string;'));
assert.ok(reader.includes('highlightColorColor') === false);
assert.ok(reader.includes('highlightColor: string;') && reader.includes('underlineColor: string;'));
assert.ok(reader.includes('import {\n  ANNOTATION_COLOR_OPTIONS,'));
assert.ok(reader.includes('this.annColor = \'#A96068\';'));
assert.ok(reader.includes("color: isAnnotationColor(this.annColor) ? this.annColor : '#A96068'"));
assert.ok(reader.includes('ForEach(ANNOTATION_COLOR_OPTIONS, (option: AnnotationColorOption) =>'));
assert.ok(reader.includes('this.annColor = option.hex;'));
assert.ok(reader.includes('annotationBackground(annotationColor(annotation))'));
assert.ok(reader.includes('highlightColor = annotationBackground(color);'));
assert.ok(reader.includes('underlineColor = color;'));
assert.ok(reader.includes('.textBackgroundStyle({ color: piece.highlightColor, radius: 3 })'));
assert.ok(reader.includes('color: piece.underlineColor'));
assert.ok(reader.includes('${piece.highlightColor}_${piece.underlineColor}_${piece.source.targetChapter}'));
assert.ok(reader.includes('private async recolorAnnotation(annotationId: string, color: string)'));
assert.ok(reader.includes('AppService.get().updateAnnotationColor(annotationId, color)'));
assert.ok(reader.includes('onRecolor: (annotationId: string, color: string) =>'));
ok('Reader saves/renders annotation colors and exposes recolor callback');
assert.ok(style.includes('export const ANNOTATION_COLOR_OPTIONS'));
assert.ok(style.includes('export function isAnnotationColor(value: string)'));
assert.ok(style.includes('export function annotationColor(annotation: Annotation)'));
assert.ok(style.includes('export function annotationBackground(color: string)'));
ok('AnnotationStyle palette/validation/fallback helpers exist');
assert.ok(panel.includes('onRecolor: (annotationId: string, color: string) => void'));
assert.ok(panel.includes('ForEach(ANNOTATION_COLOR_OPTIONS, (option: AnnotationColorOption) =>'));
assert.ok(panel.includes('this.onRecolor(annotation.id, option.hex)'));
assert.ok(panel.includes('backgroundColor(annotationBackground(annotationColor(annotation)))'));
assert.ok(panel.includes('${annotation.id}_${annotation.color !== undefined ? annotation.color : \'\'}'));
ok('AnnotationPanel shows chosen colors and per-item recolor swatches');
assert.ok(service.includes('async updateAnnotationColor(annotationId: string, color: string)'));
assert.ok(service.includes('this.data.annotations[i].color = normalized;'));
ok('AppService persists annotation color changes');
assert.ok(manual.includes('color: spec.color,') && manual.includes("color: '#DDBD4A'") &&
  manual.includes("color: '#6CAEDB'") && manual.includes("color: '#AD8BD8'"));
ok('built-in manual seed annotations carry example colors');

const { ANNOTATION_COLOR_OPTIONS, isAnnotationColor, annotationColor, annotationBackground } =
  require(ets('common/AnnotationStyle.ets'));
assert.strictEqual(ANNOTATION_COLOR_OPTIONS.length, 6);
assert.strictEqual(new Set(ANNOTATION_COLOR_OPTIONS.map(o => o.hex)).size, 6);
assert.ok(ANNOTATION_COLOR_OPTIONS.every(o => isAnnotationColor(o.hex) && o.name.length > 0));
assert.strictEqual(isAnnotationColor('#a96068'), true);
assert.strictEqual(isAnnotationColor('#12345'), false);
assert.strictEqual(isAnnotationColor('red'), false);
assert.strictEqual(annotationColor({ color: '#e9a15c', kind: 'highlight' }), '#E9A15C');
assert.strictEqual(annotationColor({ kind: 'underline' }), '#A96068');
assert.strictEqual(annotationColor({ color: 'not-a-color', kind: 'note' }), '#A96068');
assert.strictEqual(annotationBackground('#6CAEDB'), '#446CAEDB');
assert.strictEqual(annotationBackground('bad'), '#44A96068');
ok('annotation color helpers validate input and generate ARGB highlight');
console.log(JSON.stringify({ passed: checks.length, checks }));
