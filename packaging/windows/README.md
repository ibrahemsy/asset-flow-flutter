# Windows installer

The CI pipeline produces both:

- `AssetFlow-Setup.exe`: standard Windows x64 installer built with Inno Setup.
- `asset-flow-windows-x64.zip`: portable distribution for advanced/manual use.

The installer registers Asset Flow in Windows Apps & Features and creates Start Menu shortcuts. A desktop shortcut can be selected during setup.

## Data safety

The installer writes application binaries under Program Files. It does not install, reset, or delete the user's local database. The application database, attachments, encryption keys, and backups remain in the user's Windows application-data locations. The Inno Setup script intentionally contains no `UninstallDelete` directive and no custom uninstall cleanup.

Uninstalling the application removes its installed binaries and Windows shortcuts only. It does not remove local user data. Users should use the application's own backup/export tools before moving to another PC or manually removing local data.

Upgrades use the same stable Inno Setup AppId and installation directory. They replace application binaries while leaving user data outside the installation directory untouched.
