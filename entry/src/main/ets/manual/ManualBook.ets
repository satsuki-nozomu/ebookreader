import {
  Annotation,
  AnnotationKind,
  Bookmark,
  PlainDocument
} from '../model/Models';
import { plainBlockText } from '../parser/DocumentBuilder';
import { snippet } from '../common/Util';

export const MANUAL_BOOK_TITLE: string = '食用指北';
export const MANUAL_BOOK_FILE_NAME: string = '食用指北.epub';
export const MANUAL_RAWFILE_PATH: string = 'manual_shizhi_zhibei.epub';
export const MANUAL_SEED_KEY: string = 'manual_book_seed_v141';
export const LEGACY_MANUAL_SEED_KEYS: string[] = [
  'manual_book_seed_v110',
  'manual_book_seed_v120',
  'manual_book_seed_v130',
  'manual_book_seed_v140'
];
export const MANUAL_BOOK_VERSION: string = '1.4.1';

interface ManualAnnotationSpec {
  key: string;
  anchor: string;
  kind: AnnotationKind;
  note: string;
  color: string;
}

interface ManualBookmarkSpec {
  key: string;
  anchor: string;
  title: string;
}

interface ManualTextLocation {
  chapterIndex: number;
  blockIndex: number;
  start: number;
  end: number;
  chapterTitle: string;
  blockText: string;
}

const ANNOTATION_SPECS: ManualAnnotationSpec[] = [
  {
    key: 'highlight',
    anchor: '高亮由《食用指北》预置',
    kind: AnnotationKind.HIGHLIGHT,
    note: '',
    color: '#DDBD4A'
  },
  {
    key: 'underline',
    anchor: '下划线由《食用指北》预置',
    kind: AnnotationKind.UNDERLINE,
    note: '',
    color: '#6CAEDB'
  },
  {
    key: 'note',
    anchor: '笔记由《食用指北》预置',
    kind: AnnotationKind.NOTE,
    note: '预置笔记：长按普通正文并拖选文字，可以创建自己的高亮、下划线和笔记；这条批注可在“批注”面板删除或导出。',
    color: '#AD8BD8'
  }
];

const BOOKMARK_SPECS: ManualBookmarkSpec[] = [
  { key: 'convert', anchor: '转 TXT 与选项说明', title: '转 TXT 与选项说明' },
  { key: 'changelog', anchor: '更新日志', title: '更新日志' }
];

function locateAnchor(document: PlainDocument, anchor: string): ManualTextLocation | undefined {
  for (let c = 0; c < document.chapters.length; c++) {
    const chapter = document.chapters[c];
    for (let b = 0; b < chapter.blocks.length; b++) {
      const text = plainBlockText(chapter.blocks[b]);
      const index = text.indexOf(anchor);
      if (index >= 0) {
        return {
          chapterIndex: c,
          blockIndex: b,
          start: index,
          end: index + anchor.length,
          chapterTitle: chapter.title,
          blockText: text
        };
      }
    }
  }
  return undefined;
}

export function buildManualAnnotations(bookId: string, document: PlainDocument, now: number): Annotation[] {
  const result: Annotation[] = [];
  for (let i = 0; i < ANNOTATION_SPECS.length; i++) {
    const spec = ANNOTATION_SPECS[i];
    const located = locateAnchor(document, spec.anchor);
    if (located === undefined) {
      continue;
    }
    result.push({
      id: `manual_ann_${spec.key}_v110`,
      bookId: bookId,
      chapterIndex: located.chapterIndex,
      blockIndex: located.blockIndex,
      startOffset: located.start,
      endOffset: located.end,
      selectedText: spec.anchor,
      kind: spec.kind,
      note: spec.note,
      color: spec.color,
      createdAt: now
    });
  }
  return result;
}

export function buildManualBookmarks(bookId: string, document: PlainDocument, now: number): Bookmark[] {
  const result: Bookmark[] = [];
  for (let i = 0; i < BOOKMARK_SPECS.length; i++) {
    const spec = BOOKMARK_SPECS[i];
    const located = locateAnchor(document, spec.anchor);
    if (located === undefined) {
      continue;
    }
    result.push({
      id: `manual_bm_${spec.key}_v110`,
      bookId: bookId,
      chapterIndex: located.chapterIndex,
      blockIndex: located.blockIndex,
      chapterTitle: located.chapterTitle,
      excerpt: snippet(located.blockText, 60),
      createdAt: now
    });
  }
  return result;
}
