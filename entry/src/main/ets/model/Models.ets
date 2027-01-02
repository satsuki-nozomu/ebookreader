// Core, serializable data models shared by parsers, persistence and UI.
// All fields are plain JSON-friendly values so preferences and export/import
// can use JSON.stringify/JSON.parse without custom codecs.

export enum BookFormat {
  EPUB = 'epub',
  TXT = 'txt',
  HTML = 'html',
  MARKDOWN = 'markdown',
  FB2 = 'fb2',
  FBZ = 'fbz',
  CBZ = 'cbz',
  MOBI = 'mobi',
  AZW3 = 'azw3',
  RTF = 'rtf',
  DOCX = 'docx',
  ODT = 'odt',
  PDF = 'pdf',
  CBR = 'cbr',
  DJVU = 'djvu',
  UNKNOWN = 'unknown'
}

export enum BlockKind {
  HEADING = 'heading',
  PARAGRAPH = 'paragraph',
  QUOTE = 'quote',
  CODE = 'code',
  LIST = 'list',
  IMAGE = 'image',
  NOTE = 'note',
  SEPARATOR = 'separator'
}

export enum InlineKind {
  TEXT = 'text',
  LINK = 'link',
  NOTE = 'note',
  // Image embedded in a text run, or a temporary standalone image marker.
  IMAGE = 'image'
}

export enum DiagnosticLevel {
  INFO = 'info',
  WARNING = 'warning',
  ERROR = 'error'
}

export class CancelToken {
  private cancelled: boolean = false;
  private reasonText: string = '';

  cancel(reason: string = '用户取消'): void {
    this.cancelled = true;
    this.reasonText = reason;
  }

  isCancelled(): boolean {
    return this.cancelled;
  }

  reason(): string {
    return this.reasonText;
  }

  throwIfCancelled(): void {
    if (this.cancelled) {
      throw new Error(this.reasonText.length > 0 ? this.reasonText : '用户取消');
    }
  }
}

export interface InlineSpan {
  kind: InlineKind;
  text: string;
  href: string;
  noteId: string;
  noteCandidate: boolean;
  targetChapter: number;
  targetBlock: number;
  // Optional furigana/ruby reading displayed in small text above `text`.
  // Not part of the document's selectable plain text.
  ruby?: string;
  // Also used by a linked footnote icon. Its one-character text fallback
  // occupies the same UTF-16 slot as the rendered ImageSpan.
  imageId?: string;
  imageAlt?: string;
  imageWidthEm?: number;
  imageHeightEm?: number;
  imageAlign?: string;
}

export interface PlainBlock {
  kind: BlockKind;
  level: number;
  spans: InlineSpan[];
  imageId: string;
  alt: string;
  anchorIds: string[];
}

export interface PlainChapter {
  index: number;
  title: string;
  level: number;
  blocks: PlainBlock[];
}

export interface TocItem {
  id: string;
  title: string;
  level: number;
  chapterIndex: number;
  blockIndex: number;
  children: TocItem[];
}

export interface NoteItem {
  id: string;
  title: string;
  source: string;
  body: string;
  citation: string;
  chapterIndex: number;
  blockIndex: number;
}

export interface ImageAsset {
  id: string;
  fileName: string;
  originalHref: string;
  path: string;
  mimeType: string;
  alt: string;
  width: number;
  height: number;
}

export interface Diagnostic {
  level: DiagnosticLevel;
  code: string;
  message: string;
}

export interface BookMetadata {
  format: BookFormat;
  title: string;
  author: string;
  language: string;
  description: string;
  publisher: string;
  identifier: string;
  coverPath: string;
  chapterCount: number;
  wordCount: number;
  imageCount: number;
}

export interface PlainDocument {
  metadata: BookMetadata;
  chapters: PlainChapter[];
  toc: TocItem[];
  notes: NoteItem[];
  images: ImageAsset[];
  diagnostics: Diagnostic[];
}

export interface ProbeResult {
  format: BookFormat;
  supported: boolean;
  drm: boolean;
  encrypted: boolean;
  damaged: boolean;
  fileSize: number;
  reason: string;
}

export interface ResolvedLink {
  ok: boolean;
  href: string;
  chapterIndex: number;
  blockIndex: number;
  noteId: string;
  error: string;
}

export interface Book {
  id: string;
  title: string;
  author: string;
  format: BookFormat;
  sourcePath: string;
  originalFileName: string;
  originalUri: string;
  fileSize: number;
  contentHash: string;
  coverPath: string;
  addedAt: number;
  updatedAt: number;
  lastOpenedAt: number;
  progress: number;
  lastChapter: number;
  lastBlock: number;
  // New character-based reading position. Optional so v1.3.0 data and old
  // backups remain valid; the legacy chapter/block/progress fields above are
  // still written as a compatibility mirror.
  lastCharOffset?: number;
  // Raw UTF-16 offset within plainBlockText(lastBlock) for the exact anchor.
  lastBlockCharOffset?: number;
  totalCharCount?: number;
  group: string;
  tags: string[];
  language: string;
  chapterCount: number;
  wordCount: number;
  imageCount: number;
  resourcesDir: string;
}

