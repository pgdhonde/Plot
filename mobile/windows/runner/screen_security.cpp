#include "screen_security.h"

#include <flutter/standard_method_codec.h>
#include <wtsapi32.h>

#include <variant>

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

ScreenSecurityChannel::ScreenSecurityChannel(
    flutter::BinaryMessenger* messenger, HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "tijori/screen_security",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() != "setSecure") {
          result->NotImplemented();
          return;
        }
        const auto* on = std::get_if<bool>(call.arguments());
        const bool secure = on != nullptr && *on;
        // Windows 10 2004+ leaves the window out of captures entirely;
        // older versions fall back to showing it black.
        if (!SetWindowDisplayAffinity(
                window_, secure ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE) &&
            secure) {
          SetWindowDisplayAffinity(window_, WDA_MONITOR);
        }
        result->Success();
      });
  WTSRegisterSessionNotification(window_, NOTIFY_FOR_THIS_SESSION);
}

ScreenSecurityChannel::~ScreenSecurityChannel() {
  WTSUnRegisterSessionNotification(window_);
}

void ScreenSecurityChannel::HandleMessage(UINT message, WPARAM wparam) {
  if (message == WM_WTSSESSION_CHANGE && wparam == WTS_SESSION_LOCK) {
    channel_->InvokeMethod("screenOff", nullptr);
  }
}
