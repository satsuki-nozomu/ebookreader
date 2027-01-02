import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import {
  BOOK_EXTENSIONS,
  IMAGE_EXTENSIONS,
  IMPORT_BATCH_LIMIT,
  MAX_IMPORT_BYTES,
  MAX_TEXT_FILE_BYTES,
  PREFS_NAME,
  APP_DATA_KEY,
  SPLIT_CONFIG_PREFIX
} from '../common/Constants';
import {
  AppError,
  ConversionUnsupportedError,
  SplitUnsupportedError,
  describeError
} from '../common/Errors';
import {
  clamp,
  dateKey,
  fileBaseName,
  fileExtension,
  formatBytes,
  safeFileName,
  stripExtension,
  yieldToUi
} from '../common/Util';
import { isAnnotationColor } from '../common/AnnotationStyle';
import {
  canonicalFolderName,
  folderNameExists,
  normalizeFolderName,
  UNFILED_FILTER
} from '../common/FolderUtil';
import {
  Annotation,
  AppData,
  AppSettings,
  BgmSettings,
  BgmTrack,
  Book,
  Bookmark,
  BookStat,
  BookFormat,
  CancelToken,
  DailyBookStat,
  DailyStat,
  ImportFailure,
  ImportResult,
  PlainDocument,
  ReaderSettings
} from '../model/Models';
import {
  ConversionOptions,
  UnencodablePolicy,
  defaultConversionOptions,
  defaultTxtChapterRegex
} from '../model/Options';
import { EncodingCodec } from '../encoding/EncodingCodec';
import { EncodingName } from '../encoding/EncodingTypes';
import { ParserRegistry } from '../parser/ParserRegistry';
import { ParserContext } from '../parser/FormatParser';
import {
  ConflictPolicy,
  SplitConfig,
  SplitNodeType,
  SplitOptions,
  cloneSplitOptions,
  defaultSplitOptions
} from '../split/SplitModels';
import { buildSplitDocumentModel } from '../split/SplitDocumentModel';
import { SplitNodeGenerator } from '../split/SplitNodeGenerator';
import { SplitNodeManager } from '../split/SplitNodeManager';
import { SplitExecutor } from '../split/SplitExecutor';
import { SplitReport } from '../split/SplitReport';
import {
  buildUserDataExport,
  describeExport,
  isUserDataExport,
  UserDataExport
} from './UserDataService';
import {
  ReadingStatsSummary,
  summarizeStats
} from './StatsService';
import {
  copyFileToSandbox,
  copyUriToSandbox,
  deleteFileIfExists,
  directorySizeAndCount,
  ensureDir,
  fileSize,
  hashFile,
  listFilesRecursive,
  pathExists,
  pickDocuments,
  readBytes,
  removePathRecursive,
  saveBytesWithPicker,
  saveExistingFileWithPicker,
  writeBytes
} from './FileService';
import {
  buildManualAnnotations,
  buildManualBookmarks,
  LEGACY_MANUAL_SEED_KEYS,
  MANUAL_BOOK_FILE_NAME,
  MANUAL_BOOK_TITLE,
  MANUAL_RAWFILE_PATH,
  MANUAL_SEED_KEY
} from '../manual/ManualBook';
import { ReadingDaySeconds } from '../reader/ReadingActivity';

const SPLIT_INDEX_KEY: string = 'split_config_index_v1';
const SPLIT_OPTIONS_KEY: string = 'last_split_options_v1';
const LAST_CONVERSION_OPTIONS_KEY: string = 'last_conversion_options_v1';

export type ImportProgressCallback = (done: number, total: number, message: string) => void;
export type AppForegroundListener = (foreground: boolean) => void;

interface ImportBookItem {
  uri: string;
  fileName: string;
}

export function defaultReaderSettings(): ReaderSettings {
  return {
    fontSize: 19,
    lineHeight: 1.7,
    pageMargin: 22,
    fontFamily: '默认',
    textAlign: 'left',
    firstLineIndent: true,
    twoColumn: false,
    pageAnimation: 'slide',
    theme: 'paper',
    customBackground: '#F5EFE7',
    customTextColor: '#302722',
    txtChapterRegex: defaultTxtChapterRegex(),
    swipePageEnabled: true,
    swipePageSensitivity: 'high',
    idleTimeoutSeconds: 60,
    inlineImageMaxPx: 96,
    trimImageBorders: true,
    blankLineCleanupMode: 'keep',
    blankLineMaxConsecutive: 1
  };
}

function defaultBgmSettings(): BgmSettings {
  return {
    volume: 0.7,
    repeatMode: 'list',
    fade: false,
    pauseInBackground: true
  };
}

function defaultAppSettings(): AppSettings {
  return {
    reader: defaultReaderSettings(),
    // v1.4.0 default: folder-icon bookshelf. Existing users who explicitly
    // chose grid/list keep their saved view while upgrading.
    bookshelfView: 'folder',
    sortBy: 'recent',
    groupFilter: '',
    bgm: defaultBgmSettings()
  };
}

function defaultAppData(): AppData {
  return {
    schemaVersion: 2,
    books: [],
    folders: [],
    settings: defaultAppSettings(),
    bookmarks: [],
    annotations: [],
    dailyStats: [],
    bookStats: [],
    dailyBookStats: [],
    bgmTracks: []
  };
}

function addFolderName(folders: string[], value: string): void {
  const normalized = normalizeFolderName(value);
  if (normalized.length === 0 || folderNameExists(folders, normalized)) {
    return;
  }
  folders.push(normalized);
}

function normalizeReaderSettings(raw: ReaderSettings | undefined,
  fallback: ReaderSettings): ReaderSettings {
  if (raw === undefined || raw === null) {
    return fallback;
  }
  return {
    fontSize: typeof raw.fontSize === 'number' ? clamp(raw.fontSize, 12, 52) : fallback.fontSize,
    lineHeight: typeof raw.lineHeight === 'number' ? clamp(raw.lineHeight, 1.2, 2.6) : fallback.lineHeight,
    pageMargin: typeof raw.pageMargin === 'number' ? clamp(raw.pageMargin, 8, 56) : fallback.pageMargin,
    fontFamily: typeof raw.fontFamily === 'string' ? raw.fontFamily : fallback.fontFamily,
    textAlign: typeof raw.textAlign === 'string' ? raw.textAlign : fallback.textAlign,
    firstLineIndent: typeof raw.firstLineIndent === 'boolean' ? raw.firstLineIndent : fallback.firstLineIndent,
    twoColumn: typeof raw.twoColumn === 'boolean' ? raw.twoColumn : fallback.twoColumn,
    pageAnimation: typeof raw.pageAnimation === 'string' ? raw.pageAnimation : fallback.pageAnimation,
    theme: typeof raw.theme === 'string' ? raw.theme : fallback.theme,
    customBackground: typeof raw.customBackground === 'string' ? raw.customBackground : fallback.customBackground,
    customTextColor: typeof raw.customTextColor === 'string' ? raw.customTextColor : fallback.customTextColor,
    txtChapterRegex: typeof raw.txtChapterRegex === 'string' && raw.txtChapterRegex.trim().length > 0 ?
      raw.txtChapterRegex : fallback.txtChapterRegex,
    swipePageEnabled: typeof raw.swipePageEnabled === 'boolean' ?
      raw.swipePageEnabled : fallback.swipePageEnabled,
    swipePageSensitivity: raw.swipePageSensitivity === 'low' || raw.swipePageSensitivity === 'high' ||
      raw.swipePageSensitivity === 'normal' ? raw.swipePageSensitivity : fallback.swipePageSensitivity,
    idleTimeoutSeconds: typeof raw.idleTimeoutSeconds === 'number' && isFinite(raw.idleTimeoutSeconds) ?
      clamp(Math.round(raw.idleTimeoutSeconds), 0, 600) : fallback.idleTimeoutSeconds,
    inlineImageMaxPx: typeof raw.inlineImageMaxPx === 'number' && isFinite(raw.inlineImageMaxPx) ?
      clamp(Math.round(raw.inlineImageMaxPx), 0, 256) : fallback.inlineImageMaxPx,
    trimImageBorders: typeof raw.trimImageBorders === 'boolean' ?
      raw.trimImageBorders : fallback.trimImageBorders,
    blankLineCleanupMode: raw.blankLineCleanupMode === 'all' || raw.blankLineCleanupMode === 'limit' ?
      raw.blankLineCleanupMode : fallback.blankLineCleanupMode,
    blankLineMaxConsecutive: typeof raw.blankLineMaxConsecutive === 'number' &&
      isFinite(raw.blankLineMaxConsecutive) ?
      clamp(Math.round(raw.blankLineMaxConsecutive), 0, 50) : fallback.blankLineMaxConsecutive
  };
}

