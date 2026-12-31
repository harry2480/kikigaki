#pragma once

#include <windows.h>

#include <mmdeviceapi.h>

template <class T>
class Com {
 public:
  Com() = default;
  Com(const Com &) = delete;
  Com &operator=(const Com &) = delete;
  ~Com() { reset(); }
  void reset() {
    if (pointer) pointer->Release();
    pointer = nullptr;
  }
  T **out() {
    reset();
    return &pointer;
  }
  void **raw() { return reinterpret_cast<void **>(out()); }
  T *operator->() const { return pointer; }
  T *get() const { return pointer; }

 private:
  T *pointer = nullptr;
};

/// COMを使う間だけ持つ。
class Apartment {
 public:
  Apartment() : result(CoInitializeEx(nullptr, COINIT_MULTITHREADED)) {}
  ~Apartment() {
    if (SUCCEEDED(result)) CoUninitialize();
  }

 private:
  HRESULT result;
};

inline HRESULT makeEnumerator(Com<IMMDeviceEnumerator> &enumerator) {
  return CoCreateInstance(
      __uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, __uuidof(IMMDeviceEnumerator),
      enumerator.raw());
}
