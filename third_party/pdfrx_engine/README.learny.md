# pdfrx_engine 0.3.9

Source and license from the [published pdfrx_engine 0.3.9 package](https://pub.dev/packages/pdfrx_engine/versions/0.3.9).

`pdf_file_cache.dart` captures the initialized cache in a final local before
the asynchronous read callback. This keeps the cache non-null across `await`
on the Windows development SDK and preserves the current PDFium dependency.
