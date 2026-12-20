# Onkey

A little desktop pet that wanders around your screen going "oooo". Just for fun :)

The Onkey isn't my idea: he comes from the Instagram creator **Nobey One**. I just thought
it would be fun to have him wandering around my desktop, so I made this.

![Onkey walking](Assets/Preview.gif)

## Mac

Download `Onkey-Mac.dmg` from [Releases](https://github.com/nolpearce/onkey/releases), open it and drag Onkey into the Applications folder in the window that appears. It runs on Apple Silicon and Intel Macs with macOS 13 or later.
The first time you open him, macOS will say it can't check the app: click **Done**, then go to **System Settings → Privacy & Security** and click **Open Anyway**.

To build it yourself instead, install the Xcode Command Line Tools (`xcode-select --install`) and run:

```bash
./Mac/build.sh
```

This builds `Onkey.app`, installs it in `/Applications` and launches it. Click the Onkey head in the menu bar and a hand-drawn jungle panel drops down, with **Pause**, **Dance** and **Drag him** switches along the top and five tabs:

- **Moves**: how many Onkeys, where he roams, how often he walks to your mouse, walking speed, lively moves (he hauls himself along hand over hand, climbs when he heads up and leans into where he's going), floppy arms that dangle and swing when you carry him, and (on Windows) whether he stands on the taskbar while it shows or walks over it. When the taskbar auto-hides or a full-screen app hides it, he uses the bottom of the screen
- **Sound**: on/off, how often, volume, play now. His mouth opens while he makes the sound
- **Look**: size, see-through, in front of windows or on the desktop, staying over full-screen apps, eyes that watch your cursor, blinking, sketchy arms whose lines wiggle like a drawing
- **Performance**: frame rate (15, 30 or 60 a second) and drawing quality (low, medium or high), for slower computers or a smoother Onkey
- **Updates**: finds a newer release here on GitHub, then downloads it and restarts Onkey with your settings kept. He also checks on his own every few hours (you can turn that off). Open at login

Dancing bops every Onkey (squashes him down 15%) on the beat of whatever's playing. Right-click the head for a short menu.

If Onkey crashes, **Send crash report** at the bottom of the panel opens a new issue here with his version, what went wrong and the end of his log, for you to check before sending. He keeps that log in `~/Library/Logs/Onkey` on a Mac and `%APPDATA%\Onkey` on Windows.

More detail is in [Mac/README.txt](Mac/README.txt).

## Windows

Download `Onkey-Windows-Setup.exe` from [Releases](https://github.com/nolpearce/onkey/releases) and open it. Windows may say it protected your PC because Onkey isn't from a known publisher: click **More info**, then **Run anyway**. The installer needs no administrator password; it adds Onkey to the Start menu (and the desktop, if you like), and you can remove him again from **Settings → Apps**. Then click Onkey's icon beside the clock for the same settings panel as the Mac version. To run it from this repo instead, run `Windows\build.cmd` and start `Windows\Onkey.exe`. See [Windows/README.txt](Windows/README.txt).

## Layout

```
Assets/      Onkey.png (the sprite both versions draw from), AppIcon.png (the Mac app icon), Sounds/, Preview.gif
Assets/Installer/  the jungle pictures for the Mac icon, DMG window and Windows installer (make-art.py)
Mac/         Sources/*.swift, build.sh (builds and installs Onkey.app), Onkey.entitlements, make-dmg.sh, README.txt
Windows/     Source/*.cs, build.cmd (builds Onkey.exe), Onkey.manifest, installer.iss, Onkey.ico, README.txt
package.sh   builds the Mac release downloads into dist/
.github/     windows-release.yml builds and attaches the Windows downloads
```

The two versions mirror each other file for file where they can (for example
`Mac/Sources/BeatTracker.swift` and `Windows/Source/BeatTracker.cs`), so a change to one
usually wants the same change in the other.

## Releasing

Versions always have three parts, `MAJOR.MINOR.PATCH`: write `4.5.0`, never `4.5`, in the
files below, the tag (`v4.5.0`) and the release title (`Onkey 4.5.0: ...`).

Bump the version in `Mac/build.sh` (`CFBundleShortVersionString`, and `CFBundleVersion`),
`Windows/Source/Program.cs` (`Version`) and both README.txt files, run `./package.sh`, then
publish a GitHub release tagged `vX.Y.Z` with `Onkey-Mac.dmg` and `Onkey-Mac.zip` attached.
Publishing it starts the Windows release workflow, which builds `Onkey.exe` and attaches
`Onkey-Windows-Setup.exe` and `Onkey-Windows.zip`. The DMG and the setup are what people
download; the zips are what the in-app updater downloads, so their names must stay exactly
as they are. Running Onkeys compare their version with the latest release's tag
and offer the update from the menu.

## What Onkey does on your computer

Security tools look for programs that hide, start on their own or listen to audio, and
Onkey does a little of each for harmless reasons, so here is all of it:

- **Listens to the sound that's playing** (only while **Dance** is on) to find the beat. It is
  only used in memory; nothing is recorded, saved or sent anywhere.
- **Runs without a Dock or taskbar button**: he lives in the menu bar or beside the clock.
- **Opens at login** only if you turn on **Open at login** (a macOS login item, or the
  `Onkey` value in `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` on Windows).
- **Checks for updates** by asking `api.github.com` for this repo's latest release, then
  downloads the zip from GitHub, checks its SHA-256 checksum and swaps it in. That is the
  only network traffic, and you can turn the automatic check off in the Updates tab.
- **Keeps a log** in `~/Library/Logs/Onkey` or `%APPDATA%\Onkey`. **Send crash report**
  opens a GitHub issue in your browser for you to read before you send it.

## Code signing

Unsigned apps get the "Windows protected your PC" screen, can be blocked outright by
Windows 11 Smart App Control, and on a Mac need **Open Anyway** once. The builds are ready to
sign; they just need the certificates:

- **Windows** ([Azure Artifact Signing](https://learn.microsoft.com/azure/artifact-signing/quickstart)):
  make a signing account and a Public Trust certificate profile, and an app registration
  with the "Artifact Signing Certificate Profile Signer" role on it. Then in the repo's
  **Settings → Secrets and variables → Actions** add the variables `AZURE_SIGNING_ENDPOINT`
  (for example `https://eus.codesigning.azure.net/`), `AZURE_SIGNING_ACCOUNT` and
  `AZURE_SIGNING_PROFILE`, and the secrets `AZURE_TENANT_ID`, `AZURE_CLIENT_ID` and
  `AZURE_CLIENT_SECRET`. The Windows release workflow then signs `Onkey.exe` and the setup.
- **Mac** ([Apple Developer Program](https://developer.apple.com/programs/)): make a
  **Developer ID Application** certificate in Xcode, save notarization credentials once with
  `xcrun notarytool store-credentials onkey`, then package with
  `ONKEY_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" ONKEY_NOTARY_PROFILE=onkey ./package.sh`.
  The app is signed with the hardened runtime ([Mac/Onkey.entitlements](Mac/Onkey.entitlements)),
  notarized and stapled, and so is the DMG.
