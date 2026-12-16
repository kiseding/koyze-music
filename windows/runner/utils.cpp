#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <cwchar>
#include <iostream>

namespace {
constexpr wchar_t kRestartPrefix[] = L"--koyze-restart-after=";
}

bool StartPatchRestart() {
  // 直接启动当前 exe，保留便携版所在目录和含空格的 Unicode 路径。
  constexpr DWORD capacity = 32768;
  std::wstring path(capacity, L'\0');
  const DWORD length = GetModuleFileNameW(nullptr, path.data(), capacity);
  if (length == 0 || length >= capacity) return false;
  path.resize(length);
  std::wstring command = L"\"" + path + L"\" " + kRestartPrefix +
                         std::to_wstring(GetCurrentProcessId());
  STARTUPINFOW startup{};
  startup.cb = static_cast<DWORD>(sizeof(startup));
  PROCESS_INFORMATION process{};
  if (!CreateProcessW(path.c_str(), command.data(), nullptr, nullptr, FALSE,
                      0, nullptr, nullptr, &startup, &process)) {
    return false;
  }
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return true;
}

bool WaitForPatchRestart(const wchar_t* command_line) {
  const size_t length = std::wcslen(kRestartPrefix);
  if (std::wcsncmp(command_line, kRestartPrefix, length) != 0) return true;
  wchar_t* end = nullptr;
  const DWORD pid = std::wcstoul(command_line + length, &end, 10);
  if (pid == 0 || *end != L'\0' || pid == GetCurrentProcessId()) return false;
  HANDLE previous = OpenProcess(SYNCHRONIZE, FALSE, pid);
  if (!previous) return GetLastError() == ERROR_INVALID_PARAMETER;
  const DWORD status = WaitForSingleObject(previous, 30000);
  CloseHandle(previous);
  return status == WAIT_OBJECT_0;
}

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE *unused;
    if (freopen_s(&unused, "CONOUT$", "w", stdout)) {
      _dup2(_fileno(stdout), 1);
    }
    if (freopen_s(&unused, "CONOUT$", "w", stderr)) {
      _dup2(_fileno(stdout), 2);
    }
    std::ios::sync_with_stdio();
    FlutterDesktopResyncOutputStreams();
  }
}

std::vector<std::string> GetCommandLineArguments() {
  // Convert the UTF-16 command line arguments to UTF-8 for the Engine to use.
  int argc;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::vector<std::string>();
  }

  std::vector<std::string> command_line_arguments;

  // Skip the first argument as it's the binary name.
  for (int i = 1; i < argc; i++) {
    if (std::wcsncmp(argv[i], kRestartPrefix, std::wcslen(kRestartPrefix)) == 0) {
      continue;
    }
    command_line_arguments.push_back(Utf8FromUtf16(argv[i]));
  }

  ::LocalFree(argv);

  return command_line_arguments;
}

std::string Utf8FromUtf16(const wchar_t* utf16_string) {
  if (utf16_string == nullptr) {
    return std::string();
  }
  // First, find the length of the string with a safe upper bound (CWE-126).
  // UNICODE_STRING_MAX_CHARS (32767) is the maximum length of a UNICODE_STRING.
  int input_length = static_cast<int>(wcsnlen(utf16_string, UNICODE_STRING_MAX_CHARS));
  // Now use that bounded length to determine the required buffer size.
  // When an explicit length is passed, WideCharToMultiByte does not include
  // the null terminator in its returned size.
  int target_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, nullptr, 0, nullptr, nullptr);
  std::string utf8_string;
  if (target_length == 0 || static_cast<size_t>(target_length) > utf8_string.max_size()) {
    return utf8_string;
  }
  utf8_string.resize(target_length);
  int converted_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, utf8_string.data(), target_length, nullptr, nullptr);
  if (converted_length == 0) {
    return std::string();
  }
  return utf8_string;
}
