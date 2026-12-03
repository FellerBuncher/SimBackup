# Changelog

## 1.0.0 - 2026-12-03

First release.

- Back up and restore DCS World settings: every `Saved Games\DCS*` folder and the install's `Config\MonitorSetup`.
- Covers MOZA, VPforce, TelemFFB, Virpil, TrackIR, Thrustmaster and Stream Deck settings, plus extras such as
  Tacview, OpenKneeboard, SRS, DCS-BIOS, DCSMonitorTool and DCSNavLink.
- Add your own files and folders in `extra-paths.txt`.
- Restore works onto another drive, folder or PC: paths inside config files and registry exports are rewritten.
- DCS controller bindings are re-mapped to the new PC's device IDs.
- Existing files are copied aside before a restore overwrites them.
- Windows GUI (`SimBackup.cmd`) with a Preview button on every page, plus four one-click `.cmd` scripts.
- Needs only Windows PowerShell 5.1.
