import {
  BlockKind,
  InlineSpan,
  PagedBlock,
  PageFragment,
  PlainBlock,
  PlainChapter,
  ReadingPage,
  ReaderSettings
} from '../model/Models';
import { plainBlockText } from '../parser/DocumentBuilder';
import {
  absoluteOffsetAtBlockTextOffset,
  chapterCharRange,
  ReadingCharIndex
} from './ReadingPosition';

// ---------------------------------------------------------------------------
// Legacy whole-block pagination helpers
//
// These remain until the Reader is switched to paginateChapterFragments in a
// later integration round. Existing tests use them as a baseline. New code
// must use the fragment API below.
// ---------------------------------------------------------------------------

export function blockEstimateHeight(block: PlainBlock, charsPerLine: number,
  settings: ReaderSettings): number {
  const baseLineHeight = Math.max(16, settings.fontSize * settings.lineHeight);
  let rubyExtra = 0;
  for (let i = 0; i < block.spans.length; i++) {
    const ruby = block.spans[i].ruby;
    if (ruby !== undefined && ruby.length > 0) {
      rubyExtra = Math.max(10, Math.round(settings.fontSize * 0.56)) * 1.18;
      break;
    }
  }
  if (block.kind === BlockKind.IMAGE) {
    // Legacy whole-block estimate. New layout uses real dimensions through
    // paginateChapterFragments().
    return 340;
  }
  if (block.kind === BlockKind.SEPARATOR) {
    return 25;
  }
  const text = plainBlockText(block);
  if (block.kind === BlockKind.CODE) {
    const lines = text.split('\n');
    let lineCount = 0;
    for (let i = 0; i < lines.length; i++) {
      lineCount += Math.max(1, Math.ceil(lines[i].length / Math.max(4, charsPerLine)));
    }
    return Math.max(1, lineCount) * baseLineHeight + 15;
  }
  const cpl = Math.max(4, charsPerLine);
  if (block.kind === BlockKind.HEADING) {
    const headingFont = Math.min(34, Math.max(14,
      settings.fontSize + (block.level <= 1 ? 8 : (block.level === 2 ? 4 : 2))));
    const headingLineHeight = (settings.fontSize + 8) * 1.35;
    const headingCharsPerLine = Math.max(4,
      Math.floor(cpl * settings.fontSize / Math.max(12, headingFont)));
    const lines = Math.max(1, Math.ceil(text.length / headingCharsPerLine));
    return lines * headingLineHeight + 25 + rubyExtra;
  }
  const sourceLines = text.split('\n');
  let wrappedLines = 0;
  for (let i = 0; i < sourceLines.length; i++) {
    wrappedLines += Math.max(1, Math.ceil(sourceLines[i].length / cpl));
  }
  // Text block padding (5+5) + margins (2+3) = 15vp.
  return Math.max(1, wrappedLines) * baseLineHeight + 15 + rubyExtra;
}

export function blockEstimateLines(block: PlainBlock, charsPerLine: number): number {
  if (block.kind === BlockKind.IMAGE) {
    return 11;
  }
  if (block.kind === BlockKind.SEPARATOR) {
    return 1;
  }
  const text = plainBlockText(block);
  if (block.kind === BlockKind.CODE) {
    return Math.max(1, text.split('\n').length);
  }
  const extra = block.kind === BlockKind.HEADING ? 2 : 1;
  return Math.max(extra, Math.ceil(text.length / Math.max(4, charsPerLine)) + extra);
}

// Whole-block pagination used by the pre-fragment Reader until it is wired to
// the new API. It deliberately remains unchanged for a stable comparison
// baseline; the new implementation is paginateChapterFragments().
export function paginateChapter(chapter: PlainChapter, settings: ReaderSettings,
  viewWidth: number, viewHeight: number): PagedBlock[][] {
  const gutter = settings.twoColumn && viewWidth >= 640 ? 16 : 0;
  const columns = settings.twoColumn && viewWidth >= 640 ? 2 : 1;
  const usableWidth = Math.max(180, viewWidth - settings.pageMargin * 2 - gutter * (columns - 1));
  const columnWidth = usableWidth / columns;
  const charsPerLine = Math.max(8, Math.floor(columnWidth / Math.max(12, settings.fontSize)));
  const usableHeight = Math.max(120, viewHeight - 8);
  const capacity = usableHeight * columns;
  const pages: PagedBlock[][] = [];
  let current: PagedBlock[] = [];
  let used = 0;
  for (let i = 0; i < chapter.blocks.length; i++) {
    const block = chapter.blocks[i];
    const weight = blockEstimateHeight(block, charsPerLine, settings);
    if (current.length > 0 && used + weight > capacity) {
      pages.push(current);
      current = [];
      used = 0;
    }
    current.push({ blockIndex: i, block: block });
    used += weight;
  }
  if (current.length > 0) {
    pages.push(current);
  }
  if (pages.length === 0) {
    pages.push([]);
  }
  return pages;
}

