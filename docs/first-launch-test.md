# First launch test

Checks the install steps in the README the way a new user meets them. It needs a person: macOS shows its dialogs only for a file that a
browser downloaded, and only the user may approve the app in System Settings.

## Before you start

- A Mac with macOS 27.3.1 and a **new user account** that never had Proofly. Write down the version and build of macOS.
- `Proofly.dmg`, downloaded with Safari. A file copied by AirDrop, USB or Terminal does not count. Use only one of these:
  - **The exact release candidate**, the file that `scripts/release.sh` made, in a place that only you can open, such as its draft on GitHub.
    Never publish it for this test, not as a pre-release either, and never let it become the latest release.
  - **A test build** with a throwaway certificate and its own bundle ID. The check in step 2 of the README then needs these two.

  Never put any other build with the real certificate on the web.
- Do not change the security settings beforehand, and use Terminal only for the check in step 2 of the README. If another step only works
  that way, the test has failed.

Take a picture of **every** dialog, also of ones that are not listed here, and write down its exact text and buttons.

## Steps

| | Do | Expect |
| --- | --- | --- |
| 1 | Download `Proofly.dmg` in Safari. Allow the download if Safari asks. | The file is in Downloads. |
| 2 | Open `Proofly.dmg`. | A window with only **Proofly** and **Applications**. If macOS blocks or questions the disk image itself, stop and report it: the README has no step for that. |
| 3 | Open Proofly **inside this window**, without dragging it. | “Proofly” Not Opened (A). Click **Done**. |
| 4 | Click **Open Anyway** in System Settings → Privacy & Security, and confirm (B, C). | Proofly shows "Move Proofly to Applications", before any other window of its own. |
| 5 | Click **Quit Proofly**. | It quits. No menu bar icon is left. |
| 6 | Drag **Proofly** onto **Applications** and eject the disk image. | It ejects without an error. |
| 7 | Do the check in step 2 of the README, then open Proofly from Applications. | The check gives only the line from the README. Write down whether macOS blocks Proofly again or remembers step 4. |
| 8 | If it is blocked, follow steps 3 to 5 of the README. | Proofly opens its setup window. **No** "Move Proofly to Applications". |
| 9 | Follow "Set up" in the README: the model, then the permission. | Both steps get a check mark. |
| 10 | Type `I has a apple` in TextEdit, and accept the suggestion. | The text changes. |
| 11 | Quit Proofly, open it again, then restart the Mac and open it once more. | No dialog of macOS about Proofly, and no warning. |

Then repeat it on **another new account** without steps 3 to 5, with only the README open. This is what most people will do. Step 7 must now
show A. Every place where the README does not say what to do next is a failure.

Also wait more than an hour after A once, to see that **Open Anyway** goes away and comes back after opening Proofly again.

## What macOS should say

| | Text | Source |
| --- | --- | --- |
| A | “Proofly” Not Opened. Apple could not verify “Proofly” is free of malware that may harm your Mac or compromise your privacy. Buttons: **Done**, **Move to Trash** | 1 |
| B | Under Security: “Proofly” was blocked to protect your Mac. Button: **Open Anyway** | 2 |
| C | Open “Proofly”? Apple is not able to verify that it is free from malware that could harm your Mac or compromise your privacy. Don’t open this unless you are certain it is from a trustworthy source. Button: **Open**, or **Open Anyway** | 1, 3 |
| | The button in B is there for about an hour. macOS then asks for the login password. | 4 |

1. `Quarantine.loctable` and `QuarantineHeadlines.loctable` in `/System/Library/CoreServices/CoreServicesUIAgent.app`, macOS 27.3.1 (26C91).
2. `Localizable.loctable` in `/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex`, macOS 27.3.1 (26C91).
3. [Apple: Safely open apps on your Mac](https://support.apple.com/en-us/102445), which calls the last button **Open**.
4. [Apple: Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac)

The files hold the texts, but not which ones appear together or in which order. Correct the README if this test shows something else.

## Pictures for the README

Take them on macOS 27.3.1 in English, without names, other apps or notifications in view. They go into "Download" in the README:

| File | Place | Content |
| --- | --- | --- |
| `docs/install-1-drag.png` | after step 1 | The open disk image with Proofly and Applications |
| `docs/install-2-blocked.png` | after step 3 | Dialog A |
| `docs/install-3-open-anyway.png` | after step 4 | Privacy & Security, scrolled to Security, with the message about Proofly and **Open Anyway** |
| `docs/install-4-confirm.png` | after step 5 | Dialog C, without the password dialog |
