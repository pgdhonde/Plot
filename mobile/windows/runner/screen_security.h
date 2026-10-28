#ifndef RUNNER_SCREEN_SECURITY_H_
#define RUNNER_SCREEN_SECURITY_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// App lock support (ADR-009) on channel "tijori/screen_security": keeps
// sensitive screens out of screenshots and screen sharing, and tells the app
// when the Windows session locks so it can lock too.
class ScreenSecurityChannel {
 public:
  ScreenSecurityChannel(flutter::BinaryMessenger* messenger, HWND window);
  ~ScreenSecurityChannel();

  // Call from the top-level window's message handler.
  void HandleMessage(UINT message, WPARAM wparam);

 private:
  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_SCREEN_SECURITY_H_
