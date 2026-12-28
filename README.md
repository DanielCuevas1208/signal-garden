# Signal Garden

Cut a link between replicas, let both sides accept writes, then reconnect them. Signal Garden lets you watch the messages travel and replay the same scenario to compare outcomes.

[Detailed reference](REFERENCE.md) · [Architecture](REFERENCE.md#architecture) · [Headless replay](REFERENCE.md#headless-replay)

[Development plan and acceptance checks](DIRECTION.md)

## Setup

Install Elixir 1.17 or later. Erlang/OTP 27 or later is required.

Run setup once to fetch dependencies and build the assets:

```
mix setup
```

Start the server:

```
mix phx.server
```

Open the control room in a browser:

```
http://localhost:4000
```

Press **Run** to start the loop. Press **Step** to advance a fixed number of
events. Click a node to toggle its partition group. Click an edge to cut or
heal that link. Drag the sliders to change delay, loss rate, and speed. Pick a
scenario from the list to load a new run.

In PN-counter mode, select a node and enter a positive or negative adjustment.
The telemetry card shows credits, debits, and the resulting balance.

In MV-register mode, use **Compact resolved entries** to remove resolved timeline details. Active branches stay visible.

Use the **Node fault** box to crash a node or restart it. In counter mode, use
the box to write to a node. In set mode, use the box to add a member. In
register mode, use the box to post a notice. In map mode, use the box to set
a service status. Open **Scenario comparison** below the control room.
Use it to compare two built-in replays.
Use **Export JSON** to download
the active scenario. Use **Import JSON** to paste a file and load it into the
control room. Sample files ship at `priv/scenarios/ring.json`,
`priv/scenarios/counter.json`, `priv/scenarios/set.json`,
`priv/scenarios/roster.json`, `priv/scenarios/register.json`, and
`priv/scenarios/service_board.json`, and
`priv/scenarios/conflict_board.json`, and `priv/scenarios/ledger.json`.

## Built-in scenarios

The scenario catalog ships with sixteen runs. Each one fixes a topology, a
seed, and a set of network conditions.

| Scenario | Nodes | Faults |
| --- | --- | --- |
| Line | 8 | none |
| Ring | 12 | none |
| Grid | 30 | none |
| Random graph | 16 | none |
| Healing partition | 14 | a split forms, then heals |
| Churn | 15 | partitions toggle on a schedule |
| Lossy link | 14 | five percent of messages lost |
| Crash and recover | 12 | two nodes crash, then restart |
| Broken link | 12 | two links are cut, then healed |
| Grow-only counter | 12 | five writes climb a G-Counter on a schedule |
| Guest list | 12 | five names join a G-Set on a schedule |
| Shared roster | 12 | names join and leave an observed-remove set |
| Bulletin board | 12 | five notices overwrite an LWW register on a schedule |
| Service board | 12 | five statuses update an LWW map on a schedule |
| Conflict board | 12 | two concurrent notices remain visible in an MV-register |
| Balance ledger | 12 | five signed adjustments update a PN-counter on a schedule |

## Scenario comparison

Open the **Scenario comparison** panel below the control room.

Select a baseline and an alternative. Click **Compare traces**.

The panel replays both scenarios from their fixed seeds. It shows status,
convergence time, hops, drops, outcome, and the trailing event trace.

The difference row uses alternative minus baseline. Positive values mean the
alternative used more of that metric.

The same comparison is available from Elixir:

```elixir
SignalGarden.Sim.compare(:ring, :cut)
```

Sample result:

```
baseline:    Ring         converged in 750 ms    hops 120   dropped 0
alternative: Broken link  converged in 2822 ms  hops 382   dropped 45
difference:  +2072 ms     +262 hops              +45 drops
```

Both traces remain available in `traces.left` and `traces.right`.

## Testing

Run the full suite:

```
mix test
```

The suite covers the deterministic core and each CRDT.
It covers topology, scenario codecs, the catalog, link cuts, the engine,
the LiveView, scenario comparison, headless replay, full trace export,
trace verification, counterexample verification, and stalled counterexamples.
Tests never sleep or read the wall clock. Each core test replays a scenario
and checks the resulting state.

Run the precommit alias before you finish a change. It compiles, formats, and
tests the project in one pass:

```
mix precommit
```

## Limitations

PN-counter cell maps grow as adjustments arrive.
A debit does not erase an earlier credit.

- Logical time is synthetic, so convergence times compare runs, not real hosts.
- Partitions are modelled as group labels. Link cuts cover the per-edge case.
- Crashes lose all node state. There is no disk or persistent memory model.
- The engine runs one scenario at a time inside a single GenServer.
- The counter payload is a G-Counter. It only grows; it cannot be decremented.
- The set payload is a G-Set. Elements join; they cannot leave.
- The OR-set removes only tags already observed by the writer.
- The register payload is an LWW register. The newest write wins; history is not kept.
- The map payload is an LWW map. Keys only appear; they cannot be removed.
- The MV-register keeps concurrent branches and a causal timeline. Compaction removes resolved timeline details; causal context remains.
- The interface uses one SVG canvas, so very large graphs stay modest by design.
- Persistence is out of scope: a restart reloads the default scenario.
- Imported scenarios use a custom topology. They do not appear in the catalog list or comparison picker.
- The event trace is a rolling window of the 80 most recent events.
- Bulk full trace export retains every event in memory during the opt-in replay.
- Streaming full trace export avoids a full in-memory event list during replay.
- Counterexamples inspect permanent barriers after a bounded deterministic replay.

## License

See `LICENSE` for the terms of use.
