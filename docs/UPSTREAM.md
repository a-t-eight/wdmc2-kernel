# Maintaining the fork

The `master` branch mirrors [Heisath/wdmc2-kernel](https://github.com/Heisath/wdmc2-kernel).
The initial mirror commit is [5f257a3](https://github.com/Heisath/wdmc2-kernel/commit/5f257a3413a46ca029641e7b60a101a7fcd584cf).
Development takes place on `debian-13`. Review [josephok's changes](https://github.com/Heisath/wdmc2-kernel/compare/5f257a3413a46ca029641e7b60a101a7fcd584cf...1fa92b53e6d384a026e2b755d4098351827db514)
individually. Record the source commit when porting a change.

## Remotes

Use `origin` for this fork. In a fresh clone, configure the two reference remotes once.

```sh
git remote add --no-tags upstream https://github.com/Heisath/wdmc2-kernel.git
git remote set-url --push upstream DISABLED
git remote add --no-tags josephok https://github.com/josephok/wdmc2-kernel.git
git remote set-url --push josephok DISABLED
git config --local remote.pushDefault origin
git config --local branch.master.mergeOptions --ff-only
```

## Syncing the mirror

Start with a clean working tree. Review changes to inherited workflows before pushing.
Keep the two self-hosted build workflows disabled in the fork's Actions settings.

```sh
git fetch origin
git fetch upstream
git switch master
git merge --ff-only origin/master
git diff --stat master..upstream/master
git diff master..upstream/master -- .github/workflows
```

Stop on divergence or any unexpected workflow. After reviewing the update,
fast-forward the mirror and verify commit equality before pushing.

```sh
git merge --ff-only upstream/master &&
  test "$(git rev-parse HEAD)" = "$(git rev-parse upstream/master)" &&
  git push origin master
```

## Integrating an update

Start from the latest `debian-13`. Merge the mirror on a temporary branch so the
upstream history remains connected. Resolve conflicts there and run the checks.

```sh
git switch debian-13
git pull --ff-only origin debian-13
git switch -c sync/heisath-master
git merge master
python3 tests/validate.py
```

Open the pull request against **a-t-eight/wdmc2-kernel:debian-13**. Use a merge
commit for upstream syncs. Use `git diff --stat master...debian-13` to see the
fork's changes since the common ancestor.

## Validation scope

Run `python3 tests/validate.py` from the repository root on Linux. This parses
the listed shell scripts without running them and checks the board source and
saved kernel configuration. The 6.12 config is required. The 7.3 config is
checked when present and must become mandatory when 7.3 support lands.

The hosted check uses a read-only token and builds no images. A passing result
does not establish that a kernel compiles, a DTB loads or a WD boots.
The inherited instructions still describe upstream behaviour.
