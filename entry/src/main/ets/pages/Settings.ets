import { router, promptAction } from '@kit.ArkUI';
import { AppService, defaultReaderSettings } from '../services/AppService';
import { ReaderSettings, BookStat } from '../model/Models';
import {
  APP_NAME,
  BUNDLE_NAME,
  FONT_FAMILIES,
  THEME_KEYS,
  THEME_LABELS
} from '../common/Constants';
import {
  clamp,
  cloneReaderSettings,
  fontFamilyLabel,
  formatBytes,
  formatDuration,
  pageAnimationLabel,
  paletteForTheme,
  sanitizeHexColor,
  textAlignLabel
} from '../common/Util';
import { describeError } from '../common/Errors';
import { BgmService } from '../services/BgmService';

@Entry
@Component
struct Settings {
  @State reader: ReaderSettings = defaultReaderSettings();
  @State customBackground: string = '#F5EFE7';
  @State customTextColor: string = '#302722';
  @State regexText: string = '';
  @State totalSeconds: number = 0;
  @State totalPages: number = 0;
  @State totalWords: number = 0;
  @State todaySeconds: number = 0;
  @State streakDays: number = 0;
  @State activeDays: number = 0;
  @State topBookLines: string[] = [];
  @State busy: boolean = false;
  @State initWarning: string = '';
  @State bgmCount: number = 0;
  @State bgmImporting: boolean = false;

  aboutToAppear(): void {
    this.reload();
  }

  onPageShow(): void {
    this.reload();
  }

  private reload(): void {
    const app = AppService.get();
    const settings = app.getSettings();
    this.reader = cloneReaderSettings(settings.reader);
    this.customBackground = settings.reader.customBackground;
    this.customTextColor = settings.reader.customTextColor;
    this.regexText = settings.reader.txtChapterRegex;
    const summary = app.getStatsSummary();
    this.totalSeconds = summary.totalSeconds;
    this.totalPages = summary.totalPages;
    this.totalWords = summary.totalWords;
    this.todaySeconds = summary.todaySeconds;
    this.streakDays = summary.streakDays;
    this.activeDays = summary.activeDays;
    const stats = app.getData().bookStats.slice();
    stats.sort((a: BookStat, b: BookStat): number => b.seconds - a.seconds);
    const lines: string[] = [];
    for (let i = 0; i < Math.min(6, stats.length); i++) {
      const book = app.getBook(stats[i].bookId);
      if (book !== undefined) {
        lines.push(`${book.title} · ${formatDuration(stats[i].seconds)} · ${stats[i].pages} 页`);
      }
    }
    this.topBookLines = lines;
    this.initWarning = app.getInitWarning();
    this.bgmCount = BgmService.get().getTracks().length;
  }

  private async importBgm(): Promise<void> {
    if (this.bgmImporting) {
      return;
    }
    this.bgmImporting = true;
    try {
      const result = await BgmService.get().importTracks();
      if (!result.cancelled) {
        this.bgmCount = BgmService.get().getTracks().length;
        promptAction.showToast({ message: `已导入 ${result.added.length} 首背景音乐` +
          (result.failures.length > 0 ? `，跳过 ${result.failures.length} 个文件` : '') });
      }
    } catch (error) {
      promptAction.showToast({ message: describeError(error as Object) });
    } finally {
      this.bgmImporting = false;
    }
  }

  private cloneSettings(): ReaderSettings {
    return cloneReaderSettings(this.reader);
  }

  private async applyReader(next: ReaderSettings): Promise<void> {
    this.reader = next;
    await AppService.get().saveReaderSettings(next);
  }

  private themeLabel(key: string): string {
    const index = THEME_KEYS.indexOf(key);
    return index >= 0 ? THEME_LABELS[index] : key;
  }

  private changeFontSize(delta: number): void {
    const next = this.cloneSettings();
    next.fontSize = clamp(next.fontSize + delta, 12, 40);
    this.applyReader(next);
  }

