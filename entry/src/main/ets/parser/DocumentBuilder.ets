import {
  Book,
  BookFormat,
  BookMetadata,
  BlockKind,
  Diagnostic,
  DiagnosticLevel,
  ImageAsset,
  InlineKind,
  InlineSpan,
  NoteItem,
  PlainBlock,
  PlainChapter,
  PlainDocument,
  ResolvedLink,
  TocItem
} from '../model/Models';

export interface AnchorPoint {
  chapterIndex: number;
  blockIndex: number;
}

export function textSpan(text: string): InlineSpan {
  return {
    kind: InlineKind.TEXT,
    text: text,
    href: '',
    noteId: '',
    noteCandidate: false,
    targetChapter: -1,
    targetBlock: -1
  };
}

export function linkSpan(text: string, href: string, noteCandidate: boolean = false): InlineSpan {
  return {
    kind: InlineKind.LINK,
    text: text,
    href: href,
    noteId: '',
    noteCandidate: noteCandidate,
    targetChapter: -1,
    targetBlock: -1
  };
}

export function noteSpan(text: string, noteId: string): InlineSpan {
  return {
    kind: InlineKind.NOTE,
    text: text,
    href: '',
    noteId: noteId,
    noteCandidate: true,
    targetChapter: -1,
    targetBlock: -1
  };
}

export function emptyBlock(kind: BlockKind): PlainBlock {
  return {
    kind: kind,
    level: 0,
    spans: [],
    imageId: '',
    alt: '',
    anchorIds: []
  };
}

export function textBlock(text: string, kind: BlockKind = BlockKind.PARAGRAPH, level: number = 0): PlainBlock {
  const block = emptyBlock(kind);
  block.level = level;
  block.spans = [textSpan(text)];
  return block;
}

export function plainBlockText(block: PlainBlock): string {
  if (block.kind === BlockKind.IMAGE) {
    return block.alt.length > 0 ? `[图片：${block.alt}]` : '[图片]';
  }
  let text = '';
  for (let i = 0; i < block.spans.length; i++) {
    text += block.spans[i].text;
  }
  return text;
}

export function anchorHref(chapterIndex: number, anchorId: string = ''): string {
  return anchorId.length > 0 ? `@chapter:${chapterIndex}#${anchorId}` : `@chapter:${chapterIndex}`;
}

export function safeDecodeUriComponent(value: string): string {
  try {
    return decodeURIComponent(value);
  } catch (error) {
    return value;
  }
}

export class ParsedDocumentBuilder {
  chapters: PlainChapter[] = [];
  toc: TocItem[] = [];
  notes: NoteItem[] = [];
  images: ImageAsset[] = [];
  diagnostics: Diagnostic[] = [];
  anchors: Map<string, AnchorPoint> = new Map<string, AnchorPoint>();

  addChapter(title: string, level: number = 1): number {
    const index = this.chapters.length;
    this.chapters.push({
      index: index,
      title: title.trim().length > 0 ? title.trim() : `第 ${index + 1} 节`,
      level: level < 1 ? 1 : level,
      blocks: []
    });
    return index;
  }

  addBlock(chapterIndex: number, kind: BlockKind, spans: InlineSpan[], level: number = 0,
    imageId: string = '', alt: string = '', anchorIds: string[] = []): number {
    const chapter = this.chapters[chapterIndex];
    const blockIndex = chapter.blocks.length;
    const block: PlainBlock = {
      kind: kind,
      level: level,
      spans: spans,
      imageId: imageId,
      alt: alt,
      anchorIds: anchorIds
    };
    chapter.blocks.push(block);
    for (let i = 0; i < anchorIds.length; i++) {
      this.registerAnchor(chapterIndex, anchorIds[i], blockIndex);
    }
    return blockIndex;
  }

  addParagraph(chapterIndex: number, text: string, kind: BlockKind = BlockKind.PARAGRAPH,
    level: number = 0, anchorIds: string[] = []): number {
    const block = emptyBlock(kind);
    block.level = level;
    block.spans = [textSpan(text)];
    block.anchorIds = anchorIds;
    const blockIndex = this.chapters[chapterIndex].blocks.length;
    this.chapters[chapterIndex].blocks.push(block);
    for (let i = 0; i < anchorIds.length; i++) {
      this.registerAnchor(chapterIndex, anchorIds[i], blockIndex);
    }
    return blockIndex;
  }

  addHeading(chapterIndex: number, text: string, level: number = 1): number {
    return this.addParagraph(chapterIndex, text, BlockKind.HEADING, level);
  }