// ---------------------------------------------------------------------------
// Character-addressable fragment pagination (v1.4.0)
// ---------------------------------------------------------------------------

export interface TextLineSlice {
  start: number;
  end: number;
}

interface PageGeometry {
  columnCount: number;
  columnWidth: number;
  columnHeight: number;
  innerWidth: number;
}

interface BlockTextMetrics {
  fontSize: number;
  lineHeight: number; // includes ruby allowance for each wrapped line
  overhead: number; // block padding + vertical margins, per rendered fragment
  charsPerLine: number;
}

const TEXT_BLOCK_OVERHEAD: number = 15; // padding 5+5 + margins 2+3
const HEADING_BLOCK_OVERHEAD: number = 25; // padding 10 + margins 15
const SEPARATOR_HEIGHT: number = 25;

function pageGeometry(settings: ReaderSettings, viewWidth: number, viewHeight: number): PageGeometry {
  const twoColumns = settings.twoColumn && viewWidth >= 640;
  const columnCount = twoColumns ? 2 : 1;
  const gutter = twoColumns ? 16 : 0;
  const usableWidth = Math.max(180, viewWidth - settings.pageMargin * 2 - gutter * (columnCount - 1));
  const columnWidth = usableWidth / columnCount;
  return {
    columnCount: columnCount,
    columnWidth: columnWidth,
    columnHeight: Math.max(120, viewHeight - 8),
    innerWidth: Math.max(100, columnWidth - 12)
  };
}

function blockHasRuby(block: PlainBlock): boolean {
  for (let i = 0; i < block.spans.length; i++) {
    const ruby = block.spans[i].ruby;
    if (ruby !== undefined && ruby.length > 0) {
      return true;
    }
  }
  return false;
}

function blockFontSize(block: PlainBlock, settings: ReaderSettings): number {
  if (block.kind === BlockKind.HEADING) {
    return Math.min(34, Math.max(14,
      settings.fontSize + (block.level <= 1 ? 8 : (block.level === 2 ? 4 : 2))));
  }
  if (block.kind === BlockKind.CODE) {
    return Math.max(12, settings.fontSize - 2);
  }
  return settings.fontSize;
}

function blockLineHeight(block: PlainBlock, settings: ReaderSettings): number {
  if (block.kind === BlockKind.HEADING) {
    return (settings.fontSize + 8) * 1.35;
  }
  // The Reader's Text lineHeight uses settings.fontSize for CODE too (only the
  // fontSize is reduced for monospace code).
  return settings.fontSize * settings.lineHeight;
}

function blockTextMetrics(block: PlainBlock, settings: ReaderSettings, innerWidth: number): BlockTextMetrics {
  const fontSize = blockFontSize(block, settings);
  let lineHeight = blockLineHeight(block, settings);
  if (blockHasRuby(block)) {
    lineHeight += Math.max(10, Math.round(settings.fontSize * 0.56)) * 1.18;
  }
  return {
    fontSize: fontSize,
    lineHeight: lineHeight,
    overhead: block.kind === BlockKind.HEADING ? HEADING_BLOCK_OVERHEAD : TEXT_BLOCK_OVERHEAD,
    charsPerLine: Math.max(4, Math.floor(innerWidth / Math.max(10, fontSize)))
  };
}

function isHighSurrogate(code: number): boolean {
  return code >= 0xD800 && code <= 0xDBFF;
}

function isLowSurrogate(code: number): boolean {
  return code >= 0xDC00 && code <= 0xDFFF;
}

