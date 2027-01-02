#pragma once

#include <windows.h>
#include <memory>
#include <string>
#include "../../native/desktop_lyric_visual.h"

class LyricRenderer {
 public:
  LyricRenderer();
  ~LyricRenderer();
  void SetFont(std::wstring directory, std::wstring path, std::wstring family);
  bool Begin(HDC dc, const RECT& bounds, int dpi = 96);
  void Line(const std::wstring& text, RECT rect, int size, bool bold,
            int start = 0, int end = 0, int fill = -1,
            const DesktopLyricVisual& visual = {});
  bool End();

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};
