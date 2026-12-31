// Windowsの機能のうち、Swiftから直接呼びにくいもの。文字列はすべてUTF-8。
#pragma once

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// MARK: 録音(WASAPI)

/// マイクを1つずつ知らせる。いつも使うマイクが最初に来る。
void kk_microphones(void (*found)(void *context, const char *id, const char *name), void *context);

/// 音を扱っているアプリと、開いているZoomを1つずつ知らせる。`id` は小文字の実行ファイル名。
void kk_apps(void (*found)(void *context, const char *id, const char *name), void *context);

typedef struct kk_capture kk_capture;

enum {
  KK_OK = 0,
  /// 選んだ装置かアプリが無い。
  KK_NOT_FOUND = -1,
  /// Windowsの設定で、マイクを使うことが止められている。
  KK_DENIED = -2,
  /// 途中で外れたか、使えなくなった。
  KK_LOST = -3,
};

/// 録音を始める。`id` がNULLなら、いつもの出力先で鳴っている音をすべて録る。
/// 失敗すると、上の値か、Windowsのエラー番号(負の数)を返す。
/// 開いた後の呼び出しは、すべて同じスレッドで行う。
int32_t kk_capture_open(const char *id, kk_capture **capture);

/// `kk_apps` が知らせたアプリと、そこから起動したプロセスの音だけを録る。ほかは上と同じ。
int32_t kk_capture_open_app(const char *id, kk_capture **capture);

/// 届いた音を16kHz、モノラルで受け取る。届いた数を返し、無ければ0。使えなくなったら負の数。
int32_t kk_capture_read(kk_capture *capture, float *samples, int32_t capacity);

void kk_capture_close(kk_capture *capture);

// MARK: システム

/// 自動で眠るのを防ぐ。失敗するとNULL。
void *kk_stay_awake(void);
void kk_allow_sleep(void *request);

/// 通信の手段が1つも無いときだけfalse。
bool kk_is_online(void);

/// ごみ箱に入れる。
bool kk_recycle(const char *path);

/// 資格情報マネージャーの「汎用資格情報」を読む。無ければNULL。`kk_free` で解放する。
char *kk_credential(const char *target);
void kk_free(char *text);

// MARK: 通知領域

/// 同じプログラムを、窓の無い状態で起動し直す。起動し直せたらtrue。
bool kk_relaunch_hidden(const char *argument);

/// 通知領域にアイコンを出し、終了が選ばれるまで戻らない。メインのスレッドで呼ぶ。
/// `state` は表示する状態を `text` に書き、録音中か一時停止中ならtrueを返す。
void kk_run_tray(const char *url, bool (*state)(char *text, int32_t capacity));

void kk_show_error(const char *message);

#ifdef __cplusplus
}
#endif
