# Maintaining FitAgent

Scout parses the [root task index](../../README.md#tasks) for help.
The [user guide](../user/README.md) introduces agents to the workflow.
Keep task names, input descriptions and examples consistent across both.

## Execution and evidence

`workflow.rb` loads three task files under `lib/FitAgent/tasks/`.

| File | Responsibilities |
| --- | --- |
| `use_case.rb` | Stage and run the worker, review with ChatAnalyst and bundle files |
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

Read `info[:sandbox]` for the worker directory. Its default location is
`<job>.files/sandbox/` or `<job>.files/<repo-name>/` for a staged project.
The worker log is `<job>.files/log.txt`. The analysis Step owns its
`analysis.chat`. Keep review artifacts out of the worker inputs.

FitAgent scans `main.chat` and staged agents’ `start_chat` files for
`introduce` and `tool` entries. For missing workflows it searches
`FITAGENT_ROOT/workflows`, the parent of `FITAGENT_ROOT`, the current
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
Live tests require `FITAGENT_LIVE_MODEL=1` and configured endpoints.

The historical catalogue tests use `examples/computeruse-patch/target.yaml`.
Tests requiring the older experimental tasks load `tasks/other.rb`
explicitly. Those tasks are outside the default workflow.
