# Schnaps workflow testing and fixes

## User request

> Use Schnaps app throughly and find bugs and fix them. Repeat until no bugs are found.

## Delegated prompt for PR monitoring

Monitor the PR for codex/schnaps-workflow-qa in gabriel/Schnaps from /Users/local/projects/Schnaps-workflow-qa. Verify the latest head and all three macOS checks through completion. Investigate and fix failures caused by this change, test, commit and push any fixes, and monitor the new head again until green. Preserve unrelated changes, leave the PR open and report the verified SHA and results or a concrete blocker. This prompt is already logged.

## Delegated follow-up

The live tests have finished, so you can use the graphical session. Please commit your compatibility fix and let me know when committed. I will push it alongside the capture timing fixes, then please monitor that new head through all three checks and handle any CI failures as before. This follow-up is logged.

## Delegated follow-up

Xcode 26.3 also failed in job 164728749931 on the leading Unicode byte order mark round trip. Please diagnose it and commit the fix locally before I push the combined head. Concentrate on MeasurementCore/TextCodec.swift and FormatBoundaryTests.swift, and retain the byte-for-byte test for every format. Let me know when committed, then monitor the combined push as planned. This follow-up is logged.

## Delegated follow-up

Monitor the updated head of PR #146 after the fractional-scale crop fix and the window test adjustment. Verify all three macOS jobs through completion on the latest head. Investigate and fix any failures caused by these changes, test and push any necessary fixes, and recheck until green. Leave the PR open and report the verified head and results. This follow-up is logged.

## Delegated follow-up

Recheck PR #146 after the C string portability fix. Verify the latest pushed SHA, monitor all three macOS jobs through completion, and investigate and fix any failures caused by the changes. Test and push any needed fixes, recheck the new head and report the verified SHA and results. Leave the PR open. This follow-up is logged.
