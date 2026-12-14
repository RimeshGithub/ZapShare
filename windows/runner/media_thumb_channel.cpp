// "zapshare/thumb": thumbnails for videos (frame), music (embedded cover art) and program icons (.exe) on Windows.
// Uses the same shell thumbnail provider as File Explorer (IShellItemImageFactory), so whatever Explorer can show
// a thumbnail for, the app can too. Files without a thumbnail return null and Dart falls back to the icon.
// Work runs on 3 background COM threads; results are handed back to the platform thread through a message-only window.
#include "media_thumb_channel.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>
#include <shobjidl.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <condition_variable>
#include <cstdint>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "shlwapi.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "windowscodecs.lib")

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;
using ResultPtr = std::shared_ptr<flutter::MethodResult<EncodableValue>>;

constexpr UINT kThumbDone = WM_APP + 0x2A1;
constexpr wchar_t kWndClass[] = L"ZapShareThumbMsgWnd";

struct Job {
  std::wstring path;
  int size;
  bool icon;  // true = the file's own icon (exe), false = content thumbnail (video frame / cover art)
  ResultPtr result;
};
struct Done {
  ResultPtr result;
  std::vector<uint8_t> bytes;
};

std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_channel;
std::mutex g_mu;
std::condition_variable g_cv;
std::deque<Job> g_jobs;
bool g_stop = false;
std::mutex g_doneMu;
std::deque<Done> g_done;
std::vector<std::thread> g_threads;
HWND g_hwnd = nullptr;

std::vector<uint8_t> MakeThumb(const std::wstring& path, int size, bool icon) {
  std::vector<uint8_t> none;

  ComPtr<IShellItemImageFactory> factory;
  if (FAILED(SHCreateItemFromParsingName(path.c_str(), nullptr, IID_PPV_ARGS(&factory)))) return none;

  HBITMAP hbm = nullptr;
  SIZE sz{size, size};
  // Thumbnails: THUMBNAILONLY fails (instead of returning a generic file icon) when the file has no real thumbnail.
  // Icons (.exe): ICONONLY returns the program's own embedded icon.
  const int flags = (icon ? SIIGBF_ICONONLY : SIIGBF_THUMBNAILONLY) | SIIGBF_BIGGERSIZEOK;
  if (FAILED(factory->GetImage(sz, flags, &hbm)) || !hbm) return none;

  BITMAP bm{};
  GetObjectW(hbm, sizeof(bm), &bm);
  const int w = bm.bmWidth, h = bm.bmHeight;
  if (w <= 0 || h <= 0) {
    DeleteObject(hbm);
    return none;
  }
  std::vector<uint8_t> px(static_cast<size_t>(w) * h * 4);
  BITMAPINFO bi{};
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = w;
  bi.bmiHeader.biHeight = -h;  // top-down
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;
  HDC dc = GetDC(nullptr);
  const int lines = GetDIBits(dc, hbm, 0, h, px.data(), &bi, DIB_RGB_COLORS);
  ReleaseDC(nullptr, dc);
  DeleteObject(hbm);
  if (lines != h) return none;

  // Some thumbnail handlers return 32-bit bitmaps with an all-zero alpha channel: make those opaque.
  bool anyAlpha = false;
  for (size_t i = 3; i < px.size(); i += 4) {
    if (px[i]) { anyAlpha = true; break; }
  }
  if (!anyAlpha) {
    for (size_t i = 3; i < px.size(); i += 4) px[i] = 255;
  }

  // Encode to PNG with WIC.
  ComPtr<IWICImagingFactory> wic;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic)))) return none;
  ComPtr<IWICBitmap> bmp;
  if (FAILED(wic->CreateBitmapFromMemory(w, h, GUID_WICPixelFormat32bppPBGRA, w * 4, static_cast<UINT>(px.size()), px.data(), &bmp))) return none;
  ComPtr<IStream> stream;
  stream.Attach(SHCreateMemStream(nullptr, 0));
  if (!stream) return none;
  ComPtr<IWICBitmapEncoder> enc;
  if (FAILED(wic->CreateEncoder(GUID_ContainerFormatPng, nullptr, &enc))) return none;
  if (FAILED(enc->Initialize(stream.Get(), WICBitmapEncoderNoCache))) return none;
  ComPtr<IWICBitmapFrameEncode> frame;
  ComPtr<IPropertyBag2> props;
  if (FAILED(enc->CreateNewFrame(&frame, &props))) return none;
  if (FAILED(frame->Initialize(props.Get()))) return none;
  if (FAILED(frame->SetSize(w, h))) return none;
  WICPixelFormatGUID fmt = GUID_WICPixelFormat32bppBGRA;
  if (FAILED(frame->SetPixelFormat(&fmt))) return none;
  if (FAILED(frame->WriteSource(bmp.Get(), nullptr))) return none;
  if (FAILED(frame->Commit()) || FAILED(enc->Commit())) return none;

  STATSTG st{};
  if (FAILED(stream->Stat(&st, STATFLAG_NONAME))) return none;
  LARGE_INTEGER zero{};
  if (FAILED(stream->Seek(zero, STREAM_SEEK_SET, nullptr))) return none;
  std::vector<uint8_t> out(st.cbSize.LowPart);
  ULONG got = 0;
  if (FAILED(stream->Read(out.data(), static_cast<ULONG>(out.size()), &got))) return none;
  out.resize(got);
  return out;
}

