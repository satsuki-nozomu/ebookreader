import { router, promptAction, window } from '@kit.ArkUI';
import { AppService, AppForegroundListener, defaultReaderSettings } from '../services/AppService';
import {
  Annotation,
  AnnotationKind,
  BlockKind,
  Book,
  BookFormat,
  Bookmark,
  CancelToken,
  ImageAsset,
  InlineKind,
  InlineSpan,
  NoteItem,
  PageFragment,
  PagedBlock,
  PlainBlock,
  PlainChapter,
  PlainDocument,
  ReadingPage,
  ReaderSettings,
  SearchResult,
  ThemePalette,
  TocItem
} from '../model/Models';
import {
  ConversionRouteParams,
  ReaderRouteParams,
  SearchRouteParams,
  SplitRouteParams
} from '../model/RouteParams';
import { describeError } from '../common/Errors';
import {
  clamp,
  cloneReaderSettings,
  fontFamilyValue,
  formatBytes,
  newId,
  pageAnimationLabel,
  paletteForTheme,
  safeFileName,
  snippet,
  textAlignLabel,
  textAlignValue
} from '../common/Util';
import { plainBlockText } from '../parser/DocumentBuilder';
import { formatDisplayName } from '../parser/ParserRegistry';
import { EncodingName } from '../encoding/EncodingTypes';
import {
  ANNOTATION_COLOR_OPTIONS,
  AnnotationColorOption,
  annotationBackground,
  annotationColor,
  isAnnotationColor
} from '../common/AnnotationStyle';
import {
  saveExistingFileWithPicker,
  uriForPath
} from '../services/FileService';
import { saveImageToAlbum, shareImageWithSystem } from '../services/ImageOutputService';
import { SearchService } from '../services/SearchService';
import { copyTextToClipboard } from '../services/ClipboardService';
import { TocPanel } from '../components/TocPanel';
import { BookmarkPanel } from '../components/BookmarkPanel';
import { AnnotationPanel } from '../components/AnnotationPanel';
import { NotePopup } from '../components/NotePopup';
import { ReaderSettingsPanel } from '../components/ReaderSettingsPanel';
import { ImageActionSheet } from '../components/ImageActionSheet';
import { ImageViewer } from '../components/ImageViewer';
import { BgmPanel } from '../components/BgmPanel';
import { BgmService } from '../services/BgmService';
import {
  findPageIndexForCharOffset,
  paginateChapterFragments,
  sliceFragmentBlock
} from '../reader/ReaderPagination';
import {
  absoluteOffsetForBlock,
  buildReadingCharIndex,
  locationAtAbsolute,
  progressPercentForRange,
  ReadingCharIndex,
  textOffsetAtBlockCharOffset
} from '../reader/ReadingPosition';
import {
  ReadingActivityDelta,
  ReadingActivityTracker
} from '../reader/ReadingActivity';
import { hydrateImageDimensions } from '../parser/ResourceHelper';
import {
  chooseImageLayout,
  ImageDisplayMode,
  ImageRenderLayout
} from '../reader/ImageLayoutRule';

const PAGE_SLIDE_DURATION_MS: number = 200;
const SWIPE_AXIS_DEBOUNCE: number = 1.35;
const SYSTEM_EDGE_GUARD_VP: number = 18;
const READING_TAP_DEBOUNCE_MS: number = 180;
const TAP_TOUCH_SLOP_VP: number = 8;
const TAP_MOVE_GRACE_MS: number = 220;

interface ReaderReturnPosition {
  chapterIndex: number;
  charOffset: number;
}

interface ReaderPagedBlock extends PagedBlock {
  // block is the sliced display block; sourceBlock keeps the original block for
  // annotations (which always use original block offsets).
  sourceBlock: PlainBlock;
  charStart: number;
  charEnd: number;
  continuesBefore: boolean;
  continuesAfter: boolean;
}

interface RenderSpanPiece {
  text: string;
  kind: InlineKind;
  highlight: boolean;
  underline: boolean;
  highlightColor: string;
  underlineColor: string;
  source: InlineSpan;
}

interface RubyToken {
  text: string;
  ruby: string;
  kind: InlineKind;
  space: boolean;
  source: InlineSpan;
}

@Entry
@Component
struct Reader {
  @State bookId: string = '';
  @State title: string = '';
  @State loading: boolean = true;
  @State loadingMessage: string = '正在打开书籍…';
  @State errorText: string = '';
  @State chapterIndex: number = 0;
  @State pageIndex: number = 0;
  @State pages: ReadingPage[] = [];
  @State visibleBlocks: ReaderPagedBlock[] = [];
  @State settings: ReaderSettings = defaultReaderSettings();
  @State tocItems: TocItem[] = [];
  @State bookmarks: Bookmark[] = [];
  @State annotations: Annotation[] = [];
  @State notes: NoteItem[] = [];
  @State images: ImageAsset[] = [];
  @State panelMode: string = '';
  @State progressPercent: number = 0;
  @State barsVisible: boolean = true;
  @State viewWidth: number = 360;
  @State viewHeight: number = 520;
  @State pageOpacity: number = 1;
  @State pageOffsetX: number = 0;
  @State pageRenderKey: number = 0;
  @State returnActive: boolean = false;
  @State returnLabel: string = '';
  @State notePopupVisible: boolean = false;
  @State notePopupNotes: NoteItem[] = [];
  @State notePopupIndex: number = 0;
  @State noteAnchorY: number = 0;
  @State noteFromIcon: boolean = false;
  @State readerHeight: number = 520;
  private readerWindowTop: number = 0;
  @State imageSheetVisible: boolean = false;
  @State selectedImageName: string = '';
  @State selectedImageHref: string = '';
  @State selectedImagePath: string = '';
  @State selectedImageAlt: string = '';
  @State viewerVisible: boolean = false;
  @State viewerPath: string = '';
  @State viewerName: string = '';
  @State bgmPanelVisible: boolean = false;
  @State searchQuery: string = '';
  @State searchResults: SearchResult[] = [];
  @State searching: boolean = false;
  @State searched: boolean = false;
  @State searchError: string = '';
  @State annotationEditorVisible: boolean = false;
  @State annKind: AnnotationKind = AnnotationKind.HIGHLIGHT;
  @State annColor: string = '#A96068';
  @State annSelectedText: string = '';
  @State annNote: string = '';
  @State annBlockIndex: number = -1;
  @State annSourceText: string = '';
  @State annStart: number = 0;
  @State annEnd: number = 0;
  @State selBlockIndex: number = -1;
  @State selStart: number = 0;
  @State selEnd: number = 0;
  private document: PlainDocument | undefined = undefined;
  private timerId: number = -1;
  private charIndex: ReadingCharIndex | undefined = undefined;
  private activityTracker: ReadingActivityTracker = new ReadingActivityTracker(60);
  private pageShown: boolean = false;
  private appForegroundListener: AppForegroundListener | undefined = undefined;
  private pendingPages: number = 0;
  private pendingWords: number = 0;
  private maxReadCharOffset: number = -1;
  // Stable, layout-independent anchor for reflow. It is updated only by
  // intentional navigation, never by the page index chosen by a rebuild.
  // Repeated onAreaChange callbacks during rotation therefore cannot drift
  // backwards page by page.
  private layoutAnchor: number = -1;
  private returnPosition: ReaderReturnPosition | undefined = undefined;
  private searchToken: CancelToken | undefined = undefined;
  private annotationChapter: number = -1;
  private loadToken: CancelToken | undefined = undefined;
  private pageScroller: Scroller = new Scroller();
  private imageActionBusy: boolean = false;
  private lastInteractiveTapAt: number = 0;
  private lastBarsToggleAt: number = 0;
  private lastPageTurnAt: number = 0;
  private lastReadingTapAt: number = 0;
  private swipeStartX: number = -1;
  private panAxis: string = '';
  private touchDownX: number = -1;
  private touchDownY: number = -1;
  private lastTouchMoveAt: number = 0;

  aboutToAppear(): void {
    this.registerForegroundListener();
    this.initialize();
  }

  aboutToDisappear(): void {
    this.pageShown = false;
    this.pauseReadingActivity();
    this.unregisterForegroundListener();
    this.persistProgress();
    AppService.get().flushReadingProgress();
    BgmService.get().pauseForPageLeave().catch((error: Error) => {
      // 音频服务不可用时不影响退出阅读器。
    });
    this.restoreShelfSystemBars();
    if (this.searchToken !== undefined) {
      this.searchToken.cancel('离开阅读器');
    }
    if (this.loadToken !== undefined) {
      this.loadToken.cancel('离开阅读器');
    }
  }

  onPageShow(): void {
    this.pageShown = true;
    if (this.document !== undefined) {
      const anchor = this.layoutAnchor >= 0 ? this.layoutAnchor : this.currentCharOffset();
      this.reloadAuxState();
      const app = AppService.get();
      const next = cloneReaderSettings(app.getSettings().reader);
      this.settings = next;
      this.activityTracker.setIdleThresholdSeconds(next.idleTimeoutSeconds);
      if (this.charIndex !== undefined) {
        this.rebuildPagesAtChar(anchor, false, false);
        this.restoreReadCursorAfterReflow();
        this.persistProgress();
      }
    }
    this.resumeReadingActivity();
    this.applyReaderSystemBars();
    BgmService.get().handleAppForeground(AppService.get().isAppForeground()).catch((error: Error) => {
    });
    BgmService.get().resumeAfterPageReturn().catch((error: Error) => {
    });
  }

  onPageHide(): void {
    this.pageShown = false;
    this.pauseReadingActivity();
    this.persistProgress();
    AppService.get().flushReadingProgress();
    BgmService.get().pauseForPageLeave().catch((error: Error) => {
    });
    this.restoreShelfSystemBars();
  }

  private registerForegroundListener(): void {
    if (this.appForegroundListener !== undefined) {
      return;
    }
    const listener: AppForegroundListener = (foreground: boolean): void => {
      this.onAppForegroundChanged(foreground);
    };
    this.appForegroundListener = listener;
    AppService.get().addAppForegroundListener(listener);
  }

  private unregisterForegroundListener(): void {
    if (this.appForegroundListener !== undefined) {
      AppService.get().removeAppForegroundListener(this.appForegroundListener);
      this.appForegroundListener = undefined;
    }
  }

  private onAppForegroundChanged(foreground: boolean): void {
    BgmService.get().handleAppForeground(foreground).catch((error: Error) => {
    });
    if (this.document === undefined || !this.pageShown) {
      return;
    }
    const now = Date.now();
    const delta = this.activityTracker.setForeground(foreground, now);
    this.consumeActivityDelta(delta);
    if (foreground) {
      if (this.timerId < 0) {
        this.startTimer();
      }
    } else {
      this.stopTimer();
      this.persistProgress();
      AppService.get().flushReadingProgress();
    }
  }

  private reloadAuxState(): void {
    const app = AppService.get();
    this.bookmarks = app.getBookmarks(this.bookId);
    this.annotations = app.getAnnotations(this.bookId);
    this.settings = cloneReaderSettings(app.getSettings().reader);
    this.applyReaderSystemBars();
  }

  private currentBook(): Book | undefined {
    return AppService.get().getBook(this.bookId);
  }

  private colors(): ThemePalette {
    return paletteForTheme(this.settings.theme, this.settings.customBackground, this.settings.customTextColor);
  }

  private isDarkBackground(hex: string): boolean {
    const value = hex.trim();
    if (value.length !== 7 || value.charAt(0) !== '#') {
      return false;
    }
    const red = parseInt(value.substring(1, 3), 16);
    const green = parseInt(value.substring(3, 5), 16);
    const blue = parseInt(value.substring(5, 7), 16);
    if (isNaN(red) || isNaN(green) || isNaN(blue)) {
      return false;
    }
    return (0.299 * red + 0.587 * green + 0.114 * blue) < 128;
  }

  private setSystemBarColors(background: string, darkBackground: boolean): void {
    const props: window.SystemBarProperties = {
      statusBarColor: background,
      navigationBarColor: background,
      statusBarContentColor: darkBackground ? '#FFFFFF' : '#302722',
      navigationBarContentColor: darkBackground ? '#FFFFFF' : '#302722'
    };
    window.getLastWindow(AppService.get().getContext()).then((win: window.Window) => {
      try {
        win.setWindowBackgroundColor(background);
      } catch (error) {
        // The page background still fills the content if this is unsupported.
      }
      win.setWindowSystemBarProperties(props).catch((error: Error) => {
        // Keep the page usable even on devices that reject bar color changes.
      });
    }).catch((error: Error) => {
    });
  }

  private applyReaderSystemBars(): void {
    const background = this.colors().background;
    this.setSystemBarColors(background, this.isDarkBackground(background));
  }

  private restoreShelfSystemBars(): void {
    this.setSystemBarColors('#F7F0E9', false);
  }

  private isComic(): boolean {
    const book = this.currentBook();
    return book !== undefined && book.format === BookFormat.CBZ;
  }

