// Validates the bundled 《食用指北》 EPUB with the actual ArkTS EpubParser and
// the real ManualBook seed helpers. Extract the rawfile first to:
//   .toolchain/fixtures/manual-cache/extracted
// (e.g. Python zipfile). File I/O is Node-backed; system-only bits are stubbed.
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const Module = require('module');
const assert = require('assert');
const root = path.resolve(__dirname, '..');
const ts = require(path.join(root, '.toolchain', 'command-line-tools', 'hvigor', 'hvigor', 'node_modules', 'typescript'));
const ets = (rel) => path.join(root, 'entry', 'src', 'main', 'ets', rel);
const rawPath = path.join(root, 'entry', 'src', 'main', 'resources', 'rawfile', 'manual_shizhi_zhibei.epub');
const extractDir = path.join(root, '.toolchain', 'fixtures', 'manual-cache');
const nodePath = (p) => String(p).replace(/^\/([A-Za-z]:)/, '$1');
if (!fs.existsSync(path.join(extractDir, 'extracted', 'META-INF', 'container.xml'))) {
  console.log('manual fixture not extracted; extracting rawfile is required for this validation');
  process.exit(0);
}
const fileService = {
  pathExists: (p) => fs.existsSync(nodePath(p)),
  ensureDir: (p) => fs.mkdirSync(nodePath(p), { recursive: true }),
  writeBytes: (p, bytes) => { fs.mkdirSync(path.dirname(nodePath(p)), { recursive: true }); fs.writeFileSync(nodePath(p), Buffer.from(bytes)); },
  readBytes: (p) => new Uint8Array(fs.readFileSync(nodePath(p))),
  readTextAuto: async () => { throw new Error('not used'); },
  fileSize: (p) => fs.statSync(nodePath(p)).size,
  removePathRecursive: (p) => fs.rmSync(nodePath(p), { recursive: true, force: true }),
  deleteFileIfExists: (p) => { try { fs.unlinkSync(nodePath(p)); } catch {} },
};
function stub(rel, exports) {
  const filename = ets(rel); const m = new Module(filename, module); m.filename = filename; m.loaded = true; m.exports = exports;
  require.cache[filename] = m;
}
stub('services/FileService.ets', fileService);
stub('services/ArchiveService.ets', { ArchiveService: { get: () => ({ extractTo: async () => { throw new Error('pre-extracted only'); } }) } });
const originalLoad = Module._load;
Module._load = function (request, parent, isMain) {
  if (request === '@kit.AbilityKit') return { common: {} };
  if (request === '@kit.BasicServicesKit') return { zlib: {}, BusinessError: class {}, cryptoFramework: {} };
  if (request === '@kit.CoreFileKit') return { fileIo: { accessSync: (p) => fs.existsSync(nodePath(p)) } };
  if (request === '@kit.ArkTS') return { util: { Base64Helper: class { decodeSync(v) { return new Uint8Array(Buffer.from(v, 'base64')); } } } };
  return originalLoad.apply(this, arguments);
};
require.extensions['.ets'] = function (module, filename) {
  const out = ts.transpileModule(fs.readFileSync(filename, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020, esModuleInterop: true }
  });
  module._compile(out.outputText, filename);
};