  addImage(chapterIndex: number, asset: ImageAsset, alt: string = '', anchorIds: string[] = []): number {
    this.ensureImage(asset);
    return this.addBlock(chapterIndex, BlockKind.IMAGE, [], 0, asset.id, alt.length > 0 ? alt : asset.alt, anchorIds);
  }

  ensureImage(asset: ImageAsset): void {
    for (let i = 0; i < this.images.length; i++) {
      if (this.images[i].id === asset.id) {
        return;
      }
    }
    this.images.push(asset);
  }

  addNote(note: NoteItem): void {
    const existing = this.findNote(note.id);
    if (existing === undefined) {
      this.notes.push(note);
    }
  }

  findNote(noteId: string): NoteItem | undefined {
    for (let i = 0; i < this.notes.length; i++) {
      if (this.notes[i].id === noteId) {
        return this.notes[i];
      }
    }
    return undefined;
  }

  registerAnchor(chapterIndex: number, anchorId: string, blockIndex: number): void {
    if (anchorId.length === 0) {
      return;
    }
    const scoped = `${chapterIndex}#${anchorId}`;
    this.anchors.set(scoped, { chapterIndex: chapterIndex, blockIndex: blockIndex });
    if (!this.anchors.has(anchorId)) {
      this.anchors.set(anchorId, { chapterIndex: chapterIndex, blockIndex: blockIndex });
    }
  }

  findAnchor(anchorId: string, preferredChapter: number = -1): AnchorPoint | undefined {
    if (preferredChapter >= 0) {
      const exact = this.anchors.get(`${preferredChapter}#${anchorId}`);
      if (exact !== undefined) {
        return exact;
      }
    }
    const direct = this.anchors.get(anchorId);
    if (direct !== undefined) {
      return direct;
    }
    let found: AnchorPoint | undefined = undefined;
    this.anchors.forEach((point: AnchorPoint, key: string) => {
      if (found === undefined) {
        if (key.endsWith(`#${anchorId}`)) {
          found = point;
        }
      }
    });
    return found;
  }

  addDiagnostic(level: DiagnosticLevel, code: string, message: string): void {
    this.diagnostics.push({ level: level, code: code, message: message });
  }

  setTocFromChapters(): void {
    this.toc = tocFromChapters(this.chapters);
  }

  private resolveTarget(span: InlineSpan, fromChapter: number): AnchorPoint | undefined {
    const href = span.href.trim();
    if (href.length === 0) {
      return undefined;
    }
    if (href.startsWith('@chapter:')) {
      const rest = href.substring('@chapter:'.length);
      const hash = rest.indexOf('#');
      const chapterPart = hash >= 0 ? rest.substring(0, hash) : rest;
      const chapterIndex = parseInt(chapterPart, 10);
      if (isNaN(chapterIndex) || chapterIndex < 0 || chapterIndex >= this.chapters.length) {
        return undefined;
      }
      if (hash >= 0) {
        const anchor = this.findAnchor(safeDecodeUriComponent(rest.substring(hash + 1)), chapterIndex);
        if (anchor !== undefined) {
          return anchor;
        }
      }
      return { chapterIndex: chapterIndex, blockIndex: 0 };
    }
    if (href.startsWith('#')) {
      return this.findAnchor(safeDecodeUriComponent(href.substring(1)), fromChapter);
    }
    const direct = this.anchors.get(href);
    if (direct !== undefined) {
      return direct;
    }
    if (href.indexOf('#') >= 0) {
      return this.findAnchor(safeDecodeUriComponent(href.substring(href.lastIndexOf('#') + 1)), fromChapter);
    }
    return undefined;
  }

  private noteIdAt(point: AnchorPoint, citation: string): string {
    let fallback = '';
    for (let i = 0; i < this.notes.length; i++) {
      const note = this.notes[i];
      if (note.chapterIndex === point.chapterIndex && note.blockIndex === point.blockIndex) {
        if (citation.length > 0 && note.citation === citation) {
          return note.id;
        }
        if (fallback.length === 0) {
          fallback = note.id;
        }
      }
    }
    return fallback;
  }