// Splits text into contiguous visual lines covering the entire raw text,
// including line-break characters. Wrapped lines never split a UTF-16
// surrogate pair unless a single code point exceeds the line capacity.
export function buildTextLineSlices(text: string, charsPerLine: number,
  firstLineCapacity: number = -1): TextLineSlice[] {
  const cpl = Math.max(1, Math.floor(charsPerLine));
  const slices: TextLineSlice[] = [];
  if (text.length === 0) {
    slices.push({ start: 0, end: 0 });
    return slices;
  }
  let cursor = 0;
  let firstLine = true;
  while (cursor < text.length) {
    const newline = text.indexOf('\n', cursor);
    const segmentEnd = newline >= 0 ? newline + 1 : text.length;
    let part = cursor;
    while (part < segmentEnd) {
      const capacity = firstLine && firstLineCapacity >= 1 ?
        Math.max(1, Math.floor(firstLineCapacity)) : cpl;
      let end = Math.min(segmentEnd, part + capacity);
      if (end < segmentEnd && end > part + 1 &&
        isHighSurrogate(text.charCodeAt(end - 1)) && isLowSurrogate(text.charCodeAt(end))) {
        end--;
      }
      if (end <= part) {
        end = Math.min(segmentEnd, part + capacity);
      }
      slices.push({ start: part, end: end });
      firstLine = false;
      part = end;
    }
    cursor = segmentEnd;
  }
  return slices;
}

export function buildInlineImageLineSlices(block: PlainBlock, text: string, capacity: number,
  firstCapacity: number): TextLineSlice[] {
  const widths = new Map<number, number>();
  let offset = 0;
  for (let i = 0; i < block.spans.length; i++) {
    const span = block.spans[i];
    if (span.imageWidthEm !== undefined && span.text.length === 1) {
      widths.set(offset, span.imageWidthEm);
    }
    offset += span.text.length;
  }
  if (widths.size === 0) {
    return buildTextLineSlices(text, capacity, firstCapacity);
  }
  const lines: TextLineSlice[] = [];
  let start = 0;
  let used = 0;
  let limit = firstCapacity;
  let pos = 0;
  while (pos < text.length) {
    const length = isHighSurrogate(text.charCodeAt(pos)) && isLowSurrogate(text.charCodeAt(pos + 1)) ? 2 : 1;
    const width = widths.get(pos) ?? 1;
    if (text.charAt(pos) === '\n') {
      lines.push({ start: start, end: pos + 1 });
      start = pos + 1;
      used = 0;
      limit = capacity;
    } else {
      if (pos > start && used + width > limit) {
        lines.push({ start: start, end: pos });
        start = pos;
        used = 0;
        limit = capacity;
      }
      used += width;
    }
    pos += length;
  }
  if (start < text.length) {
    lines.push({ start: start, end: text.length });
  }
  return lines;
}

function estimateImageBlockHeight(blockIndex: number, imageHeights: number[] | undefined,
  columnHeight: number): number {
  if (imageHeights !== undefined && blockIndex >= 0 && blockIndex < imageHeights.length) {
    const supplied = imageHeights[blockIndex];
    if (supplied > 0) {
      return supplied;
    }
  }
  // Fallback until ImageLayoutRule (or the Reader) supplies a real height.
  return Math.min(Math.max(180, columnHeight * 0.55), 340);
}

function peekNextMinimumHeight(chapter: PlainChapter, nextIndex: number, settings: ReaderSettings,
  innerWidth: number, imageHeights: number[] | undefined, columnHeight: number): number {
  if (nextIndex < 0 || nextIndex >= chapter.blocks.length) {
    return 0;
  }
  const next = chapter.blocks[nextIndex];
  if (next.kind === BlockKind.IMAGE) {
    return estimateImageBlockHeight(nextIndex, imageHeights, columnHeight);
  }
  if (next.kind === BlockKind.SEPARATOR) {
    return SEPARATOR_HEIGHT;
  }
  const metrics = blockTextMetrics(next, settings, innerWidth);
  const nextFirstCapacity = (next.kind === BlockKind.PARAGRAPH && settings.firstLineIndent) ||
    next.kind === BlockKind.LIST ? Math.max(1, metrics.charsPerLine - 2) : metrics.charsPerLine;
  const lines = buildTextLineSlices(plainBlockText(next), metrics.charsPerLine, nextFirstCapacity);
  const linesToKeep = Math.min(2, lines.length);
  return linesToKeep * metrics.lineHeight + metrics.overhead;
}

