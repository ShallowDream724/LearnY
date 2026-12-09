#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shobjidl_core.h>
#include <windows.h>

#include <cstdlib>
#include <memory>

#include "flutter_window.h"
#include "utils.h"

namespace {

#ifdef LEARNY_SCHOOL_DIAGNOSTIC
constexpr wchar_t kInstanceMutexName[] = L"Local\\ShallowDream724.LearnY.SchoolDiagnostic";
constexpr wchar_t kApplicationId[] = L"ShallowDream724.LearnY.SchoolDiagnostic";
constexpr wchar_t kWindowTitle[] = L"LearnY School Check";
#else
constexpr wchar_t kInstanceMutexName[] = L"Local\\ShallowDream724.LearnY";
constexpr wchar_t kApplicationId[] = L"ShallowDream724.LearnY";
constexpr wchar_t kWindowTitle[] = L"LearnY";
#endif

void ActivateExistingWindow() {
  const HWND window = ::FindWindowW(Win32Window::kClassName, kWindowTitle);
  if (!window || !::IsWindowVisible(window)) {
    return;  // The first instance will show its window when Flutter is ready.
  }

  if (::IsIconic(window)) {
    ::ShowWindowAsync(window, SW_RESTORE);
  }
  if (!::SetForegroundWindow(window)) {
    FLASHWINFO flash = {sizeof(FLASHWINFO), window, FLASHW_TRAY, 3, 0};
    ::FlashWindowEx(&flash);
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  const HANDLE instance_handle =
      ::CreateMutexW(nullptr, FALSE, kInstanceMutexName);
  const DWORD instance_status = ::GetLastError();
  // Keep the named object alive until the window and Flutter engine shut down.
  const std::unique_ptr<void, decltype(&::CloseHandle)> instance_mutex(
      instance_handle, &::CloseHandle);
  if (!instance_mutex || instance_status == ERROR_ALREADY_EXISTS) {
    ActivateExistingWindow();
    return instance_mutex ? EXIT_SUCCESS : EXIT_FAILURE;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
#ifndef LEARNY_SCHOOL_DIAGNOSTIC
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }
#endif

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  ::SetCurrentProcessExplicitAppUserModelID(kApplicationId);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(kWindowTitle, origin, size)) {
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
