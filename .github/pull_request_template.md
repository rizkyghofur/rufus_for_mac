## Description

Summarize the bug fix, feature, or documentation update in this PR.

## Steps to Test / Validate

Provide exact steps and commands run to validate the change:

- [ ] `./test.sh` passes with 0 failures and 0 skipped tests
- [ ] `./build.sh` builds Universal (`arm64` + `x86_64`) and passes `codesign --verify --deep --strict`
- [ ] Physical hardware vs. virtual/synthetic test scope is clearly noted below

## Safety Checklist (for disk / boot / parser changes)

- [ ] Internal macOS drives and virtual disks remain excluded from selectable USB targets
- [ ] Destructive writes stay isolated to staging files or verified `/dev/rdiskN` via `authopen`
- [ ] No passwords, serial numbers, or sensitive local paths are logged or persisted

## AI Usage Disclosure

- [ ] I take full responsibility for this contribution and verified all behavior
- Check one:
  - [ ] No AI/LLM tooling was used
  - [ ] AI/LLM tooling was used and all generated code/tests were reviewed and verified
