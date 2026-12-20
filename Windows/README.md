Nook for Windows x64 · Beta 3

INSTALL
  Run Nook-Setup-x64.exe and choose Finish. It installs for your account (no admin), adds Nook to Start and opens it.
  Or paste this into PowerShell:   irm https://raw.githubusercontent.com/SrihariPHS/menu-nook/beta-3/Windows/install.ps1 | iex
  Or extract the whole Nook-Windows.zip and open Nook.exe. Python and Qt are included.
  The build is unsigned, so Windows may show a publisher warning: choose More info, then Run anyway.

USE IT
  Nook is the small island at the top of your screen. Click it, or press Ctrl+Alt+Space from anywhere, and type:
    25m tea              a timer, shown on the island while it runs (also 1h30, 90s, at 3:30pm, "in 20m")
    17*23                a sum; Enter copies the answer (also 2^10, 20% of 80)
    vs code              an app from Start, found from a few letters, initials or a slip of a key
    call the bank        a sentence becomes a to-do; "note gate 12" keeps a note
    example.com          opens the site; "search train times" searches the web
  Up and Down choose, Enter does it, Delete removes, Ctrl+Z puts it back, Esc goes back and then folds.
  Clicking anywhere else folds it too. What you pick for some letters comes first next time.

TOOLS
  Plan: to-dos and notes. Clipboard: the last 20 things you copied, only once you turn it on, only until Nook quits,
  and never what a password manager marks as private. Tray: drop files on the island to keep them at hand, then drag
  them out again. Stay awake: no sleep until you turn it off (the screen can still turn off). Flick: if Flick for
  Windows is installed, "flick open my downloads" puts the words in Flick's box for you to review; it never sends them.

GOOD TO KNOW
  It opens when you sign in; turn that off from its tray icon (right-click). It steps aside for full-screen games and
  films. It saves to %APPDATA%\Nook\state.json. It does nothing while you aren't using it: no polling.
  This is a smaller Nook than the Mac's: no iCloud, Reminders, Calendar, music or the other Mac tools.
  Qt for Python is dynamically linked; its licence files are included and its sources are at
  https://download.qt.io/official_releases/QtForPython/ .
