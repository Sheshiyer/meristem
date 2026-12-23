# Project handoff

## Flow-mode runner repair — 2026-12-23

`bm plan` and `bm resume` exited 127 because `orchestrator/plan.sh` and `runner/resume.sh` were never written; both now exist. `--graph` adds a flow mode (`runner/flow.sh`, `runner/lib/flow.sh`, `runner/lib/flow.jq`) that runs a recorded graph: wave list from the graph, gate holds, chained sub-waves, a dollar cap and named file list per worker, a receipt row per worker, superseded outputs blocked, short replies rejected. Usage is in `AGENTS.md` under "Flow mode".

Verified: `tests/runner-flow.test.sh` and the three older suites pass under Bash 5.3 and macOS Bash 3.2 with stubs. Plan and resume exit 0 on a dry run of waves 0 to 1 of `10869-space-v1/docs/redesign/fanout/brand-redesign-loop.graph.json`. Two paid proof workers ran on a throwaway one-node graph through `te-claude` on `noesis-a`: both filed a document and wrote a receipt row. The first cost $0.78 because it loaded 296 MCP tools from the host; workers now pass `--strict-mcp-config`, and the second cost $0.06 with only Read, Grep and Glob offered.

Founder decisions, 23 Dec 2026: the default route is `te-claude`. `--route auto` asks `temperance-batch` first; its real dry run accepted the proof task for `grok-4.7` with no cap or tool list, so an accepted task is held, not run.

Not verified: stopping a real worker that reads outside its file list (detection passes on real events; the kill is stub-tested), a real refusal from `temperance-batch`, and a full wave of the 10869 flow, whose task lists have no `files` arrays yet. `bm checkpoint` and `bm improve` still have no script. Source release is the pull request from `fix/flow-mode-runners`; merging it grants no authority to start paid workers.

## Current reconciliation — 2026-09-27

The checkpoint histories for Meristem and Iverif FR GTM are integrated on `codex/reconcile-meristem-20260927`, based on `origin/main` at `e95a8f2`. Duplicate input archives were deduplicated by content; FR additions and historical metric records remain.

Runner completion hardening is implemented and verified: all three test suites pass under Bash 5.3 and macOS Bash 3.2. Source integration merged through PR #2 as `05b4853` after independent review and exact-head release checks. See current `ISA.md`, `.planning/STATE.md` and `.planning/ROADMAP.md` for remaining brand and portability work; `.local/review-ready.md` is the historical pre-merge receipt.

Cambium's Infinite Game generation is historical exploration; the later reviewed system guide is a separate artifact. Iverif has brand inputs, draft channel evidence, 36 historical wave receipts and bilingual content; those need claim review and evidence refresh before public use, and no buildable wiki application is present. Thoughtseed references external host assets. The Git source merge does not perform new generation, NotebookLM publication, live delivery or deployment.

The older handoff below is preserved as historical evidence. Its earlier "not committed" and next-action wording describes that packet's state at creation, not this integration branch. Registry admission and live-apply authority remain separate and are not advanced by a Git merge.

## Historical handoff

## Checkpoint

- Status: `draft-held`
- Portfolio: `thoughtseed`
- Repository: `brandmint-v2`
- Registry WorkObject: `program:meristem-brand-system`
- GitHub: `Sheshiyer/meristem`

### 2026-08-11 runner output-directory hardening checkpoint

- Branch: `codex/runner-output-directory-hardening`, based on current
  `origin/main` in an isolated worktree.
- `execute_spoke` now creates the resolved prompt and output parent
  directories before shell redirection writes either artifact.
- Verification: `bash -n runner/launch.sh`,
  `bash tests/runner-launch-directories.test.sh`, and `git diff --check` pass.
- No generated brand outputs, Fitcheck content, bootstrap state, provider
  configuration, or deployment state is included in this change.

This packet was drafted by the packet-authoring tool from registry and
repository evidence. It has not been reviewed by a human and is not
committed.

## Completed

- Registry WorkObject matched via `sourceInventory`.
- Packet drafted: all six files present.
- 2 field(s) flagged for review — see `.project/CONTEXT.md`.

## Next action

Review this draft packet, resolve any items flagged in the review summary,
commit the six files as a single repository change, and move
`packet_status` to `reviewed-held`. A relocation manifest approval and a
live-apply approval both remain separate, later steps.

