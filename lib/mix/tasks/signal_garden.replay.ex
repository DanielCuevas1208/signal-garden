defmodule Mix.Tasks.SignalGarden.Replay do
  @shortdoc "Run scenarios headlessly and print a deterministic trace"

  @moduledoc """
  Replay Signal Garden scenarios from the command line.

  The task drives the pure `SignalGarden.Sim.Core` with no browser and no
  animation loop. A scenario can be a catalog id (for example `ring`) or a
  path to a scenario JSON file. Two runs of the same scenario always produce
  the same output, which makes the task a reproducible evidence tool.

  ## Usage

      mix signal_garden.replay
      mix signal_garden.replay ring
      mix signal_garden.replay priv/scenarios/ring.json
      mix signal_garden.replay --json
      mix signal_garden.replay --json ring
      mix signal_garden.replay --trace ring
      mix signal_garden.replay --export-trace tmp/ring-trace.json ring
      mix signal_garden.replay --stream-export-trace tmp/ring-trace.json ring
      mix signal_garden.replay --counterexample priv/scenarios/stalled.json
      mix signal_garden.replay --export-counterexample tmp/stalled.json priv/scenarios/stalled.json
      mix signal_garden.replay --verify-trace tmp/grid-trace.json
      mix signal_garden.replay --verify-counterexample tmp/stalled.json
      mix signal_garden.replay --compare ring cut
      mix signal_garden.replay --check ring
      mix signal_garden.replay --check-all

  With no arguments the task prints a summary table for every catalog
  scenario. Options:

    * `--json` - print summaries as one JSON document
    * `--trace` - print the recent event trace as JSON
    * `--export-trace PATH` - write the complete ordered trace to PATH
    * `--stream-export-trace PATH` - stream the trace with bounded replay memory
    * `--counterexample` - print compact evidence for a stalled scenario
    * `--export-counterexample PATH` - write stalled evidence to PATH
    * `--verify-trace PATH` - check a trace artifact against a fresh replay
    * `--verify-counterexample PATH` - check stalled evidence against a fresh replay
    * `--compare` - print paired summaries, metric deltas, and traces as JSON
    * `--check` - run a scenario twice and compare the outcomes
    * `--check-all` - run a determinism check for every catalog scenario
    * `--help` - print this help text

  The `--compare` option expects exactly two scenario ids or JSON file paths.

  The exit status is zero on success. A failed determinism check or a load
  error returns a non-zero exit status, which suits scripted checks.
  """

  use Mix.Task

  alias SignalGarden.Sim.Replay

  @switches [
    json: :boolean,
    trace: :boolean,
    export_trace: :string,
    stream_export_trace: :string,
    counterexample: :boolean,
    export_counterexample: :string,
    verify_trace: :string,
    verify_counterexample: :string,
    compare: :boolean,
    check: :boolean,
    check_all: :boolean,
    help: :boolean
  ]

  @aliases [h: :help]

  @impl true
  def run(args) do
    {opts, positional, invalid} = OptionParser.parse(args, strict: @switches, aliases: @aliases)

    if invalid != [] do
      Mix.shell().error("Unknown options: #{Enum.join(invalid, ", ")}")
      print_help()
      exit({:shutdown, 1})
    end

    cond do
      opts[:help] ->
        print_help()

      opts[:check_all] ->
        run_check_all()

      opts[:compare] ->
        run_compare(positional)

      opts[:check] ->
        run_check(positional)

      opts[:export_trace] ->
        run_export_trace(opts[:export_trace], positional)

      opts[:stream_export_trace] ->
        run_stream_export_trace(opts[:stream_export_trace], positional)

      opts[:counterexample] ->
        run_counterexample(positional)

      opts[:export_counterexample] ->
        run_export_counterexample(opts[:export_counterexample], positional)

      opts[:verify_trace] ->
        run_verify_trace(opts[:verify_trace])

      opts[:verify_counterexample] ->
        run_verify_counterexample(opts[:verify_counterexample])

      opts[:trace] ->
        run_trace(positional)

      opts[:json] ->
        run_json(positional)

      positional == [] ->
        run_table(:all)

      true ->
        run_table(positional)
    end
  rescue
    e in ArgumentError ->
      Mix.shell().error(e.message)
      exit({:shutdown, 1})
  end

  defp run_table(targets) do
    summaries =
      case targets do
        :all -> Replay.summaries()
        ids -> Enum.map(ids, &Replay.summarize(Replay.run(&1)))
      end

    IO.puts(column_row(["scenario", "nodes", "status", "t(ms)", "hops", "dropped", "steps"]))

    for summary <- summaries do
      IO.puts(summary_row(summary))
    end
  end

  defp run_json(targets) do
    summaries =
      case targets do
        [] -> Replay.summaries()
        ids -> Enum.map(ids, &Replay.summarize(Replay.run(&1)))
      end

    IO.puts(Jason.encode!(summaries, pretty: true))
  end

  defp run_compare([left, right]) do
    left
    |> Replay.compare(right)
    |> Jason.encode!(pretty: true)
    |> IO.puts()
  end

  defp run_compare(_targets) do
    raise ArgumentError, "--compare expects exactly two scenario ids or JSON file paths"
  end

  defp run_trace(targets) do
    trace =
      case targets do
        [target | _] -> Replay.event_trace(target)
        [] -> Replay.event_trace(:line)
      end

    IO.puts(Jason.encode!(trace, pretty: true))
  end

  defp run_export_trace(path, targets) do
    target =
      case targets do
        [] -> :line
        [target] -> target
        _ -> raise ArgumentError, "--export-trace accepts one scenario target"
      end

    case Replay.export_trace(target, path) do
      {:ok, event_count} ->
        IO.puts("wrote #{path} (#{event_count} events)")

      {:error, reason} ->
        raise ArgumentError, "cannot write trace #{inspect(path)}: #{inspect(reason)}"
    end
  end

  defp run_stream_export_trace(path, targets) do
    target =
      case targets do
        [] -> :line
        [target] -> target
        _ -> raise ArgumentError, "--stream-export-trace accepts one scenario target"
      end

    case Replay.stream_export_trace(target, path) do
      {:ok, event_count} ->
        IO.puts("streamed #{path} (#{event_count} events)")

      {:error, reason} ->
        raise ArgumentError, "cannot stream trace #{inspect(path)}: #{inspect(reason)}"
    end
  end

  defp run_counterexample([target]) do
    case Replay.counterexample(target) do
      {:ok, evidence} ->
        IO.puts(Jason.encode!(evidence, pretty: true))

      {:error, :not_stalled} ->
        raise ArgumentError, "scenario does not have an isolated counterexample"
    end
  end

  defp run_counterexample(_targets) do
    raise ArgumentError, "--counterexample expects exactly one scenario id or JSON file path"
  end

  defp run_export_counterexample(path, [target]) do
    case Replay.export_counterexample(target, path) do
      {:ok, event_count} ->
        IO.puts("wrote #{path} (#{event_count} blocking events)")

      {:error, :not_stalled} ->
        raise ArgumentError, "scenario does not have an isolated counterexample"

      {:error, reason} ->
        raise ArgumentError, "cannot write counterexample #{inspect(path)}: #{inspect(reason)}"
    end
  end

  defp run_export_counterexample(_path, _targets) do
    raise ArgumentError,
          "--export-counterexample expects one scenario id or JSON file path"
  end

  defp run_verify_trace(path) do
    case Replay.verify_trace(path) do
      {:ok, report} ->
        IO.puts("ok      #{report.scenario} (#{report.event_count} events, trace verified)")

      {:error, {:mismatch, report}} ->
        mismatched =
          for {field, value} <- report,
              field not in [:scenario, :event_count] and value == false,
              do: field

        Mix.shell().error("Trace verification failed (#{Enum.join(mismatched, ", ")}): #{path}")

        exit({:shutdown, 1})

      {:error, reason} ->
        raise ArgumentError, "cannot verify trace #{inspect(path)}: #{inspect(reason)}"
    end
  end

  defp run_verify_counterexample(path) do
    case Replay.verify_counterexample(path) do
      {:ok, report} ->
        IO.puts(
          "ok      #{report.scenario} (#{report.blocking_event_count} blocking events, counterexample verified)"
        )

      {:error, {:mismatch, report}} ->
        mismatched =
          for {field, value} <- report,
              field not in [:scenario, :blocking_event_count, :format] and value == false,
              do: field

        Mix.shell().error(
          "Counterexample verification failed (#{Enum.join(mismatched, ", ")}): #{path}"
        )

        exit({:shutdown, 1})

      {:error, :not_stalled} ->
        Mix.shell().error("Counterexample verification failed: scenario is not stalled: #{path}")
        exit({:shutdown, 1})

      {:error, reason} ->
        raise ArgumentError,
              "cannot verify counterexample #{inspect(path)}: #{inspect(reason)}"
    end
  end

  defp run_check(targets) do
    checks =
      case targets do
        [target | _] -> [Replay.determinism_check(target)]
        [] -> [Replay.determinism_check(:line)]
      end

    run_check_report(checks)
  end

  defp run_check_all do
    run_check_report(Replay.determinism_check_all())
  end

  defp run_check_report(checks) do
    failures =
      Enum.reduce(checks, [], fn check, acc ->
        mismatched =
          for {field, value} <- check,
              field not in [:scenario, :id] and value == false,
              do: field

        if mismatched == [] do
          IO.puts("ok      #{check.scenario} (run twice, identical)")
          acc
        else
          IO.puts("FAILED  #{check.scenario} (#{Enum.join(mismatched, ", ")})")
          [check.scenario | acc]
        end
      end)

    if failures == [] do
      :ok
    else
      Mix.shell().error("Determinism check failed for #{length(failures)} scenario(s).")
      exit({:shutdown, 1})
    end
  end

  defp print_help do
    Mix.shell().info(@moduledoc)
  end

  defp column_row(headers) do
    headers
    |> Enum.with_index()
    |> Enum.map_join("", fn {header, index} -> pad(header, width_for(index)) end)
    |> String.trim_trailing()
  end

  defp summary_row(summary) do
    fields = [
      summary.scenario,
      Integer.to_string(summary.nodes),
      Atom.to_string(summary.status),
      format_time(summary.convergence_time),
      Integer.to_string(summary.hops),
      Integer.to_string(summary.dropped),
      Integer.to_string(summary.steps)
    ]

    fields
    |> Enum.with_index()
    |> Enum.map_join("", fn {value, index} -> pad(value, width_for(index)) end)
    |> String.trim_trailing()
  end

  defp width_for(0), do: 22
  defp width_for(1), do: 8
  defp width_for(2), do: 14
  defp width_for(3), do: 10
  defp width_for(4), do: 8
  defp width_for(5), do: 11
  defp width_for(_), do: 6

  defp pad(value, width), do: String.pad_trailing(value, width)

  defp format_time(nil), do: "-"
  defp format_time(value) when is_integer(value), do: Integer.to_string(value)
end
