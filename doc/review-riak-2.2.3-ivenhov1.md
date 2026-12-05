# Review of riak-2.2.3-ivenhov1 against riak-2.2.3

Date of the review: 2026-12-05.

This file records the open findings of the review. No finding is fixed yet. Each finding has a status and a check box,
so that a later task can verify it and then implement the change.

## Scope and method

- The diff `riak-2.2.3..riak-2.2.3-ivenhov1` (commits `231073b7` and `2c648a0a`). It changes `rebar.config`,
  `rebar.config.lock` and `RELEASE-NOTES.md`.
- The fork code that `rebar.config.lock` selects, compared with the stock commit of each dependency.
- The review read the code. It did not build the release and did not run a node or a test.

Status words:

- CONFIRMED: the review read the code lines that show the finding.
- PLAUSIBLE: the code makes the effect possible, but the review did not trace the full path.
- UNVERIFIED: the review could not decide the question by reading.

## Verified facts

Each lock SHA is equal to the `*-ivenhov1` tag of the fork. Each fork is a strict superset of its stock tag.

| Dependency   | Stock tag | Stock SHA  | Fork SHA   | Change in the fork                                        |
|--------------|-----------|------------|------------|-----------------------------------------------------------|
| riak_core    | 2.1.9     | `b8a11b4e` | `133df834` | 1 commit: ring manager and its tests                      |
| riak_kv      | 2.1.7     | `bd8e312f` | `2b93f694` | 3 commits: AAE delete, leveldb repair, `rebar.config`     |
| riak_pipe    | 2.1.5     | `8b2c842c` | `0cd1fded` | `rebar.config` only (riak_core)                           |
| riak_api     | 2.1.6     | `a678e25b` | `3342fc0f` | `rebar.config` only (riak_core)                           |
| riak_search  | 2.1.6     | `0d398f21` | `fe6c8923` | `rebar.config` only (riak_kv)                             |
| riak_control | 2.1.6     | `cbf605a9` | `e703e384` | `rebar.config` only (riak_core)                           |
| yokozuna     | 2.1.10    | `b53d9995` | `cf176cb2` | `rebar.config` only (riak_kv, `fuse` URL, `riakc` to tag) |

- The yokozuna fork moves `riakc` from branch `develop-2.2` to tag `2.5.0`. The lock SHA of `riakc` is that tag, so the
  locked build does not change.
- No locked dependency names the stock repository of a forked dependency. The review read 52 of 55 `rebar.config`
  files and no `rebar.config.script`.

## Upstream state of the three fixes

Upstream does not have the fixes. A move to a newer Riak version needs a new port of all three.

- The review read `basho/riak_core` (`develop`) and `basho/riak_kv` (`develop` and `develop-3.0`) on 2026-12-05.
- Upstream `reload_ring(live)` still reads only the latest ring file and throws on an error.
- Upstream `riak_kv_eleveldb_backend.erl` has no call to `repair`.
- Upstream `riak_kv_index_hashtree.erl` calls `init_trees` with no `try`.
- GitHub reports the fork commits as ahead of the upstream branches, so upstream does not contain them.
- `hashtree:mark_open_and_check` (already in 2.1.9) sets a full rebuild after a shutdown that was not clean. It
  operates only after a successful open, so it does not replace the AAE fix.

## Findings on this repository

### R1. `git://` addresses of the dependencies

- [ ] Status: UNVERIFIED on a host. Pre-existing form, because the stock lines use it too.
- Where: `rebar.config` lines 20, 21, 22 and 24, and the seven fork entries in `rebar.config.lock`.
- Evidence: in the review sandbox, `git ls-remote git://github.com/ivenhov/riak_kv.git` gave no answer in 20 seconds.
  The same request with `https://` worked.
- Check: run `git ls-remote git://github.com/ivenhov/riak_kv.git 2.1.7-ivenhov1` on a build host.
- Proposed change: use `https://github.com/...` for the fork entries, and for the stock entries if the check fails.

### R2. The build does not carry the fork name

- [ ] Status: CONFIRMED by reading. The review did not run `make`.
- Where: `rel/reltool.config:5` still has `{rel, "riak", "2.2.3", ...}`.
- Where: `Makefile:202` removes the text after the first `-`, so the tag gives `MAJOR_VERSION` `2.2.3`. Then
  `Makefile:251-254` names the package `riak-2.2.3-<hash>` and not `riak-2.2.3-ivenhov1`.
- Effect: an operator can not easily see that a node runs the fork and not stock 2.2.3.
- Check: build a package from the tag and read the package name and the output of `riak version`.
- Proposed change: put the fork name in `rel/reltool.config`, or use a tag form with no `-` before the suffix.

### R3. The release notes say "corrupt", but the code acts on every `db_open` error

- [ ] Status: CONFIRMED. See F1 and F3.
- Proposed change: correct the code (F1, F3) or correct the text of the notes.

### R4. The release notes do not say that a repair can lose data

- [ ] Status: CONFIRMED. The repair of leveldb 2.0.34 writes the log line "Some data may have been lost"
  (`db/repair.cc:121-125`).
- Proposed change: add this caution to the section about the leveldb repair.

### R5. Small errors in `RELEASE-NOTES.md`

- [ ] Line 24: "snaphot" must be "snapshot".
- [ ] Lines 27 and 53-57: tab characters between the names and the versions.

### R6. The branch and the tag have the same name

