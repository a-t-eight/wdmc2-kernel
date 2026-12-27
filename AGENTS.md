# Working on the WD My Cloud Gen 2 fork

- Keep `master` identical to Heisath's `master`. Use a feature, fix or sync branch
  from `debian-13` and target pull requests at this fork's `debian-13`.
- Keep changes focused and credit the source commit for ported changes.
- Run `python3 tests/validate.py` and `git diff --check` before submitting changes.
  Record build or hardware test results separately from these source checks.
- Keep generated images, personal network settings, credentials, SSH host keys
  and machine identities out of commits and public artifacts.
- Preserve factory U-Boot. A source change does not authorise release publication,
  firmware changes or writes to a device.

See [Maintaining the fork](docs/UPSTREAM.md) for the sync procedure.
