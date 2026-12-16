# Windows installer

The CI pipeline produces both:

- `AssetFlow-Setup.exe`: standard Windows x64 installer built with Inno Setup.
- `asset-flow-windows-x64.zip`: portable distribution for advanced/manual use.

The installer registers Asset Flow in Windows Apps & Features and creates Start Menu shortcuts. A desktop shortcut can be selected during setup.

## Data choice during setup

Every interactive install or upgrade displays an Arabic data-choice page:

- **Keep existing data (default):** updates application binaries only. The existing SQLite database, attachments, encryption keys, accounts, and settings are preserved.
- **Delete old data and start fresh:** after an explicit confirmation, the installer launches the app once with a reset flag. On that launch the app clears its own local support data and its two SQLite encryption keys before creating a new empty database and showing first-admin setup.

Keeping data is selected by default. Choosing deletion is destructive and cannot be undone. The reset flag is only passed for that install launch; normal subsequent launches never reset data again.

Uninstalling the application removes its installed binaries and Windows shortcuts only. It does not remove local user data. The installer does not delete files outside Asset Flow's own application-data location.

Upgrades use the same stable Inno Setup AppId and installation directory. They replace application binaries while leaving user data outside the installation directory untouched when the keep-data option is selected.
