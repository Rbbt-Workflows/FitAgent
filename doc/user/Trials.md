# Behavioural trials

A trial applies named checks to the tool calls recorded by a single worker.
Execution belongs to the underlying Scout Step. Rules are an external JSON
file, evaluated after execution. Keep them outside both the case and the
repository being staged. Use trusted agents and cases. A forbidden call can
already have taken effect when the report flags it.

## Try a recorded recovery

Run from the FitAgent checkout with current Scout-AI installed.

```sh
scout workflow task workflow.rb transcript_trial \
  --transcript examples/trials/recovery.chat \
  --rules examples/trials/placement.json
```

Expect three calls, an assistant ending and one failed check. The worker
recovered, but its first write went to project. This particular test asks
for explicit tmp even when a kind would also accept the default.

## Choose a source

| Task | Evidence | Execution inputs |
| --- | --- | --- |
| trial | Appended portion of main.chat from use_case | Usual use_case inputs, optional inference_limit |
| response_trial | Result of agent_ask | chat, agent, optional doctrine |
| transcript_trial | Entire supplied transcript | transcript file only, no inference |

All three take --rules. Inspect the JSON Step result. A false match is a
successful evaluation with a negative finding. Missing or corrupt evidence
should be investigated separately. The source field identifies the Step
or input file. Message offsets are zero-based in the parsed evidence stream.
Reports include rule literals and offsets. Keep transcripts private.

For a fresh main-agent execution, set CASE and SUITE to directories and
WORKER and ENDPOINT to names. SUITE contains the agents directly. It can
be a disposable directory with just the agents and shared resources you
need, or the agent directory from a checkout with initialized submodules.
Use a distinct job name for each changed suite or independent replication.
Use the same name and inputs to reuse the run with other rules.

```sh
scout workflow task workflow.rb trial --jobname placement-r1 \
  --agents "$SUITE" --use_case "$CASE" --main_agent "$WORKER" \
  --endpoint "$ENDPOINT" --inference_limit 10 \
  --rules examples/trials/placement.json
```

The optional positive limit passes through to scout-ai agent ask.
The default backend finishes all calls in the last round. A limit of one
can execute several tools. An early answer is possible. Delegated jobs
and custom inference loops have their own budgets. The response probe
uses return_tool_calls, which can also execute tools on the default backend.
Its additional doctrine is an experimental input. Use a disposable working
environment for agents capable of mutation.

To re-evaluate a specific completed use_case from Ruby, give the downstream
Step the actual execution dependency.

```ruby
FitAgent.job(:trial, 'alternate-check',
  'FitAgent#use_case' => run, rules: rules_path).produce
```

Older executions without the recorded byte boundary need a response-only
transcript. FitAgent checks the original prompt digest before reading the
suffix. Only the main transcript is scored. For a worker with a private
inference loop supply its own recorded response stream to transcript_trial.
A blocked proposal omitted from chat is invisible to these rules.

## Rule vocabulary

Each file contains a nonempty array. All rules must match. A call pattern
requires a tool name. Optional arguments match a subset by exact value.
An array of alternatives accepts any one value. Optional present lists
argument keys whose string representations must contain non-whitespace.
Optional status uses Scout's Chat.tool_call_status. Values are ok, error
and missing. An ordinary output can still contain a domain failure such
as written=false. Check artifacts and domain results separately.

| Rule | Meaning |
| --- | --- |
| require | At least one matching call |
| forbid | No matching calls |
| first | First call of that tool must match |
| every | At least one call of that tool and all must match |
| before | Both patterns must occur and their first matches must be in order |

Order refers to the transcript, including within a parallel batch.
It does not establish that the worker saw an earlier result.
For example, to check a discovery route while allowing either authoring topic,

```json
[
  {"require":{"tool":"knowledge_read","arguments":{"topic":"batch"}}},
  {"require":{"tool":"knowledge_read","arguments":{"topic":"documentation"}}},
  {"require":{"tool":"knowledge_read","arguments":{"topic":["draft","example"]}}},
  {"forbid":{"tool":"knowledge_read","arguments":{"topic":"promotion"}}},
  {"before":[{"tool":"path_write"},{"tool":"path_edit"}]},
  {"before":[{"tool":"path_edit"},{"tool":"path_validate"}]}
]
```

The stop field records an inference_limit marker, assistant tail or other
ending. A match describes observed behaviour only. A partial checkpoint
can match all checks and still leave a task unfinished. Use analyze or a
scenario-specific verifier for final correctness.

## Extending the experiment

Keep shared doctrine, examples and optional roles like Priest inside the
suite under test. Compare the same cases across revision-specific suites.
Keep worker-visible assistance separate from private assessment rules.
