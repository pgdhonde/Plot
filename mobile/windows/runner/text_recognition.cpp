#include "text_recognition.h"

#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Storage.h>

#include <algorithm>
#include <thread>

namespace {

using winrt::Windows::Globalization::Language;
using winrt::Windows::Graphics::Imaging::BitmapAlphaMode;
using winrt::Windows::Graphics::Imaging::BitmapDecoder;
using winrt::Windows::Graphics::Imaging::BitmapPixelFormat;
using winrt::Windows::Graphics::Imaging::BitmapTransform;
using winrt::Windows::Graphics::Imaging::ColorManagementMode;
using winrt::Windows::Graphics::Imaging::ExifOrientationMode;
using winrt::Windows::Media::Ocr::OcrEngine;
using winrt::Windows::Storage::FileAccessMode;
using winrt::Windows::Storage::StorageFile;

OcrEngine CreateEngine() {
  OcrEngine engine = OcrEngine::TryCreateFromUserProfileLanguages();
  if (engine) return engine;
  // The user's languages may have no OCR pack; bills and deeds are in English.
  Language english(L"en-US");
  if (OcrEngine::IsLanguageSupported(english)) {
    return OcrEngine::TryCreateFromLanguage(english);
  }
  return nullptr;
}

// Hindi and Marathi engines, when their OCR packs are installed (Settings >
// Time & language > Language & region). They add the Devanagari text the
// main engine can't read (ADR-002).
std::vector<OcrEngine> DevanagariEngines() {
  std::vector<OcrEngine> engines;
  for (const wchar_t* tag : {L"hi-IN", L"mr-IN"}) {
    Language language(tag);
    if (!OcrEngine::IsLanguageSupported(language)) continue;
    OcrEngine engine = OcrEngine::TryCreateFromLanguage(language);
    if (engine) engines.push_back(engine);
  }
  return engines;
}

bool HasDevanagari(const winrt::hstring& text) {
  for (const wchar_t c : text) {
    if (c >= 0x0900 && c <= 0x097F) return true;
  }
  return false;
}

}  // namespace

// Blocking. Must run on a background (MTA) thread: WinRT does not allow
// waiting on async operations on the UI (STA) thread.
static std::vector<TextRecognitionChannel::Line> RecognizeFile(
    const winrt::hstring& path) {
  OcrEngine engine = CreateEngine();
  if (!engine) {
    throw winrt::hresult_error(
        E_FAIL, L"No OCR language is installed. Add English under Settings "
                L"> Time & language > Language & region.");
  }

  StorageFile file = StorageFile::GetFileFromPathAsync(path).get();
  auto stream = file.OpenAsync(FileAccessMode::Read).get();
  BitmapDecoder decoder = BitmapDecoder::CreateAsync(stream).get();

  // The engine rejects images larger than MaxImageDimension on either side.
  BitmapTransform transform;
  const uint32_t limit = OcrEngine::MaxImageDimension();
  const uint32_t width = decoder.PixelWidth();
  const uint32_t height = decoder.PixelHeight();
  const uint32_t longest = (std::max)(width, height);
  if (longest > limit) {
    const double scale = static_cast<double>(limit) / longest;
    transform.ScaledWidth(static_cast<uint32_t>(width * scale));
    transform.ScaledHeight(static_cast<uint32_t>(height * scale));
  }

  auto bitmap = decoder
                    .GetSoftwareBitmapAsync(
                        BitmapPixelFormat::Bgra8, BitmapAlphaMode::Premultiplied,
                        transform, ExifOrientationMode::RespectExifOrientation,
                        ColorManagementMode::DoNotColorManage)
                    .get();

  std::vector<TextRecognitionChannel::Line> lines;
  auto collect = [&lines](const auto& result, bool devanagari_only) {
    for (const auto& line : result.Lines()) {
      // The main engine already gave the Latin text.
      if (devanagari_only && !HasDevanagari(line.Text())) continue;
      // A line's box is the union of its words' boxes.
      double left = 0, top = 0, bottom = 0;
      bool first = true;
      for (const auto& word : line.Words()) {
        const auto box = word.BoundingRect();
        const double box_bottom = static_cast<double>(box.Y) + box.Height;
        if (first) {
          left = box.X;
          top = box.Y;
          bottom = box_bottom;
          first = false;
        } else {
          left = (std::min)(left, static_cast<double>(box.X));
          top = (std::min)(top, static_cast<double>(box.Y));
          bottom = (std::max)(bottom, box_bottom);
        }
      }
      lines.push_back({winrt::to_string(line.Text()), left, top, bottom - top});
    }
  };
  collect(engine.RecognizeAsync(bitmap).get(), false);
  for (auto& extra : DevanagariEngines()) {
    collect(extra.RecognizeAsync(bitmap).get(), true);
  }
  return lines;
}

TextRecognitionChannel::TextRecognitionChannel(
    flutter::BinaryMessenger* messenger, HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "tijori/text_recognition",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "recognize") {
      result->NotImplemented();
      return;
    }
    const auto* path = std::get_if<std::string>(call.arguments());
    if (path == nullptr || path->empty()) {
      result->Error("bad_args", "Expected an image path");
      return;
    }
    Recognize(*path, std::move(result));
  });
}

void TextRecognitionChannel::Recognize(const std::string& path,
                                       std::unique_ptr<Result> result) {
  const WPARAM id = next_id_++;
  pending_[id] = std::move(result);

  std::thread([finished = finished_, window = window_, id,
               path = winrt::to_hstring(path)]() {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    Outcome outcome;
    try {
      outcome.lines = RecognizeFile(path);
      outcome.ok = true;
    } catch (const winrt::hresult_error& e) {
      outcome.error = winrt::to_string(e.message());
    } catch (...) {
      outcome.error = "Text recognition failed";
    }
    winrt::uninit_apartment();
    {
      std::lock_guard<std::mutex> lock(finished->mutex);
      finished->outcomes[id] = std::move(outcome);
    }
    // Results must reach Dart on the platform thread.
    ::PostMessage(window, kTextRecognitionDoneMessage, id, 0);
  }).detach();
}

void TextRecognitionChannel::DeliverResult(WPARAM request_id) {
  Outcome outcome;
  {
    std::lock_guard<std::mutex> lock(finished_->mutex);
    auto it = finished_->outcomes.find(request_id);
    if (it == finished_->outcomes.end()) return;
    outcome = std::move(it->second);
    finished_->outcomes.erase(it);
  }
  auto it = pending_.find(request_id);
  if (it == pending_.end()) return;
  auto result = std::move(it->second);
  pending_.erase(it);
  if (!outcome.ok) {
    result->Error("recognition_failed", outcome.error);
    return;
  }
  flutter::EncodableList lines;
  for (auto& line : outcome.lines) {
    lines.emplace_back(flutter::EncodableMap{
        {flutter::EncodableValue("text"),
         flutter::EncodableValue(std::move(line.text))},
        {flutter::EncodableValue("left"), flutter::EncodableValue(line.left)},
        {flutter::EncodableValue("top"), flutter::EncodableValue(line.top)},
        {flutter::EncodableValue("height"),
         flutter::EncodableValue(line.height)},
    });
  }
  result->Success(flutter::EncodableValue(std::move(lines)));
}
