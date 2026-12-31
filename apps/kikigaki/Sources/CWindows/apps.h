#pragma once

#include <windows.h>

#include <mmdeviceapi.h>

#include <string>

/// `name`（小文字の実行ファイル名）のアプリの、一番外側のプロセス。動いていなければ0。
/// いくつもあれば、音を出しているものを選ぶ。差が無ければ `current` のままにする。
DWORD processOfApp(IMMDeviceEnumerator *enumerator, const std::wstring &name, DWORD current);