  private async initialize(): Promise<void> {
    this.loading = true;
    this.barsVisible = true;
    this.selBlockIndex = -1;
    this.errorText = '';
    this.loadingMessage = '正在读取书籍信息…';
    this.stopTimer();
    this.clearReturnState();
    if (this.loadToken !== undefined) {
      this.loadToken.cancel('开始新的加载');
    }
    const token = new CancelToken();
    this.loadToken = token;
    try {
      const params = router.getParams() as ReaderRouteParams;
      if (params === undefined || params === null || params.bookId === undefined) {
        this.errorText = '缺少书籍参数，无法打开阅读器。';
        return;
      }
      const app = AppService.get();
      const book = app.getBook(params.bookId);
      if (book === undefined) {
        this.errorText = '找不到这本书，它可能已被删除。';
        return;
      }
      this.bookId = book.id;
      this.title = book.title;
      this.settings = cloneReaderSettings(app.getSettings().reader);
      this.applyReaderSystemBars();
      this.bookmarks = app.getBookmarks(book.id);
      this.annotations = app.getAnnotations(book.id);
      this.loadingMessage = `正在解析 ${formatDisplayName(book.format)} 内容…`;
      const document = await app.getDocument(book, EncodingName.AUTO, token);
      if (token.isCancelled()) {
        throw new Error('加载已取消');
      }
      this.document = document;
      this.tocItems = document.toc;
      this.notes = document.notes;
      this.images = document.images;
      hydrateImageDimensions(this.images);
      this.charIndex = buildReadingCharIndex(document);
      let startChapter = book.lastChapter;
      let startBlock = book.lastBlock;
      let anchorChar = -1;
      if (params.chapterIndex !== undefined) {
        startChapter = params.chapterIndex;
      }
      if (params.blockIndex !== undefined) {
        startBlock = params.blockIndex;
      }
      const hasExplicitPosition = params.chapterIndex !== undefined || params.blockIndex !== undefined;
      if (!hasExplicitPosition && book.lastCharOffset !== undefined &&
        isFinite(book.lastCharOffset) && book.lastCharOffset >= 0) {
        anchorChar = clamp(Math.floor(book.lastCharOffset), 0, this.charIndex.totalCharCount);
        this.chapterIndex = locationAtAbsolute(this.charIndex, anchorChar).chapterIndex;
      } else {
        this.chapterIndex = clamp(startChapter, 0, Math.max(0, document.chapters.length - 1));
        const chapter = document.chapters[this.chapterIndex];
        if (chapter !== undefined && chapter.blocks.length > 0) {
          const block = clamp(startBlock, 0, chapter.blocks.length - 1);
          anchorChar = absoluteOffsetForBlock(this.charIndex, this.chapterIndex, block);
        }
      }
      this.pendingPages = 0;
      this.pendingWords = 0;
      this.layoutAnchor = anchorChar >= 0 ? anchorChar : 0;
      this.rebuildPagesAtChar(this.layoutAnchor, false, false);
      this.maxReadCharOffset = this.currentReadStart();
      this.beginReadingAtCurrentPage();
      await app.touchBook(book.id);
      app.beginReadingSession(book.id);
      this.pageShown = true;
      this.resumeReadingActivity();
      BgmService.get().handleAppForeground(AppService.get().isAppForeground()).catch((error: Error) => {
      });
      BgmService.get().resumeAfterPageReturn().catch((error: Error) => {
      });
      this.updateProgressState();
    } catch (error) {
      if (token.isCancelled()) {
        this.errorText = '加载已取消，可点击“重试”。';
      } else {
        this.errorText = describeError(error as Object);
      }
    } finally {
      if (this.loadToken === token) {
        this.loadToken = undefined;
      }
      this.loading = false;
    }
  }

  private cancelLoading(): void {
    if (this.loadToken !== undefined) {
      this.loadToken.cancel('用户取消加载');
      promptAction.showToast({ message: '正在取消加载…' });
    }
  }

  private startTimer(): void {
    this.stopTimer();
    this.timerId = setInterval(() => {
      this.tickReading();
    }, 1000);
  }

