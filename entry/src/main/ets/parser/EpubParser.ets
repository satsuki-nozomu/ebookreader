import { BaseParser, ParserContext } from './FormatParser';
import {
  ParsedDocumentBuilder,
  anchorHref,
  flattenToc,
  makeEmptyMetadata,
  plainBlockText,
  safeDecodeUriComponent,
  textSpan
} from './DocumentBuilder';
import { HtmlExtractor } from './HtmlExtractor';
import { InlineImageStyles } from './InlineImageStyle';
import { XmlNode, parseXml, firstElement } from './XmlDom';
import {
  BlockKind,
  BookFormat,
  BookMetadata,
  DiagnosticLevel,
  PlainDocument,
  TocItem
} from '../model/Models';
import { DrmProtectedError, CorruptFileError } from '../common/Errors';
import {
  MAX_ARCHIVE_INPUT_BYTES,
  MAX_TEXT_FILE_BYTES
} from '../common/Constants';
import {
  fileBaseName,
  normalizeInlineSpace,
  normalizeNewlinesToLf,
  snippet,
  stripExtension
} from '../common/Util';
import { EncodingCodec } from '../encoding/EncodingCodec';
import { EncodingName } from '../encoding/EncodingTypes';
import { ArchiveService } from '../services/ArchiveService';
import {
  fileSize,
  pathExists,
  readBytes,
  removePathRecursive
} from '../services/FileService';

interface EpubManifestItem {
  id: string;
  href: string;
  mediaType: string;
  properties: string;
  fullPath: string;
}

interface TocCounter {
  next: number;
}

export function normalizeArchivePath(raw: string): string {
  let value = raw.trim();
  const hash = value.indexOf('#');
  if (hash >= 0) {
    value = value.substring(0, hash);
  }
  const query = value.indexOf('?');
  if (query >= 0) {
    value = value.substring(0, query);
  }
  try {
    value = decodeURIComponent(value);
  } catch (error) {
    // Keep raw text for malformed percent escapes.
  }
  value = value.replace(/\\/g, '/');
  const parts = value.split('/');
  const kept: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    const part = parts[i];
    if (part.length === 0 || part === '.') {
      continue;
    }
    if (part === '..') {
      if (kept.length > 0) {
        kept.pop();
      }
      continue;
    }
    kept.push(part);
  }
  return kept.join('/');
}

export function archiveDirName(path: string): string {
  const slash = path.lastIndexOf('/');
  return slash > 0 ? path.substring(0, slash) : '';
}

export function resolveArchiveHref(baseDir: string, href: string): string {
  let value = href.trim();
  const scheme = /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(value);
  if (scheme) {
    return value;
  }
  const hash = value.indexOf('#');
  const fragment = hash >= 0 ? value.substring(hash) : '';
  const pathPart = hash >= 0 ? value.substring(0, hash) : value;
  if (pathPart.length === 0) {
    return fragment;
  }
  const full = pathPart.startsWith('/') ? pathPart : `${baseDir}/${pathPart}`;
  return `${normalizeArchivePath(full)}${fragment}`;
}

function readXmlTextFromArchive(extractRoot: string, relativePath: string): string {
  const normalized = normalizeArchivePath(relativePath);
  const path = `${extractRoot}/${normalized}`;
  if (!pathExists(path)) {
    throw new CorruptFileError(`EPUB 缺少资源：${normalized}`);
  }
  const bytes = readBytes(path, MAX_TEXT_FILE_BYTES);
  try {
    return EncodingCodec.get().decodeWithInfo(bytes, EncodingName.AUTO).text;
  } catch (error) {
    throw new CorruptFileError(`EPUB 文本解码失败：${normalized}`);
  }
}

function plainDescription(raw: string): string {
  return normalizeInlineSpace(raw.replace(/<[^>]+>/g, ' '));
}

