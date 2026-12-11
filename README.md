# Signal Garden

Signal Garden is an interactive distributed-systems simulator. It shows
message delay, network partitions, retries, and eventual convergence in a
browser. A deterministic gossip network runs in Elixir. A Phoenix LiveView
control room shows the message as it spreads.

A PN-counter view also shows how credits and debits survive replication.

The same scenario always produces the same event trace, convergence time, and
history. Two runs with the same seed produce the same bytes. Anyone can replay
the same fault on another machine.

The comparison panel replays two built-in scenarios.
It places outcomes, work, and recent events side by side.

## What it shows

- An actor model gossip engine written in pure Elixir.
- Logical time that has no link to the wall clock.
- Four network hazards: delay, message loss, partitions, and cut links.
- Node crash and restart. A crashed node forgets its state and stops the spread.
- Eight gossip payloads are available.
- They include a rumor, a G-Counter, a G-Set, an OR-set, an LWW register, an LWW map, an MV-register, and a PN-counter.
- A grow-only counter (G-Counter) that converges across the network.
- A grow-only set (G-Set) that spreads a collection across the network.
- An observed-remove set (OR-set) where members join and leave the collection.
- A last-writer-wins register (LWW register) where the newest write wins.
- A last-writer-wins map (LWW map) where every key converges on its own.
- A multi-value register (MV-register) where concurrent writes remain visible.
- A positive-negative counter (PN-counter) where credits and debits merge independently.
- Deterministic scenarios with fixed seeds and fault schedules.
- A live SVG graph, a convergence chart, and an event feed.
- Causal-history compaction that removes resolved evidence without changing replicated values.
- A headless replay tool that reproduces any run from the CLI.
- An opt-in JSON artifact for every event in a replay.
- A compact counterexample for a permanent partition or link cut.
- A trace verifier that checks exported artifacts against fresh replays.
- A scenario comparison panel with paired outcomes and recent traces.

## Architecture

Signal Garden separates the deterministic core from the live interface.

```
lib/signal_garden/
  sim/
    core.ex           # Pure, side-effect-free state machine. Owns the event queue.
    engine.ex         # GenServer that drives the core and broadcasts snapshots.
    replay.ex         # Runner, comparison, trace artifacts, verification, and counterexamples.
    scenario.ex       # Data shape for one run: topology, seed, faults, conditions.
    scenario_codec.ex # JSON import and export for scenarios.
    multi_value_register.ex # Causal-dot merge rules and timeline evidence.
    pn_counter.ex       # Positive and negative grow-only cell maps.
    topology.ex       # Builds line, ring, grid, complete, and random graphs.
  scenarios.ex        # The built-in catalog of scenarios.
  sim.ex              # Thin facade the LiveView calls.
```

The `Core` module advances logical time in discrete steps. Each step pops one
event from a priority queue. A gossip event makes a node send a message to one
neighbour. The engine applies delay, loss, partition, and cut-link checks, then
schedules a delivery event in the future. Two runs with the same seed walk the
same path.

The `Engine` GenServer owns a `Core` struct. On each animation frame it advances
the core by a burst of events and broadcasts a snapshot over Phoenix PubSub.
The LiveView subscribes to that topic and re-renders the graph. The core never
touches the network, so tests stay fast and deterministic.

The `Replay` module drives the same core with no engine and no browser. It runs
a scenario to completion and returns a summary. The `mix signal_garden.replay`
task wraps it for the command line. See the "Headless replay" section below.

The `Replay.compare/2` function runs two cores. It returns summaries, metric
deltas, and rolling traces.

MultiValueRegister.compact/1 removes resolved timeline entries. It keeps the causal context, so later merges cannot resurrect an observed write.

The web layer lives in `lib/signal_garden_web/`. A single LiveView renders the
control room. Plain HEEx templates use hand-written CSS classes, not a UI kit.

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

## Scenario files
`priv/scenarios/ledger.json` demonstrates the signed counter.