void Worker() {
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  for (;;) {
    Job job;
    {
      std::unique_lock<std::mutex> lk(g_mu);
      g_cv.wait(lk, [] { return g_stop || !g_jobs.empty(); });
      if (g_stop) break;
      job = std::move(g_jobs.front());
      g_jobs.pop_front();
    }
    std::vector<uint8_t> bytes;
    try {
      bytes = MakeThumb(job.path, job.size, job.icon);
    } catch (...) {
    }
    {
      std::lock_guard<std::mutex> lk(g_doneMu);
      g_done.push_back(Done{job.result, std::move(bytes)});
    }
    if (g_hwnd) PostMessageW(g_hwnd, kThumbDone, 0, 0);
  }
  CoUninitialize();
}

// Runs on the platform thread: completes the finished method calls.
LRESULT CALLBACK ThumbWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == kThumbDone) {
    std::deque<Done> batch;
    {
      std::lock_guard<std::mutex> lk(g_doneMu);
      batch.swap(g_done);
    }
    for (auto& d : batch) {
      if (d.bytes.empty()) d.result->Success(EncodableValue());
      else d.result->Success(EncodableValue(std::move(d.bytes)));
    }
    return 0;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

std::wstring Widen(const std::string& s) {
  if (s.empty()) return L"";
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &w[0], n);
  return w;
}

}  // namespace

void RegisterMediaThumbChannel(flutter::BinaryMessenger* messenger) {
  WNDCLASSW wc{};
  wc.lpfnWndProc = ThumbWndProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = kWndClass;
  RegisterClassW(&wc);
  g_hwnd = CreateWindowExW(0, kWndClass, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, wc.hInstance, nullptr);

  g_stop = false;
  for (int i = 0; i < 3; i++) g_threads.emplace_back(Worker);

  g_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "zapshare/thumb", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() != "get") {
          result->NotImplemented();
          return;
        }
        std::string path;
        int size = 160;
        bool icon = false;
        if (const auto* args = std::get_if<EncodableMap>(call.arguments())) {
          auto p = args->find(EncodableValue("path"));
          if (p != args->end()) {
            if (const auto* s = std::get_if<std::string>(&p->second)) path = *s;
          }
          auto ic = args->find(EncodableValue("icon"));
          if (ic != args->end()) {
            if (const auto* b = std::get_if<bool>(&ic->second)) icon = *b;
          }
          auto z = args->find(EncodableValue("size"));
          if (z != args->end()) {
            if (const auto* n = std::get_if<int32_t>(&z->second)) size = *n;
          }
        }
        if (size < 32) size = 32;
        if (size > 512) size = 512;
        if (path.empty()) {
          result->Success(EncodableValue());
          return;
        }
        ResultPtr r(std::move(result));
        {
          std::lock_guard<std::mutex> lk(g_mu);
          g_jobs.push_back(Job{Widen(path), size, icon, r});
        }
        g_cv.notify_one();
      });
}

void ShutdownMediaThumbChannel() {
  if (g_channel) g_channel->SetMethodCallHandler(nullptr);
  {
    std::lock_guard<std::mutex> lk(g_mu);
    g_stop = true;
    g_jobs.clear();
  }
  g_cv.notify_all();
  for (auto& t : g_threads) {
    if (t.joinable()) t.join();
  }
  g_threads.clear();
  if (g_hwnd) {
    DestroyWindow(g_hwnd);
    g_hwnd = nullptr;
  }
  {
    std::lock_guard<std::mutex> lk(g_doneMu);
    g_done.clear();
  }
  g_channel.reset();
}
