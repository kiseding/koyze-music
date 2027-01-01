// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

#include "desktop_lyric_window.h"

#include <windowsx.h>

#include <algorithm>
#include <string>
#include <utility>

namespace {

constexpr wchar_t kWindowClass[] = L"KoyzeDesktopLyricWindow";
constexpr char kChannelName[] = "koyze/desktop_lyric";
constexpr int kWindowWidth = 720;
constexpr int kWindowHeight = 116;
constexpr int kMinFontSize = 16;
constexpr int kMaxFontSize = 72;
constexpr RECT kLockRect{6, 6, 32, 32};

void DrawLock(HDC dc) {
  const auto old_pen = SelectObject(dc, GetStockObject(NULL_PEN));
  const auto old_brush = SelectObject(dc, GetStockObject(DC_BRUSH));
  SetDCBrushColor(dc, RGB(45, 48, 57));
  Ellipse(dc, kLockRect.left, kLockRect.top, kLockRect.right, kLockRect.bottom);
  SetDCBrushColor(dc, RGB(245, 248, 255));
  RoundRect(dc, 14, 18, 24, 26, 4, 4);
  HPEN pen = CreatePen(PS_SOLID, 2, RGB(245, 248, 255));
  if (pen) {
    SelectObject(dc, pen);
    Arc(dc, 16, 12, 23, 21, 24, 16, 15, 16);
    MoveToEx(dc, 16, 16, nullptr);
    LineTo(dc, 16, 20);
    SelectObject(dc, old_pen);
    DeleteObject(pen);
  } else {
    SelectObject(dc, old_pen);
  }
  SelectObject(dc, old_brush);
}

std::wstring WideFromUtf8(const std::string& text) {
  if (text.empty()) return {};
  const int size = MultiByteToWideChar(CP_UTF8, 0, text.data(),
                                       static_cast<int>(text.size()), nullptr, 0);
  if (size <= 0) return {};
  std::wstring result(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      result.data(), size);
  return result;
}

std::string StringOf(const flutter::EncodableMap& map, const char* key) {
  const auto found = map.find(flutter::EncodableValue(key));
  if (found == map.end()) return {};
  const auto* value = std::get_if<std::string>(&found->second);
  return value == nullptr ? std::string() : *value;
}

int64_t IntOf(const flutter::EncodableMap& map, const char* key,
              int64_t fallback) {
  const auto found = map.find(flutter::EncodableValue(key));
  if (found == map.end()) return fallback;
  if (const auto* value = std::get_if<int32_t>(&found->second)) return *value;
  if (const auto* value = std::get_if<int64_t>(&found->second)) return *value;
  if (const auto* value = std::get_if<double>(&found->second)) {
    return static_cast<int64_t>(*value);
  }
  return fallback;
}

bool BoolOf(const flutter::EncodableMap& map, const char* key, bool fallback) {
  const auto found = map.find(flutter::EncodableValue(key));
  if (found == map.end()) return fallback;
  const auto* value = std::get_if<bool>(&found->second);
  return value == nullptr ? fallback : *value;
}

// Use one face for measurement, the outline and every karaoke clip. A
// Latin-only font must not leave missing glyphs in a mixed-language line.
HFONT SelectLineFont(HDC dc, const std::vector<std::wstring>& families,
                     const std::wstring& text, int pixels, bool bold,
                     HGDIOBJ* previous) {
  const int length = static_cast<int>(text.size());
  std::vector<WORD> glyphs;
  for (size_t i = 0; i <= families.size(); ++i) {
    const bool system = i == families.size();
    const int weight = system ? (bold ? FW_BOLD : FW_SEMIBOLD)
                              : (bold ? FW_SEMIBOLD : FW_MEDIUM);
    const auto* face = system ? L"Microsoft YaHei UI" : families[i].c_str();
    HFONT font = CreateFontW(-pixels, 0, 0, 0, weight, FALSE, FALSE, FALSE,
                             DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                             CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY,
                             DEFAULT_PITCH | FF_DONTCARE, face);
    if (!font) continue;
    *previous = SelectObject(dc, font);
    if (system) return font;
    glyphs.resize(text.size());
    if (GetGlyphIndicesW(dc, text.data(), length, glyphs.data(),
                         GGI_MARK_NONEXISTING_GLYPHS) != GDI_ERROR &&
        std::find(glyphs.begin(), glyphs.end(), 0xffff) == glyphs.end()) {
      return font;
    }
    SelectObject(dc, *previous);
    DeleteObject(font);
  }
  return nullptr;
}

void DrawLine(HDC dc, const std::vector<std::wstring>& families,
              const std::wstring& text, RECT rect, int font_size,
              bool bold, int start = 0, int end = 0, int fill = -1,
              const DesktopLyricVisual& visual = {}) {
  if (text.empty()) return;
  const int length = static_cast<int>(text.size());
  const int width = rect.right - rect.left;
  const int height = rect.bottom - rect.top;
  OffsetRect(&rect, 0, visual.offset);
  int pixels = MulDiv(font_size, GetDeviceCaps(dc, LOGPIXELSY), 72);
  pixels = MulDiv(pixels, visual.zoom, 1000);
  // 先按目标字号测量，长句或大字号再按可用宽高等比缩小。
  SIZE extent{};
  HFONT font = nullptr;
  HGDIOBJ previous = nullptr;
  for (int pass = 0; pass < 2; ++pass) {
    font = SelectLineFont(dc, families, text, pixels, bold, &previous);
    if (!font) return;
    GetTextExtentPoint32W(dc, text.data(), length, &extent);
    if (pass || (extent.cx <= width && extent.cy <= height)) break;
    const double scale = std::min(width / std::max(1.0, double(extent.cx)),
                                  height / std::max(1.0, double(extent.cy)));
    pixels = std::max(13, static_cast<int>(pixels * scale));
    SelectObject(dc, previous);
    DeleteObject(font);
  }
  SetBkMode(dc, TRANSPARENT);
  constexpr UINT flags = DT_CENTER | DT_VCENTER | DT_SINGLELINE |
                         DT_END_ELLIPSIS | DT_NOPREFIX;
  const bool timed = fill >= 0 && start >= 0 && end > start && end <= length;
  SIZE left{}, right{};
  if (timed) {
    GetTextExtentPoint32W(dc, text.data(), start, &left);
    GetTextExtentPoint32W(dc, text.data(), end, &right);
  }
  const int origin = rect.left + std::max(0L, (width - extent.cx) / 2);
  const int from = origin + left.cx;
  const int to = origin + right.cx;
  const int edge = from + MulDiv(to - from, fill, 1000);
  const int radius = std::max(1, pixels / 22);
  auto tint = [&](int rgb, int strength) {
    const int factor = MulDiv(strength, visual.alpha, 1000);
    return RGB(std::max(1, MulDiv((rgb >> 16) & 255, factor, 1000)),
               MulDiv((rgb >> 8) & 255, factor, 1000),
               MulDiv(rgb & 255, factor, 1000));
  };
  auto draw = [&](int begin, int finish, bool active, bool lit) {
    if (finish <= begin) return;
    const int saved = SaveDC(dc);
    if (!saved) return;
    IntersectClipRect(dc, begin, rect.top, finish, rect.bottom);
    RECT box = rect;
    if (active) {
      const int shift = MulDiv(pixels, visual.lift, 1000);
      OffsetRect(&box, 0, -shift);
      if (visual.scale != 1000 && SetGraphicsMode(dc, GM_ADVANCED)) {
        const float scale = static_cast<float>(visual.scale) / 1000.0f;
        XFORM transform{1, 0, 0, scale, 0,
                        (box.top + box.bottom) * 0.5f * (1 - scale)};
        SetWorldTransform(dc, &transform);
      }
    }
    auto stroke = [&](int distance, COLORREF color) {
      SetTextColor(dc, color);
      for (int dx = -1; dx <= 1; ++dx) {
        for (int dy = -1; dy <= 1; ++dy) {
          if (!dx && !dy) continue;
          RECT outline = box;
          OffsetRect(&outline, dx * distance, dy * distance);
          DrawTextW(dc, text.c_str(), length, &outline, flags);
        }
      }
    };
    if (active && visual.glow > 0) {
      stroke(radius + 2, tint(visual.edge, visual.glow / 3));
      stroke(radius + 1, tint(visual.edge, visual.glow / 2));
    }
    stroke(radius, RGB(19, 22, 30));
    const int fog = visual.blur + (visual.mist && !lit ? (active ? 2 - fill / 500 : 2) : 0);
    const int base = lit ? visual.accent : (bold ? 0xffffff : 0xd2d9e4);
    auto paint = [&](int rgb) {
      if (fog > 0) stroke(fog, tint(rgb, 300));
      SetTextColor(dc, tint(rgb, 1000 - fog * 80));
      DrawTextW(dc, text.c_str(), length, &box, flags);
    };
    if (active && edge > from && edge < to) {
      // Disjoint clips keep white antialiased pixels out of the lit region.
      auto segment = [&](int x0, int x1, int rgb) {
        if (x0 >= x1) return;
        const int state = SaveDC(dc);
        if (!state) return;
        IntersectClipRect(dc, x0, box.top, x1, box.bottom);
        paint(rgb);
        RestoreDC(dc, state);
      };
      const int band = std::min(4, std::min(edge - from, to - edge));
      segment(from, edge - band, visual.accent);
      segment(edge - band, edge, visual.edge);
      segment(edge, to, base);
    } else {
      paint(active && edge >= to ? visual.accent : base);
    }
    RestoreDC(dc, saved);
  };
  if (timed) {
    draw(rect.left, from, false, true);
    draw(from, to, true, false);
    draw(to, rect.right, false, false);
  } else {
    draw(rect.left, rect.right, false, false);
  }
  SelectObject(dc, previous);
  DeleteObject(font);
}

}  // namespace

