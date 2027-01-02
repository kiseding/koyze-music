#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <flutter_windows.h>

#include "flutter_window.h"
#include "utils.h"
#include "audio_files.h"
#include "taskbar_controls.h"

namespace {

// 首页内容实测高度以 test/home_content_height_test.dart 为准；底部 Dock 和悬浮播放器
// 预留约 160px，低于这个高度首页就要滚动，
// 所以它是默认窗口高度的硬下限。（实测方式见 test/home_content_height_test.dart。）
constexpr int kHomeContentHeight = 977;
// 在内容下限之上再留出的呼吸余量。
constexpr int kBreathingRoom = 76;
// 桌面端默认高度 = 首页内容下限 + 呼吸余量。按「刚好装下首页且不局促」定，
// 而不是按屏幕高度的百分比——百分比在高分辨率屏上会开出一个几乎顶满整屏的窗口。
constexpr int kComfortableContentHeight = kHomeContentHeight + kBreathingRoom;
// 但小屏上不能顶满：最多占工作区高度的这个比例，其余留给桌面。
constexpr double kMaxWorkAreaFraction = 0.85;
// 屏幕实在放不下时的保底高度；再矮就交给首页自身滚动。
constexpr int kMinContentHeight = 560;
// 窗口可拖拽缩小的最小尺寸（逻辑单位），防止侧栏、歌单表与底栏被压坏。
constexpr int kMinWindowWidth = 900;
constexpr int kMinWindowHeight = 600;
// 窗口距屏幕上边缘的距离，以及底部至少留出的桌面高度，避免贴死任务栏。
constexpr int kWindowOrigin = 10;
constexpr int kBottomClearance = 20;
// Win32Window::Create 收的是窗口外框尺寸，而 Dart 侧拿到的是客户区
// （见 FlutterWindow::OnCreate 里的 GetClientArea）。沉浸式窗口的客户区
// 铺满外框，不再预留标题栏或一圈边框。
constexpr int kNonClientWidth = 0;
constexpr int kNonClientHeight = 0;
// PC 端默认窗口使用 4:3 横屏比例。
constexpr double kLandscapeWidthPerHeight = 4.0 / 3.0;

// 窗口控制键与侧栏共用顶部空间，客户区高度就是内容高度。
int ContentWidthFor(int content_height, int min_width) {
  const int scaled_width =
      static_cast<int>(content_height * kLandscapeWidthPerHeight);
  return scaled_width < min_width ? min_width : scaled_width;
}

// 把「想要的内容区高度」换算成 Create 需要的外框尺寸。Win32Window::Create 会把
// 这里返回的值乘上 DPI 缩放系数，所以用的是逻辑单位（Win32Window::Size 的字段是
// 无符号整数，转换一律显式写出——runner 带 /W4 /WX 编译）。
Win32Window::Size OuterSizeFor(int content_height, int min_width) {
  return Win32Window::Size(
      static_cast<unsigned int>(ContentWidthFor(content_height, min_width) +
                                kNonClientWidth),
      static_cast<unsigned int>(content_height + kNonClientHeight));
}

Win32Window::Size MinimumWindowSize() {
  const POINT origin = {kWindowOrigin, kWindowOrigin};
  HMONITOR monitor = ::MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY);
  int min_width = kMinWindowWidth;
  int min_height = kMinWindowHeight;

  MONITORINFO monitor_info{};
  monitor_info.cbSize = static_cast<DWORD>(sizeof(monitor_info));
  if (monitor != nullptr && ::GetMonitorInfoW(monitor, &monitor_info)) {
    const RECT work_area = monitor_info.rcWork;
    const double scale_factor = ::FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
    const int work_width =
        static_cast<int>((work_area.right - work_area.left) / scale_factor);
    const int work_height =
        static_cast<int>((work_area.bottom - work_area.top) / scale_factor);
    if (work_width > 0 && work_width < min_width) {
      min_width = work_width;
    }
    const int max_outer_height = work_height - kWindowOrigin - kBottomClearance;
    if (max_outer_height > 0 && max_outer_height < min_height) {
      min_height = max_outer_height;
    }
  }