function check(name, cond) {
  if (!cond) throw new Error('FAIL ' + name);
  checks.push(name);
}
const checks = [];
(async () => {
  const raw = fs.readFileSync(rawPath);
  const report = JSON.parse(fs.readFileSync(path.join(root, 'docs', 'MANUAL_EPUB_REPORT.json'), 'utf8'));
  check('rawfile exists and report hash matches', crypto.createHash('sha256').update(raw).digest('hex') === report.sha256);
  check('manual EPUB is under 5MB', raw.length < 5 * 1024 * 1024);

  const { EncodingCodec } = require(ets('encoding/EncodingCodec.ets'));
  const { EncodingName } = require(ets('encoding/EncodingTypes.ets'));
  const { defaultTxtChapterRegex } = require(ets('model/Options.ets'));
  const rawDir = path.join(root, 'entry/src/main/resources/rawfile');
  EncodingCodec.get().initialize({ resourceManager: { getRawFileContentSync: (name) => new Uint8Array(fs.readFileSync(path.join(rawDir, name))) } });
  const { EpubParser } = require(ets('parser/EpubParser.ets'));
  const { plainBlockText } = require(ets('parser/DocumentBuilder.ets'));
  const context = {
    bookId: 'manual-test', bookTitle: '食用指北', filePath: rawPath,
    cacheDir: extractDir, resourcesDir: '', sourceEncoding: EncodingName.AUTO, txtChapterRegex: defaultTxtChapterRegex()
  };
  const doc = await new EpubParser().extractPlainText(context);
  const allText = doc.chapters.map(c => c.blocks.map(b => plainBlockText(b)).join('\n')).join('\n');
  const flatSpans = doc.chapters.flatMap(c => c.blocks.flatMap(b => b.spans));
  console.log('manual parsed:', doc.metadata.title, doc.metadata.author, 'chapters', doc.chapters.length,
    'blocks', doc.chapters.reduce((n, c) => n + c.blocks.length, 0), 'notes', doc.notes.length, 'images', doc.images.length, 'toc', doc.toc.length);
  console.log('chapter titles:', doc.chapters.map(c => c.title).join(' | '));
  console.log('images:', doc.images.map(i => `${i.id}:${i.fileName}:${i.mimeType}:${fs.existsSync(nodePath(i.path))}`).join(' '));
  console.log('notes:', doc.notes.map(n => `${n.citation}:${n.body.slice(0, 28)}`).join(' | '));
  check('title is 食用指北', doc.metadata.title === '食用指北');
  check('author/identifier/language metadata present', doc.metadata.author.includes('みゃー姉') && doc.metadata.language === 'zh-CN');
  check('cover + 9 chapters = 10 chapters', doc.chapters.length === 10);
  check('chapter titles complete', doc.chapters[1].title === '开始之前' && doc.chapters[2].title === '阅读与导航' &&
    doc.chapters[3].title === '注音、弹注与批注' && doc.chapters[4].title === '图片、长按与查看' &&
    doc.chapters[5].title === '转 TXT 与选项说明' && doc.chapters[6].title === '按节点拆分与选项说明' &&
    doc.chapters[7].title === '格式支持、数据管理与限制' && doc.chapters[8].title === '文件夹分组与导出书本' &&
    doc.chapters[9].title === '更新日志');
  check('last chapter is changelog with v1.4.1 and prior versions', doc.chapters[9].title === '更新日志' &&
    ['v1.4.1', 'v1.4.0', 'v1.3.0', 'v1.2.0', 'v1.1.1', 'v1.1.0', 'v1.0.7', 'v1.0.6', 'v1.0.5', 'v1.0.4', 'v1.0.3', 'v1.0.2', 'v1.0.1', 'v1.0.0']
      .every(v => allText.includes(v)));
  check('manual mentions the default shelf seeding and in-place refresh', allText.includes('首次启动时会把这本手册放入默认书架') &&
    allText.includes('升级到新版本时会刷新这本内置手册的内容'));
  check('3 notes extracted', doc.notes.length === 3);
  const noteSpans = flatSpans.filter(s => s.kind === 'note');
  check('3 clickable note spans resolve to note IDs', noteSpans.length === 3 &&
    noteSpans.every(s => doc.notes.some(n => n.id === s.noteId)));
  const rubySpans = flatSpans.filter(s => s.ruby);
  console.log('ruby:', rubySpans.map(s => `${s.text}=${s.ruby}`).join(' | '));
  check('3 ruby spans retained separately', rubySpans.length === 3 &&
    rubySpans.some(s => s.text === '幻想杀手' && s.ruby === 'Imagine Breaker') &&
    rubySpans.some(s => s.text === '妹妹' && s.ruby === 'Soror') &&
    rubySpans.some(s => s.text === '読書' && s.ruby === 'どくしょ'));
  check('ruby reading is kept out of base span text', rubySpans.every(s => !s.text.includes(s.ruby)) &&
    allText.includes('幻想杀手') && allText.includes('読書'));
  const extractPrefix = (extractDir + '/extracted').replace(/\\/g, '/');
  check('2 image assets exist and are referenced by 2 image blocks', doc.images.length === 2 &&
    doc.images.every(i => fs.existsSync(nodePath(i.path)) && nodePath(i.path).replace(/\\/g, '/').startsWith(extractPrefix)) &&
    doc.chapters.flatMap(c => c.blocks).filter(b => b.imageId).length === 2);
  check('cover image is JPEG and demo image is PNG', doc.images.some(i => i.fileName === 'cover.jpg' && i.mimeType === 'image/jpeg') &&
    doc.images.some(i => i.fileName === 'icon-demo.png' && i.mimeType === 'image/png'));
  check('metadata cover path is present', doc.metadata.coverPath.length > 0 && fs.existsSync(nodePath(doc.metadata.coverPath)));
  const required = ['输出编码', '源编码', '输出 BOM', '换行符', '不可编码字符处理', '包含书名/作者等元数据',
    '包含目录', '包含注释', '保留图片信息标记', '注释括号样式', '章节分隔符', '拆分模式', '文件命名模板',
    '文件名冲突处理', '保留章节标题', '自动追加序号', '覆盖同名文件', '跳过同名文件', '阅读位置', '关键词',
    '正则', '页码', '字符偏移', '段落序号', '书签', '批注', '手动选择段落', '每 N 段规则', '每 N 块分页规则',
    'ruby', '保存图片到文件', '查看大图', '复制图片信息', '保存到相册', 'OCR 识别文字', 'TTS',
    '文件夹', '新建文件夹', '重命名', '删除文件夹', '未分类', '移动到文件夹', '新建文件夹并移动',
    '导出书本', '批量导出', '原始书籍文件', '批注颜色', '湖蓝', '分享图片', 'Share Kit', '系统相册', 'UTD',
    '行间图片', '行内小图示例', '图片注标', '注释卡片', '方向锁定', '200ms', '自测方法'];
  const missing = required.filter(s => !allText.includes(s));
  console.log('missing manual topics:', missing);
  check('manual covers all required option/feature topics', missing.length === 0);
  const inlineSample = flatSpans.find(s => s.kind === 'image' && s.imageAlt === '行内小图标');
  check('v1.4.1 manual has a real inline small-image example sized from CSS',
    inlineSample !== undefined && inlineSample.text === '\uFFFC' && inlineSample.imageHeightEm > 0 &&
    inlineSample.imageAlign === 'middle');
  check('v1.4.1 changelog records inline images, note icons, gestures and regression tests',
    allText.includes('手势与动画：') && allText.includes('图片式脚注图标保持行内') &&
    allText.includes('旧版默认无动画设置一次性迁移') && allText.includes('新增手势路径、行内图片、图片尺寸和 EPUB 图片式脚注回归'));
  const tocText = JSON.stringify(doc.toc);
  check('nested TOC contains sections, folders/export chapter and changelog', doc.toc.length >= 9 &&
    tocText.includes('更新日志') && tocText.includes('转 TXT 与选项说明') && tocText.includes('文件夹分组与导出书本'));

  const { buildManualAnnotations, buildManualBookmarks, MANUAL_BOOK_VERSION, LEGACY_MANUAL_SEED_KEYS,
    MANUAL_SEED_KEY } =
    require(ets('manual/ManualBook.ets'));
  check('v1.4.1 uses a new seed key and legacy keys cover prior 1.1-1.4 installs',
    MANUAL_SEED_KEY === 'manual_book_seed_v141' && Array.isArray(LEGACY_MANUAL_SEED_KEYS) &&
    LEGACY_MANUAL_SEED_KEYS.includes('manual_book_seed_v110') && LEGACY_MANUAL_SEED_KEYS.includes('manual_book_seed_v120') &&
    LEGACY_MANUAL_SEED_KEYS.includes('manual_book_seed_v130') && LEGACY_MANUAL_SEED_KEYS.includes('manual_book_seed_v140'));
  const appConfig = fs.readFileSync(path.join(root, 'AppScope', 'app.json5'), 'utf8');
  const versionMatch = /"versionName"\s*:\s*"([^"]+)"/.exec(appConfig);
  const appVersion = versionMatch ? versionMatch[1] : '';
  const settingsSource = fs.readFileSync(ets('pages/Settings.ets'), 'utf8');
  check('manual version equals current project versionName and report', appVersion.length > 0 &&
    MANUAL_BOOK_VERSION === appVersion && report.manual_version === appVersion);
  check('manual current-version text/changelog equal project version', allText.includes(`当前手册版本：${appVersion}。`) &&
    allText.includes(`v${appVersion} — 2027-01-02（当前版本）`));
  check('Settings about text uses same project version', settingsSource.includes('APP_NAME} ' + appVersion + ' ·'));
  const annotations = buildManualAnnotations('manual-test', doc, 1700000000000);
  console.log('seed annotations:', annotations.map(a => `${a.kind}:${a.selectedText}:${a.startOffset}-${a.endOffset}`).join(' | '));
  check('3 seed annotations with valid exact ranges', annotations.length === 3 && annotations.every(a => {
    const text = plainBlockText(doc.chapters[a.chapterIndex].blocks[a.blockIndex]);
    return text.slice(a.startOffset, a.endOffset) === a.selectedText;
  }));
  check('seed annotations include highlight, underline and note', ['highlight', 'underline', 'note'].every(k => annotations.some(a => a.kind === k)));
  check('seed annotations have distinct example colors', annotations.every(a => /^#[0-9A-F]{6}$/.test(a.color || '')) &&
    new Set(annotations.map(a => a.color)).size === 3);
  check('note seed has explanatory note text', annotations.some(a => a.kind === 'note' && a.note.includes('预置笔记')));
  const bookmarks = buildManualBookmarks('manual-test', doc, 1700000000000);
  console.log('seed bookmarks:', bookmarks.map(b => `${b.chapterTitle}:${b.blockIndex}:${b.excerpt}`).join(' | '));
  check('2 seed bookmarks point at manual sections', bookmarks.length === 2 && bookmarks.every(b => b.excerpt.length > 0) &&
    bookmarks.some(b => b.chapterTitle === '更新日志') && bookmarks.some(b => b.chapterTitle === '转 TXT 与选项说明'));

  const appSource = fs.readFileSync(ets('services/AppService.ets'), 'utf8');
  check('AppService.init awaits seedManualBook after ready', /this\.ready = true;\s*\n\s*await this\.seedManualBook\(\);/.test(appSource));
  check('seed reads rawfile and uses one-time key', appSource.includes('getRawFileContentSync(MANUAL_RAWFILE_PATH)') &&
    appSource.includes('this.prefs.getSync(MANUAL_SEED_KEY') && appSource.includes("this.prefs.putSync(MANUAL_SEED_KEY, '1')"));
  check('seed adds book/annotations/bookmarks and persists', appSource.includes('this.data.books.push(book)') &&
    appSource.includes('buildManualAnnotations(bookId, document, nowSeed)') &&
    appSource.includes('buildManualBookmarks(bookId, document, nowSeed)') && appSource.includes('await this.persist();'));
  check('seed tags mark built-in manual', appSource.includes("tags: ['内置', '使用指南']"));
  check('seed refreshes prior manual in place without duplicating', appSource.includes('LEGACY_MANUAL_SEED_KEYS') &&
    appSource.includes("this.prefs.putSync(MANUAL_SEED_KEY, '1')") && appSource.includes('book.contentHash = hash;') &&
    appSource.includes('if (book === undefined && legacySeeded)') && appSource.includes('existing.bookId = bookId;') &&
    appSource.includes('candidate.originalUri === `bundle:${MANUAL_RAWFILE_PATH}`'));

  console.log(JSON.stringify({ passed: checks.length, checks }));
})().catch(e => { console.error(e && e.stack || e); process.exit(1); });
