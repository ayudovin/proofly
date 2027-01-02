# Proofly

A small, private writing assistant for macOS. Proofly sits in the menu bar, watches the paragraph you are typing,
and suggests corrected and better-worded versions. The language model runs on your Mac, so your text never leaves it.

<img src="docs/popup.png" width="380" alt="Proofly popup with corrected mistakes and a better version of a sentence">

This is an early version. It checks **English** only.

## Install

You need a Mac with Apple silicon. Proofly was tested only on macOS 27.3.1. It can be opened on macOS 15 or later, but may not work
correctly there.

While you write, the model needs about 3.6 GB of memory: the 2.7 GB model file and up to 0.9 GB of working memory.
After 5 minutes without a check it goes to sleep and keeps about 0.4 GB. The first suggestion after that takes two to three seconds.

### Download

**There is no ready-made download yet.** It comes with the first release. Until then, [build Proofly yourself](#build-it-yourself).

**Apple has not checked this app.** Proofly is not signed with an Apple developer account, so macOS blocks it the first time you open it.
Continue only if you trust this project. You can also read the code and build it yourself.

Download `Proofly.dmg` only from <https://github.com/ayudovin/proofly/releases>. There is no other source.

1. Open `Proofly.dmg` and drag **Proofly** onto **Applications**. Then eject the disk image.
2. Before you open Proofly for the first time, check who signed it. Paste this into Terminal:

   ```sh
   codesign --verify --deep --strict -R='identifier "io.github.ayudovin.proofly" and certificate leaf = H"THE-FINGERPRINT-COMES-WITH-THE-FIRST-RELEASE"' /Applications/Proofly.app && echo "This is Proofly, signed by the project"
   ```

   Go on only if the answer is just `This is Proofly, signed by the project`. After any other answer, do not open it: delete it, download it again
   and repeat the check. If it fails again, please [report it](https://github.com/ayudovin/proofly/issues).
   A checksum on the download page would not help if somebody took over the project's GitHub account, because they could change it together
   with the file. They could change this page too, so compare the long number with an older copy of it if you have one.
3. Open Proofly from Applications. macOS says that Proofly was not opened, because Apple could not verify that it is free of malware.
   Click **Done**, not **Move to Trash**.
4. Open **System Settings → Privacy & Security** and scroll down to **Security**. Next to the message that Proofly was blocked, click **Open Anyway**.
   The button is there for about an hour after step 3. If it is gone, open Proofly again.
5. macOS asks once more. Click **Open** or **Open Anyway**, and enter your login password if macOS asks for it.

You do this only once for each copy of Proofly. If you first opened it inside the disk image, macOS asks again for the copy in Applications:
repeat steps 3 to 5. These are [Apple's own steps](https://support.apple.com/en-us/102445) for such apps. Then [set up Proofly](#set-up).

If Proofly says "Move Proofly to Applications", you opened it from the disk image or another temporary place. Click **Quit Proofly** and
start again with step 1.

### Build it yourself

This needs the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/ayudovin/Proofly.git
cd Proofly
./build.sh
open build/Proofly.app
```

### Set up

On first launch, Proofly helps you with the two remaining steps:

<img src="docs/setup.png" width="480" alt="Proofly setup window: download the language model, then allow access to text in other apps">

1. **Download the model** (2.7 GB). You can pause it, and it continues where it stopped.
2. **Allow access** in System Settings → Privacy & Security. Proofly needs this to read and replace text in other apps.
   The setup window has the steps for your version of macOS:

   | macOS | List | What to do |
   | --- | --- | --- |
   | 15 and 26 | Accessibility | Turn on Proofly |
   | 27.0 to 27.2 | Device Control and Data Access | Turn on Proofly |
   | 27.3 and later | System & App Protection Override | Click + and select Proofly, then pick one of the two ways below |

If + shows a menu, look for Proofly under **Recently Requested** first, then click **Choose App…**.
macOS 27.3 and later then ask how much Proofly may do:

<img src="docs/setup-27.3.png" width="480" alt="Proofly setup window on macOS 27.3: add Proofly to System &amp; App Protection Override, then choose apps">

- **Choose Apps** is the normal way. Proofly works only in the apps you add, and stays quiet in all others. Set each app to **Always**;
  macOS adds it as **Ask First**, and Proofly then stays quiet there too. To add apps later, click ⓘ next to Proofly, and set them to **Always** as well.
- **Override System Protections** makes Proofly work in every app. macOS first warns that it "will not be able to protect your data" from Proofly.
  You have to confirm five points, from reading all your data to monitoring everything you type.
  Proofly uses this only to read and replace the text you are typing.

macOS does not tell Proofly which apps you chose. If the setup window says "Check the apps you chose", open one of them.
The separate **Accessibility** list in 27.3 is only for apps such as screen readers.
If you allowed Proofly before updating to 27.3, you should not need to do anything: Proofly 0.3 kept its access in an update from 27.0.1 to 27.3.1.

### Updating from 0.2 or earlier

Version 0.3 has a new bundle ID, `io.github.ayudovin.proofly`, so macOS treats it as a new app. If you built Proofly yourself before:

1. In the old version, turn off **Launch at Login** if it is on, then quit Proofly.
2. Remove the old Proofly from the permission list with "−". Do this before you open the new one, because both have the same name and icon.
3. In the `Proofly` folder you built it in, get and open the new version. This replaces the old `build/Proofly.app`; if you keep Proofly
   somewhere else, such as Applications, replace it there and open that one.

   ```sh
   git pull
   ./build.sh
   open build/Proofly.app
   ```
4. Allow access again when Proofly asks, and turn on **Launch at Login** again if you want it.

Your settings are copied on the first launch, and the model is not downloaded again.

## Use

Type a few words in English and pause for about a second. When a suggestion appears:

| Shortcut | Action |
| --- | --- |
| `⌃⌥F` | Fix mistakes |
| `⌃⌥G` | Use better version |
| `⌃⌥⌫` | Dismiss the suggestion, or close a notice |

Both versions show what would change: removed words are crossed out, new ones are green. Scroll inside the popup if a long suggestion does not fit:

<img src="docs/popup-long.png" width="620" alt="Proofly popup with a long suggestion: the better version scrolls and all buttons stay visible">

If Proofly cannot confirm a replacement, a notice offers **Copy Suggestion** or **Restore Previous Clipboard**. Drag the notice if it is in
the way. The first one stays until you use or close it. The second one also goes away by itself once your previous clipboard is back or you
copy something else. New suggestions wait while a notice is open.

The menu bar icon lets you turn Proofly off, for one app or everywhere, and start it at login.
"Try It Out…" opens a window that works without the permission.

**Updates.** Proofly asks once, at its second launch, whether it may look for new versions. You can change this later with
**Check for Updates Automatically** in the menu, or use **Check for Updates…** at any time. When there is a new version, the menu shows
**Update Available**. Nothing is downloaded before you choose to install it. A copy that you built yourself has no updates and
no such menu items; get the new code and build it again.

A [known list](Sources/ProoflyCore/AppChoices.swift) of terminals, code editors, password managers and launchers is off by default.
Other apps are on, including any that the list misses. To turn Proofly off for an app, switch to that app, click the Proofly icon in
the menu bar and uncheck **Check in *app name***. The same item turns it back on. Proofly remembers your choice for each app.

If you picked **Choose Apps** on macOS 27.3 or later, Proofly also stays quiet in every app that you did not add there. In such an app,
the menu shows **Allow in *app name*…**, which opens the steps to add it.

## Privacy

- The model server listens on `127.0.0.1` only and requires a random key generated at each launch.
- Proofly downloads the model from Hugging Face when you click Download. If you allow update checks, it asks GitHub about once a day
  whether there is a new version, and downloads an update when you agree. GitHub can see your IP address, your preferred language
  and the versions of Proofly and its update component. Your text is never sent.
- Your text is not logged or written to disk. Recent suggestions are kept in memory until you quit.
- Fields that macOS marks as secure, such as passwords, are skipped. Known terminals, code editors and password managers are off by default;
  [turn Proofly off](#use) yourself in any other app with private text.
- If an app ignores a direct replacement, Proofly pastes through the clipboard. What it writes there is marked as temporary for
  clipboard managers and as "this Mac only", so Universal Clipboard should not share it. Restored contents are marked the same way.
- Your previous clipboard is kept in memory and restored once the suggestion was read and appears in the text, or that app quits.

## Limitations

- Suggestions can be wrong or miss mistakes. Read them before accepting.
- Proofly hides an answer that does not look like an edit of your text: one in another language, or a better version that shares too few
  words with the original. Small typos and common chat abbreviations are taken into account, but a good correction of a short text with
  many of them can still be hidden, and so can a bold but valid rewrite. A wrong answer that keeps most of your words is still shown.
- Tried by hand in TextEdit and Telegram. Other apps may not share their text; Google Docs usually does not.
- Only the paragraph around the cursor is checked, up to 1,200 characters.
- macOS does not tell Proofly whether an app has handled a paste. If the suggestion does not appear within about two seconds, it stays
  on the clipboard and Proofly offers **Restore Previous Clipboard**, also in its menu, for as long as it runs. This also happens if the
  app changes the pasted text, except for curly quotes and no-break spaces, or if you edit the pasted text right away.
- While the app may still paste, the paragraph stays selected so that the paste can replace it. Typing then replaces it too. Once you
  restore, or copy something else, Proofly moves the cursor behind the paragraph.
- If you restore, or copy something else, while the app is still going to paste, the app will paste that instead. The same can happen if you
  edit the paragraph into the suggestion while waiting and a clipboard manager has already read the clipboard.
- Some apps apply a direct replacement late and then ignore the paste. The text is right, but Proofly cannot rule out that the app will still
  paste, so you have to restore your previous clipboard yourself.
- Quitting asks before forgetting your previous clipboard. A crash or force quit loses it, because Proofly never writes it to disk. If no app
  has read the suggestion by then, that is lost too and the clipboard is empty.
- If the clipboard holds something Proofly cannot save completely within two seconds, it does not paste. It offers **Copy Suggestion** instead, which
  replaces your clipboard.
- Replacing text in rich text editors may drop formatting inside the paragraph.

## Troubleshooting

**No suggestions after rebuilding.** The default build has no stable signature, so macOS treats each rebuild as a new app,
even though the old switch still looks on. Remove Proofly from the permission list with "−", open it again and allow it.
To avoid this, build with your own certificate: `SIGN_IDENTITY="Apple Development: …" ./build.sh`

**The menu says "Proofly was changed or is damaged".** Proofly checks its own files and signature each time it starts the model. If you built
it again while it was running, quit it and open the new build. Otherwise install or build it again. To see which file is meant:
`codesign --verify --deep --strict --verbose=2 build/Proofly.app`
If it only mentions Finder information or a resource fork, for example after you gave Proofly its own icon, that is not the reason: Proofly
ignores both. The check [before the first start](#download) does not ignore them, but a new copy from the disk image has neither.
This was tested only on macOS 27.3.1.

**Use another model.** Any GGUF chat model that llama.cpp supports can be tried:
`defaults write io.github.ayudovin.proofly modelPath /path/to/model.gguf`

## Development

| Path | What it does |
| --- | --- |
| `Sources/ProoflyCore` | Paragraph selection, language detection, prompts, diff, popup size and position. No UI. |
| `Sources/Proofly/Engine.swift` | Starts the bundled llama-server and sends requests |
| `Sources/ProoflyCore/AppSignature.swift` | Checks the app's signature before the engine starts |
| `Sources/Proofly/Setup.swift`, `Sources/ProoflyCore/ModelDownload.swift` | First-launch window and model download |
| `Sources/ProoflyCore/Replacement.swift`, `ClipboardLoan.swift` | Replace directly or by pasting, and keep the clipboard safe |
| `Sources/ProoflyCore/Permission.swift`, `Sources/Proofly/Permission.swift` | Setting names and steps for each macOS version, and which apps the user allowed |
| `Sources/Proofly/FocusedField.swift`, `FieldMonitor.swift` | Read and replace text through the Accessibility API |
| `Sources/ProoflyCore/AppPlace.swift` | Whether Proofly runs from the disk image or another temporary place |
| `Sources/ProoflyCore/UpdateRules.swift`, `Sources/Proofly/Updates.swift` | When this copy may look for updates, and the menu items for them |
| `Sources/Proofly/Popup.swift`, `AppController.swift` | Popup, menu and app state |

Without the app around it, a debug build started with `swift run Proofly` uses llama-server from Homebrew. The app uses only its own copy.
If you change something inside `build/Proofly.app`, sign the app again, or it will not start the model.

```sh
swift run CoreChecks                                              # logic, clipboard and download checks, no model needed
./scripts/check-build-number-test.sh                              # version and build number rules
./scripts/settings-copy-test.sh                                   # a small copy of the app takes over the old settings, made-up IDs
./scripts/release-signing-test.sh                                 # keys, backups and releases, with throwaway keys
./scripts/release-test.sh                                         # the release command, with throwaway keys and a stand-in for GitHub
./scripts/update-test.sh [model.gguf]                             # warn on the disk image, and update a copy with made-up IDs from a local server; its windows take the focus
build/Proofly.app/Contents/MacOS/Proofly --check "I has a apple"   # try the model on some text
build/Proofly.app/Contents/MacOS/Proofly --e2e                     # type, suggest and replace in Proofly's own window
swift run Proofly --permission-check                              # where Proofly reads text and what setup says, with made-up answers from macOS
build/Proofly.app/Contents/MacOS/Proofly --paste-check             # replace in a window that pastes late or never; uses a private clipboard
```

**Version:** `version.env` holds the version and the build number, and nothing else sets them. Raise both for every release.

**Releases:** the owner makes them with `./scripts/release.sh`, see [Releasing](docs/releasing.md). `./scripts/release.sh --dry-run` tries it with throwaway keys.
You do not need any certificate or key for an ordinary `./build.sh`. Only release builds look for updates.

**Adding a language:** add it to `Language.enabled` in `Language.swift` and give it a few worked examples in
`Prompts.examples`. Check the results on sentences that are not in the examples.

Issues and pull requests are welcome. For a problem in some app, please include its name and version,
but not private text.

## License

[MIT](LICENSE). The app includes [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT); `build.sh` downloads its official build
and verifies the checksum. It also includes [Sparkle](https://sparkle-project.org) (MIT and other open-source licenses) for updates,
from its official build with the checksum in `Package.swift`. The model, [Qwen3.5-4B](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF), has its own license (Apache 2.0).
