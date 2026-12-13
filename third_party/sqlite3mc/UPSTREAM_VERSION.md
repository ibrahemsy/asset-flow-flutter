# SQLite3MC native dependency version

The Windows build uses `package:sqlite3` **3.9.3** with the `source: sqlite3mc` build-hook option.

The `sqlite3` package changelog records SQLite3 Multiple Ciphers **2.7.0** as the native cipher update in sqlite3 3.9.2; sqlite3 3.9.3 does not list a later SQLite3MC update. This pins the Dart package version so the Windows native cipher binary is reproducible rather than following an unconstrained future 3.x release.

Upstream references:
- sqlite3 3.9.2 changelog: https://pub.dev/packages/sqlite3/versions/3.9.2/changelog
- SQLite3 Multiple Ciphers 2.7.0 release: https://github.com/utelle/SQLite3MultipleCiphers/releases/tag/v2.7.0
- SQLite3 Multiple Ciphers license overview: https://utelle.github.io/SQLite3MultipleCiphers/docs/license/license_overview/

The Windows release workflow copies the upstream MIT license, SPDX metadata, third-party notice, and license texts into `licenses/sqlite3mc` beside the executable.
