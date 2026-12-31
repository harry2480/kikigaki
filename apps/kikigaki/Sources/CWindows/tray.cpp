#define NOMINMAX
#include "text.h"

#include <shellapi.h>

#include "CWindows.h"

#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "user32.lib")

namespace {

constexpr UINT trayMessage = WM_APP + 1;
constexpr UINT_PTR openItem = 1, quitItem = 2;

std::wstring address;
bool (*readState)(char *, int32_t);
UINT taskbarCreated;
NOTIFYICONDATAW icon = {};

std::wstring stateText(bool *isRecording) {
  char text[256] = {};
  bool recording = readState(text, sizeof(text));
  if (isRecording) *isRecording = recording;
  return wide(text);
}

void update(DWORD action) {
  std::wstring tip = L"Kikigaki " + stateText(nullptr);
  if (action == NIM_MODIFY && tip == icon.szTip) return;
  wcsncpy_s(icon.szTip, tip.c_str(), _TRUNCATE);
  Shell_NotifyIconW(action, &icon);
}

void openPage() {
  ShellExecuteW(nullptr, L"open", address.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
}

void quit(HWND window) {
  bool isRecording = false;
  std::wstring state = stateText(&isRecording);
  if (isRecording) {
    std::wstring message = state + L"です。録音を止めて終了しますか。\nここまでの音声は保存されます。";
    if (MessageBoxW(
            window, message.c_str(), L"Kikigaki",
            MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2 | MB_SETFOREGROUND) != IDYES) {
      return;
    }
  }
  DestroyWindow(window);
}

void showMenu(HWND window) {
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING | MF_DISABLED, 0, stateText(nullptr).c_str());
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, openItem, L"画面を開く");
  AppendMenuW(menu, MF_STRING, quitItem, L"Kikigakiを終了");
  POINT point;
  GetCursorPos(&point);
  // 前に出しておかないと、ほかの場所を押してもメニューが閉じない
  SetForegroundWindow(window);
  UINT chosen = TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY, point.x, point.y, 0, window, nullptr);
  DestroyMenu(menu);
  if (chosen == openItem) openPage();
  if (chosen == quitItem) quit(window);
}

LRESULT CALLBACK handle(HWND window, UINT message, WPARAM wide, LPARAM low) {
  if (message == taskbarCreated) {
    // エクスプローラーが起動し直すと、アイコンが消える
    update(NIM_ADD);
    return 0;
  }
  switch (message) {
    case trayMessage:
      if (low == WM_LBUTTONUP) openPage();
      if (low == WM_RBUTTONUP) showMenu(window);
      return 0;
    case WM_TIMER: update(NIM_MODIFY); return 0;
    case WM_CLOSE: quit(window); return 0;
    case WM_DESTROY: PostQuitMessage(0); return 0;
    default: return DefWindowProcW(window, message, wide, low);
  }
}

}  // namespace

bool kk_relaunch_hidden(const char *argument) {
  wchar_t path[32768];
  DWORD length = GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
  if (length == 0 || length == ARRAYSIZE(path)) return false;
  std::wstring command = L"\"" + std::wstring(path) + L"\" " + wide(argument);
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process = {};
  // 窓の無いコンソールを持たせると、後で呼ぶプログラムもそれを使い、黒い窓が出ない
  if (!CreateProcessW(
          path, &command[0], nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr,
          &startup, &process)) {
    return false;
  }
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return true;
}

void kk_run_tray(const char *url, bool (*state)(char *text, int32_t capacity)) {
  address = wide(url);
  readState = state;
  taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");

  WNDCLASSW type = {};
  type.lpfnWndProc = handle;
  type.hInstance = GetModuleHandleW(nullptr);
  type.lpszClassName = L"Kikigaki";
  RegisterClassW(&type);
  // 画面には出さない。TaskbarCreatedを受け取るため、メッセージ専用の窓にはしない
  HWND window = CreateWindowExW(
      0, type.lpszClassName, L"Kikigaki", WS_OVERLAPPED, 0, 0, 0, 0, nullptr, nullptr,
      type.hInstance, nullptr);

  icon.cbSize = sizeof(icon);
  icon.hWnd = window;
  icon.uID = 1;
  icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  icon.uCallbackMessage = trayMessage;
  icon.hIcon = LoadIconW(nullptr, MAKEINTRESOURCEW(32512))  /* IDI_APPLICATION */;
  update(NIM_ADD);
  SetTimer(window, 1, 500, nullptr);

  MSG message;
  while (GetMessageW(&message, nullptr, 0, 0) > 0) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
  Shell_NotifyIconW(NIM_DELETE, &icon);
}

void kk_show_error(const char *message) {
  MessageBoxW(
      nullptr, wide(message).c_str(), L"Kikigaki", MB_OK | MB_ICONERROR | MB_SETFOREGROUND);
}
