#pragma once

#include <windows.h>

#include <string>

inline std::wstring wide(const char *text) {
  int count = MultiByteToWideChar(CP_UTF8, 0, text, -1, nullptr, 0);
  if (count <= 0) return {};
  std::wstring result(count, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text, -1, &result[0], count);
  result.resize(count - 1);
  return result;
}

inline std::string utf8(const wchar_t *text) {
  int count = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (count <= 0) return {};
  std::string result(count, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text, -1, &result[0], count, nullptr, nullptr);
  result.resize(count - 1);
  return result;
}
