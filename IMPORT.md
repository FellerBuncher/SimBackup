# SimBackup – import

Pure PowerShell 5.1, nothing to install.

1. Copy the folder anywhere, e.g. `F:\@Claude\Game-PC\SimBackup`.
2. Unblock the scripts once (files copied from another PC may be blocked):
   ```powershell
   Get-ChildItem F:\@Claude\Game-PC\SimBackup -Recurse -File | Unblock-File
   ```
3. Double-click `SimBackup.cmd` → GUI. Click **Create desktop shortcut** in the sidebar to get the icon again
   (the old shortcut points to the old location).
4. Review `extra-paths.txt` – any plain absolute paths in it (e.g. `D:\...`) must exist on the new PC.

The GUI's remembered choices (`%APPDATA%\SimBackup\gui.json`) are per account and are **not** carried over; set the
backup folder again on first run.

## Moving your sim settings to the new PC

That's what the tool is for:

1. On the **old** PC: `2 - Backup.cmd` (or Back up page) → `Backups\SimBackup_<PC>_<date>.zip`.
2. Copy that zip to the new PC (each zip also contains the tool in `_tool\`).
3. On the **new** PC, after installing DCS and the peripheral software: `3 - Restore.cmd`, pick the zip, check the plan,
   confirm.
4. Then `4 - Fix DCS device IDs.cmd` to re-map controller bindings to the new PC's device IDs.

See `README.md` → "Reinstall checklist" for the full order.
