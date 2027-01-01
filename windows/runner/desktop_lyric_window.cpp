// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

#include "desktop_lyric_window.h"

#include <windowsx.h>

#include <algorithm>
#include <string>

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

void DrawLine(HDC dc, const std::wstring& text, RECT rect, int font_size,
              bool bold, int start = 0, int end = 0, int fill = -1) {
  if (text.empty()) return;
  const int length = static_cast<int>(text.size());
  const int width = rect.right - rect.left;
  const int height = rect.bottom - rect.top;
  int pixels = MulDiv(font_size, GetDeviceCaps(dc, LOGPIXELSY), 72);
  // 先按目标字号测量，长句或大字号再按可用宽高等比缩小。
  SIZE extent{};
  HFONT font = nullptr;
  HGDIOBJ previous = nullptr;
  for (int pass = 0; pass < 2; ++pass) {
    font = CreateFontW(-pixels, 0, 0, 0, bold ? FW_BOLD : FW_SEMIBOLD, FALSE,
                       FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                       CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY,
                       DEFAULT_PITCH | FF_DONTCARE, L"Microsoft YaHei UI");
    if (!font) return;
    previous = SelectObject(dc, font);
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
  // 纯黑是透明色键，描边必须使用非零深色。
  SetTextColor(dc, RGB(19, 22, 30));
  const int radius = std::max(1, pixels / 22);
  for (int dx = -1; dx <= 1; ++dx) {
    for (int dy = -1; dy <= 1; ++dy) {
      if (!dx && !dy) continue;
      RECT outline = rect;
      OffsetRect(&outline, dx * radius, dy * radius);
      DrawTextW(dc, text.c_str(), length, &outline, flags);
    }
  }
  SetTextColor(dc, bold ? RGB(255, 255, 255) : RGB(210, 217, 228));
  DrawTextW(dc, text.c_str(), length, &rect, flags);
  if (fill >= 0 && start >= 0 && end > start && end <= length) {
    SIZE left{}, right{};
    GetTextExtentPoint32W(dc, text.data(), start, &left);
    GetTextExtentPoint32W(dc, text.data(), end, &right);
    const int edge = rect.left + std::max(0L, (width - extent.cx) / 2) +
                     left.cx + MulDiv(right.cx - left.cx, fill, 1000);
    const int saved = SaveDC(dc);
    if (saved) {
      IntersectClipRect(dc, rect.left, rect.top, edge, rect.bottom);
      SetTextColor(dc, RGB(89, 255, 227));
      DrawTextW(dc, text.c_str(), length, &rect, flags);
      RestoreDC(dc, saved);
    }
  }
  SelectObject(dc, previous);
  DeleteObject(font);
}

}  // namespace

DesktopLyricWindow::DesktopLyricWindow(flutter::BinaryMessenger* messenger) {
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
  SetLayeredWindowAttributes(
      window_, RGB(0, 0, 0), static_cast<BYTE>(opacity_ * 255),
      LWA_COLORKEY | LWA_ALPHA);
  ShowWindow(window_, SW_SHOWNOACTIVATE);
  Redraw();
  return true;
}

void DesktopLyricWindow::DestroyWindow() {
  if (window_ == nullptr) return;
  HWND window = window_;
  window_ = nullptr;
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
  fill_ = static_cast<int>(IntOf(args, "fill", -1));
  current_ = current;
  next_ = next;
  Redraw();
}

void DesktopLyricWindow::ApplyStyle(const flutter::EncodableMap& args) {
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
    SetLayeredWindowAttributes(
        window_, RGB(0, 0, 0), static_cast<BYTE>(opacity_ * 255),
        LWA_COLORKEY | LWA_ALPHA);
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
  HBITMAP bitmap = CreateCompatibleBitmap(target, width, height);
  if (dc && bitmap) {
    const auto previous = SelectObject(dc, bitmap);
    FillRect(dc, &client, static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
    const int split = height * 3 / 5;
    RECT current{36, 6, width - 36, next_.empty() ? height - 6 : split};
    RECT next{18, split + 2, width - 18, height - 6};
    DrawLine(dc, current_.empty() ? L"Koyze" : current_, current, font_size_,
             true, word_start_, word_end_, fill_);
    DrawLine(dc, next_, next, std::max(13, font_size_ * 2 / 3), false);
    if (hovered_ && !locked_) DrawLock(dc);
    BitBlt(target, 0, 0, width, height, dc, 0, 0, SRCCOPY);
    SelectObject(dc, previous);
  }
  if (bitmap) DeleteObject(bitmap);
  if (dc) DeleteDC(dc);
  EndPaint(window_, &paint);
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
      // 色键透明区域收不到鼠标消息，跨过文字和按钮之间的空隙仍需保留按钮。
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
    case WM_MOUSEWHEEL: {
      if (self->locked_) return 0;
      const int delta = GET_WHEEL_DELTA_WPARAM(wparam) > 0 ? 2 : -2;
      self->font_size_ = std::clamp(self->font_size_ + delta,
                                    kMinFontSize, kMaxFontSize);
      self->ResizeForFont();
      self->Redraw();
      flutter::EncodableMap payload;
      payload[flutter::EncodableValue("fontSize")] =
          flutter::EncodableValue(self->font_size_);
      self->EmitEvent("style", &payload);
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
