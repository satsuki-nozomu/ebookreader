import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { CancelledError, CorruptFileError, FileTooLargeError } from '../common/Errors';
import { MAX_TEXT_FILE_BYTES, MAX_TEXT_CHUNK_BYTES } from '../common/Constants';
import { sleep, yieldToUi } from '../common/Util';
import { CancelToken } from '../model/Models';
import { UnencodablePolicy } from '../model/Options';
import { EncodingCodec } from '../encoding/EncodingCodec';
import { DecodeResult, EncodingName } from '../encoding/EncodingTypes';

export function pathExists(path: string): boolean {
  try {
    // IMPORTANT: fileIo.accessSync returns a boolean on HarmonyOS (it does
    // not use Node's throw-on-missing convention). Ignoring that boolean made
    // every not-yet-created app directory look present, so ensureDir() was a
    // no-op and the first copy failed with "No such file or directory".
    return fs.accessSync(path);
  } catch (error) {
    return false;
  }
}

export function ensureDir(path: string): void {
  if (path.length === 0 || pathExists(path)) {
    return;
  }
  fs.mkdirSync(path, true);
}

export function removePathRecursive(path: string): void {
  if (!pathExists(path)) {
    return;
  }
  let stat: fs.Stat;
  try {
    stat = fs.statSync(path);
  } catch (error) {
    return;
  }
  if (stat.isDirectory()) {
    const entries = fs.listFileSync(path);
    for (let i = 0; i < entries.length; i++) {
      removePathRecursive(`${path}/${entries[i]}`);
    }
    fs.rmdirSync(path);
  } else {
    fs.unlinkSync(path);
  }
}

export function writeBytes(path: string, bytes: Uint8Array): void {
  const slash = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
  if (slash > 0) {
    ensureDir(path.substring(0, slash));
  }
  const file = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    if (bytes.byteLength > 0) {
      fs.writeSync(file.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
    }
  } finally {
    fs.closeSync(file);
  }
}

export function writeText(path: string, text: string): void {
  // Use the pure codec for deterministic UTF-8 output.
  const encoded = EncodingCodec.get().encode(text, EncodingName.UTF8, false, UnencodablePolicy.REPLACE);
  writeBytes(path, encoded.bytes);
}

export function readBytes(path: string, maxBytes: number = Number.MAX_SAFE_INTEGER): Uint8Array {
  let stat: fs.Stat;
  try {
    stat = fs.statSync(path);
  } catch (error) {
    throw new CorruptFileError(`无法读取文件：${path}`);
  }
  if (stat.size > maxBytes) {
    throw new FileTooLargeError(maxBytes);
  }
  const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
  try {
    const bytes = new Uint8Array(stat.size);
    let total = 0;
    while (total < stat.size) {
      const desired = Math.min(stat.size - total, MAX_TEXT_CHUNK_BYTES);
      const buffer = new ArrayBuffer(desired);
      // ReadOptions.offset is relative to the changing filePointer, not an
      // absolute file offset. Omit it and read sequentially with a fresh view.
      const read = fs.readSync(file.fd, buffer, { length: desired });
      if (read <= 0) {
        break;
      }
      bytes.set(new Uint8Array(buffer, 0, read), total);
      total += read;
    }
    return bytes.subarray(0, total);
  } finally {
    fs.closeSync(file);
  }
}

export async function readBytesChunked(path: string, maxBytes: number, cancel?: CancelToken): Promise<Uint8Array> {
  let stat: fs.Stat;
  try {
    stat = fs.statSync(path);
  } catch (error) {
    throw new CorruptFileError(`无法读取文件：${path}`);
  }
  if (stat.size > maxBytes) {
    throw new FileTooLargeError(maxBytes);
  }
  const bytes = new Uint8Array(stat.size);
  const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
  let total = 0;
  try {
    while (total < stat.size) {
      if (cancel !== undefined && cancel.isCancelled()) {
        throw new CancelledError(cancel.reason());
      }
      const desired = Math.min(MAX_TEXT_CHUNK_BYTES, stat.size - total);
      const chunk = new ArrayBuffer(desired);
      const read = fs.readSync(file.fd, chunk, { length: desired });
      if (read <= 0) {
        break;
      }
      bytes.set(new Uint8Array(chunk, 0, read), total);
      total += read;
      await yieldToUi();
    }
  } finally {
    fs.closeSync(file);
  }
  return bytes.subarray(0, total);
}

export interface AsyncTextRead {
  text: string;
  encoding: EncodingName;
  hadBom: boolean;
  byteLength: number;
}

export async function readTextAuto(path: string, requested: EncodingName, maxBytes: number,
  cancel?: CancelToken): Promise<AsyncTextRead> {
  const bytes = await readBytesChunked(path, maxBytes, cancel);
  const codec = EncodingCodec.get();
  const actual: EncodingName = requested === EncodingName.AUTO ? codec.detect(bytes) : requested;
  // Decode in slices only where a slice boundary is safe. For simplicity and
  // strict validation, decode the whole buffered byte array. File I/O itself is
  // chunked and yields to the UI thread between chunks.
  await yieldToUi();
  const decoded: DecodeResult = codec.decodeWithInfo(bytes, actual);
  await yieldToUi();
  return {
    text: decoded.text,
    encoding: decoded.encoding,
    hadBom: decoded.hadBom,
    byteLength: bytes.length
  };
}

