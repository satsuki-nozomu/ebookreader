import { ParserContext } from './FormatParser';
import {
  ParsedDocumentBuilder,
  linkSpan,
  makeEmptyMetadata,
  textSpan,
  plainBlockText
} from './DocumentBuilder';
import { addImageByHref } from './ResourceHelper';
import { InlineImageStyles, InlineImageStyle } from './InlineImageStyle';
import { XmlNode, xmlLocalName } from './XmlDom';
import {
  BlockKind,
  BookFormat,
  DiagnosticLevel,
  ImageAsset,
  InlineKind,
  InlineSpan,
  NoteItem,
  PlainChapter,
  PlainDocument
} from '../model/Models';
import { snippet } from '../common/Util';

export type HtmlLinkMapper = (rawHref: string, chapterIndex: number) => string;

export interface HtmlExtractorSettings {
  baseDir: string;
  createChaptersFromHeadings: boolean;
  linkMapper?: HtmlLinkMapper;
  noteIdPrefix: string;
  imageStyles?: InlineImageStyles;
}

interface InlineCollectResult {
  spans: InlineSpan[];
  images: ImageAsset[];
  anchors: string[];
}

const SKIPPED_TAGS: string[] = [
  'script', 'style', 'noscript', 'template', 'head', 'title', 'meta', 'link', 'base'
];

const INLINE_TAGS: string[] = [
  'a', 'span', 'strong', 'b', 'em', 'i', 'u', 's', 'del', 'ins', 'small', 'sub', 'sup',
  'code', 'kbd', 'mark', 'abbr', 'cite', 'q', 'time', 'label', 'br', 'img', 'image', 'ruby',
  'rt', 'rp', 'wbr', 'font'
];

const CONTAINER_TAGS: string[] = [
  'html', 'body', 'div', 'section', 'article', 'main', 'header', 'footer', 'aside', 'nav',
  'ul', 'ol', 'dl', 'figure', 'details', 'fieldset'
];

const DIRECT_BLOCK_TAGS: string[] = [
  'p', 'li', 'dt', 'dd', 'blockquote', 'pre', 'table', 'thead', 'tbody', 'tfoot', 'tr', 'td', 'th',
  'figcaption', 'center'
];

function isHeadingTag(tag: string): boolean {
  return tag.length === 2 && tag.charAt(0) === 'h' && tag.charAt(1) >= '1' && tag.charAt(1) <= '6';
}

function isSkipped(tag: string): boolean {
  return SKIPPED_TAGS.indexOf(tag) >= 0;
}

function isInlineTag(tag: string): boolean {
  return INLINE_TAGS.indexOf(tag) >= 0;
}

function isContainerTag(tag: string): boolean {
  return CONTAINER_TAGS.indexOf(tag) >= 0;
}

function isDirectBlockTag(tag: string): boolean {
  return DIRECT_BLOCK_TAGS.indexOf(tag) >= 0 || isHeadingTag(tag);
}

function containsBlockChild(node: XmlNode): boolean {
  for (let i = 0; i < node.children.length; i++) {
    const child = node.children[i];
    if (child.isText()) {
      continue;
    }
    const tag = child.local();
    if (isDirectBlockTag(tag) || isContainerTag(tag)) {
      return true;
    }
    if (containsBlockChild(child)) {
      return true;
    }
  }
  return false;
}

