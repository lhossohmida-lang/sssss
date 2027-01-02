#ifndef RUNNER_REMOTE_HELP_VIDEO_H_
#define RUNNER_REMOTE_HELP_VIDEO_H_

#include <windows.h>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <condition_variable>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

// Remote help: compresses the pictures of the app's own surface that Dart sends
// with the H.264 encoder that ships with Windows (Media Foundation), on a thread
// of its own. Nothing here captures the screen. Any failure goes back to Dart as
// an error, and Dart carries on with JPEG.
class RemoteHelpVideo {
 public:
  // Posted to |window| when answers are ready; the window then calls Deliver().
  static constexpr UINT kAnswerMessage = WM_APP + 0x51;

  RemoteHelpVideo(flutter::BinaryMessenger* messenger, HWND window);
  ~RemoteHelpVideo();

  RemoteHelpVideo(const RemoteHelpVideo&) = delete;
  RemoteHelpVideo& operator=(const RemoteHelpVideo&) = delete;

  // Hands finished answers to Flutter, on the window's own thread.
  void Deliver();

 private:
  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                  result);
  void Work();
  void Answer(std::function<void()> answer);

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  std::mutex mutex_;
  std::condition_variable wake_;
  bool closing_ = false;
  struct Job;
  std::vector<std::unique_ptr<Job>> jobs_;
  std::vector<std::function<void()>> answers_;
  std::thread worker_;
};

#endif  // RUNNER_REMOTE_HELP_VIDEO_H_