  private changeLineHeight(delta: number): void {
    const next = this.cloneSettings();
    next.lineHeight = Math.round(clamp(next.lineHeight + delta, 1.2, 2.4) * 10) / 10;
    this.applyReader(next);
  }

  private changeMargin(delta: number): void {
    const next = this.cloneSettings();
    next.pageMargin = clamp(next.pageMargin + delta, 10, 48);
    this.applyReader(next);
  }

  private cycleFont(): void {
    const next = this.cloneSettings();
    next.fontFamily = FONT_FAMILIES[(FONT_FAMILIES.indexOf(fontFamilyLabel(next.fontFamily)) + 1) %
      FONT_FAMILIES.length];
    this.applyReader(next);
  }

  private cycleAlign(): void {
    const next = this.cloneSettings();
    next.textAlign = next.textAlign === 'left' ? 'center' : (next.textAlign === 'center' ? 'right' : 'left');
    this.applyReader(next);
  }

  private cycleAnimation(): void {
    const next = this.cloneSettings();
    next.pageAnimation = next.pageAnimation === 'none' ? 'fade' : (next.pageAnimation === 'fade' ? 'slide' : 'none');
    this.applyReader(next);
  }

  private setTheme(theme: string): void {
    const next = this.cloneSettings();
    next.theme = theme;
    this.applyReader(next);
  }

  private applyCustomColors(): void {
    const next = this.cloneSettings();
    next.customBackground = sanitizeHexColor(this.customBackground, next.customBackground);
    next.customTextColor = sanitizeHexColor(this.customTextColor, next.customTextColor);
    next.theme = 'custom';
    this.customBackground = next.customBackground;
    this.customTextColor = next.customTextColor;
    this.applyReader(next);
    promptAction.showToast({ message: '已应用自定义颜色（需 #RRGGBB）' });
  }

  private async saveRegex(): Promise<void> {
    const text = this.regexText.trim();
    if (text.length === 0) {
      promptAction.showToast({ message: '章节正则不能为空' });
      return;
    }
    try {
      new RegExp(text, 'i');
    } catch (error) {
      promptAction.showToast({ message: `正则表达式无效：${String(error)}` });
      return;
    }
    const next = this.cloneSettings();
    next.txtChapterRegex = text;
    await this.applyReader(next);
    promptAction.showToast({ message: '已保存；重新打开 TXT 后生效' });
  }

  private resetRegex(): void {
    const next = this.cloneSettings();
    next.txtChapterRegex = defaultReaderSettings().txtChapterRegex;
    this.regexText = next.txtChapterRegex;
    this.applyReader(next);
    promptAction.showToast({ message: '已恢复默认 TXT 章节正则' });
  }

