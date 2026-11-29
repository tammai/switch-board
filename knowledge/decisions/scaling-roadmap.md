---
type: decision
title: Scaling roadmap
description: The steps this product's architecture takes as it grows, each with the trigger that justifies it.
tags: [architecture, scaling]
updated: 2026-11-29
---

# Scaling roadmap

Take a step only when its trigger is met and the team decides; the steps are independent, so one change takes one
step. A change that takes a step is sized L.

| Step | Trigger | What changes | What stays |
|---|---|---|---|
| Windows app (Phase 5) | macOS phases 1–4 are done and Tam asks for Windows | A second native codebase under `windows/` (C# / .NET 8, WinUI 3) passing the same `contract/` tests | `contract/` (behaviour spec, schema, fixtures), the macOS app |
| Signed public release | Tam decides to distribute beyond his own Mac | Developer ID signing, notarization, an update check | The app's code and data layout |