A scenario file is versioned JSON. It carries the topology, the seed, the fault
schedule, the payload mode, and every network parameter. It also carries the
`link_cuts` list, so a broken link round-trips through a file. Two machines can
share one file and replay the same run.

Export a scenario from the control room, or build a file by hand. The format
requires `format: 1` and a `topology` block with `nodes`, `edges`, and
`layout`. Load a file in the browser or decode it in tests:

```
alias SignalGarden.Sim.ScenarioCodec
{:ok, scenario} = File.read!("priv/scenarios/ring.json") |> ScenarioCodec.decode()
```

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

## Link cuts

A link cut is an edge-level partition. It breaks one link in both directions.
Every message across that link is dropped until you heal it. A group partition
splits the whole network. A cut link breaks one edge.

Cut links to slow a path or to isolate part of the network. Click an edge on
the graph to toggle its cut. Use the **Link cut** box to cut or heal a specific
edge.

The **Broken link** scenario demonstrates the flow. It cuts two ring links
early, isolating most nodes. Healing them lets gossip cross and convergence
completes.

A cut link records a `dropped (cut link)` event. The edge turns rose and shows
a cut marker. The **heal** button repairs every cut link and merges every
partition group.

## Counters and CRDTs

The **Grow-only counter** scenario swaps the rumor for a G-Counter CRDT. This
is the classic counter from the CRDT family. It shows eventual convergence in
its purest form.

Each node keeps one cell per node id. A write adds to the cell of the writing
node. A gossip message carries the sender's whole cell map. On delivery, the
receiver merges the map with element-wise max. The counter total is the sum of
the cells. Every node converges to the same total, even when messages drop,
reorder, or split the network.

The control room shows the total above each node. The **+1** button in the
Node fault box writes to the selected node. The convergence chart tracks how
many nodes hold the latest total. A write moves the frontier, and the chart
re-climbs as the write spreads.

Convergence needs every scheduled write to be issued. The run re-arms when you
write after it converged, so you can watch the new total spread. A manual
write survives only the current run. Reset rebuilds the scenario from its seed.

## Positive-negative counters

The Balance ledger scenario uses a PN-counter.

A PN-counter stores two grow-only cell maps.
Credits increase the positive map.
Debits increase the negative map.
Merges keep the maximum value for each node cell.
The visible balance equals credits minus debits.

The ledger finishes at balance 1.
It records 8 credits and 7 debits.
The telemetry card shows each total.
The event feed shows every signed adjustment.

The Node fault box accepts values from -20 to 20.
Zero does not create an adjustment.
Manual adjustments re-arm a completed run.

## Sets and CRDTs

The **Guest list** scenario swaps the rumor for a G-Set CRDT. This is the
classic grow-only set from the CRDT family. It shows how a collection
converges while the network keeps losing and reordering messages.

Each node holds a set of elements. An add action puts one element into the set
of the writing node. A gossip message carries the sender's whole set. On
delivery, the receiver merges the sets with union. Every node converges to the
same collection, even when the network splits or drops messages.

The control room shows the set contents as chips in the Telemetry card. It
shows the element count above each node. The **Add** box in the Node fault
panel writes a member to the selected node. The convergence chart tracks how
many nodes hold the full set.

Convergence needs every scheduled add to be issued. The run re-arms when you
add after it converged, so you can watch the new member spread. A manual add
survives only the current run. A duplicate add leaves the set unchanged.

## Registers and CRDTs

The **Bulletin board** scenario swaps the rumor for an LWW register. This is
the classic last-writer-wins register from the CRDT family. It shows how one
value converges while the network keeps losing and reordering messages.

Each node holds one value and the version of the write that produced it. A
write action puts a new value on the writing node with a new version. A gossip
message carries the sender's value and version. On delivery the receiver keeps
the value with the higher version, so the newest write wins everywhere. Every
node converges to the same value, even when the network splits or drops
messages.

