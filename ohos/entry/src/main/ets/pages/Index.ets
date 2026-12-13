import common from '@ohos.app.ability.common';
import { FlutterPage } from '@ohos/flutter_ohos'
import ClipboardPasteOverlay from '../entryability/ClipboardPasteOverlay';

let storage = LocalStorage.getShared()
const EVENT_BACK_PRESS = 'EVENT_BACK_PRESS'

@Entry(storage)
@Component
struct Index {
  private context = getContext(this) as common.UIAbilityContext
  @LocalStorageLink('viewId') viewId: string = "";
  // 由 ClipboardPasteOverlay 控制：Dart 请求读取剪贴板时显示 PasteButton。
  @StorageLink('koyze_clipboard_paste_visible') pasteVisible: boolean = false;

  build() {
    Stack() {
      Column() {
        FlutterPage({ viewId: this.viewId })
      }
      .width('100%')
      .height('100%')

      if (this.pasteVisible) {
        // 鸿蒙禁止普通应用静默读取剪贴板，必须由用户点击系统提供的
        // PasteButton 安全控件临时授权。这里覆盖一层原生 UI，点击后
        // 读取剪贴板并把文本回给 Flutter；点遮罩或取消则放弃。
        Column() {
          Column({ space: 16 }) {
            Text($r('app.string.clipboard_paste_title'))
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor('#E6000000')
            Text($r('app.string.clipboard_paste_hint'))
              .fontSize(14)
              .fontColor('#99000000')
              .textAlign(TextAlign.Center)
            PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE })
              .padding({ top: 12, bottom: 12, left: 24, right: 24 })
              .onClick((event: ClickEvent, result: PasteButtonOnClickResult) => {
                if (result === PasteButtonOnClickResult.SUCCESS) {
                  ClipboardPasteOverlay.readAndFinish();
                } else {
                  // 样式不合法或系统拒绝授权：回「未授权」，让 Flutter 提示
                  // 用户长按输入框手动粘贴，而不是误报剪贴板为空。
                  ClipboardPasteOverlay.deny();
                }
              })
            Button($r('app.string.clipboard_paste_cancel'), { type: ButtonType.Normal })
              .fontSize(14)
              .fontColor('#66000000')
              .backgroundColor(Color.Transparent)
              .onClick(() => ClipboardPasteOverlay.cancel())
          }
          .width('80%')
          .padding(24)
          .borderRadius(16)
          .backgroundColor('#FFFFFF')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#99000000')
        .onClick(() => {})
      }
    }
    .width('100%')
    .height('100%')
  }

  onBackPress(): boolean {
    if (this.pasteVisible) {
      ClipboardPasteOverlay.cancel();
      return true;
    }
    this.context.eventHub.emit(EVENT_BACK_PRESS)
    return true
  }
}