DesktopLyricWindow::DesktopLyricWindow(flutter::BinaryMessenger* messenger,
                                       std::function<void()> present_main)
    : present_main_(std::move(present_main)) {
  if (messenger == nullptr) return;
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleMethodCall(call, std::move(result));
      });
}

DesktopLyricWindow::~DesktopLyricWindow() {
  if (channel_) channel_->SetMethodCallHandler(nullptr);
  DestroyWindow();
  ReleaseFonts();
}

bool DesktopLyricWindow::EnsureWindow() {
  if (window_ != nullptr) return true;
  WNDCLASSEXW window_class{};
  window_class.cbSize = sizeof(window_class);
  window_class.style = CS_HREDRAW | CS_VREDRAW;
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = GetModuleHandleW(nullptr);
  window_class.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  window_class.hbrBackground = nullptr;
  window_class.lpszClassName = kWindowClass;
  if (!RegisterClassExW(&window_class) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }

  const int x = (GetSystemMetrics(SM_CXSCREEN) - kWindowWidth) / 2;
  const int y = GetSystemMetrics(SM_CYSCREEN) - kWindowHeight - 72;
  window_ = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
      kWindowClass, L"Koyze Lyrics", WS_POPUP, x, y, kWindowWidth, kWindowHeight,
      nullptr, nullptr, GetModuleHandleW(nullptr), this);
  if (window_ == nullptr) return false;
  ShowWindow(window_, SW_SHOWNOACTIVATE);
  Redraw();
  return true;
}