The control room shows the write version above each node. The **Current
notice** card shows the latest value text. The **Publish** box in the Node
fault panel writes a notice to the selected node. The convergence chart tracks
how many nodes hold the latest version.

Convergence needs every scheduled write to be issued. The run re-arms when you
post after it converged, so you can watch the new notice spread. A manual
write survives only the current run. A write with the same text still moves
the version forward, because the version, not the text, decides the winner.

## Observed-remove sets

The **Shared roster** scenario demonstrates an observed-remove set (OR-set).

Each add creates a unique tag. A remove records tags observed by that replica.
Replicas merge add tags and remove tags with set union.

A concurrent add survives an unseen remove. A remove only affects observed tags.
A later remove can delete that concurrent add after it becomes visible.

The control room shows current members in the **Current roster** card. Use
**Add** and **Remove** in the Node fault panel to change the roster.

Convergence requires every scheduled operation. Manual operations re-arm a
completed run. A crashed node loses its local tags and learns them again.

## Maps and CRDTs

The **Service board** scenario swaps the rumor for an LWW map. This is a map
of independent LWW registers, one per key. It shows how a set of values
converges while the network keeps losing and reordering messages.

Each node holds a map of keys. Every key stores one value and the version of
the write that produced it. A put action writes one key on the writing node
with a new version. A gossip message carries the sender's whole map. On
delivery, the receiver merges the maps per key. It keeps the higher version
for each key, so the newest write wins for that key. Every node converges to
the same map, even when the network splits or drops messages.

The control room shows each service and its current status in the Telemetry
card. It shows the number of keys a node holds above the node. The **Set**
box in the Node fault panel writes a status to the selected key. The
convergence chart tracks how many nodes hold the full map.

Convergence needs every scheduled write to be issued. The run re-arms when
you set a key after it converged, so you can watch the new status spread. A
manual write survives only the current run. A write to a key that already
changed still moves that key forward, because the version, not the status
text, decides the winner.

## Multi-value registers

The **Conflict board** scenario demonstrates an MV-register.

Each write receives a unique causal dot. A write removes values seen by its writer.

Concurrent writes keep separate entries. The merge shows both values after convergence.

The control room shows visible values in the **Concurrent values** card.
It shows branch counts above each node.

Use **Publish** to create another branch. A later write can resolve observed branches.

The replay tool reports mv_values and mv_conflicts in JSON summaries.

The control room also shows a causal timeline.
Each entry is a causal dot with its node, sequence, value, and observations.
Visible entries remain active.
Resolved entries were observed by a later write.
Click **Compact resolved entries** to remove resolved timeline details. Active values and causal context remain.
The headless JSON summary reports `mv_timeline`, retained history, and compacted history counts.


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

## Sample output

The block below is real output from a deterministic run of every scenario. It
was produced with the `Core` module only, with no animation loop and no
browser. Reproduce it with the command below.

```
scenario            nodes  status       t(ms)     hops   dropped   steps
Line                8      converged    772       72     0         142
Ring                12     converged    750       120    0         236
Grid                30     converged    1295      564    0         1112
Random graph        16     converged    715       160    0         312
Healing partition   14     converged    1397      198    51        446
Churn               15     converged    731       152    4         309
Lossy link          14     converged    594       120    6         237
Crash and recover   12     converged    1815      269    24        540
Broken link         12     converged    2822      382    45        809
Grow-only counter   12     converged    3832      617    44        1281
Guest list          12     converged    3638      603    21        1228
Shared roster       12     converged    4219      688    36        1414
Bulletin board      12     converged    3688      601    36        1239
Service board       12     converged    3860      631    37        1298
Conflict board      12     converged    1225      183    9         369
Balance ledger      12     converged    3827      552    26        1126
```

The determinism check confirms the core is reproducible:

