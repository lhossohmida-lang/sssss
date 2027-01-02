#include "h264_encoder.h"

#include <codecapi.h>
#include <mferror.h>
#include <strmif.h>
#include <wmcodecdsp.h>

using Microsoft::WRL::ComPtr;

namespace {

constexpr UINT32 kFrameRate = 12;
constexpr LONGLONG kFrameDuration = 10000000 / kFrameRate;  // 100 ns units.

// Full pictures come on request only, since they are the heaviest.
constexpr UINT32 kPicturesBetweenKeys = 3600;

HRESULT NewVideoType(const GUID& subtype,
                     int width,
                     int height,
                     ComPtr<IMFMediaType>* type) {
  HRESULT hr = MFCreateMediaType(type->ReleaseAndGetAddressOf());
  if (FAILED(hr)) return hr;
  IMFMediaType* const t = type->Get();
  hr = t->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  if (FAILED(hr)) return hr;
  hr = t->SetGUID(MF_MT_SUBTYPE, subtype);
  if (FAILED(hr)) return hr;
  hr = t->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
  if (FAILED(hr)) return hr;
  hr = MFSetAttributeSize(t, MF_MT_FRAME_SIZE, static_cast<UINT32>(width),
                          static_cast<UINT32>(height));
  if (FAILED(hr)) return hr;
  hr = MFSetAttributeRatio(t, MF_MT_FRAME_RATE, kFrameRate, 1);
  if (FAILED(hr)) return hr;
  return MFSetAttributeRatio(t, MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
}

HRESULT NewSample(DWORD size, ComPtr<IMFSample>* sample,
                  ComPtr<IMFMediaBuffer>* buffer) {
  HRESULT hr = MFCreateSample(sample->ReleaseAndGetAddressOf());
  if (FAILED(hr)) return hr;
  hr = MFCreateMemoryBuffer(size, buffer->ReleaseAndGetAddressOf());
  if (FAILED(hr)) return hr;
  return (*sample)->AddBuffer(buffer->Get());
}

}  // namespace

void RgbaToNv12(const uint8_t* rgba, int width, int height, uint8_t* out) {
  const uint8_t* at = rgba;
  for (int i = 0; i < width * height; i++, at += 4) {
    *out++ = static_cast<uint8_t>(
        ((66 * at[0] + 129 * at[1] + 25 * at[2] + 128) >> 8) + 16);
  }
  for (int row = 0; row < height; row += 2) {
    at = rgba + static_cast<size_t>(row) * static_cast<size_t>(width) * 4;
    for (int column = 0; column < width; column += 2, at += 8) {
      *out++ = static_cast<uint8_t>(
          ((-38 * at[0] - 74 * at[1] + 112 * at[2] + 128) >> 8) + 128);
      *out++ = static_cast<uint8_t>(
          ((112 * at[0] - 94 * at[1] - 18 * at[2] + 128) >> 8) + 128);
    }
  }
}

bool HasParameterSets(const std::vector<uint8_t>& data) {
  for (size_t i = 0; i + 3 < data.size(); i++) {
    if (data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1 &&
        (data[i + 3] & 0x1f) == 7) {
      return true;
    }
  }
  return false;
}

H264Encoder::~H264Encoder() {
  if (transform_) {
    transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
  }
}

HRESULT H264Encoder::Open(UINT32 bitrate) {
  bitrate_ = bitrate;
  HRESULT hr =
      CoCreateInstance(CLSID_CMSH264EncoderMFT, nullptr, CLSCTX_INPROC_SERVER,
                       IID_PPV_ARGS(transform_.ReleaseAndGetAddressOf()));
  if (FAILED(hr)) return hr;
  // Some versions read the modes when the output type is set, others take them
  // only after it. Setting them twice covers both.
  SetModes(bitrate);
  // This encoder wants its output type before its input type.
  hr = SetOutputType(bitrate);
  if (FAILED(hr)) return hr;
  hr = SetInputType();
  if (FAILED(hr)) return hr;
  SetModes(bitrate);
  hr = transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0);
  if (FAILED(hr)) return hr;
  started_ = std::chrono::steady_clock::now();
  return transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0);
}

HRESULT H264Encoder::SetOutputType(UINT32 bitrate) {
  ComPtr<IMFMediaType> type;
  HRESULT hr = NewVideoType(MFVideoFormat_H264, width_, height_, &type);
  if (FAILED(hr)) return hr;
  hr = type->SetUINT32(MF_MT_AVG_BITRATE, bitrate);
  if (FAILED(hr)) return hr;
  // Baseline: every phone decodes it, and it never holds pictures back.
  hr = type->SetUINT32(MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_Base);
  if (FAILED(hr)) return hr;
  return transform_->SetOutputType(0, type.Get(), 0);
}

HRESULT H264Encoder::SetInputType() {
  ComPtr<IMFMediaType> type;
  const HRESULT hr = NewVideoType(MFVideoFormat_NV12, width_, height_, &type);
  if (FAILED(hr)) return hr;
  return transform_->SetInputType(0, type.Get(), 0);
}

