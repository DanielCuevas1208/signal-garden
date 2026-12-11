defmodule SignalGarden.Sim.Replay do
  @moduledoc """
  Drive scenarios to completion with no browser and no animation loop.

  The headless replay tool is the evidence side of Signal Garden. It runs a
  scenario through the pure `SignalGarden.Sim.Core` and reports the outcome.
  The same scenario always produces the same summary and the same event trace,
  so a machine can prove a run is reproducible.

  The `Mix.Tasks.SignalGarden.Replay` task wraps this module for the command
  line. The module itself stays free of `IO`, `Mix`, and process state, which
  keeps it fast and testable.
  """

  alias SignalGarden.{Scenarios, Sim.Core, Sim.Scenario}

  @budget_events 200
  @max_batches 10_000
  @counterexample_events 200
  @counterexample_event_limit 12

  @type summary :: %{
          scenario: String.t(),
          description: String.t(),
          id: atom(),
          mode: Core.mode(),
          nodes: pos_integer(),
          latest_value: binary() | number() | nil,
          status: Core.status(),
          convergence_time: non_neg_integer() | nil,
          hops: non_neg_integer(),
          dropped: non_neg_integer(),
          steps: non_neg_integer(),
          counter_total: non_neg_integer(),
          pn_counter_total: integer(),
          pn_positive_total: non_neg_integer(),
          pn_negative_total: non_neg_integer(),
          pn_adjustments: non_neg_integer(),
          set_size: non_neg_integer(),
          orset_size: non_neg_integer(),
          orset_adds: non_neg_integer(),
          orset_removes: non_neg_integer(),
          orset_elements: [binary() | number()],
          register_value: binary() | number() | nil,
          mv_writes: non_neg_integer(),
          mv_conflicts: non_neg_integer(),
          mv_values: [binary() | number()],
          mv_timeline: [map()],
          mv_history_retained: non_neg_integer(),
          mv_history_compacted: non_neg_integer(),
          map_writes: non_neg_integer(),
          map_size: non_neg_integer(),
          map_fields: [map()]
        }

  @type event :: map()

  @type trace_artifact :: %{
          format: 1,
          scenario: map(),
          summary: summary(),
          event_count: non_neg_integer(),
          events: [event()]
        }

  @type verify_trace :: %{
          scenario: String.t(),
          event_count: non_neg_integer(),
          format: boolean(),
          event_count_match: boolean(),
          event_order: boolean(),
          summary: boolean()
        }

  @type verify_counterexample :: %{
          scenario: String.t(),
          blocking_event_count: non_neg_integer(),
          format: boolean(),
          status: boolean(),
          isolated_nodes: boolean(),
          reached_nodes: boolean(),
          barriers: boolean(),
          blocking_events: boolean(),
          blocking_event_count_match: boolean(),
          replay_metadata: boolean()
        }

  @type counterexample :: %{
          format: 1,
          scenario: %{id: atom(), name: String.t(), mode: Core.mode(), seed: integer()},
          status: :stalled,
          replay_status: Core.status(),
          replay_steps: non_neg_integer(),
          isolated_nodes: [pos_integer()],
          reached_nodes: [pos_integer()],
          barriers: %{
            partitions: list(%{node: pos_integer(), group: integer()}),
            link_cuts: list([pos_integer()])
          },
          blocking_event_count: non_neg_integer(),
          blocking_events: [event()]
        }

  @type check :: %{
          scenario: String.t(),
          id: atom(),
          convergence_time: boolean(),
          latest_value: boolean(),
          hops: boolean(),
          dropped: boolean(),
          steps: boolean(),
          history: boolean(),
          event_log: boolean(),
          mv_entries: boolean(),
          mv_context: boolean(),
          mv_timeline: boolean(),
          mv_history_retained: boolean(),
          mv_history_compacted: boolean(),
          mv_values: boolean(),
          map_fields: boolean(),
          pn_counter: boolean(),
          pn_positive: boolean(),
          pn_negative: boolean()
        }

  @type comparison :: %{
          left: summary(),
          right: summary(),
          deltas: %{
            convergence_time: integer() | nil,
            hops: integer(),
            dropped: integer(),
            steps: integer()
          },
          traces: %{left: [event()], right: [event()]}
        }

  @doc """
  Run a scenario to completion and return the final core state.

  Accepts a `%Scenario{}` struct, a catalog id atom or string (for example
  `:ring` or `"ring"`), or a path to a scenario file. A string that does not
  match a catalog id is treated as a file path.
  """
  @spec run(Scenario.t() | atom() | String.t() | Path.t()) :: Core.t()
  def run(%Scenario{} = scenario), do: run_to_completion(scenario)

  def run(id) when is_atom(id), do: run(fetch_or_raise(id))

  def run(target) when is_binary(target) do
    scenario = resolve_or_raise(target)
    run(scenario)
  end

  @doc "Run every catalog scenario to completion."
  @spec run_all() :: [Core.t()]
  def run_all, do: Enum.map(Scenarios.catalog(), &run_to_completion/1)

  @doc "Build a summary map from a completed core state."
  @spec summarize(Core.t()) :: summary()
  def summarize(%Core{} = core) do
    %{
      scenario: core.scenario.name,
      description: core.scenario.description,
      id: core.scenario.id,
      mode: core.scenario.mode,
      latest_value: core.latest.value,
      nodes: map_size(core.nodes),
      status: core.status,
      convergence_time: core.convergence_time,
      hops: core.hops,
      dropped: core.dropped,
      steps: core.steps,
      counter_total: core.increments_total,
      pn_counter_total: core.pn_adjustments_total,
      pn_positive_total: pn_total(core.pn_counter.positive),
      pn_negative_total: pn_total(core.pn_counter.negative),
      pn_adjustments: core.pn_adjustments_issued,
      set_size: MapSet.size(core.elements),
      orset_size: MapSet.size(core.orset_elements),
      orset_adds: core.orset_adds_issued,
      orset_removes: core.orset_removes_issued,
      orset_elements: Enum.sort(MapSet.to_list(core.orset_elements)),
      register_value: core.register_value,
      mv_writes: core.writes_issued,
      mv_conflicts: map_size(core.mv_entries),
      mv_values:
        SignalGarden.Sim.MultiValueRegister.values(%{
          entries: core.mv_entries,
          context: core.mv_context
        }),
      mv_timeline: mv_timeline(core),
      mv_history_retained: map_size(core.mv_history),
      mv_history_compacted: MapSet.size(core.mv_compacted),
      map_writes: core.writes_issued,
      map_size: map_size(core.map_fields),
      map_fields: summarize_map_fields(core.map_fields)
    }
  end

  defp summarize_map_fields(fields) do
    fields
    |> Enum.sort_by(fn {key, _field} -> key end)
    |> Enum.map(fn {key, %{value: value, version: version}} ->
      %{key: key, value: value, version: version}
    end)
  end

  defp pn_total(cells), do: cells |> Map.values() |> Enum.sum()

  defp delta(left, right) when is_integer(left) and is_integer(right), do: right - left
  defp delta(_left, _right), do: nil

  defp mv_timeline(%Core{} = core) do
    SignalGarden.Sim.MultiValueRegister.timeline(%{
      entries: core.mv_entries,
      context: core.mv_context,
      history: core.mv_history,
      compacted: core.mv_compacted
    })
  end

  @doc "Summaries for every catalog scenario, in catalog order."
  @spec summaries() :: [summary()]
  def summaries, do: Enum.map(run_all(), &summarize/1)

  @doc "Run two targets and return their summaries, metric deltas, and traces."
  @spec compare(
          Scenario.t() | atom() | String.t() | Path.t(),
          Scenario.t() | atom() | String.t() | Path.t()
        ) :: comparison()
  def compare(left, right) do
    left_core = run(left)
    right_core = run(right)
    left_summary = summarize(left_core)
    right_summary = summarize(right_core)

    %{
      left: left_summary,
      right: right_summary,
      deltas: %{
        convergence_time: delta(left_summary.convergence_time, right_summary.convergence_time),
        hops: right_summary.hops - left_summary.hops,
        dropped: right_summary.dropped - left_summary.dropped,
        steps: right_summary.steps - left_summary.steps
      },
      traces: %{
        left: recent_trace(left_core),
        right: recent_trace(right_core)
      }
    }
  end

  @doc """
  The recent event trace for a scenario, oldest first.

  The core keeps a rolling window of the most recent events. Each event is a
  plain map with a `t` clock and a `kind`. Fault events also carry the node
  and the increment amount where relevant.
  """
  @spec event_trace(Scenario.t() | atom() | String.t() | Path.t()) :: [event()]
  def event_trace(target), do: target |> run() |> recent_trace()

  @doc """
  Return the complete ordered event trace for a scenario.

  This opt-in path keeps the interactive rolling window unchanged.
  """
  @spec full_event_trace(Scenario.t() | atom() | String.t() | Path.t()) :: [event()]
  def full_event_trace(target), do: target |> full_core() |> full_trace()

  @doc """
  Build a portable trace artifact with deterministic summary metadata.
  """
  @spec trace_artifact(Scenario.t() | atom() | String.t() | Path.t()) :: trace_artifact()
  def trace_artifact(target) do
    core = full_core(target)
    events = full_trace(core)

    %{
      format: 1,
      scenario: scenario_metadata(core.scenario),
      summary: summarize(core),
      event_count: length(events),
      events: events
    }
  end

  @doc "Write a complete ordered trace artifact as formatted JSON."
  @spec export_trace(Scenario.t() | atom() | String.t() | Path.t(), Path.t()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def export_trace(target, path) when is_binary(path) do
    artifact = trace_artifact(target)

    with :ok <- File.mkdir_p(Path.dirname(path)),
         {:ok, json} <- Jason.encode(artifact, pretty: true),
         :ok <- File.write(path, json <> "\n") do
      {:ok, artifact.event_count}
    end
  end

  @doc """
  Write a trace artifact while retaining only a rolling in-memory window.

  Each event is written as JSON during replay. The rolling window stays at the
  default log size, so export memory does not grow with trace length.
  """
  @spec stream_export_trace(Scenario.t() | atom() | String.t() | Path.t(), Path.t()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def stream_export_trace(target, path) when is_binary(path) do
    scenario = resolve_target(target)

    with :ok <- File.mkdir_p(Path.dirname(path)),
         {:ok, device} <- File.open(path, [:write, :utf8]) do
      try do
        stream_state = stream_writer_open(device, scenario)
        sink = stream_writer_sink(stream_state)
        core = scenario |> Core.new(event_sink: sink) |> run_to_completion_from_core()
        {:ok, event_count} = stream_writer_close(stream_state, device, core)
        {:ok, event_count}
      after
        File.close(device)
      end
    end
  end

  @doc """
  Check a trace artifact against a fresh deterministic replay.

  The function validates `format`, event order, event count, and summary fields.
  It returns `{:error, {:mismatch, report}}` when stored evidence differs.
  """
  @spec verify_trace(Path.t()) :: {:ok, verify_trace()} | {:error, term()}
  def verify_trace(path) when is_binary(path) do
    with {:ok, json} <- File.read(path),
         {:ok, stored} <- Jason.decode(json),
         {:ok, scenario_id} <- artifact_scenario_id(stored),
         :ok <- artifact_format_ok(stored),
         :ok <- artifact_events_ok(stored) do
      fresh = trace_artifact(scenario_id)
      report = verify_trace_report(stored, fresh)

      if verify_trace_ok?(report) do
        {:ok, report}
      else
        {:error, {:mismatch, report}}
      end
    end
  end

  @doc "Return compact evidence for a run blocked by a permanent barrier."
  @spec counterexample(Scenario.t() | atom() | String.t() | Path.t()) ::
          {:ok, counterexample()} | {:error, :not_stalled}
  def counterexample(target) do
    core = target |> resolve_target() |> run_for_counterexample()
    isolated_nodes = isolated_nodes(core)

    if isolated_nodes == [] do
      {:error, :not_stalled}
    else
      blocking_events =
        core
        |> full_trace()
        |> Enum.filter(&blocking_event?/1)

      {:ok,
       %{
         format: 1,
         scenario: scenario_metadata(core.scenario),
         status: :stalled,
         replay_status: core.status,
         replay_steps: core.steps,
         isolated_nodes: isolated_nodes,
         reached_nodes: core.informed |> MapSet.to_list() |> Enum.sort(),
         barriers: %{
           partitions:
             core.partitions
             |> Enum.sort()
             |> Enum.map(fn {node, group} -> %{node: node, group: group} end),
           link_cuts:
             core.link_cuts
             |> MapSet.to_list()
             |> Enum.sort()
             |> Enum.map(fn {a, b} -> [a, b] end)
         },
         blocking_event_count: length(blocking_events),
         blocking_events: Enum.take(blocking_events, @counterexample_event_limit)
       }}
    end
  end

  @doc "Write compact stalled-run evidence as formatted JSON."
  @spec export_counterexample(
          Scenario.t() | atom() | String.t() | Path.t(),
          Path.t()
        ) :: {:ok, non_neg_integer()} | {:error, term()}
  def export_counterexample(target, path) when is_binary(path) do
    with {:ok, evidence} <- counterexample(target),
         :ok <- File.mkdir_p(Path.dirname(path)),
         {:ok, json} <- Jason.encode(evidence, pretty: true),
         :ok <- File.write(path, json <> "\n") do
      {:ok, evidence.blocking_event_count}
    end
  end

  @doc """
  Check a counterexample artifact against a fresh stalled replay.

  The function validates `format`, barrier fields, isolated nodes, and the
  stored blocking events. It returns `{:error, {:mismatch, report}}` when
  evidence differs.
  """
  @spec verify_counterexample(Path.t()) ::
          {:ok, verify_counterexample()} | {:error, term()}
  def verify_counterexample(path) when is_binary(path) do
    with {:ok, json} <- File.read(path),
         {:ok, stored} <- Jason.decode(json),
         :ok <- artifact_format_ok(stored),
         :ok <- artifact_counterexample_ok(stored),
         {:ok, target} <- artifact_replay_target(stored),
         {:ok, fresh} <- counterexample(target) do
      report = verify_counterexample_report(stored, fresh)

      if verify_counterexample_ok?(report) do
        {:ok, report}
      else
        {:error, {:mismatch, report}}
      end
    else
      {:error, :not_stalled} -> {:error, :not_stalled}
      other -> other
    end
  end

  @doc """
  Run a scenario twice and compare the outcomes.

  Returns a map with one boolean per compared field. A false field means the
  run is not reproducible, which is a bug in the core or the scenario.
  """
  @spec determinism_check(Scenario.t() | atom() | String.t()) :: check()
  def determinism_check(%Scenario{} = scenario) do
    a = run_to_completion(scenario)
    b = run_to_completion(scenario)

    %{
      scenario: scenario.name,
      id: scenario.id,
      convergence_time: a.convergence_time == b.convergence_time,
      latest_value: a.latest == b.latest,
      hops: a.hops == b.hops,
      dropped: a.dropped == b.dropped,
      steps: a.steps == b.steps,
      history: a.history == b.history,
      event_log: a.event_log == b.event_log,
      orset_elements: a.orset_elements == b.orset_elements,
      mv_entries: a.mv_entries == b.mv_entries,
      mv_context: a.mv_context == b.mv_context,
      mv_timeline: mv_timeline(a) == mv_timeline(b),
      mv_history_retained: map_size(a.mv_history) == map_size(b.mv_history),
      mv_history_compacted: a.mv_compacted == b.mv_compacted,
      mv_values:
        SignalGarden.Sim.MultiValueRegister.values(%{
          entries: a.mv_entries,
          context: a.mv_context
        }) ==
          SignalGarden.Sim.MultiValueRegister.values(%{
            entries: b.mv_entries,
            context: b.mv_context
          }),
      map_fields: a.map_fields == b.map_fields,
      pn_counter: a.pn_counter == b.pn_counter,
      pn_positive: a.pn_counter.positive == b.pn_counter.positive,
      pn_negative: a.pn_counter.negative == b.pn_counter.negative
    }
  end

  def determinism_check(id) when is_atom(id), do: determinism_check(fetch(id))

  def determinism_check(target) when is_binary(target) do
    determinism_check(resolve_or_raise(target))
  end

  @doc "Run a determinism check for every catalog scenario."
  @spec determinism_check_all() :: [check()]
  def determinism_check_all, do: Enum.map(Scenarios.catalog(), &determinism_check/1)

  @doc "Read and decode a scenario file as a tagged result."
  @spec scenario_from_file(Path.t()) :: {:ok, Scenario.t()} | {:error, term()}
  def scenario_from_file(path) when is_binary(path) do
    with {:ok, json} <- File.read(path),
         {:ok, scenario} <- SignalGarden.Sim.ScenarioCodec.decode(json) do
      {:ok, scenario}
    end
  end

  defp resolve_target(%Scenario{} = scenario), do: scenario
  defp resolve_target(id) when is_atom(id), do: fetch_or_raise(id)
  defp resolve_target(target) when is_binary(target), do: resolve_or_raise(target)

  defp fetch_or_raise(id) do
    case Scenarios.fetch(id) do
      nil -> raise ArgumentError, "unknown scenario id: #{inspect(id)}"
      scenario -> scenario
    end
  end

  defp resolve_or_raise(target) do
    case id_from_string(target) do
      {:ok, scenario} ->
        scenario

      :error ->
        case scenario_from_file(target) do
          {:ok, scenario} ->
            scenario

          {:error, :enoent} ->
            raise ArgumentError,
                  "not a catalog id and the file does not exist: #{inspect(target)}"

          {:error, reason} ->
            raise ArgumentError, "cannot load scenario: #{format_error(reason)}"
        end
    end
  end

  defp id_from_string(target) do
    case Enum.find(Scenarios.catalog(), fn scenario -> Atom.to_string(scenario.id) == target end) do
      nil -> :error
      scenario -> {:ok, scenario}
    end
  end

  @doc "Load a scenario by id, raising for unknown ids."
  @spec fetch(atom()) :: Scenario.t()
  def fetch(id) when is_atom(id), do: fetch_or_raise(id)

  # ---------------------------------------------------------------------------
  # internal
  # ---------------------------------------------------------------------------

  defp full_core(target), do: target |> resolve_target() |> run_to_completion(trace: :full)

  defp run_for_counterexample(%Scenario{} = scenario) do
    core =
      scenario
      |> Core.new(trace: :full)
      |> Core.command({:set_status, :running})

    {core, _processed} = Core.step(core, @counterexample_events)
    core
  end

  defp run_to_completion(%Scenario{} = scenario, opts \\ []) do
    scenario
    |> Core.new(opts)
    |> run_to_completion_from_core()
  end

  defp run_to_completion_from_core(%Core{} = core) do
    core
    |> Core.command({:set_status, :running})
    |> then(fn state ->
      Enum.reduce_while(1..@max_batches//1, state, fn _, acc ->
        {acc, _} = Core.step(acc, @budget_events)

        if acc.status in [:converged, :exhausted] do
          {:halt, acc}
        else
          {:cont, acc}
        end
      end)
    end)
  end

  defp stream_writer_open(device, %Scenario{} = scenario) do
    scenario_json = Jason.encode!(scenario_metadata(scenario))

    IO.write(device, "{\"format\":1,\"scenario\":")
    IO.write(device, scenario_json)
    IO.write(device, ",\"events\":[")

    %{device: device, first?: :atomics.new(1, []), count: :atomics.new(1, [])}
  end

  defp stream_writer_sink(%{device: device, first?: first?, count: count}) do
    fn entry ->
      :atomics.add(count, 1, 1)

      json = entry |> normalize_event() |> Jason.encode!()

      prefix = if(:atomics.exchange(first?, 1, 1) == 0, do: "", else: ",")

      IO.write(device, prefix <> json)
    end
  end

  defp stream_writer_close(%{count: count}, device, %Core{} = core) do
    event_count = :atomics.get(count, 1)
    summary = Jason.encode!(summarize(core))
    IO.write(device, "],\"event_count\":#{event_count},\"summary\":")
    IO.write(device, summary)
    IO.write(device, "}\n")
    {:ok, event_count}
  end

  defp full_trace(%Core{full_event_log: events}) when is_list(events) do
    events
    |> Enum.reverse()
    |> Enum.map(&normalize_event/1)
  end

  defp scenario_metadata(%Scenario{} = scenario) do
    %{
      id: scenario.id,
      name: scenario.name,
      mode: scenario.mode,
      seed: scenario.seed
    }
  end

  defp blocking_event?(%{kind: kind}) when kind in [:dropped_cut, :dropped_partition], do: true
  defp blocking_event?(_event), do: false

  defp isolated_nodes(%Core{} = core) do
    reachable = reachable_nodes(core, [core.origin], MapSet.new())

    core.topology.nodes
    |> Enum.reject(&MapSet.member?(reachable, &1))
    |> Enum.sort()
  end

  defp reachable_nodes(_core, [], visited), do: visited

  defp reachable_nodes(core, [node | rest], visited) do
    if MapSet.member?(visited, node) do
      reachable_nodes(core, rest, visited)
    else
      neighbours =
        core.topology.adjacency
        |> Map.get(node, [])
        |> Enum.reject(&barrier?(core, node, &1))

      reachable_nodes(core, neighbours ++ rest, MapSet.put(visited, node))
    end
  end

  defp barrier?(core, from, to) do
    partitioned = Map.get(core.partitions, from, 0) != Map.get(core.partitions, to, 0)
    cut = MapSet.member?(core.link_cuts, edge_key(from, to))
    partitioned or cut
  end

  defp edge_key(a, b), do: if(a <= b, do: {a, b}, else: {b, a})

  defp recent_trace(%Core{} = core) do
    core.event_log
    |> Enum.reverse()
    |> Enum.map(&normalize_event/1)
  end

  defp normalize_event(%{kind: kind} = entry) do
    base = %{t: entry.t, kind: kind, from: entry.from, to: entry.to, partition: entry.partition}

    base =
      if Map.has_key?(entry, :cut) do
        Map.put(base, :cut, entry.cut)
      else
        base
      end

    case kind do
      :increment -> Map.put(base, :amount, entry.amount)
      :adjusted -> Map.put(base, :amount, entry.amount)
      :added -> Map.put(base, :element, entry.element)
      :removed -> Map.put(base, :element, entry.element)
      :wrote -> Map.put(base, :value, entry.value)
      :put -> Map.merge(base, %{key: entry.key, value: entry.value})
      _ -> base
    end
  end

  defp format_error(%File.Error{reason: reason, path: path}), do: "#{reason}: #{path}"
  defp format_error({:invalid_json, _}), do: "the file is not valid JSON"
  defp format_error({:missing_format, _}), do: "the file is missing a format version"
  defp format_error({:unsupported_format, version}), do: "unsupported format version #{version}"
  defp format_error(reason), do: inspect(reason)

  defp artifact_scenario_id(%{"scenario" => %{"id" => id}}) when is_binary(id) do
    artifact_replay_target(%{"scenario" => %{"id" => id}})
  end

  defp artifact_scenario_id(_), do: {:error, :missing_scenario}

  defp artifact_replay_target(%{"scenario" => %{"id" => id}}) when is_binary(id) do
    case Enum.find(Scenarios.catalog(), &(Atom.to_string(&1.id) == id)) do
      %Scenario{id: scenario_id} ->
        {:ok, scenario_id}

      nil ->
        path = Path.join([:code.priv_dir(:signal_garden), "scenarios", "#{id}.json"])

        if File.exists?(path) do
          {:ok, path}
        else
          {:error, :unknown_scenario}
        end
    end
  end

  defp artifact_replay_target(_), do: {:error, :missing_scenario}

  defp artifact_format_ok(%{"format" => 1}), do: :ok
  defp artifact_format_ok(%{"format" => version}), do: {:error, {:unsupported_format, version}}
  defp artifact_format_ok(_), do: {:error, :missing_format}

  defp artifact_events_ok(%{"events" => events, "event_count" => count})
       when is_list(events) and is_integer(count) and count == length(events),
       do: :ok

  defp artifact_events_ok(%{"events" => events}) when is_list(events),
    do: {:error, :event_count_mismatch}

  defp artifact_events_ok(_), do: {:error, :missing_events}

  defp verify_trace_report(stored, fresh) do
    stored_events = Map.fetch!(stored, "events")
    fresh_events = Jason.decode!(Jason.encode!(fresh.events))
    stored_summary = Map.fetch!(stored, "summary")
    fresh_summary = Jason.decode!(Jason.encode!(fresh.summary))
    count = Map.fetch!(stored, "event_count")

    %{
      scenario: fresh.scenario.id |> Atom.to_string(),
      event_count: count,
      format: true,
      event_count_match: count == fresh.event_count,
      event_order: stored_events == fresh_events,
      summary: stored_summary == fresh_summary
    }
  end

  defp verify_trace_ok?(report) do
    report.format and report.event_count_match and report.event_order and report.summary
  end

  defp artifact_counterexample_ok(%{
         "status" => "stalled",
         "isolated_nodes" => isolated,
         "reached_nodes" => reached,
         "barriers" => barriers,
         "blocking_event_count" => count,
         "blocking_events" => events,
         "replay_status" => _,
         "replay_steps" => steps
       })
       when is_list(isolated) and is_list(reached) and is_map(barriers) and is_integer(count) and
              count >= 0 and is_list(events) and is_integer(steps) and steps >= 0,
       do: :ok

  defp artifact_counterexample_ok(%{"status" => status}) when status != "stalled",
    do: {:error, :invalid_status}

  defp artifact_counterexample_ok(_), do: {:error, :missing_counterexample_fields}

  defp verify_counterexample_report(stored, fresh) do
    fresh_json = Jason.decode!(Jason.encode!(fresh))

    count = Map.fetch!(stored, "blocking_event_count")

    %{
      scenario: fresh.scenario.id |> Atom.to_string(),
      blocking_event_count: count,
      format: true,
      status: Map.fetch!(stored, "status") == "stalled",
      isolated_nodes: stored["isolated_nodes"] == fresh_json["isolated_nodes"],
      reached_nodes: stored["reached_nodes"] == fresh_json["reached_nodes"],
      barriers: stored["barriers"] == fresh_json["barriers"],
      blocking_events: stored["blocking_events"] == fresh_json["blocking_events"],
      blocking_event_count_match: count == fresh.blocking_event_count,
      replay_metadata:
        stored["replay_status"] == fresh_json["replay_status"] and
          stored["replay_steps"] == fresh_json["replay_steps"]
    }
  end

  defp verify_counterexample_ok?(report) do
    report.status and report.isolated_nodes and report.reached_nodes and report.barriers and
      report.blocking_events and report.blocking_event_count_match and report.replay_metadata
  end
end
