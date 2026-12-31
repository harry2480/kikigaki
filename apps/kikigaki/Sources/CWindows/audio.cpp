#define NOMINMAX
#include "text.h"

#include <initguid.h>
// initguid.hの後に読むと、GUIDの実体も作られる
#include <audioclient.h>
#include <audioclientactivationparams.h>
#include <mmdeviceapi.h>
// 機器の名前の定義。mmdeviceapi.hの後に読む
#include <functiondiscoverykeys_devpkey.h>
#include <avrt.h>
#include <mmreg.h>
#include <objidl.h>
#include <ks.h>
#include <ksmedia.h>

#include <algorithm>
#include <atomic>
#include <mutex>
#include <thread>
#include <vector>

#include "CWindows.h"
#include "apps.h"
#include "com.h"

#pragma comment(lib, "avrt.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "mmdevapi.lib")

namespace {

constexpr int sampleRate = 16000;
/// 100ナノ秒を単位とした1秒。
constexpr int64_t second = 10'000'000;

std::wstring identifier(IMMDevice *device) {
  LPWSTR text = nullptr;
  if (FAILED(device->GetId(&text)) || !text) return {};
  std::wstring result = text;
  CoTaskMemFree(text);
  return result;
}

std::string name(IMMDevice *device) {
  Com<IPropertyStore> properties;
  if (FAILED(device->OpenPropertyStore(STGM_READ, properties.out()))) return {};
  PROPVARIANT value;
  PropVariantInit(&value);
  std::string result;
  if (SUCCEEDED(properties->GetValue(PKEY_Device_FriendlyName, &value)) && value.vt == VT_LPWSTR) {
    result = utf8(value.pwszVal);
  }
  PropVariantClear(&value);
  return result;
}

int64_t now() {
  LARGE_INTEGER count, frequency;
  QueryPerformanceCounter(&count);
  QueryPerformanceFrequency(&frequency);
  // 起動から長くたっていても、掛け算であふれないようにする
  return count.QuadPart / frequency.QuadPart * second +
         count.QuadPart % frequency.QuadPart * second / frequency.QuadPart;
}

int32_t code(HRESULT status) {
  switch (status) {
    case E_ACCESSDENIED: return KK_DENIED;
    case E_NOTFOUND: return KK_NOT_FOUND;
    case AUDCLNT_E_DEVICE_INVALIDATED: return KK_LOST;
    default: return FAILED(status) ? static_cast<int32_t>(status) : KK_LOST;
  }
}

/// アプリの音の口が開くのを待つ。Windowsが別のスレッドから呼ぶ。
class Activation final : public IActivateAudioInterfaceCompletionHandler, public IAgileObject {
 public:
  explicit Activation(DWORD process) {
    params.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
    params.ProcessLoopbackParams.TargetProcessId = process;
    // 子のプロセスが鳴らす音も含める
    params.ProcessLoopbackParams.ProcessLoopbackMode =
        PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE;
  }

  /// `process` と、そこから起動したプロセスの音の口を開く。
  static HRESULT open(DWORD process, Com<IAudioClient> &client) {
    Com<Activation> activation;
    *activation.out() = new Activation(process);
    PROPVARIANT value = {};
    value.vt = VT_BLOB;
    value.blob.cbSize = sizeof(activation->params);
    value.blob.pBlobData = reinterpret_cast<BYTE *>(&activation->params);
    Com<IActivateAudioInterfaceAsyncOperation> operation;
    HRESULT status = ActivateAudioInterfaceAsync(
        VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK, __uuidof(IAudioClient), &value, activation.get(),
        operation.out());
    if (FAILED(status)) return status;
    if (WaitForSingleObject(activation->done, 5000) != WAIT_OBJECT_0) {
      return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
    }
    HRESULT result = E_FAIL;
    Com<IUnknown> opened;
    status = operation->GetActivateResult(&result, opened.out());
    if (FAILED(status)) return status;
    if (FAILED(result)) return result;
    return opened->QueryInterface(__uuidof(IAudioClient), client.raw());
  }