void H264Encoder::SetModes(UINT32 bitrate) {
  SetMode(CODECAPI_AVEncCommonRateControlMode,
          eAVEncCommonRateControlMode_CBR);
  SetMode(CODECAPI_AVEncCommonMeanBitRate, bitrate);
  SetMode(CODECAPI_AVEncMPVGOPSize, kPicturesBetweenKeys);
  ComPtr<ICodecAPI> api;
  if (SUCCEEDED(transform_.As(&api))) {
    // One picture in, one picture out.
    VARIANT on = {};
    on.vt = VT_BOOL;
    on.boolVal = VARIANT_TRUE;
    api->SetValue(&CODECAPI_AVLowLatencyMode, &on);
  }
}

// A mode that this version of Windows does not know is left at its default.
void H264Encoder::SetMode(const GUID& name, UINT32 value) {
  ComPtr<ICodecAPI> api;
  if (FAILED(transform_.As(&api))) return;
  VARIANT variant = {};
  variant.vt = VT_UI4;
  variant.ulVal = value;
  api->SetValue(&name, &variant);
}

HRESULT H264Encoder::Encode(const std::vector<uint8_t>& rgba,
                            bool key,
                            std::vector<H264Picture>* pictures) {
  const size_t pixels =
      static_cast<size_t>(width_) * static_cast<size_t>(height_);
  if (rgba.size() != pixels * 4) return E_INVALIDARG;
  if (key) SetMode(CODECAPI_AVEncVideoForceKeyFrame, 1);

  ComPtr<IMFSample> sample;
  ComPtr<IMFMediaBuffer> buffer;
  const DWORD size = static_cast<DWORD>(pixels * 3 / 2);
  HRESULT hr = NewSample(size, &sample, &buffer);
  if (FAILED(hr)) return hr;
  BYTE* bytes = nullptr;
  hr = buffer->Lock(&bytes, nullptr, nullptr);
  if (FAILED(hr)) return hr;
  RgbaToNv12(rgba.data(), width_, height_, bytes);
  buffer->Unlock();
  buffer->SetCurrentLength(size);
  const auto since = std::chrono::steady_clock::now() - started_;
  sample->SetSampleTime(
      std::chrono::duration_cast<std::chrono::nanoseconds>(since).count() /
      100);
  sample->SetSampleDuration(kFrameDuration);

  hr = transform_->ProcessInput(0, sample.Get(), 0);
  if (FAILED(hr)) return hr;
  return TakeOutput(pictures);
}

HRESULT H264Encoder::TakeOutput(std::vector<H264Picture>* pictures) {
  for (;;) {
    MFT_OUTPUT_STREAM_INFO info = {};
    HRESULT hr = transform_->GetOutputStreamInfo(0, &info);
    if (FAILED(hr)) return hr;
    ComPtr<IMFSample> sample;
    if ((info.dwFlags & MFT_OUTPUT_STREAM_PROVIDES_SAMPLES) == 0) {
      ComPtr<IMFMediaBuffer> buffer;
      hr = NewSample(info.cbSize, &sample, &buffer);
      if (FAILED(hr)) return hr;
    }
    MFT_OUTPUT_DATA_BUFFER output = {};
    output.pSample = sample.Get();
    DWORD status = 0;
    hr = transform_->ProcessOutput(0, 1, &output, &status);
    if (output.pEvents) output.pEvents->Release();
    if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) return S_OK;
    if (hr == MF_E_TRANSFORM_STREAM_CHANGE) {
      hr = SetOutputType(bitrate_);
      if (FAILED(hr)) return hr;
      continue;
    }
    if (FAILED(hr)) return hr;
    if (!sample) sample.Attach(output.pSample);

    ComPtr<IMFMediaBuffer> buffer;
    hr = sample->ConvertToContiguousBuffer(&buffer);
    if (FAILED(hr)) return hr;
    BYTE* bytes = nullptr;
    DWORD length = 0;
    hr = buffer->Lock(&bytes, nullptr, &length);
    if (FAILED(hr)) return hr;
    H264Picture picture;
    picture.data.assign(bytes, bytes + length);
    buffer->Unlock();
    if (picture.data.empty()) continue;
    UINT32 clean = 0;
    picture.key =
        SUCCEEDED(sample->GetUINT32(MFSampleExtension_CleanPoint, &clean)) &&
        clean != 0;
    // The developer's phone can start from any full picture, so each one
    // carries the parameter sets.
    if (picture.key && !HasParameterSets(picture.data)) {
      ComPtr<IMFMediaType> type;
      UINT8* header = nullptr;
      UINT32 header_length = 0;
      hr = transform_->GetOutputCurrentType(0, &type);
      if (FAILED(hr)) return hr;
      hr = type->GetAllocatedBlob(MF_MT_MPEG_SEQUENCE_HEADER, &header,
                                  &header_length);
      if (FAILED(hr)) return hr;
      picture.data.insert(picture.data.begin(), header,
                          header + header_length);
      CoTaskMemFree(header);
    }
    pictures->push_back(std::move(picture));
  }
}