void DesktopLyricWindow::DestroyWindow() {
  if (window_ == nullptr) return;
  HWND window = window_;
  window_ = nullptr;
  wheel_remainder_ = 0;
  ::DestroyWindow(window);
  hovered_ = false;
  dragging_ = false;
}

void DesktopLyricWindow::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
  if (call.method_name() == "show") {
    if (!EnsureWindow()) {
      result->Error("window_creation_failed", "Could not create lyric window");
      return;
    }
    if (args != nullptr) ApplyPosition(*args);
    Redraw();
    result->Success();
    return;
  }
  if (call.method_name() == "hide") {
    DestroyWindow();
    result->Success();
    return;
  }
  if (call.method_name() == "update") {
    if (args != nullptr) ApplyUpdate(*args);
    result->Success();
    return;
  }
  if (call.method_name() == "setStyle") {
    if (args != nullptr) ApplyStyle(*args);
    result->Success();
    return;
  }
  if (call.method_name() == "setPosition") {
    if (args != nullptr) ApplyPosition(*args);
    result->Success();
    return;
  }
  result->NotImplemented();
}

void DesktopLyricWindow::ApplyUpdate(const flutter::EncodableMap& args) {
  const auto current = WideFromUtf8(StringOf(args, "current"));
  const auto next = WideFromUtf8(StringOf(args, "next"));
  word_start_ = static_cast<int>(IntOf(args, "wordStart", 0));
  word_end_ = static_cast<int>(IntOf(args, "wordEnd", 0));
  visual_.Update([&](const char* key, int fallback) {
    return static_cast<int>(IntOf(args, key, fallback));
  });
  fill_ = static_cast<int>(IntOf(args, "fill", -1));
  current_ = current;
  next_ = next;
  Redraw();
}

