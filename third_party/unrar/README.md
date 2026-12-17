# LearnY UnRAR build

Vendored from [unrar 0.2.0](https://pub.dev/packages/unrar/versions/0.2.0).
The Dart package, generated bindings, Windows exports, build hook, and UnRAR
C++ sources and notices are retained. The only build change defines
`_POSIX_C_SOURCE=200809L` on Android so UnRAR selects `utimensat` on API 24.
Keep the generated ABI and native source at the same revision. Remove the
override when the published package builds for the app's minimum Android API.

The wrapper's MIT license is in [LICENSE](LICENSE). The upstream UnRAR code
is distributed under [its own license](third_party/unrar/license.txt).
LearnY uses it solely for reading archives.
