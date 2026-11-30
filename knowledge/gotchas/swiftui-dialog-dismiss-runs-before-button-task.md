---
type: gotcha
title: A confirmation dialog closes before its button's task runs
description: SwiftUI sets isPresented to false before a Task started in the button runs, so a cancelling setter drops the action.
tags: [swiftui, dialog, ui]
updated: 2026-11-30
---

# A confirmation dialog closes before its button's task runs

`confirmationDialog(isPresented:)` sets the binding to `false` as soon as a button is tapped, before any
`Task { … }` that button started gets to run. If the binding's setter cancels the pending operation (a common way to
handle Esc and outside clicks), the confirm button's task then finds nothing to run.

Pass what the button needs into the action instead of reading model state later: the dialog's `presenting:` value
carries it (`DesktopConfirmation.action` in `AppModelDesktop.swift`), and the button calls
`confirmDesktopAction(question)`. Test the order the view produces: cancel first, then confirm with the captured
question (`AppDesktopReviewR1Tests`).
