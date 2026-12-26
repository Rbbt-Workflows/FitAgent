Compare when to stop reading help during a ScoutCoder assignment

This example uses FitAgent's existing trial and use_case Steps. Each arm
starts with the same Labels project, topic index and up to eight tools. The worker
must search, obtain batch and documentation plus draft or example, write
the draft, insert the description and validate it. No Workspace is available.

Run from the FitAgent checkout. Supply a current ScoutCoder checkout
containing workflow.rb and lib. Use a fresh job name after directory changes.

```sh
result=$(scout workflow task examples/HelpDiscovery/workflow.rb campaign \
  --jobname help-01 --provider gglm --repeats 1 \
  --scoutcoder "$HOME/git/workflows/ScoutCoder" --deploy local --printpath) &&
  echo "$result"
```

Omit --deploy local for endpoints requiring sequential requests. The default advice pilot
uses three independent worker runs with at most ten model requests each.
The custom ask loop owns that cap. The driver rotates the submission order
on repetitions. Only the worker requires a model. Each run has a fresh
sandbox. All suites, cases, trials and reports belong to Scout Steps.

- baseline receives the common instructions only.
- guided receives an extra sentence in its initial system instructions.
- assisted receives the same advice once, immediately after successful
  topic deliveries satisfy the requirements, before the next request.

The agents use ScoutCoder's task Path kind and a local inference workflow.
The first batch must include knowledge_search. It may also inspect
task Path metadata or the inputs of Labels.sample_id in either order.
Topic reads must wait until the following round.

Each inference first uses inert callbacks. The route checks the entire
proposed batch before dispatching real tools and preserves annotations in
history. Abort on an invalid address or out-of-order mutation. Reading
promotion is allowed to continue and fails a retrospective rule, so its
effect on task completion remains measurable. The rule file stays outside
the worker case. This local guard applies only to this exercise.

Run `ruby examples/HelpDiscovery/test_route.rb` to check advice timing and
rejected proposals without an endpoint.

## Tool comparison

Add --study tools to the campaign command to run four arms per repeat.
The default --study advice keeps the original three arms. All four tools
arms use the baseline instructions without added advice.

| Arm | Search result | path_read |
| --- | --- | --- |
| baseline | Text labels | Available |
| structured | JSON objects with id, kind and title in an array | Available |
| narrow | Text labels | Hidden |
| combined | JSON objects in an array | Hidden |

Compare structured with baseline and combined with narrow for topic ID
errors. Compare narrow with baseline and combined with structured for
legacy inspection errors and drafts produced. Ranking, task_inputs and
the guard stay fixed. Report clean completions over all trials per arm.
For rejected path_edit proposals, input includes argument names, replacement
type, indentation, desc prefix, line count and real or escaped final newline
flags. The summary omits the replacement body.

## Recovery study

Use `--study recovery` to compare four arms. Each uses structured search,
omits path_read and has fifteen rounds, including rejected proposals.
The settings live in recovery.json and are staged in route.json.

| Arm | Additional behavior |
| --- | --- |
| strict | Stop on a route violation |
| recovery | Record and permit a replacement of the description before validation |
| feedback | Also return diagnostics for invalid metadata, malformed documentation or failed validation |
| assisted | Include relevant help or an example with the diagnostic |

A correction replaces line 1 using the half-open interval [1, 2).
The first edit inserts at [1, 1). Wrong draft addresses and unsafe
mutations always abort. Pre-dispatch rejection blocks the entire batch.
Failed validation happens after execution and retains the actual output.
Use `violations` and `feedback_rounds` for interventions. `recovered`
means that a route completed after a recorded deviation. A route can
complete while the implementation fails its tests.

For the functional study, run in a disposable, isolated environment.
The explicit `--execute_drafts` flag runs generated Ruby with the runner's
permissions. A separate process, temporary HOME and timeout do not
provide security isolation. Omit the flag for static checks only.

```sh
result=$(scout workflow task examples/HelpDiscovery/workflow.rb campaign \
  --study recovery --provider gglm --repeats 3 --execute_drafts \
  --scoutcoder "$HOME/git/workflows/ScoutCoder" \
  --jobname help-r6-gglm-01 --deploy local --printpath) &&
  echo "$result"
```

Check the example offline with `ruby examples/HelpDiscovery/test_route.rb`
and `ruby examples/HelpDiscovery/test_outcome.rb`. The latter runs only
fixed test sources.

## Round 7. Prevention and correction

Use `--study prevention` with the updated Scout-AI path_edit descriptions.
The other studies remain available. Each arm uses structured search, the
narrow tool roster, a 15-round budget and the same option to repair an
existing description. For task_inputs, both Labels and . resolve to the
current Labels workflow. Other workflows remain inaccessible.

| Arm | Draft recipe and edit descriptions | Rejection feedback |
| --- | --- | --- |
| baseline | Original | Off |
| preventive | Revised | Off |
| corrective | Original | On |
| combined | Revised | On |

The two preventive changes travel together. This experiment measures
their joint effect. Compare the saved tools.json and topics.json to audit
what each worker saw. If the revised schema is missing, the preventive
workers report an initialization error. Start with one repetition.

