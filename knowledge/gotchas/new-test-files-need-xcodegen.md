---
type: gotcha
title: New files are invisible until xcodegen runs
description: make test regenerates the project only when project.yml changes, and -only-testing on a missing suite passes.
tags: [xcodegen, xcodebuild, tests, swiftpm]
updated: 2026-11-30
---

# New files are invisible until xcodegen runs

**Symptom.** `verify.py red` says a brand-new acceptance test "passes before its code exists". Or a new source file
seems ignored by the build.

**Cause.** `mac/Makefile` regenerates `Switchboard.xcodeproj` only when `project.yml` is newer than the project. A
file added under `mac/` without touching `project.yml` isn't in the generated project. `xcodebuild test
-only-testing:SwitchboardTests/<Suite>` for a suite that isn't compiled runs zero tests and exits 0.

**Fix.** Run `xcodegen generate` in `mac/` after adding any file, before the red step or a filtered run.

**Also seen.** Adding a package to `project.yml`: Xcode 27.2 resolved it (`.build/DerivedData/SourcePackages/
workspace-state.json` holds the pin) but did not add it to the workspace's `Package.resolved`, even after deleting
that file. `mac/Package.resolved` was written by hand from `workspace-state.json` (revision and version) without
`originHash`; Xcode may add the hash back on a later resolve.