  private noteForHref(href: string, fromChapter: number): NoteItem | undefined {
    const trimmed = href.trim();
    if (trimmed.indexOf('#') < 0) {
      return undefined;
    }
    const fragment = safeDecodeUriComponent(trimmed.substring(trimmed.lastIndexOf('#') + 1));
    if (fragment.length === 0) {
      return undefined;
    }
    let targetChapter = fromChapter;
    if (trimmed.startsWith('@chapter:')) {
      const rest = trimmed.substring('@chapter:'.length);
      const hash = rest.indexOf('#');
      targetChapter = parseInt(hash >= 0 ? rest.substring(0, hash) : rest, 10);
    }
    let fallback: NoteItem | undefined = undefined;
    for (let i = 0; i < this.notes.length; i++) {
      const note = this.notes[i];
      const id = note.id;
      const matched = id === fragment || id.endsWith(`#${fragment}`) || id.endsWith(`:${fragment}`) ||
        id.endsWith(`/${fragment}`);
      if (!matched) {
        continue;
      }
      if (note.chapterIndex === targetChapter) {
        return note;
      }
      if (fallback === undefined) {
        fallback = note;
      }
    }
    return fallback;
  }

  private autoCreateNote(span: InlineSpan, point: AnchorPoint): string {
    const targetBlock = this.chapters[point.chapterIndex].blocks[point.blockIndex];
    let body = plainBlockText(targetBlock).trim();
    body = body.replace(/\s*[↩⏎↑]\s*$/g, '').trim();
    if (body.length === 0) {
      return '';
    }
    if (targetBlock.kind === BlockKind.LIST) {
      body = `• ${body}`;
    }
    let noteId = '';
    for (let i = 0; i < this.notes.length; i++) {
      if (this.notes[i].chapterIndex === point.chapterIndex && this.notes[i].blockIndex === point.blockIndex) {
        noteId = this.notes[i].id;
        break;
      }
    }
    if (noteId.length === 0) {
      noteId = `auto_${point.chapterIndex}_${point.blockIndex}_${this.notes.length}`;
      this.notes.push({
        id: noteId,
        title: span.text.length > 0 ? `注释 ${span.text}` : '注释',
        source: `${this.chapters[point.chapterIndex].title} · 文内注释链接`,
        body: body,
        citation: span.text,
        chapterIndex: point.chapterIndex,
        blockIndex: point.blockIndex
      });
    }
    return noteId;
  }

  // Resolves canonical internal targets and turns footnote-like links into
  // NOTE spans whenever a note exists or a note-like anchor target is found.
  finalizeLinks(): void {
    for (let c = 0; c < this.chapters.length; c++) {
      const blocks = this.chapters[c].blocks;
      for (let b = 0; b < blocks.length; b++) {
        const spans = blocks[b].spans;
        for (let s = 0; s < spans.length; s++) {
          const span = spans[s];
          if (span.kind === InlineKind.TEXT) {
            continue;
          }
          let target: AnchorPoint | undefined = undefined;
          if (span.href.length > 0) {
            target = this.resolveTarget(span, c);
          }
          const hrefNote = this.noteForHref(span.href, c);
          if (hrefNote !== undefined) {
            span.kind = InlineKind.NOTE;
            span.noteId = hrefNote.id;
            if (hrefNote.chapterIndex >= 0) {
              span.targetChapter = hrefNote.chapterIndex;
              span.targetBlock = hrefNote.blockIndex;
            } else if (target !== undefined) {
              span.targetChapter = target.chapterIndex;
              span.targetBlock = target.blockIndex;
            }
            continue;
          }
          if (target !== undefined) {
            span.targetChapter = target.chapterIndex;
            span.targetBlock = target.blockIndex;
          }
          let noteId: string = span.noteId;
          if (span.kind === InlineKind.NOTE) {
            const prefilled = this.findNote(noteId);
            if (prefilled !== undefined) {
              span.targetChapter = prefilled.chapterIndex;
              span.targetBlock = prefilled.blockIndex;
              if (span.text.length === 0) {
                span.text = prefilled.citation.length > 0 ? prefilled.citation : '注';
              }
            } else if (target !== undefined && noteId.length === 0) {
              noteId = this.noteIdAt(target, span.text);
              if (noteId.length === 0) {
                noteId = this.autoCreateNote(span, target);
              }
              if (noteId.length > 0) {
                span.noteId = noteId;
              }
            }
            continue;
          }
          // LINK span: first try an explicitly pre-filled note id.
          if (noteId.length > 0 && this.findNote(noteId) !== undefined) {
            const stored = this.findNote(noteId) as NoteItem;
            span.kind = InlineKind.NOTE;
            span.targetChapter = stored.chapterIndex;
            span.targetBlock = stored.blockIndex;
            continue;
          }
          if (target !== undefined) {
            const atTarget = this.noteIdAt(target, span.text);
            if (atTarget.length > 0) {
              span.kind = InlineKind.NOTE;
              span.noteId = atTarget;
              continue;
            }
            if (span.noteCandidate && !(target.chapterIndex === c && target.blockIndex === b)) {
              const created = this.autoCreateNote(span, target);
              if (created.length > 0) {
                span.kind = InlineKind.NOTE;
                span.noteId = created;
              }
            }
          }
        }
      }
    }
  }

