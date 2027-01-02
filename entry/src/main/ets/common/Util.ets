import { ReaderSettings, ThemePalette } from '../model/Models';

export function sleep(milliseconds: number): Promise<void> {
  return new Promise<void>((resolve) => {
    setTimeout(() => resolve(), milliseconds);
  });
}

export function yieldToUi(): Promise<void> {
  return sleep(0);
}

export function newId(prefix: string): string {
  const random = Math.floor(Math.random() * 0xFFFFFF).toString(36);
  return `${prefix}_${Date.now().toString(36)}_${random}`;
}

export function clamp(value: number, minimum: number, maximum: number): number {
  return Math.max(minimum, Math.min(maximum, value));
}

export function formatBytes(bytes: number): string {
  if (bytes < 1024) {
    return `${bytes} B`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  if (bytes < 1024 * 1024 * 1024) {
    return `${(bytes / 1024 / 1024).toFixed(2)} MB`;
  }
  return `${(bytes / 1024 / 1024 / 1024).toFixed(2)} GB`;
}

export function formatDuration(totalSeconds: number): string {
  const seconds = Math.max(0, Math.floor(totalSeconds));
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  const rest = seconds % 60;
  if (hours > 0) {
    return `${hours} 小时 ${minutes} 分`;
  }
  if (minutes > 0) {
    return `${minutes} 分 ${rest} 秒`;
  }
  return `${rest} 秒`;
}

function pad2(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

export function dateKey(timestamp: number): string {
  const date = new Date(timestamp);
  return `${date.getFullYear()}-${pad2(date.getMonth() + 1)}-${pad2(date.getDate())}`;
}

export function formatDateTime(timestamp: number): string {
  if (timestamp <= 0) {
    return '—';
  }
  const date = new Date(timestamp);
  return `${date.getFullYear()}-${pad2(date.getMonth() + 1)}-${pad2(date.getDate())} ${pad2(date.getHours())}:${pad2(date.getMinutes())}`;
}

export function formatDate(timestamp: number): string {
  return dateKey(timestamp);
}

export function fileBaseName(path: string): string {
  const normalized = path.replace(/\\/g, '/');
  const slash = normalized.lastIndexOf('/');
  return slash >= 0 ? normalized.substring(slash + 1) : normalized;
}

export function fileExtension(name: string): string {
  const base = fileBaseName(name);
  const dot = base.lastIndexOf('.');
  if (dot <= 0 || dot === base.length - 1) {
    return '';
  }
  return base.substring(dot + 1).toLowerCase();
}

export function stripExtension(name: string): string {
  const base = fileBaseName(name);
  const dot = base.lastIndexOf('.');
  if (dot <= 0) {
    return base;
  }
  return base.substring(0, dot);
}

export function safeFileName(name: string, fallback: string = 'untitled', maxLength: number = 80): string {
  let result = '';
  const trimmed = name.trim();
  for (let i = 0; i < trimmed.length; i++) {
    const ch = trimmed.charAt(i);
    const code = trimmed.charCodeAt(i);
    if (code < 32 || ch === '<' || ch === '>' || ch === ':' || ch === '"' || ch === '/' ||
      ch === '\\' || ch === '|' || ch === '?' || ch === '*') {
      result += '_';
    } else {
      result += ch;
    }
  }
  result = result.replace(/[. ]+$/g, '').trim();
  if (result.length === 0 || result === '.' || result === '..') {
    result = fallback;
  }
  if (result.length > maxLength) {
    result = result.substring(0, maxLength).trim();
  }
  if (result.length === 0) {
    result = fallback;
  }
  return result;
}

export function normalizeNewlinesToLf(text: string): string {
  return text.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
}

export function convertNewlines(text: string, mode: string): string {
  const normalized = normalizeNewlinesToLf(text);
  return mode === 'crlf' ? normalized.replace(/\n/g, '\r\n') : normalized;
}

export function normalizeInlineSpace(text: string): string {
  return text.replace(/[\t\f\v ]+/g, ' ').replace(/\u00A0/g, ' ').trim();
}

export function escapeHtml(text: string): string {
  return text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
}

export function escapeAttribute(text: string): string {
  return escapeHtml(text).replace(/\n/g, '&#10;').replace(/\r/g, '&#13;');
}

export function normalizeParagraph(text: string): string {
  return normalizeNewlinesToLf(text)
    .replace(/[ \t]+\n/g, '\n')
    .replace(/\n[ \t]+/g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

export function snippet(text: string, limit: number = 90): string {
  const flat = text.replace(/\s+/g, ' ').trim();
  if (flat.length <= limit) {
    return flat;
  }
  return `${flat.substring(0, Math.max(1, limit - 1))}…`;
}

export function byteLengthUtf8(text: string): number {
  // String length is used for progress; this helper gives a stable estimate
  // without allocating an encoded buffer.
  let bytes = 0;
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code < 0x80) {
      bytes += 1;
    } else if (code < 0x800) {
      bytes += 2;
    } else if (code >= 0xD800 && code <= 0xDBFF) {
      bytes += 4;
      i++;
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

export function naturalCompare(a: string, b: string): number {
  const left = a.toLowerCase();
  const right = b.toLowerCase();
  let i = 0;
  let j = 0;
  while (i < left.length && j < right.length) {
    const ca = left.charCodeAt(i);
    const cb = right.charCodeAt(j);
    const da = ca >= 48 && ca <= 57;
    const db = cb >= 48 && cb <= 57;
    if (da && db) {
      let ei = i;
      while (ei < left.length && left.charCodeAt(ei) >= 48 && left.charCodeAt(ei) <= 57) {
        ei++;
      }
      let ej = j;
      while (ej < right.length && right.charCodeAt(ej) >= 48 && right.charCodeAt(ej) <= 57) {
        ej++;
      }
      let si = i;
      let sj = j;
      while (si < ei - 1 && left.charAt(si) === '0') {
        si++;
      }
      while (sj < ej - 1 && right.charAt(sj) === '0') {
        sj++;
      }
      const la = ei - si;
      const lb = ej - sj;
      if (la !== lb) {
        return la < lb ? -1 : 1;
      }
      for (let k = 0; k < la; k++) {
        if (left.charAt(si + k) !== right.charAt(sj + k)) {
          return left.charAt(si + k) < right.charAt(sj + k) ? -1 : 1;
        }
      }
      i = ei;
      j = ej;
      continue;
    }
    if (ca !== cb) {
      return ca < cb ? -1 : 1;
    }
    i++;
    j++;
  }
  if (i < left.length) {
    return 1;
  }
  if (j < right.length) {
    return -1;
  }
  return 0;
}

export function sanitizeHexColor(value: string, fallback: string): string {
  const trimmed = value.trim();
  if (/^#[0-9a-fA-F]{6}$/.test(trimmed) || /^#[0-9a-fA-F]{8}$/.test(trimmed)) {
    return trimmed;
  }
  return fallback;
}

export function paletteForTheme(theme: string, customBackground: string, customText: string): ThemePalette {
  if (theme === 'light') {
    return {
      name: 'light',
      background: '#FFFFFF',
      surface: '#F7F5F2',
      text: '#27221F',
      secondaryText: '#756D67',
      accent: '#A96068',
      divider: '#E7E0DB'
    };
  }
  if (theme === 'eye') {
    return {
      name: 'eye',
      background: '#DCE9D4',
      surface: '#EAF2E4',
      text: '#26362D',
      secondaryText: '#5D6F5F',
      accent: '#4C775F',
      divider: '#BFD2BC'
    };
  }
  if (theme === 'dark') {
    return {
      name: 'dark',
      background: '#17171B',
      surface: '#24242B',
      text: '#DAD7D0',
      secondaryText: '#A3A0A7',
      accent: '#D992A1',
      divider: '#363640'
    };
  }
  if (theme === 'custom') {
    const background = sanitizeHexColor(customBackground, '#F5EFE7');
    const text = sanitizeHexColor(customText, '#302722');
    return {
      name: 'custom',
      background: background,
      surface: background,
      text: text,
      secondaryText: text,
      accent: '#A96068',
      divider: '#D9CFC5'
    };
  }
  return {
    name: 'paper',
    background: '#F5EFE7',
    surface: '#FBF7F1',
    text: '#302722',
    secondaryText: '#7B6D63',
    accent: '#A96068',
    divider: '#E4D8CE'
  };
}

export function cloneReaderSettings(settings: ReaderSettings): ReaderSettings {
  return {
    fontSize: settings.fontSize,
    lineHeight: settings.lineHeight,
    pageMargin: settings.pageMargin,
    fontFamily: settings.fontFamily,
    textAlign: settings.textAlign,
    firstLineIndent: settings.firstLineIndent,
    twoColumn: settings.twoColumn,
    pageAnimation: settings.pageAnimation,
    theme: settings.theme,
    customBackground: settings.customBackground,
    customTextColor: settings.customTextColor,
    txtChapterRegex: settings.txtChapterRegex,
    swipePageEnabled: settings.swipePageEnabled,
    swipePageSensitivity: settings.swipePageSensitivity,
    idleTimeoutSeconds: settings.idleTimeoutSeconds,
    inlineImageMaxPx: settings.inlineImageMaxPx,
    trimImageBorders: settings.trimImageBorders,
    blankLineCleanupMode: settings.blankLineCleanupMode,
    blankLineMaxConsecutive: settings.blankLineMaxConsecutive
  };
}

export function pageAnimationLabel(mode: string): string {
  if (mode === 'fade') {
    return '淡入';
  }
  if (mode === 'slide') {
    return '平移';
  }
  return '无动画';
}

export function fontFamilyValue(label: string): string {
  if (label === '衬线') {
    return 'serif';
  }
  if (label === '等宽') {
    return 'monospace';
  }
  return 'HarmonyOS Sans';
}

export function fontFamilyLabel(value: string): string {
  if (value === 'serif') {
    return '衬线';
  }
  if (value === 'monospace') {
    return '等宽';
  }
  return '默认';
}

export function textAlignValue(label: string): TextAlign {
  if (label === '居中') {
    return TextAlign.Center;
  }
  if (label === '右对齐') {
    return TextAlign.End;
  }
  return TextAlign.Start;
}

export function textAlignLabel(mode: string): string {
  if (mode === 'center') {
    return '居中';
  }
  if (mode === 'right') {
    return '右对齐';
  }
  return '左对齐';
}