function normalizeBgmSettings(raw: BgmSettings | undefined, fallback: BgmSettings): BgmSettings {
  if (raw === undefined || raw === null) {
    return fallback;
  }
  const repeat = raw.repeatMode === 'sequence' || raw.repeatMode === 'single' ||
    raw.repeatMode === 'list' ? raw.repeatMode : fallback.repeatMode;
  return {
    volume: typeof raw.volume === 'number' && isFinite(raw.volume) ?
      clamp(raw.volume, 0, 1) : fallback.volume,
    repeatMode: repeat,
    fade: typeof raw.fade === 'boolean' ? raw.fade : fallback.fade,
    pauseInBackground: typeof raw.pauseInBackground === 'boolean' ?
      raw.pauseInBackground : fallback.pauseInBackground
  };
}

function normalizeSettings(raw: AppSettings | undefined, fallback: AppSettings): AppSettings {
  if (raw === undefined || raw === null) {
    return fallback;
  }
  let bookshelfView = fallback.bookshelfView;
  if (raw.bookshelfView === 'list' || raw.bookshelfView === 'grid' || raw.bookshelfView === 'folder') {
    bookshelfView = raw.bookshelfView;
  }
  return {
    reader: normalizeReaderSettings(raw.reader, fallback.reader),
    bookshelfView: bookshelfView,
    sortBy: typeof raw.sortBy === 'string' ? raw.sortBy : fallback.sortBy,
    groupFilter: typeof raw.groupFilter === 'string' ? raw.groupFilter : '',
    bgm: normalizeBgmSettings(raw.bgm,
      fallback.bgm !== undefined ? fallback.bgm : defaultBgmSettings())
  };
}

function normalizeAppData(raw: AppData): AppData {
  const base = defaultAppData();
  if (raw === undefined || raw === null) {
    return base;
  }
  const folders: string[] = [];
  if (Array.isArray(raw.folders)) {
    for (let i = 0; i < raw.folders.length; i++) {
      if (typeof raw.folders[i] === 'string') {
        addFolderName(folders, raw.folders[i]);
      }
    }
  }
  if (Array.isArray(raw.books)) {
    base.books = raw.books;
    for (let i = 0; i < base.books.length; i++) {
      const rawGroup = typeof base.books[i].group === 'string' ? base.books[i].group : '';
      const normalized = normalizeFolderName(rawGroup);
      base.books[i].group = normalized;
      addFolderName(folders, normalized);
    }
  }
  base.folders = folders;
  for (let i = 0; i < base.books.length; i++) {
    if (base.books[i].group.length > 0) {
      base.books[i].group = canonicalFolderName(base.folders, base.books[i].group);
    }
  }
  if (Array.isArray(raw.bookmarks)) {
    base.bookmarks = raw.bookmarks;
  }
  if (Array.isArray(raw.annotations)) {
    base.annotations = raw.annotations;
  }
  if (Array.isArray(raw.dailyStats)) {
    base.dailyStats = raw.dailyStats;
  }
  if (Array.isArray(raw.bookStats)) {
    base.bookStats = raw.bookStats;
  }
  if (Array.isArray(raw.dailyBookStats)) {
    base.dailyBookStats = raw.dailyBookStats;
  }
  if (Array.isArray(raw.bgmTracks)) {
    base.bgmTracks = raw.bgmTracks;
  }
  base.settings = normalizeSettings(raw.settings, base.settings);
  // One-time animation migration for bookshelves saved before the gesture
  // revision. The old default was 'none'; move those readers to translation.
  if ((typeof raw.schemaVersion !== 'number' || raw.schemaVersion < 2) &&
    base.settings.reader.pageAnimation === 'none') {
    base.settings.reader.pageAnimation = 'slide';
  }
  base.schemaVersion = 2;
  if (base.settings.groupFilter.length > 0 && base.settings.groupFilter !== UNFILED_FILTER &&
    !folderNameExists(base.folders, base.settings.groupFilter)) {
    base.settings.groupFilter = '';
  } else if (base.settings.groupFilter !== UNFILED_FILTER && base.settings.groupFilter.length > 0) {
    base.settings.groupFilter = canonicalFolderName(base.folders, base.settings.groupFilter);
  }
  return base;
}

function fileNameFromUri(uri: string): string {
  let text = uri;
  const query = text.indexOf('?');
  if (query >= 0) {
    text = text.substring(0, query);
  }
  try {
    text = decodeURIComponent(text);
  } catch (error) {
    // Keep raw URI text when it is not percent encoded.
  }
  return fileBaseName(text);
}

export class AppService {
  private static shared: AppService = new AppService();
  private context: common.UIAbilityContext | undefined = undefined;
  private prefs: preferences.Preferences | undefined = undefined;
  private data: AppData = defaultAppData();
  private ready: boolean = false;
  private splitConfigCache: Map<string, SplitConfig> = new Map<string, SplitConfig>();
  private splitIndex: string[] = [];
  private initWarning: string = '';
  private appForeground: boolean = true;
  private foregroundListeners: AppForegroundListener[] = [];
  private progressDirty: boolean = false;
  private progressPersistTimer: number = -1;
  private sessionBookId: string = '';
  private sessionSeconds: number = 0;
  private sessionWords: number = 0;

  static get(): AppService {
    return AppService.shared;
  }

  isReady(): boolean {
    return this.ready;
  }

  getInitWarning(): string {
    return this.initWarning;
  }

  getContext(): common.UIAbilityContext {
    if (this.context === undefined) {
      throw new AppError('APP_NOT_READY', '应用尚未初始化完成。');
    }
    return this.context;
  }

  filesDir(): string {
    return this.getContext().filesDir;
  }

  cacheDir(): string {
    return this.getContext().cacheDir;
  }

  booksDir(): string {
    return `${this.filesDir()}/books`;
  }

  coversDir(): string {
    return `${this.filesDir()}/covers`;
  }

  assetsDir(): string {
    return `${this.filesDir()}/assets`;
  }

  convertedDir(): string {
    return `${this.filesDir()}/converted`;
  }

  splitDir(): string {
    return `${this.filesDir()}/split`;
  }

