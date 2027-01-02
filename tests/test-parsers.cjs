// Unit tests for the actual ArkTS XML DOM, TXT, Markdown and HTML parsers.
// File I/O and image extraction are stubbed; parsing/footnote resolution run
// through the real compiled-from-source modules.
const fs = require('fs');
const path = require('path');
const Module = require('module');
const assert = require('assert');
const root = path.resolve(__dirname, '..');
const ts = require(path.join(root, '.toolchain', 'command-line-tools', 'hvigor', 'hvigor', 'node_modules', 'typescript'));
const ets = (rel) => path.join(root, 'entry', 'src', 'main', 'ets', rel);

const originalLoad = Module._load;
Module._load = function (request, parent, isMain) {
  if (request.endsWith('services/FileService')) {
    return {
      readTextAuto: async () => { throw new Error('file IO must not be called by pure builders'); },
      readBytes: () => new Uint8Array(0),
      readBytesChunked: async () => new Uint8Array(0),
      writeBytes: () => {}, ensureDir: () => {}, pathExists: () => false,
      fileSize: () => 0,
    };
  }
  if (request === './ResourceHelper' || request.endsWith('/ResourceHelper')) {
    let imageId = 0;
    return {
      addImageByHref: (builder, context, href, alt) => {
        const asset = {
          id: `test_image_${imageId++}`, fileName: href.split('/').pop(), originalHref: href,
          path: `/tmp/${href.split('/').pop()}`, mimeType: 'image/png', alt, width: 800, height: 600
        };
        builder.ensureImage(asset);
        return asset;
      },
      mimeFromExtension: (ext) => ext === 'png' ? 'image/png' : 'image/jpeg',
      extensionFromMime: () => 'jpg',
      parseDataUri: () => undefined,
      resolveLocalImagePath: () => ''
    };
  }
  if (request === '@kit.AbilityKit') return { common: {} };
  if (request === '@kit.ArkTS') return {
    util: {
      Base64Helper: class {
        decodeSync(value) { return new Uint8Array(Buffer.from(value, 'base64')); }
      }
    }
  };
  if (request === '@kit.BasicServicesKit') return { zlib: {}, BusinessError: class {}, cryptoFramework: {}, pasteboard: {} };
  return originalLoad.apply(this, arguments);
};
require.extensions['.ets'] = function (module, filename) {
  const out = ts.transpileModule(fs.readFileSync(filename, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020, esModuleInterop: true }
  });
  module._compile(out.outputText, filename);
};

const { parseXml, decodeXmlEntities } = require(ets('parser/XmlDom.ets'));
const { buildTxtDocument } = require(ets('parser/TxtParser.ets'));
const { buildMarkdownDocument } = require(ets('parser/MarkdownParser.ets'));
const { buildHtmlDocument } = require(ets('parser/HtmlParser.ets'));
const { buildFb2Document } = require(ets('parser/Fb2Parser.ets'));
const { defaultTxtChapterRegex } = require(ets('model/Options.ets'));
const { plainBlockText } = require(ets('parser/DocumentBuilder.ets'));

const ctx = {
  bookId: 'b1', bookTitle: '示例书', filePath: '/tmp/none', cacheDir: '/tmp', resourcesDir: '',
  sourceEncoding: 'auto', txtChapterRegex: defaultTxtChapterRegex()
};
let passed = 0;
function test(name, fn) {
  try { fn(); passed++; console.log('ok', name); }
  catch (e) { console.error('FAIL', name, e && e.stack || e); process.exitCode = 1; }
}
function allText(doc) {
  return doc.chapters.map(c => c.blocks.map(b => plainBlockText(b)).join('\n')).join('\n');
}