  STDMETHODIMP ActivateCompleted(IActivateAudioInterfaceAsyncOperation *) override {
    SetEvent(done);
    return S_OK;
  }

  STDMETHODIMP QueryInterface(REFIID id, void **object) override {
    if (id == __uuidof(IUnknown) || id == __uuidof(IActivateAudioInterfaceCompletionHandler)) {
      *object = static_cast<IActivateAudioInterfaceCompletionHandler *>(this);
    } else if (id == __uuidof(IAgileObject)) {
      *object = static_cast<IAgileObject *>(this);
    } else {
      *object = nullptr;
      return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&references); }
  STDMETHODIMP_(ULONG) Release() override {
    ULONG left = InterlockedDecrement(&references);
    if (left == 0) delete this;
    return left;
  }

 private:
  ~Activation() { CloseHandle(done); }

  LONG references = 1;
  HANDLE done = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  AUDIOCLIENT_ACTIVATION_PARAMS params = {};
};

}  // namespace

struct kk_capture {
  Apartment apartment;
  Com<IMMDeviceEnumerator> enumerator;
  Com<IAudioClient> client;
  Com<IAudioCaptureClient> reader;
  std::wstring device;
  /// 1つのアプリの音だけを録るときの、実行ファイル名とプロセス。
  std::wstring app;
  DWORD process = 0;
  int channels = 0;
  bool isLoopback = false;
  int64_t checkedAt = 0;
  /// アプリの音は、Windowsが0.03秒ぶんしかためない。合図のたびに、専用のスレッドですぐに受け取る。
  std::thread receiver;
  HANDLE arrival = nullptr;
  std::atomic<bool> isClosing{false};
  /// 次の4つには、lockを通して触れる。
  std::mutex lock;
  /// 次に届くはずの音の時刻。
  int64_t expected = 0;
  int64_t receivedAt = 0;
  std::vector<float> ready;
  int32_t receiverStatus = KK_OK;
  /// 使えなくなったら、その理由。
  int32_t ending = KK_OK;

  HRESULT open(const char *id);
  HRESULT openApp(const char *name);
  HRESULT start(WAVEFORMATEX *format);
  bool isReplaced();
  void keepReceiving();
  int32_t receive();
  int32_t update();
  void fill(int64_t until);

  ~kk_capture() {
    isClosing = true;
    if (arrival) SetEvent(arrival);
    if (receiver.joinable()) receiver.join();
    if (client.get()) client->Stop();
    if (arrival) CloseHandle(arrival);
  }
};

HRESULT kk_capture::open(const char *id) {
  isLoopback = !id;
  HRESULT status = makeEnumerator(enumerator);
  if (FAILED(status)) return status;
  Com<IMMDevice> endpoint;
  status = isLoopback ? enumerator->GetDefaultAudioEndpoint(eRender, eConsole, endpoint.out())
                      : enumerator->GetDevice(wide(id).c_str(), endpoint.out());
  if (FAILED(status)) return status == E_ACCESSDENIED ? status : E_NOTFOUND;
  DWORD state = 0;
  if (FAILED(endpoint->GetState(&state)) || state != DEVICE_STATE_ACTIVE) return E_NOTFOUND;
  device = identifier(endpoint.get());

  status = endpoint->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, client.raw());
  if (FAILED(status)) return status;
  WAVEFORMATEX *format = nullptr;
  status = client->GetMixFormat(&format);
  if (FAILED(status)) return status;
  // 共有して使うときの形は、いつも32ビットの小数。違えば、間違った音を録るより失敗させる
  bool isFloat =
      format->wBitsPerSample == 32 &&
      (format->wFormatTag == WAVE_FORMAT_IEEE_FLOAT ||
       (format->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
        reinterpret_cast<WAVEFORMATEXTENSIBLE *>(format)->SubFormat ==
            KSDATAFORMAT_SUBTYPE_IEEE_FLOAT));
  if (!isFloat || format->nChannels == 0) {
    CoTaskMemFree(format);
    return AUDCLNT_E_UNSUPPORTED_FORMAT;
  }
  status = start(format);
  CoTaskMemFree(format);
  return status;
}

