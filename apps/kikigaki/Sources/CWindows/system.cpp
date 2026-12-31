#define NOMINMAX
// windows.hより先に読まないと、古いwinsock.hと定義が重なる
#include <winsock2.h>

#include "text.h"

#include <iphlpapi.h>
#include <netioapi.h>
#include <shellapi.h>
#include <wincred.h>

#include <cstdlib>
#include <cstring>

#include "CWindows.h"

#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "iphlpapi.lib")
#pragma comment(lib, "shell32.lib")

void *kk_stay_awake(void) {
  wchar_t reason[] = L"講演を録音しています";
  REASON_CONTEXT context = {};
  context.Version = POWER_REQUEST_CONTEXT_VERSION;
  context.Flags = POWER_REQUEST_CONTEXT_SIMPLE_STRING;
  context.Reason.SimpleReasonString = reason;
  HANDLE request = PowerCreateRequest(&context);
  if (request == INVALID_HANDLE_VALUE) return nullptr;
  PowerSetRequest(request, PowerRequestSystemRequired);
  // 電池で動いているとき、画面が消えた後も録音を続けさせる
  PowerSetRequest(request, PowerRequestExecutionRequired);
  return request;
}

void kk_allow_sleep(void *request) {
  if (request) CloseHandle(request);
}

bool kk_is_online(void) {
  NL_NETWORK_CONNECTIVITY_HINT hint = {};
  if (GetNetworkConnectivityHint(&hint) != NO_ERROR) return true;
  return hint.ConnectivityLevel != NetworkConnectivityLevelHintNone;
}

bool kk_recycle(const char *path) {
  std::wstring from = wide(path);
  for (auto &letter : from) {
    if (letter == L'/') letter = L'\\';
  }
  // 名前の並びの終わりを表す、2つ目の終端
  from.push_back(L'\0');
  SHFILEOPSTRUCTW operation = {};
  operation.wFunc = FO_DELETE;
  operation.pFrom = from.c_str();
  // ごみ箱に入れられず完全に消えるときだけは、Windowsに確かめさせる
  operation.fFlags =
      FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_WANTNUKEWARNING | FOF_SILENT | FOF_NOERRORUI;
  return SHFileOperationW(&operation) == 0 && !operation.fAnyOperationsAborted;
}

char *kk_credential(const char *target) {
  PCREDENTIALW credential = nullptr;
  if (!CredReadW(wide(target).c_str(), CRED_TYPE_GENERIC, 0, &credential)) return nullptr;
  // cmdkeyは、値をUTF-16で入れる
  std::wstring value(
      reinterpret_cast<const wchar_t *>(credential->CredentialBlob),
      credential->CredentialBlobSize / sizeof(wchar_t));
  SecureZeroMemory(credential->CredentialBlob, credential->CredentialBlobSize);
  CredFree(credential);
  return _strdup(utf8(value.c_str()).c_str());
}

void kk_free(char *text) {
  if (!text) return;
  SecureZeroMemory(text, std::strlen(text));
  std::free(text);
}
