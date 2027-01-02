#include "remote_help_video.h"

#include <flutter/standard_method_codec.h>
#include <mfapi.h>

#include <string>
#include <utility>

#include "h264_encoder.h"

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

template <typename T>
const T* Argument(const EncodableMap& arguments, const char* name) {
  const auto found = arguments.find(EncodableValue(name));
  return found == arguments.end() ? nullptr : std::get_if<T>(&found->second);
}

}  // namespace

struct RemoteHelpVideo::Job {
  bool close = false;
  std::vector<uint8_t> rgba;
  int width = 0;
  int height = 0;
  UINT32 bitrate = 0;
  bool key = false;
  std::unique_ptr<flutter::MethodResult<EncodableValue>> result;
};

RemoteHelpVideo::RemoteHelpVideo(flutter::BinaryMessenger* messenger,
                                 HWND window)
    : window_(window),
      channel_(std::make_unique<flutter::MethodChannel<EncodableValue>>(
          messenger, "dz.school.admin/remote_help",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        Handle(call, std::move(result));
      });
}

RemoteHelpVideo::~RemoteHelpVideo() {
  channel_->SetMethodCallHandler(nullptr);
  {
    std::lock_guard<std::mutex> lock(mutex_);
    closing_ = true;
  }
  wake_.notify_one();
  if (worker_.joinable()) worker_.join();
}

void RemoteHelpVideo::Handle(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method == "awake") {
    const bool* on = std::get_if<bool>(call.arguments());
    SetThreadExecutionState(on && *on
                                ? ES_CONTINUOUS | ES_DISPLAY_REQUIRED |
                                      ES_SYSTEM_REQUIRED
                                : ES_CONTINUOUS);
    result->Success();
    return;
  }
  auto job = std::make_unique<Job>();
  if (method == "encoderClose") {
    job->close = true;
  } else if (method == "encode") {
    const auto* arguments = std::get_if<EncodableMap>(call.arguments());
    const auto* rgba =
        arguments ? Argument<std::vector<uint8_t>>(*arguments, "rgba")
                  : nullptr;
    const auto* width =
        arguments ? Argument<int32_t>(*arguments, "width") : nullptr;
    const auto* height =
        arguments ? Argument<int32_t>(*arguments, "height") : nullptr;
    const auto* bitrate =
        arguments ? Argument<int32_t>(*arguments, "bitrate") : nullptr;
    const auto* key = arguments ? Argument<bool>(*arguments, "key") : nullptr;
    if (!rgba || !width || !height || !bitrate || *width <= 0 ||
        *height <= 0 || *width % 2 != 0 || *height % 2 != 0) {
      result->Error("video", "bad arguments");
      return;
    }
    job->rgba = *rgba;
    job->width = *width;
    job->height = *height;
    job->bitrate = static_cast<UINT32>(*bitrate);
    job->key = key && *key;
  } else {
    result->NotImplemented();
    return;
  }
  job->result = std::move(result);
  {
    std::lock_guard<std::mutex> lock(mutex_);
    jobs_.push_back(std::move(job));
  }
  // Most computers never open a session, so the thread starts with the first.
  if (!worker_.joinable()) worker_ = std::thread([this] { Work(); });
  wake_.notify_one();
}

void RemoteHelpVideo::Work() {
  // Windows editions without the media features have no mfplat.dll; it is
  // loaded on first use, so that the app still opens there.
  const bool present = LoadLibraryW(L"mfplat.dll") != nullptr;
  const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  const HRESULT ready =
      present ? MFStartup(MF_VERSION, MFSTARTUP_LITE) : E_NOTIMPL;
  std::unique_ptr<H264Encoder> encoder;
  for (;;) {
    std::unique_ptr<Job> job;
    {
      std::unique_lock<std::mutex> lock(mutex_);
      wake_.wait(lock, [this] { return closing_ || !jobs_.empty(); });
      if (closing_) break;
      job = std::move(jobs_.front());
      jobs_.erase(jobs_.begin());
    }
    std::shared_ptr<flutter::MethodResult<EncodableValue>> result =
        std::move(job->result);
    if (job->close) {
      encoder.reset();
      Answer([result] { result->Success(); });
      continue;
    }
    HRESULT hr = ready;
    if (SUCCEEDED(hr) && (!encoder || encoder->width() != job->width ||
                          encoder->height() != job->height)) {
      encoder = std::make_unique<H264Encoder>(job->width, job->height);
      hr = encoder->Open(job->bitrate);
    }
    std::vector<H264Picture> pictures;
    if (SUCCEEDED(hr)) hr = encoder->Encode(job->rgba, job->key, &pictures);
    if (FAILED(hr)) {
      encoder.reset();
      Answer([result, hr] {
        result->Error("video",
                      "HRESULT " + std::to_string(static_cast<long>(hr)));
      });
      continue;
    }
    EncodableList list;
    for (H264Picture& picture : pictures) {
      list.push_back(EncodableValue(EncodableMap{
          {EncodableValue("data"), EncodableValue(std::move(picture.data))},
          {EncodableValue("key"), EncodableValue(picture.key)},
      }));
    }
    Answer([result, answer = EncodableValue(std::move(list))] {
      result->Success(answer);
    });
  }
  encoder.reset();
  if (SUCCEEDED(ready)) MFShutdown();
  if (SUCCEEDED(com)) CoUninitialize();
}

void RemoteHelpVideo::Answer(std::function<void()> answer) {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    answers_.push_back(std::move(answer));
  }
  PostMessage(window_, kAnswerMessage, 0, 0);
}

void RemoteHelpVideo::Deliver() {
  std::vector<std::function<void()>> ready;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    ready.swap(answers_);
  }
  for (const auto& answer : ready) answer();
}
