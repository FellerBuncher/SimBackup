# SimBackup

Backs up and restores DCS World and sim-peripheral settings, so a fresh Windows/DCS install is up and running fast. It still works when the new install is on another drive, in another folder, or on another PC.
It needs only Windows PowerShell 5.1, which every Windows 10/11 install has.

## Download

Get `SimBackup-<version>.zip` from the repository's **Releases** page. Before extracting it, right-click the zip, choose **Properties** and tick **Unblock**. Then extract it anywhere.
When updating an older copy, keep your own `extra-paths.txt` and `Backups\` folder. Changes per version are listed in `CHANGELOG.md`.

## Use

Double-click **`SimBackup.cmd`** to open the window. It has three pages: Back up, Restore and Fix device IDs. Each page has a Preview button that shows exactly what will happen without changing anything. The output of every run streams into the log at the bottom. Your choices (backup folder, options, last zip) are remembered in `%APPDATA%\SimBackup\gui.json`.
To get a desktop icon with the logo, click **Create desktop shortcut** in the sidebar. It creates a normal Windows shortcut that runs the PowerShell GUI, with no exe involved. If you move the SimBackup folder, click it again.

The same tasks are also available as plain scripts:

| File | What it does |
|---|---|
| `1 - Scan (preview).cmd` | Shows what would be backed up. Changes nothing. |
| `2 - Backup.cmd` | Writes `Backups\SimBackup_<PC>_<date>.zip`. |
| `3 - Restore.cmd` | Asks which zip to use, shows the plan, asks before changing anything, then restores. |
| `4 - Fix DCS device IDs.cmd` | Re-maps DCS controller bindings to this PC's device IDs. |

Every zip also contains a copy of the tool in `_tool\`, so the zip is all you need on a new PC.
Keep the zips off the system drive (NAS, USB, cloud), for example: `"2 - Backup.cmd" -Destination D:\SimBackups -KeepLast 5`.

## Reinstall checklist

1. Install DCS (any drive or folder), plus MOZA Cockpit, VPforce Configurator/TelemFFB, VPC Software, TrackIR, Thrustmaster drivers/TARGET and Stream Deck.
2. Plug in all controllers. Start DCS once to the main menu, then quit. This writes the new device IDs to `dcs.log`.
3. Run `3 - Restore.cmd` and pick your zip. Running apps (DCS, Stream Deck, TrackIR, ...) are listed and closed after you confirm.
4. If you skipped step 2, do it now, then run `4 - Fix DCS device IDs.cmd`.

## What is backed up

- **DCS**: every `Saved Games\DCS*` folder:
  - `Config`: options.lua, all Input bindings, MonitorSetup, autoexec.cfg, View
  - `Scripts`: Export.lua, Hooks, DCS-BIOS, TelemFFB/SimShaker exports
  - Kneeboard, Missions, Liveries and Mods
  - The DCS install's `Config\MonitorSetup` (restored without overwriting stock files).
- **MOZA, VPforce, TelemFFB, Virpil, TrackIR, Thrustmaster, Stream Deck**: vendor folders are found automatically in AppData (Roaming/Local/LocalLow), Documents, Public Documents, ProgramData and Saved Games. Their `HKCU\Software` registry keys are included too. From their Program Files folders, only config files are taken (json/xml/ini/cfg/lua/presets/profiles).
- **Extras** (only if present): Tacview, OpenKneeboard, SRS, DCS-BIOS, Helios, Joystick Gremlin, VoiceAttack/VAICOM, OpenXR Toolkit, Quad-Views, SimShaker, DCSMonitorTool, DCSNavLink.
- **WindowsCalibration**: Windows joystick calibration and DirectInput registry. It is backed up, but only restored with `-RestoreWindowsCalibration`.
- **Custom**: anything you list in `extra-paths.txt`. Use it for the folder where you keep exported VPC/Rhino/MOZA profiles, and for any files you modified inside the DCS install folder.

Not backed up:
- Logs, shader caches, app caches and installers.
- `network.vault` (your DCS auto-login token).
- Tracks and Screenshots, unless you pass `-IncludeTracks` / `-IncludeScreenshots`.
- Liveries and Mods, if you pass `-Lean`.

## What restore does for a different drive or folder

- Every root folder of the old PC is mapped to its counterpart on this PC: Saved Games, AppData, Documents, ProgramData, DCS install and user profile. Absolute paths inside restored text files and registry exports are rewritten to match, in `C:\x`, `C:\\x` and `C:/x` forms.
- If the new DCS uses a different Saved Games folder (for example `DCS.openbeta` becomes `DCS`), the newest DCS folder from the backup is restored under the new name.
- DCS names binding files after a device ID (`Joystick - HOTAS Warthog {GUID}.diff.lua`), and that ID changes on a new Windows install or a different USB port. Restore matches devices by name, using the IDs DCS logged on this PC. As a fallback it uses the USB VID/PID recorded in the backup. Files are renamed and references in `modifiers.lua` are updated. The old Input folder is first copied to `Saved Games\DCS\_SimBackup\`.
- Before overwriting, any existing file is copied to `%LOCALAPPDATA%\SimBackup\PreRestore_<date>`.
- Config files from Program Files are only restored with `-IncludeProgramFiles`, preferably run as administrator. An older version's config could break a newer app.

## Options

The `.cmd` files call `SimBackup.ps1` with `-Mode Scan`, `Backup`, `Restore` or `FixGuids`, and pass on any extra options:

```
-Destination D:\SimBackups   where Backup writes the zip (default: Backups\ next to the tool)
-KeepLast 5               after a backup, keep only the 5 newest zips in that folder
-BackupFile X:\...zip     which zip Restore uses (otherwise it asks)
-Only DCS,StreamDeck      -Skip Extras            limit categories
-Lean                     leave out Liveries and Mods
-IncludeTracks            -IncludeScreenshots     also back up Tracks / Screenshots
-IncludeProgramFiles      also restore config files into Program Files
-RestoreWindowsCalibration  also restore Windows joystick calibration
-DryRun                   show the restore / device-ID plan only
-DcsInstallPath E:\DCS    when DCS is not found in the registry
-DcsSavedGamesName DCS    force the target Saved Games folder name
-SavedGamesPath X:\...    non-standard Saved Games location
-NoRegistry               skip registry keys
-NoZip                    write a folder instead of a zip
-Force                    no questions (also closes running sim apps without asking)
```

Categories: DCS, DCSInstall, MOZA, VPforce, TelemFFB, Virpil, TrackIR, Thrustmaster, StreamDeck, Extras, Custom, WindowsCalibration.

## Good to know

- Virpil, VPforce Rhino and MOZA bases store their active profile in the device itself, and a Windows reinstall doesn't touch it. Exported profile files only matter after a firmware reset, so keep them in a folder listed in `extra-paths.txt`.
- Run `1 - Scan (preview).cmd` on your sim PC once to check which vendor folders it finds. If something is missing, add its folder to `extra-paths.txt`.

## License

Free to use, but not to change: see [LICENSE](LICENSE). Parts made by others keep their own licences.
