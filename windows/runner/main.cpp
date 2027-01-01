#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // A second launch shows the first window. If there is none to be found yet,
  // it carries on and the app says that it is already open.
  ::CreateMutex(nullptr, FALSE, L"Local\\LearningStudio.SingleInstance");
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND first =
        ::FindWindow(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Learning Studio");
    if (first != nullptr) {
      if (::IsIconic(first)) {
        ::ShowWindow(first, SW_RESTORE);
      }
      ::SetForegroundWindow(first);
      return EXIT_SUCCESS;
    }
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  // 1280x800 in the middle of the primary screen's work area, or what fits.
  RECT work{};
  ::SystemParametersInfo(SPI_GETWORKAREA, 0, &work, 0);
  const POINT zero = {0, 0};
  const double scale =
      FlutterDesktopGetDpiForMonitor(
          ::MonitorFromPoint(zero, MONITOR_DEFAULTTOPRIMARY)) /
      96.0;
  const int free_width = static_cast<int>((work.right - work.left) / scale);
  const int free_height = static_cast<int>((work.bottom - work.top) / scale);
  const int width = (std::min)(1280, free_width);
  const int height = (std::min)(800, free_height);
  Win32Window::Point origin(
      static_cast<int>(work.left / scale) + (free_width - width) / 2,
      static_cast<int>(work.top / scale) + (free_height - height) / 2);
  Win32Window::Size size(width, height);
  if (!window.Create(L"Learning Studio", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
