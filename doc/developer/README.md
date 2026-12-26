# Maintaining FitAgent

Scout parses the [root task index](../../README.md#tasks) for help.
The [user guide](../user/README.md) introduces agents to the workflow.
Keep task names, input descriptions and examples consistent across both.

## Execution and evidence

`workflow.rb` loads four task files under `lib/FitAgent/tasks/`.

| File | Responsibilities |
| --- | --- |
| `use_case.rb` | Own the worker Step, phase transitions, CLI arguments and result |
| `evaluation.rb` | Review with ChatAnalyst and bundle files |
| `agent_ask.rb` | Probe an agent and grade its response with the FitAgent persona |
| `trial.rb` | Select a response stream and apply the checks in `lib/FitAgent/trial.rb` |

Keep the rules on the evaluation Step. Changing rules must preserve the
worker job identity. A worker input such as `inference_limit` can change it.
See [execution and evaluation boundaries](ScenarioEvaluation.md) for
dependency overrides and the continuation contract.

The worker CLI appends to `main.chat`. Before launch, `use_case` records
the original byte count and SHA-256 digest in Step info. The trial verifies
the prefix and parses only the suffix. Preserve byte offsets for multibyte
text. `response_trial` reads the probe Step and `transcript_trial` reads
the whole supplied chat. All use Scout’s call pairing and status helpers.

## Worker environment

Use `FitAgent::Execution.sandbox(run)` for the worker directory.
It resolves `sandbox_name` against the current Step files and accepts
older runs with only `info[:sandbox]`. The latter remains available for
external consumers. Its default location is
`<job>.files/sandbox/` or `<job>.files/<repo-name>/` for a staged project.
The worker log is `<job>.files/log.txt`. The analysis Step owns its
`analysis.chat`. Keep review artifacts out of the worker inputs.

FitAgent scans `main.chat` and staged agents’ `start_chat` files for
`introduce` and `tool` entries. For missing workflows it searches
`FitAgent.libdir.workflows`, the parent of the checkout, the mapped
`workflows` directory and Scout’s configured workflow directory. Symlinks
can point outside the sandbox. Workflow autoinstall is disabled.

The worker runs with `SCOUT_NO_ASK_CACHE=recursive`, `ASK_PERSIST=false`
and `BWRAP_PATH=false`. A job directory alone does not enforce isolation.
FitAgent creates `var/cache/ask` and supplies a current-directory path map
when absent. It stages selected endpoint definitions from the launching Scout
environment and can replace a key line using `SCOUT_AI_<NAME>_KEY`.
Treat the whole sandbox as sensitive, especially in live link mode.

## Tests

Run `ruby test/run.rb` from the checkout for the Test::Unit suite, or
`ruby test/FitAgent/tasks/test_trials.rb` for the behavioural checks.
The trial integration test uses real Scout Steps and a simulated worker.
The suite needs git and rsync. Run each `examples/HelpDiscovery/test_*.rb`
in its own Ruby process. The campaign test uses a simulated worker and
the outcome test runs a known local fixture. No endpoint is required.

Use `ruby bin/replay.rb /path/to/campaign*.json` with extracted sibling
`.json.files` directories. This compares the recorded decisions without
executing drafts or replaying inference. For the frozen AGS cases run
`AGS_FILES=/path/to/AGS_suite.cf65b4239f2682e7087e634de6590d65.files ruby examples/AGS/test_transfer.rb`.
The native reader check documents a known loss of fields in case 08.

## Adding a Community experiment

1. Stage the reviewed parent, worker-visible instructions and agent suite in a
   preparation Step. Pass its directory to `use_case`. Give each attempt a
   distinct job name. Keep the parent immutable.
2. Start a case-specific outcome Step from `trial`. Read the worker via
   `trial.step(:use_case)`. Use `Review.write` to retain the normal task result
   and `Review.copy` for explicitly selected, trusted relative names.
   Use `Review.regular_file` before reading a worker file that must be local
   and free of symlink redirection.
3. Keep the proposal log with the cooperating worker. A guard may reject a
   batch before any output exists. `ExecutionPolicy` only implements the
   action selected by the caller. The caller defines the rules, safe
   observations, state transitions and feedback.
4. Keep role names, annotations, scoring, parent selection and promotion in
   the experiment. Use `Chat.provenance_graph` to discover delegation and
   check each selected transcript independently. Preserve a link from each
   report to the Step and stream it measured.

`Sandbox` owns local staging and process launch. `Execution` reads prompt
boundaries, acknowledged failures and changed outputs. The worker needs
a writable local directory, runnable tools and reachable workflow links.
Transport the Step files with the result. A bundle only includes selected
evidence and cannot reconstruct the entire working directory.
