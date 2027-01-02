import {
  BlockKind,
  BookMetadata,
  DiagnosticLevel,
  ImageAsset,
  InlineKind,
  InlineSpan,
  NoteItem,
  PlainBlock,
  PlainChapter,
  PlainDocument
} from '../model/Models';
import { ConversionOptions } from '../model/Options';
import { formatDisplayName } from '../parser/ParserRegistry';
import { plainBlockText } from '../parser/DocumentBuilder';
import { findNoteById, renderNoteSpan } from './NoteInlineProcessor';

export interface RenderUnit {
  chapterIndex: number;
  blockIndex: number;
  block: PlainBlock;
}

export interface RenderStats {
  text: string;
  unresolvedNotes: number;
  unresolvedMarkers: string[];
}

function findImage(document: PlainDocument, imageId: string): ImageAsset | undefined {
  for (let i = 0; i < document.images.length; i++) {
    if (document.images[i].id === imageId) {
      return document.images[i];
    }
  }
  return undefined;
}

function renderBlockText(document: PlainDocument, block: PlainBlock, options: ConversionOptions,
  unresolvedMarkers: string[]): string {
  if (block.kind === BlockKind.IMAGE) {
    if (!options.imagePlaceholders) {
      return '';
    }
    let label = block.alt.trim();
    if (label.length === 0) {
      const asset = findImage(document, block.imageId);
      label = asset !== undefined ? asset.fileName : '图片';
    }
    return `【图片：${label}】`;
  }
  let text = '';
  for (let i = 0; i < block.spans.length; i++) {
    const span = block.spans[i];
    if (span.kind === InlineKind.NOTE) {
      const note = findNoteById(document.notes, span.noteId);
      const rendered = renderNoteSpan(span, options, note);
      text += rendered.text;
      if (!rendered.resolved) {
        unresolvedMarkers.push(span.text.length > 0 ? span.text : '[注]');
      }
    } else if (span.kind === InlineKind.IMAGE) {
      if (options.imagePlaceholders) {
        const alt = span.imageAlt !== undefined ? span.imageAlt.trim() : '';
        text += `【图片：${alt.length > 0 ? alt : '图片'}】`;
      }
    } else {
      text += span.text;
      if (span.ruby !== undefined) {
        const reading = span.ruby.trim();
        if (reading.length > 0) {
          // Ruby is rendered above the base text in the reader. TXT cannot
          // carry ruby positioning, so preserve the reading directly after
          // its base: 幻想杀手（Imagine Breaker）.
          text += `（${reading}）`;
        }
      }
    }
  }
  if (block.kind === BlockKind.LIST && text.trim().length > 0) {
    return `• ${text}`;
  }
  return text;
}

function unresolvedBlock(markers: string[]): string {
  if (markers.length === 0) {
    return '';
  }
  const lines: string[] = ['【注释】'];
  for (let i = 0; i < markers.length; i++) {
    lines.push(`${markers[i]}（注释定位失败）`);
  }
  return lines.join('\n');
}

// Renders a contiguous run of canonical blocks. Chapter separators and the
// chapter-end fallback 【注释】 section are handled here, so conversion and
// splitting share exactly the same note-inline rules.
export function renderUnits(document: PlainDocument, units: RenderUnit[], options: ConversionOptions,
  insertChapterSeparators: boolean = true): RenderStats {
  const groupTexts: string[] = [];
  let groupParts: string[] = [];
  let groupMarkers: string[] = [];
  let currentChapter = -1;
  const allUnresolved: string[] = [];
  let unresolvedCount = 0;

  const flushGroup = (): void => {
    let groupText = groupParts.join('\n\n').trim();
    const notesBlock = unresolvedBlock(groupMarkers);
    if (notesBlock.length > 0) {
      groupText = groupText.length > 0 ? `${groupText}\n\n${notesBlock}` : notesBlock;
    }
    if (groupText.length > 0) {
      groupTexts.push(groupText);
    }
    groupParts = [];
    groupMarkers = [];
  };

  for (let i = 0; i < units.length; i++) {
    const unit = units[i];
    if (unit.chapterIndex !== currentChapter) {
      if (currentChapter >= 0) {
        flushGroup();
      }
      currentChapter = unit.chapterIndex;
    }
    const markers: string[] = [];
    let blockText = renderBlockText(document, unit.block, options, markers);
    if (blockText.trim().length === 0) {
      continue;
    }
    if (unit.block.kind === BlockKind.HEADING) {
      blockText = blockText.trim();
    } else {
      blockText = blockText.trim();
    }
    groupParts.push(blockText);
    for (let m = 0; m < markers.length; m++) {
      groupMarkers.push(markers[m]);
      allUnresolved.push(markers[m]);
      unresolvedCount++;
    }
  }
  if (currentChapter >= 0) {
    flushGroup();
  }
  const separator = insertChapterSeparators ? options.chapterSeparator : '\n\n';
  return {
    text: groupTexts.join(separator).trim(),
    unresolvedNotes: unresolvedCount,
    unresolvedMarkers: allUnresolved
  };
}

export function allDocumentUnits(document: PlainDocument): RenderUnit[] {
  const units: RenderUnit[] = [];
  for (let c = 0; c < document.chapters.length; c++) {
    const blocks = document.chapters[c].blocks;
    for (let b = 0; b < blocks.length; b++) {
      units.push({ chapterIndex: c, blockIndex: b, block: blocks[b] });
    }
  }
  return units;
}

export function renderMetadataHeader(metadata: BookMetadata): string {
  const lines: string[] = [];
  if (metadata.title.trim().length > 0) {
    lines.push(`书名：${metadata.title.trim()}`);
  }
  if (metadata.author.trim().length > 0) {
    lines.push(`作者：${metadata.author.trim()}`);
  }
  lines.push(`格式：${formatDisplayName(metadata.format)}`);
  if (metadata.language.trim().length > 0) {
    lines.push(`语言：${metadata.language.trim()}`);
  }
  if (metadata.publisher.trim().length > 0) {
    lines.push(`出版：${metadata.publisher.trim()}`);
  }
  return lines.join('\n');
}

export function renderTocText(document: PlainDocument): string {
  const lines: string[] = ['目录'];
  for (let i = 0; i < document.chapters.length; i++) {
    const chapter = document.chapters[i];
    const indent = '  '.repeat(Math.max(0, Math.min(5, chapter.level - 1)));
    lines.push(`${indent}${i + 1}. ${chapter.title.replace(/\s+/g, ' ').trim()}`);
  }
  return lines.join('\n');
}

export function renderDocumentText(document: PlainDocument, options: ConversionOptions): RenderStats {
  const units = allDocumentUnits(document);
  const body = renderUnits(document, units, options, true);
  const prefixes: string[] = [];
  if (options.includeMetadata) {
    prefixes.push(renderMetadataHeader(document.metadata));
  }
  if (options.includeToc && document.chapters.length > 0) {
    prefixes.push(renderTocText(document));
  }
  let text = body.text;
  if (prefixes.length > 0) {
    text = `${prefixes.join('\n\n')}\n\n${text}`;
  }
  text = text.trim();
  if (text.length > 0) {
    text += '\n';
  }
  return {
    text: text,
    unresolvedNotes: body.unresolvedNotes,
    unresolvedMarkers: body.unresolvedMarkers
  };
}

export function trailingUnstructuredText(block: PlainBlock): string {
  return plainBlockText(block);
}
