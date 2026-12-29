# Proofly

A small, private writing assistant for macOS. Proofly sits in the menu bar, watches the paragraph you are typing,
and suggests corrected and better-worded versions. The language model runs on your Mac, so your text never leaves it.

<img src="docs/popup.png" width="380" alt="Proofly popup with corrected mistakes and a better version of a sentence">

This is an early version. It checks **English** only.

## Install

You need a Mac with Apple silicon, macOS 15 or later, and the Xcode Command Line Tools (`xcode-select --install`).
Proofly has been tried only on macOS 27 with an M3 Pro. The model uses about 3 GB of memory while loaded.

```sh
git clone https://github.com/ayudovin/Proofly.git
cd Proofly
./build.sh
open build/Proofly.app
```

On first launch, Proofly helps you with the two remaining steps:

<img src="docs/setup.png" width="480" alt="Proofly setup window: download the language model, then allow access to text in other apps">

1. **Download the model** (2.7 GB). You can pause it, and it continues where it stopped.
2. **Allow access** in System Settings → Privacy & Security → Device Control and Data Access
   (called Accessibility in older versions of macOS). Proofly needs this to read and replace text in other apps.

There is no ready-made download yet, because that needs an Apple Developer certificate.

### Updating from 0.2 or earlier

Version 0.3 has a new bundle ID, `io.github.ayudovin.proofly`, so macOS treats it as a new app. If you built Proofly yourself before:

1. In the old version, turn off **Launch at Login** if it is on, then quit Proofly and replace it with the new build.
2. Open the new version and allow access again. You can remove the old Proofly from the permission list with "−".
3. Turn on **Launch at Login** again if you want it.

Your settings are copied on the first launch, and the model is not downloaded again.

## Use

Type a few words in English and pause for about a second. When a suggestion appears:

| Shortcut | Action |
| --- | --- |
| `⌃⌥F` | Fix mistakes |
| `⌃⌥G` | Use better version |
| `⌃⌥⌫` | Dismiss |

The menu bar icon lets you turn Proofly off, for one app or everywhere, and start it at login.
"Try It Out…" opens a window that works without the permission.

## Privacy

- The model server listens on `127.0.0.1` only and requires a random key generated at each launch.
- The only thing Proofly downloads is the model, from Hugging Face, when you click Download. It makes no other internet requests.
- Your text is not logged or written to disk. Recent suggestions are kept in memory until you quit.
- Fields that macOS marks as secure, such as passwords, are skipped. Terminals, code editors and password managers are off by default.
- If an app ignores a direct replacement, Proofly pastes through the clipboard and then restores its contents.

## Limitations

- Suggestions can be wrong or miss mistakes. Read them before accepting.
- Tried by hand in TextEdit and Telegram. Other apps may not share their text; Google Docs usually does not.
- Only the paragraph around the cursor is checked, up to 1,200 characters.
- Replacing text in rich text editors may drop formatting inside the paragraph.

## Troubleshooting

**No suggestions after rebuilding.** The default build has no stable signature, so macOS treats each rebuild as a new app,
even though the old switch still looks on. Remove Proofly from the permission list with "−", open it again and allow it.
To avoid this, build with your own certificate: `SIGN_IDENTITY="Apple Development: …" ./build.sh`

**Use another model.** Any GGUF chat model that llama.cpp supports can be tried:
`defaults write io.github.ayudovin.proofly modelPath /path/to/model.gguf`

## Development

| Path | What it does |
| --- | --- |
| `Sources/ProoflyCore` | Paragraph selection, language detection, prompts, diff. No UI. |
| `Sources/Proofly/Engine.swift` | Starts the bundled llama-server and sends requests |
| `Sources/Proofly/Setup.swift`, `Sources/ProoflyCore/ModelDownload.swift` | First-launch window and model download |
| `Sources/Proofly/FocusedField.swift`, `FieldMonitor.swift` | Read and replace text through the Accessibility API |
| `Sources/Proofly/Popup.swift`, `AppController.swift` | Popup, menu and app state |

```sh
swift run CoreChecks                                              # logic and download checks, no model needed
build/Proofly.app/Contents/MacOS/Proofly --check "I has a apple"   # try the model on some text
build/Proofly.app/Contents/MacOS/Proofly --e2e                     # type, suggest and replace in Proofly's own window
```

**Version:** `version.env` holds the version and the build number, and nothing else sets them. Raise `BUILD` for every release.
`./build.sh --release` stops if it is not higher than in every release so far, that is, in every `v*` tag on `origin`. Run it before you add the new tag.
`./scripts/check-build-number-test.sh` tests this check.

**Adding a language:** add it to `Language.enabled` in `Language.swift` and give it a few worked examples in
`Prompts.examples`. Check the results on sentences that are not in the examples.

Issues and pull requests are welcome. For a problem in some app, please include its name and version,
but not private text.

## License

[MIT](LICENSE). The app includes [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT); `build.sh` downloads its official build
and verifies the checksum. The model, [Qwen3.5-4B](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF), has its own license (Apache 2.0).