HRESULT kk_capture::openApp(const char *name) {
  isLoopback = true;
  app = wide(name);
  HRESULT status = makeEnumerator(enumerator);
  if (FAILED(status)) return status;
  process = processOfApp(enumerator.get(), app, 0);
  if (process == 0) return E_NOTFOUND;
  status = Activation::open(process, client);
  if (FAILED(status)) return status;
  // アプリの音の口は、いつもの形を答えない。こちらで決めた形に、Windowsが変えて渡す
  WAVEFORMATEX format = {};
  format.wFormatTag = WAVE_FORMAT_IEEE_FLOAT;
  format.nChannels = 2;
  format.wBitsPerSample = 32;
  format.nBlockAlign = format.nChannels * format.wBitsPerSample / 8;
  return start(&format);
}

HRESULT kk_capture::start(WAVEFORMATEX *format) {
  channels = format->nChannels;
  // 標本化周波数だけをWindowsに変えさせる
  format->nSamplesPerSec = sampleRate;
  format->nAvgBytesPerSec = sampleRate * format->nBlockAlign;
  DWORD flags = AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
  if (isLoopback) flags |= AUDCLNT_STREAMFLAGS_LOOPBACK;
  if (!app.empty()) flags |= AUDCLNT_STREAMFLAGS_EVENTCALLBACK;
  // 読むのが遅れても音を落とさないよう、2秒ぶんをためさせる
  HRESULT status =
      client->Initialize(AUDCLNT_SHAREMODE_SHARED, flags, 2 * second, 0, format, nullptr);
  if (FAILED(status)) return status;
  status = client->GetService(__uuidof(IAudioCaptureClient), reader.raw());
  if (FAILED(status)) return status;
  expected = receivedAt = checkedAt = now();
  if (!app.empty()) {
    arrival = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    status = client->SetEventHandle(arrival);
    if (FAILED(status)) return status;
    receiver = std::thread([this] { keepReceiving(); });
  }
  return client->Start();
}

/// 閉じるまで、合図のたびに受け取る。ほかの処理が混んでいても遅れないよう、音のための優先度で動かす。
void kk_capture::keepReceiving() {
  Apartment apartment;
  DWORD task = 0;
  HANDLE priority = AvSetMmThreadCharacteristicsW(L"Audio", &task);
  while (!isClosing) {
    WaitForSingleObject(arrival, 200);
    int32_t status = receive();
    if (status == KK_OK) continue;
    std::lock_guard<std::mutex> guard(lock);
    receiverStatus = status;
    break;
  }
  if (priority) AvRevertMmThreadCharacteristics(priority);
}

/// 録り直すべきか。いつもの出力先が変わったとき(イヤホンをつないだときなど)と、
/// 選んだアプリが終わったか、同じアプリの別のプロセスが鳴らし始めたとき。
bool kk_capture::isReplaced() {
  if (!app.empty()) return processOfApp(enumerator.get(), app, process) != process;
  Com<IMMDevice> current;
  return FAILED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole, current.out())) ||
         identifier(current.get()) != device;
}

/// `until` までを無音で埋める。
void kk_capture::fill(int64_t until) {
  if (until <= expected) return;
  ready.insert(ready.end(), static_cast<size_t>((until - expected) * sampleRate / second), 0.0f);
  expected = until;
}

