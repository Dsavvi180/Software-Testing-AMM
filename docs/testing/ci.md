# Continuous integration pipeline (LO5.2–5.4)

**Pipeline definition:** [`.github/workflows/test.yml`](../../.github/workflows/test.yml). GitHub Actions runs it on every push and pull request, and it can also be started by hand.

**Why CI matters here:** a smart contract cannot be patched after deployment. Every check therefore has to run automatically on every change, so that a later edit cannot quietly break something that was once tested.

---

## 1. Pipeline design (5.2)

```
push / pull request
   │
   ▼
quality ── format (tests, scripts) ─ format (src, warning only) ─ build + contract size ─ lint
   │          (cheapest checks first: no point testing code that does not build)
   ├────────────────────┐
   ▼                    ▼
 test                 coverage
 all 112 tests,       lines/functions
 10,000 fuzz runs,    100%, branches
 51,200 invariant     ≥ 95%
 actions
```

| Job | What it runs | What it guards |
|---|---|---|
| `quality` | `forge fmt --check`, `forge build --sizes`, `forge lint src` | Formatting, compilation, the 24,576-byte deployment limit, known bug patterns. The other jobs only start if this passes |
| `test` | `forge test` with the thorough `ci` settings | All unit, integration, system, fuzz and invariant tests |
| `coverage` | `forge coverage` + [`scripts/check_coverage.py`](../../scripts/check_coverage.py) | Fails if line or function coverage drops below 100%, or branch coverage below 95% |

**Design choices:**
- **Cheapest checks first:** the quality job takes under a minute, and the slower jobs only run once it passes.
- **Pinned versions** (Foundry v1.10.0, solc 0.8.39): CI gives the same results as a local run.
- **Read-only permissions** for every job: a job cannot change the repository.
- **The `src/` format check only warns.** The contracts are kept exactly as submitted, and their layout differs from Forge's default format. This is cosmetic only, with no effect on behaviour.

---

## 2. Testing built into the pipeline (5.3)

| What | Job | How much |
|---|---|---|
| Unit, integration and system tests | `test` | All of them, on every push |
| Fuzz tests | `test` | 10,000 random inputs per property |
| Invariant tests | `test` | 512 runs × 100 actions = 51,200 random actions |
| Coverage | `coverage` | Enforced: 100% lines and functions, ≥ 95% branches. The report is saved with each run |
| Static analysis | `quality` (lint) | High- and medium-severity lint issues fail the build |
| Deployability | `quality` | The build fails if a contract is over the size limit |

A change is only "green" when every job passes.

---

## 3. Showing the pipeline works (5.4)

A pipeline that is always green proves nothing, so it must be shown to **fail when it should**. Each `ci-demo/*` branch adds **one deliberate fault**.

Every gate was first run locally on each branch, with the same commands as CI (raw output: [evidence/ci-demo-local.txt](evidence/ci-demo-local.txt)). The GitHub Actions run links are added once the repository is pushed.

| Branch | Deliberate fault | Expected result | Local result | CI run |
|---|---|---|---|---|
| `main` | None (the code as submitted) | Green, with a warning from the `src/` format check | All gates pass; the `src/` format check reports the layout difference | *link after push* |
| `ci-demo/fee-bug` | Fee constant changed from 997 to 998 | `test` fails | **5 tests fail**: the hand-calculated examples, the constant check, the overflow limit, and a fuzz test that found a counterexample at once | *link after push* |
| `ci-demo/no-k-check` | The safety check that k never falls is deleted from `swap` | `test` fails | **1 test fails**: the one added to close the coverage gap. Coverage stays at 100%, because the deleted check takes its branch with it | *link after push* |
| `ci-demo/format` | A badly formatted test file | `quality` fails, so the other jobs are skipped | The format check fails; everything else would pass | *link after push* |

The `no-k-check` row is the key result. The deleted check is only caught because coverage analysis prompted a test for a branch that had seemed unreachable. Before that test existed, CI would have stayed green.

---

## 4. Lint results

Raw output: [`evidence/forge-lint-src.txt`](evidence/forge-lint-src.txt).

**`forge lint` on `src/`: no findings.** Two lints are switched off inline, each with a reason next to it:
- `block-timestamp`: the timestamp is only used for user-chosen deadlines.
- `reentrancy-events`: an event must come after the swap because it reports the output amount, and `nonReentrant` prevents any reordering.

---

## 5. What the pipeline would and would not catch

**Would catch:**
- a logic change (wrong operator, wrong constant, deleted check): `test`
- new code without tests: `coverage`
- a contract growing past the deployment limit: `quality`
- a known bug pattern: `lint`

**Would not catch:**
- a design flaw no test describes
- a bug that only appears with a real deployed token
- weaker tests, e.g. a deleted assertion (coverage would not drop)
- a rise in gas cost, because gas is not checked