function readCoverPath(builder: ParsedDocumentBuilder, manifest: Map<string, EpubManifestItem>,
  manifestList: EpubManifestItem[], metadataNode: XmlNode | undefined, guideNode: XmlNode | undefined, opfDir: string,
  extractRoot: string): string {
  let coverHref = '';
  let coverId = '';
  if (metadataNode !== undefined) {
    const metas = metadataNode.descendants('meta');
    for (let i = 0; i < metas.length; i++) {
      if (metas[i].attr('name').toLowerCase() === 'cover') {
        coverId = metas[i].attr('content').trim();
        break;
      }
    }
  }
  if (coverId.length > 0) {
    const item = manifest.get(coverId);
    if (item !== undefined) {
      coverHref = item.fullPath;
    }
  }
  if (coverHref.length === 0) {
    for (let i = 0; i < manifestList.length; i++) {
      if (coverHref.length === 0 && manifestList[i].properties.split(/\s+/).indexOf('cover-image') >= 0) {
        coverHref = manifestList[i].fullPath;
      }
    }
  }
  if (coverHref.length === 0 && guideNode !== undefined) {
    const refs = guideNode.all('reference');
    for (let i = 0; i < refs.length; i++) {
      if (refs[i].attr('type').toLowerCase().indexOf('cover') >= 0) {
        const href = refs[i].attr('href');
        if (href.length > 0) {
          coverHref = resolveArchiveHref(opfDir, href);
          break;
        }
      }
    }
  }
  if (coverHref.length === 0 && builder.images.length > 0) {
    coverHref = builder.images[0].path;
  }
  if (coverHref.length === 0) {
    return '';
  }
  const full = coverHref.startsWith(extractRoot) ? coverHref : `${extractRoot}/${normalizeArchivePath(coverHref)}`;
  return pathExists(full) ? full : '';
}

function findChapterAndBlock(pathToChapter: Map<string, number>, baseDir: string, href: string,
  builder: ParsedDocumentBuilder): number[] {
  const resolved = resolveArchiveHref(baseDir, href);
  if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(resolved)) {
    return [-1, -1];
  }
  const hash = resolved.indexOf('#');
  const pathPart = hash >= 0 ? resolved.substring(0, hash) : resolved;
  const fragment = hash >= 0 ? safeDecodeUriComponent(resolved.substring(hash + 1)) : '';
  const chapterIndex = pathToChapter.get(normalizeArchivePath(pathPart)) ?? -1;
  if (chapterIndex < 0 || chapterIndex >= builder.chapters.length) {
    return [-1, -1];
  }
  if (fragment.length === 0) {
    return [chapterIndex, 0];
  }
  const blocks = builder.chapters[chapterIndex].blocks;
  for (let b = 0; b < blocks.length; b++) {
    if (blocks[b].anchorIds.indexOf(fragment) >= 0) {
      return [chapterIndex, b];
    }
  }
  return [chapterIndex, 0];
}

function navTitle(node: XmlNode): string {
  return normalizeInlineSpace(node.textContent());
}

function parseNavList(ol: XmlNode, baseDir: string, level: number,
  pathToChapter: Map<string, number>, builder: ParsedDocumentBuilder, counter: TocCounter): TocItem[] {
  const items: TocItem[] = [];
  const listItems = ol.all('li');
  for (let i = 0; i < listItems.length; i++) {
    const li = listItems[i];
    let labelNode: XmlNode | undefined = undefined;
    let nestedOl: XmlNode | undefined = undefined;
    for (let c = 0; c < li.children.length; c++) {
      const child = li.children[c];
      if (child.isText()) {
        continue;
      }
      if (labelNode === undefined && (child.local() === 'a' || child.local() === 'span')) {
        labelNode = child;
      }
      if (child.local() === 'ol') {
        nestedOl = child;
      }
    }
    const title = labelNode !== undefined ? navTitle(labelNode) : '';
    const children = nestedOl !== undefined ? parseNavList(nestedOl, baseDir, level + 1,
      pathToChapter, builder, counter) : [];
    let chapterIndex = -1;
    let blockIndex = 0;
    if (labelNode !== undefined && labelNode.local() === 'a' && labelNode.attr('href').length > 0) {
      const target = findChapterAndBlock(pathToChapter, baseDir, labelNode.attr('href'), builder);
      chapterIndex = target[0];
      blockIndex = target[1];
    }
    if (chapterIndex < 0 && children.length > 0) {
      chapterIndex = children[0].chapterIndex;
      blockIndex = children[0].blockIndex;
    }
    if (title.length === 0 && children.length > 0) {
      for (let c = 0; c < children.length; c++) {
        items.push(children[c]);
      }
      continue;
    }
    if (title.length === 0 && chapterIndex < 0) {
      continue;
    }
    items.push({
      id: `toc_${counter.next++}`,
      title: title.length > 0 ? title : '未命名目录项',
      level: level,
      chapterIndex: chapterIndex,
      blockIndex: blockIndex,
      children: children
    });
  }
  return items;
}