export async function hashFile(path: string, cancel?: CancelToken): Promise<string> {
  const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
  try {
    const digest = cryptoFramework.createMd('SHA256');
    while (true) {
      if (cancel !== undefined && cancel.isCancelled()) {
        throw new CancelledError(cancel.reason());
      }
      const buffer = new ArrayBuffer(MAX_TEXT_CHUNK_BYTES);
      const read = fs.readSync(file.fd, buffer, { length: MAX_TEXT_CHUNK_BYTES });
      if (read <= 0) {
        break;
      }
      const chunk = new Uint8Array(buffer, 0, read);
      await digest.update({ data: chunk });
      await yieldToUi();
    }
    const result = await digest.digest();
    let hex = '';
    for (let i = 0; i < result.data.length; i++) {
      const part = result.data[i].toString(16);
      hex += part.length === 1 ? `0${part}` : part;
    }
    return hex.toLowerCase();
  } finally {
    fs.closeSync(file);
  }
}

function copyFdToPath(sourceFd: number, destinationPath: string): void {
  const slash = Math.max(destinationPath.lastIndexOf('/'), destinationPath.lastIndexOf('\\'));
  if (slash > 0) {
    ensureDir(destinationPath.substring(0, slash));
  }
  const destination = fs.openSync(destinationPath,
    fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    while (true) {
      const buffer = new ArrayBuffer(MAX_TEXT_CHUNK_BYTES);
      const read = fs.readSync(sourceFd, buffer, { length: MAX_TEXT_CHUNK_BYTES });
      if (read <= 0) {
        break;
      }
      fs.writeSync(destination.fd, buffer.slice(0, read));
    }
  } finally {
    fs.closeSync(destination);
  }
}

export function copyUriToSandbox(uri: string, destinationPath: string): void {
  const source = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    // Read/write through file descriptors instead of copyFileSync. This works
    // for DocumentViewPicker content URIs as well as sandbox paths and makes
    // the destination-directory creation explicit.
    copyFdToPath(source.fd, destinationPath);
  } finally {
    fs.closeSync(source);
  }
}

export function copyFileToSandbox(sourcePath: string, destinationPath: string): void {
  const source = fs.openSync(sourcePath, fs.OpenMode.READ_ONLY);
  try {
    copyFdToPath(source.fd, destinationPath);
  } finally {
    fs.closeSync(source);
  }
}

export function deleteFileIfExists(path: string): void {
  if (pathExists(path)) {
    try {
      fs.unlinkSync(path);
    } catch (error) {
      // Best-effort cleanup; metadata deletion must still succeed.
    }
  }
}

export function fileSize(path: string): number {
  try {
    return fs.statSync(path).size;
  } catch (error) {
    return 0;
  }
}

export function listFilesRecursive(root: string): string[] {
  const result: string[] = [];
  if (!pathExists(root)) {
    return result;
  }
  const entries = fs.listFileSync(root);
  for (let i = 0; i < entries.length; i++) {
    const path = `${root}/${entries[i]}`;
    let stat: fs.Stat;
    try {
      stat = fs.statSync(path);
    } catch (error) {
      continue;
    }
    if (stat.isDirectory()) {
      const nested = listFilesRecursive(path);
      for (let j = 0; j < nested.length; j++) {
        result.push(nested[j]);
      }
    } else {
      result.push(path);
    }
  }
  return result;
}

export function directorySizeAndCount(root: string): number[] {
  const files = listFilesRecursive(root);
  let total = 0;
  for (let i = 0; i < files.length; i++) {
    total += fileSize(files[i]);
  }
  return [total, files.length];
}

export function uriForPath(path: string): string {
  if (path.length === 0) {
    return '';
  }
  return fileUri.getUriFromPath(path);
}

export async function pickDocuments(context: common.UIAbilityContext, maxCount: number): Promise<string[]> {
  const documentPicker = new picker.DocumentViewPicker(context);
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = maxCount;
  const selected = await documentPicker.select(options);
  return selected === null || selected === undefined ? [] : selected;
}

function isPickerCancel(error: Object): boolean {
  const business = error as BusinessError;
  return business.code === 13900042 || String(error).toLowerCase().indexOf('cancel') >= 0;
}

export async function saveBytesWithPicker(context: common.UIAbilityContext, suggestedName: string,
  bytes: Uint8Array): Promise<string> {
  const documentPicker = new picker.DocumentViewPicker(context);
  const options = new picker.DocumentSaveOptions();
  options.newFileNames = [suggestedName];
  try {
    const result = await documentPicker.save(options);
    if (result === null || result === undefined || result.length === 0) {
      return '';
    }
    const uri = result[0];
    const file: fs.File = await fs.open(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      if (bytes.byteLength > 0) {
        await fs.write(file.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
      }
    } finally {
      await fs.close(file);
    }
    return uri;
  } catch (error) {
    if (isPickerCancel(error as Object)) {
      return '';
    }
    throw error as Error;
  }
}

export async function saveExistingFileWithPicker(context: common.UIAbilityContext, sourcePath: string,
  suggestedName: string): Promise<string> {
  const documentPicker = new picker.DocumentViewPicker(context);
  const options = new picker.DocumentSaveOptions();
  options.newFileNames = [suggestedName];
  try {
    const result = await documentPicker.save(options);
    if (result === null || result === undefined || result.length === 0) {
      return '';
    }
    const uri = result[0];
    const source = fs.openSync(sourcePath, fs.OpenMode.READ_ONLY);
    const destination = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      while (true) {
        const buffer = new ArrayBuffer(MAX_TEXT_CHUNK_BYTES);
        const read = fs.readSync(source.fd, buffer, { length: MAX_TEXT_CHUNK_BYTES });
        if (read <= 0) {
          break;
        }
        const view = new Uint8Array(buffer, 0, read);
        fs.writeSync(destination.fd, view.buffer.slice(0, read));
        await sleep(0);
      }
    } finally {
      fs.closeSync(source);
      fs.closeSync(destination);
    }
    return uri;
  } catch (error) {
    if (isPickerCancel(error as Object)) {
      return '';
    }
    throw error as Error;
  }
}
