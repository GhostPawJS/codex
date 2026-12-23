# SQLite 3.51.3

`sqlite3.c` and `sqlite3.h` are the unmodified files of
`sqlite-amalgamation-3510300.zip` from https://sqlite.org/download.html
(SHA-256 of the archive: `acb1e6f5d832484bf6d32b681e858c38add8b2acdfd42ac5df24b8afb46552b4`).
Compile options are in the `dune` file that builds them.

To update, replace both files with those of a newer amalgamation, change this
note and run `npm run check`.