  return Win32Window::Size(static_cast<unsigned int>(min_width),
                           static_cast<unsigned int>(min_height));
}

Win32Window::Size DefaultWindowSize(const Win32Window::Size& min_size) {
  const int min_width = static_cast<int>(min_size.width);
  const int min_content_height =
      static_cast<int>(min_size.height) - kNonClientHeight;
  const POINT origin = {kWindowOrigin, kWindowOrigin};
  HMONITOR monitor = ::MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY);

  MONITORINFO monitor_info{};
  monitor_info.cbSize = static_cast<DWORD>(sizeof(monitor_info));
  if (monitor == nullptr || !::GetMonitorInfoW(monitor, &monitor_info)) {
    return OuterSizeFor(kComfortableContentHeight, min_width);
  }

  const RECT work_area = monitor_info.rcWork;
  const double scale_factor = ::FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
  const int work_height =
      static_cast<int>((work_area.bottom - work_area.top) / scale_factor);

  // 外框高度 = 内容高度 + 非客户区，所以工作区里能容纳的内容高度要把上边距、
  // 底部留白和非客户区一并扣掉。
  const int max_content_height = work_height - kWindowOrigin -
                                 kBottomClearance - kNonClientHeight;

  // 三重约束取最小：舒适高度 / 工作区占比上限 / 实际能放下的高度。
  int content_height =
      static_cast<int>(work_height * kMaxWorkAreaFraction);
  if (content_height > kComfortableContentHeight) {
    content_height = kComfortableContentHeight;
  }
  if (content_height > max_content_height) {
    content_height = max_content_height;
  }
  if (content_height < kMinContentHeight) {
    content_height = kMinContentHeight;
  }
  if (content_height < min_content_height) {
    content_height = min_content_height;
  }

  return OuterSizeFor(content_height, min_width);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  if (TaskbarControls::ForwardAction(command_line)) return EXIT_SUCCESS;
  // 重启时等旧进程释放单实例互斥量和播放资源，再初始化 Flutter。
  if (!WaitForPatchRestart(command_line)) return EXIT_FAILURE;
#ifdef _DEBUG
  HANDLE instance_mutex =
      CreateMutexW(nullptr, FALSE, L"Local\\KoyzeDebugSingleInstance");
#else
  HANDLE instance_mutex =
      CreateMutexW(nullptr, FALSE, L"Local\\KoyzeSingleInstance");
#endif
  if (instance_mutex && GetLastError() == ERROR_ALREADY_EXISTS) {
    const UINT restore_message =
        RegisterWindowMessageW(L"Koyze.RestoreInstance");
    PostMessageW(HWND_BROADCAST, restore_message, 0, 0);
    const auto files = GetCommandLineArguments();
    if (!files.empty()) {
      HWND target = FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Koyze");
      for (int attempt = 0; !target && attempt < 10; ++attempt) {
        Sleep(50);
        target = FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Koyze");
      }
      for (const auto& file : files) {
        if (!target || file.empty() || file.size() > 131072) continue;
        COPYDATASTRUCT data{audio_files::kOpen, static_cast<DWORD>(file.size()),
                            const_cast<char*>(file.data())};
        SendMessageTimeoutW(target, WM_COPYDATA, 0,
                            reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG,
                            2000, nullptr);
      }
    }
    CloseHandle(instance_mutex);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(static_cast<unsigned int>(kWindowOrigin),
                            static_cast<unsigned int>(kWindowOrigin));
  Win32Window::Size min_size = MinimumWindowSize();
  Win32Window::Size size = DefaultWindowSize(min_size);
  window.SetMinSize(min_size);
  if (!window.Create(L"Koyze", origin, size)) {
    if (instance_mutex) {
      CloseHandle(instance_mutex);
    }
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (instance_mutex) {
    CloseHandle(instance_mutex);
  }
  return EXIT_SUCCESS;
}
