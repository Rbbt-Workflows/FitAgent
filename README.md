Run and evaluate Scout agents

Use FitAgent to inspect an agent’s tool calls, test a response against a
rubric, or run a complete assignment and review the work it leaves behind.

With Scout and Scout-AI installed, try the recorded example from this checkout.
It needs no endpoint.

```sh
scout workflow task workflow.rb transcript_trial \
  --transcript examples/trials/recovery.chat \
  --rules examples/trials/placement.json
```

The JSON result has `"matched":false`. The first write used `project` where
the rule required `tmp`. The agent corrected the location and validated the
draft. Only the first-write check failed. A failed check is a valid result,
so scripts should inspect `matched` even when the command succeeds.

Each completed `trial`, `response_trial` and `transcript_trial` Step also
writes the rules and source chat under `review/` in its Step files,
including failed checks. Use `--printpath` to obtain the Step result path.
Share the result and its adjacent `.files` directory together. For a use
case, boundary.json identifies the prefix excluded from scoring.
Response probes include the returned chat, which can omit the input
prompt. Check for sensitive content and local paths before sharing.

For a new assignment, start with `use_case`. Choose `trial` for deterministic
checks, `analyze` for a written review or `bundle` to collect evidence.
For a short response probe, start with `agent_ask` and choose `response_trial`
or `evaluate_agent`. Each downstream task can run its dependency for you.

- [Choose a task and prepare inputs](doc/user/README.md)
- [Write behavioural checks](doc/user/Trials.md)
- [Review or continue a specific execution](doc/user/ScenarioEvaluation.md)

# Tasks

## use_case
Run an assignment in a Scout job directory and return the worker’s answer as text.

Supply a directory containing `main.chat` and any supporting files as
`use_case`. Keep rubrics outside it. FitAgent rejects root-level
`analyze.chat` and `analysis.chat`. Choose the worker with `main_agent`
(default `MainAgent`) and its model configuration with `endpoint`.
An optional `agents` directory supplies local agent definitions.
Use `additional_endpoints` for named delegates. Only selected endpoint files are staged in copied sandboxes.

Supply `repo` to stage a project. The default `repo_mode` is `copy`.
Use `git` for a local clone or `link` only for intentional writes to a
live directory. See the [staging guide](doc/user/README.md#staging-a-project).

Set `inference_limit` to a positive number of main-agent rounds. The
default backend can execute several tools in the last round before it
stops. A checkpoint can leave the assignment unfinished. Find the
transcript at `main.chat` under the directory in the Step’s `sandbox`
info field and the worker log in `<job>.files/log.txt`.

If preparation, initialization, worker execution or result collection raises
a StandardError, the Step records `info[:failure]` and raises ScoutException.
Explicit cancellation propagates. The record includes the original class,
message, backtrace, phase and job. A subprocess exit preserves the process
exception and log. An agent can report its own phase and exception in
`agent-failure.json` in the sandbox. Without that evidence the harness
only knows the worker failed. Use a new job name for another attempt.

The `trial`, `analyze` and `bundle` dependencies accept recorded execution
failures through Scout's canfail option. Evaluator errors propagate.
Review logs and failure messages for secrets before sharing.

## trial
Check the new tool calls from a `use_case` execution and return a JSON report.

Supply the worker inputs and an external `rules` file. The report identifies
the source Step, the observed ending (`stop`), the overall match (`matched`),
individual `checks` and a `calls` index. Message offsets start at zero in
the appended response. Earlier calls in the input chat do not count.

For a failed run, `stop` is `execution_failed` and `matched` is null.
The Step files retain failure.json, available logs and partial output.
Checks on partial messages are diagnostic. An empty list means no calls
were assessed. The [recovery example](examples/HelpDiscovery/README.md)
shows how to apply policies during execution and score artifacts separately.

Checks run after execution and cannot block actions. A rule can match a
partial run. Use [the rule guide](doc/user/Trials.md) to interpret results.
If the original prompt changed or the run predates prompt tracking, use
`transcript_trial` with a verified response-only extract.

## analyze
Ask ChatAnalyst to review a `use_case` execution and return a Markdown assessment.

Supply the worker inputs or reuse a completed Step. Nonblank `instructions`
take priority over an external `evaluation` chat file. With neither, the
analyst reviews success, tool use, token use and delegation. Use
`endpoint_analyst` to select the reviewer independently of the worker’s
`endpoint`. The optional `experiment` label distinguishes analysis jobs.

The analyst can follow job provenance from the original sandbox. Its
conversation is saved in `<job>.files/analysis.chat`.

When a worker fails, the analyst receives available evidence and is asked
to assess partial work separately. If no work was captured, the Step
reports that competence is unassessed without calling the analyst.

## bundle
Collect a run’s answer, log, selected files and optional analysis and return an array of file paths.

Supply `use_case` and `analyze` inputs. By default the task requests an
analysis, which can incur inference costs. Enable `skip_analysis` to omit
the review. The worker still runs unless Scout can reuse its Step.

For failed runs the bundle records failure.json, available logs and
partial.txt when present. It can collect artifacts even without a worker
report. Sandbox collection skips symbolic links and etc/AI directories.

For successful runs the bundle holds `use_case.md`, `log.txt`, selected sandbox files under
`files/` and, when available, `analyze.md` and `analysis.chat`. Explicit
execution and analysis dependencies must refer to the same run. Inspect
the files for sensitive content before sharing. For continuation use the
[original sandbox](doc/user/ScenarioEvaluation.md#continue-a-project).

## agent_ask
Probe an agent with a supplied Scout chat and return its response as a chat.

Choose a named `agent` or omit it for the default model. Supply `chat` in
Scout chat-file format and optionally add `doctrine` as a system message.
The agent uses its own starting instructions. The probe filters
`agent`, `system` and `tool` roles from the messages it follows.

On the default backend, tool calls can execute before the first response
returns. Use a disposable working environment for agents that can write.

## response_trial
Check the response from `agent_ask` against an external JSON `rules` file and return a JSON report.

Supply `chat` and optional `agent` and `doctrine` inputs as for `agent_ask`.
The report uses the same `source`, `stop`, `matched`, `checks` and `calls`
fields as `trial`. Its offsets refer to the probe result. Changing the
rules lets you reassess the same response without asking a reviewer.

## evaluate_agent
Ask the FitAgent evaluator to grade an `agent_ask` response and return the evaluation as a chat.

Supply the probe inputs and the path to a readable rubric file as
`rubric`. The evaluator receives the assignment, the rubric and the probe
response. It runs with its workflow detached. Use `response_trial` instead
when call patterns alone determine the verdict.

## transcript_trial
Check a recorded Scout chat against a JSON rules file and return a report without inference.

Supply a response-only chat file as `transcript` and a nonempty JSON array
of checks as `rules`. Every recorded call in the file counts, including
calls in examples or earlier turns. The result identifies the input file
in `source` and reports `stop`, `matched`, `checks` and `calls`. The
[worked example](doc/user/Trials.md#try-a-recorded-recovery) illustrates
how an initial mistake and its correction appear together.

# Development

See the [developer guide](doc/developer/README.md) for staging, evaluation
boundaries and test commands.