function parseNcxPoints(parent: XmlNode, baseDir: string, level: number,
  pathToChapter: Map<string, number>, builder: ParsedDocumentBuilder, counter: TocCounter): TocItem[] {
  const items: TocItem[] = [];
  const points = parent.all('navPoint');
  for (let i = 0; i < points.length; i++) {
    const point = points[i];
    const label = point.first('navLabel');
    const textNode = label !== undefined ? label.first('text') : undefined;
    const title = textNode !== undefined ? normalizeInlineSpace(textNode.textContent()) : '未命名目录项';
    const content = point.first('content');
    let chapterIndex = -1;
    let blockIndex = 0;
    if (content !== undefined && content.attr('src').length > 0) {
      const target = findChapterAndBlock(pathToChapter, baseDir, content.attr('src'), builder);
      chapterIndex = target[0];
      blockIndex = target[1];
    }
    const children = parseNcxPoints(point, baseDir, level + 1, pathToChapter, builder, counter);
    if (chapterIndex < 0 && children.length > 0) {
      chapterIndex = children[0].chapterIndex;
      blockIndex = children[0].blockIndex;
    }
    items.push({
      id: `toc_${counter.next++}`,
      title: title,
      level: level,
      chapterIndex: chapterIndex,
      blockIndex: blockIndex,
      children: children
    });
  }
  return items;
}

function inspectEncryption(extractRoot: string): void {
  if (pathExists(`${extractRoot}/META-INF/rights.xml`)) {
    throw new DrmProtectedError('EPUB 包含 META-INF/rights.xml');
  }
  const encryptionPath = `${extractRoot}/META-INF/encryption.xml`;
  if (!pathExists(encryptionPath)) {
    return;
  }
  let document: XmlNode;
  try {
    const text = EncodingCodec.get().decodeWithInfo(readBytes(encryptionPath, MAX_TEXT_FILE_BYTES),
      EncodingName.AUTO).text;
    document = parseXml(text);
  } catch (error) {
    throw new CorruptFileError('EPUB encryption.xml 无法解析');
  }
  const methods = document.descendants('EncryptionMethod');
  for (let i = 0; i < methods.length; i++) {
    const algorithm = methods[i].attr('Algorithm').toLowerCase();
    if (algorithm.indexOf('embedding') < 0 && algorithm.indexOf('pdf/enc') < 0) {
      throw new DrmProtectedError(`EPUB 包含不支持的加密算法：${methods[i].attr('Algorithm')}`);
    }
  }
}

export class EpubParser extends BaseParser {
  readonly format: BookFormat = BookFormat.EPUB;
  readonly extensions: string[] = ['epub'];