## Fitcheck Meristem checkpoint (2026-08-10)

- Added an evidence-bounded Fitcheck intake under `brands/fitcheck/` with its
  source ledger, original identity assets, and the approved `$99` monthly /
  `$799` yearly commercial source of truth.
- Formally recorded Wave 1 using the Meristem coordinator: brand foundation,
  buyer persona, competitor analysis, and value proposition. The four outputs
  were imported unchanged from the earlier Fitcheck Brandmint run and marked as
  inherited work in `brands/fitcheck/research/FOUNDATION-IMPORT.md`.
- Fixed `runner/launch.sh` so a first coordinator run creates prompt/output
  parent directories before writing. `bash -n runner/launch.sh` passes.
- The local OmniRoute research portfolio initially returned an empty completion.
  On 2026-08-10, the deterministic research rail was repaired and verified:
  Brave/Exa search plus Firecrawl/Jina Reader fetch. Fitcheck evidence receipts
  and the current live-listing discrepancy are recorded in
  `brands/fitcheck/research/EVIDENCE-LEDGER.md`.

## Fitcheck next action

Wave 0 is now recorded in
`brands/fitcheck/.brandmint/WAVE-0-RECEIPT.md`. Use it to complete the
fail-closed Genesis prerequisites before attempting Taste. Do not proceed to
the paid Taste stage without explicit owner approval.

## Fitcheck Brandmint relocation checkpoint (2026-08-10)

- Moved the two root-local Cambium Brandmint drafts into
  `brands/fitcheck/research/legacy-unvalidated/cambium-root-2026-08-10/` and
  verified their SHA-256 digests after the move. They are provenance-only and
  excluded from all downstream generation.
- Recorded the canonical separation: `fitcheck-landing` remains the Fitcheck
  product source repository; this Meristem sidecar is the brand-system organ.
- The existing Fitcheck R2 mapping receipt remains identity-only. No new R2
  artifact-sync write, registry mutation, deployment, or provider change was
  made.
- Prepared a B2B-only NotebookLM source pack for a briefing report, mind map,
  and claims data table. After owner re-authentication, created
  `Fitcheck — Brand System · Internal` and generated/downloaded all three into
  `brands/fitcheck/research/notebooklm/2026-08-10/`; the local receipt records
  source IDs, artifact IDs, checksums, and the no-publication boundary. This
  was an out-of-sequence research action, not Wave 7 completion: it is
  quarantined from downstream promotion until Wave 0 Genesis gates pass.

## Fitcheck seven-wave completion checkpoint (2026-08-10)

- The Brandmint coordinator now records all seven Fitcheck waves complete:
  30 completed skills and zero failed skills. The completion receipt is
  `brands/fitcheck/.brandmint/WAVE-COMPLETION-RECEIPT.md`.
- Wave 4–5 completed as deliberate no-generation receipts based on the four
  existing checksum-validated assets. Wave 6 drafts remain unsent and Wave 7
  remains internal-only; neither implies public publication or deployment.
- The direct Cambium Genesis contract passed with 26 consumed receipts and the
  no-spend `genesis` stage spawned successfully for tenant `fitcheck`.
- The earlier NotebookLM outputs are reconciled as Wave 7 internal synthesis
  inputs, not public proof. Taste, Build, Ops, R2 bulk sync, and deployment
  remain separately gated and were not run.

## Fitcheck product publishing and NotebookLM checkpoint (Waves 8–9, 2026-08-10)

- Wave 8 created a clean product publishing source pack under
  `brands/fitcheck/publish/product/`: overview, messaging, commercial
  information, and FAQ. It intentionally excludes pipeline, receipt, campaign,
  competitor, and research-process narrative.
- Wave 9 created the separate NotebookLM notebook `Fitcheck — Product
  Sourcebook` with exactly those four product sources, not the earlier
  receipt-heavy notebook. Its completed product guide and product mind map are
  downloaded under `publish/notebooklm/2026-08-10/`.
- Verification confirms four ready product-only sources, two completed
  product-only artifacts, product-centric output language, and the approved
  `$99` monthly / `$799` yearly prices.
- This remains a publication-ready local package. No external site, App Store,
  R2, campaign, or deployment change was made.

## Verification

```bash
not-applicable
true
git status --short
```

No registry, capsule, relocation, session, Paseo, provider, or deployment
mutation has been performed by drafting this packet.
