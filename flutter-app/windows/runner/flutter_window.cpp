#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

namespace {

// Matches the MethodChannel in `lib/core/window_chrome.dart`.
constexpr char kWindowChromeChannel[] = "light_music/window_chrome";

// Frameless-window actions. Always PostMessage, never SendMessage:
// WM_NCLBUTTONDOWN starts a modal loop inside the system (the window follows
// the mouse until the button is released). SendMessage would pin the platform
// thread inside that loop, so every other platform message would queue up
// behind a single window drag.
void BeginSystemMove(HWND window) {
  ReleaseCapture();
  PostMessage(window, WM_NCLBUTTONDOWN, HTCAPTION, 0);
}

void BeginSystemResize(HWND window, WPARAM hit_test) {
  ReleaseCapture();
  PostMessage(window, WM_NCLBUTTONDOWN, hit_test, 0);
}

// Dart's WindowResizeEdge name -> a Windows hit-test code.
WPARAM HitTestForEdge(const std::string& edge) {
  if (edge == "left") return HTLEFT;
  if (edge == "right") return HTRIGHT;
  if (edge == "top") return HTTOP;
  if (edge == "bottom") return HTBOTTOM;
  if (edge == "topLeft") return HTTOPLEFT;
  if (edge == "topRight") return HTTOPRIGHT;
  if (edge == "bottomLeft") return HTBOTTOMLEFT;
  if (edge == "bottomRight") return HTBOTTOMRIGHT;
  return HTNOWHERE;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Window actions for the frameless window: the caption was removed in
  // win32_window.cpp, so minimize / maximize / close / drag / resize are all
  // started from the Flutter-drawn title bar (lib/ui/window_title_bar.dart).
  window_chrome_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kWindowChromeChannel,
          &flutter::StandardMethodCodec::GetInstance());
  window_chrome_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HWND window = GetHandle();
        if (window == nullptr) {
          result->Error("no_window", "the window has already been destroyed");
          return;
        }
        const std::string& method = call.method_name();
        if (method == "minimize") {
          ShowWindow(window, SW_MINIMIZE);
          result->Success();
        } else if (method == "toggleMaximize") {
          ShowWindow(window, IsZoomed(window) ? SW_RESTORE : SW_MAXIMIZE);
          result->Success();
        } else if (method == "close") {
          // Plain WM_CLOSE: same exit path as the system close button
          // (SetQuitOnClose).
          PostMessage(window, WM_CLOSE, 0, 0);
          result->Success();
        } else if (method == "startDragging") {
          BeginSystemMove(window);
          result->Success();
        } else if (method == "startResizing") {
          std::string edge;
          const auto* arguments =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (arguments != nullptr) {
            const auto it = arguments->find(flutter::EncodableValue("edge"));
            if (it != arguments->end()) {
              if (const auto* value = std::get_if<std::string>(&it->second)) {
                edge = *value;
              }
            }
          }
          const WPARAM hit_test = HitTestForEdge(edge);
          if (hit_test == HTNOWHERE) {
            result->Error("bad_edge", "unknown resize edge: " + edge);
            return;
          }
          BeginSystemResize(window, hit_test);
          result->Success();
        } else if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(IsZoomed(window) != 0));
        } else {
          result->NotImplemented();
        }
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  window_chrome_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_SIZE:
      // Maximize / restore (double click, Win+Up, snap to the top edge, ...)
      // is pushed back to Dart so the title bar can swap its icon and hide the
      // resize hit zones while maximized.
      if (window_chrome_channel_ != nullptr && wparam != SIZE_MINIMIZED) {
        window_chrome_channel_->InvokeMethod(
            "maximizedChanged",
            std::make_unique<flutter::EncodableValue>(IsZoomed(hwnd) != 0));
      }
      break;

    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
