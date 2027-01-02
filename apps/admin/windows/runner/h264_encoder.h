#ifndef RUNNER_H264_ENCODER_H_
#define RUNNER_H264_ENCODER_H_

#include <windows.h>

#include <mfapi.h>
#include <mftransform.h>
#include <wrl/client.h>

#include <chrono>
#include <cstdint>
#include <vector>

struct H264Picture {
  std::vector<uint8_t> data;
  bool key = false;
};

// Writes |rgba| as NV12 (BT.601): a full-size luma plane, then interleaved
// half-size chroma. |width| and |height| are even.
void RgbaToNv12(const uint8_t* rgba, int width, int height, uint8_t* out);

// Whether |data| (Annex B) holds a sequence parameter set.
bool HasParameterSets(const std::vector<uint8_t>& data);

// The H.264 encoder that ships with Windows. Used from one thread, between
// MFStartup and MFShutdown.
class H264Encoder {
 public:
  H264Encoder(int width, int height) : width_(width), height_(height) {}
  ~H264Encoder();

  int width() const { return width_; }
  int height() const { return height_; }

  HRESULT Open(UINT32 bitrate);

  // Appends whatever pictures come out, usually exactly one.
  HRESULT Encode(const std::vector<uint8_t>& rgba,
                 bool key,
                 std::vector<H264Picture>* pictures);

 private:
  HRESULT SetOutputType(UINT32 bitrate);
  HRESULT SetInputType();
  void SetModes(UINT32 bitrate);
  void SetMode(const GUID& name, UINT32 value);
  HRESULT TakeOutput(std::vector<H264Picture>* pictures);

  const int width_;
  const int height_;
  UINT32 bitrate_ = 0;
  Microsoft::WRL::ComPtr<IMFTransform> transform_;
  std::chrono::steady_clock::time_point started_;
};

#endif  // RUNNER_H264_ENCODER_H_
