/*
 * Copyright 2024 Koyze Contributors
 * Licensed under the Apache License, Version 2.0
 */

import { pasteboard } from '@kit.BasicServicesKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'KoyzeClipboard';
const VISIBLE_KEY: string = 'koyze_clipboard_paste_visible';

/// 一次粘贴控件交互的结果。
export class ClipboardPasteResult {
  readonly text: string;
  readonly cancelled: boolean;
  readonly denied: boolean;

  constructor(text: string, cancelled: boolean, denied: boolean) {
    this.text = text;
    this.cancelled = cancelled;
    this.denied = denied;
  }

  static withText(text: string): ClipboardPasteResult {
    return new ClipboardPasteResult(text, false, false);
  }

  static cancel(): ClipboardPasteResult {
    return new ClipboardPasteResult('', true, false);
  }

  static deny(): ClipboardPasteResult {
    return new ClipboardPasteResult('', false, true);
  }
}

/// PasteButton 协调器。
///
/// 鸿蒙不允许普通应用静默读取剪贴板，系统提供的免权限通道是 PasteButton
/// 安全控件：用户点击后临时授权，授权只在点击后的一小段时间内有效。因此
/// `ClipboardBridge` 不能自己读，只能把请求交给 ArkUI 页面
/// （`pages/Index.ets`），由页面渲染并处理 PasteButton。
///
/// 这条路径与 Android / iOS 的「点一下按钮直接读」不同：鸿蒙必然多一次
/// 「点粘贴控件」的确认。这是系统隐私策略，不是应用逻辑绕不过去。
export default class ClipboardPasteOverlay {
  /// 当前等待结果的请求。同时只允许一个，重复请求按取消处理。
  private static pending: ((result: ClipboardPasteResult) => void) | null = null;

  /// 请求页面显示 PasteButton，等待用户点击或取消。
  static request(): Promise<ClipboardPasteResult> {
    if (ClipboardPasteOverlay.pending !== null) {
      ClipboardPasteOverlay.finish(ClipboardPasteResult.cancel());
    }
    return new Promise<ClipboardPasteResult>((resolve: (result: ClipboardPasteResult) => void) => {
      ClipboardPasteOverlay.pending = resolve;
      AppStorage.setOrCreate<boolean>(VISIBLE_KEY, true);
    });
  }

  /// PasteButton 授权成功：立刻读取，晚一点临时授权就可能失效。
  static readAndFinish(): void {
    pasteboard.getSystemPasteboard().getData().then((data: pasteboard.PasteData) => {
      const text: string = data.getPrimaryText();
      ClipboardPasteOverlay.finish(
        ClipboardPasteResult.withText(text === undefined || text === null ? '' : text));
    }).catch((error: BusinessError) => {
      const code: number = error.code === undefined ? -1 : error.code;
      hilog.error(DOMAIN, TAG, 'PasteButton getData failed, code=%{public}d msg=%{public}s',
        code, error.message ?? '');
      // 用户已经点了粘贴却仍读不到，说明临时授权没生效；按「未授权」回给
      // 界面提示手动长按粘贴，不能误报「剪贴板是空的」。
      ClipboardPasteOverlay.finish(ClipboardPasteResult.deny());
    });
  }

  /// 用户主动取消，不提示错误。
  static cancel(): void {
    ClipboardPasteOverlay.finish(ClipboardPasteResult.cancel());
  }

  /// 控件样式不合法或系统拒绝授权，界面按「未授权」提示。
  static deny(): void {
    ClipboardPasteOverlay.finish(ClipboardPasteResult.deny());
  }

  private static finish(result: ClipboardPasteResult): void {
    const resolve = ClipboardPasteOverlay.pending;
    ClipboardPasteOverlay.pending = null;
    AppStorage.setOrCreate<boolean>(VISIBLE_KEY, false);
    if (resolve !== null) {
      resolve(result);
    }
  }
}