void DesktopLyricWindow::ReleaseFonts() {
  for (const auto& file : font_files_) {
    RemoveFontResourceExW(file.c_str(), FR_PRIVATE, nullptr);
  }
  font_files_.clear();
  families_.clear();
}

void DesktopLyricWindow::ApplyFonts(const flutter::EncodableMap& args) {
  const auto directory = WideFromUtf8(StringOf(args, "fontDirectory"));
  const auto path = WideFromUtf8(StringOf(args, "fontPath"));
  const auto family = WideFromUtf8(StringOf(args, "fontFamily"));
  if (directory == font_directory_ && path == font_path_ &&
      family == font_family_) return;
  ReleaseFonts();
  font_directory_ = directory;
  font_path_ = path;
  font_family_ = family;
  auto add = [this](std::wstring file, const std::wstring& face) {
    std::replace(file.begin(), file.end(), L'/', L'\\');
    if (AddFontResourceExW(file.c_str(), FR_PRIVATE, nullptr) > 0) {
      font_files_.push_back(file);
      families_.push_back(face);
    }
  };
  if (!path.empty() && !family.empty()) add(path, family);
  if (!directory.empty()) {
    add(directory + L"/Inter-VF.ttf", L"Inter");
    add(directory + L"/SourceHanSansCN-VF.ttf", L"Source Han Sans CN VF");
  }
}

void DesktopLyricWindow::ApplyStyle(const flutter::EncodableMap& args) {
  ApplyFonts(args);
  if (!StringOf(args, "settingsLabel").empty()) labels_ = args;
  const int64_t requested = IntOf(args, "fontSize", font_size_);
  font_size_ = static_cast<int>(std::clamp<int64_t>(requested, kMinFontSize,
                                                    kMaxFontSize));
  const auto found = args.find(flutter::EncodableValue("opacity"));
  if (found != args.end()) {
    if (const auto* value = std::get_if<double>(&found->second)) {
      opacity_ = std::clamp(*value, 0.15, 1.0);
    }
  }
  locked_ = BoolOf(args, "locked", locked_);
  if (window_ != nullptr) {
    if (locked_) {
      wheel_remainder_ = 0;
      hovered_ = false;
      KillTimer(window_, 1);
      if (dragging_) {
        dragging_ = false;
        ReleaseCapture();
      }
    }
    LONG_PTR style = GetWindowLongPtrW(window_, GWL_EXSTYLE);
    style = locked_ ? (style | WS_EX_TRANSPARENT) : (style & ~WS_EX_TRANSPARENT);
    SetWindowLongPtrW(window_, GWL_EXSTYLE, style);
    SetWindowPos(window_, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);

  }
  ResizeForFont();
  Redraw();
}

void DesktopLyricWindow::ApplyPosition(const flutter::EncodableMap& args) {
  if (window_ == nullptr) return;
  const auto x = IntOf(args, "x", LONG_MIN);
  const auto y = IntOf(args, "y", LONG_MIN);
  if (x == LONG_MIN || y == LONG_MIN) return;
  RECT rect{};
  GetWindowRect(window_, &rect);
  SetWindowPos(window_, HWND_TOPMOST,
               static_cast<int>(x) + (kWindowWidth - (rect.right - rect.left)) / 2,
               static_cast<int>(y) + (kWindowHeight - (rect.bottom - rect.top)) / 2,
               0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
}

void DesktopLyricWindow::ResizeForFont() {
  if (!window_) return;
  RECT rect{};
  GetWindowRect(window_, &rect);
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  if (!GetMonitorInfoW(MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST),
                       &monitor)) return;
  const RECT& work = monitor.rcWork;
  const LONG width = std::min<LONG>(work.right - work.left, font_size_ * 23 + 76);
  const LONG height = std::min<LONG>(work.bottom - work.top, font_size_ * 3 + 32);
  const LONG x = std::clamp(rect.left + (rect.right - rect.left - width) / 2,
                            work.left, work.right - width);
  const LONG y = std::clamp(rect.top + (rect.bottom - rect.top - height) / 2,
                            work.top, work.bottom - height);
  SetWindowPos(window_, HWND_TOPMOST, x, y, width, height, SWP_NOACTIVATE);
}

