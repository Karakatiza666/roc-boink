# SQLite

SQLite is in the public domain. It has no license text and asks for no notice. See https://sqlite.org/copyright.html.

| Where | What |
|---|---|
| `build.zig.zon` `sqlite_amalgamation` | The SQLite amalgamation 3.55.0 (`sqlite3.c`, `sqlite3.h`), fetched at build time from sqlite.org with a pinned hash. Not in this repository |
| `hostlib/sqlite` | Boink's own code (UPL-1.0) that calls SQLite. Hosts on Linux and Windows link the amalgamation; Apple hosts load the system library `/usr/lib/libsqlite3.dylib` and ship no SQLite |