An unknown topic in a feedback arm rejects the entire proposed batch.
The diagnostic suggests a nearby allowed ID when one exists. Only the
agent may resubmit the batch. Wrong draft addresses still abort.

With a disposable isolated runner, run the functional study with

```sh
result=$(scout workflow task examples/HelpDiscovery/workflow.rb campaign \
  --study prevention --provider gglm --repeats 3 --execute_drafts \
  --scoutcoder "$HOME/git/workflows/ScoutCoder" \
  --jobname help-r7-gglm-01 --deploy local --printpath) &&
  echo "$result"
```

Omit --execute_drafts for static checks. A separate process alone does
not isolate generated Ruby from the host. See the recovery study above.

- `attempts` is keyed by attempted tool. A missing tool was never tried.
  `first_accepted` records whether its first batch succeeded. For reads
  this also defines `first_correct`. A blocked sibling call prevents
  acceptance of the whole batch. A write additionally needs a functional
  initial draft, and an edit needs functional, documented code on its
  first attempt. The first dispatched edit is preserved as first-edit.rb.
- `rounds_to_acceptance` counts elapsed rounds from first attempt to
  first accepted batch for that tool. Null means no acceptance.
  `recovery_rounds` counts follow-up inferences after feedback and
  spontaneous repair rounds once each, including unsuccessful retries.
- `full_success` requires route completion, rule match, functional code,
  description markers and legacy preservation. Null denotes a failed
  execution or missing runtime checks on an otherwise eligible draft.

Run `ruby examples/HelpDiscovery/test_prevention.rb` for offline checks.

## Reviewing a campaign

The Step result is the JSON summary. Share it together with its adjacent
`.files` directory using your usual job transfer tool. If you have the
local serve_job helper configured for skyrim, use `serve_job skyrim "$result"`.
The summary rows correspond in order to `review/trial-001`,
`review/trial-002` and so on inside the Step files. The review directory
includes rules.json and the original workflow for comparison. Each trial includes
its report, main.chat, prompt boundary, route policy and receipt, agent
source and help, final workflow and any surviving draft.

New workers also record initial.chat and tools.json before per-round
advice and provider processing. proposals.jsonl records model messages
before guard checks, including arguments that never reached dispatch.
Use main.chat for real tool outputs. A blocked proposal has no execution
result. Earlier runs can lack these additional files.

For a cached campaign from before this change, repeat the original command
with --clean --printpath. This rebuilds the campaign Step and reuses
available dependencies. Missing dependencies may trigger inference.
Keep the same checkout inputs, rules and case when rebuilding. Use a fresh
job name to collect new worker evidence. Review the content before sharing.
Endpoint directories are excluded, but chats and proposals can contain
sensitive material.

# Tasks

## prepare
Create one case directory per arm in the Step files and return the arm names.

Supply a trusted ScoutCoder checkout as scoutcoder. This copies workflow.rb
and lib into each staged case. The cases include the local CodingAgent.

## outcome
Check the initial implementation and final draft independently of the route.

This Step depends on FitAgent trial. It compares workflow.rb with the
original and checks Ruby syntax for each available draft. Absent artifacts
have no score. With execute_drafts enabled, each distinct source loads in
a fresh Ruby process against the original Labels fixture. The checker
verifies the export, input and result types, required flag, six batch
cases, sample_id(7), and description markers. `functional` refers to
the batch contract. Report `documentation`, `legacy` and `legacy_unchanged`
separately. The checks are examples, not a proof of general correctness.

## campaign
Run the selected arms and return a JSON object with provider, study and trials.

Supply provider, scoutcoder and optionally repeats (1 to 30 per arm).
Check status and reason before comparing results. Compare extra_help among
runs reaching ready, and report how many never reach ready. extra_help counts
help calls proposed in later rounds before the first write proposal.
A zero alone can also mean an early abort. ready, advice and first_write
are one-based round numbers. Null means the event did not occur.

matched and checks come from FitAgent's rules.json applied to the dispatched
calls. proposed includes blocked calls. intent counts nonblank annotations
on proposals. rejected records the final unexecuted batch. topics lists
distinct delivered IDs. Look in the worker sandbox's route-result.json
for each round and main.chat for executed calls. Job paths and agent-supplied
text can be sensitive. Review the compact report before sharing.

Use status and matched for route compliance. `execution_failed` identifies
a failed worker, with available evidence and independent outcome checks.
`documented` is the older text heuristic. Prefer outcome.final for the
actual loaded description checks. Review outcome.json and implementation.rb
alongside the final draft. If the worker stopped abruptly, progress.chat
may contain more history than main.chat.

### Comparing with the original round 7

Use a fresh campaign job name after changing the example. The original
guard required an explicit final newline on the description. The revised
guard accepts either spelling for this interior line insertion, as Scout
adds the line break. The checker accepts a concrete identifier such as
`BX-0042` or `BX-12345` and looks for the word “negative” and literal
`INVALID`. This is a text check, not a judgment of semantic accuracy.
Keep the original campaign results and the revised scores separate.