void DesktopLyricWindow::Redraw() {
  if (window_ != nullptr) InvalidateRect(window_, nullptr, TRUE);
}

void DesktopLyricWindow::EmitEvent(const char* event,
                                   const flutter::EncodableMap* payload) {
  if (!channel_) return;
  flutter::EncodableMap message;
  message[flutter::EncodableValue("event")] = flutter::EncodableValue(event);
  if (payload != nullptr) {
    message[flutter::EncodableValue("payload")] = flutter::EncodableValue(*payload);
  }
  channel_->InvokeMethod("event", std::make_unique<flutter::EncodableValue>(message));
}

void DesktopLyricWindow::EmitPosition() {
  if (window_ == nullptr) return;
  RECT rect{};
  if (!GetWindowRect(window_, &rect)) return;
  flutter::EncodableMap payload;
  // EncodableValue 的变体里只有 int32/int64/double，而 RECT 的成员是 LONG
  // （Windows 上是 long）。不做窄化转换的话，变体构造会因为多个候选同样可
  // 转换而报歧义。
  payload[flutter::EncodableValue("x")] =
      flutter::EncodableValue(static_cast<int32_t>(rect.left + (rect.right - rect.left - kWindowWidth) / 2));
  payload[flutter::EncodableValue("y")] =
      flutter::EncodableValue(static_cast<int32_t>(rect.top + (rect.bottom - rect.top - kWindowHeight) / 2));
  EmitEvent("position", &payload);
}

void DesktopLyricWindow::Draw() {
  if (window_ == nullptr) return;
  PAINTSTRUCT paint{};
  HDC target = BeginPaint(window_, &paint);
  RECT client{};
  GetClientRect(window_, &client);
  const int width = client.right;
  const int height = client.bottom;
  // 同一帧合成描边、歌词和高亮，避免清屏与绘字之间的闪烁。
  HDC dc = CreateCompatibleDC(target);
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  void* bits = nullptr;
  HBITMAP bitmap = CreateDIBSection(target, &info, DIB_RGB_COLORS, &bits,
                                    nullptr, 0);
  if (dc && bitmap) {
    const auto previous = SelectObject(dc, bitmap);
    FillRect(dc, &client, static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
    const int split = height * 3 / 5;
    RECT current{36, 6, width - 36, next_.empty() ? height - 6 : split};
    RECT next{18, split + 2, width - 18, height - 6};
    DrawLine(dc, families_, current_.empty() ? L"Koyze" : current_, current,
             font_size_, true, word_start_, word_end_, fill_, visual_);
    DrawLine(dc, families_, next_, next, std::max(13, font_size_ * 2 / 3),
             false);
    if (hovered_ && !locked_) DrawLock(dc);
    // 色键会让字间空白完全穿透。未锁定时保留 1/255 的 alpha 以接收鼠标。
    GdiFlush();
    auto* pixels = static_cast<DWORD*>(bits);
    const DWORD background = locked_ ? 0u : 0x01000000u;
    for (int i = 0; i < width * height; ++i) {
      const DWORD rgb = pixels[i] & 0x00ffffffu;
      pixels[i] = rgb == 0 ? background : (rgb | 0xff000000u);
    }
    POINT source{};
    SIZE size{width, height};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, static_cast<BYTE>(opacity_ * 255),
                        AC_SRC_ALPHA};
    UpdateLayeredWindow(window_, nullptr, nullptr, &size, dc, &source, 0,
                        &blend, ULW_ALPHA);
    SelectObject(dc, previous);
  }
  if (bitmap) DeleteObject(bitmap);
  if (dc) DeleteDC(dc);
  EndPaint(window_, &paint);
}

void DesktopLyricWindow::ChangeFontSize(int delta) {
  const int size = std::clamp(font_size_ + delta, kMinFontSize, kMaxFontSize);
  if (locked_ || size == font_size_) return;
  font_size_ = size;
  ResizeForFont();
  Redraw();
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("fontSize")] = flutter::EncodableValue(size);
  EmitEvent("style", &payload);
}

