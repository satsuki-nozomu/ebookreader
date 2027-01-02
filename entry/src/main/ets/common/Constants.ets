export const APP_NAME: string = 'みゃー姉';
export const BUNDLE_NAME: string = 'com.example.ebookreader';
export const MODULE_NAME: string = 'entry';
export const PREFS_NAME: string = 'ebookreader_preferences';
export const APP_DATA_KEY: string = 'app_data_v1';
export const SPLIT_CONFIG_PREFIX: string = 'split_config_v1_';
export const LAST_READER_OPTIONS_KEY: string = 'last_conversion_options_v1';

export const MAX_IMPORT_BYTES: number = 256 * 1024 * 1024;
export const MAX_TEXT_FILE_BYTES: number = 64 * 1024 * 1024;
export const MAX_ARCHIVE_INPUT_BYTES: number = 512 * 1024 * 1024;
export const MAX_ARCHIVE_EXTRACTED_BYTES: number = 768 * 1024 * 1024;
export const MAX_ARCHIVE_FILES: number = 12000;
export const MAX_SEARCH_RESULTS: number = 500;
export const MAX_SPLIT_NODES: number = 2000;
export const MAX_REGEX_MATCHES: number = 300;
export const MAX_TEXT_CHUNK_BYTES: number = 1024 * 1024;
export const IMPORT_BATCH_LIMIT: number = 50;

export const BOOK_EXTENSIONS: string[] = [
  'epub', 'txt', 'html', 'htm', 'md', 'markdown', 'fb2', 'fbz', 'cbz', 'mobi', 'azw3',
  'rtf', 'docx', 'odt', 'pdf', 'cbr', 'djvu', 'xhtml', 'azw', 'prc'
];

export const IMAGE_EXTENSIONS: string[] = ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif', 'svg'];

export const SUPPORTED_NOW_EXTENSIONS: string[] = [
  'epub', 'txt', 'html', 'htm', 'md', 'markdown', 'fb2', 'fbz', 'cbz', 'mobi', 'azw3',
  'rtf', 'docx', 'odt'
];

export const FONT_FAMILIES: string[] = ['默认', '衬线', '等宽'];
export const TEXT_ALIGNS: string[] = ['左对齐', '居中', '右对齐'];
export const PAGE_ANIMATIONS: string[] = ['无动画', '淡入', '平移'];
export const THEME_KEYS: string[] = ['paper', 'light', 'eye', 'dark', 'custom'];
export const THEME_LABELS: string[] = ['羊皮纸', '纯白', '护眼绿', '夜间', '自定义'];