  bookCacheDir(bookId: string): string {
    return `${this.cacheDir()}/books/${bookId}`;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.ready) {
      return;
    }
    this.context = context;
    EncodingCodec.get().initialize(context);
    try {
      this.prefs = await preferences.getPreferences(context, PREFS_NAME);
      const raw = this.prefs.getSync(APP_DATA_KEY, '');
      if (typeof raw === 'string' && raw.length > 0) {
        try {
          this.data = normalizeAppData(JSON.parse(raw) as AppData);
        } catch (error) {
          this.data = defaultAppData();
          this.initWarning = '本地数据无法解析，已使用默认设置。';
        }
      }
      const indexRaw = this.prefs.getSync(SPLIT_INDEX_KEY, '[]');
      if (typeof indexRaw === 'string') {
        try {
          const parsedIndex = JSON.parse(indexRaw) as string[];
          if (Array.isArray(parsedIndex)) {
            this.splitIndex = parsedIndex;
          }
        } catch (error) {
          this.splitIndex = [];
        }
      }
    } catch (error) {
      this.prefs = undefined;
      this.initWarning = '无法打开偏好存储，本次设置不会持久化。';
    }
    ensureDir(this.booksDir());
    ensureDir(this.coversDir());
    ensureDir(this.assetsDir());
    ensureDir(this.convertedDir());
    ensureDir(this.splitDir());
    ensureDir(`${this.cacheDir()}/books`);
    this.ready = true;
    await this.seedManualBook();
  }

  private async seedManualBook(): Promise<void> {
    if (this.prefs === undefined) {
      return;
    }
    let stagingPath = '';
    try {
      if (this.prefs.getSync(MANUAL_SEED_KEY, '') === '1') {
        return;
      }
      let legacySeeded = false;
      for (let i = 0; i < LEGACY_MANUAL_SEED_KEYS.length; i++) {
        if (this.prefs.getSync(LEGACY_MANUAL_SEED_KEYS[i], '') === '1') {
          legacySeeded = true;
          break;
        }
      }
      const bytes = this.getContext().resourceManager.getRawFileContentSync(MANUAL_RAWFILE_PATH);
      ensureDir(this.booksDir());
      stagingPath = `${this.booksDir()}/.incoming_manual_${Date.now()}.epub`;
      writeBytes(stagingPath, bytes);
      const hash = await hashFile(stagingPath);
      const contentBookId = `b${hash.substring(0, 20)}`;
      const registry = ParserRegistry.get();
      const format = registry.formatForFileName(MANUAL_BOOK_FILE_NAME);
      let book = this.getBook(contentBookId);
      if (book === undefined) {
        for (let i = 0; i < this.data.books.length; i++) {
          const candidate = this.data.books[i];
          if (candidate.originalUri === `bundle:${MANUAL_RAWFILE_PATH}` ||
            (candidate.originalFileName === MANUAL_BOOK_FILE_NAME && candidate.tags.indexOf('内置') >= 0)) {
            book = candidate;
            break;
          }
        }
      }
      // The v1.1.x seed flag survives upgrade. If there is no manual book any
      // more, the user deliberately deleted it: mark this seed done without
      // resurrecting the book. A fresh install never has this legacy flag.
      if (book === undefined && legacySeeded) {
        deleteFileIfExists(stagingPath);
        this.prefs.putSync(MANUAL_SEED_KEY, '1');
        await this.prefs.flush();
        return;
      }
      const bookId = book !== undefined ? book.id : contentBookId;
      let finalPath = '';
      let document: PlainDocument | undefined = undefined;
      if (book === undefined) {
        const finalDir = `${this.booksDir()}/${bookId}`;
        ensureDir(finalDir);
        finalPath = `${finalDir}/source.epub`;
        copyFileToSandbox(stagingPath, finalPath);
        deleteFileIfExists(stagingPath);
        const context = registry.buildContext(bookId, MANUAL_BOOK_TITLE, finalPath,
          this.bookCacheDir(bookId), '', EncodingName.AUTO, this.data.settings.reader.txtChapterRegex);
        document = await registry.loadDocument(context, format, true);
        const coverPath = await this.copyCoverToPersistent(bookId, document.metadata.coverPath);
        const now = Date.now();
        book = {
          id: bookId,
          title: document.metadata.title.trim().length > 0 ? document.metadata.title.trim() : MANUAL_BOOK_TITLE,
          author: document.metadata.author.trim().length > 0 ? document.metadata.author.trim() : 'みゃー姉电子书阅读器项目',
          format: document.metadata.format,
          sourcePath: finalPath,
          originalFileName: MANUAL_BOOK_FILE_NAME,
          originalUri: `bundle:${MANUAL_RAWFILE_PATH}`,
          fileSize: fileSize(finalPath),
          contentHash: hash,
          coverPath: coverPath,
          addedAt: now,
          updatedAt: now,
          lastOpenedAt: 0,
          progress: 0,
          lastChapter: 0,
          lastBlock: 0,
          group: '',
          tags: ['内置', '使用指南'],
          language: document.metadata.language,
          chapterCount: document.metadata.chapterCount,
          wordCount: document.metadata.wordCount,
          imageCount: document.metadata.imageCount,
          resourcesDir: ''
        };
        this.data.books.push(book);
      } else {
        // Refresh an older bundled manual in place. Keeping its bookId keeps
        // the user's own bookmarks/annotations/progress attached and avoids
        // showing two books called 《食用指北》 after an upgrade.
        finalPath = book.sourcePath.length > 0 ? book.sourcePath : `${this.booksDir()}/${book.id}/source.epub`;
        ensureDir(`${this.booksDir()}/${book.id}`);
        copyFileToSandbox(stagingPath, finalPath);
        deleteFileIfExists(stagingPath);
        removePathRecursive(this.bookCacheDir(book.id));
        registry.clearDocumentCache();
        const context = registry.buildContext(book.id, MANUAL_BOOK_TITLE, finalPath,
          this.bookCacheDir(book.id), '', EncodingName.AUTO, this.data.settings.reader.txtChapterRegex);
        document = await registry.loadDocument(context, format, true);
        const coverPath = await this.copyCoverToPersistent(book.id, document.metadata.coverPath);
        book.title = document.metadata.title.trim().length > 0 ? document.metadata.title.trim() : MANUAL_BOOK_TITLE;
        book.author = document.metadata.author.trim().length > 0 ? document.metadata.author.trim() :
          'みゃー姉电子书阅读器项目';
        book.format = document.metadata.format;
        book.sourcePath = finalPath;
        book.originalFileName = MANUAL_BOOK_FILE_NAME;
        book.originalUri = `bundle:${MANUAL_RAWFILE_PATH}`;
        book.fileSize = fileSize(finalPath);
        book.contentHash = hash;
        book.coverPath = coverPath;
        book.updatedAt = Date.now();
        book.language = document.metadata.language;
        book.chapterCount = document.metadata.chapterCount;
        book.wordCount = document.metadata.wordCount;
        book.imageCount = document.metadata.imageCount;
        if (book.tags.indexOf('内置') < 0) {
          book.tags.push('内置');
        }
      }
      if (document === undefined) {
        const context = registry.buildContext(bookId, MANUAL_BOOK_TITLE, finalPath,
          this.bookCacheDir(bookId), '', EncodingName.AUTO, this.data.settings.reader.txtChapterRegex);
        document = await registry.loadDocument(context, format, true);
      }
      const nowSeed = Date.now();
      const seedAnnotations = buildManualAnnotations(bookId, document, nowSeed);
      for (let i = 0; i < seedAnnotations.length; i++) {
        const id = seedAnnotations[i].id;
        let exists = false;
        for (let j = 0; j < this.data.annotations.length; j++) {
          if (this.data.annotations[j].id === id) {
            exists = true;
            const existing = this.data.annotations[j];
            existing.bookId = bookId;
            existing.chapterIndex = seedAnnotations[i].chapterIndex;
            existing.blockIndex = seedAnnotations[i].blockIndex;
            existing.startOffset = seedAnnotations[i].startOffset;
            existing.endOffset = seedAnnotations[i].endOffset;
            existing.selectedText = seedAnnotations[i].selectedText;
            existing.kind = seedAnnotations[i].kind;
            existing.note = seedAnnotations[i].note;
            if (existing.color === undefined || !isAnnotationColor(existing.color)) {
              existing.color = seedAnnotations[i].color;
            }
            break;
          }
        }
        if (!exists) {
          this.data.annotations.push(seedAnnotations[i]);
        }
      }
      const seedBookmarks = buildManualBookmarks(bookId, document, nowSeed);
      for (let i = 0; i < seedBookmarks.length; i++) {
        const id = seedBookmarks[i].id;
        let exists = false;
        for (let j = 0; j < this.data.bookmarks.length; j++) {
          if (this.data.bookmarks[j].id === id) {
            exists = true;
            this.data.bookmarks[j].bookId = bookId;
            this.data.bookmarks[j].chapterIndex = seedBookmarks[i].chapterIndex;
            this.data.bookmarks[j].blockIndex = seedBookmarks[i].blockIndex;
            this.data.bookmarks[j].chapterTitle = seedBookmarks[i].chapterTitle;
            this.data.bookmarks[j].excerpt = seedBookmarks[i].excerpt;
            break;
          }
        }
        if (!exists) {
          this.data.bookmarks.push(seedBookmarks[i]);
        }
      }
      await this.persist();
      this.prefs.putSync(MANUAL_SEED_KEY, '1');
      await this.prefs.flush();
    } catch (error) {
      if (stagingPath.length > 0) {
        deleteFileIfExists(stagingPath);
      }
      this.initWarning = `内置《食用指北》加载失败：${describeError(error as Object)}`;
    }
  }

  getData(): AppData {
    return this.data;
  }

  getBooks(): Book[] {
    return this.data.books.slice();
  }

  getFolders(): string[] {
    return this.data.folders.slice();
  }

  getBook(bookId: string): Book | undefined {
    for (let i = 0; i < this.data.books.length; i++) {
      if (this.data.books[i].id === bookId) {
        return this.data.books[i];
      }
    }
    return undefined;
  }

  getSettings(): AppSettings {
    return this.data.settings;
  }

  async persist(): Promise<void> {
    if (this.prefs === undefined) {
      return;
    }
    try {
      this.prefs.putSync(APP_DATA_KEY, JSON.stringify(this.data));
      await this.prefs.flush();
    } catch (error) {
      this.initWarning = '保存本地数据失败，请检查存储空间。';
    }
  }

  // Position persistence is coalesced: in-memory Book fields are updated
  // immediately by the Reader, while the JSON write happens after a short
  // delay. Backgrounding / leaving the page calls flushReadingProgress().
  private scheduleProgressPersist(): void {
    this.progressDirty = true;
    if (this.progressPersistTimer >= 0) {
      return;
    }
    this.progressPersistTimer = setTimeout(() => {
      this.progressPersistTimer = -1;
      if (this.progressDirty) {
        this.progressDirty = false;
        this.persist();
      }
    }, 650);
  }

  async flushReadingProgress(): Promise<void> {
    if (this.progressPersistTimer >= 0) {
      clearTimeout(this.progressPersistTimer);
      this.progressPersistTimer = -1;
    }
    if (this.progressDirty) {
      this.progressDirty = false;
      await this.persist();
    }
  }

  isAppForeground(): boolean {
    return this.appForeground;
  }

  addAppForegroundListener(listener: AppForegroundListener): void {
    if (this.foregroundListeners.indexOf(listener) < 0) {
      this.foregroundListeners.push(listener);
    }
  }

  removeAppForegroundListener(listener: AppForegroundListener): void {
    this.foregroundListeners = this.foregroundListeners.filter(
      (item: AppForegroundListener): boolean => item !== listener);
  }

  setAppForeground(foreground: boolean): void {
    if (this.appForeground === foreground) {
      return;
    }
    this.appForeground = foreground;
    if (!foreground) {
      this.flushReadingProgress();
    }
    const listeners = this.foregroundListeners.slice();
    for (let i = 0; i < listeners.length; i++) {
      try {
        listeners[i](foreground);
      } catch (error) {
        // A UI listener must never break ability lifecycle handling.
      }
    }
  }

  async saveSettings(settings: AppSettings): Promise<void> {
    this.data.settings = settings;
    await this.persist();
  }

  async saveReaderSettings(reader: ReaderSettings): Promise<void> {
    this.data.settings.reader = reader;
    await this.persist();
  }

  async setBookshelfView(view: string): Promise<void> {
    this.data.settings.bookshelfView = view === 'list' ? 'list' :
      (view === 'folder' ? 'folder' : 'grid');
    await this.persist();
  }

  async setSortBy(sortBy: string): Promise<void> {
    this.data.settings.sortBy = sortBy;
    await this.persist();
  }

  async setGroupFilter(group: string): Promise<void> {
    let next = '';
    if (group === UNFILED_FILTER) {
      next = UNFILED_FILTER;
    } else if (group.length > 0) {
      const normalized = normalizeFolderName(group);
      for (let i = 0; i < this.data.folders.length; i++) {
        if (this.data.folders[i].toLowerCase() === normalized.toLowerCase()) {
          next = this.data.folders[i];
          break;
        }
      }
    }
    this.data.settings.groupFilter = next;
    await this.persist();
  }

  async createFolder(name: string): Promise<string> {
    const normalized = normalizeFolderName(name);
    if (normalized.length === 0) {
      throw new AppError('FOLDER_NAME_EMPTY', '请输入文件夹名称。');
    }
    if (folderNameExists(this.data.folders, normalized)) {
      throw new AppError('FOLDER_NAME_DUPLICATE', '已存在同名文件夹。');
    }
    this.data.folders.push(normalized);
    await this.persist();
    return normalized;
  }

  async renameFolder(oldName: string, newName: string): Promise<void> {
    const oldActual = normalizeFolderName(oldName);
    const next = normalizeFolderName(newName);
    if (next.length === 0) {
      throw new AppError('FOLDER_NAME_EMPTY', '请输入文件夹名称。');
    }
    let index = -1;
    for (let i = 0; i < this.data.folders.length; i++) {
      if (this.data.folders[i] === oldActual) {
        index = i;
        break;
      }
    }
    if (index < 0) {
      throw new AppError('FOLDER_NOT_FOUND', '找不到要重命名的文件夹。');
    }
    if (oldActual === next) {
      return;
    }
    for (let i = 0; i < this.data.folders.length; i++) {
      if (i !== index && this.data.folders[i].toLowerCase() === next.toLowerCase()) {
        throw new AppError('FOLDER_NAME_DUPLICATE', '已存在同名文件夹。');
      }
    }
    this.data.folders[index] = next;
    const now = Date.now();
    for (let i = 0; i < this.data.books.length; i++) {
      if (this.data.books[i].group === oldActual) {
        this.data.books[i].group = next;
        this.data.books[i].updatedAt = now;
      }
    }
    if (this.data.settings.groupFilter === oldActual) {
      this.data.settings.groupFilter = next;
    }
    await this.persist();
  }

  async deleteFolder(name: string): Promise<void> {
    const target = normalizeFolderName(name);
    let index = -1;
    for (let i = 0; i < this.data.folders.length; i++) {
      if (this.data.folders[i] === target) {
        index = i;
        break;
      }
    }
    if (index < 0) {
      throw new AppError('FOLDER_NOT_FOUND', '找不到要删除的文件夹。');
    }
    const actual = this.data.folders[index];
    this.data.folders.splice(index, 1);
    const now = Date.now();
    for (let i = 0; i < this.data.books.length; i++) {
      if (this.data.books[i].group === actual) {
        this.data.books[i].group = '';
        this.data.books[i].updatedAt = now;
      }
    }
    if (this.data.settings.groupFilter === actual) {
      this.data.settings.groupFilter = '';
    }
    await this.persist();
  }

  async moveBooksToFolder(bookIds: string[], folderName: string): Promise<number> {
    let target = '';
    if (folderName.length > 0) {
      const normalized = normalizeFolderName(folderName);
      for (let i = 0; i < this.data.folders.length; i++) {
        if (this.data.folders[i].toLowerCase() === normalized.toLowerCase()) {
          target = this.data.folders[i];
          break;
        }
      }
      if (target.length === 0) {
        throw new AppError('FOLDER_NOT_FOUND', '目标文件夹不存在，请先新建文件夹。');
      }
    }
    let changed = 0;
    const now = Date.now();
    for (let i = 0; i < bookIds.length; i++) {
      const book = this.getBook(bookIds[i]);
      if (book !== undefined && book.group !== target) {
        book.group = target;
        book.updatedAt = now;
        changed++;
      }
    }
    if (changed > 0) {
      await this.persist();
    }
    return changed;
  }

  getBookmarks(bookId: string): Bookmark[] {
    const result: Bookmark[] = [];
    for (let i = 0; i < this.data.bookmarks.length; i++) {
      if (this.data.bookmarks[i].bookId === bookId) {
        result.push(this.data.bookmarks[i]);
      }
    }
    result.sort((a: Bookmark, b: Bookmark): number => b.createdAt - a.createdAt);
    return result;
  }

  async addBookmark(bookmark: Bookmark): Promise<void> {
    this.data.bookmarks.push(bookmark);
    await this.persist();
  }

  async removeBookmark(bookmarkId: string): Promise<void> {
    this.data.bookmarks = this.data.bookmarks.filter((item: Bookmark): boolean => item.id !== bookmarkId);
    await this.persist();
  }

  getAnnotations(bookId: string): Annotation[] {
    const result: Annotation[] = [];
    for (let i = 0; i < this.data.annotations.length; i++) {
      if (this.data.annotations[i].bookId === bookId) {
        result.push(this.data.annotations[i]);
      }
    }
    result.sort((a: Annotation, b: Annotation): number => a.chapterIndex - b.chapterIndex ||
      a.blockIndex - b.blockIndex || a.startOffset - b.startOffset);
    return result;
  }

  async addAnnotation(annotation: Annotation): Promise<void> {
    this.data.annotations.push(annotation);
    await this.persist();
  }

  async removeAnnotation(annotationId: string): Promise<void> {
    this.data.annotations = this.data.annotations.filter(
      (item: Annotation): boolean => item.id !== annotationId);
    await this.persist();
  }

  async updateAnnotationColor(annotationId: string, color: string): Promise<void> {
    const normalized = isAnnotationColor(color) ? color.toUpperCase() : '#A96068';
    for (let i = 0; i < this.data.annotations.length; i++) {
      if (this.data.annotations[i].id === annotationId) {
        this.data.annotations[i].color = normalized;
        await this.persist();
        return;
      }
    }
  }

  async touchBook(bookId: string): Promise<void> {
    const book = this.getBook(bookId);
    if (book !== undefined) {
      book.lastOpenedAt = Date.now();
      await this.persist();
    }
  }

  saveReadingPosition(bookId: string, chapterIndex: number, blockIndex: number,
    percent: number, charOffset: number, blockCharOffset: number, totalCharCount: number): boolean {
    const book = this.getBook(bookId);
    if (book === undefined) {
      return false;
    }
    book.lastChapter = Math.max(0, Math.floor(chapterIndex));
    book.lastBlock = Math.max(0, Math.floor(blockIndex));
    book.progress = clamp(percent, 0, 1);
    if (isFinite(charOffset) && charOffset >= 0) {
      book.lastCharOffset = Math.floor(charOffset);
    }
    if (isFinite(blockCharOffset) && blockCharOffset >= 0) {
      book.lastBlockCharOffset = Math.floor(blockCharOffset);
    }
    if (isFinite(totalCharCount) && totalCharCount >= 0) {
      book.totalCharCount = Math.floor(totalCharCount);
    }
    book.lastOpenedAt = Date.now();
    this.scheduleProgressPersist();
    return true;
  }

  // Legacy callers that only know block-level position still compile and
  // keep the old fields updated. Character fields are left untouched unless
  // the new saveReadingPosition API supplied them.
  async saveProgress(bookId: string, chapterIndex: number, blockIndex: number,
    percent: number): Promise<void> {
    this.saveReadingPosition(bookId, chapterIndex, blockIndex, percent, -1, -1, -1);
  }

  beginReadingSession(bookId: string): void {
    this.sessionBookId = bookId;
    this.sessionSeconds = 0;
    this.sessionWords = 0;
  }

  async updateBookMeta(bookId: string, group: string, tags: string[]): Promise<void> {
    const book = this.getBook(bookId);
    if (book === undefined) {
      return;
    }
    const normalized = normalizeFolderName(group);
    let actualFolder = '';
    if (normalized.length > 0) {
      actualFolder = normalized;
      for (let i = 0; i < this.data.folders.length; i++) {
        if (this.data.folders[i].toLowerCase() === normalized.toLowerCase()) {
          actualFolder = this.data.folders[i];
          break;
        }
      }
      addFolderName(this.data.folders, actualFolder);
    }
    book.group = actualFolder;
    book.tags = tags.map((tag: string): string => tag.trim()).filter(
      (tag: string): boolean => tag.length > 0);
    book.updatedAt = Date.now();
    await this.persist();
  }

  async exportBookToDevice(bookId: string): Promise<string> {
    const book = this.getBook(bookId);
    if (book === undefined) {
      throw new AppError('BOOK_NOT_FOUND', '找不到要导出的书籍。');
    }
    if (!pathExists(book.sourcePath)) {
      throw new AppError('BOOK_SOURCE_MISSING', '找不到原书文件，无法导出。');
    }
    const ext = fileExtension(book.sourcePath).toLowerCase();
    const title = stripExtension(book.title.trim().length > 0 ? book.title : 'book');
    const safeBase = safeFileName(title, 'book', 88);
    const suggestedName = ext.length > 0 ? `${safeBase}.${ext}` : safeBase;
    return saveExistingFileWithPicker(this.getContext(), book.sourcePath, suggestedName);
  }

  private getOrCreateDailyStat(date: string): DailyStat {
    for (let i = 0; i < this.data.dailyStats.length; i++) {
      if (this.data.dailyStats[i].date === date) {
        return this.data.dailyStats[i];
      }
    }
    const created: DailyStat = { date: date, seconds: 0, pages: 0, words: 0 };
    this.data.dailyStats.push(created);
    return created;
  }

  private getOrCreateBookStat(bookId: string): BookStat {
    for (let i = 0; i < this.data.bookStats.length; i++) {
      if (this.data.bookStats[i].bookId === bookId) {
        return this.data.bookStats[i];
      }
    }
    const created: BookStat = { bookId: bookId, seconds: 0, pages: 0, words: 0, lastReadAt: 0 };
    this.data.bookStats.push(created);
    return created;
  }

  private getOrCreateDailyBookStat(date: string, bookId: string): DailyBookStat {
    for (let i = 0; i < this.data.dailyBookStats.length; i++) {
      const row = this.data.dailyBookStats[i];
      if (row.date === date && row.bookId === bookId) {
        return row;
      }
    }
    const book = this.getBook(bookId);
    const created: DailyBookStat = {
      date: date,
      bookId: bookId,
      seconds: 0,
      pages: 0,
      words: 0,
      progress: book !== undefined ? book.progress : 0,
      updatedAt: Date.now()
    };
    this.data.dailyBookStats.push(created);
    return created;
  }

  // Records effective time already split by local day by ReadingActivityTracker.
  // pagesDelta/wordsDelta belong to `eventDate` (defaults to today). Legacy
  // dailyStats/bookStats are mirrored alongside the per-book day buckets used
  // by speed metrics and stacked charts.
  async recordReadingActivity(bookId: string, byDay: ReadingDaySeconds[], pagesDelta: number,
    wordsDelta: number, progressPercent: number = -1, eventDate: string = ''): Promise<void> {
    const safePages = Math.max(0, Math.round(pagesDelta));
    const safeWords = Math.max(0, Math.round(wordsDelta));
    const now = Date.now();
    const today = eventDate.length > 0 ? eventDate : dateKey(now);
    let totalSeconds = 0;
    for (let i = 0; i < byDay.length; i++) {
      const seconds = Math.max(0, Math.floor(byDay[i].seconds));
      if (seconds <= 0) {
        continue;
      }
      totalSeconds += seconds;
      const daily = this.getOrCreateDailyStat(byDay[i].date);
      daily.seconds += seconds;
      const dailyBook = this.getOrCreateDailyBookStat(byDay[i].date, bookId);
      dailyBook.seconds += seconds;
      dailyBook.updatedAt = now;
    }
    if (totalSeconds === 0 && safePages === 0 && safeWords === 0) {
      return;
    }
    if (safePages > 0 || safeWords > 0) {
      const todayDaily = this.getOrCreateDailyStat(today);
      todayDaily.pages += safePages;
      todayDaily.words += safeWords;
      const todayBook = this.getOrCreateDailyBookStat(today, bookId);
      todayBook.pages += safePages;
      todayBook.words += safeWords;
      todayBook.updatedAt = now;
    }
    const bookStat = this.getOrCreateBookStat(bookId);
    bookStat.seconds += totalSeconds;
    bookStat.pages += safePages;
    bookStat.words += safeWords;
    bookStat.lastReadAt = now;
    if (this.sessionBookId !== bookId) {
      this.sessionBookId = bookId;
      this.sessionSeconds = 0;
      this.sessionWords = 0;
    }
    this.sessionSeconds += totalSeconds;
    this.sessionWords += safeWords;
    bookStat.lastSessionSeconds = this.sessionSeconds;
    bookStat.lastSessionWords = this.sessionWords;
    bookStat.lastSessionAt = now;
    const book = this.getBook(bookId);
    const progress = progressPercent >= 0 ? clamp(progressPercent, 0, 1) :
      (book !== undefined ? book.progress : 0);
    if (totalSeconds > 0 || safePages > 0 || safeWords > 0) {
      const todayBook = this.getOrCreateDailyBookStat(today, bookId);
      todayBook.progress = progress;
      todayBook.updatedAt = now;
    }
    for (let i = 0; i < byDay.length; i++) {
      if (byDay[i].date !== today && byDay[i].seconds > 0) {
        const dayBook = this.getOrCreateDailyBookStat(byDay[i].date, bookId);
        dayBook.progress = progress;
      }
    }
    await this.persist();
  }

  async recordReading(bookId: string, seconds: number, pages: number, words: number): Promise<void> {
    const safeSeconds = Math.max(0, Math.round(seconds));
    await this.recordReadingActivity(bookId,
      [{ date: dateKey(Date.now()), seconds: safeSeconds }], pages, words);
  }

  getStatsSummary(): ReadingStatsSummary {
    return summarizeStats(this.data);
  }

  async deleteBooks(bookIds: string[]): Promise<void> {
    for (let i = 0; i < bookIds.length; i++) {
      const id = bookIds[i];
      removePathRecursive(`${this.booksDir()}/${id}`);
      removePathRecursive(`${this.cacheDir()}/books/${id}`);
      removePathRecursive(`${this.assetsDir()}/${id}`);
      const covers = listFilesRecursive(this.coversDir());
      for (let c = 0; c < covers.length; c++) {
        if (fileBaseName(covers[c]).startsWith(`${id}.`)) {
          deleteFileIfExists(covers[c]);
        }
      }
      this.data.books = this.data.books.filter((book: Book): boolean => book.id !== id);
      this.data.bookmarks = this.data.bookmarks.filter((item: Bookmark): boolean => item.bookId !== id);
      this.data.annotations = this.data.annotations.filter(
        (item: Annotation): boolean => item.bookId !== id);
      this.data.bookStats = this.data.bookStats.filter((item: BookStat): boolean => item.bookId !== id);
      this.data.dailyBookStats = this.data.dailyBookStats.filter(
        (item: DailyBookStat): boolean => item.bookId !== id);
      if (this.sessionBookId === id) {
        this.sessionBookId = '';
        this.sessionSeconds = 0;
        this.sessionWords = 0;
      }
      this.splitConfigCache.delete(id);
      this.splitIndex = this.splitIndex.filter((value: string): boolean => value !== id);
      if (this.prefs !== undefined) {
        try {
          await this.prefs.delete(SPLIT_CONFIG_PREFIX + id);
        } catch (error) {
          // Missing split key is not an error.
        }
      }
    }
    if (this.prefs !== undefined) {
      try {
        this.prefs.putSync(SPLIT_INDEX_KEY, JSON.stringify(this.splitIndex));
        await this.prefs.flush();
      } catch (error) {
        // The main data persistence below remains authoritative.
      }
    }
    ParserRegistry.get().clearDocumentCache();
    await this.persist();
  }

  async clearCache(): Promise<number> {
    const target = `${this.cacheDir()}/books`;
    const removed = directorySizeAndCount(target)[0];
    removePathRecursive(target);
    ensureDir(target);
    ParserRegistry.get().clearDocumentCache();
    return removed;
  }

  makeParserContext(book: Book, sourceEncoding: EncodingName = EncodingName.AUTO,
    cancel?: CancelToken): ParserContext {
    return ParserRegistry.get().buildContext(book.id, stripExtension(book.originalFileName), book.sourcePath,
      this.bookCacheDir(book.id), book.resourcesDir, sourceEncoding,
      this.data.settings.reader.txtChapterRegex, cancel);
  }

  async getDocument(book: Book, sourceEncoding: EncodingName = EncodingName.AUTO,
    cancel?: CancelToken, useCache: boolean = true): Promise<PlainDocument> {
    const context = this.makeParserContext(book, sourceEncoding, cancel);
    return ParserRegistry.get().loadDocument(context, book.format, useCache);
  }

  async copyCoverToPersistent(bookId: string, sourcePath: string): Promise<string> {
    if (sourcePath.length === 0 || !pathExists(sourcePath)) {
      return '';
    }
    ensureDir(this.coversDir());
    const ext = fileExtension(sourcePath).length > 0 ? fileExtension(sourcePath) : 'jpg';
    const destination = `${this.coversDir()}/${bookId}.${ext}`;
    try {
      copyFileToSandbox(sourcePath, destination);
      return destination;
    } catch (error) {
      return '';
    }
  }

  private async copyStagedResources(bookId: string, stagedPaths: string[]): Promise<string> {
    if (stagedPaths.length === 0) {
      return '';
    }
    const targetDir = `${this.assetsDir()}/${bookId}`;
    ensureDir(targetDir);
    for (let i = 0; i < stagedPaths.length; i++) {
      const name = fileBaseName(stagedPaths[i]);
      copyFileToSandbox(stagedPaths[i], `${targetDir}/${name}`);
    }
    return targetDir;
  }

  async pickAndImportBooks(onProgress?: ImportProgressCallback): Promise<ImportResult> {
    const uris = await pickDocuments(this.getContext(), IMPORT_BATCH_LIMIT);
    if (uris.length === 0) {
      return { added: [], duplicates: [], failures: [], cancelled: true };
    }
    return this.importUris(uris, onProgress);
  }

  async importUris(uris: string[], onProgress?: ImportProgressCallback): Promise<ImportResult> {
    const result: ImportResult = { added: [], duplicates: [], failures: [], cancelled: false };
    const total = uris.length;
    const stamp = Date.now();
    const stagingDir = `${this.assetsDir()}/.staging_${stamp}`;
    const stagedResources: string[] = [];
    const bookItems: ImportBookItem[] = [];
    for (let i = 0; i < uris.length; i++) {
      if (onProgress !== undefined) {
        onProgress(i, total, `准备 ${i + 1}/${total}`);
      }
      const name = fileNameFromUri(uris[i]);
      const ext = fileExtension(name);
      if (IMAGE_EXTENSIONS.indexOf(ext) >= 0) {
        try {
          ensureDir(stagingDir);
          const staged = `${stagingDir}/${safeFileName(name, `image_${i}`, 100)}`;
          copyUriToSandbox(uris[i], staged);
          stagedResources.push(staged);
        } catch (error) {
          result.failures.push({ fileName: name, message: `附属图片复制失败：${describeError(error as Object)}` });
        }
        continue;
      }
      if (BOOK_EXTENSIONS.indexOf(ext) >= 0) {
        bookItems.push({ uri: uris[i], fileName: name });
      } else {
        result.failures.push({ fileName: name, message: '格式不支持：不是可导入的电子书或图片附件。' });
      }
    }
    if (bookItems.length === 0) {
      if (stagedResources.length > 0) {
        result.failures.push({ fileName: '', message: '仅选择了图片附件，未选择电子书文件。' });
      }
      removePathRecursive(stagingDir);
      return result;
    }
    const registry = ParserRegistry.get();
    for (let i = 0; i < bookItems.length; i++) {
      const item = bookItems[i];
      if (onProgress !== undefined) {
        onProgress(i, bookItems.length, `导入 ${item.fileName}`);
      }
      const ext = fileExtension(item.fileName);
      const tempPath = `${this.booksDir()}/.incoming_${stamp}_${i}.${ext}`;
      let finalDir = '';
      let bookId = '';
      let stage = '复制到应用沙箱';
      try {
        ensureDir(this.booksDir());
        copyUriToSandbox(item.uri, tempPath);
        stage = '计算文件哈希';
        const hash = await hashFile(tempPath);
        bookId = `b${hash.substring(0, 20)}`;
        let duplicate = false;
        for (let b = 0; b < this.data.books.length; b++) {
          if (this.data.books[b].contentHash === hash || this.data.books[b].id === bookId) {
            duplicate = true;
            break;
          }
        }
        if (duplicate) {
          result.duplicates.push({ fileName: item.fileName, message: '检测到重复文件，已跳过。' });
          deleteFileIfExists(tempPath);
          continue;
        }
        finalDir = `${this.booksDir()}/${bookId}`;
        stage = '保存书籍副本';
        ensureDir(finalDir);
        const finalPath = `${finalDir}/source.${ext.length > 0 ? ext : 'bin'}`;
        copyFileToSandbox(tempPath, finalPath);
        deleteFileIfExists(tempPath);
        stage = '保存附属图片';
        const resourcesDir = await this.copyStagedResources(bookId, stagedResources);
        const format = registry.formatForFileName(item.fileName);
        stage = '解析书籍内容';
        const context = ParserRegistry.get().buildContext(bookId, stripExtension(item.fileName),
          finalPath, this.bookCacheDir(bookId), resourcesDir, EncodingName.AUTO,
          this.data.settings.reader.txtChapterRegex);
        const document = await registry.loadDocument(context, format, true);
        stage = '保存封面';
        const coverPath = await this.copyCoverToPersistent(bookId, document.metadata.coverPath);
        const now = Date.now();
        const book: Book = {
          id: bookId,
          title: document.metadata.title.trim().length > 0 ? document.metadata.title.trim() :
            stripExtension(item.fileName),
          author: document.metadata.author,
          format: document.metadata.format,
          sourcePath: finalPath,
          originalFileName: item.fileName,
          originalUri: item.uri,
          fileSize: fileSize(finalPath),
          contentHash: hash,
          coverPath: coverPath,
          addedAt: now,
          updatedAt: now,
          lastOpenedAt: 0,
          progress: 0,
          lastChapter: 0,
          lastBlock: 0,
          group: '',
          tags: [],
          language: document.metadata.language,
          chapterCount: document.metadata.chapterCount,
          wordCount: document.metadata.wordCount,
          imageCount: document.metadata.imageCount,
          resourcesDir: resourcesDir
        };
        this.data.books.push(book);
        result.added.push(book);
        stage = '保存书架记录';
        await this.persist();
      } catch (error) {
        deleteFileIfExists(tempPath);
        if (finalDir.length > 0) {
          removePathRecursive(finalDir);
        }
        if (bookId.length > 0) {
          removePathRecursive(this.bookCacheDir(bookId));
          removePathRecursive(`${this.assetsDir()}/${bookId}`);
        }
        result.failures.push({ fileName: item.fileName, message: `${stage}失败：${describeError(error as Object)}` });
      }
      await yieldToUi();
    }
    removePathRecursive(stagingDir);
    if (onProgress !== undefined) {
      onProgress(bookItems.length, bookItems.length, '导入完成');
    }
    return result;
  }

  async getSplitConfig(bookId: string): Promise<SplitConfig | undefined> {
    const cached = this.splitConfigCache.get(bookId);
    if (cached !== undefined) {
      return SplitNodeManager.normalized(cached);
    }
    if (this.prefs === undefined) {
      return undefined;
    }
    const raw = this.prefs.getSync(SPLIT_CONFIG_PREFIX + bookId, '');
    if (typeof raw !== 'string' || raw.length === 0) {
      return undefined;
    }
    try {
      const config = JSON.parse(raw) as SplitConfig;
      if (config === undefined || !Array.isArray(config.nodes)) {
        return undefined;
      }
      const copy = SplitNodeManager.normalized(config);
      this.splitConfigCache.set(bookId, copy);
      return SplitNodeManager.normalized(copy);
    } catch (error) {
      return undefined;
    }
  }

  async saveSplitConfig(config: SplitConfig): Promise<void> {
    const copy = SplitNodeManager.normalized(config);
    this.splitConfigCache.set(copy.bookId, copy);
    if (this.splitIndex.indexOf(copy.bookId) < 0) {
      this.splitIndex.push(copy.bookId);
    }
    if (this.prefs !== undefined) {
      this.prefs.putSync(SPLIT_CONFIG_PREFIX + copy.bookId, JSON.stringify(copy));
      this.prefs.putSync(SPLIT_INDEX_KEY, JSON.stringify(this.splitIndex));
      await this.prefs.flush();
    }
  }

  async getSplitOptions(): Promise<SplitOptions> {
    if (this.prefs === undefined) {
      return defaultSplitOptions();
    }
    const raw = this.prefs.getSync(SPLIT_OPTIONS_KEY, '');
    if (typeof raw !== 'string' || raw.length === 0) {
      return defaultSplitOptions();
    }
    try {
      return JSON.parse(raw) as SplitOptions;
    } catch (error) {
      return defaultSplitOptions();
    }
  }

  async saveSplitOptions(options: SplitOptions): Promise<void> {
    if (this.prefs === undefined) {
      return;
    }
    this.prefs.putSync(SPLIT_OPTIONS_KEY, JSON.stringify(cloneSplitOptions(options)));
    await this.prefs.flush();
  }

  async getLastConversionOptions(): Promise<ConversionOptions> {
    if (this.prefs === undefined) {
      return defaultConversionOptions();
    }
    const raw = this.prefs.getSync(LAST_CONVERSION_OPTIONS_KEY, '');
    if (typeof raw !== 'string' || raw.length === 0) {
      return defaultConversionOptions();
    }
    try {
      return JSON.parse(raw) as ConversionOptions;
    } catch (error) {
      return defaultConversionOptions();
    }
  }

  async saveLastConversionOptions(options: ConversionOptions): Promise<void> {
    if (this.prefs === undefined) {
      return;
    }
    this.prefs.putSync(LAST_CONVERSION_OPTIONS_KEY, JSON.stringify(options));
    await this.prefs.flush();
  }

  async allSplitConfigs(): Promise<SplitConfig[]> {
    const result: SplitConfig[] = [];
    for (let i = 0; i < this.splitIndex.length; i++) {
      const config = await this.getSplitConfig(this.splitIndex[i]);
      if (config !== undefined) {
        result.push(config);
      }
    }
    return result;
  }

  async generateAutoSplitConfig(book: Book, document: PlainDocument): Promise<SplitConfig> {
    const model = buildSplitDocumentModel(document, book.id);
    const config: SplitConfig = {
      bookId: book.id,
      nodes: SplitNodeGenerator.generateChapterNodes(document, model),
      updatedAt: Date.now()
    };
    await this.saveSplitConfig(config);
    return SplitNodeManager.normalized(config);
  }

  async splitBook(bookId: string, options: SplitOptions, cancel?: CancelToken,
    onProgress?: (done: number, total: number, label: string) => void): Promise<SplitReport> {
    const book = this.getBook(bookId);
    if (book === undefined) {
      throw new AppError('BOOK_NOT_FOUND', '找不到要拆分的书籍。');
    }
    if (book.format === BookFormat.CBZ) {
      throw new SplitUnsupportedError('图片漫画不支持文本拆分（图片内容不支持转 TXT）。');
    }
    if (book.format === BookFormat.PDF) {
      throw new SplitUnsupportedError('PDF 未实现/需系统能力，无法拆分。');
    }
    if (book.format === BookFormat.CBR || book.format === BookFormat.DJVU) {
      throw new SplitUnsupportedError('不支持 CBR/DJVU 文本拆分。');
    }
    const document = await this.getDocument(book, options.sourceEncoding, cancel, false);
    const model = buildSplitDocumentModel(document, book.id);
    let config = await this.getSplitConfig(book.id);
    if (config === undefined) {
      config = await this.generateAutoSplitConfig(book, document);
    }
    config = SplitNodeManager.refreshOffsets(config, model);
    await this.saveSplitConfig(config);
    const outputDir = `${this.splitDir()}/${book.id}/${Date.now()}`;
    return SplitExecutor.execute(document, model, config, options, outputDir, cancel, onProgress);
  }

  async exportUserData(bookIds: string[] = []): Promise<string> {
    const configs = await this.allSplitConfigs();
    const exportData = buildUserDataExport(this.data, configs, bookIds);
    const text = JSON.stringify(exportData, null, 2);
    const encoded = EncodingCodec.get().encode(text, EncodingName.UTF8, false, UnencodablePolicy.REPLACE);
    const name = `myane-reader-backup-${dateKey(Date.now())}.json`;
    return saveBytesWithPicker(this.getContext(), name, encoded.bytes);
  }

  async importUserData(): Promise<string> {
    const uris = await pickDocuments(this.getContext(), 1);
    if (uris.length === 0) {
      return '';
    }
    const bytes = readBytes(uris[0], MAX_TEXT_FILE_BYTES);
    let parsed: UserDataExport;
    try {
      const text = EncodingCodec.get().decodeWithInfo(bytes, EncodingName.AUTO).text;
      parsed = JSON.parse(text) as UserDataExport;
    } catch (error) {
      throw new AppError('BACKUP_INVALID', '备份文件不是有效的 JSON。');
    }
    if (!isUserDataExport(parsed)) {
      throw new AppError('BACKUP_INVALID', '备份文件格式或版本不受支持。');
    }
    if (Array.isArray(parsed.folders)) {
      for (let i = 0; i < parsed.folders.length; i++) {
        if (typeof parsed.folders[i] === 'string') {
          addFolderName(this.data.folders, parsed.folders[i]);
        }
      }
    }
    if (Array.isArray(parsed.books)) {
      for (let i = 0; i < parsed.books.length; i++) {
        const ref = parsed.books[i];
        const book = this.getBook(ref.id);
        if (book !== undefined && typeof ref.group === 'string') {
          const normalized = normalizeFolderName(ref.group);
          let actual = '';
          for (let f = 0; f < this.data.folders.length; f++) {
            if (this.data.folders[f].toLowerCase() === normalized.toLowerCase()) {
              actual = this.data.folders[f];
              break;
            }
          }
          if (actual.length === 0 && normalized.length > 0) {
            addFolderName(this.data.folders, normalized);
            actual = normalized;
          }
          book.group = actual;
          book.updatedAt = Date.now();
        }
      }
    }
    this.data.settings = normalizeSettings(parsed.settings, this.data.settings);
    if (this.data.settings.groupFilter.length > 0 && this.data.settings.groupFilter !== UNFILED_FILTER &&
      !folderNameExists(this.data.folders, this.data.settings.groupFilter)) {
      this.data.settings.groupFilter = '';
    }
    if (Array.isArray(parsed.progress)) {
      for (let i = 0; i < parsed.progress.length; i++) {
        const progress = parsed.progress[i];
        const book = this.getBook(progress.bookId);
        if (book !== undefined) {
          book.lastChapter = Math.max(0, progress.chapterIndex);
          book.lastBlock = Math.max(0, progress.blockIndex);
          book.progress = clamp(progress.percent, 0, 1);
          book.lastOpenedAt = Math.max(book.lastOpenedAt, progress.updatedAt);
          if (progress.charOffset !== undefined && isFinite(progress.charOffset) &&
            progress.charOffset >= 0) {
            book.lastCharOffset = Math.floor(progress.charOffset);
          }
          if (progress.blockCharOffset !== undefined && isFinite(progress.blockCharOffset) &&
            progress.blockCharOffset >= 0) {
            book.lastBlockCharOffset = Math.floor(progress.blockCharOffset);
          }
          if (progress.totalCharCount !== undefined && isFinite(progress.totalCharCount) &&
            progress.totalCharCount >= 0) {
            book.totalCharCount = Math.floor(progress.totalCharCount);
          }
        }
      }
    }
    if (Array.isArray(parsed.bookmarks)) {
      for (let i = 0; i < parsed.bookmarks.length; i++) {
        this.data.bookmarks = this.data.bookmarks.filter(
          (item: Bookmark): boolean => item.id !== parsed.bookmarks[i].id);
        this.data.bookmarks.push(parsed.bookmarks[i]);
      }
    }
    if (Array.isArray(parsed.annotations)) {
      for (let i = 0; i < parsed.annotations.length; i++) {
        this.data.annotations = this.data.annotations.filter(
          (item: Annotation): boolean => item.id !== parsed.annotations[i].id);
        this.data.annotations.push(parsed.annotations[i]);
      }
    }
    if (Array.isArray(parsed.dailyStats)) {
      for (let i = 0; i < parsed.dailyStats.length; i++) {
        const incoming = parsed.dailyStats[i];
        let existing: DailyStat | undefined = undefined;
        for (let d = 0; d < this.data.dailyStats.length; d++) {
          if (this.data.dailyStats[d].date === incoming.date) {
            existing = this.data.dailyStats[d];
            break;
          }
        }
        if (existing === undefined) {
          this.data.dailyStats.push(incoming);
        } else {
          existing.seconds = Math.max(existing.seconds, incoming.seconds);
          existing.pages = Math.max(existing.pages, incoming.pages);
          existing.words = Math.max(existing.words, incoming.words);
        }
      }
    }
    if (Array.isArray(parsed.bookStats)) {
      for (let i = 0; i < parsed.bookStats.length; i++) {
        const incoming = parsed.bookStats[i];
        let existing: BookStat | undefined = undefined;
        for (let b = 0; b < this.data.bookStats.length; b++) {
          if (this.data.bookStats[b].bookId === incoming.bookId) {
            existing = this.data.bookStats[b];
            break;
          }
        }
        if (existing === undefined) {
          this.data.bookStats.push(incoming);
        } else {
          existing.seconds = Math.max(existing.seconds, incoming.seconds);
          existing.pages = Math.max(existing.pages, incoming.pages);
          existing.words = Math.max(existing.words, incoming.words);
          existing.lastReadAt = Math.max(existing.lastReadAt, incoming.lastReadAt);
          if (incoming.lastSessionSeconds !== undefined) {
            const previous = existing.lastSessionSeconds !== undefined ? existing.lastSessionSeconds : 0;
            existing.lastSessionSeconds = Math.max(previous, incoming.lastSessionSeconds);
          }
          if (incoming.lastSessionWords !== undefined) {
            const previous = existing.lastSessionWords !== undefined ? existing.lastSessionWords : 0;
            existing.lastSessionWords = Math.max(previous, incoming.lastSessionWords);
          }
          if (incoming.lastSessionAt !== undefined) {
            const previous = existing.lastSessionAt !== undefined ? existing.lastSessionAt : 0;
            existing.lastSessionAt = Math.max(previous, incoming.lastSessionAt);
          }
        }
      }
    }
    if (Array.isArray(parsed.dailyBookStats)) {
      for (let i = 0; i < parsed.dailyBookStats.length; i++) {
        const incoming = parsed.dailyBookStats[i];
        if (incoming === undefined || incoming === null) {
          continue;
        }
        let existing: DailyBookStat | undefined = undefined;
        for (let d = 0; d < this.data.dailyBookStats.length; d++) {
          const row = this.data.dailyBookStats[d];
          if (row.date === incoming.date && row.bookId === incoming.bookId) {
            existing = row;
            break;
          }
        }
        if (existing === undefined) {
          this.data.dailyBookStats.push(incoming);
        } else {
          existing.seconds = Math.max(existing.seconds, incoming.seconds);
          existing.pages = Math.max(existing.pages, incoming.pages);
          existing.words = Math.max(existing.words, incoming.words);
          existing.progress = Math.max(existing.progress, incoming.progress);
          existing.updatedAt = Math.max(existing.updatedAt, incoming.updatedAt);
        }
      }
    }
    if (Array.isArray(parsed.splitConfigs)) {
      for (let i = 0; i < parsed.splitConfigs.length; i++) {
        if (parsed.splitConfigs[i] !== undefined && Array.isArray(parsed.splitConfigs[i].nodes)) {
          await this.saveSplitConfig(parsed.splitConfigs[i]);
        }
      }
    }
    await this.persist();
    return `已导入备份：${parsed.books !== undefined ? parsed.books.length : 0} 本书的引用、` +
      `${parsed.bookmarks !== undefined ? parsed.bookmarks.length : 0} 个书签、` +
      `${parsed.annotations !== undefined ? parsed.annotations.length : 0} 条批注。`;
  }
}
