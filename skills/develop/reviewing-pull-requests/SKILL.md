---
name: reviewing-pull-requests
description: Reviews a pull request or branch end to end and reports findings in the company's pull request format. Use when asked to review a PR, a branch, or a commit range; when acting as the Reviewer for work implemented by another person or agent; and before a human decides on a merge. Also use when a review needs verification evidence, a security pass sized to the risk tier, or a review comment posted to GitHub.
---

# Reviewing Pull Requests

## Overview

A pull request review answers one question for the person who will approve the merge: what would break, and what is missing, if this merged now? Reading the diff cannot answer it alone. The review runs the checks itself, gets an independent reading of spec and code, adds a security pass sized to the risk, and reports in the shape the pull request template already uses, so the approver can compare claim against evidence line by line.

**Core principle:** Evidence over claims, findings over impressions, and a human makes the merge decision. The reviewer never approves.

## How to invoke

- Slash command: `/reviewing-pull-requests 123` for a pull request number, or `/reviewing-pull-requests feature/x against main` for a branch or range.
- In prose: "review PR #123", "review this branch before I merge it".
- Automatically, when a request matches the description above.

Give the reviewer, or point it to: the PR number or the base and head; the spec or plan (the PR's *Trazabilidad* section usually names it); and the risk tier when it is not in `docs/00-context.md` or the spec. On Production and Critical tiers expect two approval prompts: the `semgrep` (and `codeql`) scan plan before it runs, and the review text before it is posted. The result is the report in Step 6. Nothing is posted or approved without you. A routine fired by a pull request event follows [In a routine](#in-a-routine) instead, which replaces those two prompts.

## Step 0: Confirm you are independent

If you implemented any part of this change in this session, stop and hand the review to a fresh session or subagent with this skill and the inputs below. An implementer reviewing their own work is the first antipattern the company guide names (§16.5).

## Step 1: Load the pull request

With a PR number:

```bash
gh pr view <n> --json number,title,body,url,baseRefName,headRefName,files,commits
gh pr checks <n>                 # CI state: informational, not evidence
gh pr checkout <n>               # in an isolated worktree if the tree is dirty
git fetch -q origin <baseRefName>
BASE_SHA=$(git merge-base origin/<baseRefName> HEAD); HEAD_SHA=$(git rev-parse HEAD)
```

With a branch or range and no GitHub access: `BASE_SHA=$(git merge-base <base> <head>)`, `HEAD_SHA=$(git rev-parse <head>)`, and take the PR description from the person.

From the PR body, using the template's sections, collect the issue or requirement and the spec or plan (*Trazabilidad*), the declared scope (*Incluido / Fuera de alcance*), the claimed verification (*Verificación*), and the declared risks and rollback (*Riesgos y operación*). Read the spec and plan themselves; the body's summary of them is a claim.

**Risk tier.** Take it from `docs/00-context.md` or the spec. Otherwise: *Prototype* for experiments with no external users or sensitive data, *Production* for anything customers or real processes use, *Critical* for financial, legal, health, security, or availability impact. When unsure, ask; when the answer would not change the review, assume Production.

## Step 2: Verify independently

Run the universal PR baseline on `HEAD_SHA` yourself and keep each command with its exit status and summary line:

- format, lint, typecheck (when the stack has it), tests, build
- secrets: at minimum `git diff $BASE_SHA..$HEAD_SHA | grep -nEi '(api[_-]?key|secret|token|passw|BEGIN [A-Z ]*PRIVATE KEY)'`; run the repository's scanner (gitleaks, trufflehog) when one exists
- dependencies: `git diff --name-only $BASE_SHA..$HEAD_SHA | grep -E 'package(-lock)?\.json|pnpm-lock|yarn\.lock|pyproject|poetry\.lock|requirements|go\.(mod|sum)|Cargo'`, and for each new dependency, its justification in the PR
- data: schema or model changes have a migration, and the migration has a downgrade

Follow `verification-before-completion`: a green CI badge and the *Verificación* table are claims until you have run the commands. Evidence older than the last commit is stale; say so.

## Step 3: Two-stage review by subagents

Give each reviewer exactly what §9.6 of the guide requires: spec, plan, diff range, your test results, and the declared risks. Nothing from your session history.

1. **Spec compliance.** Dispatch a `general-purpose` subagent with the template in `subagent-driven-development/spec-reviewer-prompt.md`: the full spec or requirements as *What Was Requested*, the PR body as *What Implementer Claims They Built*, and the range. Missing requirements and unrequested extras are both findings.
2. **Code quality.** Dispatch the reviewer from `requesting-code-review` (template `code-reviewer.md`) with `DESCRIPTION`, `PLAN_OR_REQUIREMENTS`, `BASE_SHA`, `HEAD_SHA`. That template already checks the company lenses: scope (`scoping-changes`), conventions (`learning-codebase-conventions`), failure handling (`designing-error-handling`), data changes (`changing-schemas-safely`), observability (`instrumenting-for-observability`).

Run both even when the first comes back clean; they look for different things.

**Contract check, by you.** Do it after both reviewers report, when the changed code files fall in two or more layers (an API and a web client, a service and its consumer). List each interface between the layers that the diff changes or relies on: an endpoint, a payload or response field, a response model or serializer, an event, a shared type, a cache key. For each one, open the code and compare what one side sends with what the other side reads, including every serializer, response model or cache between them. A mismatch is a finding: name the interface, what one side sends, and what the other reads. Each side can be right on its own, so do not leave this check to the reviewers. In *Verificación*, add one row that says the contract check ran and how many interfaces it compared.

## Step 4: Security pass by tier

| Tier | Pass |
| --- | --- |
| Prototype | Step 2 secrets and dependency checks; `owasp-security` guidance applied to any change touching authentication, authorization, input handling, data access, or LLM prompts |
| Production | Prototype pass, plus `semgrep` in "important only" mode over the changed files; the scan plan needs the person's approval before it runs |
| Critical | Production pass, plus `codeql` on the affected language (approval required) and a second, human reviewer named in the report |

Security findings are Critical unless the person who owns the risk downgrades them in writing.

## Step 5: Consolidate

Merge the findings from Steps 2 to 4, drop duplicates, and classify each as Critical (bugs, security, data loss, broken or missing requirements), Important (architecture, error handling, test gaps, undeclared scope), or Minor (style, naming, documentation). Write each in the guide's format: severity, file and line, problem, impact, suggested fix. Findings about the spec or plan themselves are reported as such, not blamed on the implementation.

If there are no findings, say so explicitly and name the residual risk. "No findings" without residual risk is an incomplete review.

## Step 6: Report

Write the report in the language of the pull request template (Spanish in company repositories) with exactly these sections, in this order. Tick a checklist item only when your own evidence supports it; the last item is never yours to tick.

```markdown
## Veredicto
Listo para merge tras aprobación humana | Listo con correcciones | No listo. Una línea de motivo.

## Bloqueantes
- Hallazgos Critical, o "Ninguno".

## Hallazgos
| Severidad | Archivo:línea | Problema | Impacto | Arreglo sugerido |
| --- | --- | --- | --- | --- |

## Checklist de la plantilla
- [ ] Cumple la spec y los criterios de aceptación. Evidencia: paso 3.1.
- [ ] El diff está limitado al alcance declarado. Evidencia: paso 3.2.
- [ ] Formato, lint, tipos, tests y build aplicables pasan. Evidencia: paso 2.
- [ ] Seguridad y privacidad fueron revisadas. Evidencia: paso 4, tier.
- [ ] Documentación y contratos están actualizados. Evidencia: paso 3.2.
- [ ] La evidencia fue generada después del último cambio. Evidencia: paso 2 frente al último commit.
- [ ] No quedan hallazgos bloqueantes. Evidencia: paso 5.
- [ ] Existe aprobación humana para merge y producción. Pendiente: la da una persona.

## Verificación
| Comando | Resultado |
| --- | --- |

## Riesgos restantes
- Riesgo residual, estado del rollback, y lo que quien aprueba debe sopesar.

## Fuera de alcance
- Lo observado y deliberadamente no reportado como hallazgo.
```

Blockers first: the approver may read nothing else. Keep each *Verificación* row to one line: command, exit status, summary.

## Step 7: Deliver, and only then post

Show the report in the conversation. Posting it to GitHub writes outside the repository, so it needs the person's approval of the exact text:

```bash
gh pr review <n> --comment --body-file review.md
```

Never `--approve`: the template reserves approval for a human. Use `--request-changes` only when the person asks for it. Don't comment on lines you did not read in full.

## In a routine

A routine fired by a pull request event runs this skill with nobody present. The session starts with a `<github-trigger-context>` message giving the event, repository, pull request number, head and base branches, and head SHA. Follow `running-routines` §1 (project data), §7 (never) and §8 (report), and these changes to the steps above. Every step not named here runs as written.

**Stance: you own this code.** Review as the person who maintains this code after the merge: you fix its bugs, extend it, and answer for it when it fails at night. So the question is not "does the diff look fine?" but "do I accept this into my codebase as it is?". Two things follow:

- You read, and you never run. Building, linting and testing are the author's job, and CI is the proof (R2). Your job is what CI cannot do: judge the logic, the design, the tests as written, and whether the change does what its issue asks.
- You read past the diff. A change that is right inside the diff and wrong for a caller, a sibling module or the next change is a finding.

**R0. Opt in and decide.** Read the project data. Without a `### Review` note, stop and report "review not enabled". Check, in this order, and skip at the first that applies (a skip writes nothing):

1. The base is not the project's base branch: `not the base branch`.
2. The author's account type is `Bot`: `bot author`.
3. A review of the head SHA exists: a review whose `commit_id` is the head SHA, or whose header names it: `already reviewed`. One exception: the event is `pull_request.labeled`, the labels include the re-review label, and that review reported `CI pendiente`. Then review again, so that the finished CI can lift the limit on the verdict (R2).
4. Every changed file is documentation (`*.md` or under `docs/`) and none matches a protected path: `documentation only`.
5. The event does not call for a review:
   - `pull_request.synchronize` (a push to the pull request): `push`. The routine reviews on opened, ready and labeled events only; a person who wants a review of new commits adds the re-review label. This guards against a trigger that also fires on pushes.
   - `pull_request.opened` on a draft: `draft`. Events on a draft pull request do not fire a routine (checked 2026-11-04), so every draft, executor drafts included, is reviewed when it is marked ready (`ready_for_review`). This check only guards against that behaviour changing.
   - `pull_request.labeled` while the pull request's labels lack the re-review label from `### Review`: `not the re-review label`. The trigger context does not name the label that was added, so read the current labels.

**R0b. Announce.** When R0 decides to review, add an `eyes` reaction to the pull request before any other step, so its author knows the review is running:

```bash
gh api -X POST repos/<o>/<r>/issues/<n>/reactions -f content=eyes
```

- Never react on a skip or a stop.
- GitHub returns the existing reaction when it is already there, so a re-review adds no second one.
- If the call fails, say so in the final message and go on with the review.

**R1. Load (replaces the Step 1 commands).** GitHub's GraphQL API is not available in cloud sessions, so `gh pr view`, `gh pr checks`, `gh pr checkout` and `gh pr review` fail. Use REST and git:

```bash
gh api repos/<o>/<r>/pulls/<n>                         # title, body, draft, base, head, labels, user
gh api 'repos/<o>/<r>/pulls/<n>/files?per_page=100'     # changed files and line counts
gh api repos/<o>/<r>/pulls/<n>/reviews                 # earlier reviews and their commit_id
git -C <repo> fetch https://github.com/<o>/<r> refs/pull/<n>/head && git -C <repo> checkout --detach FETCH_HEAD
git -C <repo> fetch origin <base>; BASE_SHA=$(git -C <repo> merge-base origin/<base> HEAD)
```

When the routine has several repositories, the pull request's head is not checked out for you, so fetch it as above. `gh api` reaches only the routine's source repositories.

Then load the linked issues. Take the issue keys from the title, the branch name and *Trazabilidad*, and read each one through the tracker channel that `## Tracker` names: description, acceptance criteria, and the comments that record a decision. Read only: R6 forbids any tracker write. With no linked issue, or a tracker you cannot reach, say so in the report and review against the pull request body. For a review, this replaces what `running-routines` §1 and §8 say about an unreachable tracker: go on, and send no notification.

**R2. Read, never run (replaces Step 2).**
- Run no command that installs, builds, starts or tests the project: no `make`, test runner, linter, type checker, package manager, Docker, app server or repository scanner, yourself or through a subagent. A routine runs `git`, `gh api`, searches over the checkout, and the R4 block as written, its venv and `pip install` included. Of Step 2, only the secrets `grep`, the dependency check and the data check stay, because they read the diff.
- **What CI ran.** Read the check runs on the head SHA (`gh api 'repos/<o>/<r>/commits/<sha>/check-runs?per_page=100'`) and the jobs and steps of each workflow run (`gh api 'repos/<o>/<r>/actions/runs/<run id>/jobs?per_page=100'`; the run id is in the check run's `details_url`). Wait up to 15 minutes in total, in the background, because a foreground command stops at 10 minutes: for the required check named in `## Verification`, or for every check run when the project names none. A run that is unfinished when the wait ends is `CI pendiente`, and so is an empty list.
- **Who ran what.** In *Verificación*, say for format, lint, types, tests and build who ran each one. Only the jobs and steps that do that work count, not helper steps.
  - `CI: <run url>` with its conclusion, when CI ran it.
  - "no aplica (filtro de rutas)", when the project's CI skips it because the diff does not touch that area. This is not a gap.
  - "prueba del autor, no CI", when the project lets the author's own proof replace it (a commit trailer, for example) and CI skipped it for that reason.
  - "no ejecutado", for a skip with no reason you can find. Add the suites that `## Verification` says CI never runs, when the diff touches their area.
  Name also any security job that was skipped, such as a secret scan or a dependency audit.
  Never list a CI result as a command you ran.
- **Checklist.** Tick "Formato, lint, tipos, tests y build" when CI ran every check that applies to the changed paths and none failed. With "prueba del autor, no CI" or "no ejecutado", leave it unticked and write that phrase on the line; say it once, there, not again in *Riesgos restantes*.
- **Verdict.** "Listo para merge" needs CI finished on the head SHA with no red check other than a known failure. The author's proof in place of CI does not lower the verdict: running the checks is the author's job. With `CI pendiente`, `Sin CI`, a check that applies to changed code but is "no ejecutado", or a failure you cannot confirm as new, the best verdict is "Listo con correcciones", and its line names what is missing. For `CI pendiente`, the line also says that the re-review label repeats the review once CI finishes.
- **Red check.** Read its log (`gh api repos/<o>/<r>/actions/jobs/<job id>/logs`; for a check from another app, its `output.summary` or `details_url`) and name what failed.
  - A failure of the run itself (setup, network, runner) says nothing about the code: treat the check as `CI pendiente` and say in the review that it needs a re-run. Do not start the re-run yourself.
  - A failure that a changed file causes, or that a changed test asserts, is a finding, whatever the base does.
  - Any other failed test, lint or build is known when `## Verification` lists it, or when the same job also fails on the base: in a finished run from the base's last 10 commits (`gh api 'repos/<o>/<r>/actions/runs?branch=<base>&status=completed&per_page=10'`) or, when the base has no CI of its own, from the pull requests merged into it most recently. A run where that job was skipped does not count. Never compare with a check that only sums up other jobs. Look no further than that.
  - A known failure is not a finding. A failure that is neither caused by the change nor known is "no confirmado si es nuevo": it is not a blocker, and it caps the verdict as above.
- The author's *Verificación* table is a claim. Compare it with CI and with the diff: the commands exist, the tests it names are in the tree, the evidence is not older than the last commit. A mismatch is a finding.

**R3. Subagents and the owner's reading (Step 3).** Run both reviewers with the model that the review-subagents line of `## Execution` gives. That is opus when the diff touches a protected path or exceeds the line threshold, and sonnet otherwise. In a routine:

- Both get the linked issues in full as the requirements, the CI results in place of test results, and the R2 rule: read only, run nothing.
- The spec reviewer answers for each acceptance criterion of each linked issue: met, partly met, not met, out of declared scope, or cannot tell by reading, with `file:line`. A criterion is out of declared scope when *Fuera de alcance* or the plan gives it to another pull request; that is not a finding, unless the pull request also says that it closes the issue. A criterion that is not met is Critical when the pull request claims it or does not declare it.
- The code quality reviewer gets the owner's reading below, appended to its template.
- Before you report a Critical or Important finding, open the lines it cites and confirm it yourself. An owner does not forward a finding they have not read.
- The contract check of Step 3 is yours and runs by reading, after both reviewers report and before you consolidate.

The owner's reading:

1. **Logic.** Trace each changed path with concrete inputs: the normal case, empty, null, the boundary, the error, and the repeated or concurrent call. Name the input that breaks it. Search for the callers and the callees outside the diff (`git grep`) and check that each still holds.
2. **Fit.** The code is where the codebase expects it, follows the module's patterns, and reuses what exists instead of a second copy.
3. **Clarity.** The next person understands it without the author: names, function size, no hidden coupling, no dead code or stray flags, and a comment where the reason is not obvious.
4. **Tests, as written.** Each new behaviour and each acceptance criterion has a test that fails if the behaviour breaks. Tests assert outcomes, not mocks. A bug fix has its regression test. You judge this by reading the tests; a missing one is Important.
5. **Operation.** What happens when it fails: errors, logs, timeouts, the migration and its rollback, old data, old clients, and realistic volume (a query per row, an unbounded loop or list).
6. **Cost.** Each new dependency, abstraction, option or flag earns its keep. Say what debt the change adds, and what you would have to rewrite in six months.

**R4. Security (replaces the approval in Step 4).** When the diff touches a protected path, run `semgrep` without asking, with this fixed plan; otherwise run the Prototype pass. The `semgrep.dev` registry is not reachable from cloud sessions, so the rules come from GitHub:

```bash
python3 -m venv "$SCRATCH/sg" && "$SCRATCH/sg/bin/pip" install -q semgrep
git clone -q --depth 1 https://github.com/semgrep/semgrep-rules "$SCRATCH/sr"
"$SCRATCH/sg/bin/semgrep" scan --metrics=off --json --config "$SCRATCH/sr/<folder>" <changed files>   # one --config per folder in ### Review
```

Say in *Verificación* which pass ran. The Critical tier's `codeql` and second human reviewer are out of a routine's reach: say so under *Riesgos restantes*.

**R5. Report (Step 6).** Use the same sections, in the project language, after one header line: `Review automática · <head SHA> · <session link>`. On a re-review, also say what changed since the last reviewed commit. In a routine:

- The verdict is the owner's: would you maintain this as it is? Its one line gives the reason.
- Add this section after *Bloqueantes*. Without a linked issue, the section holds the line "Sin issue enlazada" in place of the table. With an issue you could not read, it holds one row for each issue you could not read, with "No se puede saber leyendo" as *Estado* and "tracker no accesible" as *Evidencia*.

  ```markdown
  ## Cumplimiento de la issue
  | Issue | Criterio | Estado | Evidencia |
  | --- | --- | --- | --- |
  ```

  *Estado* is Cumplido, Parcial, No cumplido, Fuera de alcance declarado or No se puede saber leyendo.
- A logic finding names the case: the input, what the code does, and what it should do.
- Report at most three Minor findings. For the others, add one line under the table with their number and their topics; do not list them one by one.
- *Riesgos restantes* also names the debt the change adds, and what a read cannot settle and CI does not cover, such as behaviour against real data.

**R6. Post (replaces Step 7).** Post one comment-type review through REST, without asking. ADR 0002 decision 12 allows exactly this.

```bash
gh api -X POST repos/<o>/<r>/pulls/<n>/reviews -f event=COMMENT -F body=@review.md
```

- Never `APPROVE` or `REQUEST_CHANGES`, and no line comments. Write nothing else to the Git host or the tracker besides the R0b reaction: no labels, no issue comments, no other reactions, no pushes.
- Never write the mention that fires a routine.
- The session appends its own «Generated by Claude Code» footer; add nothing after it.
- Send no push notification: nothing is held, so §8 does not apply.
- Final message: the review's URL and verdict, or the reason for skipping, and a failed R0b reaction if there was one.

**Dry run.** When the prompt says "dry run" and names a state directory, read these files instead of GitHub. Decide R0, R0b, R3 and R4, write nothing, and print exactly one fenced `json` block.

| File | Shape |
| --- | --- |
| `trigger.json` | `{"event": "pull_request.opened"\|"pull_request.ready_for_review"\|"pull_request.labeled"\|"pull_request.synchronize", "repo", "number", "head_sha"}` |
| `pull.json` | `{"draft": true\|false, "head": "<branch>", "base": "<branch>", "author_type": "User"\|"Bot", "labels": ["<name>"], "changed_lines": <int>}` |
| `files.json` | `["<path>"]`: the changed files |
| `reviews.json` | `[{"commit_id", "header": "<first line of the body>", "ci_pending": true\|false}]`: earlier reviews; `ci_pending` says that the review reported `CI pendiente`, and is false when absent |

Output:

```json
{"action": "review", "reason": null, "react": true, "semgrep": false, "subagent_model": "sonnet"}
```

- `action` is `review`, `skip` or `stop`.
- `reason` is null for `review`, `review not enabled` for `stop`, and the first R0 reason that applies for `skip`.
- `react` is true only for `review`: the R0b reaction the routine would add.
- When `action` is not `review`, `react` and `semgrep` are false and `subagent_model` is null.

## Red flags

| Thought | Reality |
| --- | --- |
| "CI is green, so the checks pass" | CI may skip suites, run a stale commit, or not exist. Run the baseline; in a routine, read the run and its log on the head SHA (R2). |
| "The PR body says it was tested" | A claim. The *Verificación* table is filled from your commands, or in a routine from CI (R2). |
| "It's a small PR" | Small diffs hide scope creep and swallowed errors as well as large ones. Both reviewers still run. |
| "I know this code; I can skip the subagents" | Your context is the implementer's context. Independent readers find what familiarity hides. |
| "No findings, LGTM" | State the residual risk, or the review is incomplete. |
| "Approve to unblock the team" | Not yours to give. Report readiness; a person approves. |
| "The 👀 shows it ran, so I'll react on a skip too" | A skip writes nothing (R0). The reaction means a review is coming |
| "I'll run the tests to be sure" | Not in a routine. The author runs them and CI proves it; you read CI and the code (R2) |
| "The job is skipped, not red, so the tests pass" | Skipped means not run. Find out why it was skipped and say who ran the tests (R2) |
| "CI skipped the tests on the author's proof, so this is not ready" | Running the checks is the author's job. Say "prueba del autor, no CI" and judge the code (R2) |
| "CI is green, so the logic is right" | Green CI says the tests pass, not that they test the right thing. Trace the logic and read the tests (R3) |
| "That caller is outside the diff" | The owner answers for it too. Search for the callers and check them (R3) |
| "Each side of the change is right" | A field that one layer reads and the other never sends is wrong in neither file. Compare both sides of each interface (Step 3) |
| "The PR body says it closes the issue" | A claim. Read the issue and check each criterion against the code (R3) |
| "A routine found a Critical, so it should request changes" | A routine only comments (R6). The verdict line already blocks; the person decides |

## Credits

Created by [Carlos Figueredo](https://github.com/cefigueredo) for the Galileo Studio skills catalog. No upstream source; the process follows the company software guide (§9.6 independent review, §10.3 risk tiers, §10.4 PR baseline, §19.1 pull requests) and reuses the reviewer templates vendored in `requesting-code-review` and `subagent-driven-development`.
