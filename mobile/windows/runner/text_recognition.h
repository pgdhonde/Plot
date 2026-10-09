#ifndef RUNNER_TEXT_RECOGNITION_H_
#define RUNNER_TEXT_RECOGNITION_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

// Posted to the window when a background recognition finishes.
// WPARAM is the request id.
constexpr UINT kTextRecognitionDoneMessage = WM_APP + 0x51;

// On-device text recognition with the OCR engine built into Windows
// (Windows.Media.Ocr). The image never leaves the PC.
//
// Serves the "tijori/text_recognition" channel: "recognize" takes an image
// path and returns its lines as maps of text, left, top and height (pixels).
// Dart rebuilds rows from the positions; see joinOcrRows.
class TextRecognitionChannel {
 public:
  // A recognised line and its bounding box, in image pixels.
  struct Line {
    std::string text;
    double left = 0;
    double top = 0;
    double height = 0;
  };

  TextRecognitionChannel(flutter::BinaryMessenger* messenger, HWND window);

  // Sends a finished result to Dart. Call on the platform thread when the
  // window receives kTextRecognitionDoneMessage.
  void DeliverResult(WPARAM request_id);

 private:
  using Result = flutter::MethodResult<flutter::EncodableValue>;

  struct Outcome {
    bool ok = false;
    std::vector<Line> lines;
    std::string error;
  };

  // Outcomes written by background threads, read on the platform thread.
  struct Finished {
    std::mutex mutex;
    std::map<WPARAM, Outcome> outcomes;
  };

  void Recognize(const std::string& path, std::unique_ptr<Result> result);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND window_;
  std::shared_ptr<Finished> finished_ = std::make_shared<Finished>();
  WPARAM next_id_ = 1;
  std::map<WPARAM, std::unique_ptr<Result>> pending_;
};

#endif  // RUNNER_TEXT_RECOGNITION_H_