function normalizeText(raw: string): string {
  return raw.replace(/\r\n/g, '\n').replace(/\r/g, '\n').replace(/\u00A0/g, ' ')
    .replace(/[ \t\f\v]+/g, ' ').replace(/\n[ \t]+/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
}

function looksLikeNoteCitation(label: string, href: string): boolean {
  const flat = label.trim();
  const marker = /^[\[\(（【]?\s*(\d+|[ivxlcdmIVXLCDM]+|[*†‡§]+)\s*[\]\)）】]?$/.test(flat) ||
    flat.indexOf('注') >= 0;
  const target = href.toLowerCase();
  return marker && (target.indexOf('fn') >= 0 || target.indexOf('note') >= 0 ||
    target.indexOf('foot') >= 0 || target.indexOf('endnote') >= 0);
}

function appendTextToSpans(spans: InlineSpan[], text: string, href: string, noteCandidate: boolean): void {
  if (text.length === 0) {
    return;
  }
  if (spans.length > 0) {
    const last = spans[spans.length - 1];
    const lastHasRuby = last.ruby !== undefined && last.ruby.length > 0;
    if (href.length === 0 && last.kind === InlineKind.TEXT && !lastHasRuby) {
      last.text += text;
      return;
    }
    if (href.length > 0 && last.kind === InlineKind.LINK && last.imageId === undefined && last.href === href &&
      last.noteCandidate === noteCandidate && !lastHasRuby) {
      last.text += text;
      return;
    }
  }
  spans.push(href.length > 0 ? linkSpan(text, href, noteCandidate) : textSpan(text));
}

export function tidyInlineSpans(spans: InlineSpan[]): InlineSpan[] {
  const kept: InlineSpan[] = [];
  for (let i = 0; i < spans.length; i++) {
    const span = spans[i];
    if (span.kind === InlineKind.IMAGE) {
      const imageCopy: InlineSpan = {
        kind: InlineKind.IMAGE,
        text: span.text,
        href: '',
        noteId: '',
        noteCandidate: false,
        targetChapter: -1,
        targetBlock: -1,
        imageId: span.imageId !== undefined ? span.imageId : '',
        imageAlt: span.imageAlt !== undefined ? span.imageAlt : '',
        imageWidthEm: span.imageWidthEm,
        imageHeightEm: span.imageHeightEm,
        imageAlign: span.imageAlign
      };
      kept.push(imageCopy);
      continue;
    }
    if (span.kind === InlineKind.NOTE) {
      if (span.text.length === 0) {
        span.text = '注';
      }
      kept.push(span);
      continue;
    }
    let text = span.text.replace(/\r\n/g, '\n').replace(/\r/g, '\n').replace(/\u00A0/g, ' ')
      .replace(/[ \t\f\v]+/g, ' ');
    if (text.length === 0) {
      continue;
    }
    if (kept.length === 0) {
      text = text.replace(/^ +/, '');
    } else {
      const previous = kept[kept.length - 1];
      if (previous.text.endsWith(' ') || previous.text.endsWith('\n')) {
        text = text.replace(/^ +/, '');
      }
    }
    if (text.length === 0) {
      continue;
    }
    const copy: InlineSpan = {
      kind: span.kind,
      text: text,
      href: span.href,
      noteId: span.noteId,
      noteCandidate: span.noteCandidate,
      targetChapter: span.targetChapter,
      targetBlock: span.targetBlock,
      imageId: span.imageId,
      imageAlt: span.imageAlt,
      imageWidthEm: span.imageWidthEm,
      imageHeightEm: span.imageHeightEm,
      imageAlign: span.imageAlign
    };
    if (span.ruby !== undefined) {
      const ruby = span.ruby.replace(/\s+/g, ' ').trim();
      if (ruby.length > 0) {
        copy.ruby = ruby;
      }
    }
    kept.push(copy);
  }
  while (kept.length > 0) {
    const last = kept[kept.length - 1];
    last.text = last.text.replace(/[ \t]+$/g, '');
    if (last.text.length > 0 || last.kind === InlineKind.NOTE || last.kind === InlineKind.IMAGE) {
      break;
    }
    kept.pop();
  }
  if (kept.length > 0) {
    kept[0].text = kept[0].text.replace(/^\n+/, '');
  }
  return kept;
}

function spansToPlainText(spans: InlineSpan[]): string {
  let text = '';
  for (let i = 0; i < spans.length; i++) {
    text += spans[i].text;
  }
  return text;
}

export class HtmlExtractor {
  private builder: ParsedDocumentBuilder;
  private context: ParserContext;
  private settings: HtmlExtractorSettings;
  private imageStyles: InlineImageStyles;
  currentChapter: number = -1;

  constructor(builder: ParsedDocumentBuilder, context: ParserContext, settings: HtmlExtractorSettings) {
    this.builder = builder;
    this.context = context;
    this.settings = settings;
    this.imageStyles = settings.imageStyles !== undefined ? settings.imageStyles : new InlineImageStyles();
  }

  private ensureChapter(): number {
    if (this.currentChapter < 0 || this.currentChapter >= this.builder.chapters.length) {
      this.currentChapter = this.builder.addChapter('开篇', 1);
      this.builder.addHeading(this.currentChapter, '开篇', 1);
    }
    return this.currentChapter;
  }

  private noteLikeId(element: XmlNode): string {
    const id = element.attr('id').trim();
    if (id.length === 0) {
      return '';
    }
    const tag = element.local();
    if (tag === 'a' || tag === 'span') {
      return '';
    }
    const semantic = `${element.attr('epub:type')} ${element.attr('type')} ${element.attr('role')}`.toLowerCase();
    const classes = element.attr('class').toLowerCase();
    const className = /(^|\s)(footnote|endnote|rearnote|note|footnotes|endnotes|notes)(\s|$)/.test(classes);
    const idName = /(^|[-_:])(fn|footnote|endnote|rearnote|note)[-_:]?[a-z0-9]+$/i.test(id);
    const semanticNote = semantic.indexOf('footnote') >= 0 || semantic.indexOf('endnote') >= 0 ||
      semantic.indexOf('rearnote') >= 0 || /(^|\s)note(\s|$)/.test(semantic);
    if (semanticNote || (className && (tag === 'aside' || tag === 'div' || tag === 'section' ||
      tag === 'li' || tag === 'p')) || (idName && (tag === 'aside' || tag === 'li' || tag === 'p' ||
      tag === 'div' || tag === 'section'))) {
      return id;
    }
    return '';
  }

  private extractNote(element: XmlNode, anchorId: string, chapter: number): void {
    let body = normalizeText(element.textContent());
    const listItems = element.descendants('li');
    // Preserve simple footnote lists instead of concatenating their entries.
    if (listItems.length > 0 && listItems.map((item: XmlNode): string => item.textContent()).join('')
      .replace(/\s/g, '') === body.replace(/\s/g, '')) {
      body = listItems.map((item: XmlNode): string => `• ${normalizeText(item.textContent())}`).join('\n');
    }
    body = body.replace(/\s*[↩⏎↑]\s*$/g, '').trim();
    if (body.length === 0) {
      return;
    }
    const markerMatch = body.match(/^[\[\(（【]?\s*(\d+|[ivxlcdmIVXLCDM]+|[*†‡§]+)\s*[\]\)）】]?[\s.、:：-]*/);
    const citation = markerMatch !== null ? markerMatch[1] : anchorId;
    const noteId = `${this.settings.noteIdPrefix}${anchorId}`;
    this.builder.addNote({
      id: noteId,
      title: `注释 ${citation}`,
      source: this.context.bookTitle.length > 0 ? '文内脚注' : '文内脚注',
      body: body,
      citation: citation,
      chapterIndex: chapter,
      blockIndex: -1
    });
  }

  private attachAnchorToFirstBlock(chapter: number, beforeCount: number, anchorId: string): void {
    if (chapter < 0 || chapter >= this.builder.chapters.length || anchorId.length === 0) {
      return;
    }
    const blocks = this.builder.chapters[chapter].blocks;
    if (blocks.length <= beforeCount) {
      return;
    }
    const blockIndex = beforeCount;
    if (blocks[blockIndex].anchorIds.indexOf(anchorId) < 0) {
      blocks[blockIndex].anchorIds.push(anchorId);
      this.builder.registerAnchor(chapter, anchorId, blockIndex);
    }
  }

  private addInlineCollected(chapter: number, kind: BlockKind, result: InlineCollectResult,
    extraAnchors: string[], level: number = 0, forceBlock: boolean = false): number {
    const spans = tidyInlineSpans(result.spans);
    const pendingAnchors: string[] = [];
    for (let i = 0; i < extraAnchors.length; i++) {
      if (extraAnchors[i].length > 0 && pendingAnchors.indexOf(extraAnchors[i]) < 0) {
        pendingAnchors.push(extraAnchors[i]);
      }
    }
    for (let i = 0; i < result.anchors.length; i++) {
      if (result.anchors[i].length > 0 && pendingAnchors.indexOf(result.anchors[i]) < 0) {
        pendingAnchors.push(result.anchors[i]);
      }
    }

    let firstBlockIndex = -1;
    let textRun: InlineSpan[] = [];
    const addTextRun = (): void => {
      if (textRun.length === 0) {
        return;
      }
      const blockIndex = this.builder.addBlock(chapter, kind, textRun, level, '', '', pendingAnchors.slice());
      if (firstBlockIndex < 0) {
        firstBlockIndex = blockIndex;
      }
      pendingAnchors.length = 0;
      textRun = [];
    };

    const hasText = spans.some((span: InlineSpan): boolean =>
      span.kind !== InlineKind.IMAGE && span.text.trim().length > 0);
    let previousWasImage = false;
    for (let i = 0; i < spans.length; i++) {
      const span = spans[i];
      if (span.kind !== InlineKind.IMAGE || (hasText && span.imageWidthEm !== undefined)) {
        if (previousWasImage && textRun.length === 0) {
          span.text = span.text.replace(/^[\s]+/, '');
          if (span.text.length === 0 && span.kind !== InlineKind.NOTE) {
            continue;
          }
        }
        previousWasImage = false;
        textRun.push(span);
        continue;
      }

      if (textRun.length > 0) {
        const last = textRun[textRun.length - 1];
        last.text = last.text.replace(/[\s]+$/, '');
        if (last.text.length === 0 && last.kind !== InlineKind.NOTE) {
          textRun.pop();
        }
        addTextRun();
      }

      const imageId = span.imageId !== undefined ? span.imageId : '';
      let asset: ImageAsset | undefined = undefined;
      for (let j = 0; j < result.images.length; j++) {
        if (result.images[j].id === imageId) {
          asset = result.images[j];
          break;
        }
      }
      if (asset !== undefined) {
        const blockIndex = this.builder.addImage(chapter, asset,
          span.imageAlt !== undefined && span.imageAlt.length > 0 ? span.imageAlt : asset.alt,
          pendingAnchors.slice());
        if (firstBlockIndex < 0) {
          firstBlockIndex = blockIndex;
        }
        pendingAnchors.length = 0;
      }
      previousWasImage = true;
    }
    addTextRun();

    if (firstBlockIndex < 0 && forceBlock) {
      firstBlockIndex = this.builder.addBlock(chapter, kind, [textSpan('')], level,
        '', '', pendingAnchors);
    }
    return firstBlockIndex;
  }

  private collectInlineInto(node: XmlNode, spans: InlineSpan[], images: ImageAsset[],
    anchors: string[], href: string, noteCandidate: boolean): void {
    if (node.isText()) {
      const text = node.textValue.replace(/\s+/g, ' ');
      appendTextToSpans(spans, text, href, noteCandidate);
      return;
    }
    const tag = node.local();
    if (isSkipped(tag)) {
      return;
    }
    if (tag === 'br') {
      appendTextToSpans(spans, '\n', href, noteCandidate);
      return;
    }
    if (tag === 'img' || tag === 'image') {
      let src = node.attr('src').trim();
      if (src.length === 0) {
        src = node.attr('href').trim();
      }
      if (src.length === 0) {
        src = node.attr('xlink:href').trim();
      }
      if (src.length > 0) {
        const alt = node.attr('alt');
        const asset = addImageByHref(this.builder, this.context, src, alt, this.settings.baseDir);
        const localTarget = href.indexOf('#') >= 0 && !href.startsWith('//') &&
          (href.startsWith('@chapter:') || !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(href));
        const labeledAsNote = /^(?:note|footnote|endnote|noteref|注|注释|脚注)$/i.test(alt.trim()) ||
          /(?:^|\/)(?:note|footnote|noteref)\.(?:png|gif|jpe?g|svg|webp)(?:[?#]|$)/i.test(src);
        if (localTarget && (noteCandidate || labeledAsNote)) {
          const marker = linkSpan('注', href, true);
          if (asset !== undefined) {
            marker.imageId = asset.id;
            marker.imageAlt = alt;
            marker.imageWidthEm = 0.95;
            marker.imageHeightEm = 0.95;
            marker.imageAlign = 'super';
          }
          spans.push(marker);
          return;
        }
        if (asset !== undefined) {
          images.push(asset);
          const marker: InlineSpan = {
            kind: InlineKind.IMAGE,
            text: '',
            href: '',
            noteId: '',
            noteCandidate: false,
            targetChapter: -1,
            targetBlock: -1,
            imageId: asset.id,
            imageAlt: node.attr('alt')
          };
          const style: InlineImageStyle = this.imageStyles.forImage(node);
          const small = asset.width > 0 && asset.height > 0 && Math.max(asset.width, asset.height) <= 96;
          const declaredInline = style.display === 'inline' || (style.display === 'inline-block' &&
            (style.height > 0 || style.width > 0)) || (style.height > 0 && style.height <= 1.5);
          if (style.display !== 'block' && (small || declaredInline)) {
            const ratio = asset.width > 0 && asset.height > 0 ? asset.width / asset.height : 1;
            const requestedHeight = style.height > 0 ? style.height : (style.width > 0 ? style.width / ratio : 1);
            const width = style.width > 0 ? Math.min(style.width, requestedHeight * ratio) : requestedHeight * ratio;
            const scale = Math.min(1, 3 / width, 1.25 / (width / ratio));
            marker.text = '\uFFFC';
            marker.imageWidthEm = width * scale;
            marker.imageHeightEm = width * scale / ratio;
            marker.imageAlign = style.align;
          }
          spans.push(marker);
        }
      }
      return;
    }
    if (tag === 'ruby') {
      this.collectRuby(node, spans, href, noteCandidate);
      return;
    }
    if (tag === 'rt' || tag === 'rp' || tag === 'rb' || tag === 'rbc' || tag === 'rtc') {
      // Ruby annotation children must not leak into normal inline text. They
      // are consumed by collectRuby when their parent <ruby> is visited.
      return;
    }
    const elementId = node.attr('id').trim();
    const elementName = tag === 'a' ? node.attr('name').trim() : '';
    if (elementId.length > 0) {
      anchors.push(elementId);
    }
    if (elementName.length > 0 && anchors.indexOf(elementName) < 0) {
      anchors.push(elementName);
    }
    if (tag === 'a') {
      const rawHref = node.attr('href').trim();
      let mappedHref = rawHref;
      let candidate = false;
      if (rawHref.length > 0) {
        const semantic = `${node.attr('epub:type')} ${node.attr('type')} ${node.attr('role')}`.toLowerCase();
        candidate = semantic.indexOf('noteref') >= 0 || semantic.indexOf('doc-noteref') >= 0 ||
          semantic.indexOf('footnote') >= 0 || semantic.indexOf('rearnote') >= 0 ||
          semantic.indexOf('endnote') >= 0;
        const labelText = normalizeText(node.textContent());
        if (looksLikeNoteCitation(labelText, rawHref)) {
          candidate = true;
        }
        const scheme = /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(rawHref);
        if (this.settings.linkMapper !== undefined && !scheme) {
          mappedHref = this.settings.linkMapper(rawHref, this.currentChapter);
        }
      }
      for (let i = 0; i < node.children.length; i++) {
        this.collectInlineInto(node.children[i], spans, images, anchors, mappedHref, candidate);
      }
      return;
    }
    for (let i = 0; i < node.children.length; i++) {
      this.collectInlineInto(node.children[i], spans, images, anchors, href, noteCandidate);
    }
  }

  private collectRuby(node: XmlNode, spans: InlineSpan[], href: string, noteCandidate: boolean): void {
    let baseBuffer = '';
    let lastRubySpanIndex = -1;
    for (let i = 0; i < node.children.length; i++) {
      const child = node.children[i];
      if (child.isText()) {
        baseBuffer += child.textValue;
        continue;
      }
      const tag = child.local();
      if (tag === 'rp') {
        continue;
      }
      if (tag === 'rt' || tag === 'rtc') {
        // <rtc> may contain several <rt> elements; textContent joins them.
        let reading = '';
        if (tag === 'rtc') {
          for (let r = 0; r < child.children.length; r++) {
            if (!child.children[r].isText() && child.children[r].local() === 'rt') {
              const part = normalizeText(child.children[r].textContent());
              if (part.length > 0) {
                reading += (reading.length > 0 ? ' ' : '') + part;
              }
            }
          }
        } else {
          reading = normalizeText(child.textContent());
        }
        const base = baseBuffer.replace(/\s+/g, ' ').trim();
        baseBuffer = '';
        if (base.length > 0) {
          const rubySpan: InlineSpan = href.length > 0 ? linkSpan(base, href, noteCandidate) : textSpan(base);
          rubySpan.ruby = reading;
          spans.push(rubySpan);
          lastRubySpanIndex = spans.length - 1;
        } else if (reading.length > 0 && lastRubySpanIndex >= 0) {
          const previous = spans[lastRubySpanIndex];
          const previousRuby = previous.ruby !== undefined ? previous.ruby : '';
          previous.ruby = previousRuby.length > 0 ? `${previousRuby} ${reading}` : reading;
        }
        continue;
      }
      // <rb>, nested inline wrappers, or unusual children are flattened into
      // the current base text. Their styling is intentionally simplified.
      baseBuffer += child.textContent();
    }
    const tail = baseBuffer.replace(/\s+/g, ' ').trim();
    if (tail.length > 0) {
      appendTextToSpans(spans, tail, href, noteCandidate);
    }
  }

  private collectInline(node: XmlNode, skipElementItself: boolean = false): InlineCollectResult {
    const spans: InlineSpan[] = [];
    const images: ImageAsset[] = [];
    const anchors: string[] = [];
    if (skipElementItself) {
      for (let i = 0; i < node.children.length; i++) {
        this.collectInlineInto(node.children[i], spans, images, anchors, '', false);
      }
    } else {
      this.collectInlineInto(node, spans, images, anchors, '', false);
    }
    return { spans: spans, images: images, anchors: anchors };
  }

  private processSequence(container: XmlNode, chapter: number): number {
    let pending: XmlNode[] = [];
    const flushPending = (): void => {
      if (pending.length === 0) {
        return;
      }
      chapter = this.ensureChapter();
      const result: InlineCollectResult = { spans: [], images: [], anchors: [] };
      for (let i = 0; i < pending.length; i++) {
        this.collectInlineInto(pending[i], result.spans, result.images, result.anchors, '', false);
      }
      pending = [];
      this.addInlineCollected(chapter, BlockKind.PARAGRAPH, result, []);
    };
    for (let i = 0; i < container.children.length; i++) {
      const child = container.children[i];
      if (child.isText()) {
        pending.push(child);
        continue;
      }
      const tag = child.local();
      if (isSkipped(tag)) {
        continue;
      }
      if (isInlineTag(tag)) {
        pending.push(child);
        continue;
      }
      if (!isDirectBlockTag(tag) && !isContainerTag(tag) && !containsBlockChild(child)) {
        pending.push(child);
        continue;
      }
      flushPending();
      chapter = this.processElement(child, chapter);
    }
    flushPending();
    return chapter;
  }

  processChildren(root: XmlNode, chapter: number): number {
    this.currentChapter = chapter;
    return this.processSequence(root, chapter);
  }

  extract(root: XmlNode, chapter: number = this.currentChapter): number {
    this.currentChapter = chapter;
    if (root.local() === 'body' || root.local() === 'html') {
      return this.processSequence(root, chapter);
    }
    return this.processElement(root, chapter);
  }

  private processElement(element: XmlNode, chapter: number): number {
    const tag = element.local();
    if (isSkipped(tag)) {
      return chapter;
    }
    const noteAnchor = this.noteLikeId(element);
    if (noteAnchor.length > 0 && chapter >= 0) {
      this.currentChapter = chapter;
      this.extractNote(element, noteAnchor, chapter);
      return chapter;
    }
    const elementId = element.attr('id').trim();
    if (isHeadingTag(tag)) {
      const level = parseInt(tag.charAt(1), 10);
      const inline = this.collectInline(element, true);
      const title = spansToPlainText(tidyInlineSpans(inline.spans)).replace(/\s+/g, ' ').trim();
      if (this.settings.createChaptersFromHeadings) {
        chapter = this.builder.addChapter(title.length > 0 ? title : '未命名章节', level);
        this.currentChapter = chapter;
      } else if (chapter < 0) {
        chapter = this.ensureChapter();
      }
      const restored = this.withElementAnchor(inline, elementId);
      this.addInlineCollected(chapter, BlockKind.HEADING, restored, [], level, true);
      return chapter;
    }
    if (tag === 'img' || tag === 'image') {
      chapter = this.ensureChapter();
      const inline = this.collectInline(element);
      this.addInlineCollected(chapter, BlockKind.PARAGRAPH, inline, elementId.length > 0 ? [elementId] : []);
      return chapter;
    }
    if (tag === 'pre') {
      chapter = this.ensureChapter();
      const code = element.textContent().replace(/\r\n/g, '\n').replace(/\r/g, '\n').replace(/\s+$/g, '');
      if (code.trim().length > 0) {
        this.builder.addParagraph(chapter, code, BlockKind.CODE, 0, elementId.length > 0 ? [elementId] : []);
      }
      return chapter;
    }
    if (tag === 'p' || tag === 'dt' || tag === 'dd' || tag === 'figcaption' || tag === 'center') {
      chapter = this.ensureChapter();
      const result = this.collectInline(element, true);
      const restored = this.withElementAnchor(result, elementId);
      this.addInlineCollected(chapter, BlockKind.PARAGRAPH, restored, elementId.length > 0 ? [elementId] : []);
      return chapter;
    }
    if (tag === 'blockquote') {
      chapter = this.ensureChapter();
      const result = this.collectInline(element, true);
      this.addInlineCollected(chapter, BlockKind.QUOTE, result, elementId.length > 0 ? [elementId] : []);
      return chapter;
    }
    if (tag === 'li') {
      chapter = this.ensureChapter();
      if (containsBlockChild(element)) {
        const before = this.builder.chapters[chapter].blocks.length;
        this.currentChapter = chapter;
        const next = this.processSequence(element, chapter);
        this.attachAnchorToFirstBlock(chapter, before, elementId);
        return next;
      }
      const result = this.collectInline(element, true);
      this.addInlineCollected(chapter, BlockKind.LIST, result, elementId.length > 0 ? [elementId] : []);
      return chapter;
    }
    if (tag === 'td' || tag === 'th') {
      chapter = this.ensureChapter();
      const result = this.collectInline(element, true);
      this.addInlineCollected(chapter, BlockKind.PARAGRAPH, result, elementId.length > 0 ? [elementId] : []);
      return chapter;
    }
    if (tag === 'tr' || tag === 'thead' || tag === 'tbody' || tag === 'tfoot' ||
      tag === 'table' || tag === 'ul' || tag === 'ol' || tag === 'dl') {
      chapter = this.ensureChapter();
      if (containsBlockChild(element) || element.children.length > 0) {
        const before = chapter < this.builder.chapters.length ? this.builder.chapters[chapter].blocks.length : 0;
        this.currentChapter = chapter;
        const next = this.processSequence(element, chapter);
        this.attachAnchorToFirstBlock(chapter, before, elementId);
        return next;
      }
      return chapter;
    }
    if (isContainerTag(tag) || containsBlockChild(element)) {
      const before = chapter >= 0 && chapter < this.builder.chapters.length ?
        this.builder.chapters[chapter].blocks.length : 0;
      const next = this.processSequence(element, chapter);
      if (chapter >= 0) {
        this.attachAnchorToFirstBlock(chapter, before, elementId);
      }
      return next;
    }
    const fallback = this.collectInline(element);
    chapter = this.ensureChapter();
    this.addInlineCollected(chapter, BlockKind.PARAGRAPH, fallback, elementId.length > 0 ? [elementId] : []);
    return chapter;
  }

  private withElementAnchor(result: InlineCollectResult, elementId: string): InlineCollectResult {
    if (elementId.length > 0 && result.anchors.indexOf(elementId) < 0) {
      const anchors = result.anchors.slice();
      anchors.push(elementId);
      return { spans: result.spans, images: result.images, anchors: anchors };
    }
    return result;
  }
}