```
ring determinism: convergence_time equal = true
ring determinism: history equal          = true
ring determinism: event_log equal        = true
crash determinism: convergence_time equal = true
crash determinism: event_log equal        = true
cut determinism: convergence_time equal  = true
cut determinism: event_log equal         = true
counter determinism: convergence_time equal = true
counter determinism: counter_total equal  = true
counter determinism: event_log equal      = true
guest determinism: convergence_time equal = true
guest determinism: elements equal        = true
guest determinism: event_log equal        = true
roster determinism: convergence_time equal = true
roster determinism: elements equal        = true
roster determinism: event_log equal       = true
bulletin determinism: convergence_time equal = true
bulletin determinism: register value equal = true
bulletin determinism: event_log equal       = true
board determinism: convergence_time equal  = true
board determinism: map_fields equal        = true
board determinism: event_log equal         = true
conflict determinism: convergence_time equal = true
conflict determinism: values equal          = true
conflict determinism: event_log equal       = true
ledger determinism: convergence_time equal = true
ledger determinism: positive cells equal     = true
ledger determinism: negative cells equal     = true
ledger determinism: event_log equal           = true
```

Reproduce this output from a checkout with:

```
mix signal_garden.replay
```

The legacy script `mix run --no-start priv/sample.exs` prints the same table.
It also checks selected scenarios for repeatable output.

## Headless replay

Run any scenario from the command line. The replay tool drives the pure core
with no browser and no animation loop. It prints the outcome table above. Two
runs always produce identical output, which makes the tool a reproducibility
check for scripts and CI.

```
mix signal_garden.replay
mix signal_garden.replay ring
mix signal_garden.replay priv/scenarios/ring.json
```

The first command runs every built-in scenario. Pass a scenario id or a file
path to run a single scenario. Add an option to change the output:

| Option | Output |
| --- | --- |
| `--json` | One JSON document with a summary per scenario |
| `--trace` | The recent event trace as JSON |
| `--export-trace PATH` | The complete ordered trace and summary metadata |
| `--stream-export-trace PATH` | The complete trace with bounded replay memory |
| `--counterexample` | Compact evidence for one stalled scenario |
| `--export-counterexample PATH` | Write stalled evidence to a JSON file |
| `--verify-trace PATH` | Check a trace artifact against a fresh replay |
| `--verify-counterexample PATH` | Check stalled evidence against a fresh replay |
| `--compare left right` | Paired summaries, deltas, and recent traces as JSON |
| `--check` | A determinism check for one scenario |
| `--check-all` | A determinism check for every scenario |
| `--help` | Usage text |

A determinism check runs the scenario twice and compares the outcomes. It
prints one line per scenario. It exits non-zero when a run is not
reproducible. The CI workflow runs `--check-all` on every push.

Compare two scenarios from a shell or another script:

```
mix signal_garden.replay --compare ring cut
```

The command returns one JSON object with both summaries, right-minus-left
deltas, and the rolling trace for each scenario. Select a compact view with `jq`:

```
mix signal_garden.replay --compare ring cut | jq '{left: .left.id, right: .right.id, deltas: .deltas}'
{
  "left": "ring",
  "right": "cut",
  "deltas": {"convergence_time": 2072, "hops": 262, "dropped": 45, "steps": 573}
}
```

The trace remains limited to the core's most recent 80 events.

## Full trace export

The control room keeps 80 recent events. The replay task can export the complete ordered trace.

Run this command:

```text
mix signal_garden.replay --export-trace tmp/grid-trace.json grid
```

The task writes one JSON artifact and reports its event count.

```text
wrote tmp/grid-trace.json (564 events)
```

The artifact contains `format`, `scenario`, `summary`, `event_count`, and `events` fields.
The `events` field uses oldest-first order.

Use the artifact to compare event order with deterministic replay summaries.
The default interactive trace remains bounded.

## Streaming trace export

The bulk export keeps every event in memory. The streaming export writes each event during replay.

Run this command:

```text
mix signal_garden.replay --stream-export-trace tmp/grid-trace.json grid
```

The task prints one line:

