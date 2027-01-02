#ifndef RUNNER_AUDIO_FILES_H_
#define RUNNER_AUDIO_FILES_H_

#include <windows.h>
#include <shellapi.h>
#include <shlobj.h>
#include <flutter/encodable_value.h>
#include <string>

namespace audio_files {
constexpr ULONG_PTR kOpen = 0x4b5a4155;

inline bool SetValue(const std::wstring& key, const std::wstring& name,
                     const std::wstring& value) {
  return RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), name.c_str(), REG_SZ,
                         value.c_str(), static_cast<DWORD>(
                             (value.size() + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
}

// Register only the current user's player. Windows owns the default choice.
inline bool Register(const flutter::EncodableList& extensions) {
  std::wstring path(32768, L'\0');
  const DWORD size =
      GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
  if (!size || size >= path.size()) return false;
  path.resize(size);
  const std::wstring app = L"Software\\Koyze\\Capabilities";
  const std::wstring type = L"Software\\Classes\\Koyze.Audio";
  const std::wstring exe = L"\"" + path + L"\"";
  if (!SetValue(type, L"", L"Koyze Audio") ||
      !SetValue(type + L"\\DefaultIcon", L"", exe + L",0") ||
      !SetValue(type + L"\\shell\\open\\command", L"", exe + L" \"%1\"") ||
      !SetValue(app, L"ApplicationName", L"Koyze") ||
      !SetValue(app, L"ApplicationDescription", L"Koyze music player")) {
    return false;
  }
  for (const auto& item : extensions) {
    const auto* ext = std::get_if<std::string>(&item);
    if (!ext || ext->empty() ||
        ext->find_first_not_of("abcdefghijklmnopqrstuvwxyz0123456789") !=
            std::string::npos) return false;
    const auto suffix = L"." + std::wstring(ext->begin(), ext->end());
    if (!SetValue(app + L"\\FileAssociations", suffix, L"Koyze.Audio") ||
        !SetValue(L"Software\\Classes\\" + suffix + L"\\OpenWithProgids",
                  L"Koyze.Audio", L"")) return false;
  }
  if (!SetValue(L"Software\\RegisteredApplications", L"Koyze", app)) return false;
  SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
  return reinterpret_cast<INT_PTR>(ShellExecuteW(
      nullptr, L"open", L"ms-settings:defaultapps", nullptr, nullptr, SW_SHOW)) > 32;
}
}  // namespace audio_files
#endif