/// Windowsがためている音を、すべて `ready` に移す。
int32_t kk_capture::receive() {
  std::lock_guard<std::mutex> guard(lock);
  while (true) {
    UINT32 waiting = 0;
    HRESULT status = reader->GetNextPacketSize(&waiting);
    if (FAILED(status)) return code(status);
    if (waiting == 0) break;
    BYTE *data = nullptr;
    UINT32 frames = 0;
    DWORD flags = 0;
    UINT64 position = 0, time = 0;
    status = reader->GetBuffer(&data, &frames, &flags, &position, &time);
    if (FAILED(status)) return code(status);
    if (status == AUDCLNT_S_BUFFER_EMPTY) break;
    receivedAt = now();
    int64_t start = (flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR) ? expected
                                                                  : static_cast<int64_t>(time);
    // 何も鳴っていない間は、音が届かない。前後の時刻がずれないように無音を足す
    if (isLoopback && start > expected + second / 20) fill(std::min(start, receivedAt));
    const float *samples = reinterpret_cast<const float *>(data);
    for (UINT32 frame = 0; frame < frames; frame++) {
      float sum = 0;
      if (!(flags & AUDCLNT_BUFFERFLAGS_SILENT)) {
        for (int channel = 0; channel < channels; channel++) {
          sum += samples[frame * channels + channel];
        }
      }
      ready.push_back(sum / channels);
    }
    expected = std::max(expected, start) + static_cast<int64_t>(frames) * second / sampleRate;
    status = reader->ReleaseBuffer(frames);
    if (FAILED(status)) return code(status);
  }
  return KK_OK;
}

/// 届いた音を `ready` に移し、使い続けられるかを確かめる。
int32_t kk_capture::update() {
  int32_t status = app.empty() ? receive() : KK_OK;
  if (status != KK_OK) return status;
  int64_t time = now();
  if (isLoopback) {
    {
      std::lock_guard<std::mutex> guard(lock);
      if (receiverStatus != KK_OK) return receiverStatus;
      if (expected + second / 5 < time) fill(time - second / 10);
    }
    if (checkedAt + second < time) {
      checkedAt = time;
      if (isReplaced()) return KK_LOST;
    }
  } else if (receivedAt + 3 * second < time) {
    // マイクは、静かでも音が届き続ける。届かなければ止まっている
    return KK_LOST;
  }
  return KK_OK;
}

void kk_microphones(void (*found)(void *, const char *, const char *), void *context) {
  Apartment apartment;
  Com<IMMDeviceEnumerator> enumerator;
  if (FAILED(makeEnumerator(enumerator))) return;
  std::wstring usual;
  Com<IMMDevice> first;
  if (SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, first.out()))) {
    usual = identifier(first.get());
    found(context, utf8(usual.c_str()).c_str(), name(first.get()).c_str());
  }
  Com<IMMDeviceCollection> devices;
  UINT count = 0;
  if (FAILED(enumerator->EnumAudioEndpoints(eCapture, DEVICE_STATE_ACTIVE, devices.out())) ||
      FAILED(devices->GetCount(&count))) {
    return;
  }
  for (UINT index = 0; index < count; index++) {
    Com<IMMDevice> device;
    if (FAILED(devices->Item(index, device.out()))) continue;
    std::wstring id = identifier(device.get());
    if (id.empty() || id == usual) continue;
    found(context, utf8(id.c_str()).c_str(), name(device.get()).c_str());
  }
}

static int32_t finish(kk_capture *opened, HRESULT status, kk_capture **capture) {
  if (FAILED(status)) {
    delete opened;
    return code(status);
  }
  *capture = opened;
  return KK_OK;
}

int32_t kk_capture_open(const char *id, kk_capture **capture) {
  auto *opened = new kk_capture;
  return finish(opened, opened->open(id), capture);
}

int32_t kk_capture_open_app(const char *name, kk_capture **capture) {
  auto *opened = new kk_capture;
  return finish(opened, opened->openApp(name), capture);
}

int32_t kk_capture_read(kk_capture *capture, float *samples, int32_t capacity) {
  if (capture->ending == KK_OK) capture->ending = capture->update();
  // 受け取り続けると、残りを渡し終わらず、使えなくなったことが伝わらない
  if (capture->ending != KK_OK) capture->isClosing = true;
  std::lock_guard<std::mutex> guard(capture->lock);
  auto &ready = capture->ready;
  size_t count = std::min(ready.size(), static_cast<size_t>(capacity));
  // 使えなくなる前に届いていた音は、先に渡す
  if (count == 0) return capture->ending;
  std::copy_n(ready.begin(), count, samples);
  ready.erase(ready.begin(), ready.begin() + count);
  return static_cast<int32_t>(count);
}

void kk_capture_close(kk_capture *capture) { delete capture; }