test('XML DOM preserves mixed-content order, entities, attributes and void tags', () => {
  const doc = parseXml('<root><p id="x">Hello &amp; <b>world</b>&#33;</p><img src="a.png"><br></root>');
  const root = doc.elements()[0];
  const p = root.first('p');
  assert.strictEqual(p.attr('id'), 'x');
  assert.strictEqual(p.textContent(), 'Hello & world!');
  assert.strictEqual(root.first('img').attr('src'), 'a.png');
  assert.strictEqual(decodeXmlEntities('&lt;&#x4e16;&#30028;&nbsp;'), '<世界\u00a0');
});
test('TXT: custom/default regex chapters, preamble, paragraphs and TOC', () => {
  const text = '序言\n这是序言。\n\n第一章 起点\n第一段。\n\n第二段。\n\n第二章 继续\n尾段。';
  const doc = buildTxtDocument(text, '示例书', defaultTxtChapterRegex());
  assert.deepStrictEqual(doc.chapters.map(c => c.title), ['开篇', '第一章 起点', '第二章 继续']);
  assert.deepStrictEqual(doc.chapters[1].blocks.map(b => plainBlockText(b)), ['第一章 起点', '第一段。', '第二段。']);
  assert.strictEqual(doc.toc.length, 3);
  assert(doc.metadata.wordCount > 0);
  assert.strictEqual(doc.metadata.chapterCount, 3);
});
test('Markdown: headings/TOC, paragraphs, footnote refs and definitions', () => {
  const md = '# 第一章\n这是正文[^a]继续。\n\n[^a]: 这是脚注。\n\n## 小节\n行内注释^[行内内容]在此。\n';
  const doc = buildMarkdownDocument(md, ctx);
  assert.deepStrictEqual(doc.chapters.map(c => c.title), ['第一章', '小节']);
  assert.strictEqual(doc.toc.length, 1);
  assert.strictEqual(doc.toc[0].children.length, 1);
  assert.strictEqual(doc.notes.length, 2);
  const firstSpans = doc.chapters[0].blocks[1].spans;
  const noteSpan = firstSpans.find(s => s.kind === 'note');
  assert(noteSpan, 'footnote span exists');
  assert.strictEqual(doc.notes.find(n => n.id === noteSpan.noteId).body, '这是脚注。');
  const inlineSpan = doc.chapters[1].blocks[1].spans.find(s => s.kind === 'note');
  assert(inlineSpan, 'inline footnote span exists');
  assert.strictEqual(doc.notes.find(n => n.id === inlineSpan.noteId).body, '行内内容');
  assert(!allText(doc).includes('[^a]'));
});
test('Markdown: unresolved footnote is retained as an unresolved NOTE span', () => {
  const doc = buildMarkdownDocument('# 标题\n正文[^missing]。\n', ctx);
  const noteSpan = doc.chapters[0].blocks[1].spans.find(s => s.kind === 'note');
  assert(noteSpan);
  assert(!doc.notes.some(n => n.id === noteSpan.noteId));
  assert(doc.diagnostics.some(d => d.code === 'MD_FOOTNOTE_MISSING'));
});
test('Markdown: internal heading links resolve to target chapter/block', () => {
  const md = '# 开始\n跳到[小节](#小节)。\n\n# 小节\n目标文字。\n';
  const doc = buildMarkdownDocument(md, ctx);
  const link = doc.chapters[0].blocks[1].spans.find(s => s.kind === 'link');
  assert(link, 'link span exists');
  assert.strictEqual(link.targetChapter, 1);
  assert.strictEqual(link.targetBlock, 0);
});
test('HTML: h1 chapters and aside footnote link becomes NOTE span', () => {
  const html = '<html><head><title>网页书</title></head><body><h1>第一章</h1>' +
    '<p>这是正文<a href="#fn1">[1]</a>继续。</p>' +
    '<aside id="fn1" epub:type="footnote"><p>这是脚注。</p></aside>' +
    '<h1>第二章</h1><p>结束。</p></body></html>';
  const doc = buildHtmlDocument(html, ctx);
  assert.deepStrictEqual(doc.chapters.map(c => c.title), ['第一章', '第二章']);
  assert.strictEqual(doc.metadata.title, '网页书');
  const span = doc.chapters[0].blocks[1].spans.find(s => s.kind === 'note');
  assert(span, 'footnote LINK was resolved to NOTE');
  const noteItem = doc.notes.find(n => n.id === span.noteId);
  assert(noteItem && noteItem.body.includes('这是脚注。'));
  assert(!allText(doc).includes('这是脚注。'));
});
test('HTML: unresolved internal link keeps its target when anchor exists', () => {
  const html = '<h1 id="top">标题</h1><p>见<a href="#later">后文</a>。</p><h1 id="later">后文</h1><p>内容</p>';
  const doc = buildHtmlDocument(html, ctx);
  const link = doc.chapters[0].blocks[1].spans.find(s => s.kind === 'link');
  assert(link);
  assert.strictEqual(link.targetChapter, 1);
});
test('HTML: inline images preserve source order between surrounding text', () => {
  const html = '<html><body><h1>章节</h1><p>图片前文字 <img src="illustration.png" alt="插图"/> 图片后文字。</p></body></html>';
  const doc = buildHtmlDocument(html, ctx);
  const blocks = doc.chapters[0].blocks;
  assert.strictEqual(doc.images.length, 1);
  assert.strictEqual(blocks.length, 4, 'heading plus text/image/text should produce three ordered flow blocks');
  assert.strictEqual(blocks[1].spans.map(s => s.text).join(''), '图片前文字');
  assert.strictEqual(blocks[2].kind, 'image');
  assert.strictEqual(blocks[2].imageId, doc.images[0].id);
  assert.strictEqual(blocks[2].alt, '插图');
  assert.strictEqual(blocks[3].spans.map(s => s.text).join(''), '图片后文字。');
});
test('HTML: a font-sized image in a paragraph keeps its ratio and character slot', () => {
  const doc = buildHtmlDocument('<body><h1>章</h1><p>甲<img src="label.png" ' +
    'style="display:inline;height:1.25em;vertical-align:text-bottom" alt="标签"/>乙</p></body>', ctx);
  const blocks = doc.chapters[0].blocks;
  assert.strictEqual(blocks.length, 2);
  const spans = blocks[1].spans;
  assert.deepStrictEqual(spans.map(s => s.text), ['甲', '\uFFFC', '乙']);
  assert.strictEqual(spans[1].kind, 'image');
  assert.strictEqual(spans[1].imageAlign, 'text-bottom');
  assert.strictEqual(spans[1].imageHeightEm, 1.25);
  assert.ok(Math.abs(spans[1].imageWidthEm / spans[1].imageHeightEm - 800 / 600) < 0.001);
});
test('HTML/EPUB: a linked note icon stays in the text and resolves to the note body', () => {
  const html = '<body><h1>章</h1><p>节日<a href="#ref-a"><sup><img src="badge.png" alt="note"/></sup></a>过后。</p>' +
    '<aside id="ref-a" epub:type="footnote"><ul><li>第一项。</li><li>第二项。</li></ul></aside></body>';
  const doc = buildHtmlDocument(html, ctx);
  const blocks = doc.chapters[0].blocks;
  assert.strictEqual(blocks.length, 2);
  const spans = blocks[1].spans;
  assert.deepStrictEqual(spans.map(span => span.text), ['节日', '注', '过后。']);
  assert.strictEqual(spans[1].kind, 'note');
  assert.strictEqual(spans[1].imageId, doc.images[0].id);
  assert.strictEqual(doc.notes.find(note => note.id === spans[1].noteId).body, '• 第一项。\n• 第二项。');
  const { sliceFragmentBlock } = require(ets('reader/ReaderPagination.ets'));
  assert.strictEqual(sliceFragmentBlock(blocks[1], 2, 3).spans[0].imageId, doc.images[0].id);
});
test('HTML: a note icon link can resolve a plain list item without EPUB semantics', () => {
  const html = '<body><h1>章</h1><p>正文<a href="#remark-1"><img src="note.png"/></a>继续。</p>' +
    '<ul><li id="remark-1">说明。</li></ul></body>';
  const doc = buildHtmlDocument(html, ctx);
  const marker = doc.chapters[0].blocks[1].spans[1];
  assert.strictEqual(marker.kind, 'note');
  assert.strictEqual(doc.notes.find(note => note.id === marker.noteId).body, '• 说明。');
});
test('HTML: ruby base and annotation are extracted separately and rp is ignored', () => {
  const html = '<html><body>' +
    '<p>这是<ruby>幻想杀手<rp>（</rp><rt>Imagine Breaker</rt><rp>）</rp></ruby>的力量。</p>' +
    '<p><ruby><rb>漢</rb><rb>字</rb><rp>（</rp><rt>かん</rt><rt>じ</rt><rp>）</rp></ruby></p>' +
    '</body></html>';
  const doc = buildHtmlDocument(html, ctx);
  const joined = allText(doc);
  assert.ok(joined.includes('这是幻想杀手的力量。'));
  assert.ok(joined.includes('漢字'));
  assert.ok(!joined.includes('Imagine Breaker'), 'ruby reading must not leak into plain text');
  assert.ok(!joined.includes('かん'), 'ruby reading must not leak into plain text');
  assert.ok(!joined.includes('（'), 'ruby parentheses fallback rp must be ignored');
  const spans = doc.chapters[0].blocks.flatMap(b => b.spans);
  const ruby = spans.find(s => s.text === '幻想杀手');
  assert(ruby, 'ruby base span exists');
  assert.strictEqual(ruby.ruby, 'Imagine Breaker');
  assert.strictEqual(ruby.kind, 'text');
  const grouped = spans.find(s => s.text === '漢字');
  assert(grouped, 'grouped rb/ruby exists');
  assert.strictEqual(grouped.ruby, 'かん じ');
  assert.ok(spans.some(s => s.text === '这是'));
  assert.ok(spans.some(s => s.text === '的力量。'));
});
test('FB2: metadata, nested sections TOC, note body and binary image extraction', () => {
  const png1x1 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
  const fb2 = '<?xml version="1.0" encoding="utf-8"?>' +
    '<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink">' +
    '<description><title-info><book-title>FB2 示例</book-title><author><first-name>朱</first-name><last-name>自清</last-name></author>' +
    '<lang>zh</lang><coverpage><image l:href="#cover.jpg"/></coverpage></title-info></description>' +
    '<body><title><p>正文</p></title><section id="s1"><title><p>第一章 起点</p></title>' +
    '<p>正文里有<a l:href="#n1" type="note">[1]</a>脚注。</p>' +
    '<section id="s2"><title><p>第一节 子节</p></title><p>子节内容。</p></section></section></body>' +
    '<body name="notes"><title><p>注释</p></title><section id="n1"><title><p>1</p></title><p>这是 FB2 注释。</p></section></body>' +
    '<binary id="cover.jpg" content-type="image/jpeg">' + png1x1 + '</binary></FictionBook>';
  const doc = buildFb2Document(fb2, ctx, 'fb2');
  assert.strictEqual(doc.metadata.title, 'FB2 示例');
  assert.strictEqual(doc.metadata.author, '朱 自清');
  assert.deepStrictEqual(doc.chapters.map(c => c.title), ['第一章 起点', '第一节 子节']);
  assert.strictEqual(doc.chapters[1].level, 2);
  assert(doc.toc.length === 1 && doc.toc[0].children.length === 1);
  const noteSpan = doc.chapters[0].blocks[1].spans.find(s => s.kind === 'note');
  assert(noteSpan, 'FB2 note link resolved to NOTE');
  const note = doc.notes.find(n => n.id === noteSpan.noteId);
  assert(note && note.body.includes('这是 FB2 注释。'));
  assert.strictEqual(doc.images.length, 1);
  assert(doc.metadata.coverPath.endsWith('fb2_0.jpg'));
  assert(doc.metadata.imageCount === 1);
});

console.log(JSON.stringify({ passed }));
if (process.exitCode) process.exit(process.exitCode);
