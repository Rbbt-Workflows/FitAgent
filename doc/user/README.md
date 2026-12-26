# Choosing a FitAgent task

For an existing transcript, start with `transcript_trial`. For a new
assignment, start with `use_case` or call the evaluation task directly
and let Scout create its worker dependency.

| Question | Task | Supply |
| --- | --- | --- |
| What did the worker do in a project? | `use_case` | Case directory, worker and endpoint |
| Did the worker follow a procedure? | `trial` | Worker inputs and external JSON rules |
| Why did the run succeed or fail? | `analyze` | Worker inputs and optional review instructions |
| What can I send for review? | `bundle` | Run inputs and optional analysis settings |
| How does an agent respond to a prompt? | `agent_ask` | Scout chat text and optional agent and doctrine |
| Did that response contain the expected calls? | `response_trial` | Probe inputs and external JSON rules |
| How well does the response satisfy my rubric? | `evaluate_agent` | Probe inputs and rubric path |
| Can I score a saved response offline? | `transcript_trial` | Transcript and rules paths |

## Inspect an existing response

From the checkout, pass `examples/trials/recovery.chat` as `transcript` and
`examples/trials/placement.json` as `rules` to `transcript_trial`.
Look for `matched: false` and the failed first check at message zero.
The three calls show a failed write, a successful retry and validation.
See [behavioural trials](Trials.md) for the command and rule vocabulary.

## Run and review an assignment

Prepare a case directory with `main.chat` and worker-visible data. Keep
the analyst chat and rules outside the case, suite and target project.
Set `CASE` to the case directory, `SUITE` to the directory containing the
agent folders, `WORKER` to one of their names and `ENDPOINT` to a configured
endpoint. Set `RULES` to the absolute path of your JSON checks.

```sh
RUN=$(scout workflow task workflow.rb use_case --jobname example-r1 \
  --use_case "$CASE" --agents "$SUITE" --main_agent "$WORKER" \
  --endpoint "$ENDPOINT" --inference_limit 10 --printpath)

scout workflow task workflow.rb trial --jobname check-r1 \
  --override_deps "FitAgent#use_case=$RUN" --rules "$RULES"
```

The first command runs or reuses the assignment and prints the Step result
path. The second checks that exact run. Inspect `stop` for an inference
checkpoint and `checks` for failed expectations. A match alone cannot
establish that a deliverable is correct. Use [analysis or a review
bundle](ScenarioEvaluation.md) to inspect the outcome.

For a response probe, supply the chat as text. For example, with a
configured default model and a named agent available to Scout, run

```sh
scout workflow task workflow.rb agent_ask --agent "$WORKER" \
  --chat "$(cat "$CASE/main.chat")"
```

The result is a chat. A probe can execute tools in the current environment.
Choose `use_case` when you need project staging.

## Staging a project

Omit `repo` for a fresh sandbox. An explicit project must resolve to a directory. A missing project fails during preparation.

- `copy` stages a copy with rsync. The fixed exclusions include `.git`,
  `tmp`, `etc/AI`, `main.chat.files` and root evaluator chats. The declared
  `exclude` input currently has no effect.
- `git` clones a local checkout with a `.git` directory and otherwise uses
  copy behaviour. Commit any changes you want included in a clone.
- `link` writes into the original project. Use an empty case directory
  with `main.chat` already present in the project. Staging can change
  agent definitions and job state there. FitAgent leaves its endpoint directory alone.

Use a distinct job name for each independent run or changed directory.
The worker can read material available under its filesystem permissions.
Keep job files private. Endpoint configurations can contain credentials,
including keys supplied through `SCOUT_AI_<NAME>_KEY`.

## Choosing worker endpoints

FitAgent stages the worker endpoint and any names in `additional_endpoints`.
For example, use `--endpoint gglm --additional_endpoints gdeepseek` if a
worker delegates to gdeepseek. If omitted, the primary follows Scout's ask
endpoint setting, falling back to the name `default`. Configure each endpoint
in the launching Scout environment. Missing files are counted in the summary
and left to Scout's normal resolution. The analyst resolves its own endpoint.

In copy and git modes, FitAgent replaces the staged root `etc/AI` directory,
including on retries. Keep endpoint definitions out of case fixtures.
A nonempty `SCOUT_AI_<NAME>_KEY` overrides an existing single-line top-level
`key:` entry. The worker process loses unrelated variables of that form.
This reduces credential copying. The process may still have access to user
configuration, other environment variables or linked files. Use filesystem
isolation for untrusted agents. Use fresh job names to avoid old sandboxes.
