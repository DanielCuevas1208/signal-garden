# Signal Garden development plan

Make a distributed failure something a learner can cause, explain and replay. Pair the network animation with a checkable event history.

**Design reference** · [Maelstrom](https://github.com/jepsen-io/maelstrom)

These are proposed milestones. Each stage includes a check that demonstrates the result.

## Next · Event scrubber

Pause a partition scenario and scrub through sends, deliveries and local writes with replica state visible.

**Acceptance check** · Seek backward and forward to the same event and compare state hashes against headless replay.

## Then · Failure lab

Let a learner schedule a link cut, crash and recovery, then export the exact fault schedule.

**Acceptance check** · Reimport a lesson and reproduce its message order and final state. Reject invalid replica names before starting.

## Later · Explain divergence

Highlight the smallest failing event prefix for a convergence check and link the responsible operations.

**Acceptance check** · Show one converging and one stalled fixture. Label a bounded timeout separately from a demonstrated invariant violation.

[Back to the README](README.md)