// Slices a block's inline spans to a raw character interval without changing
// its kind or offsets relative to the ORIGINAL block. Annotations continue to
// address the original block text; the Reader subtracts fragment.charStart
// when it builds render pieces for a sliced fragment.
export function sliceFragmentBlock(block: PlainBlock, charStart: number, charEnd: number): PlainBlock {
  if (block.kind === BlockKind.IMAGE) {
    return block;
  }
  const textLength = plainBlockText(block).length;
  const start = Math.max(0, Math.min(textLength, charStart));
  const end = Math.max(start, Math.min(textLength, charEnd));
  if (start === 0 && end === textLength) {
    return block;
  }
  const spans: InlineSpan[] = [];
  let cursor = 0;
  for (let i = 0; i < block.spans.length; i++) {
    const span = block.spans[i];
    const length = span.text.length;
    const spanStart = cursor;
    const spanEnd = cursor + length;
    cursor = spanEnd;
    if (spanEnd <= start || spanStart >= end) {
      continue;
    }
    const localStart = Math.max(0, start - spanStart);
    const localEnd = Math.min(length, end - spanStart);
    if (localEnd <= localStart) {
      continue;
    }
    spans.push({
      kind: span.kind,
      text: span.text.substring(localStart, localEnd),
      href: span.href,
      noteId: span.noteId,
      noteCandidate: span.noteCandidate,
      targetChapter: span.targetChapter,
      targetBlock: span.targetBlock,
      ruby: span.ruby,
      imageId: span.imageId,
      imageAlt: span.imageAlt,
      imageWidthEm: span.imageWidthEm,
      imageHeightEm: span.imageHeightEm,
      imageAlign: span.imageAlign
    });
  }
  return {
    kind: block.kind,
    level: block.level,
    spans: spans,
    imageId: block.imageId,
    alt: block.alt,
    anchorIds: block.anchorIds
  };
}

// Fragment-based pagination. Every original block's raw text is covered
// exactly once, in order, by fragments; a fragment is a contiguous [charStart,
// charEnd) slice. Paragraphs/headings/code can continue on the next column or
// page. Image and separator blocks stay atomic. Only a single unit taller than
// an empty column (e.g. an extreme image) can overflow its column/page.
export function paginateChapterFragments(chapter: PlainChapter, index: ReadingCharIndex,
  settings: ReaderSettings, viewWidth: number, viewHeight: number,
  imageHeights?: number[]): ReadingPage[] {
  const geometry = pageGeometry(settings, viewWidth, viewHeight);
  const columnHeight = geometry.columnHeight;
  const columns: PageFragment[][] = [];
  let current: PageFragment[] = [];
  let used = 0;

  const finishColumn = (): void => {
    if (current.length > 0) {
      columns.push(current);
      current = [];
      used = 0;
    }
  };

  for (let i = 0; i < chapter.blocks.length; i++) {
    const block = chapter.blocks[i];
    const blockText = plainBlockText(block);

    if (block.kind === BlockKind.IMAGE || block.kind === BlockKind.SEPARATOR) {
      const height = block.kind === BlockKind.SEPARATOR ?
        SEPARATOR_HEIGHT : estimateImageBlockHeight(i, imageHeights, columnHeight);
      if (used > 0 && used + height > columnHeight) {
        finishColumn();
      }
      current.push({
        blockIndex: i,
        block: block,
        charStart: 0,
        charEnd: blockText.length,
        continuesBefore: false,
        continuesAfter: false
      });
      used += height;
      if (used >= columnHeight) {
        finishColumn();
      }
      continue;
    }

    const metrics = blockTextMetrics(block, settings, geometry.innerWidth);
    // The renderer prepends two full-width spaces for an indented paragraph,
    // or "• " for a list, on the first visual line of a block only. Counting
    // those two glyph widths prevents the first line from wrapping one extra
    // line and the page from ending early (or overflowing) compared with the
    // real Text layout.
    const firstLineCapacity = ((block.kind === BlockKind.PARAGRAPH && settings.firstLineIndent) ||
      block.kind === BlockKind.LIST) ? Math.max(1, metrics.charsPerLine - 2) : metrics.charsPerLine;
    const lines = buildInlineImageLineSlices(block, blockText, metrics.charsPerLine, firstLineCapacity);
    let lineOffset = 0;
    while (lineOffset < lines.length) {
      const available = columnHeight - used;
      const capacityLines = Math.floor((available - metrics.overhead) / metrics.lineHeight);
      if (used > 0 && capacityLines <= 0) {
        finishColumn();
        continue;
      }
      const remainingLines = lines.length - lineOffset;
      // Always fill every line that fits in the current column. Older guards
      // pushed a whole paragraph/heading to the next page to avoid widows or
      // keep a heading with its following paragraph; that left large blank
      // regions at the page bottom. The page boundary now lands after the
      // last displayable character of the last line that fits.
      const take = Math.min(remainingLines, Math.max(1, capacityLines));
      const start = lines[lineOffset].start;
      const end = lines[lineOffset + take - 1].end;
      current.push({
        blockIndex: i,
        block: block,
        charStart: start,
        charEnd: end,
        continuesBefore: start > 0,
        continuesAfter: end < blockText.length
      });
      used += take * metrics.lineHeight + metrics.overhead;
      lineOffset += take;
      if (lineOffset < lines.length && used >= columnHeight) {
        finishColumn();
      }
    }
  }
  finishColumn();
  if (columns.length === 0) {
    columns.push([]);
  }

  const pages: ReadingPage[] = [];
  const fallbackChapterStart = chapterStartCharOffset(index, chapter.index);
  for (let c = 0; c < columns.length; c += geometry.columnCount) {
    const pageColumns: PageFragment[][] = [];
    for (let k = 0; k < geometry.columnCount; k++) {
      pageColumns.push(c + k < columns.length ? columns[c + k] : []);
    }
    let startAbsolute = -1;
    let endAbsolute = -1;
    for (let k = 0; k < pageColumns.length; k++) {
      const column = pageColumns[k];
      for (let f = 0; f < column.length; f++) {
        const fragment = column[f];
        const fragmentText = plainBlockText(fragment.block);
        const absoluteStart = absoluteOffsetAtBlockTextOffset(index, chapter.index,
          fragment.blockIndex, fragmentText, fragment.charStart);
        const absoluteEnd = absoluteOffsetAtBlockTextOffset(index, chapter.index,
          fragment.blockIndex, fragmentText, fragment.charEnd);
        if (startAbsolute < 0) {
          startAbsolute = absoluteStart;
        }
        endAbsolute = absoluteEnd;
      }
    }
    if (startAbsolute < 0) {
      startAbsolute = fallbackChapterStart;
    }
    if (endAbsolute < 0) {
      endAbsolute = startAbsolute;
    }
    pages.push({
      columns: pageColumns,
      charRange: { start: startAbsolute, end: Math.max(startAbsolute, endAbsolute) }
    });
  }
  return pages;
}

