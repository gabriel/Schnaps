# User request

```text
**Schnap** on ** main** via **🐦 v6.4.2&#xA0;**

**❯** make beta

Release failed: Another publisher is running (build/Publish.lock). Remove a stale lock only after its process has stopped.

make: \*\*\* [beta] Error 1
```

# Delegated PR monitoring prompt

Monitor the open PR for branch codex/gabriel/publisher-lock-recovery in gabriel/Schnaps through completion of both macOS Swift jobs on its latest head. Use the shared worktree at /Users/gabe/.codex/worktrees/publisher-lock-recovery/Schnap. The publisher change uses a kernel-managed file lock and requires cached packages to match the planned commit. Investigate failures, fix those caused by this change, run relevant tests, commit and push fixes, and monitor the new head again. Preserve unrelated changes and leave the PR open. Report the verified head and check results or a concrete blocker.