  private async exportData(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const uri = await AppService.get().exportUserData([]);
      if (uri.length > 0) {
        promptAction.showToast({ message: '已导出 JSON 备份到所选位置' });
      }
    } catch (error) {
      AlertDialog.show({
        title: '导出失败',
        message: describeError(error as Object),
        confirm: {
          value: '关闭',
          action: () => {
          }
        }
      });
    } finally {
      this.busy = false;
    }
  }

  private async importData(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const message = await AppService.get().importUserData();
      if (message.length > 0) {
        this.reload();
        AlertDialog.show({
          title: '导入完成',
          message: message,
          confirm: {
            value: '知道了',
            action: () => {
            }
          }
        });
      }
    } catch (error) {
      AlertDialog.show({
        title: '导入失败',
        message: describeError(error as Object),
        confirm: {
          value: '关闭',
          action: () => {
          }
        }
      });
    } finally {
      this.busy = false;
    }
  }

  private confirmClearCache(): void {
    AlertDialog.show({
      title: '清理解析缓存',
      message: '将删除已解压的 EPUB/FBZ/CBZ/DOCX/ODT 内容与图片缓存，不影响书架、书签、批注、设置和封面。重新打开书籍时会再次解析。',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '清理',
        fontColor: '#B23D48',
        action: () => {
          this.clearCache();
        }
      }
    });
  }

  private async clearCache(): Promise<void> {
    try {
      const removed = await AppService.get().clearCache();
      this.reload();
      promptAction.showToast({ message: `已清理 ${formatBytes(removed)} 解析缓存` });
    } catch (error) {
      promptAction.showToast({ message: describeError(error as Object) });
    }
  }

  @Builder
  private sectionTitle(title: string, subtitle: string = '') {
    Column() {
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor('#3A2F2A')
        .width('100%')
      if (subtitle.length > 0) {
        Text(subtitle)
          .fontSize(11)
          .fontColor('#95847A')
          .width('100%')
          .margin({ top: 2 })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .margin({ bottom: 8 })
  }

  @Builder
  private smallButton(label: string, action: () => void) {
    Button(label)
      .height(34)
      .fontSize(12)
      .fontColor('#6E4E4F')
      .backgroundColor('#F5E8E2')
      .margin({ right: 8, bottom: 8 })
      .onClick(() => action())
  }

  private readerCycleLabel(kind: number): string {
    if (kind === 0) {
      return `字体：${fontFamilyLabel(this.reader.fontFamily)}`;
    }
    if (kind === 1) {
      return `对齐：${textAlignLabel(this.reader.textAlign)}`;
    }
    return `翻页动画：${pageAnimationLabel(this.reader.pageAnimation)}`;
  }

  @Builder
  private readerCycleButton(kind: number) {
    Button(this.readerCycleLabel(kind))
      .height(34)
      .fontSize(12)
      .fontColor('#6E4E4F')
      .backgroundColor('#F5E8E2')
      .margin({ right: 8, bottom: 8 })
      .onClick(() => {
        if (kind === 0) {
          this.cycleFont();
        } else if (kind === 1) {
          this.cycleAlign();
        } else {
          this.cycleAnimation();
        }
      })
  }

  build() {
    Stack() {
      Column() {
        Row() {
          Button('返回')
            .height(34)
            .fontSize(13)
            .backgroundColor('#F0E2DB')
            .fontColor('#71585A')
            .onClick(() => {
              router.back();
            })
          Text('设置与统计')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor('#3A2F2A')
            .margin({ left: 12 })
            .layoutWeight(1)
          Text('みゃー姉')
            .fontSize(13)
            .fontColor('#A16A73')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 10 })

        Scroll() {
          Column() {
            if (this.initWarning.length > 0) {
              Text(`提示：${this.initWarning}`)
                .fontSize(12)
                .fontColor('#9B5B38')
                .width('100%')
                .padding(10)
                .backgroundColor('#FFF0DF')
                .borderRadius(10)
                .margin({ bottom: 10 })
            }

            Column() {
              this.sectionTitle('阅读设置', '修改后立即保存，阅读器下次打开仍生效')
              Text(`字号 ${this.reader.fontSize} · 行距 ${this.reader.lineHeight.toFixed(1)} · 页边距 ${this.reader.pageMargin}`)
                .fontSize(13)
                .fontColor('#75675F')
                .width('100%')
                .margin({ bottom: 6 })
              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                this.smallButton('字号 －', () => this.changeFontSize(-1))
                this.smallButton('字号 ＋', () => this.changeFontSize(1))
                this.smallButton('行距 －', () => this.changeLineHeight(-0.1))
                this.smallButton('行距 ＋', () => this.changeLineHeight(0.1))
              }
              .width('100%')
              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                this.smallButton('边距 －', () => this.changeMargin(-2))
                this.smallButton('边距 ＋', () => this.changeMargin(2))
                this.readerCycleButton(0)
                this.readerCycleButton(1)
              }
              .width('100%')
              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                this.readerCycleButton(2)
              }
              .width('100%')
              Row() {
                Text('首行缩进')
                  .fontSize(14)
                  .fontColor('#3A302B')
                  .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.reader.firstLineIndent })
                  .onChange((isOn: boolean) => {
                    const next = this.cloneSettings();
                    next.firstLineIndent = isOn;
                    this.applyReader(next);
                  })
              }
              .width('100%')
              .height(42)
              Row() {
                Text('双栏（宽屏/横屏时生效）')
                  .fontSize(14)
                  .fontColor('#3A302B')
                  .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.reader.twoColumn })
                  .onChange((isOn: boolean) => {
                    const next = this.cloneSettings();
                    next.twoColumn = isOn;
                    this.applyReader(next);
                  })
              }
              .width('100%')
              .height(42)
            }
            .width('100%')
            .padding(14)
            .backgroundColor('#FFFBF7')
            .borderRadius(16)
            .margin({ bottom: 12 })

            Column() {
              this.sectionTitle('主题与背景')
              Text(`当前主题：${this.themeLabel(this.reader.theme)} · 阅读器顶部可快捷切换夜间与护眼`)
                .fontSize(12)
                .fontColor('#7C6B62')
                .width('100%')
                .margin({ bottom: 8 })
              Text('预设主题')
                .fontSize(12)
                .fontColor('#75675F')
                .width('100%')
                .margin({ bottom: 4 })
              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                ForEach(THEME_KEYS.slice(0, 3), (key: string) => {
                  Button(this.themeLabel(key))
                    .height(34)
                    .fontSize(12)
                    .fontColor(this.reader.theme === key ? '#FFFFFF' : '#6E4E4F')
                    .backgroundColor(this.reader.theme === key ? '#A96068' : '#F5E8E2')
                    .margin({ right: 8, bottom: 10 })
                    .onClick(() => this.setTheme(key))
                }, (key: string) => key)
              }
              .width('100%')
              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                ForEach(THEME_KEYS.slice(3), (key: string) => {
                  Button(this.themeLabel(key))
                    .height(34)
                    .fontSize(12)
                    .fontColor(this.reader.theme === key ? '#FFFFFF' : '#6E4E4F')
                    .backgroundColor(this.reader.theme === key ? '#A96068' : '#F5E8E2')
                    .margin({ right: 8, bottom: 10 })
                    .onClick(() => this.setTheme(key))
                }, (key: string) => key)
              }
              .width('100%')
              Text('自定义背景色与文字色（十六进制 #RRGGBB）')
                .fontSize(12)
                .fontColor('#75675F')
                .width('100%')
                .margin({ top: 8, bottom: 4 })
              Row({ space: 8 }) {
                TextInput({ text: this.customBackground, placeholder: '#F5EFE7' })
                  .height(38)
                  .fontSize(13)
                  .layoutWeight(1)
                  .onChange((value: string) => {
                    this.customBackground = value;
                  })
                TextInput({ text: this.customTextColor, placeholder: '#302722' })
                  .height(38)
                  .fontSize(13)
                  .layoutWeight(1)
                  .onChange((value: string) => {
                    this.customTextColor = value;
                  })
              }
              .width('100%')
              Button('应用自定义颜色')
                .height(34)
                .fontSize(12)
                .backgroundColor('#A96068')
                .fontColor('#FFFFFF')
                .margin({ top: 8 })
                .onClick(() => this.applyCustomColors())
              Row() {
                Text('预览：')
                  .fontSize(12)
                  .fontColor('#7C6B62')
                Text('这是 みゃー姉 阅读器的背景与文字颜色预览。')
                  .fontSize(14)
                  .fontColor(paletteForTheme(this.reader.theme, this.reader.customBackground,
                    this.reader.customTextColor).text)
                  .backgroundColor(paletteForTheme(this.reader.theme, this.reader.customBackground,
                    this.reader.customTextColor).background)
                  .padding(8)
                  .borderRadius(8)
                  .layoutWeight(1)
              }
              .width('100%')
              .margin({ top: 10 })
            }
            .width('100%')
            .padding(14)
            .backgroundColor('#FFFBF7')
            .borderRadius(16)
            .margin({ bottom: 12 })

            Column() {
              this.sectionTitle('TXT 章节识别', '自定义正则决定 TXT 转目录与拆分章节节点')
              TextInput({ text: this.regexText, placeholder: '章节标题正则表达式' })
                .height(42)
                .fontSize(12)
                .onChange((value: string) => {
                  this.regexText = value;
                })
              Row({ space: 8 }) {
                Button('保存正则')
                  .height(34)
                  .fontSize(12)
                  .backgroundColor('#A96068')
                  .fontColor('#FFFFFF')
                  .onClick(() => {
                    this.saveRegex();
                  })
                Button('恢复默认')
                  .height(34)
                  .fontSize(12)
                  .backgroundColor('#F4E8E3')
                  .fontColor('#6E4E4F')
                  .onClick(() => this.resetRegex())
              }
              .width('100%')
              .margin({ top: 8 })
              Text('默认匹配“第…章/节/回”、Chapter N、序章、前言、后记、番外等。修改后重新打开 TXT 生效。')
                .fontSize(11)
                .fontColor('#95857C')
                .lineHeight(18)
                .width('100%')
                .margin({ top: 6 })
            }
            .width('100%')
            .padding(14)
            .backgroundColor('#FFFBF7')
            .borderRadius(16)
            .margin({ bottom: 12 })

            Column() {
              this.sectionTitle('阅读统计', '仅在本机统计，不上传、不联网')
              Row() {
                Column() {
                  Text(formatDuration(this.totalSeconds))
                    .fontSize(19)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#A15B67')
                  Text('累计阅读')
                    .fontSize(11)
                    .fontColor('#8B7B72')
                }
                .layoutWeight(1)
                Column() {
                  Text(`${this.totalPages}`)
                    .fontSize(19)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#A15B67')
                  Text('累计页数')
                    .fontSize(11)
                    .fontColor('#8B7B72')
                }
                .layoutWeight(1)
                Column() {
                  Text(`${this.totalWords}`)
                    .fontSize(19)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#A15B67')
                  Text('累计字数')
                    .fontSize(11)
                    .fontColor('#8B7B72')
                }
                .layoutWeight(1)
              }
              .width('100%')
              .margin({ bottom: 10 })
              Text(`连续阅读 ${this.streakDays} 天 · 今日 ${formatDuration(this.todaySeconds)} · 有记录 ${this.activeDays} 天`)
                .fontSize(12)
                .fontColor('#6F5F56')
                .width('100%')
              if (this.topBookLines.length === 0) {
                Text('开始阅读后，这里会出现每本书的阅读时长。')
                  .fontSize(12)
                  .fontColor('#95857C')
                  .width('100%')
                  .margin({ top: 8 })
              } else {
                ForEach(this.topBookLines, (line: string) => {
                  Text(line)
                    .fontSize(12)
                    .fontColor('#75675F')
                    .width('100%')
                    .margin({ top: 6 })
                }, (line: string) => line)
              }
              Button('打开统计图表 · 导出记录')
                .height(36)
                .fontSize(12)
                .backgroundColor('#A96068')
                .fontColor('#FFFFFF')
                .margin({ top: 10 })
                .onClick(() => {
                  router.pushUrl({ url: 'pages/ReadingStats' }).catch((error: Error) => {
                    promptAction.showToast({ message: '无法打开统计页面。' });
                  });
                })
            }
            .width('100%')
            .padding(14)
            .backgroundColor('#FFFBF7')
            .borderRadius(16)
            .margin({ bottom: 12 })

            Column() {
              this.sectionTitle('阅读背景音乐', '本地音频导入到应用沙箱；不上传、不联网，不申请后台音频权限')
              Text(`已导入 ${this.bgmCount} 首背景音乐`)
                .fontSize(13)
                .fontColor('#75675F')
                .width('100%')
                .margin({ bottom: 8 })
              Button(this.bgmImporting ? '正在导入…' : '导入 BGM 音频')
                .height(36)
                .fontSize(12)
                .backgroundColor('#A96068')
                .fontColor('#FFFFFF')
                .enabled(!this.bgmImporting)
                .onClick(() => {
                  this.importBgm();
                })
              Text('支持 MP3、M4A、AAC、WAV、OGG、FLAC。导入后在阅读页底部点“BGM”可播放、删除、调节音量、循环和淡入淡出；离开阅读页或进入后台默认暂停。')
                .fontSize(11)
                .fontColor('#95857C')
                .lineHeight(18)
                .width('100%')
                .margin({ top: 8 })
            }
            .width('100%')
            .padding(14)
            .backgroundColor('#FFFBF7')
            .borderRadius(16)
            .margin({ bottom: 12 })

            Column() {
              this.sectionTitle('数据与缓存', '导出书签、批注、阅读设置、阅读进度；导入恢复')
              Row({ space: 8 }) {
                Button('导出 JSON 备份')
                  .height(36)
                  .fontSize(12)
                  .backgroundColor('#A96068')
                  .fontColor('#FFFFFF')
                  .onClick(() => {
                    this.exportData();
                  })
                Button('导入 JSON 恢复')
                  .height(36)
                  .fontSize(12)
                  .backgroundColor('#8A6B86')
                  .fontColor('#FFFFFF')
                  .onClick(() => {
                    this.importData();
                  })
              }
              .width('100%')
              Button('清理解析缓存')
                .height(36)
                .fontSize(12)
                .backgroundColor('#F4E8E3')
                .fontColor('#7A5558')
                .margin({ top: 8 })
                .onClick(() => this.confirmClearCache())
              Text('备份只包含设置、进度、书签、批注、统计与拆分节点，不包含书籍原文件。书籍 ID 由文件内容哈希决定，重新导入同一文件后可恢复进度。')
                .fontSize(11)
                .fontColor('#95857C')
                .lineHeight(18)
                .width('100%')
                .margin({ top: 8 })
            }
            .width('100%')
            .padding(14)
            .backgroundColor('#FFFBF7')
            .borderRadius(16)
            .margin({ bottom: 12 })

            Column() {
              this.sectionTitle('关于与能力限制')
              Text(`${APP_NAME} 1.4.1 · 行间图与手势优化 · ${BUNDLE_NAME} · 模块 entry`)
                .fontSize(12)
                .fontColor('#75675F')
                .width('100%')
              Text('完全离线：不申请网络权限，不加载远程图片，不包含广告。')
                .fontSize(12)
                .fontColor('#75675F')
                .width('100%')
                .margin({ top: 6 })
              Text('未接入能力（会明确提示，不虚构 API）：PDF 阅读（PDF 未实现/需系统能力）、TTS 朗读、系统 OCR、CBR/DJVU。图片可保存到相册或通过系统分享面板分享。')
                .fontSize(12)
                .fontColor('#8C5C64')
                .lineHeight(19)
                .width('100%')
                .margin({ top: 6 })
              Text('详细格式/编码/拆分规则见工程 README。')
                .fontSize(11)
                .fontColor('#95857C')
                .width('100%')
                .margin({ top: 6 })
            }
            .width('100%')
            .padding(14)
            .backgroundColor('#FFFBF7')
            .borderRadius(16)
            .margin({ bottom: 24 })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 4, bottom: 20 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#F7F0E9')

      if (this.busy) {
        Column() {
          LoadingProgress()
            .width(38)
            .height(38)
            .color('#A96068')
          Text('正在处理…')
            .fontSize(13)
            .fontColor('#5B4A41')
            .margin({ top: 8 })
        }
        .padding(22)
        .backgroundColor('#FFFBF7')
        .borderRadius(16)
      }
    }
    .width('100%')
    .height('100%')
  }
}