- [ ] Status: CONFIRMED. Git prints `refname 'riak-2.2.3-ivenhov1' is ambiguous`.
- The commit that adds this file puts the branch ahead of the tag. A release build must use the tag
  (`refs/tags/riak-2.2.3-ivenhov1`, commit `2c648a0a`).
- Proposed change: give the branch a different name, for example `ivenhov/2.2.3`.

## Findings on the fork code

File and line numbers refer to the fork SHA in the table above.

### F1. Important: the leveldb repair starts on every `db_open` error

- [ ] Status: CONFIRMED for the trigger. PLAUSIBLE for the loss of good data.
- Where: riak_kv `src/riak_kv_eleveldb_backend.erl`, functions `do_start`, `attempt_repair` and `is_dbopen_error`.
- `is_dbopen_error` matches each `{db_open, _}` tuple and does not examine the error text. `open_db` (lines 640-661)
  returns the same tuple for a lock error after its retries.
- The repair moves each table file that fails its scan to the `lost/` directory (leveldb 2.0.34 `db/repair.cc:347-354`).
- A held lock is safe: the repair takes the lock first (`db/repair.cc:91`) and changes nothing if that fails.
- Not traced: which errors other than corruption make the scan of a table fail. If an environment error does (an
  I/O error, or too many open files), the repair moves good table files.
- Check: start a vnode with a low limit of open files and with a directory that is not writable, and see if a repair
  starts and what it moves.
- Proposed change: start the repair only if the error text starts with `Corruption`. Add a setting that turns the
  repair off.

### F2. Important: the repair is a synchronous NIF in the live node

- [ ] Status: CONFIRMED for the call. PLAUSIBLE for the effect on the node.
- Where: eleveldb `c_src/eleveldb.cc:66` registers `repair` with no dirty flag (eleveldb SHA `55abc570`). The vnode
  calls it during its start.
- `riak_core_vnode:wait_for_init` uses `infinity` (`src/riak_core_vnode.erl:254-255`), so the review found no timeout
  that stops a long repair.
- Not traced: the effect of a NIF that runs for minutes or hours on the scheduler threads, and the effect of some
  repairs at the same time.
- Check: corrupt the leveldb of some partitions of a test node with real data, start the node, and measure the
  response of the node during the repairs.
- Proposed change: decide after the check. One option is to stop the node with a clear message and to do the repair
  offline.

### F3. Important: the AAE delete starts on every `db_open` error

- [ ] Status: CONFIRMED.
- Where: riak_kv `src/riak_kv_index_hashtree.erl`, `init` (the `catch` clause near line 326) and `is_dbopen_error`.
- The open of the tree in riak_core `src/hashtree.erl:725` has no retry for a lock error. Thus a lock error also
  deletes the tree, and the result is a full rebuild.
- The delete is limited to the directory of one partition (`Path` is set near line 296).
- The vnode tries again each second with no limit (`src/riak_kv_vnode.erl:236`, pre-existing).
- Proposed change: delete only if the error text starts with `Corruption`. Add a setting that turns the delete off.

### F4. The AAE delete uses `s2_sh:rm_rf`, an undeclared dependency

- [ ] Status: UNVERIFIED that the release contains the module.
- `s2_sh` is in `stdlib2`. Only `hyper` names `stdlib2` in its `rebar.config`. `rel/reltool.config` names neither
  `hyper` nor `stdlib2`, and `riak_kv.app.src` does not list `stdlib2`.
- If the release has no `stdlib2`, the call raises `undef` and the tree stays.
- `hyper.erl:288` uses `s2_par`, so the stock release probably has the library.
- Check: on a built node, run `code:which(s2_sh).`
- Proposed change: use `hashtree:destroy/1` (riak_core `src/hashtree.erl:289`), which riak_kv already uses.

### F5. Ring fallback: no log line, and a narrow error match

- [ ] Status: CONFIRMED for the code. PLAUSIBLE for the effect of an older ring.
- Where: riak_core `src/riak_core_ring_manager.erl:359-377`.
- The fallback writes no log line when it ignores a file or selects an older file.
- It catches only `error:badarg`. A file read error still throws, so that case has no fallback.
- The `{error, Reason}` clause of `reload_ring(live)` is dead code, because `find_ringfiles_newest_first` throws
  (line 289). The critical log "Failed to load ring file" is gone.
- Not traced: the effect of an older ring on a cluster, for example stale ownership data.
- Proposed change: log the ignored file and the selected file at warning level. Decide if a read error must also
  fall back. Remove the dead clause and keep the critical log.

### F6. Tests

- [ ] Status: CONFIRMED.
- riak_core adds `test/riak_core_ring_manager_tests.erl` for the ring fallback.
- The riak_kv patches add no tests for the repair and for the AAE delete.
- Proposed change: add tests for a corrupt database, for a lock error and for a failed repair.

### F7. Small code items

- [ ] The two `is_dbopen_error` functions use `try` with a match where a function clause is sufficient.
- [ ] The patch of `riak_kv_index_hashtree.erl` mixes tabs and spaces, and the file has no newline at its end.
- [ ] `erlang:error(Error)` in the `catch` clause of `init` drops the original stack trace.

## Order of work

1. Do the checks of F4, R1 and R2. Each one needs only a built node or a build host.
2. Change F1 and F3 together, because the two use the same error match.
3. Do the check of F2, then decide the design of the repair.
4. Change F5 and add the tests of F6.
5. Correct the release notes (R3, R4, R5) after the code changes, and make a new tag.
