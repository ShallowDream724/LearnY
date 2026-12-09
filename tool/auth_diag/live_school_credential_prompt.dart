import 'dart:ffi';
import 'dart:math';

// The diagnostics use the existing Windows dependency without adding a
// runtime dependency to the product's standard entry point.
// ignore: depend_on_referenced_packages
import 'package:ffi/ffi.dart';

const _genericCredentials = 0x40000;
const _alwaysShowUi = 0x00080;
const _excludeCertificates = 0x00008;
const _doNotPersist = 0x00002;
const _errorCancelled = 1223;
const _usernameCapacity = 513 + 1;
const _passwordCapacity = 256 + 1;

class WindowsCredentialPromptException implements Exception {
  const WindowsCredentialPromptException(this.status);

  final int status;
}

// wincred.h CREDUI_INFOW. Pointer-sized HWND and HBITMAP are null.
final class _CredUiInfo extends Struct {
  @Uint32()
  external int size;

  external Pointer<Void> parent;
  external Pointer<Utf16> message;
  external Pointer<Utf16> caption;
  external Pointer<Void> banner;
}

typedef _PromptNative =
    Uint32 Function(
      Pointer<_CredUiInfo>,
      Pointer<Utf16>,
      Pointer<Void>,
      Uint32,
      Pointer<Utf16>,
      Uint32,
      Pointer<Utf16>,
      Uint32,
      Pointer<Int32>,
      Uint32,
    );
typedef _Prompt =
    int Function(
      Pointer<_CredUiInfo>,
      Pointer<Utf16>,
      Pointer<Void>,
      int,
      Pointer<Utf16>,
      int,
      Pointer<Utf16>,
      int,
      Pointer<Int32>,
      int,
    );

({String username, String password})? promptSchoolCredential() {
  final prompt = DynamicLibrary.open(
    'credui.dll',
  ).lookupFunction<_PromptNative, _Prompt>('CredUIPromptForCredentialsW');

  return using((arena) {
    final caption = 'LearnY 临时接口验证'.toNativeUtf16(allocator: arena);
    final message = '请输入学校账号和密码。仅用于本次验证。'.toNativeUtf16(allocator: arena);
    final target = 'LearnY school check ${Random.secure().nextInt(1 << 32)}'
        .toNativeUtf16(allocator: arena);
    final info = arena<_CredUiInfo>()
      ..ref.size = sizeOf<_CredUiInfo>()
      ..ref.message = message
      ..ref.caption = caption;
    final username = arena<Uint16>(_usernameCapacity);
    final password = arena<Uint16>(_passwordCapacity);

    try {
      final status = prompt(
        info,
        target,
        nullptr,
        0,
        username.cast<Utf16>(),
        _usernameCapacity,
        password.cast<Utf16>(),
        _passwordCapacity,
        nullptr,
        _genericCredentials |
            _alwaysShowUi |
            _excludeCertificates |
            _doNotPersist,
      );
      if (status == _errorCancelled) return null;
      if (status != 0) throw WindowsCredentialPromptException(status);

      return (
        username: username.cast<Utf16>().toDartString().trim(),
        password: password.cast<Utf16>().toDartString(),
      );
    } finally {
      username
          .asTypedList(_usernameCapacity)
          .fillRange(0, _usernameCapacity, 0);
      password
          .asTypedList(_passwordCapacity)
          .fillRange(0, _passwordCapacity, 0);
    }
  });
}
