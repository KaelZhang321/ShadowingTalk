# Third-Party Notices

## TideSparrow/shadowing-english

Repository: https://github.com/TideSparrow/shadowing-english

Parrot Shadowing Mac v1.1.0 draws product/UI layout inspiration (free-listen player workbench, three-tab transcript panel, word-gloss reader, A–B loop timeline, three-card intensive lesson structure, phrase review flashcards, per-sentence attempt history, growth levels and CSV/TSV export conventions) from this project. All code in this macOS client is native Swift / SwiftUI; no Dart/Flutter source files are bundled.

MIT License

Copyright (c) 2023

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.


---

## Embedded Local Engine Components (v1.4.0+)

The macOS app bundles a local-only Python runtime and media metadata helpers inside `Contents/Resources/local-engine/`, listening exclusively on `127.0.0.1`:

- **Python 3.12** — Python Software Foundation License (`local-engine/licenses/Python-PSF-LICENSE.txt` and `python/lib/python3.12/LICENSE.txt`)
- **yt-dlp** — The Unlicense (`local-engine/licenses/yt-dlp-UNLICENSE.txt` and `pydeps/yt_dlp-*.dist-info/licenses/LICENSE`)
- **yt-dlp-ejs** — see `local-engine/licenses/yt-dlp-ejs-LICENSE.txt`
- **Deno** — MIT License, Copyright (c) 2018-2026 the Deno authors (`local-engine/licenses/Deno-MIT-LICENSE.txt`)

See `Contents/Resources/local-engine/THIRD_PARTY_NOTICES.txt` for the bundled summary.