  private stopTimer(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private tickReading(): void {
    if (this.document === undefined || this.bookId.length === 0) {
      return;
    }
    this.activityTracker.setIdleThresholdSeconds(this.settings.idleTimeoutSeconds);
    const delta = this.activityTracker.tick(Date.now());
    this.consumeActivityDelta(delta);
  }

  private consumeActivityDelta(delta: ReadingActivityDelta): void {
    if (this.bookId.length === 0) {
      return;
    }
    if (delta.seconds <= 0 && this.pendingPages === 0 && this.pendingWords === 0) {
      return;
    }
    const pages = this.pendingPages;
    const words = this.pendingWords;
    this.pendingPages = 0;
    this.pendingWords = 0;
    AppService.get().recordReadingActivity(this.bookId, delta.byDay, pages, words,
      this.progressPercent).catch((error: Error) => {
      // The next tick will retry pending deltas? Seconds already consumed; keep
      // this failure non-fatal so reading continues even if persistence fails.
    });
  }

  private noteUserInteraction(): void {
    const delta = this.activityTracker.markInteraction(Date.now());
    this.consumeActivityDelta(delta);
  }

  private resumeReadingActivity(): void {
    if (this.document === undefined || this.bookId.length === 0) {
      return;
    }
    const now = Date.now();
    this.activityTracker.setIdleThresholdSeconds(this.settings.idleTimeoutSeconds);
    this.activityTracker.setPageVisible(true, now);
    this.activityTracker.setForeground(AppService.get().isAppForeground(), now);
    if (AppService.get().isAppForeground()) {
      if (this.timerId < 0) {
        this.startTimer();
      }
    } else {
      this.stopTimer();
    }
  }

  private pauseReadingActivity(): void {
    if (this.document === undefined) {
      this.stopTimer();
      return;
    }
    const delta = this.activityTracker.setPageVisible(false, Date.now());
    this.consumeActivityDelta(delta);
    this.stopTimer();
  }

  private flushForNavigation(): void {
    if (this.document !== undefined) {
      const delta = this.activityTracker.pause(Date.now());
      this.consumeActivityDelta(delta);
    }
    this.persistProgress();
    AppService.get().flushReadingProgress();
  }

  private chapterAt(index: number): PlainChapter | undefined {
    if (this.document === undefined || index < 0 || index >= this.document.chapters.length) {
      return undefined;
    }
    return this.document.chapters[index];
  }

  private chapterCount(): number {
    return this.document !== undefined ? this.document.chapters.length : 0;
  }

  private currentChapterTitle(): string {
    const chapter = this.chapterAt(this.chapterIndex);
    return chapter !== undefined ? chapter.title : '';
  }

  private currentFormatLabel(): string {
    const book = this.currentBook();
    return book !== undefined ? formatDisplayName(book.format) : 'TXT';
  }

  private currentReadingPage(): ReadingPage | undefined {
    if (this.pageIndex >= 0 && this.pageIndex < this.pages.length) {
      return this.pages[this.pageIndex];
    }
    return undefined;
  }

  private toReaderBlock(fragment: PageFragment): ReaderPagedBlock {
    return {
      blockIndex: fragment.blockIndex,
      block: sliceFragmentBlock(fragment.block, fragment.charStart, fragment.charEnd),
      sourceBlock: fragment.block,
      charStart: fragment.charStart,
      charEnd: fragment.charEnd,
      continuesBefore: fragment.continuesBefore,
      continuesAfter: fragment.continuesAfter
    };
  }

  private currentPage(): ReaderPagedBlock[] {
    // This dedicated @State array is assigned whenever pageIndex changes, so
    // the rendered blocks are guaranteed to be a fresh reactive value on every
    // page turn (independent of any helper-method dependency tracking).
    return this.visibleBlocks;
  }

  private syncVisibleBlocks(): void {
    const page = this.currentReadingPage();
    if (page === undefined) {
      this.visibleBlocks = [];
      return;
    }
    const blocks: ReaderPagedBlock[] = [];
    for (let c = 0; c < page.columns.length; c++) {
      const column = page.columns[c];
      for (let i = 0; i < column.length; i++) {
        blocks.push(this.toReaderBlock(column[i]));
      }
    }
    this.visibleBlocks = blocks;
  }

  private currentFirstBlockIndex(): number {
    const page = this.currentPage();
    return page.length > 0 ? page[0].blockIndex : 0;
  }

  private currentCharOffset(): number {
    const page = this.currentReadingPage();
    return page !== undefined ? page.charRange.start : 0;
  }

  private currentReadStart(): number {
    return this.currentCharOffset();
  }

  private blocksCharStart(): number {
    const page = this.currentPage();
    return page.length > 0 ? page[0].charStart : 0;
  }

  private computeProgress(): number {
    const page = this.currentReadingPage();
    if (this.charIndex !== undefined && page !== undefined) {
      return progressPercentForRange(this.charIndex, page.charRange.start, page.charRange.end);
    }
    const chapters = this.chapterCount();
    if (chapters <= 0) {
      return 0;
    }
    const pageCount = Math.max(1, this.pages.length);
    const fraction = (this.pageIndex + 1) / pageCount;
    return clamp((this.chapterIndex + fraction) / chapters, 0, 1);
  }

  private updateProgressState(): void {
    this.progressPercent = this.computeProgress();
  }

  private persistProgress(): void {
    if (this.bookId.length === 0) {
      return;
    }
    this.updateProgressState();
    const page = this.currentReadingPage();
    if (this.charIndex === undefined || page === undefined) {
      AppService.get().saveProgress(this.bookId, this.chapterIndex, this.currentFirstBlockIndex(),
        this.progressPercent);
      return;
    }
    // Save the stable logical anchor, not the start boundary of whichever page
    // the current reflow happened to produce. The latter drifts backwards
    // after rotation and is not an exact position after re-opening the book.
    const anchor = this.layoutAnchor >= 0 ?
      clamp(this.layoutAnchor, 0, this.charIndex.totalCharCount) : page.charRange.start;
    const location = locationAtAbsolute(this.charIndex, anchor);
    let rawBlockOffset = 0;
    if (this.document !== undefined) {
      const chapter = this.document.chapters[location.chapterIndex];
      if (chapter !== undefined) {
        const block = chapter.blocks[location.blockIndex];
        if (block !== undefined) {
          rawBlockOffset = textOffsetAtBlockCharOffset(plainBlockText(block), location.blockCharOffset);
        }
      }
    }
    AppService.get().saveReadingPosition(this.bookId, location.chapterIndex, location.blockIndex,
      this.progressPercent, anchor, rawBlockOffset, this.charIndex.totalCharCount);
  }

  private markCurrentPageRead(countPage: boolean): void {
    const page = this.currentReadingPage();
    if (page === undefined) {
      return;
    }
    const start = page.charRange.start;
    const end = page.charRange.end;
    if (this.maxReadCharOffset < 0) {
      this.maxReadCharOffset = start;
    }
    if (end > this.maxReadCharOffset && end > start) {
      const from = Math.max(start, this.maxReadCharOffset);
      this.pendingWords += Math.max(0, end - from);
    }
    if (end > this.maxReadCharOffset) {
      this.maxReadCharOffset = end;
    }
    if (countPage) {
      this.pendingPages += 1;
    }
  }

  private beginReadingAtCurrentPage(): void {
    this.markCurrentPageRead(true);
  }

  private restoreReadCursorAfterReflow(): void {
    const page = this.currentReadingPage();
    if (page !== undefined) {
      this.maxReadCharOffset = Math.max(this.maxReadCharOffset, page.charRange.end);
    }
  }

  // Rebuilds only the current chapter. anchorChar is an absolute countable
  // offset and is preserved across rotation/split-screen/settings reflow;
  // countRead=false ensures a reflow is never counted as newly read words.
  private rebuildPagesAtChar(anchorChar: number, toLast: boolean, countRead: boolean): void {
    this.clearTextSelection();
    const chapter = this.chapterAt(this.chapterIndex);
    if (chapter === undefined || this.charIndex === undefined) {
      this.pages = [];
      this.pageIndex = 0;
      this.visibleBlocks = [];
      return;
    }
    this.pages = paginateChapterFragments(chapter, this.charIndex, this.settings,
      this.viewWidth, this.viewHeight, this.imageHeightsForChapter(chapter));
    let nextPage = 0;
    if (this.pages.length > 0 && anchorChar >= 0) {
      nextPage = findPageIndexForCharOffset(this.pages, anchorChar);
    } else if (toLast) {
      nextPage = Math.max(0, this.pages.length - 1);
    }
    if (toLast && anchorChar < 0) {
      nextPage = Math.max(0, this.pages.length - 1);
    }
    this.pageIndex = clamp(nextPage, 0, Math.max(0, this.pages.length - 1));
    if (countRead) {
      this.layoutAnchor = anchorChar >= 0 ? anchorChar : this.currentCharOffset();
    }
    this.syncVisibleBlocks();
    this.pageOpacity = 1;
    this.pageOffsetX = 0;
    this.pageRenderKey = this.pageRenderKey + 1;
    this.resetScrollToTop();
    this.updateProgressState();
    if (countRead) {
      this.markCurrentPageRead(true);
      this.persistProgress();
    }
  }

  private onReadingAreaChange(newValue: Area): void {
    const width = parseFloat(newValue.width.toString());
    const height = parseFloat(newValue.height.toString());
    if (isNaN(width) || isNaN(height) || width <= 0 || height <= 0) {
      return;
    }
    if (Math.abs(width - this.viewWidth) > 2 || Math.abs(height - this.viewHeight) > 2) {
      const anchor = this.layoutAnchor >= 0 ? this.layoutAnchor : this.currentCharOffset();
      if (this.layoutAnchor < 0) {
        this.layoutAnchor = anchor;
      }
      this.viewWidth = width;
      this.viewHeight = height;
      if (this.document !== undefined && this.charIndex !== undefined) {
        this.rebuildPagesAtChar(anchor, false, false);
        this.restoreReadCursorAfterReflow();
        this.persistProgress();
      }
    }
  }

  private resetScrollToTop(): void {
    // The same Scroll node is reused while pages change. Its previous offset
    // would otherwise persist across pages, making a successfully updated page
    // look blank or only partially visible until the Reader is re-entered.
    const scrollTop = (): void => {
      try {
        this.pageScroller.scrollEdge(Edge.Top);
      } catch (error) {
        // The Scroller may not be bound yet during initial construction.
      }
    };
    scrollTop();
    setTimeout(scrollTop, 0);
    setTimeout(scrollTop, 60);
  }

  private async applySettings(next: ReaderSettings): Promise<void> {
    const anchor = this.layoutAnchor >= 0 ? this.layoutAnchor : this.currentCharOffset();
    this.settings = next;
    this.applyReaderSystemBars();
    this.activityTracker.setIdleThresholdSeconds(next.idleTimeoutSeconds);
    if (this.document !== undefined && this.charIndex !== undefined) {
      this.rebuildPagesAtChar(anchor, false, false);
      this.restoreReadCursorAfterReflow();
      this.persistProgress();
    }
    await AppService.get().saveReaderSettings(next);
  }

  private async toggleNightTheme(): Promise<void> {
    const next = cloneReaderSettings(this.settings);
    next.theme = next.theme === 'dark' ? 'paper' : 'dark';
    await this.applySettings(next);
    promptAction.showToast({ message: next.theme === 'dark' ? '已切换夜间模式' : '已切回羊皮纸' });
  }

  private async toggleEyeTheme(): Promise<void> {
    const next = cloneReaderSettings(this.settings);
    next.theme = next.theme === 'eye' ? 'paper' : 'eye';
    await this.applySettings(next);
    promptAction.showToast({ message: next.theme === 'eye' ? '已切换护眼模式' : '已切回羊皮纸' });
  }

  private useTwoColumns(): boolean {
    return this.settings.twoColumn && this.viewWidth >= 640;
  }

  private currentColumns(): ReaderPagedBlock[][] {
    const page = this.currentReadingPage();
    if (page === undefined) {
      return [[], []];
    }
    const columns: ReaderPagedBlock[][] = [];
    for (let c = 0; c < page.columns.length; c++) {
      const blocks: ReaderPagedBlock[] = [];
      for (let i = 0; i < page.columns[c].length; i++) {
        blocks.push(this.toReaderBlock(page.columns[c][i]));
      }
      columns.push(blocks);
    }
    while (columns.length < 2) {
      columns.push([]);
    }
    return columns;
  }

  private setPageImmediate(target: number): void {
    const safe = clamp(target, 0, Math.max(0, this.pages.length - 1));
    this.pageIndex = safe;
    this.layoutAnchor = this.currentCharOffset();
    this.syncVisibleBlocks();
    this.pageOpacity = 1;
    this.pageOffsetX = 0;
    this.updateProgressState();
    this.resetScrollToTop();
    this.pageRenderKey = this.pageRenderKey + 1;
  }

  private turnToPage(target: number, direction: number, recordPage: boolean = true): void {
    const safe = clamp(target, 0, Math.max(0, this.pages.length - 1));
    if (safe === this.pageIndex) {
      return;
    }
    this.noteUserInteraction();
    this.clearTextSelection();
    // Commit the visible page synchronously. The previous implementation
    // deferred this assignment behind turning/animateTo/setTimeout gates; if
    // an animation callback did not run, later taps were ignored because
    // `turning` stayed true. Page state, render identity and scroll reset
    // must never depend on an animation finishing.
    this.pageIndex = safe;
    this.layoutAnchor = this.currentCharOffset();
    this.syncVisibleBlocks();
    this.pageRenderKey = this.pageRenderKey + 1;
    this.pageOpacity = 1;
    this.pageOffsetX = 0;
    this.resetScrollToTop();
    if (recordPage) {
      this.markCurrentPageRead(true);
    }
    this.persistProgress();
    // Optional transition is applied only after the new page is committed.
    // Animation errors are swallowed so they can never block page turning.
    const animation = this.settings.pageAnimation;
    try {
      if (animation === 'fade') {
        this.pageOpacity = 0.55;
        animateTo({ duration: 160, curve: Curve.EaseOut }, () => {
          this.pageOpacity = 1;
        });
      } else if (animation === 'slide') {
        // A single committed page slides in from the entering side. The page
        // index/progress were already updated synchronously above, so rapid
        // page turns never wait for this visual transition.
        this.pageOffsetX = direction * this.viewWidth;
        animateTo({ duration: PAGE_SLIDE_DURATION_MS, curve: Curve.EaseOut }, () => {
          this.pageOffsetX = 0;
        });
      }
    } catch (error) {
      this.pageOpacity = 1;
      this.pageOffsetX = 0;
    }
  }

  private goChapter(index: number, targetBlock: number, toLast: boolean): void {
    const chapters = this.chapterCount();
    if (chapters <= 0) {
      return;
    }
    this.noteUserInteraction();
    const safeChapter = clamp(index, 0, chapters - 1);
    this.chapterIndex = safeChapter;
    if (this.charIndex === undefined) {
      return;
    }
    if (toLast) {
      this.rebuildPagesAtChar(-1, true, true);
    } else {
      const anchor = absoluteOffsetForBlock(this.charIndex, safeChapter, Math.max(0, targetBlock));
      this.rebuildPagesAtChar(anchor, false, true);
    }
  }

  private nextPage(): void {
    if (this.pageIndex < this.pages.length - 1) {
      this.turnToPage(this.pageIndex + 1, 1);
    } else if (this.chapterIndex < this.chapterCount() - 1) {
      this.clearReturnState();
      this.goChapter(this.chapterIndex + 1, 0, false);
    } else {
      promptAction.showToast({ message: '已经是最后一页' });
    }
  }

  private prevPage(): void {
    if (this.pageIndex > 0) {
      this.turnToPage(this.pageIndex - 1, -1);
    } else if (this.chapterIndex > 0) {
      this.clearReturnState();
      this.goChapter(this.chapterIndex - 1, -1, true);
    } else {
      promptAction.showToast({ message: '已经是第一页' });
    }
  }

  private handleReadingTap(event: ClickEvent): void {
    this.handleReadingTapAt(event.x, event.y);
  }

  private handleReadingGestureTap(event: GestureEvent): void {
    if (event.fingerList === undefined || event.fingerList.length === 0) {
      return;
    }
    this.handleReadingTapAt(event.fingerList[0].localX, event.fingerList[0].localY);
  }

  private handleReadingTapAt(x: number, y: number): void {
    if (this.isReadingInteractionBlocked()) {
      return;
    }
    const now = Date.now();
    if (this.selBlockIndex >= 0) {
      this.clearTextSelection();
      this.lastReadingTapAt = now;
      return;
    }
    if (now - this.lastInteractiveTapAt < 450) {
      return;
    }
    // onClick and TapGesture can both report the same physical tap. Keep only
    // the first callback, but allow genuinely rapid, separate taps.
    if (now - this.lastReadingTapAt < READING_TAP_DEBOUNCE_MS) {
      return;
    }
    if (now - this.lastBarsToggleAt < 220 || now - this.lastPageTurnAt < 350) {
      return;
    }
    // A system click callback can still arrive after a small swipe that was
    // below the pan threshold. Reject it so a jittery touch never turns a page
    // or toggles the menu by accident.
    if (now - this.lastTouchMoveAt < TAP_MOVE_GRACE_MS) {
      return;
    }
    if (this.isSystemEdge(x)) {
      return;
    }
    this.lastReadingTapAt = now;
    // The outer thirds turn pages; the middle third is the menu target.
    if (x < this.viewWidth / 3) {
      this.prevPage();
      return;
    }
    if (x > this.viewWidth * 2 / 3) {
      this.nextPage();
      return;
    }
    this.barsVisible = !this.barsVisible;
    this.lastBarsToggleAt = now;
  }

  private isReadingInteractionBlocked(): boolean {
    return this.loading || this.errorText.length > 0 || this.panelMode.length > 0 ||
      this.notePopupVisible || this.annotationEditorVisible || this.imageSheetVisible ||
      this.viewerVisible || this.bgmPanelVisible;
  }

  private isSystemEdge(x: number): boolean {
    return x <= SYSTEM_EDGE_GUARD_VP || x >= this.viewWidth - SYSTEM_EDGE_GUARD_VP;
  }

  private resetReadingPan(): void {
    this.swipeStartX = -1;
    this.panAxis = '';
  }

  private classifyReadingPan(event: GestureEvent): void {
    if (this.panAxis.length > 0) {
      return;
    }
    const absDx = Math.abs(event.offsetX);
    const absDy = Math.abs(event.offsetY);
    if (Math.max(absDx, absDy) < 12) {
      return;
    }
    if (absDx >= absDy * SWIPE_AXIS_DEBOUNCE) {
      this.panAxis = 'horizontal';
    } else if (absDy >= absDx * SWIPE_AXIS_DEBOUNCE) {
      this.panAxis = 'vertical';
    }
  }

  private onReadingSwipeUpdate(event: GestureEvent): void {
    this.classifyReadingPan(event);
  }

  private onReadingSwipeStart(event: GestureEvent): void {
    this.panAxis = '';
    if (event.fingerList !== undefined && event.fingerList.length > 0) {
      this.swipeStartX = event.fingerList[0].localX - event.offsetX;
    } else {
      this.swipeStartX = -1;
    }
  }

  private horizontalSwipeThreshold(): number {
    if (this.settings.swipePageSensitivity === 'high') {
      return 24;
    }
    if (this.settings.swipePageSensitivity === 'low') {
      return 80;
    }
    return 48;
  }

  // One PanGesture handles both axes. The first dominant direction locks for
  // the rest of the touch so a diagonal drag cannot become a click + pan or
  // switch between page turning and toolbar toggling halfway through.
  private handleReadingPan(event: GestureEvent): void {
    if (this.isReadingInteractionBlocked()) {
      return;
    }
    if (this.selBlockIndex >= 0) {
      // A drag during long-press selection can move either selection handle.
      // It must not page, toggle the menu, or clear the selected text.
      return;
    }
    const dx = event.offsetX;
    const dy = event.offsetY;
    let startX = this.swipeStartX;
    if (startX < 0 && event.fingerList !== undefined && event.fingerList.length > 0) {
      startX = event.fingerList[0].localX - dx;
    }
    if (startX < 0 || this.isSystemEdge(startX)) {
      return;
    }
    const absDx = Math.abs(dx);
    const absDy = Math.abs(dy);
    const now = Date.now();
    this.classifyReadingPan(event);
    if (this.settings.swipePageEnabled && this.panAxis === 'horizontal') {
      // Short but fast flicks are valid; slow drags need the full distance
      // threshold selected by the sensitivity setting.
      const threshold = this.horizontalSwipeThreshold();
      const quickFlick = absDx >= Math.max(16, threshold * 0.65) &&
        Math.abs(event.velocityX) >= 700;
      if (absDx < absDy * 1.1 || (absDx < threshold && !quickFlick)) {
        return;
      }
      if (now - this.lastBarsToggleAt < 250) {
        return;
      }
      this.lastPageTurnAt = now;
      this.noteUserInteraction();
      if (dx < 0) {
        this.nextPage();
      } else {
        this.prevPage();
      }
      return;
    }
    // Vertical swipes retain their existing toolbar behavior, but only in the
    // middle third. A locked horizontal gesture never falls through here.
    if (this.panAxis !== 'vertical' || absDy < 42 || absDy < absDx * 1.2) {
      return;
    }
    if (startX < this.viewWidth / 3 || startX > this.viewWidth * 2 / 3) {
      return;
    }
    if (now - this.lastBarsToggleAt < 220 || now - this.lastPageTurnAt < 350) {
      return;
    }
    if (dy > 0 && this.barsVisible) {
      this.barsVisible = false;
      this.lastBarsToggleAt = now;
    } else if (dy < 0 && !this.barsVisible) {
      this.barsVisible = true;
      this.lastBarsToggleAt = now;
    }
  }

  private applyJump(chapterIndex: number, blockIndex: number): void {
    const chapters = this.chapterCount();
    if (chapters <= 0) {
      return;
    }
    const safeChapter = clamp(chapterIndex, 0, chapters - 1);
    if (this.charIndex === undefined) {
      return;
    }
    this.noteUserInteraction();
    const cap = this.chapterAt(safeChapter);
    const block = cap !== undefined && cap.blocks.length > 0 ?
      clamp(blockIndex, 0, cap.blocks.length - 1) : 0;
    const anchor = absoluteOffsetForBlock(this.charIndex, safeChapter, block);
    this.chapterIndex = safeChapter;
    this.rebuildPagesAtChar(anchor, false, true);
  }

  private clearReturnState(): void {
    this.returnActive = false;
    this.returnLabel = '';
    this.returnPosition = undefined;
  }

  private dismissReturn(): void {
    this.returnActive = false;
    this.returnLabel = '';
    this.returnPosition = undefined;
  }

  private jumpWithReturn(chapterIndex: number, blockIndex: number, label: string): void {
    if (!this.returnActive) {
      this.returnPosition = {
        chapterIndex: this.chapterIndex,
        charOffset: this.layoutAnchor >= 0 ? this.layoutAnchor : this.currentCharOffset()
      };
    }
    this.returnActive = true;
    this.returnLabel = label;
    this.applyJump(chapterIndex, blockIndex);
  }

  private restoreReturnPosition(): void {
    if (this.returnPosition === undefined) {
      this.dismissReturn();
      return;
    }
    const saved = this.returnPosition;
    this.chapterIndex = clamp(saved.chapterIndex, 0, Math.max(0, this.chapterCount() - 1));
    if (this.charIndex !== undefined) {
      this.layoutAnchor = saved.charOffset;
      this.rebuildPagesAtChar(saved.charOffset, false, false);
      this.restoreReadCursorAfterReflow();
    }
    this.returnActive = false;
    this.returnLabel = '';
    this.returnPosition = undefined;
    this.persistProgress();
  }

  private navigateTo(chapterIndex: number, blockIndex: number): void {
    this.clearReturnState();
    this.applyJump(chapterIndex, blockIndex);
  }

  private panelTitle(): string {
    if (this.panelMode === 'toc') {
      return '目录';
    }
    if (this.panelMode === 'bookmarks') {
      return '书签';
    }
    if (this.panelMode === 'annotations') {
      return '批注';
    }
    if (this.panelMode === 'search') {
      return '书内搜索';
    }
    if (this.panelMode === 'settings') {
      return '阅读设置';
    }
    return '';
  }

  private isBottomPanel(): boolean {
    return this.panelMode === 'toc' || this.panelMode === 'bookmarks' ||
      this.panelMode === 'annotations' || this.panelMode === 'search';
  }

  private findNote(noteId: string): NoteItem | undefined {
    for (let i = 0; i < this.notes.length; i++) {
      if (this.notes[i].id === noteId) {
        return this.notes[i];
      }
    }
    return undefined;
  }

  private showNote(note: NoteItem, windowY: number, fromIcon: boolean): void {
    let index = 0;
    for (let i = 0; i < this.notes.length; i++) {
      if (this.notes[i].id === note.id) {
        index = i;
        break;
      }
    }
    this.notePopupNotes = this.notes.slice();
    this.notePopupIndex = index;
    this.noteAnchorY = clamp(windowY - this.readerWindowTop, 0, this.readerHeight);
    this.noteFromIcon = fromIcon;
    this.notePopupVisible = true;
  }

  private openSpan(span: InlineSpan, event: ClickEvent): void {
    this.lastInteractiveTapAt = Date.now();
    if (span.kind === InlineKind.NOTE) {
      const note = this.findNote(span.noteId);
      if (note !== undefined) {
        this.showNote(note, event.windowY, span.imageId !== undefined);
        return;
      }
      if (span.targetChapter >= 0) {
        this.jumpWithReturn(span.targetChapter, Math.max(0, span.targetBlock), '注释位置');
        promptAction.showToast({ message: '无法取得注释正文，已跳转到注释位置；可点“返回原位置”。' });
      } else {
        promptAction.showToast({ message: '注释定位失败：未找到注释正文或目标位置。' });
      }
      return;
    }
    if (span.kind === InlineKind.LINK) {
      if (span.targetChapter >= 0) {
        this.jumpWithReturn(span.targetChapter, Math.max(0, span.targetBlock), '链接目标位置');
      } else {
        promptAction.showToast({ message: '外部链接不可打开（应用保持离线，不加载远程资源）。' });
      }
    }
  }

  private async addCurrentBookmark(): Promise<void> {
    const app = AppService.get();
    const chapter = this.chapterAt(this.chapterIndex);
    if (chapter === undefined) {
      promptAction.showToast({ message: '当前没有可添加书签的位置' });
      return;
    }
    const blockIndex = this.currentFirstBlockIndex();
    const existing = this.bookmarks.filter((bookmark: Bookmark): boolean =>
      bookmark.chapterIndex === this.chapterIndex && bookmark.blockIndex === blockIndex);
    if (existing.length > 0) {
      promptAction.showToast({ message: '当前页已有书签' });
      return;
    }
    const page = this.currentPage();
    const excerpt = page.length > 0 ? snippet(plainBlockText(page[0].block), 110) : chapter.title;
    const bookmark: Bookmark = {
      id: newId('bm'),
      bookId: this.bookId,
      chapterIndex: this.chapterIndex,
      blockIndex: blockIndex,
      chapterTitle: chapter.title,
      excerpt: excerpt,
      createdAt: Date.now()
    };
    await app.addBookmark(bookmark);
    this.bookmarks = app.getBookmarks(this.bookId);
    promptAction.showToast({ message: '已添加当前页书签' });
  }

  private async deleteBookmark(bookmarkId: string): Promise<void> {
    await AppService.get().removeBookmark(bookmarkId);
    this.bookmarks = AppService.get().getBookmarks(this.bookId);
  }

  private selectBookmark(bookmark: Bookmark): void {
    this.navigateTo(bookmark.chapterIndex, bookmark.blockIndex);
    this.panelMode = '';
  }

  private blockHasAnnotation(blockIndex: number): boolean {
    for (let i = 0; i < this.annotations.length; i++) {
      const annotation = this.annotations[i];
      if (annotation.chapterIndex === this.chapterIndex && annotation.blockIndex === blockIndex) {
        return true;
      }
    }
    return false;
  }

  private blockHasUnderline(blockIndex: number): boolean {
    for (let i = 0; i < this.annotations.length; i++) {
      const annotation = this.annotations[i];
      if (annotation.chapterIndex === this.chapterIndex && annotation.blockIndex === blockIndex &&
        annotation.kind === AnnotationKind.UNDERLINE) {
        return true;
      }
    }
    return false;
  }

  private annotationNoteForBlock(blockIndex: number): string {
    const parts: string[] = [];
    for (let i = 0; i < this.annotations.length; i++) {
      const annotation = this.annotations[i];
      if (annotation.chapterIndex === this.chapterIndex && annotation.blockIndex === blockIndex &&
        annotation.kind === AnnotationKind.NOTE && annotation.note.trim().length > 0) {
        parts.push(snippet(annotation.note, 90));
      }
    }
    return parts.join(' / ');
  }

  private annotationBg(blockIndex: number): string {
    for (let i = 0; i < this.annotations.length; i++) {
      const annotation = this.annotations[i];
      if (annotation.chapterIndex === this.chapterIndex && annotation.blockIndex === blockIndex &&
        annotation.kind !== AnnotationKind.UNDERLINE) {
        return annotationBackground(annotationColor(annotation));
      }
    }
    return '#00000000';
  }

  private buildRenderPieces(blockIndex: number, block: PlainBlock): RenderSpanPiece[] {
    const pieces: RenderSpanPiece[] = [];
    const applicable: Annotation[] = [];
    for (let i = 0; i < this.annotations.length; i++) {
      const annotation = this.annotations[i];
      if (annotation.chapterIndex === this.chapterIndex && annotation.blockIndex === blockIndex &&
        annotation.endOffset > annotation.startOffset) {
        applicable.push(annotation);
      }
    }
    let baseOffset = 0;
    for (let s = 0; s < block.spans.length; s++) {
      const source = block.spans[s];
      const text = source.text;
      const length = text.length;
      const spanStart = baseOffset;
      baseOffset += length;
      if (length === 0) {
        continue;
      }
      const cuts: number[] = [0, length];
      for (let a = 0; a < applicable.length; a++) {
        const annotation = applicable[a];
        if (annotation.endOffset > spanStart && annotation.startOffset < spanStart + length) {
          cuts.push(clamp(annotation.startOffset - spanStart, 0, length));
          cuts.push(clamp(annotation.endOffset - spanStart, 0, length));
        }
      }
      cuts.sort((left: number, right: number): number => left - right);
      const uniqueCuts: number[] = [];
      for (let c = 0; c < cuts.length; c++) {
        if (uniqueCuts.length === 0 || uniqueCuts[uniqueCuts.length - 1] !== cuts[c]) {
          uniqueCuts.push(cuts[c]);
        }
      }
      for (let c = 0; c + 1 < uniqueCuts.length; c++) {
        const from = uniqueCuts[c];
        const to = uniqueCuts[c + 1];
        if (to <= from) {
          continue;
        }
        let highlight = false;
        let underline = false;
        let highlightColor = '#00000000';
        let underlineColor = '#A96068';
        for (let a = 0; a < applicable.length; a++) {
          const annotation = applicable[a];
          if (annotation.startOffset < spanStart + to && annotation.endOffset > spanStart + from) {
            const color = annotationColor(annotation);
            if (annotation.kind === AnnotationKind.UNDERLINE) {
              underline = true;
              underlineColor = color;
            } else {
              highlight = true;
              highlightColor = annotationBackground(color);
            }
          }
        }
        pieces.push({
          text: text.substring(from, to),
          kind: source.kind,
          highlight: highlight,
          underline: underline,
          highlightColor: highlightColor,
          underlineColor: underlineColor,
          source: source
        });
      }
    }
    return pieces;
  }

  private buildFragmentRenderPieces(pageBlock: ReaderPagedBlock): RenderSpanPiece[] {
    const all = this.buildRenderPieces(pageBlock.blockIndex, pageBlock.sourceBlock);
    const start = pageBlock.charStart;
    const end = pageBlock.charEnd;
    const result: RenderSpanPiece[] = [];
    let cursor = 0;
    for (let i = 0; i < all.length; i++) {
      const piece = all[i];
      const pieceStart = cursor;
      const pieceEnd = cursor + piece.text.length;
      cursor = pieceEnd;
      if (pieceEnd <= start || pieceStart >= end || piece.text.length === 0) {
        continue;
      }
      const localStart = Math.max(0, start - pieceStart);
      const localEnd = Math.min(piece.text.length, end - pieceStart);
      if (localEnd <= localStart) {
        continue;
      }
      result.push({
        text: piece.text.substring(localStart, localEnd),
        kind: piece.kind,
        highlight: piece.highlight,
        underline: piece.underline,
        highlightColor: piece.highlightColor,
        underlineColor: piece.underlineColor,
        source: piece.source
      });
    }
    return result;
  }

  private openAnnotationEditor(blockIndex: number, block: PlainBlock): void {
    if (block.kind === BlockKind.IMAGE || block.kind === BlockKind.SEPARATOR) {
      return;
    }
    const text = plainBlockText(block);
    if (text.trim().length === 0) {
      return;
    }
    this.annotationChapter = this.chapterIndex;
    this.annBlockIndex = blockIndex;
    this.annSourceText = text;
    this.annSelectedText = text;
    this.annStart = 0;
    this.annEnd = text.length;
    this.annNote = '';
    this.annKind = AnnotationKind.HIGHLIGHT;
    this.annColor = '#A96068';
    this.annotationEditorVisible = true;
  }

  private clearTextSelection(): void {
    this.selBlockIndex = -1;
    this.selStart = 0;
    this.selEnd = 0;
  }

  private handleTextSelection(pageBlock: ReaderPagedBlock, start: number, end: number): void {
    const text = plainBlockText(pageBlock.sourceBlock);
    let prefix = 0;
    if (pageBlock.charStart === 0) {
      if (this.settings.firstLineIndent && pageBlock.sourceBlock.kind === BlockKind.PARAGRAPH) {
        prefix += 2;
      }
      if (pageBlock.sourceBlock.kind === BlockKind.LIST) {
        prefix += 2;
      }
    }
    const safeStart = clamp(pageBlock.charStart + start - prefix, pageBlock.charStart,
      Math.min(pageBlock.charEnd, text.length));
    const safeEnd = clamp(pageBlock.charStart + end - prefix, pageBlock.charStart,
      Math.min(pageBlock.charEnd, text.length));
    if (safeEnd > safeStart) {
      this.selBlockIndex = pageBlock.blockIndex;
      this.selStart = safeStart;
      this.selEnd = safeEnd;
    } else if (this.selBlockIndex === pageBlock.blockIndex) {
      this.selBlockIndex = -1;
      this.selStart = 0;
      this.selEnd = 0;
    }
  }

  private beginSelectionAnnotation(kind: AnnotationKind): void {
    const chapter = this.chapterAt(this.chapterIndex);
    if (chapter === undefined || this.selBlockIndex < 0 || this.selEnd <= this.selStart) {
      promptAction.showToast({ message: '请先长按正文并拖动选择要标注的文字' });
      return;
    }
    const block = chapter.blocks[this.selBlockIndex];
    if (block === undefined) {
      return;
    }
    const text = plainBlockText(block);
    const start = clamp(this.selStart, 0, text.length);
    const end = clamp(this.selEnd, 0, text.length);
    if (end <= start) {
      promptAction.showToast({ message: '选区为空，请重新选择文字' });
      return;
    }
    this.annotationChapter = this.chapterIndex;
    this.annBlockIndex = this.selBlockIndex;
    this.annSourceText = text;
    this.annSelectedText = text.substring(start, end);
    this.annStart = start;
    this.annEnd = end;
    this.annNote = '';
    this.annKind = kind;
    this.annColor = '#A96068';
    this.annotationEditorVisible = true;
  }

  private async saveAnnotation(): Promise<void> {
    const selected = this.annSelectedText.trim();
    if (selected.length === 0) {
      promptAction.showToast({ message: '摘录文字不能为空' });
      return;
    }
    let start = this.annStart;
    let end = this.annEnd;
    const selectedRangeMatches = start >= 0 && end <= this.annSourceText.length && end > start &&
      this.annSourceText.substring(start, end) === this.annSelectedText;
    if (!selectedRangeMatches) {
      const found = this.annSourceText.indexOf(this.annSelectedText);
      const trimmedFound = this.annSourceText.indexOf(selected);
      if (found >= 0) {
        start = found;
        end = found + this.annSelectedText.length;
      } else if (trimmedFound >= 0) {
        start = trimmedFound;
        end = trimmedFound + selected.length;
      } else {
        promptAction.showToast({ message: '摘录文字必须来自当前长按的段落，请使用原文的连续片段。' });
        return;
      }
    }
    const annotation: Annotation = {
      id: newId('an'),
      bookId: this.bookId,
      chapterIndex: this.annotationChapter,
      blockIndex: this.annBlockIndex,
      startOffset: start,
      endOffset: end,
      selectedText: selected,
      kind: this.annKind,
      note: this.annNote.trim(),
      color: isAnnotationColor(this.annColor) ? this.annColor : '#A96068',
      createdAt: Date.now()
    };
    await AppService.get().addAnnotation(annotation);
    this.annotations = AppService.get().getAnnotations(this.bookId);
    this.annotationEditorVisible = false;
    promptAction.showToast({ message: '已保存批注' });
  }

  private async deleteAnnotation(annotationId: string): Promise<void> {
    await AppService.get().removeAnnotation(annotationId);
    this.annotations = AppService.get().getAnnotations(this.bookId);
  }

  private async recolorAnnotation(annotationId: string, color: string): Promise<void> {
    if (!isAnnotationColor(color)) {
      return;
    }
    await AppService.get().updateAnnotationColor(annotationId, color);
    this.annotations = AppService.get().getAnnotations(this.bookId);
    promptAction.showToast({ message: '已更改批注颜色' });
  }

  private selectAnnotation(annotation: Annotation): void {
    this.navigateTo(annotation.chapterIndex, annotation.blockIndex);
    this.panelMode = '';
  }

  private async exportReaderBackup(): Promise<void> {
    try {
      const uri = await AppService.get().exportUserData([this.bookId]);
      if (uri.length > 0) {
        promptAction.showToast({ message: '已导出当前书籍的备份 JSON（含批注、书签、进度与设置）' });
      }
    } catch (error) {
      promptAction.showToast({ message: describeError(error as Object) });
    }
  }

  private async importReaderBackup(): Promise<void> {
    try {
      const message = await AppService.get().importUserData();
      if (message.length > 0) {
        this.reloadAuxState();
        promptAction.showToast({ message: message });
      }
    } catch (error) {
      promptAction.showToast({ message: describeError(error as Object) });
    }
  }

  private async runReaderSearch(): Promise<void> {
    const query = this.searchQuery.trim();
    this.searchError = '';
    if (query.length === 0) {
      this.searchResults = [];
      this.searched = false;
      return;
    }
    if (this.searchToken !== undefined) {
      this.searchToken.cancel('开始新搜索');
    }
    const token = new CancelToken();
    this.searchToken = token;
    this.searching = true;
    this.searched = true;
    if (this.document === undefined) {
      this.searching = false;
      return;
    }
    try {
      this.searchResults = await SearchService.search(this.document, query, token);
    } catch (error) {
      if (!token.isCancelled()) {
        this.searchResults = [];
        this.searchError = describeError(error as Object);
      }
    } finally {
      if (this.searchToken === token) {
        this.searching = false;
      }
    }
  }

  private selectSearchResult(result: SearchResult): void {
    this.navigateTo(result.chapterIndex, result.blockIndex);
    this.panelMode = '';
  }

  private async openSearchPage(): Promise<void> {
    this.flushForNavigation();
    try {
      const params: SearchRouteParams = { bookId: this.bookId };
      await router.pushUrl({ url: 'pages/Search', params: params });
    } catch (error) {
      promptAction.showToast({ message: describeError(error as Object) });
    }
  }

  private async openConversion(tab: string): Promise<void> {
    this.flushForNavigation();
    try {
      const params: ConversionRouteParams = { bookIds: [this.bookId], startTab: tab };
      await router.pushUrl({ url: 'pages/ConversionCenter', params: params });
    } catch (error) {
      promptAction.showToast({ message: describeError(error as Object) });
    }
  }

  private async openSplitPage(): Promise<void> {
    this.flushForNavigation();
    try {
      const params: SplitRouteParams = {
        bookId: this.bookId,
        chapterIndex: this.chapterIndex,
        blockIndex: this.currentFirstBlockIndex()
      };
      await router.pushUrl({ url: 'pages/SplitDocument', params: params });
    } catch (error) {
      promptAction.showToast({ message: describeError(error as Object) });
    }
  }

  private openImageSheetForBlock(block: PlainBlock): void {
    this.lastInteractiveTapAt = Date.now();
    let asset: ImageAsset | undefined = undefined;
    for (let i = 0; i < this.images.length; i++) {
      if (this.images[i].id === block.imageId) {
        asset = this.images[i];
        break;
      }
    }
    if (asset === undefined) {
      promptAction.showToast({ message: '图片资源未找到（可尝试清理缓存后重新打开）。' });
      return;
    }
    this.selectedImageName = asset.fileName;
    this.selectedImageHref = asset.originalHref;
    this.selectedImagePath = asset.path;
    this.selectedImageAlt = asset.alt.length > 0 ? asset.alt : block.alt;
    this.imageSheetVisible = true;
  }

  private closeImageSheet(): void {
    this.imageSheetVisible = false;
  }

  private viewSelectedImage(): void {
    this.imageSheetVisible = false;
    this.viewerPath = this.selectedImagePath;
    this.viewerName = this.selectedImageName;
    this.viewerVisible = true;
  }

  private async saveSelectedImage(): Promise<void> {
    try {
      const name = safeFileName(this.selectedImageName.length > 0 ? this.selectedImageName : 'image.jpg',
        'image.jpg', 90);
      const uri = await saveExistingFileWithPicker(AppService.get().getContext(), this.selectedImagePath, name);
      if (uri.length > 0) {
        promptAction.showToast({ message: '图片已保存到所选位置' });
      }
      this.imageSheetVisible = false;
    } catch (error) {
      promptAction.showToast({ message: `图片保存失败：${describeError(error as Object)}` });
    }
  }

  private async saveSelectedImageToAlbum(): Promise<void> {
    if (this.imageActionBusy) {
      return;
    }
    this.imageActionBusy = true;
    this.imageSheetVisible = false;
    try {
      const saved = await saveImageToAlbum(AppService.get().getContext(), this.selectedImagePath,
        this.selectedImageName);
      promptAction.showToast({ message: saved ? '已保存到相册' : '已取消保存到相册' });
    } catch (error) {
      promptAction.showToast({ message: describeError(error as Object) });
    } finally {
      this.imageActionBusy = false;
    }
  }

  private async shareSelectedImage(): Promise<void> {
    if (this.imageActionBusy) {
      return;
    }
    this.imageActionBusy = true;
    this.imageSheetVisible = false;
    try {
      await shareImageWithSystem(AppService.get().getContext(), this.selectedImagePath,
        this.selectedImageName, this.selectedImageAlt);
    } catch (error) {
      promptAction.showToast({ message: describeError(error as Object) });
    } finally {
      this.imageActionBusy = false;
    }
  }

  private async copySelectedImageInfo(): Promise<void> {
    const text = `文件名：${this.selectedImageName}\n原始地址：${this.selectedImageHref}\n本地路径：${this.selectedImagePath}\n说明：${this.selectedImageAlt}`;
    try {
      await copyTextToClipboard(text);
      promptAction.showToast({ message: '已复制图片信息/路径（文本剪贴板）' });
      this.imageSheetVisible = false;
    } catch (error) {
      promptAction.showToast({ message: `复制失败：${describeError(error as Object)}` });
    }
  }

  private async copySelectedImageName(): Promise<void> {
    const value = this.selectedImageHref.startsWith('data:') ?
      this.selectedImageName : (this.selectedImageHref.length > 0 ? this.selectedImageHref : this.selectedImageName);
    try {
      await copyTextToClipboard(value);
      promptAction.showToast({ message: '已复制图片地址/文件名（文本剪贴板）' });
      this.imageSheetVisible = false;
    } catch (error) {
      promptAction.showToast({ message: `复制失败：${describeError(error as Object)}` });
    }
  }

  private showImageUnavailable(message: string): void {
    promptAction.showToast({ message: message, duration: 3000 });
    this.imageSheetVisible = false;
  }

  private async leaveReader(): Promise<void> {
    this.flushForNavigation();
    try {
      await router.back();
    } catch (error) {
      promptAction.showToast({ message: describeError(error as Object) });
    }
  }

  @Builder
  private selectionMenu() {
    Row({ space: 4 }) {
      Button('高亮')
        .height(32)
        .fontSize(12)
        .backgroundColor('#A96068')
        .fontColor('#FFFFFF')
        .onClick(() => this.beginSelectionAnnotation(AnnotationKind.HIGHLIGHT))
      Button('下划线')
        .height(32)
        .fontSize(12)
        .backgroundColor('#8A6B86')
        .fontColor('#FFFFFF')
        .onClick(() => this.beginSelectionAnnotation(AnnotationKind.UNDERLINE))
      Button('笔记')
        .height(32)
        .fontSize(12)
        .backgroundColor('#6B7F6C')
        .fontColor('#FFFFFF')
        .onClick(() => this.beginSelectionAnnotation(AnnotationKind.NOTE))
    }
    .padding(6)
    .backgroundColor('#FFFBF7')
    .borderRadius(10)
  }

  @Builder
  private topBar() {
    Row() {
      Button('返回')
        .height(34)
        .fontSize(12)
        .backgroundColor('#F0E2DB')
        .fontColor('#71585A')
        .onClick(() => {
          this.leaveReader();
        })
      Column() {
        Text(this.title)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.colors().text)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(`${this.currentChapterTitle()}`)
          .fontSize(11)
          .fontColor(this.colors().secondaryText)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 10, right: 6 })

      Button(this.settings.theme === 'dark' ? '日间' : '夜间')
        .height(32)
        .fontSize(11)
        .backgroundColor(this.colors().surface)
        .fontColor(this.colors().text)
        .margin({ right: 4 })
        .onClick(() => {
          this.toggleNightTheme();
        })
      Button(this.settings.theme === 'eye' ? '日间' : '护眼')
        .height(32)
        .fontSize(11)
        .backgroundColor(this.colors().surface)
        .fontColor(this.colors().text)
        .margin({ right: 4 })
        .onClick(() => {
          this.toggleEyeTheme();
        })
      Button('设置')
        .height(32)
        .fontSize(11)
        .backgroundColor(this.colors().surface)
        .fontColor(this.colors().text)
        .onClick(() => {
          this.panelMode = 'settings';
        })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 8 })
  }

  private blockHasRuby(block: PlainBlock): boolean {
    for (let i = 0; i < block.spans.length; i++) {
      const ruby = block.spans[i].ruby;
      if (ruby !== undefined && ruby.length > 0) {
        return true;
      }
    }
    return false;
  }

  private isCjkCharacter(ch: string): boolean {
    if (ch.length === 0) {
      return false;
    }
    const code = ch.charCodeAt(0);
    return (code >= 0x2E80 && code <= 0x9FFF) || (code >= 0xF900 && code <= 0xFAFF) ||
      (code >= 0xFF00 && code <= 0xFFEF) || (code >= 0x3040 && code <= 0x30FF) ||
      (code >= 0xAC00 && code <= 0xD7AF);
  }

  private blockBaseFontSize(block: PlainBlock): number {
    if (block.kind === BlockKind.HEADING) {
      return clamp(this.settings.fontSize + (block.level <= 1 ? 8 : (block.level === 2 ? 4 : 2)), 14, 34);
    }
    if (block.kind === BlockKind.CODE) {
      return Math.max(12, this.settings.fontSize - 2);
    }
    return this.settings.fontSize;
  }

  private blockBaseLineHeight(block: PlainBlock): number {
    return block.kind === BlockKind.HEADING ? (this.settings.fontSize + 8) * 1.35 :
      this.settings.fontSize * this.settings.lineHeight;
  }

  private rubyFontSize(): number {
    return Math.max(10, Math.round(this.settings.fontSize * 0.56));
  }

  private rubyJustify(): FlexAlign {
    const alignment = textAlignLabel(this.settings.textAlign);
    if (alignment === 'center') {
      return FlexAlign.Center;
    }
    if (alignment === 'right') {
      return FlexAlign.End;
    }
    return FlexAlign.Start;
  }

  private rubyLines(block: PlainBlock): RubyToken[][] {
    const lines: RubyToken[][] = [];
    let current: RubyToken[] = [];
    let word = '';
    const pushToken = (text: string, ruby: string, kind: InlineKind, space: boolean,
      source: InlineSpan): void => {
      current.push({ text: text, ruby: ruby, kind: kind, space: space, source: source });
    };
    const flushWord = (source: InlineSpan): void => {
      if (word.length > 0) {
        pushToken(word, '', source.kind, false, source);
        word = '';
      }
    };
    const pushSpace = (source: InlineSpan): void => {
      if (current.length === 0) {
        return;
      }
      const last: RubyToken | undefined = current[current.length - 1];
      if (last !== undefined && last.space) {
        return;
      }
      pushToken(' ', '', source.kind, true, source);
    };
    for (let s = 0; s < block.spans.length; s++) {
      const span = block.spans[s];
      if (span.text.length === 0) {
        continue;
      }
      const ruby = span.ruby !== undefined ? span.ruby : '';
      if (span.imageId !== undefined) {
        pushToken(span.text, '', span.kind, false, span);
        continue;
      }
      if (ruby.length > 0) {
        pushToken(span.text, ruby, span.kind, false, span);
        continue;
      }
      for (let i = 0; i < span.text.length; i++) {
        const ch = span.text.charAt(i);
        if (ch === '\n') {
          flushWord(span);
          lines.push(current);
          current = [];
          continue;
        }
        if (ch === ' ' || ch === '\t') {
          flushWord(span);
          pushSpace(span);
          continue;
        }
        if (this.isCjkCharacter(ch)) {
          flushWord(span);
          pushToken(ch, '', span.kind, false, span);
          continue;
        }
        word += ch;
      }
      flushWord(span);
    }
    lines.push(current);
    return lines;
  }

  @Builder
  private rubyTextBlock(pageBlock: ReaderPagedBlock) {
    Column() {
      ForEach(this.rubyLines(pageBlock.block), (line: RubyToken[], lineIndex: number) => {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: this.rubyJustify(), alignItems: ItemAlign.End }) {
          if (lineIndex === 0 && pageBlock.charStart === 0 && this.settings.firstLineIndent &&
            pageBlock.block.kind === BlockKind.PARAGRAPH) {
            Text('\u3000\u3000')
              .fontSize(this.blockBaseFontSize(pageBlock.block))
              .lineHeight(this.blockBaseLineHeight(pageBlock.block))
              .fontColor(this.colors().text)
          }
          if (lineIndex === 0 && pageBlock.charStart === 0 && pageBlock.block.kind === BlockKind.LIST) {
            Text('• ')
              .fontSize(this.blockBaseFontSize(pageBlock.block))
              .lineHeight(this.blockBaseLineHeight(pageBlock.block))
              .fontColor(this.colors().accent)
          }
          ForEach(line, (token: RubyToken, tokenIndex: number) => {
            if (this.inlineImagePath(token.source).length > 0) {
              Image(uriForPath(this.inlineImagePath(token.source)))
                .width(this.inlineImageWidth(token.source, pageBlock.block))
                .height(this.inlineImageHeight(token.source, pageBlock.block))
                .objectFit(ImageFit.Contain)
                .draggable(false)
                .alignSelf(token.source.imageAlign === 'super' ? ItemAlign.Start :
                  (token.source.imageAlign === 'middle' ? ItemAlign.Center : ItemAlign.End))
                .onClick((event: ClickEvent) => this.openInlineImage(token.source, event))
            } else if (token.kind === InlineKind.IMAGE) {
              Text('□').fontSize(this.blockBaseFontSize(pageBlock.block))
            } else if (token.ruby.length > 0) {
              Column() {
                Text(token.ruby)
                  .fontSize(this.rubyFontSize())
                  .lineHeight(this.rubyFontSize() * 1.18)
                  .fontColor(this.colors().secondaryText)
                  .textAlign(TextAlign.Center)
                Text(token.text)
                  .fontSize(this.blockBaseFontSize(pageBlock.block))
                  .lineHeight(this.blockBaseLineHeight(pageBlock.block))
                  .fontFamily(pageBlock.block.kind === BlockKind.CODE ? fontFamilyValue('等宽') :
                    fontFamilyValue(this.settings.fontFamily))
                  .fontWeight(pageBlock.block.kind === BlockKind.HEADING ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(token.kind === InlineKind.LINK ? '#5B5FA4' :
                    (token.kind === InlineKind.NOTE ? this.colors().accent : this.colors().text))
                  .textAlign(TextAlign.Center)
              }
              .alignItems(HorizontalAlign.Center)
              .margin({ left: 1, right: 1 })
               .onClick((event: ClickEvent) => {
                 if (token.kind !== InlineKind.TEXT) {
                   this.openSpan(token.source, event);
                }
              })
            } else if (token.space) {
              Text(' ')
                .width(this.blockBaseFontSize(pageBlock.block) * 0.35)
                .fontSize(this.blockBaseFontSize(pageBlock.block))
                .lineHeight(this.blockBaseLineHeight(pageBlock.block))
            } else {
              Text(token.text)
                .fontSize(this.blockBaseFontSize(pageBlock.block))
                .lineHeight(this.blockBaseLineHeight(pageBlock.block))
                .fontFamily(pageBlock.block.kind === BlockKind.CODE ? fontFamilyValue('等宽') :
                  fontFamilyValue(this.settings.fontFamily))
                .fontWeight(pageBlock.block.kind === BlockKind.HEADING ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(token.kind === InlineKind.LINK ? '#5B5FA4' :
                  (token.kind === InlineKind.NOTE ? this.colors().accent : this.colors().text))
                .decoration({
                  type: token.kind === InlineKind.TEXT ? TextDecorationType.None : TextDecorationType.Underline,
                  color: token.kind === InlineKind.LINK ? '#5B5FA4' : this.colors().accent
                })
                 .onClick((event: ClickEvent) => {
                   if (token.kind !== InlineKind.TEXT) {
                     this.openSpan(token.source, event);
                  }
                })
            }
          }, (token: RubyToken, tokenIndex: number) =>
            `${this.pageRenderKey}_${pageBlock.blockIndex}_${pageBlock.charStart}_${lineIndex}_${tokenIndex}_${token.kind}_${token.text.length}_${token.ruby.length}`)
        }
        .width('100%')
      }, (line: RubyToken[], lineIndex: number) =>
        `${this.pageRenderKey}_${pageBlock.blockIndex}_${pageBlock.charStart}_line_${lineIndex}_${line.length}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private textBlock(pageBlock: ReaderPagedBlock) {
    Column() {
      if (this.blockHasRuby(pageBlock.block)) {
        this.rubyTextBlock(pageBlock)
      } else {
      Text() {
        if (pageBlock.charStart === 0 && this.settings.firstLineIndent &&
          pageBlock.block.kind === BlockKind.PARAGRAPH) {
          Span('\u3000\u3000')
        }
        if (pageBlock.charStart === 0 && pageBlock.block.kind === BlockKind.LIST) {
          Span('• ').fontColor(this.colors().accent)
        }
        ForEach(this.buildFragmentRenderPieces(pageBlock),
          (piece: RenderSpanPiece, pieceIndex: number) => {
           if (this.inlineImagePath(piece.source).length > 0) {
             ImageSpan(uriForPath(this.inlineImagePath(piece.source)))
               .width(this.inlineImageWidth(piece.source, pageBlock.block))
               .height(this.inlineImageHeight(piece.source, pageBlock.block))
               .objectFit(ImageFit.Contain)
               .verticalAlign(this.inlineImageAlignment(piece.source))
               .onClick((event: ClickEvent) => this.openInlineImage(piece.source, event))
           } else if (piece.kind === InlineKind.IMAGE) {
             Span('□').fontColor(this.colors().secondaryText)
           } else if (piece.kind === InlineKind.NOTE && piece.text === '注') {
             Span('注')
               .fontSize(this.blockBaseFontSize(pageBlock.block) * 0.74)
               .fontColor(Color.White)
               .fontWeight(FontWeight.Bold)
               .textBackgroundStyle({ color: '#DF3C53', radius: 20 })
               .onClick((event: ClickEvent) => this.openSpan(piece.source, event))
           } else if (piece.kind === InlineKind.NOTE) {
            Span(piece.text.length > 0 ? piece.text : '注')
              .fontColor(this.colors().accent)
              .fontWeight(FontWeight.Medium)
              .decoration({ type: TextDecorationType.Underline, color: this.colors().accent })
              .textBackgroundStyle({ color: piece.highlightColor, radius: 3 })
               .onClick((event: ClickEvent) => {
                 this.openSpan(piece.source, event);
              })
          } else if (piece.kind === InlineKind.LINK) {
            Span(piece.text)
              .fontColor('#5B5FA4')
              .decoration({ type: TextDecorationType.Underline, color: '#5B5FA4' })
              .textBackgroundStyle({ color: piece.highlightColor, radius: 3 })
               .onClick((event: ClickEvent) => {
                 this.openSpan(piece.source, event);
              })
          } else {
            Span(piece.text)
              .fontColor(this.colors().text)
              .decoration({
                type: piece.underline ? TextDecorationType.Underline : TextDecorationType.None,
                color: piece.underlineColor
              })
              .textBackgroundStyle({ color: piece.highlightColor, radius: 3 })
          }
        }, (piece: RenderSpanPiece, pieceIndex: number) =>
          `${pieceIndex}_${piece.kind}_${piece.text.length}_${piece.highlight}_${piece.underline}_${piece.highlightColor}_${piece.underlineColor}_${piece.source.targetChapter}_${piece.source.targetBlock}`)
      }
      .fontSize(pageBlock.block.kind === BlockKind.HEADING ?
        clamp(this.settings.fontSize + (pageBlock.block.level <= 1 ? 8 : (pageBlock.block.level === 2 ? 4 : 2)), 14, 34) :
        (pageBlock.block.kind === BlockKind.CODE ? Math.max(12, this.settings.fontSize - 2) : this.settings.fontSize))
      .lineHeight(pageBlock.block.kind === BlockKind.HEADING ?
        (this.settings.fontSize + 8) * 1.35 : this.settings.fontSize * this.settings.lineHeight)
      .fontFamily(pageBlock.block.kind === BlockKind.CODE ? fontFamilyValue('等宽') :
        fontFamilyValue(this.settings.fontFamily))
      .fontWeight(pageBlock.block.kind === BlockKind.HEADING ? FontWeight.Bold : FontWeight.Normal)
      .textAlign(textAlignValue(textAlignLabel(this.settings.textAlign)))
      .fontColor(this.colors().text)
      .copyOption(CopyOptions.LocalDevice)
      .onTextSelectionChange((start: number, end: number) => {
        this.handleTextSelection(pageBlock, start, end);
      })
      .bindSelectionMenu(TextSpanType.TEXT, this.selectionMenu, TextResponseType.LONG_PRESS)
      .width('100%')
      }

      if (!pageBlock.continuesAfter && this.annotationNoteForBlock(pageBlock.blockIndex).length > 0) {
        Text(`✎ ${this.annotationNoteForBlock(pageBlock.blockIndex)}`)
          .fontSize(12)
          .lineHeight(19)
          .fontColor(this.colors().accent)
          .width('100%')
          .margin({ top: 4 })
      }
    }
    .width('100%')
    .padding({ left: 6, right: 6, top: 5, bottom: 5 })
    .backgroundColor('#00000000')
    .borderRadius(5)
    .border({
      width: { left: pageBlock.block.kind === BlockKind.QUOTE ? 3 : 0 },
      color: this.colors().accent
    })
    .margin({ top: pageBlock.block.kind === BlockKind.HEADING ? 12 : 2, bottom: 3 })
  }

  private imageContainerWidth(): number {
    const margins = this.settings.pageMargin * 2;
    if (this.useTwoColumns()) {
      return Math.max(120, (this.viewWidth - margins - 16) / 2 - 12);
    }
    return Math.max(120, this.viewWidth - margins - 12);
  }

  private imageMaxHeight(): number {
    if (this.isComic()) {
      return Math.max(220, this.viewHeight - 330);
    }
    // Inline illustrations should be large enough to read but leave room for
    // surrounding text. The final dimensions remain capped by both this height
    // and the current reading-column width in fitBlockImage().
    return Math.max(160, Math.min(560, this.viewHeight * 0.68));
  }

  private imageLayoutForBlock(block: PlainBlock): ImageRenderLayout {
    let width = 0;
    let height = 0;
    for (let i = 0; i < this.images.length; i++) {
      if (this.images[i].id === block.imageId) {
        width = this.images[i].width;
        height = this.images[i].height;
        break;
      }
    }
    return chooseImageLayout({
      width: width,
      height: height,
      containerWidth: this.imageContainerWidth(),
      maxHeight: this.imageMaxHeight(),
      inlineMaxPx: this.settings.inlineImageMaxPx,
      isComic: this.isComic(),
      allowInline: true
    });
  }

  private imageHeightsForChapter(chapter: PlainChapter): number[] {
    const heights: number[] = [];
    for (let i = 0; i < chapter.blocks.length; i++) {
      const block = chapter.blocks[i];
      if (block.kind === BlockKind.IMAGE) {
        const layout = this.imageLayoutForBlock(block);
        heights.push(layout.displayHeight +
          (layout.mode === ImageDisplayMode.INLINE ? 34 : 44));
      } else {
        heights.push(0);
      }
    }
    return heights;
  }

  @Builder
  private imageBlock(pageBlock: ReaderPagedBlock) {
    Column() {
      if (this.findImagePath(pageBlock.block.imageId).length > 0) {
        Image(uriForPath(this.findImagePath(pageBlock.block.imageId)))
          .width(this.imageLayoutForBlock(pageBlock.block).displayWidth)
          .height(this.imageLayoutForBlock(pageBlock.block).displayHeight)
          .objectFit(ImageFit.Contain)
          .borderRadius(8)
          .backgroundColor(this.colors().surface)
          .onClick(() => {
            if (this.isComic()) {
              this.openImageSheetForBlock(pageBlock.block);
              this.viewSelectedImage();
            }
          })
          // Image enables its own drag/long-press system gestures by default;
          // a normal-priority `.gesture(LongPressGesture())` loses to them
          // (and to the surrounding Scroll pan), so the custom callback never
          // runs. Disable built-in drag and bind the long press in parallel.
          .draggable(false)
          .parallelGesture(LongPressGesture({ repeat: false, duration: 450 }).onAction(() => {
            this.openImageSheetForBlock(pageBlock.block);
          }))
      } else {
        Text('【图片资源未找到，可能缓存已清理】')
          .fontSize(13)
          .fontColor(this.colors().secondaryText)
          .padding(20)
      }
      Text(pageBlock.block.alt.length > 0 ? `${pageBlock.block.alt} · 长按图片操作` :
        '长按图片可保存、查看大图、复制信息（也可点此）')
        .fontSize(11)
        .fontColor(this.colors().secondaryText)
        .width('100%')
        .textAlign(TextAlign.Center)
        .margin({ top: 4 })
        .onClick(() => {
          this.openImageSheetForBlock(pageBlock.block);
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ top: 8, bottom: 8 })
    .backgroundColor(this.annotationBg(pageBlock.blockIndex))
    .borderRadius(8)
    .margin({ top: 4, bottom: 4 })
  }

  private findImagePath(imageId: string): string {
    for (let i = 0; i < this.images.length; i++) {
      if (this.images[i].id === imageId) {
        return this.images[i].path;
      }
    }
    return '';
  }

  private inlineImagePath(span: InlineSpan): string {
    return span.imageId !== undefined ? this.findImagePath(span.imageId) : '';
  }

  private inlineImageWidth(span: InlineSpan, block: PlainBlock): number {
    return Math.max(1, this.blockBaseFontSize(block) * (span.imageWidthEm ?? 1));
  }

  private inlineImageHeight(span: InlineSpan, block: PlainBlock): number {
    return Math.max(1, this.blockBaseFontSize(block) * (span.imageHeightEm ?? 1));
  }

  private inlineImageAlignment(span: InlineSpan): ImageSpanAlignment {
    if (span.imageAlign === 'baseline') {
      return ImageSpanAlignment.BASELINE;
    }
    if (span.imageAlign === 'text-bottom' || span.imageAlign === 'bottom') {
      return ImageSpanAlignment.BOTTOM;
    }
    if (span.imageAlign === 'super' || span.imageAlign === 'text-top') {
      return ImageSpanAlignment.TOP;
    }
    return ImageSpanAlignment.CENTER;
  }

  private openInlineImage(span: InlineSpan, event: ClickEvent): void {
    if (span.kind === InlineKind.NOTE || span.kind === InlineKind.LINK) {
      this.openSpan(span, event);
    } else if (span.imageId !== undefined) {
      this.lastInteractiveTapAt = Date.now();
      this.openImageSheetForBlock({ kind: BlockKind.IMAGE, level: 0, spans: [], imageId: span.imageId,
        alt: span.imageAlt ?? '', anchorIds: [] });
    }
  }

  @Builder
  private blockView(pageBlock: ReaderPagedBlock) {
    if (pageBlock.block.kind === BlockKind.IMAGE) {
      this.imageBlock(pageBlock)
    } else if (pageBlock.block.kind === BlockKind.SEPARATOR) {
      Divider()
        .color(this.colors().divider)
        .width('50%')
        .margin({ top: 12, bottom: 12 })
    } else {
      this.textBlock(pageBlock)
    }
  }

  @Builder
  private pageColumn(columnIndex: number) {
    Column() {
      // Do NOT pass a blocks array into this @Builder as a parameter. ArkUI
      // partial update does not re-run an unchanged If branch generator, so a
      // by-value array snapshot stays stale even when pageIndex/visibleBlocks
      // change (page number updates, body remains the old page). Reading
      // currentColumns() here makes the ForEach itself depend on the reactive
      // page state and receive the new array on every page turn.
      ForEach(this.currentColumns()[columnIndex], (pageBlock: ReaderPagedBlock) => {
        this.blockView(pageBlock)
      }, (pageBlock: ReaderPagedBlock) =>
        `${this.pageRenderKey}_${this.chapterIndex}_${pageBlock.blockIndex}_${pageBlock.charStart}_${pageBlock.charEnd}`)
    }
    .width('100%')
  }

  @Builder
  private returnBanner() {
    Row() {
      Text(`已跳转到${this.returnLabel}，阅读位置已保留`)
        .fontSize(12)
        .fontColor('#7A4B52')
        .layoutWeight(1)
        .maxLines(2)
      Button('返回原位置')
        .height(30)
        .fontSize(12)
        .backgroundColor('#A96068')
        .fontColor('#FFFFFF')
        .onClick(() => this.restoreReturnPosition())
      Button('关闭')
        .height(30)
        .fontSize(12)
        .backgroundColor('#F5E8E2')
        .fontColor('#6E4E4F')
        .margin({ left: 6 })
        .onClick(() => this.dismissReturn())
    }
    .width('100%')
    .padding({ left: 14, right: 10, top: 6, bottom: 6 })
    .backgroundColor('#F7E1DD')
  }

  @Builder
  private menuButton(label: string, action: () => void) {
    Button(label)
      .width(this.viewWidth >= 600 ? '12.5%' : '25%')
      .height(32)
      .fontSize(12)
      .fontColor(this.colors().text)
      .backgroundColor(this.colors().surface)
      .margin({ bottom: 4 })
      .onClick(() => action())
  }

  @Builder
  private readerControls() {
    Column() {
      Row() {
        Text(`第 ${this.chapterIndex + 1}/${Math.max(1, this.chapterCount())} 章 · 第 ${this.pageIndex + 1}/${Math.max(1, this.pages.length)} 页`)
          .fontSize(11)
          .fontColor(this.colors().secondaryText)
          .layoutWeight(1)
        Text(`${Math.round(this.progressPercent * 100)}% · ${this.currentFormatLabel()}`)
          .fontSize(11)
          .fontColor(this.colors().secondaryText)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4 })
      Row() {
        Row()
          .height(3)
          .width(`${Math.round(this.progressPercent * 100)}%`)
          .backgroundColor(this.colors().accent)
          .borderRadius(2)
      }
      .width('100%')
      .height(3)
      .backgroundColor(this.colors().divider)
      .margin({ left: 16, right: 16, top: 5, bottom: 6 })
      .padding({ left: 0, right: 0 })

      Row() {
        Button('上一页')
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .backgroundColor(this.colors().surface)
          .fontColor(this.colors().text)
          .onClick(() => this.prevPage())
        Button('＋书签')
          .height(38)
          .fontSize(12)
          .backgroundColor(this.colors().surface)
          .fontColor(this.colors().text)
          .margin({ left: 8, right: 8 })
          .onClick(() => this.addCurrentBookmark())
        Button('下一页')
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .backgroundColor(this.colors().accent)
          .fontColor('#FFFFFF')
          .onClick(() => this.nextPage())
      }
      .width('100%')
      .padding({ left: 12, right: 12 })

      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
          this.menuButton('目录', () => {
            this.panelMode = 'toc';
          })
          this.menuButton('书签', () => {
            this.panelMode = 'bookmarks';
          })
          this.menuButton('批注', () => {
            this.panelMode = 'annotations';
          })
          this.menuButton('搜索', () => {
            this.panelMode = 'search';
          })
          this.menuButton('设置', () => {
            this.panelMode = 'settings';
          })
          this.menuButton('转 TXT', () => {
            this.openConversion('convert');
          })
          this.menuButton('拆分', () => {
            this.openSplitPage();
          })
          this.menuButton('BGM', () => {
            this.bgmPanelVisible = true;
          })
          this.menuButton('朗读', () => {
            promptAction.showToast({ message: 'TTS 未接入：当前构建未集成系统语音引擎，朗读已禁用。' });
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 0 })
    }
    .width('100%')
    .backgroundColor(this.colors().surface)
    .border({ width: { top: 1 }, color: this.colors().divider })
  }

  @Builder
  private readingContent() {
    Scroll(this.pageScroller) {
      if (this.currentPage().length === 0) {
        Text('本章没有可显示的内容，可点“下一页”继续。')
          .fontSize(15)
          .fontColor(this.colors().secondaryText)
          .margin({ top: 40 })
      } else if (this.useTwoColumns()) {
        Row() {
          Column() {
            this.pageColumn(0)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Column() {
            this.pageColumn(1)
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          .margin({ left: 16 })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      } else {
        Column() {
          this.pageColumn(0)
        }
        .width('100%')
      }
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: this.settings.pageMargin, right: this.settings.pageMargin, top: 4, bottom: 4 })
    .scrollBar(BarState.Off)
    // ArkUI centers a Scroll child that is shorter than the viewport by
    // default. A short final page therefore appeared in the vertical middle
    // with large blank areas above/below. Keep pages anchored at the top.
    .align(Alignment.TopStart)
    .opacity(this.pageOpacity)
    .translate({ x: this.pageOffsetX })
    .onAreaChange((oldValue: Area, newValue: Area) => {
      this.onReadingAreaChange(newValue);
    })
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down && event.touches.length > 0) {
        this.touchDownX = event.touches[0].x;
        this.touchDownY = event.touches[0].y;
        this.noteUserInteraction();
      } else if ((event.type === TouchType.Move || event.type === TouchType.Up) &&
        this.touchDownX >= 0 && event.touches.length > 0) {
        if (Math.abs(event.touches[0].x - this.touchDownX) > TAP_TOUCH_SLOP_VP ||
          Math.abs(event.touches[0].y - this.touchDownY) > TAP_TOUCH_SLOP_VP) {
          this.lastTouchMoveAt = Date.now();
        }
      }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.touchDownX = -1;
        this.touchDownY = -1;
      }
    })
    .onClick((event: ClickEvent) => {
      this.handleReadingTap(event);
    })
    .parallelGesture(GestureGroup(GestureMode.Parallel,
      TapGesture().onAction((event: GestureEvent) => {
        this.handleReadingGestureTap(event);
      }),
      PanGesture({ fingers: 1, distance: 18 })
        .onActionStart((event: GestureEvent) => {
          this.onReadingSwipeStart(event);
        })
        .onActionUpdate((event: GestureEvent) => {
          this.onReadingSwipeUpdate(event);
        })
        .onActionEnd((event: GestureEvent) => {
          this.handleReadingPan(event);
          this.resetReadingPan();
        })
        .onActionCancel(() => {
          this.resetReadingPan();
        })))
  }

  @Builder
  private fullscreenProgressBar() {
    Column() {
      Row() {
        Row()
          .height(3)
          .width(`${Math.round(this.progressPercent * 100)}%`)
          .backgroundColor(this.colors().accent)
          .borderRadius(2)
      }
      .width('100%')
      .height(3)
      .backgroundColor(this.colors().divider)
      .borderRadius(2)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    .padding({ left: 14, right: 14, bottom: 4 })
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private searchPanelContent() {
    Column() {
      Row({ space: 8 }) {
        TextInput({ text: this.searchQuery, placeholder: '输入关键词，在当前书籍中搜索' })
          .height(38)
          .fontSize(13)
          .backgroundColor('#FFF8F3')
          .layoutWeight(1)
          .onChange((value: string) => {
            this.searchQuery = value;
          })
          .onSubmit(() => {
            this.runReaderSearch();
          })
        Button(this.searching ? '搜索中' : '搜索')
          .height(38)
          .fontSize(12)
          .backgroundColor('#A96068')
          .fontColor('#FFFFFF')
          .enabled(!this.searching)
          .onClick(() => {
            this.runReaderSearch();
          })
      }
      .width('100%')
      Text(`结果上限 500 条 · 搜索异步分块执行${this.searched ? ` · 已搜索“${this.searchQuery.trim()}”` : ''}`)
        .fontSize(11)
        .fontColor('#95857C')
        .width('100%')
        .margin({ top: 6 })
      if (this.searchError.length > 0) {
        Text(this.searchError)
          .fontSize(12)
          .fontColor('#A44750')
          .width('100%')
          .margin({ top: 8 })
      }
      if (this.searching) {
        LoadingProgress()
          .width(36)
          .height(36)
          .color('#A96068')
          .margin({ top: 30 })
      } else if (this.searched && this.searchResults.length === 0) {
        Text('没有找到匹配内容。')
          .fontSize(14)
          .fontColor('#806F66')
          .margin({ top: 26 })
      } else if (this.searchResults.length > 0) {
        List({ space: 8 }) {
          ForEach(this.searchResults, (result: SearchResult, index: number) => {
            ListItem() {
              Column() {
                Text(`${index + 1}. ${result.chapterTitle}`)
                  .fontSize(12)
                  .fontColor('#8A5260')
                  .width('100%')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(result.excerpt)
                  .fontSize(13)
                  .fontColor('#443832')
                  .lineHeight(20)
                  .width('100%')
                  .margin({ top: 4 })
              }
              .width('100%')
              .padding(10)
              .backgroundColor('#FFF8F3')
              .borderRadius(10)
              .onClick(() => this.selectSearchResult(result))
            }
          }, (result: SearchResult) => `${result.chapterIndex}_${result.blockIndex}_${result.matchStart}`)
        }
        .layoutWeight(1)
        .width('100%')
        .margin({ top: 8 })
        .scrollBar(BarState.Auto)
      } else {
        Blank()
      }
      Row() {
        Button('打开全屏搜索页')
          .height(34)
          .fontSize(12)
          .backgroundColor('#F1E4DE')
          .fontColor('#6E4E4F')
          .onClick(() => {
            this.openSearchPage();
          })
      }
      .width('100%')
      .margin({ top: 6 })
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, bottom: 10 })
  }

  @Builder
  private bottomPanel() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.panelMode = '';
        })
      Column() {
        Row() {
          Text(this.panelTitle())
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#302722')
            .layoutWeight(1)
          if (this.panelMode === 'bookmarks') {
            Button('＋当前页书签')
              .height(32)
              .fontSize(12)
              .backgroundColor('#F1E4DE')
              .fontColor('#7A5558')
              .margin({ right: 6 })
              .onClick(() => {
                this.addCurrentBookmark();
              })
          }
          Button('关闭')
            .height(32)
            .fontSize(12)
            .backgroundColor('#F1E4DE')
            .fontColor('#7A5558')
            .onClick(() => {
              this.panelMode = '';
            })
        }
        .width('100%')
        .padding({ left: 16, right: 14, top: 12, bottom: 4 })
        if (this.panelMode === 'toc') {
          Column() {
            TocPanel({
              items: this.tocItems,
              currentChapter: this.chapterIndex,
              onSelect: (item: TocItem) => {
                this.navigateTo(item.chapterIndex, item.blockIndex);
                this.panelMode = '';
              }
            })
          }
          .layoutWeight(1)
          .width('100%')
        } else if (this.panelMode === 'bookmarks') {
          Column() {
            BookmarkPanel({
              bookmarks: this.bookmarks,
              onSelect: (bookmark: Bookmark) => this.selectBookmark(bookmark),
              onDelete: (bookmarkId: string) => {
                this.deleteBookmark(bookmarkId);
              }
            })
          }
          .layoutWeight(1)
          .width('100%')
        } else if (this.panelMode === 'annotations') {
          Column() {
            AnnotationPanel({
              annotations: this.annotations,
              onSelect: (annotation: Annotation) => this.selectAnnotation(annotation),
              onDelete: (annotationId: string) => {
                this.deleteAnnotation(annotationId);
              },
              onRecolor: (annotationId: string, color: string) => {
                this.recolorAnnotation(annotationId, color);
              },
              onExport: () => {
                this.exportReaderBackup();
              },
              onImport: () => {
                this.importReaderBackup();
              }
            })
          }
          .layoutWeight(1)
          .width('100%')
        } else if (this.panelMode === 'search') {
          Column() {
            this.searchPanelContent()
          }
          .layoutWeight(1)
          .width('100%')
        }
      }
      .width('100%')
      .height('80%')
      .backgroundColor('#FFFBF7')
      .borderRadius({ topLeft: 22, topRight: 22 })
      .clip(true)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private annotationEditor() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#77000000')
        .onClick(() => {
          this.annotationEditorVisible = false;
        })
      Column() {
        Row() {
          Text('添加批注')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor('#302722')
            .layoutWeight(1)
          Button('关闭')
            .height(32)
            .fontSize(12)
            .backgroundColor('#F1E4DE')
            .fontColor('#7A5558')
            .onClick(() => {
              this.annotationEditorVisible = false;
            })
        }
        .width('100%')
        Text('长按正文并拖动选择文字，在选区菜单点高亮/下划线/笔记；也可在下方文本框中调整摘录（必须是原段落的连续文字）。')
          .fontSize(11)
          .fontColor('#95857C')
          .width('100%')
          .margin({ top: 6, bottom: 8 })
        Text(`原段落：${snippet(this.annSourceText, 150)}`)
          .fontSize(12)
          .fontColor('#75675F')
          .lineHeight(19)
          .width('100%')
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        TextArea({ text: this.annSelectedText, placeholder: '要标注的摘录文字' })
          .height(82)
          .fontSize(13)
          .width('100%')
          .margin({ top: 8 })
          .onChange((value: string) => {
            this.annSelectedText = value;
          })
        Row({ space: 8 }) {
          Button('高亮')
            .height(32)
            .fontSize(12)
            .backgroundColor(this.annKind === AnnotationKind.HIGHLIGHT ? '#A96068' : '#F4E8E3')
            .fontColor(this.annKind === AnnotationKind.HIGHLIGHT ? '#FFFFFF' : '#6E4E4F')
            .onClick(() => {
              this.annKind = AnnotationKind.HIGHLIGHT;
            })
          Button('下划线')
            .height(32)
            .fontSize(12)
            .backgroundColor(this.annKind === AnnotationKind.UNDERLINE ? '#A96068' : '#F4E8E3')
            .fontColor(this.annKind === AnnotationKind.UNDERLINE ? '#FFFFFF' : '#6E4E4F')
            .onClick(() => {
              this.annKind = AnnotationKind.UNDERLINE;
            })
          Button('笔记')
            .height(32)
            .fontSize(12)
            .backgroundColor(this.annKind === AnnotationKind.NOTE ? '#A96068' : '#F4E8E3')
            .fontColor(this.annKind === AnnotationKind.NOTE ? '#FFFFFF' : '#6E4E4F')
            .onClick(() => {
              this.annKind = AnnotationKind.NOTE;
            })
        }
        .width('100%')
        .margin({ top: 8 })
        Text('批注颜色（保存后也可点击批注卡片里的色点更改）')
          .fontSize(12)
          .fontColor('#75675F')
          .width('100%')
          .margin({ top: 8 })
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
          ForEach(ANNOTATION_COLOR_OPTIONS, (option: AnnotationColorOption) => {
            Row() {
              Row()
                .width(28)
                .height(28)
                .borderRadius(14)
                .backgroundColor(option.hex)
                .border({
                  width: this.annColor.toUpperCase() === option.hex ? 3 : 0,
                  color: '#3A2B27'
                })
              Text(option.name)
                .fontSize(10)
                .fontColor(this.annColor.toUpperCase() === option.hex ? '#3A2B27' : '#8A7B72')
                .margin({ left: 4 })
            }
            .padding({ left: 2, right: 6, top: 2, bottom: 2 })
            .margin({ right: 6, bottom: 6 })
            .onClick(() => {
              this.annColor = option.hex;
            })
          }, (option: AnnotationColorOption) => option.hex)
        }
        .width('100%')
        TextArea({ text: this.annNote, placeholder: '笔记（可选）' })
          .height(70)
          .fontSize(13)
          .width('100%')
          .margin({ top: 8 })
          .onChange((value: string) => {
            this.annNote = value;
          })
        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(38)
            .backgroundColor('#F1E4DE')
            .fontColor('#6E4E4F')
            .onClick(() => {
              this.annotationEditorVisible = false;
            })
          Button('保存批注')
            .layoutWeight(1)
            .height(38)
            .backgroundColor('#A96068')
            .fontColor('#FFFFFF')
            .onClick(() => {
              this.saveAnnotation();
            })
        }
        .width('100%')
        .margin({ top: 10 })
      }
      .width('90%')
      .padding(18)
      .backgroundColor('#FFFBF7')
      .borderRadius(18)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      Column() {
        if (this.barsVisible) {
          this.topBar()
        }
        if (this.returnActive) {
          this.returnBanner()
        }
        this.readingContent()
        if (this.barsVisible) {
          this.readerControls()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors().background)

      if (!this.barsVisible && !this.loading && this.errorText.length === 0) {
        this.fullscreenProgressBar()
      }

      if (this.loading) {
        Column() {
          LoadingProgress()
            .width(42)
            .height(42)
            .color('#A96068')
          Text(this.loadingMessage)
            .fontSize(14)
            .fontColor(this.colors().text)
            .margin({ top: 10 })
          Button('取消加载')
            .height(36)
            .fontSize(13)
            .backgroundColor(this.colors().surface)
            .fontColor(this.colors().text)
            .margin({ top: 14 })
            .onClick(() => this.cancelLoading())
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.colors().background)
      }

      if (!this.loading && this.errorText.length > 0) {
        Column() {
          Text('无法打开书籍')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor('#3A2F2A')
          Text(this.errorText)
            .fontSize(14)
            .fontColor('#7C5A5A')
            .lineHeight(22)
            .textAlign(TextAlign.Center)
            .margin({ top: 10, left: 28, right: 28 })
          Row({ space: 10 }) {
            Button('重试')
              .height(40)
              .backgroundColor('#A96068')
              .fontColor('#FFFFFF')
              .onClick(() => {
                this.initialize();
              })
            Button('返回书架')
              .height(40)
              .backgroundColor('#F0E2DB')
              .fontColor('#6E4E4F')
              .onClick(() => {
                router.back();
              })
          }
          .margin({ top: 18 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.colors().background)
      }

      if (this.isBottomPanel()) {
        this.bottomPanel()
      }

      if (this.panelMode === 'settings') {
        ReaderSettingsPanel({
          visible: true,
          settings: this.settings,
          onChange: (settings: ReaderSettings) => {
            this.applySettings(settings);
          },
          onClose: () => {
            this.panelMode = '';
          }
        })
      }

      if (this.notePopupVisible) {
        NotePopup({
          visible: true,
          notes: this.notePopupNotes,
          index: this.notePopupIndex,
          anchorY: this.noteAnchorY,
          viewportHeight: this.readerHeight,
          iconReference: this.noteFromIcon,
          panelColor: this.colors().surface,
          foreground: this.colors().text,
          muted: this.colors().secondaryText,
          onClose: () => {
            this.notePopupVisible = false;
          },
          onPrev: () => {
            this.notePopupIndex = Math.max(0, this.notePopupIndex - 1);
          },
          onNext: () => {
            this.notePopupIndex = Math.min(this.notePopupNotes.length - 1, this.notePopupIndex + 1);
          }
        })
      }

      if (this.annotationEditorVisible) {
        this.annotationEditor()
      }

      if (this.imageSheetVisible) {
        ImageActionSheet({
          visible: true,
          fileName: this.selectedImageName,
          originalHref: this.selectedImageHref,
          localPath: this.selectedImagePath,
          onClose: () => this.closeImageSheet(),
          onView: () => this.viewSelectedImage(),
          onSave: () => {
            this.saveSelectedImage();
          },
          onCopyInfo: () => {
            this.copySelectedImageInfo();
          },
          onCopyName: () => {
            this.copySelectedImageName();
          },
          onSaveToAlbum: () => {
            this.saveSelectedImageToAlbum();
          },
          onShare: () => {
            this.shareSelectedImage();
          },
          onUnavailable: (message: string) => this.showImageUnavailable(message)
        })
      }

      if (this.viewerVisible) {
        ImageViewer({
          visible: true,
          imagePath: this.viewerPath,
          fileName: this.viewerName,
          onClose: () => {
            this.viewerVisible = false;
          }
        })
      }

      if (this.bgmPanelVisible) {
        BgmPanel({
          visible: true,
          onClose: () => {
            this.bgmPanelVisible = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldArea: Area, area: Area) => {
      const globalY = area.globalPosition.y;
      const top = globalY === undefined ? 0 : parseFloat(globalY.toString());
      const height = parseFloat(area.height.toString());
      if (isFinite(top) && isFinite(height) && height > 0) {
        if (height !== this.readerHeight || top !== this.readerWindowTop) {
          this.notePopupVisible = false;
        }
        this.readerWindowTop = top;
        this.readerHeight = height;
      }
    })
  }
}