```text
streamed tmp/grid-trace.json (564 events)
```

The artifact uses the same JSON shape as `--export-trace`.
Replay keeps the rolling window at 80 events.
Pass `--verify-trace` after a stream export to confirm event order and summary fields.

## Trace verification

The replay task can confirm that a stored artifact matches a fresh replay.

Run these commands:

```text
mix signal_garden.replay --export-trace tmp/grid-trace.json grid
mix signal_garden.replay --verify-trace tmp/grid-trace.json
```

A successful check prints one line:

```text
ok      grid (564 events, trace verified)
```

The task checks format, event count, event order, and summary fields.
It exits with a non-zero status when evidence was altered.
The CI workflow runs this check after each export step.

## Stalled counterexamples

The replay task can explain a permanent link cut or partition.

Use this command:

```text
mix signal_garden.replay --counterexample priv/scenarios/stalled.json
```

The output identifies isolated nodes, reachable nodes, barriers, and blocking events.

```json
{
  "status": "stalled",
  "isolated_nodes": [3, 4],
  "reached_nodes": [1, 2],
  "barriers": {"link_cuts": [[2, 3]]},
  "blocking_event_count": 20
}
```

Write the same evidence to a file:

```text
mix signal_garden.replay --export-counterexample tmp/stalled.json priv/scenarios/stalled.json
```

The evidence stays compact. It includes up to twelve blocking events.
Run the command again to reproduce the same stalled state.

## Counterexample verification

The replay task can confirm that stored stalled evidence matches a fresh replay.

Run these commands:

```text
mix signal_garden.replay --export-counterexample tmp/stalled.json priv/scenarios/stalled.json
mix signal_garden.replay --verify-counterexample tmp/stalled.json
```

A successful check prints one line:

```text
ok      stalled (20 blocking events, counterexample verified)
```

The task checks format, isolated nodes, barriers, and blocking events.
It exits with a non-zero status when evidence was altered.
The CI workflow runs this check after each counterexample export.

## Status model

PN-counter summaries include the signed balance, credit total, and debit total.

The control room shows a status pill. The status drives the run loop.

- **Ready**: a scenario is loaded and idle.
- **Running**: the loop advances logical time.
- **Paused**: the loop stopped and can resume.
- **Converged**: every node knows the latest value.
- **Stalled**: the event queue emptied before convergence.

A stalled run is a fault condition. It usually means a permanent partition
separated the origin from the rest of the network.

In counter mode, **Converged** means every node holds the final counter total.
The run cannot converge before every scheduled write is issued.

In OR-set mode, **Converged** means every node holds the current roster.
An unseen concurrent add remains until a later remove observes its tag.

In register mode, **Converged** means every node holds the latest write. The
run cannot converge before every scheduled notice is posted.

In map mode, **Converged** means every node holds the latest write of every
key. The run cannot converge before every scheduled status is set.

In MV-register mode, **Converged** means every node holds every visible branch.
A later write can replace branches that its writer has observed.

In PN-counter mode, **Converged** means every node holds both cell maps.
The balance equals credits minus debits.

## Crash and restart

A crash takes a node out of service. The node stops gossiping and forgets what
it knew. In-flight messages to it are dropped. The network cannot converge
while any node is down.

A restart returns the node to service. The node starts empty and re-joins the
gossip loop. It re-learns the latest state from its neighbours. Convergence
returns once every node is back up and informed.

The **Crash and recover** scenario demonstrates this flow. It crashes two nodes
mid-run and restarts them later. The convergence chart shows the informed count
dip while the nodes are down, then climb back to full coverage.

You can also crash and restart nodes by hand from the control room. Use the
**Node fault** box to pick a node, then crash or restart it while the run is
active. Replay a scenario file to reproduce the exact fault schedule on another
machine.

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

## Roadmap

Track milestone status, acceptance criteria, and verification commands in [ROADMAP.md](ROADMAP.md).

## License

See `LICENSE` for the terms of use.
