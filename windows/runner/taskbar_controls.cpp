#include "taskbar_controls.h"

#pragma warning(push, 0)
#include <shellapi.h>
#include <shobjidl.h>
#include <initguid.h>
#include <propkey.h>
#include <propvarutil.h>
#include <wrl/client.h>
#pragma warning(pop)

#include <cwchar>
#include <string>

#include "resource.h"

namespace {
using Microsoft::WRL::ComPtr;
constexpr UINT kFirst = 0x5100;
constexpr UINT kCount = 3;
constexpr const wchar_t* kArgs[] = {
    L"--media-previous", L"--media-toggle", L"--media-next"};
constexpr const char* kCommands[] = {"previous", "playPause", "next"};
constexpr int kIcons[] = {IDI_MEDIA_PREVIOUS, IDI_MEDIA_PLAY, IDI_MEDIA_NEXT};

const wchar_t* Label(UINT index, bool playing, bool toggle) {
  const bool zh = PRIMARYLANGID(GetUserDefaultUILanguage()) == LANG_CHINESE;
  if (index == 0) return zh ? L"上一首" : L"Previous";
  if (index == 2) return zh ? L"下一首" : L"Next";
  if (toggle) return zh ? L"播放 / 暂停" : L"Play / Pause";
  if (playing) return zh ? L"暂停" : L"Pause";
  return zh ? L"播放" : L"Play";
}

// Jump List tasks use the same button IDs as the thumbnail toolbar.
void InstallTasks() {
  std::wstring exe(32768, L'\0');
  const DWORD length =
      GetModuleFileNameW(nullptr, exe.data(), static_cast<DWORD>(exe.size()));
  if (!length || length >= exe.size()) return;
  exe.resize(length);
  ComPtr<ICustomDestinationList> list;
  ComPtr<IObjectCollection> tasks;
  if (FAILED(CoCreateInstance(CLSID_DestinationList, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&list))) ||
      FAILED(CoCreateInstance(CLSID_EnumerableObjectCollection, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&tasks)))) return;
  for (UINT i = 0; i < kCount; ++i) {
    ComPtr<IShellLinkW> link;
    ComPtr<IPropertyStore> properties;
    if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&link))) ||
        FAILED(link->SetPath(exe.c_str())) ||
        FAILED(link->SetArguments(kArgs[i])) ||
        FAILED(link->SetIconLocation(exe.c_str(), -kIcons[i])) ||
        FAILED(link.As(&properties))) return;
    PROPVARIANT title{};
    if (FAILED(InitPropVariantFromString(Label(i, false, true), &title))) return;
    const HRESULT set = properties->SetValue(PKEY_Title, title);
    PropVariantClear(&title);
    if (FAILED(set) || FAILED(properties->Commit()) ||
        FAILED(tasks->AddObject(link.Get()))) return;
  }
  UINT slots = 0;
  ComPtr<IObjectArray> removed;
  if (FAILED(list->BeginList(&slots, IID_PPV_ARGS(&removed)))) return;
  if (FAILED(list->AddUserTasks(tasks.Get())) || FAILED(list->CommitList())) {
    list->AbortList();
  }
}
}  // namespace

TaskbarControls::TaskbarControls(HWND window)
    : window_(window), created_(RegisterWindowMessageW(L"TaskbarButtonCreated")) {}

bool TaskbarControls::ForwardAction(const wchar_t* arguments) {
  if (!arguments || !*arguments) return false;
  int argc = 0;
  LPWSTR* argv = CommandLineToArgvW(arguments, &argc);
  if (!argv) return false;
  bool matched = false;
  if (argc == 1) {
    for (UINT i = 0; i < kCount; ++i) {
      if (std::wcscmp(argv[0], kArgs[i]) != 0) continue;
      HWND target = FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Koyze");
      if (target) {
        PostMessageW(target, WM_COMMAND, MAKEWPARAM(kFirst + i, THBN_CLICKED),
                     0);
      }
      matched = true;
      break;
    }
  }
  LocalFree(argv);
  return matched;
}

bool TaskbarControls::HandleMessage(UINT message) {
  if (message == WM_DPICHANGED) Refresh();
  if (created_ == 0 || message != created_) return false;
  ready_ = true;
  added_ = false;
  Refresh();
  if (!tasks_installed_) {
    tasks_installed_ = true;
    InstallTasks();
  }
  return true;
}

const char* TaskbarControls::Clicked(UINT message, WPARAM wparam) const {
  if (message != WM_COMMAND || HIWORD(wparam) != THBN_CLICKED || !active_) return nullptr;
  const UINT index = LOWORD(wparam) - kFirst;
  if (index >= kCount || (index == 0 && !previous_) || (index == 2 && !next_)) {
    return nullptr;
  }
  return kCommands[index];
}

void TaskbarControls::Update(bool active, bool playing, bool previous, bool next) {
  if (added_ && active == active_ && playing == playing_ &&
      previous == previous_ && next == next_) return;
  active_ = active;
  playing_ = playing;
  previous_ = previous;
  next_ = next;
  Refresh();
}

void TaskbarControls::Refresh() {
  if (!ready_) return;
  ComPtr<ITaskbarList3> bar;
  if (FAILED(CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&bar))) || FAILED(bar->HrInit())) return;
  THUMBBUTTON buttons[kCount]{};
  const bool enabled[] = {previous_, active_, next_};
  const int size = GetSystemMetricsForDpi(SM_CXSMICON, GetDpiForWindow(window_));
  for (UINT i = 0; i < kCount; ++i) {
    auto& button = buttons[i];
    button.dwMask = static_cast<THUMBBUTTONMASK>(THB_ICON | THB_TOOLTIP | THB_FLAGS);
    button.iId = kFirst + i;
    button.dwFlags = active_ && enabled[i] ? THBF_ENABLED : THBF_DISABLED;
    const int icon = i == 1 && playing_ ? IDI_MEDIA_PAUSE : kIcons[i];
    button.hIcon = static_cast<HICON>(LoadImageW(
        GetModuleHandleW(nullptr), MAKEINTRESOURCEW(icon), IMAGE_ICON, size, size, LR_DEFAULTCOLOR));
    wcscpy_s(button.szTip, Label(i, playing_, false));
  }
  // A tray restore can recreate the taskbar button but keep its existing toolbar.
  if (added_ || FAILED(bar->ThumbBarAddButtons(window_, kCount, buttons))) {
    added_ = SUCCEEDED(bar->ThumbBarUpdateButtons(window_, kCount, buttons));
  } else {
    added_ = true;
  }
  for (auto& button : buttons) {
    if (button.hIcon) DestroyIcon(button.hIcon);
  }
}
