#include "webview_host.h"

#include <wrl.h>

#include <future>
#include <iostream>

#include "util/rohelper.h"

using namespace Microsoft::WRL;

namespace {
HRESULT VerifyPrivateProfile(
    ICoreWebView2CompositionController* composition_controller) {
  wil::com_ptr<ICoreWebView2Controller> controller;
  auto hr = composition_controller->QueryInterface(IID_PPV_ARGS(controller.put()));
  if (FAILED(hr)) return hr;

  wil::com_ptr<ICoreWebView2> view;
  hr = controller->get_CoreWebView2(view.put());
  if (FAILED(hr)) return hr;
  const auto view13 = view.try_query<ICoreWebView2_13>();
  if (!view13) return E_NOINTERFACE;
  wil::com_ptr<ICoreWebView2Profile> profile;
  hr = view13->get_Profile(profile.put());
  if (FAILED(hr)) return hr;
  BOOL private_profile = FALSE;
  hr = profile->get_IsInPrivateModeEnabled(&private_profile);
  if (FAILED(hr)) return hr;
  if (!private_profile) return E_FAIL;

  wil::com_ptr<ICoreWebView2Settings> settings;
  hr = view->get_Settings(settings.put());
  if (FAILED(hr)) return hr;
  const auto settings4 = settings.try_query<ICoreWebView2Settings4>();
  if (!settings4) return E_NOINTERFACE;
  hr = settings4->put_IsPasswordAutosaveEnabled(FALSE);
  if (SUCCEEDED(hr)) hr = settings4->put_IsGeneralAutofillEnabled(FALSE);
  BOOL autosave = TRUE;
  BOOL autofill = TRUE;
  if (SUCCEEDED(hr)) hr = settings4->get_IsPasswordAutosaveEnabled(&autosave);
  if (SUCCEEDED(hr)) hr = settings4->get_IsGeneralAutofillEnabled(&autofill);
  if (SUCCEEDED(hr) && (autosave || autofill)) return E_FAIL;
  return hr;
}
}  // namespace

// static
std::unique_ptr<WebviewHost> WebviewHost::Create(
    WebviewPlatform* platform, std::optional<std::wstring> user_data_directory,
    std::optional<std::wstring> browser_exe_path,
    std::optional<std::string> arguments, bool in_private) {
  wil::com_ptr<CoreWebView2EnvironmentOptions> opts;
  if (arguments.has_value()) {
    opts = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
    std::wstring warguments(arguments.value().begin(), arguments.value().end());
    opts->put_AdditionalBrowserArguments(warguments.c_str());
  }

  std::promise<HRESULT> result_promise;
  wil::com_ptr<ICoreWebView2Environment> env;
  auto result = CreateCoreWebView2EnvironmentWithOptions(
      browser_exe_path.has_value() ? browser_exe_path->c_str() : nullptr,
      user_data_directory.has_value() ? user_data_directory->c_str() : nullptr, opts.get(),
      Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
          [&promise = result_promise, &ptr = env](
              HRESULT r, ICoreWebView2Environment* env) -> HRESULT {
            promise.set_value(r);
            ptr.swap(env);
            return S_OK;
          })
          .Get());

  if (SUCCEEDED(result)) {
    result = result_promise.get_future().get();
    if ((SUCCEEDED(result) || result == RPC_E_CHANGED_MODE) && env) {
      auto webview_env3 = env.try_query<ICoreWebView2Environment3>();
      if (webview_env3) {
        if (in_private) {
          const auto private_env = env.try_query<ICoreWebView2Environment10>();
          wil::unique_cotaskmem_string actual_directory;
          if (!private_env || !user_data_directory ||
              FAILED(private_env->get_UserDataFolder(actual_directory.put())) ||
              !actual_directory ||
              _wcsicmp(actual_directory.get(), user_data_directory->c_str()) != 0) {
            return {};
          }
        }
        return std::unique_ptr<WebviewHost>(
            new WebviewHost(platform, std::move(webview_env3), in_private));
      }
    }
  }

  return {};
}

WebviewHost::WebviewHost(WebviewPlatform* platform,
                         wil::com_ptr<ICoreWebView2Environment3> webview_env,
                         bool in_private)
    : webview_env_(webview_env), in_private_(in_private) {
  compositor_ = platform->graphics_context()->CreateCompositor();
}

void WebviewHost::CreateWebview(HWND hwnd, bool offscreen_only,
                                bool owns_window,
                                WebviewCreationCallback callback) {
  CreateWebViewCompositionController(
      hwnd, [=, self = this](
                wil::com_ptr<ICoreWebView2CompositionController> controller,
                std::unique_ptr<WebviewCreationError> error) {
        if (controller) {
          std::unique_ptr<Webview> webview(new Webview(
              std::move(controller), self, hwnd, owns_window, offscreen_only));
          callback(std::move(webview), nullptr);
        } else {
          callback(nullptr, std::move(error));
        }
      });
}

void WebviewHost::CreateWebViewPointerInfo(PointerInfoCreationCallback callback) {

  ICoreWebView2PointerInfo *pointer;
  auto hr = webview_env_->CreateCoreWebView2PointerInfo(&pointer);

  if (FAILED(hr)) {
    callback(nullptr, WebviewCreationError::create(hr, "CreateWebViewPointerInfo failed."));
  } else if (SUCCEEDED(hr)) {
    callback(std::move(wil::com_ptr<ICoreWebView2PointerInfo>(pointer)), nullptr);
  }
}

void WebviewHost::CreateWebViewCompositionController(
    HWND hwnd, CompositionControllerCreationCallback callback) {
  auto completed = Callback<
          ICoreWebView2CreateCoreWebView2CompositionControllerCompletedHandler>(
          [callback, in_private = in_private_](HRESULT hr,
                     ICoreWebView2CompositionController* compositionController)
              -> HRESULT {
            if (SUCCEEDED(hr) && in_private) {
              hr = compositionController ? VerifyPrivateProfile(compositionController)
                                         : E_FAIL;
            }
            if (SUCCEEDED(hr)) {
              callback(
                  std::move(wil::com_ptr<ICoreWebView2CompositionController>(
                      compositionController)),
                  nullptr);
            } else {
              callback(nullptr, WebviewCreationError::create(
                                    hr,
                                    "CreateCoreWebView2CompositionController "
                                    "completion handler failed."));
            }

            return S_OK;
          });
  HRESULT hr;
  if (in_private_) {
    const auto private_env = webview_env_.try_query<ICoreWebView2Environment10>();
    wil::com_ptr<ICoreWebView2ControllerOptions> options;
    hr = private_env ? private_env->CreateCoreWebView2ControllerOptions(options.put())
                     : E_NOINTERFACE;
    if (SUCCEEDED(hr)) hr = options->put_IsInPrivateModeEnabled(TRUE);
    if (SUCCEEDED(hr)) {
      hr = private_env->CreateCoreWebView2CompositionControllerWithOptions(
          hwnd, options.get(), completed.Get());
    }
  } else {
    hr = webview_env_->CreateCoreWebView2CompositionController(hwnd, completed.Get());
  }

  if (FAILED(hr)) {
    callback(nullptr,
             WebviewCreationError::create(
                 hr, "CreateCoreWebView2CompositionController failed."));
  }
}