void DesktopLyricWindow::ShowMenu(POINT point) {
  if (locked_ || labels_.empty()) return;
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  enum : UINT { larger = 1, smaller, settings, lock, close };
  auto add = [&](UINT id, const char* key, bool enabled = true) {
    const auto title = WideFromUtf8(StringOf(labels_, key));
    AppendMenuW(menu, MF_STRING | (enabled ? MF_ENABLED : MF_GRAYED), id,
                title.c_str());
  };
  add(larger, "increaseLabel", font_size_ < kMaxFontSize);
  add(smaller, "decreaseLabel", font_size_ > kMinFontSize);
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  add(settings, "settingsLabel");
  add(lock, "lockLabel");
  add(close, "closeLabel");
  const HWND owner = window_;
  SetForegroundWindow(owner);
  const int command = TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, point.x, point.y,
      0, owner, nullptr);
  DestroyMenu(menu);
  if (window_ != owner || locked_) return;
  PostMessageW(owner, WM_NULL, 0, 0);
  switch (command) {
    case larger: ChangeFontSize(2); break;
    case smaller: ChangeFontSize(-2); break;
    case settings:
      present_main_();
      EmitEvent("settings");
      break;
    case lock: EmitEvent("lock"); break;
    case close: PostMessageW(owner, WM_CLOSE, 0, 0); break;
  }
}

LRESULT CALLBACK DesktopLyricWindow::WindowProc(HWND hwnd, UINT message,
                                                 WPARAM wparam, LPARAM lparam) {
  auto* self = reinterpret_cast<DesktopLyricWindow*>(
      GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<CREATESTRUCTW*>(lparam);
    self = static_cast<DesktopLyricWindow*>(create->lpCreateParams);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
  }
  if (self == nullptr) return DefWindowProcW(hwnd, message, wparam, lparam);

  switch (message) {
    case WM_PAINT:
      self->Draw();
      return 0;
    case WM_ERASEBKGND:
      return 1;
    case WM_LBUTTONDOWN:
      if (!self->locked_) {
        const POINT local{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
        if (self->hovered_ && PtInRect(&kLockRect, local)) {
          self->EmitEvent("lock");
          return 0;
        }
        self->dragging_ = true;
        SetCapture(hwnd);
        GetCursorPos(&self->drag_origin_);
        RECT rect{};
        GetWindowRect(hwnd, &rect);
        self->window_origin_ = {rect.left, rect.top};
      }
      return 0;
    case WM_TIMER:
      if (wparam == 1) {
        POINT cursor{};
        RECT rect{};
        GetCursorPos(&cursor);
        GetWindowRect(hwnd, &rect);
        if (!PtInRect(&rect, cursor)) {
          KillTimer(hwnd, 1);
          self->hovered_ = false;
          self->Redraw();
        }
        return 0;
      }
      return DefWindowProcW(hwnd, message, wparam, lparam);
    case WM_MOUSEMOVE:
      // 拖动期间仍保持悬停按钮可见。
      if (!self->locked_ && !self->hovered_) {
        self->hovered_ = true;
        SetTimer(hwnd, 1, 120, nullptr);
        self->Redraw();
      }
      if (self->dragging_) {
        POINT cursor{};
        GetCursorPos(&cursor);
        SetWindowPos(hwnd, HWND_TOPMOST,
                     self->window_origin_.x + cursor.x - self->drag_origin_.x,
                     self->window_origin_.y + cursor.y - self->drag_origin_.y,
                     0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
      }
      return 0;
    case WM_LBUTTONUP:
      if (self->dragging_) {
        self->dragging_ = false;
        ReleaseCapture();
        self->ResizeForFont();
        self->EmitPosition();
      }
      return 0;
    case WM_RBUTTONUP: {
      POINT point{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      ClientToScreen(hwnd, &point);
      self->ShowMenu(point);
      return 0;
    }
    case WM_MOUSEWHEEL: {
      if (self->locked_) return 0;
      self->wheel_remainder_ += GET_WHEEL_DELTA_WPARAM(wparam);
      const int steps = self->wheel_remainder_ / WHEEL_DELTA;
      self->wheel_remainder_ %= WHEEL_DELTA;
      if (steps != 0) self->ChangeFontSize(steps * 2);
      return 0;
    }
    case WM_CLOSE:
      self->EmitEvent("closed");
      ShowWindow(hwnd, SW_HIDE);
      return 0;
    case WM_NCDESTROY:
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
      return DefWindowProcW(hwnd, message, wparam, lparam);
    default:
      return DefWindowProcW(hwnd, message, wparam, lparam);
  }
}