  build(metadata: BookMetadata): PlainDocument {
    this.finalizeLinks();
    metadata.chapterCount = this.chapters.length;
    metadata.imageCount = this.images.length;
    let words = 0;
    for (let c = 0; c < this.chapters.length; c++) {
      for (let b = 0; b < this.chapters[c].blocks.length; b++) {
        words += plainBlockText(this.chapters[c].blocks[b]).replace(/\s+/g, '').length;
      }
    }
    metadata.wordCount = words;
    return {
      metadata: metadata,
      chapters: this.chapters,
      toc: this.toc.length > 0 ? this.toc : tocFromChapters(this.chapters),
      notes: this.notes,
      images: this.images,
      diagnostics: this.diagnostics
    };
  }
}

export function tocFromChapters(chapters: PlainChapter[]): TocItem[] {
  const roots: TocItem[] = [];
  const stack: TocItem[] = [];
  for (let i = 0; i < chapters.length; i++) {
    const chapter = chapters[i];
    const level = Math.max(1, chapter.level);
    while (stack.length > 0 && stack[stack.length - 1].level >= level) {
      stack.pop();
    }
    const item: TocItem = {
      id: `toc_${i}`,
      title: chapter.title,
      level: level,
      chapterIndex: i,
      blockIndex: chapter.blocks.length > 0 && chapter.blocks[0].kind === BlockKind.HEADING ? 0 : 0,
      children: []
    };
    if (stack.length > 0) {
      stack[stack.length - 1].children.push(item);
    } else {
      roots.push(item);
    }
    stack.push(item);
  }
  return roots;
}

export function flattenToc(items: TocItem[], result: TocItem[] = []): TocItem[] {
  for (let i = 0; i < items.length; i++) {
    result.push(items[i]);
    flattenToc(items[i].children, result);
  }
  return result;
}

export function makeEmptyMetadata(format: BookFormat, title: string): BookMetadata {
  return {
    format: format,
    title: title,
    author: '',
    language: '',
    description: '',
    publisher: '',
    identifier: '',
    coverPath: '',
    chapterCount: 0,
    wordCount: 0,
    imageCount: 0
  };
}

// Generic link resolution used by BaseParser.resolveLink. Internal hrefs use
// the canonical "@chapter:<index>#<anchor>" / "#<anchor>" forms.
export function resolveLinkInDocument(document: PlainDocument, href: string,
  fromChapter: number = -1): ResolvedLink {
  const result: ResolvedLink = {
    ok: false,
    href: href,
    chapterIndex: -1,
    blockIndex: -1,
    noteId: '',
    error: ''
  };
  let anchorId = '';
  let chapterIndex = fromChapter;
  const trimmed = href.trim();
  if (trimmed.startsWith('@chapter:')) {
    const rest = trimmed.substring('@chapter:'.length);
    const hash = rest.indexOf('#');
    chapterIndex = parseInt(hash >= 0 ? rest.substring(0, hash) : rest, 10);
    if (hash >= 0) {
      anchorId = safeDecodeUriComponent(rest.substring(hash + 1));
    }
  } else if (trimmed.startsWith('#')) {
    anchorId = safeDecodeUriComponent(trimmed.substring(1));
  } else {
    result.error = '不是可解析的内部链接';
    return result;
  }
  if (isNaN(chapterIndex) || chapterIndex < 0 || chapterIndex >= document.chapters.length) {
    result.error = '链接目标章节不存在';
    return result;
  }
  let blockIndex = 0;
  if (anchorId.length > 0) {
    let found = false;
    for (let c = 0; c < document.chapters.length && !found; c++) {
      if (c !== chapterIndex) {
        continue;
      }
      const blocks = document.chapters[c].blocks;
      for (let b = 0; b < blocks.length; b++) {
        if (blocks[b].anchorIds.indexOf(anchorId) >= 0) {
          blockIndex = b;
          found = true;
          break;
        }
      }
    }
    if (!found) {
      result.error = '链接定位符不存在';
      return result;
    }
  }
  result.ok = true;
  result.chapterIndex = chapterIndex;
  result.blockIndex = blockIndex;
  for (let i = 0; i < document.notes.length; i++) {
    const note = document.notes[i];
    if (note.chapterIndex === chapterIndex && note.blockIndex === blockIndex) {
      result.noteId = note.id;
      break;
    }
  }
  return result;
}
