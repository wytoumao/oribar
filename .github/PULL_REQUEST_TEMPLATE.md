## Summary
Briefly describe the change and which Oribar module(s) it touches (`OribarCore`, `OribarSearch`, `OribarClipboard`, `OribarExtensions`, `OribarCapture`, `OribarUI`, `OribarAppRuntime`, `OribarApp`).

## Verification
- [ ] `./scripts/verify_static.sh` passes locally (190+ Swift tests + hygiene guard)
- [ ] `./scripts/build_app.sh release` builds cleanly
- [ ] New runtime logic includes unit tests in `Tests/Oribar*Tests/`
- [ ] No telemetry, personal paths, or credentials introduced

## Notes for Reviewers
Any edge cases, UI layout details, or macOS permission impacts.
