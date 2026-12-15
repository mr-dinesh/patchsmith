PatchSmith 2.0.2 - keeps Windows 10 and 11 up to date
=====================================================
Free software, MIT licence (see LICENSE.txt).

WHAT IT DOES
  Open PatchSmith from the Start menu or the desktop icon, then choose:

  Check only        Looks, and changes nothing. Shows the Windows version, the
                    last update, Defender, Office, your browsers, and any
                    Windows or app updates that are waiting.
  Install updates   Installs what the check found. Windows asks for your
                    permission once. PatchSmith never restarts the PC; if a
                    restart is needed it tells you at the end.

  Left out unless you tick the box: driver updates, feature upgrades
  (for example Windows 10 to 11) and optional "preview" updates.

BEFORE YOU INSTALL
  Close your browsers, mail and password manager. An app that is open
  often cannot be updated.
  Some apps remove themselves and reinstall as part of an update.
  App updates use "--include-unknown", so apps whose current version Windows
  cannot read are updated too, and licence prompts are accepted for you.

SECURITY
  PatchSmith refuses to install if its own files can be changed by ordinary
  users, so only install it with the setup program.
  While it has administrator rights it only starts programs from fixed system
  folders, and only if they are signed by the expected company.

COMMAND LINE (optional)
  powershell -ExecutionPolicy Bypass -File "C:\Program Files\PatchSmith\PatchSmith.ps1"
  Add -Install to install. Run Get-Help on the script for all options.

REPORTS
  C:\ProgramData\PatchSmith - one report and one log for every run.
  Uninstalling PatchSmith keeps them.

WINDOWS 10
  Microsoft only sends Windows 10 security fixes to PCs enrolled in
  Extended Security Updates (ESU).
