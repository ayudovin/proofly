# Releasing

A release is built on the owner's Mac with one command and published on GitHub by hand. This page goes in that order:

1. [Start clean](#start-clean), before anything with the keys
2. [Create the keys](#create-the-keys-once), only once
3. [Make a release](#make-a-release)
4. [When something goes wrong](#when-something-goes-wrong): a stopped release, a bad release, a stolen or lost key
5. [Details](#details), for changing the scripts

What this page says about how installed copies protect themselves was tested on a real Mac only with macOS 27.3.1.

## Start clean

Do this before you create keys, test a backup or make a release. It takes about five minutes.

1. **Restart the Mac.** In the question about restarting, turn off "Reopen windows when logging back in". Afterwards open only Terminal and your
   browser. Do not open Orca, Claude or another bot, and quit any that start by themselves.
2. **Check that no bot is running.** Paste this into Terminal:

   ```sh
   ps -axwwo pid=,comm= | grep -iE 'orca|claude|codex|gemini|opencode|openclaw|aider|copilot|cursor-agent|cursor\.app|windsurf|goose' | grep -vE '/Proofly\.app/Contents/(MacOS/Proofly|Helpers/llama-server)$' || echo "Nothing found"
   ```

   You should see only `Nothing found`. Anything else is a program that still runs: quit it, or stop it with `kill` and the number in front
   of it, and check again. Proofly itself may keep running.
3. **Download Proofly into a new folder.** If `~/proofly-release` or `~/proofly-release-files` is still there from an
   earlier time, move them to the Trash first.

   ```sh
   GIT_CONFIG_GLOBAL=/dev/null /usr/bin/git clone https://github.com/ayudovin/proofly ~/proofly-release
   ```

   ```sh
   cd ~/proofly-release
   ```

   Do not open this folder in Finder or an editor: they can add files to it.
4. **Compare the commit.** This shows a number of 40 letters and digits:

   ```sh
   /usr/bin/git rev-parse HEAD
   ```

   In the browser, open <https://github.com/ayudovin/proofly/commits/main>. The button next to the newest commit copies its whole number. All of
   it must be the same.
5. **Only now connect the drive** with the keys.

Keep this Terminal window for the next steps.

## Create the keys, once

Every release needs two keys. The **certificate** signs the app: macOS ties the permission to read text in other apps to it, so an update
keeps the permission. The **update key** signs updates, and installed copies accept no others. Apple has not checked the certificate, and
macOS lists it as not trusted. That is expected: do not add it to the trusted certificates.

You need two drives. This page calls the first one `Keys`. [Start clean](#start-clean) first.

1. **Make the certificate.** It asks for a new password twice, and shows nothing while you type. Use a password manager to make one of at least
   20 characters.

   ```sh
   ./scripts/release-keys.sh create-certificate /Volumes/Keys/proofly-certificate
   ```

   You should see `Certificate SHA-1:` with 40 letters and digits, and `Saved the encrypted backup`.
2. **Make the update key,** with another password:

   ```sh
   ./scripts/release-keys.sh create-update-key /Volumes/Keys/proofly-update-key
   ```

   You should see `Public update key:`, and `Saved the encrypted backup` again.
3. **Copy both folders to the second drive** and keep it in another place. Keep the passwords in the password manager, not on the drives.
   **There is no other copy. A lost password means a lost key,** the same as a lost backup: nobody can open it again.
4. **Test the backup of the certificate:**

   ```sh
   ./scripts/release-keys.sh restore /Volumes/Keys/proofly-certificate/proofly-certificate.backup ~/proofly-test.keychain-db
   ```

   The line `Certificate SHA-1:` must be the same as in step 1. Then delete the test file right away, because it is as sensitive as the backup:

   ```sh
   rm ~/proofly-test.keychain-db
   ```
5. **Test the backup of the update key.** This shows only the public key, never the private one:

   ```sh
   ./scripts/release-keys.sh update-key /Volumes/Keys/proofly-update-key/proofly-update-key.backup | /usr/bin/swift scripts/public-update-key.swift
   ```

   After up to half a minute it shows one line. It must be the same as the public update key in step 2. Test the copies on the second drive in the
   same way. That drive has another name: in the commands of steps 4 and 5, put its name in place of `Keys`.
6. **Copy the two public lines** from steps 1 and 2 into a note. They are not secret, and they are also in the file `public.txt` of each folder.
7. **Eject both drives.** Bots may run again from here.
8. **Put the public values into the project,** in your usual copy of it, and merge that into `main`:

   | File | What to put there |
   | --- | --- |
   | `release-certificate.env` | `CERTIFICATE_SHA1=` and the certificate's number |
   | `README.md`, under "Download" | the same number in place of `THE-FINGERPRINT-COMES-WITH-THE-FIRST-RELEASE`. People compare their copy with it. |
   | `update.env` | `UPDATE_PUBLIC_KEY=` and the public update key. Never put the private one there: everyone could read it. |

   When you check that change on GitHub, compare the values with your note. A release does not start if the first two differ.

The certificate lasts about 20 years. Signed apps keep working after that, but new releases need a new certificate, which costs
every user one new permission grant.

## Make a release

### Before that day

1. Raise `VERSION` and `BUILD` in `version.env`, and merge that into `main`. Wait until CI has passed there.
2. In the settings of the repository on GitHub, **Immutable releases** must be on.
3. The command line tool [gh](https://cli.github.com) must be logged in as the owner. `gh auth status` shows it.

Do not merge anything else into `main` until the release is published.

### On that day

This uses your normal macOS account. A separate account that is used only for releases, and in which no bot ever ran, is stronger. The
steps are the same there.

1. **[Start clean](#start-clean).** Keep Orca and all bots closed until the release is published.
2. **Run the command:**

   ```sh
   ./scripts/release.sh /Volumes/Keys/proofly-certificate/proofly-certificate.backup /Volumes/Keys/proofly-update-key/proofly-update-key.backup
   ```

   You should see a list of lines with `ok`. Then it builds for a few minutes.
3. **Type the password of the certificate** when it asks, and a little later **the one of the update key**. Nothing shows while you type. After a
   typing mistake it asks again.
4. **Eject and remove the drive** when it says `Both passwords have been used`.
5. **Note down both checksums** from the summary, of `Proofly.dmg` and `appcast.xml`, on paper or on your phone. They must be the same each time you
   see them again.
6. **Type the version,** for example `v0.4`, to upload a draft. Nothing is public yet. Anything else stops here and keeps the files.

   You should see `The draft v0.4 is complete`.
7. **For the first release,** do the [First launch test](first-launch-test.md) with this draft now. It restarts the Mac. Afterwards log in to your own
   account, do steps 1 and 2 of [Start clean](#start-clean) again, and go back to the folder:

   ```sh
   cd ~/proofly-release
   ```
8. **Check the draft again right before you publish it:**

   ```sh
   ./scripts/release.sh --continue
   ```

   This needs no password and no drive. You should see `The draft v0.4 is complete` and the same two checksums as in your note.
9. **Look at the draft** on <https://github.com/ayudovin/proofly/releases>, and compare it:

   - The tag and the title have the right version.
   - It has exactly two files of its own, `Proofly.dmg` and `appcast.xml`. GitHub adds "Source code" by itself.
   - The checksums next to both files are the ones in your note. So are the two in the text.
   - "Set as the latest release" is on, and "Set as a pre-release" is off.
10. **Publish it.** Only this makes the update public.
11. **Check what people get:**

    ```sh
    ./scripts/release.sh --check-published
    ```

    You should see `ok    v0.4 is published`, and the two checksums from your note once more. If it stops right after publishing, wait a few minutes and
    run it again. If it still stops, see [A bad release is public](#a-bad-release-is-public).
12. **Keep the folders** `~/proofly-release` and `~/proofly-release-files` until the next release. Bots may run again.
13. **Check again now and then,** for example once a week, because parts of a release can still be changed:

    ```sh
    cd ~/proofly-release
    ```

    ```sh
    ./scripts/release.sh --check-published
    ```

    Compare the two checksums with your note, as in step 11. If it stops, look at the release on GitHub: somebody may have changed it.

After the first release, replace "There is no ready-made download yet" in the README with the link, and add the pictures from the First launch test.

The command writes this into the release notes: "Proofly was tested only on macOS 27.3.1. It can be opened on macOS 15 or later, but may not work
correctly there." Keep that sentence.

**What stays open after publishing:** GitHub locks only the files and the tag. The title, the text and the mark "latest" can still be changed, and
"latest" decides which update installed copies get. Steps 11 and 13 check all of them.

### Try it without the real keys

```sh
./scripts/release.sh --dry-run
```

This makes everything with throwaway keys and never uploads. It asks nothing, and also works while bots run and in a folder with changes. It builds the
last commit, and says where a real release would stop. At the end you should see `The dry run is finished`. Delete the folder it names. No
other copy of Proofly accepts its files.

## When something goes wrong

### The command stops, or you want to go on later

It says what is wrong. Nothing is public before you publish it yourself.

- **It seems stuck, or it was suspended:** close the Terminal window. Then open a new one and go on with the point below that fits.
- **It stopped before "The finished files are kept":** solve what it says and run the command again.
- **It has finished files,** or you stopped at the question, or the upload failed: [Start clean](#start-clean) with steps 1 and 2 only, and keep the
  folder that you have. Then:

  ```sh
  cd ~/proofly-release
  ```

  ```sh
  ./scripts/release.sh --continue
  ```

  It uses the same files and adds only what is missing. Compare both checksums with your note.

`--continue` works only while `main` on GitHub is still the same commit. If something was merged, start over as below.

### Start over with the same version

This works only if the version was never published.

1. On <https://github.com/ayudovin/proofly/releases>, delete the draft, if there is one.
2. Deleting a draft leaves its tag, and the next try would stop with `The tag v0.4 already exists`. Open
   <https://github.com/ayudovin/proofly/tags>, and delete the tag of this version in the menu next to it. Never delete the tag of a published release.
3. Move `~/proofly-release` and `~/proofly-release-files` to the Trash, and begin again with [Make a release](#on-that-day).

### A bad release is public

Its files cannot be changed or replaced, not even by you, and installed copies never go back to an older version.

1. **Stop it from spreading.** On GitHub, edit the release before it and turn on "Set as the latest release". Copies that do not have the bad version
   yet are no longer offered it. If there is no earlier release, delete the bad one. Its version cannot be used again.
2. **Warn people** in the text of the bad release. This can still be changed.
3. **Fix it with a new version,** with a higher `VERSION` and `BUILD` than the bad one. Publish it as the latest release. Copies with the bad version get it
   as a normal update, if they still start.

### Change the update key

**Do not use this yet, and ask for help first:** the command does not check yet that you have the private part of the new key.

Installed copies accept only updates that are signed with the key they know. So one release, **the change**, is signed with the old key and
brings the new one. Every later release is signed with the new key. You need the backup of the old key and its password.

1. **Make a new update key** in a new folder, as in [Create the keys](#create-the-keys-once):

   ```sh
   ./scripts/release-keys.sh create-update-key /Volumes/Keys/proofly-update-key-2
   ```

   Copy it to the second drive and test both backups, as there. Keep the old key too.
2. **Name both keys in `update.env`,** together with a higher version in `version.env`, and merge that into `main`:

   ```
   UPDATE_PUBLIC_KEY=<the new public update key>
   UPDATE_KEY_CHANGE_FROM=<the old public update key>
   ```
3. **Make the release as always, but with this command** and the backup of the **old** update key:

   ```sh
   ./scripts/release.sh --change-update-key /Volumes/Keys/proofly-certificate/proofly-certificate.backup /Volumes/Keys/proofly-update-key/proofly-update-key.backup
   ```

   The summary must say `THIS RELEASE CHANGES THE UPDATE KEY`. Without the option, or with another old key than in the last release, it stops
   before it asks for
   a password.
4. **When it is published and checked,** empty `UPDATE_KEY_CHANGE_FROM=` again. From the next release on, use the backup of the new key and
   the normal command. It stops if you forget
   this step.

**Copies that skip the change cannot update any more.** They refuse every later release. A check by itself says nothing, and a check by hand
shows an error about
an improperly signed feed. So:

- Keep the change as the latest release for as long as you can, at least some weeks. A copy looks for updates once a day, only while it
  runs and only if its user allowed that.
- Put only the change into this release, so that you do not need another one soon.
- Write in the text of the change and of the releases after it: "If Proofly does not find this update, download it here and replace Proofly
  in Applications." That
  is all those users have to do. Their settings and the permission stay, because the certificate is the same.

### A key is stolen

**The update key.** Whoever can also serve an update feed, for example through the GitHub account, can install any program on the Macs of
users. Secure the GitHub account first. Then [change the update key](#change-the-update-key) at once. Be quick: a Mac that installs the thief's
update first cannot be repaired by yours, and copies that have not installed the change still accept the old key.

**The certificate.** The thief can build an app that macOS takes for Proofly, but cannot send it out as an update. A self-signed
certificate cannot be revoked, so macOS keeps accepting that app. Move to a new certificate with an update. Users then remove the old
Proofly from the permission list and allow the new one. Macs that keep the old entry stay exposed.

**Both.** An update cannot repair this.

1. Stop releases and take down the downloads.
2. Warn users through a channel that does not depend on the update key.
3. Users stop updating, remove Proofly from the permission list and delete it.
4. Make new keys and publish a new build. Users download it by hand and allow it again.

### A key is lost

A lost password counts as a lost key. Make a new one as in [Create the keys](#create-the-keys-once), in a new folder.

**The update key.** Installed copies cannot update any more, and users download the next version by hand. In `update.env`, put the new key into
`UPDATE_PUBLIC_KEY` and write `UPDATE_KEY_CHANGE_FROM=lost`. Make that one release with `--change-update-key` as above, but with the backup
of the **new** key. Then
empty the line again.

**The certificate.** An update with a new certificate works, but users must allow Proofly again.

## Details

### What the release command does

It stops at the first failure:

1. It checks that no bot runs and nothing else uses the Terminal window, that the checkout is new and every file in it is the same as in the
   commit, that the README has
   the fingerprint of the release certificate, that this commit is `main` on GitHub and CI has passed for it, that the version and build number
   are higher than in every release, that the tag is free, and that the update key is the one of the last release. None of this needs the login for GitHub.
2. It builds from a copy of the commit in a temporary folder with `./build.sh --release`. Only when the app is complete does this ask for
   the password of the certificate. It signs, and locks and deletes the keychain with the certificate right after the last signature.
3. It makes the disk image and gets Sparkle's tools. Then it asks for the password of the update key and makes the signed feed. The two keys are
   never open at the same time.
4. It checks the finished files against the commit: signatures, designated requirement, entitlements, version, build number and addresses.
   They must not change
   meanwhile.
5. It saves the files. Only now does it use `gh`, and checks the login, that immutable releases are on, and that no other draft is in the way. If one of
   these is wrong, the files are kept for `--continue`.
6. It shows the summary. After your confirmation it repeats the checks, adds the tag, uploads the files to a draft, downloads them again
   and compares them. It never publishes.

`--continue` accepts a tag and a draft of this version only if they are for the same commit and the same files. It never replaces anything
else. Do not change the
text of the draft, because the command recognizes its own draft by it. If the draft is complete, it only checks it.

The keychain is also deleted after an error, after Ctrl-C and when the Terminal is closed. After `kill -9`, a second small program does that.
If that was killed too, the keychain locks itself after 10 minutes without use, and the next run deletes it.

**These checks find mistakes. They do not stop an attack.** A changed script can leave out its own checks, and an unknown program can go
unnoticed or hide. That is why you restart first, download again, and compare the commit yourself before you run anything from it.
For the same reason `--continue` does not rely on the checksums it saved: it checks the signatures again with the certificate and the update key
in the commit, and you compare with your note.

### The backups

Each is the private key, encrypted with its password (AES-256, PBKDF2 with 600,000 rounds). It is encrypted but not authenticated: nothing in
the file proves that nobody changed it. Neither needs the backup of the other key.

`release-keys.sh restore` puts the certificate into a keychain file of its own, with a random password that is never shown. It locks after each release, after
10 minutes without use, or when the Mac sleeps. Then nothing can open it: delete the file and restore it again. The key in it cannot be exported.
**While it is unlocked, the file is as sensitive as the backup with its password.** Delete it right after use, also if a script was killed by
force (`kill -9`) or the
Mac crashed.

`release-keys.sh update-key` writes the private update key to a pipe, for `make-feed.sh`. It refuses to show it in a terminal.

If the script is ever lost, this opens a backup and shows the private key: `openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -md sha256 -in <backup>`

The release command runs the scripts below. They can also be run one by one, for example to rehearse an update.

### The app

```sh
RELEASE_KEYCHAIN=~/proofly-release.keychain-db ./build.sh --release
```

The public update key is committed in `update.env`, and a release uses no other.

The result is `build/release/Proofly.app`. An ordinary `./build.sh` still writes `build/Proofly.app`, and neither touches the other.

A release is built in a new temporary folder that gets only the files of the last commit. The llama.cpp archive is checked and
unpacked again each time. Of the variables in your terminal, the build uses only `HOME`, `TMPDIR`, `SSH_AUTH_SOCK` and the ones for a
release. Git uses only the settings of this repository, and Swift starts with new, empty caches and without your settings, so it gets
Sparkle again each time. `build/release` appears only when everything is done. The build stops, and removes any earlier `build/release`, if:

- `VERSION` or `BUILD` is not higher than in every release so far, that is, in every `v*` tag on `origin`;
- `origin` cannot be reached, or does not answer within a minute;
- there are changed or new files that are not committed, or files whose changes Git was told to ignore;
- `update.env` has no public update key, because a release without updates could never be repaired;
- `release-certificate.env` names no certificate, or the keychain does not have exactly that one. It never falls back to an ad-hoc
  signature, and ignores `SIGN_IDENTITY`.

With `CERTIFICATE_BACKUP=<backup>`, `RELEASE_KEYCHAIN` must name a new file. The build then asks for the password only when the app is complete,
checks that nothing in it changed while you typed, signs it, and deletes the keychain. The release command uses this.

Otherwise the keychain is locked at the end, also if the build fails after it found the certificate. If a later step needs it too, set
`KEEP_UNLOCKED=1`. A finished build then leaves it open, and that step must run `security lock-keychain <keychain>` at its end, also
when it fails.

If macOS asks for the password of the keychain, it has locked. Cancel, and restore it again.

All programs run with the hardened runtime. Only Proofly and `llama-server` may load libraries from other developers
(`com.apple.security.cs.disable-library-validation`), because a self-signed certificate has no Apple team that would link them to
their own libraries: Proofly needs Sparkle, `llama-server` needs those of llama.cpp. Each loads only the libraries that were signed
with it. Do not sign a library again without the program that loads it, or the program does not start.

### The disk image

```sh
mkdir <folder>
./scripts/make-disk-image.sh build/release/Proofly.app <folder>/Proofly.dmg
```

It has only Proofly and a shortcut to Applications. People download this file, and updates use the same one. The script needs no key and
asks nothing. It refuses a link, a test build, and an app that differs from `release-certificate.env`, `update.env` or `version.env`. It opens the
new file once and checks the app inside in the same way. Only then does the file get its final name, which must end in `.dmg`.

The file itself gets no certificate: macOS would not trust ours there, and Sparkle does not use it. Sparkle needs its own signature of
the finished file, which comes with the feed. So do not change the file afterwards.

### The update feed

This signs the disk image and writes `appcast.xml` next to it. The folder must have nothing else in it:

```sh
./scripts/make-feed.sh <folder> https://github.com/ayudovin/proofly/releases/download/v<version> \
    /Volumes/Keys/proofly-update-key/proofly-update-key.backup
```

The script first opens the disk image and checks the app inside as above, also its bundle ID. Then it gets Sparkle's tools and compares their
checksum. Only when all of that is ready does it ask for the password of the update key.

For the release that [changes the update key](#change-the-update-key) it needs `--change-update-key` and the backup of the old key, and
`update.env` must name both.
It then checks the finished feed with the old public key.

Installed copies refuse an update file that was changed after this, and a feed with any change before its signature block at the end.
Text after that block is ignored. To change the feed, make it again. They also refuse a feed without Proofly's bundle ID, and never
fall back to a weaker check, so a lost update key cannot be replaced through an update. The feed gives the oldest macOS that the app
runs on, so older Macs are not offered the update.

An older feed that was signed for an earlier release stays valid. If someone serves it again, installed copies say "You're up to date!"
and do not learn about the newer version. They never go back to an older version.

### Try an update

`./scripts/update-test.sh <model.gguf>` builds two versions with throwaway keys and a made-up bundle ID, and updates one to the other from
a server on this Mac. It checks the warning on the disk image, consent, focus, changed files, a paused download, a change of the update key
and an update while the model is loaded.
`IDLE_SECONDS=120` makes it wait until nobody uses the Mac, because its windows take the focus. `WORK=<new folder>` keeps the two versions,
and `PARTS="refuse paused"` then runs only some of the parts again.

To rehearse with the real keys, build versions A and B with `./build.sh --release --test-feed <address>`, so that A looks there for B, and make the
disk image and the feed with `make-disk-image.sh` and `make-feed.sh`, both with `--test-feed <address>`. Do not publish these builds: they
never look at the public feed. They are marked as test
builds, and both scripts refuse them without `--test-feed`.

### Keychain settings of this Mac

The scripts never change the default keychain, the keychain search list or the trust settings. On macOS 15 and 26, `codesign` finds
a certificate only if its keychain is in a search list. The scripts therefore write a list with only that keychain into a temporary
home folder, and use this folder for the calls that need it. They stop if macOS does not use it, or if the real settings change meanwhile.

### What stays exposed

The scripts never print the private keys or the password, pass them as arguments, or write them unencrypted to disk. What remains:

- While a script runs, they are in the memory of its shell and of `openssl`, `swift` or `security`. Programs with administrator rights could read them there.
- While restoring, the certificate's key is for a moment in a temporary file with older encryption (3DES), because macOS does not
  import AES there. Its password is random, used once and never saved.
- While the keychain is unlocked, programs running as you can ask `codesign` to sign with the certificate. During a release that is only
  while the app is signed.
- Users have to trust the owner's Mac. There is no public record of the build.
