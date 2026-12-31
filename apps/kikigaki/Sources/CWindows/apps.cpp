#define NOMINMAX
#include "apps.h"

#include <audiopolicy.h>
#include <tlhelp32.h>

#include <algorithm>
#include <cwctype>
#include <map>
#include <set>
#include <vector>

#include "CWindows.h"
#include "com.h"
#include "text.h"

#pragma comment(lib, "version.lib")

namespace {

/// 音を出す前から選べるようにするアプリ。会議に入る前に選んでおける。
const wchar_t *const meetingApps[] = {L"zoom.exe"};
/// ほかのアプリの中で画面を出す部品。Teamsなどの音は、これが鳴らす。
const wchar_t *const embeddedBrowser = L"msedgewebview2.exe";

struct Process {
  DWORD parent;
  /// 小文字の実行ファイル名。
  std::wstring name;
};

using Processes = std::map<DWORD, Process>;

std::wstring lowercase(std::wstring text) {
  std::transform(text.begin(), text.end(), text.begin(), std::towlower);
  return text;
}

Processes runningProcesses() {
  Processes found;
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return found;
  PROCESSENTRY32W entry = {};
  entry.dwSize = sizeof(entry);
  for (BOOL more = Process32FirstW(snapshot, &entry); more; more = Process32NextW(snapshot, &entry)) {
    found[entry.th32ProcessID] = {entry.th32ParentProcessID, lowercase(entry.szExeFile)};
  }
  CloseHandle(snapshot);
  return found;
}

/// 音を鳴らすのは子のプロセスのことが多い。同じアプリの中で、一番外側のプロセスを返す。
DWORD outermost(const Processes &processes, DWORD id) {
  std::set<DWORD> seen;
  while (seen.insert(id).second) {
    auto process = processes.find(id);
    if (process == processes.end()) break;
    auto parent = processes.find(process->second.parent);
    if (parent == processes.end()) break;
    if (parent->second.name != process->second.name && process->second.name != embeddedBrowser) {
      break;
    }
    id = parent->first;
  }
  return id;
}

/// 音を扱っているプロセスと、今鳴らしているか。どの出力先のものも含む。
std::map<DWORD, bool> soundingProcesses(IMMDeviceEnumerator *enumerator) {
  std::map<DWORD, bool> found;
  Com<IMMDeviceCollection> devices;
  UINT deviceCount = 0;
  if (FAILED(enumerator->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, devices.out())) ||
      FAILED(devices->GetCount(&deviceCount))) {
    return found;
  }
  for (UINT index = 0; index < deviceCount; index++) {
    Com<IMMDevice> device;
    Com<IAudioSessionManager2> manager;
    Com<IAudioSessionEnumerator> sessions;
    int count = 0;
    if (FAILED(devices->Item(index, device.out())) ||
        FAILED(device->Activate(
            __uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr, manager.raw())) ||
        FAILED(manager->GetSessionEnumerator(sessions.out())) ||
        FAILED(sessions->GetCount(&count))) {
      continue;
    }
    for (int item = 0; item < count; item++) {
      Com<IAudioSessionControl> control;
      Com<IAudioSessionControl2> details;
      AudioSessionState state = AudioSessionStateExpired;
      DWORD id = 0;
      if (FAILED(sessions->GetSession(item, control.out())) ||
          FAILED(control->QueryInterface(__uuidof(IAudioSessionControl2), details.raw())) ||
          FAILED(details->GetState(&state)) || state == AudioSessionStateExpired ||
          // Windowsの通知音は、どのアプリのものでもない
          details->IsSystemSoundsSession() == S_OK || FAILED(details->GetProcessId(&id)) ||
          id == 0) {
        continue;
      }
      found[id] = found[id] || state == AudioSessionStateActive;
    }
  }
  return found;
}

/// 実行ファイルに書かれている、アプリの名前。
std::string description(const std::wstring &path) {
  DWORD ignored = 0;
  DWORD size = GetFileVersionInfoSizeW(path.c_str(), &ignored);
  std::vector<BYTE> data(size);
  if (size == 0 || !GetFileVersionInfoW(path.c_str(), 0, size, data.data())) return {};
  struct Language {
    WORD language, page;
  } *languages = nullptr;
  UINT length = 0;
  if (!VerQueryValueW(
          data.data(), L"\\VarFileInfo\\Translation", reinterpret_cast<void **>(&languages),
          &length) ||
      length < sizeof(Language)) {
    return {};
  }
  wchar_t key[64];
  swprintf_s(
      key, L"\\StringFileInfo\\%04x%04x\\FileDescription", languages->language, languages->page);
  wchar_t *text = nullptr;
  if (!VerQueryValueW(data.data(), key, reinterpret_cast<void **>(&text), &length) || length == 0) {
    return {};
  }
  return utf8(text);
}

/// 画面に出す名前。読めなければ、拡張子を除いた実行ファイル名。
std::string displayName(DWORD id, const std::wstring &name) {
  std::string result;
  if (HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, id)) {
    std::vector<wchar_t> path(32768);
    DWORD length = static_cast<DWORD>(path.size());
    if (QueryFullProcessImageNameW(process, 0, path.data(), &length)) {
      result = description(path.data());
    }
    CloseHandle(process);
  }
  if (result.find_first_not_of(' ') != std::string::npos) return result;
  return utf8(name.substr(0, name.rfind(L'.')).c_str());
}

}  // namespace

DWORD processOfApp(IMMDeviceEnumerator *enumerator, const std::wstring &name, DWORD current) {
  Processes processes = runningProcesses();
  // 0は動いているだけ、1は音を扱っている、2は今鳴らしている
  std::map<DWORD, int> ranks;
  for (const auto &[id, process] : processes) {
    if (process.name == name && outermost(processes, id) == id) ranks[id] = 0;
  }
  for (const auto &[id, isPlaying] : soundingProcesses(enumerator)) {
    auto rank = ranks.find(outermost(processes, id));
    if (rank != ranks.end()) rank->second = std::max(rank->second, isPlaying ? 2 : 1);
  }
  DWORD best = ranks.count(current) ? current : 0;
  for (const auto &[id, rank] : ranks) {
    if (best == 0 || rank > ranks[best]) best = id;
  }
  return best;
}

void kk_apps(void (*found)(void *, const char *, const char *), void *context) {
  Apartment apartment;
  Com<IMMDeviceEnumerator> enumerator;
  if (FAILED(makeEnumerator(enumerator))) return;
  Processes processes = runningProcesses();
  std::map<std::wstring, DWORD> apps;
  auto add = [&](DWORD id) {
    auto process = processes.find(outermost(processes, id));
    if (process != processes.end() && process->first != GetCurrentProcessId()) {
      apps.emplace(process->second.name, process->first);
    }
  };
  for (const auto &[id, isPlaying] : soundingProcesses(enumerator.get())) add(id);
  for (const auto &[id, process] : processes) {
    if (std::find(std::begin(meetingApps), std::end(meetingApps), process.name) !=
        std::end(meetingApps)) {
      add(id);
    }
  }
  for (const auto &[name, id] : apps) {
    found(context, utf8(name.c_str()).c_str(), displayName(id, name).c_str());
  }
}