export interface ReadingProgress {
  bookId: string;
  chapterIndex: number;
  blockIndex: number;
  percent: number;
  updatedAt: number;
  charOffset?: number;
  blockCharOffset?: number;
  totalCharCount?: number;
}

export interface Bookmark {
  id: string;
  bookId: string;
  chapterIndex: number;
  blockIndex: number;
  chapterTitle: string;
  excerpt: string;
  createdAt: number;
}

export enum AnnotationKind {
  HIGHLIGHT = 'highlight',
  UNDERLINE = 'underline',
  NOTE = 'note'
}

export interface Annotation {
  id: string;
  bookId: string;
  chapterIndex: number;
  blockIndex: number;
  startOffset: number;
  endOffset: number;
  selectedText: string;
  kind: AnnotationKind;
  note: string;
  // Optional #RRGGBB highlight/underline color. Older data without it falls
  // back to the original brand color.
  color?: string;
  createdAt: number;
}

export interface ReaderSettings {
  fontSize: number;
  lineHeight: number;
  pageMargin: number;
  fontFamily: string;
  textAlign: string;
  firstLineIndent: boolean;
  twoColumn: boolean;
  pageAnimation: string;
  theme: string;
  customBackground: string;
  customTextColor: string;
  txtChapterRegex: string;
  // Swipe paging and idle-aware reading-time tracking.
  swipePageEnabled: boolean;
  // 'low' | 'normal' | 'high'
  swipePageSensitivity: string;
  // 0 disables idle auto-pause; otherwise the number of seconds without a
  // real interaction after which reading time stops accumulating.
  idleTimeoutSeconds: number;
  // Images whose longer side is at most this many raw pixels are rendered
  // inside the text flow instead of as a full-width block.
  inlineImageMaxPx: number;
  trimImageBorders: boolean;
  // 'keep' | 'all' | 'limit' (limit uses blankLineMaxConsecutive)
  blankLineCleanupMode: string;
  blankLineMaxConsecutive: number;
}

export interface BgmSettings {
  volume: number;
  // 'sequence' | 'list' | 'single'
  repeatMode: string;
  fade: boolean;
  pauseInBackground: boolean;
}

export interface AppSettings {
  reader: ReaderSettings;
  bookshelfView: string;
  sortBy: string;
  groupFilter: string;
  bgm?: BgmSettings;
}

export interface DailyStat {
  date: string;
  seconds: number;
  pages: number;
  words: number;
}

export interface BookStat {
  bookId: string;
  seconds: number;
  pages: number;
  words: number;
  lastReadAt: number;
  lastSessionSeconds?: number;
  lastSessionWords?: number;
  lastSessionAt?: number;
}

// Per-day per-book bucket. This is the shared source for reading-speed
// metrics and the stacked book charts. Legacy DailyStat/BookStat stay in use
// for compatibility and existing summary screens.
export interface DailyBookStat {
  date: string;
  bookId: string;
  seconds: number;
  pages: number;
  words: number;
  progress: number;
  updatedAt: number;
}

export interface BgmTrack {
  id: string;
  title: string;
  fileName: string;
  path: string;
  extension: string;
  addedAt: number;
}

export interface AppData {
  schemaVersion: number;
  books: Book[];
  folders: string[];
  settings: AppSettings;
  bookmarks: Bookmark[];
  annotations: Annotation[];
  dailyStats: DailyStat[];
  bookStats: BookStat[];
  dailyBookStats: DailyBookStat[];
  bgmTracks: BgmTrack[];
}

export interface SearchResult {
  chapterIndex: number;
  blockIndex: number;
  chapterTitle: string;
  excerpt: string;
  matchStart: number;
  matchLength: number;
}

export interface ImportFailure {
  fileName: string;
  message: string;
}

export interface ImportResult {
  added: Book[];
  duplicates: ImportFailure[];
  failures: ImportFailure[];
  cancelled: boolean;
}

export interface PagedBlock {
  blockIndex: number;
  block: PlainBlock;
}

// Character-addressable page layout. charStart/charEnd are raw UTF-16 offsets
// in plainBlockText(block) and always cover exactly one contiguous slice of
// the original block. One original block may appear as several fragments.
export interface PageFragment {
  blockIndex: number;
  block: PlainBlock;
  charStart: number;
  charEnd: number;
  continuesBefore: boolean;
  continuesAfter: boolean;
}

export interface CharRange {
  start: number;
  end: number;
}

export interface ReadingPage {
  // One entry per rendered column. In single-column mode columns.length is 1;
  // in two-column mode it is 2 (a trailing empty column is allowed).
  columns: PageFragment[][];
  // Absolute countable-character range covered by this page, used for
  // progress, restore-after-reflow and chart bookkeeping.
  charRange: CharRange;
}

export interface ThemePalette {
  name: string;
  background: string;
  surface: string;
  text: string;
  secondaryText: string;
  accent: string;
  divider: string;
}
