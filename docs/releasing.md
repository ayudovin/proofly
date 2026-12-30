# Releasing

macOS ties the permission to read text in other apps to an app's signature. Every release is therefore signed with the same
self-signed certificate, so an update keeps the permission. Apple has not checked this certificate, and macOS lists it as not trusted.
That is expected: do not add it to the trusted certificates.

A release is built on the owner's Mac with one command, and published on GitHub by hand: see [Make a release](#make-a-release).

What this page says about how installed copies protect themselves was tested on a real Mac only with macOS 27.3.1.

## Create the keys, once

Keep both key backups off this Mac, for example on a USB drive called `Keys` that is connected only for a release:

```sh
./scripts/release-keys.sh create-certificate /Volumes/Keys/proofly-certificate
./scripts/release-keys.sh create-update-key /Volumes/Keys/proofly-update-key
```

Before that, quit Orca and all bots, as in steps 1 and 2 of [Make a release](#make-a-release).

The first makes the signing certificate, the second the key that signs updates (Sparkle). Each asks for a new password; use a
different one for each. Each new folder gets:

- a backup, `proofly-certificate.backup` or `proofly-update-key.backup`: the private key, encrypted with that password (AES-256,
  PBKDF2 with 600,000 rounds). It is encrypted but not authenticated: nothing in the file proves that nobody changed it.
- `public.txt`: the certificate's fingerprint or the public update key. These are not secret.

Then:

1. Copy both backups to a second drive and keep it in another place. Keep the passwords somewhere else, in a password
   manager. **There is no other copy.**
2. Put the fingerprint into `release-certificate.env` as `CERTIFICATE_SHA1=…`, and into the check under "Download" in the README, where people
   compare their copy with it. Commit both. A release is signed only with this certificate, and does not start if the two differ.
3. Test both backups by restoring them, as below, and compare the output with `public.txt`.

The certificate lasts about 20 years. Signed apps keep working after that, but new releases need a new certificate, which costs
every user one new permission grant.

## Make a release

Before the day of the release, raise `VERSION` and `BUILD` in `version.env`, merge that into `main`, and wait until CI has passed there.
In the settings of the repository on GitHub, **Immutable releases** must be on. The command does not start without it.

The first release also needs the install steps in the README: before the release, go through [First launch test](first-launch-test.md) and add
the screenshots. After it, replace "There is no ready-made download yet" with the link.

This uses your normal macOS account. That is the weaker option: every program that ran in this account before could have changed something
in it. A separate macOS account that is used only for releases, and in which no bot ever ran, is stronger. The steps are the same there.

Do them in this order:

1. **Quit Orca and all bots**, also Claude and command line agents such as `claude`, in every Terminal window.
2. **Check that nothing of them is still running.** Open a new window of Terminal, not of Orca, and paste:

   ```sh
   ps -axwwo pid=,comm= | grep -iE 'orca|claude|codex|gemini|opencode|openclaw|aider|copilot|cursor-agent|cursor\.app|windsurf|goose' |
       grep -vE '/Proofly\.app/Contents/(MacOS/Proofly|Helpers/llama-server)$' || echo "Nothing found"
   ```

   A clean result is only the line `Nothing found`. Anything else is a program that still runs: quit it, or stop it with `kill` and the
   number in front of it, and check again. Proofly itself may keep running.
3. **Only now connect the drive** with the key backups.
4. **Download `main` into a new folder,** and do not use an existing one. Do not open the folder in Finder or an editor, which can add files to it:

   ```sh
   git clone https://github.com/ayudovin/proofly ~/proofly-release
   cd ~/proofly-release
   git rev-parse HEAD
   ```
5. **Compare the commit** from the last line with the newest one on <https://github.com/ayudovin/proofly/commits/main>, in the browser.
   All of it must be the same. The button next to the commit copies the whole number.
6. **Run the command:**

   ```sh
   ./scripts/release.sh /Volumes/Keys/proofly-certificate/proofly-certificate.backup /Volumes/Keys/proofly-update-key/proofly-update-key.backup
   ```

   It checks, builds for a few minutes, and asks for the password of the certificate. A little later it asks for the one of the update key.
   You can type a mistyped password again.
7. **Eject and remove the drive** as soon as the command says that both passwords have been used.
8. **Note down the checksum of the disk image** from the summary, on paper or on your phone. Then type the version, for example `v0.4`, to upload
   everything as a draft. Anything else stops here and keeps the files in `~/proofly-release-files`, so that you can try the disk image first.
   To go on later, quit all bots again, then:

   ```sh
   cd ~/proofly-release
   ./scripts/release.sh --continue
   ```

   This needs no password and no drive. **Compare the checksum it shows with your note** before you type the version.
9. **Publish the draft** on <https://github.com/ayudovin/proofly/releases>. Just before that, compare the checksum that GitHub shows next to
   `Proofly.dmg` with your note once more: until it is published, any program with your GitHub login can change a draft.
   Only publishing makes the update public. Then check that <https://github.com/ayudovin/proofly/releases/latest/download/appcast.xml> has the new version.

The command writes this into the release notes: "Proofly was tested only on macOS 27.3.1. It can be opened on macOS 15 or later, but may not work
correctly there." Keep that sentence.

A published release cannot be changed, not even by you. **A mistake in it needs a new version** with a higher `VERSION` and `BUILD`.
Delete `~/proofly-release` and `~/proofly-release-files` when you are done.

### What the command does

It needs the command line tool [gh](https://cli.github.com), logged in as the owner. It stops at the first failure:

1. It checks that no bot runs, that every file of the folder is the same as in the commit, also hidden and ignored ones, that this commit is
   `main` on GitHub and CI has passed for it, that the version and build number are higher than in every release, that GitHub has no tag,
   draft or release of this version, and that immutable releases are on. The README must have the fingerprint of the release certificate.
2. It builds from a copy of the commit in a temporary folder with `./build.sh --release`. Only when the app is complete does this ask for
   the password of the certificate. It signs, and locks and deletes the keychain with the certificate right after the last signature.
3. It makes the disk image and gets Sparkle's tools. Then it asks for the password of the update key and makes the signed feed. The two keys are never open at the same time.
4. It checks the finished files against the commit: signatures, designated requirement, entitlements, version, build number and addresses.
5. It shows the summary. After your confirmation it repeats the checks from step 1, adds the tag, uploads the files to a draft, downloads them again
   and compares them. It never publishes.

If the upload fails, nothing is public. `--continue` tries again with the same files: it accepts a tag and a draft of this version only if
they are for the same commit and the same files, and adds what is missing. It never replaces anything else. If the draft cannot be used any more, delete it on GitHub.
Do not change the text of the draft before the upload is complete, because the command recognizes its own draft by it.

The keychain is also deleted after an error, after Ctrl-C and when the Terminal is closed. After `kill -9`, a second small program does that.
If that was killed too, the keychain locks itself after 10 minutes without use, and the next run deletes it.

**These checks find mistakes. They do not stop an attack.** A changed script can leave out its own checks, and an unknown program can go
unnoticed or hide. That is why you quit everything first, download again, and compare the commit yourself before you run anything from it.
For the same reason `--continue` does not rely on the checksums it saved: it checks the signatures again with the certificate and the update key
in the commit, and you compare with your note.

### Try it without the real keys

`./scripts/release.sh --dry-run` makes everything with throwaway keys, in `<folder>-dry-run-files`. It never uploads, and it asks nothing. It says where a real release would
stop and goes on, so it also works while bots run and in a folder with changes. It builds the last commit. No other copy accepts its files.

## Restore the keys

The release command does this by itself. By hand, for example to test a backup:

```sh
./scripts/release-keys.sh restore /Volumes/Keys/proofly-certificate/proofly-certificate.backup ~/proofly-release.keychain-db
```

This puts the certificate into a keychain file of its own. Compare the fingerprint it prints with `release-certificate.env`.
The keychain has a random password that is never shown. It locks after each release, after 10 minutes without use, or when the Mac sleeps.
Then nothing can open it: delete the file and restore it again, right before the next release. The key in it cannot be exported.
**While it is unlocked, the file is as sensitive as the backup with its password.** Delete it right after the release. Also delete it
if a script was killed by force (`kill -9`) or the Mac crashed, because then it may still be unlocked.

`release-keys.sh update-key <update key backup>` writes the update key to a pipe, for `make-feed.sh`. It
refuses to show it in a terminal.

Neither needs the backup of the other key. If the script is ever lost, this opens a backup and shows the private key:
`openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -md sha256 -in <backup>`

## Build without the release command

The release command runs these scripts. They can also be run one by one, for example to rehearse an update.

### The app

```sh
RELEASE_KEYCHAIN=~/proofly-release.keychain-db ./build.sh --release
```

The public update key is committed in `update.env`, and a release uses no other. Copy it there from the `public.txt` of that key,
once. Never put the private one there: it would be readable in every copy of the app.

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

Installed copies refuse an update file that was changed after this, and a feed with any change before its signature block at the end.
Text after that block is ignored. To change the feed, make it again. They also refuse a feed without Proofly's bundle ID, and never
fall back to a weaker check, so a lost update key cannot be replaced through an update. The feed gives the oldest macOS that the app
runs on, so older Macs are not offered the update.

An older feed that was signed for an earlier release stays valid. If someone serves it again, installed copies say "You're up to date!"
and do not learn about the newer version. They never go back to an older version.

## Try an update

`./scripts/update-test.sh <model.gguf>` builds two versions with throwaway keys and a made-up bundle ID, and updates one to the other from
a server on this Mac. It checks the warning on the disk image, consent, focus, changed files, a paused download and an update while the model is loaded.
`IDLE_SECONDS=120` makes it wait until nobody uses the Mac, because its windows take the focus. `WORK=<new folder>` keeps the two versions,
and `PARTS="refuse paused"` then runs only some of the parts again.

To rehearse with the real keys, build versions A and B with `./build.sh --release --test-feed <address>`, so that A looks there for B, and make the
disk image and the feed with `make-disk-image.sh` and `make-feed.sh`, both with `--test-feed <address>`. Do not publish these builds: they never look at the public feed. They are marked as test
builds, and both scripts refuse them without `--test-feed`.

## If a key is stolen or lost

A new key comes from the same commands, with a new folder. The other key can stay.

**Update key stolen.** Whoever can also serve an update feed, for example through the GitHub account, can install any program on the
Macs of users. Secure the GitHub account first. Then publish an update that is signed with the old key and contains a new public key.
Be quick: a Mac that installs the thief's update first cannot be repaired by yours.

**Certificate stolen.** The thief can build an app that macOS takes for Proofly, but cannot send it out as an update. A self-signed
certificate cannot be revoked, so macOS keeps accepting that app. Move to a new certificate with an update. Users then remove the old
Proofly from the permission list and allow the new one. Macs that keep the old entry stay exposed.

**Both stolen.** An update cannot repair this.

1. Stop releases and take down the downloads.
2. Warn users through a channel that does not depend on the update key.
3. Users stop updating, remove Proofly from the permission list and delete it.
4. Make new keys and publish a new build. Users download it by hand and allow it again.

**Update key lost.** Installed copies cannot update any more. Users download the next version by hand.

**Certificate lost.** An update with a new certificate works, but users must allow Proofly again.

## Keychain settings of this Mac

The scripts never change the default keychain, the keychain search list or the trust settings. On macOS 15 and 26, `codesign` finds
a certificate only if its keychain is in a search list. The scripts therefore write a list with only that keychain into a temporary
home folder, and use this folder for the calls that need it. They stop if macOS does not use it, or if the real settings change meanwhile.

## What stays exposed

The scripts never print the private keys or the password, pass them as arguments, or write them unencrypted to disk. What remains:

- While a script runs, they are in the memory of its shell and of `openssl`, `swift` or `security`. Programs with administrator rights could read them there.
- While restoring, the certificate's key is for a moment in a temporary file with older encryption (3DES), because macOS does not
  import AES there. Its password is random, used once and never saved.
- While the keychain is unlocked, programs running as you can ask `codesign` to sign with the certificate. During a release that is only while the app is signed.
- Users have to trust the owner's Mac. There is no public record of the build.
