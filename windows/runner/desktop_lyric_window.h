// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

#ifndef RUNNER_DESKTOP_LYRIC_WINDOW_H_
#define RUNNER_DESKTOP_LYRIC_WINDOW_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "../../native/desktop_lyric_visual.h"

class DesktopLyricWindow {
 public:
  DesktopLyricWindow(flutter::BinaryMessenger* messenger,
                     std::function<void()> present_main);
  ~DesktopLyricWindow();

  DesktopLyricWindow(const DesktopLyricWindow&) = delete;
  DesktopLyricWindow& operator=(const DesktopLyricWindow&) = delete;

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  bool EnsureWindow();
  void DestroyWindow();
  void ApplyUpdate(const flutter::EncodableMap& args);
  void ApplyStyle(const flutter::EncodableMap& args);
  void ApplyPosition(const flutter::EncodableMap& args);
  void ApplyFonts(const flutter::EncodableMap& args);
  void ReleaseFonts();
  void ResizeForFont();
  void Redraw();
  void EmitEvent(const char* event,
                 const flutter::EncodableMap* payload = nullptr);
  void EmitPosition();
  void Draw();
  void ChangeFontSize(int delta);
  void ShowMenu(POINT point);
  static LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wparam,
                                     LPARAM lparam);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::function<void()> present_main_;
  flutter::EncodableMap labels_;
  int wheel_remainder_ = 0;
  HWND window_ = nullptr;
  std::wstring current_;
  std::wstring next_;
  int word_start_ = 0;
  int word_end_ = 0;
  int fill_ = -1;
  DesktopLyricVisual visual_;
  std::wstring font_directory_, font_path_, font_family_;
  std::vector<std::wstring> font_files_, families_;
  int font_size_ = 28;
  double opacity_ = 0.9;
  bool locked_ = false;
  bool hovered_ = false;
  bool dragging_ = false;
  POINT drag_origin_{};
  POINT window_origin_{};
};

#endif  // RUNNER_DESKTOP_LYRIC_WINDOW_H_