  protected async load(context: ParserContext): Promise<PlainDocument> {
    if (context.cancel !== undefined) {
      context.cancel.throwIfCancelled();
    }
    if (fileSize(context.filePath) > MAX_ARCHIVE_INPUT_BYTES) {
      throw new CorruptFileError('EPUB 文件超过安全大小上限');
    }
    const extractRoot = `${context.cacheDir}/extracted`;
    if (!pathExists(`${extractRoot}/META-INF/container.xml`)) {
      removePathRecursive(extractRoot);
      await ArchiveService.get().extractTo(context.filePath, extractRoot, context.cancel);
    }
    if (!pathExists(`${extractRoot}/META-INF/container.xml`)) {
      throw new CorruptFileError('EPUB 缺少 META-INF/container.xml');
    }
    inspectEncryption(extractRoot);
    let container: XmlNode;
    try {
      container = parseXml(readXmlTextFromArchive(extractRoot, 'META-INF/container.xml'));
    } catch (error) {
      throw new CorruptFileError('EPUB container.xml 损坏');
    }
    const rootfiles = container.descendants('rootfile');
    let opfPath = '';
    for (let i = 0; i < rootfiles.length; i++) {
      const candidate = normalizeArchivePath(rootfiles[i].attr('full-path'));
      if (candidate.length === 0) {
        continue;
      }
      if (opfPath.length === 0 || rootfiles[i].attr('media-type').indexOf('oebps-package+xml') >= 0) {
        opfPath = candidate;
      }
      if (rootfiles[i].attr('media-type').indexOf('oebps-package+xml') >= 0) {
        break;
      }
    }
    if (opfPath.length === 0) {
      throw new CorruptFileError('EPUB container.xml 未给出 OPF 路径');
    }
    const opfPathOnDisk = `${extractRoot}/${opfPath}`;
    if (!pathExists(opfPathOnDisk)) {
      throw new CorruptFileError(`EPUB 缺少 OPF：${opfPath}`);
    }
    let opfDocument: XmlNode;
    try {
      opfDocument = parseXml(readXmlTextFromArchive(extractRoot, opfPath));
    } catch (error) {
      throw new CorruptFileError('EPUB OPF 无法解析');
    }
    const packageNode = firstElement(opfDocument);
    if (packageNode === undefined || packageNode.local() !== 'package') {
      throw new CorruptFileError('EPUB OPF 缺少 package 根元素');
    }
    const opfDir = archiveDirName(opfPath);
    const manifestNode = packageNode.first('manifest');
    const spineNode = packageNode.first('spine');
    if (manifestNode === undefined || spineNode === undefined) {
      throw new CorruptFileError('EPUB OPF 缺少 manifest 或 spine');
    }
    const manifest = new Map<string, EpubManifestItem>();
    const manifestList: EpubManifestItem[] = [];
    const manifestItems = manifestNode.all('item');
    for (let i = 0; i < manifestItems.length; i++) {
      const node = manifestItems[i];
      const id = node.attr('id');
      const href = node.attr('href');
      if (id.length === 0 || href.length === 0) {
        continue;
      }
      const item: EpubManifestItem = {
        id: id,
        href: href,
        mediaType: node.attr('media-type').toLowerCase(),
        properties: node.attr('properties').toLowerCase(),
        fullPath: normalizeArchivePath(resolveArchiveHref(opfDir, href))
      };
      manifest.set(id, item);
      manifestList.push(item);
    }
    const builder = new ParsedDocumentBuilder();
    const pathToChapter = new Map<string, number>();
    const spineItems: EpubManifestItem[] = [];
    const itemRefs = spineNode.all('itemref');
    for (let i = 0; i < itemRefs.length; i++) {
      const item = manifest.get(itemRefs[i].attr('idref'));
      if (item === undefined) {
        continue;
      }
      spineItems.push(item);
    }
    if (spineItems.length === 0) {
      throw new CorruptFileError('EPUB spine 没有可读的章节');
    }
    for (let i = 0; i < spineItems.length; i++) {
      const item = spineItems[i];
      const chapterIndex = builder.addChapter(`第 ${i + 1} 节`, 1);
      if (!pathToChapter.has(item.fullPath)) {
        pathToChapter.set(item.fullPath, chapterIndex);
      }
    }
    for (let i = 0; i < spineItems.length; i++) {
      if (context.cancel !== undefined) {
        context.cancel.throwIfCancelled();
      }
      const item = spineItems[i];
      const diskPath = `${extractRoot}/${item.fullPath}`;
      if (!pathExists(diskPath)) {
        throw new CorruptFileError(`EPUB 正文文件缺失：${item.fullPath}`);
      }
      let xhtml: XmlNode;
      try {
        xhtml = parseXml(readXmlTextFromArchive(extractRoot, item.fullPath));
      } catch (error) {
        throw new CorruptFileError(`EPUB 正文无法解析：${item.fullPath}`);
      }
      const body = xhtml.firstDescendant('body');
      const xhtmlDir = archiveDirName(item.fullPath);
      const filePath = item.fullPath;
      const imageStyles = new InlineImageStyles();
      const stylesheetLinks = xhtml.descendants('link');
      for (let j = 0; j < stylesheetLinks.length && j < 16; j++) {
        const link = stylesheetLinks[j];
        const href = link.attr('href').trim();
        if (link.attr('rel').toLowerCase().split(/\s+/).indexOf('stylesheet') < 0 || href.length === 0 ||
          href.startsWith('//') || /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(href)) {
          continue;
        }
        const sheetPath = normalizeArchivePath(resolveArchiveHref(xhtmlDir, href));
        const approved = manifestList.some((entry: EpubManifestItem): boolean =>
          entry.fullPath === sheetPath && entry.mediaType === 'text/css');
        if (approved) {
          try {
            if (fileSize(`${extractRoot}/${sheetPath}`) <= 131072) {
              imageStyles.add(readXmlTextFromArchive(extractRoot, sheetPath));
            }
          } catch (error) {
            // Optional styling must not prevent reading the spine item.
          }
        }
      }
      const styles = xhtml.descendants('style');
      for (let j = 0; j < styles.length && j < 16; j++) {
        imageStyles.add(styles[j].textContent().substring(0, 131072));
      }
      const extractor = new HtmlExtractor(builder, context, {
        baseDir: `${extractRoot}/${xhtmlDir}`,
        createChaptersFromHeadings: false,
        noteIdPrefix: `epub:${filePath}#`,
        imageStyles: imageStyles,
        linkMapper: (rawHref: string, chapterIndex: number): string => {
          const hash = rawHref.indexOf('#');
          const fragment = hash >= 0 ? rawHref.substring(hash + 1) : '';
          if (hash === 0) {
            return anchorHref(chapterIndex, safeDecodeUriComponent(fragment));
          }
          const resolved = resolveArchiveHref(xhtmlDir, rawHref);
          const resolvedHash = resolved.indexOf('#');
          const targetPath = normalizeArchivePath(resolvedHash >= 0 ? resolved.substring(0, resolvedHash) : resolved);
          const targetChapter = pathToChapter.get(targetPath);
          if (targetChapter === undefined) {
            return rawHref;
          }
          return anchorHref(targetChapter,
            resolvedHash >= 0 ? safeDecodeUriComponent(resolved.substring(resolvedHash + 1)) : '');
        }
      });
      extractor.extract(body !== undefined ? body : xhtml, i);
      const chapter = builder.chapters[i];
      if (chapter.blocks.length > 0 && chapter.blocks[0].kind === BlockKind.HEADING) {
        const headingText = normalizeInlineSpace(plainBlockText(chapter.blocks[0]));
        if (headingText.length > 0) {
          chapter.title = headingText;
        }
      } else {
        const fallbackTitle = stripExtension(fileBaseName(item.href));
        if (fallbackTitle.length > 0) {
          chapter.title = fallbackTitle;
        }
      }
    }
    // TOC: EPUB3 nav first, EPUB2 NCX next, generated fallback last.
    let toc: TocItem[] = [];
    const counter: TocCounter = { next: 0 };
    let navItem: EpubManifestItem | undefined = undefined;
    for (let i = 0; i < manifestList.length; i++) {
      if (navItem === undefined && manifestList[i].properties.split(/\s+/).indexOf('nav') >= 0) {
        navItem = manifestList[i];
      }
    }
    if (navItem !== undefined) {
      try {
        const navDoc = parseXml(readXmlTextFromArchive(extractRoot, navItem.fullPath));
        const navNodes = navDoc.descendants('nav');
        let tocNav: XmlNode | undefined = undefined;
        for (let i = 0; i < navNodes.length; i++) {
          const semantic = `${navNodes[i].attr('epub:type')} ${navNodes[i].attr('type')} ${navNodes[i].attr('role')}`.toLowerCase();
          if (semantic.indexOf('toc') >= 0 || navNodes[i].attr('id').toLowerCase() === 'toc') {
            tocNav = navNodes[i];
            break;
          }
        }
        if (tocNav === undefined && navNodes.length > 0) {
          tocNav = navNodes[0];
        }
        if (tocNav !== undefined) {
          const ol = tocNav.first('ol');
          if (ol !== undefined) {
            toc = parseNavList(ol, archiveDirName(navItem.fullPath), 1, pathToChapter, builder, counter);
          }
        }
      } catch (error) {
        builder.addDiagnostic(DiagnosticLevel.WARNING, 'EPUB_NAV_INVALID',
          'EPUB3 nav.xhtml 无法解析，尝试使用 NCX 或自动目录。');
        toc = [];
      }
    }
    if (toc.length === 0) {
      let ncxItem: EpubManifestItem | undefined = undefined;
      const spineTocId = spineNode.attr('toc');
      if (spineTocId.length > 0) {
        ncxItem = manifest.get(spineTocId);
      }
      if (ncxItem === undefined) {
        for (let i = 0; i < manifestList.length; i++) {
          if (ncxItem === undefined && manifestList[i].mediaType.indexOf('dtbncx') >= 0) {
            ncxItem = manifestList[i];
          }
        }
      }
      if (ncxItem !== undefined) {
        try {
          const ncxDoc = parseXml(readXmlTextFromArchive(extractRoot, ncxItem.fullPath));
          const ncxRoot = firstElement(ncxDoc);
          const navMap = ncxRoot !== undefined ? ncxRoot.firstDescendant('navMap') : undefined;
          if (navMap !== undefined) {
            toc = parseNcxPoints(navMap, archiveDirName(ncxItem.fullPath), 1, pathToChapter, builder, counter);
          }
        } catch (error) {
          builder.addDiagnostic(DiagnosticLevel.WARNING, 'EPUB_NCX_INVALID',
            'EPUB2 NCX 无法解析，使用自动生成的章节目录。');
          toc = [];
        }
      }
    }
    if (toc.length === 0) {
      builder.setTocFromChapters();
      toc = builder.toc;
    } else {
      builder.toc = toc;
    }
    const titledChapters = new Set<number>();
    const flat = flattenToc(toc);
    for (let i = 0; i < flat.length; i++) {
      const item = flat[i];
      if (item.chapterIndex >= 0 && item.chapterIndex < builder.chapters.length &&
        !titledChapters.has(item.chapterIndex) && item.title.trim().length > 0) {
        titledChapters.add(item.chapterIndex);
        builder.chapters[item.chapterIndex].title = item.title.trim();
        builder.chapters[item.chapterIndex].level = Math.max(1, item.level);
      }
    }
    const metadataNode = packageNode.first('metadata');
    const guideNode = packageNode.first('guide');
    const metadata: BookMetadata = makeEmptyMetadata(BookFormat.EPUB, context.bookTitle);
    if (metadataNode !== undefined) {
      const titles = metadataNode.descendants('title');
      if (titles.length > 0) {
        metadata.title = normalizeInlineSpace(titles[0].textContent());
      }
      const creators = metadataNode.descendants('creator');
      const authorParts: string[] = [];
      for (let i = 0; i < creators.length; i++) {
        const creator = normalizeInlineSpace(creators[i].textContent());
        if (creator.length > 0 && authorParts.indexOf(creator) < 0) {
          authorParts.push(creator);
        }
      }
      metadata.author = authorParts.join(' / ');
      const languages = metadataNode.descendants('language');
      if (languages.length > 0) {
        metadata.language = normalizeInlineSpace(languages[0].textContent());
      }
      const descriptions = metadataNode.descendants('description');
      if (descriptions.length > 0) {
        metadata.description = plainDescription(descriptions[0].textContent());
      }
      const publishers = metadataNode.descendants('publisher');
      if (publishers.length > 0) {
        metadata.publisher = normalizeInlineSpace(publishers[0].textContent());
      }
      const identifiers = metadataNode.descendants('identifier');
      if (identifiers.length > 0) {
        metadata.identifier = normalizeInlineSpace(identifiers[0].textContent());
      }
    }
    if (metadata.title.length === 0) {
      metadata.title = context.bookTitle;
    }
    metadata.coverPath = readCoverPath(builder, manifest, manifestList, metadataNode, guideNode, opfDir, extractRoot);
    return builder.build(metadata);
  }
}