function chapterStartCharOffset(index: ReadingCharIndex, chapterIndex: number): number {
  const range = chapterCharRange(index, chapterIndex);
  return range !== undefined ? range.start : 0;
}

// Returns the page whose countable char range contains `charOffset`. At an
// exact boundary the next page wins (its range contains the offset), and an
// end-of-book offset maps to the last page. Returns -1 for no pages.
export function findPageIndexForCharOffset(pages: ReadingPage[], charOffset: number): number {
  if (pages.length === 0) {
    return -1;
  }
  for (let i = 0; i < pages.length; i++) {
    if (pages[i].charRange.end > charOffset) {
      return i;
    }
  }
  return pages.length - 1;
}

// Finds the fragment covering an original block's raw text offset. When a
// block appears in several fragments, the returned page is the one containing
// the requested offset (not necessarily the block's first page).
export function findPageForBlockTextOffset(pages: ReadingPage[], blockIndex: number,
  rawTextOffset: number): number {
  for (let p = 0; p < pages.length; p++) {
    const columns = pages[p].columns;
    for (let c = 0; c < columns.length; c++) {
      for (let f = 0; f < columns[c].length; f++) {
        const fragment = columns[c][f];
        if (fragment.blockIndex === blockIndex &&
          rawTextOffset >= fragment.charStart && rawTextOffset < fragment.charEnd) {
          return p;
        }
      }
    }
  }
  // An anchor at the exact end of a block may equal charEnd (exclusive).
  for (let p = 0; p < pages.length; p++) {
    const columns = pages[p].columns;
    for (let c = 0; c < columns.length; c++) {
      for (let f = 0; f < columns[c].length; f++) {
        const fragment = columns[c][f];
        if (fragment.blockIndex === blockIndex &&
          rawTextOffset === fragment.charEnd) {
          return p;
        }
      }
    }
  }
  return -1;
}

export function fragmentCount(pages: ReadingPage[]): number {
  let count = 0;
  for (let p = 0; p < pages.length; p++) {
    for (let c = 0; c < pages[p].columns.length; c++) {
      count += pages[p].columns[c].length;
    }
  }
  return count;
}
