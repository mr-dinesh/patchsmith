# PatchSmith

Keeps Windows 10 and 11 up to date from one window: Windows Update, Microsoft Office, Defender, browsers and apps (via winget). It checks first and installs only when you say so. It never restarts the PC by itself.

![PatchSmith icon](assets/patchsmith-c.png)

## Use it

Download `PatchSmith-Setup-<version>.exe` from the [Releases](../../releases) page and run it. Open **PatchSmith** from the Start menu, press **Check only**, read the list, then press **Install updates**.

The installer is not signed yet, so Windows SmartScreen shows a warning. Compare the file with `SHA256SUMS.txt` from the same release if you want to be sure you have the right file.

## What is in this repo

| Path | What it is |
|---|---|
| `src/PatchSmith.ps1` | The engine. A list of independent steps (system, Defender, Office, Windows Update, browsers, apps) run by one runner. `-Install` applies; the default only reports. |
| `src/PatchSmith-GUI.ps1` | A small Windows Forms window that runs the engine and shows its log live. |
| `PatchSmith.iss` | [Inno Setup](https://jrsoftware.org/isinfo.php) script that builds the installer. |
| `assets/make_icon.py` | Draws the icon with Pillow. |

Build the installer on Windows with `ISCC.exe PatchSmith.iss`. The output goes to `Output\`.

## Security design

Installing runs the engine with administrator rights, so it is careful about what it trusts:

- It refuses to install if the script or its folder can be changed by ordinary users. Use the setup program, which puts it in Program Files.
- While elevated it starts only programs from fixed system folders, and only when they carry a valid signature from the expected publisher (Microsoft, Brave, Google). Per-user updater folders are never used.
- Logs and reports go to `C:\ProgramData\PatchSmith`. The installer creates that folder, and the elevated run checks that an administrator owns it and that it is not a link.
- Run ids are validated and carry a random suffix. Existing logs are never overwritten.
- `winget` is used only from the places Windows installs it.

Things that remain your call: app updates use `--include-unknown` and accept package licences for you, and the scripts run with `-ExecutionPolicy Bypass` because they are not signed yet. A timeout (default 45 minutes) stops a stuck app update, which can leave that one app half-installed.

Found a security problem? Open an issue, or contact the maintainer through their GitHub profile.

## Tested

Windows 10 22H2 and Windows 11 24H2, in virtual machines. The Windows Update install path has not been run against real pending updates yet.

## Code signing

See [CODE_SIGNING_POLICY.md](CODE_SIGNING_POLICY.md). Releases are built by GitHub Actions from this repository.

## Privacy

PatchSmith collects no personal data and sends nothing to the maintainer. Details: [mrdee.in/privacy](https://mrdee.in/privacy/).

## Licence

MIT. See `LICENSE`. The engine was written from scratch; it is not derived from other patching scripts.
