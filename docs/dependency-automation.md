# Dependency automation

[← README](../README.md#dependabot-and-generated-interfaces) · [Type checking](type-checking.md) · [Development](development.md)

## Update policy

[`dependabot.yml`](../.github/dependabot.yml) checks Bundler and GitHub Actions
weekly, with a seven-day release cooldown.
[Security updates bypass the cooldown](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference#cooldown).

| Ecosystem | Grouping |
| --- | --- |
| Bundler minor/patch | First matching group: Sorbet toolchain → dry-rb → catch-all |
| Bundler major | Individual PRs |
| GitHub Actions | One group; commit-SHA pins retain version comments |
| Docker images | No Dependabot update configuration |

## Required approvals on `main`

The [main review ruleset](../.github/rulesets/main-required-review.json) defines
one required approval from a reviewer with write access. A reviewable push
dismisses the previous approval. This covers recreated Dependabot PRs and the
RBI publisher's follow-up commits.

GitHub targets repository branch rulesets by ref. This rule applies to every
PR into `main` and requires direct updates to go through a PR. There are no
bypass actors. A PR from the sole maintainer stays blocked until another reviewer
with write access approves it. Confirm that reviewer is available before
activation if the maintainer needs to merge their own PRs.

A gate scoped to Dependabot alone would require a separate trusted required
check in this personal repository. The existing CI, Dependabot, and RBI
publisher workflows retain their current permissions and triggers.

### Activate the ruleset

Before activating the rule, confirm each planned reviewer has at least write
access. The PR author cannot satisfy the approval requirement.

```sh
gh api repos/Myuzu/guileful_charger/collaborators/REVIEWER/permission \
  --jq '{login: .user.login, permission: .permission}'
```

After this configuration lands, a repository administrator can import the JSON
under **Settings → Rulesets → New ruleset → Import a ruleset** or apply it once
with the GitHub CLI from the repository root.

```sh
gh api --method POST repos/Myuzu/guileful_charger/rulesets \
  --input .github/rulesets/main-required-review.json
```

Check the saved rule on `main`.

```sh
gh api repos/Myuzu/guileful_charger/rules/branches/main \
  --jq '.[] | select(.type == "pull_request") | {ruleset_id, parameters}'
```

### Verify on a Dependabot PR

Use this command before approval, after approval, and after an update to check
the PR head and review state.

```sh
gh pr view PR_NUMBER --repo Myuzu/guileful_charger \
  --json headRefOid,reviewDecision,mergeStateStatus,statusCheckRollup
```

1. Choose an open Dependabot PR into `main` with passing CI and zero approvals.
   Confirm GitHub reports `REVIEW_REQUIRED` and blocks merging.
2. Review and approve the current PR head with an eligible account. Confirm
   GitHub reports `APPROVED` and the review gate is satisfied.
3. After Dependabot recreates the PR or the publisher changes its diff, confirm
   that GitHub requires approval again. Review the new head after the follow-up
   checks pass.

The checked-in JSON becomes effective after an administrator activates the rule
in GitHub. [GitHub's ruleset documentation](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets#require-a-pull-request-before-merging)
describes reviewer eligibility and stale approvals.

## RBI publishing flow

Ruby interface files must follow gem changes. Generation loads PR dependencies;
publishing uses trusted default-branch code and a separately scoped credential.

```mermaid
flowchart TD
    PR["Dependabot Bundler PR"] --> Generate
    subgraph Unprivileged["pull_request: read-only token, no publishing credentials"]
        Generate["Exact PR head: install gems + prepare test DB"] --> RBIs["Generate gem + DSL RBIs; run srb tc"]
        RBIs --> Artifact["Upload JSON candidate artifact"]
    end
    Artifact --> Validate
    subgraph Trusted["workflow_run: default-branch code, no PR dependencies"]
        Validate["Validate run, PR/head, paths, content limits"] --> Changed{"Current head and RBI changes?"}
        Changed -->|yes| Token["Mint repository-scoped App token"]
        Token --> Commit["Commit RBIs with expected-head check"]
        Changed -->|no or stale| Skip["Finish without a commit"]
    end
    Commit --> CI["Normal CI: read-only token, no persisted checkout credentials"]
    CI --> Review["Review dependency PR before merging"]
```

Source workflows: [generation](../.github/workflows/dependabot-rbi.yml) and
[publisher](../.github/workflows/publish-dependabot-rbi.yml). Validation and commit
logic live in [`script/dependabot_rbi.rb`](../script/dependabot_rbi.rb).

### Generation

- Only same-repository Dependabot Bundler PRs and the Dependabot actor qualify.
- Ordinary updates use incremental `bin/tapioca gems`. Lockfile changes to
  Tapioca, RBI, Rubydex, Spoom, or Sorbet gems force `--all` because reflection
  changes can affect unchanged dependencies. The diff uses the PR merge-base.
- Rails DSL generation uses a disposable test DB through the shared
  [`ci_postgres.sh`](../script/ci_postgres.sh) bootstrap. Generation gates on
  `srb tc`, without repeating the application spec suite.
- Non-RBI metadata such as `.gitattributes` is excluded. Artifact uploads
  overwrite previous candidates for the same head, so re-runs work.

The App's follow-up commit runs normal CI. Generation requires the Dependabot
actor, so the App commit does not start a publishing loop. Generated commit
messages include `[dependabot skip]`, which
[lets Dependabot rebase over extra commits](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/manage-your-dependency-security/manage-dependabot-prs#allowing-dependabot-to-rebase-and-force-push-over-extra-commits).
The marker does not skip GitHub Actions CI.

### Publishing boundaries

| Accepted | Rejected |
| --- | --- |
| Regular `.rbi` content under `sorbet/rbi/gems` and `sorbet/rbi/dsl` | Shims, annotations, source/workflow changes, traversal paths, oversized content |
| Valid originating run and current same-repository PR | Forks, unrelated run associations, incomplete PR file listings |
| Atomic branch expected-head match | A concurrent head change; stale/closed PRs skip successfully |

Artifacts download outside the workspace and are treated as data. The publisher
does not check out PR code, install its gems, or execute downloaded content. It
uses Ruby standard libraries and `gh`; the App token is minted only when validated
changes remain. No dependency update is automatically merged.

<details>
<summary>Concurrent close / merge behavior</summary>

Closed/merged PRs and superseded heads skip. A missing branch during mutation is
rechecked against current PR state. Empty workflow-run PR associations are checked
after validating the current PR: stale work skips, but an unassociated current
head is still rejected.

GitHub's commit mutation atomically checks the branch head, not PR open state.
The publisher rechecks state after success and reports an in-flight close as a
skip, including the created commit URL. A retained branch merged in that narrow
window can receive an orphan RBI commit; the already-merged default branch is
unaffected. The publisher does not rewrite branch history to undo it.

If this optional post-commit read fails, publication still succeeds and reports
the landed URL with a warning. If the mutation fails with `NOT_FOUND` and the
recovery read also fails, diagnostics retain the original mutation error.
GraphQL errors include their bounded, validated error codes.

</details>

## App setup and rotation

The repository uses a dedicated private GitHub App. For a fresh installation or
credential replacement:

1. Register a private App with webhooks disabled. Grant repository **Contents:
   read/write** and **Pull requests: read**; metadata read is automatic. No OAuth
   callback or webhook server is needed.
2. Install it on **only** `Myuzu/guileful_charger` and generate its private key.
3. Store the client ID as an **Actions repository variable** and the key as an
   **Actions repository secret**, rather than Dependabot secrets:

   ```bash
   gh variable set RBI_APP_CLIENT_ID --repo Myuzu/guileful_charger --body '<App client ID>'
   gh secret set RBI_APP_PRIVATE_KEY --repo Myuzu/guileful_charger < /path/to/private-key.pem
   ```

The publisher must be on the default branch to receive `workflow_run` events.
Missing credentials leave the generation artifact available but fail publication
when changes need committing. Exercise a setup change with a Dependabot Bundler
update, then check generation, publishing, and the App commit's CI. Initial CI
can fail for stale RBIs before the refreshed commit arrives.

## Troubleshooting and recovery

| Symptom | Check |
| --- | --- |
| Generation fails | DB preparation, gem/DSL generation output, and `srb tc` |
| Publisher skips | PR closed/merged, head superseded, or no generated change |
| Publisher rejects artifact | Provenance, permitted paths/size, and complete PR file listing |
| App configuration fails | Actions variable/secret, installation scope, and App permissions |
| App commit fails CI | Treat normal lint, type, interface, and spec failures as merge blockers |

For manual recovery, check out the dependency PR with a prepared test database:

```bash
bin/tapioca gems --all
CI=1 bin/tapioca dsl
bundle exec srb tc
```

Review and commit generated interfaces, then rerun normal CI. Never execute
artifact content as Ruby or apply artifact paths outside the two generated
directories. Publisher regressions run without Rails or a database:

```bash
bundle exec ruby bin/test_tooling automation
```
