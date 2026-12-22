# The Windows account name was replaced in the October files

On 2026-12-22, at the maintainer's direction, the account name in the
Windows paths of the October files was replaced by `<user>`: 2,195
occurrences in 85 files under `records/` and `dense/`, and 24 in eight
scripts and documents under `suite/` and `dense/` in the commit before.
Every replacement is inside a path of the form `C:/Users/<name>/...`, in
any of its spellings. No other byte was changed, so no figure, hash or
result was changed.

The changed files are therefore no longer the bytes the October runs wrote.
The original bytes are in the history of this repository, up to the commit
before this note. Hashes that the October records state are of files that
were never committed, so none of them is affected.
