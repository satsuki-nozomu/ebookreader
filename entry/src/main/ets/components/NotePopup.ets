import { NoteItem } from '../model/Models';

@Component
export struct NotePopup {
  @Prop visible: boolean = false;
  @Prop notes: NoteItem[] = [];
  @Prop index: number = 0;
  @Prop anchorY: number = 0;
  @Prop viewportHeight: number = 520;
  @Prop iconReference: boolean = false;
  @Prop panelColor: string = '#FFFFFF';
  @Prop foreground: string = '#302722';
  @Prop muted: string = '#696969';
  onClose: () => void = () => {
  };
  onPrev: () => void = () => {
  };
  onNext: () => void = () => {
  };

  private currentNote(): NoteItem {
    const safe = Math.min(Math.max(0, this.index), Math.max(0, this.notes.length - 1));
    return this.notes[safe];
  }

  private aboveAnchor(): boolean {
    return this.anchorY >= 160 || this.anchorY >= this.viewportHeight - this.anchorY;
  }

  private bodyHeightLimit(): number {
    const space = this.aboveAnchor() ? this.anchorY : this.viewportHeight - this.anchorY;
    return Math.max(1, Math.min(320, space - 88));
  }

  @Builder
  private panel() {
    Column() {
      Row() {
        Text(this.iconReference ? '注释' : this.currentNote().title)
          .fontSize(14)
          .fontColor(this.muted)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.notes.length > 1) {
          Button('上一条', { type: ButtonType.Normal })
            .fontSize(12).height(28).padding({ left: 8, right: 8 })
            .backgroundColor(Color.Transparent).fontColor(this.muted)
            .enabled(this.index > 0).onClick(() => this.onPrev())
          Button('下一条', { type: ButtonType.Normal })
            .fontSize(12).height(28).padding({ left: 8, right: 8 })
            .backgroundColor(Color.Transparent).fontColor(this.muted)
            .enabled(this.index < this.notes.length - 1).onClick(() => this.onNext())
        }
      }
      .width('100%')
      .height(28)
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Text(this.currentNote().body)
          .fontSize(18)
          .lineHeight(28)
          .fontColor(this.foreground)
          .copyOption(CopyOptions.LocalDevice)
          .width('100%')
      }
      .width('100%')
      .constraintSize({ maxHeight: this.bodyHeightLimit() })
      .scrollBar(BarState.Auto)
      .align(Alignment.TopStart)
      .margin({ top: 6 })
    }
    .width('92%')
    .constraintSize({ maxWidth: 480 })
    .padding({ left: 16, right: 16, top: 12, bottom: 14 })
    .backgroundColor(this.panelColor)
    .borderRadius(20)
    .shadow({ radius: 16, color: '#30000000', offsetY: 4 })
    .onClick(() => {})
  }

  build() {
    if (this.visible && this.notes.length > 0) {
      Stack() {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(Color.Transparent)
          .onClick(() => this.onClose())
        Column() {
          this.panel()
        }
        .width('100%')
        .height('100%')
        .justifyContent(this.aboveAnchor() ? FlexAlign.End : FlexAlign.Start)
        .padding({
          top: this.aboveAnchor() ? 0 : this.anchorY + 16,
          bottom: this.aboveAnchor() ? this.viewportHeight - this.anchorY + 16 : 0
        })
        .hitTestBehavior(HitTestMode.Transparent)
      }
      .width('100%')
      .height('100%')
    }
  }
}
