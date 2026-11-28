# Continuous integration pipeline (LO5.2–5.4)

**Pipeline definition:** [`.github/workflows/test.yml`](../../.github/workflows/test.yml), run by GitHub Actions on every push and pull request, nightly, and on demand.

**Why CI matters here:** a smart contract cannot be patched after deployment. Every quality check in this project therefore has to run **automatically and identically on every change**, so that a later edit cannot quietly break a property that was once tested. CI turns the one-off results in [results.md](results.md) into **enforced gates**.

---

## 1. Pipeline design (5.2)

```
push / pull request
   │
   ▼
quality ── fmt (tests, scripts) ─ fmt (src) ─ build + EIP-170 size ─ lint (high/med = error)
   │            (cheapest checks first: no point testing code that doesn't build)
   ├──────────────┬──────────────┬──────────────┬──────────────┐
   ▼              ▼              ▼              ▼              ▼
 test          coverage         gas          slither        symbolic
 ci profile:   lines/funcs      snapshot ±5%  static         2 properties
 10k fuzz,     100%, branches   + worst-case  analysis,      proved for all
 512×100       ≥95% gate        gas ≤ budget  fail on high   uint112 inputs
 invariants
                                                         nightly / manual only:
                                                         mutation ── forge --mutate, report artifact
```

| Job | What it runs | What it guards | Requirement(s) | Why this design |
|---|---|---|---|---|
| `quality` | `forge fmt --check`, `forge build --sizes`, `forge lint` | Style, compilation, deployability, known bug patterns | QR1, MQ2 | Fast (under 1 min) and catches the most common breakage. The other jobs `need` it, so they don't waste time on code that doesn't build |
| `test` | `forge test` with `FOUNDRY_PROFILE=ci` | All functional, safety, security and robustness tests | FR*, SR*, SEC*, ROB1, LIV1 | The `ci` profile runs **40× more fuzz runs** and **4× more invariant calls** than local work: it is thorough where time is cheap |
| `coverage` | `forge coverage` + `scripts/check_coverage.py` | That the tests still reach every line, function and branch of `src/` | Adequacy (LO3) | Coverage that can silently fall is useless. The gate fails the build if new untested code is added |
| `gas` | `forge snapshot --check --tolerance 5`, gas probe, `scripts/gas_stats.py` | Gas regressions; worst case per operation within budget | MQ1 | Users pay gas on every call, so a regression is a real cost. A 5% tolerance avoids failing on harmless noise |
| `slither` | Slither static analysis | Known vulnerability patterns the tests may not target | SEC*, QR1 | An independent tool with a different method. It catches some classes of bug (e.g. ordering) that testing misses |
| `symbolic` | `forge test --symbolic` on the two provable properties | That those properties stay **proved** for all inputs | SR3, MQ3 | A proof is stronger than any number of tests. Only provable properties run, because the timeouts would fail the job (see [results.md](results.md)) |
| `mutation` | `forge test --mutate` | The **quality of the tests**: would they catch an injected bug? | Adequacy (LO3/LO4) | It takes several minutes, so it runs nightly and on demand rather than on every push. The report is uploaded as an artifact |

**Other design choices:**
- **Pinned versions** (Foundry `v1.10.0`, solc 0.8.39, OpenZeppelin v5.7.0, Slither 0.11.6) make CI results identical to local ones and reproducible later.
- **Least-privilege permissions** (`permissions: {}`, read-only per job) and `persist-credentials: false`: a CI job cannot push to the repository even if a dependency were compromised.
- **The frozen `src/` on `main`:** `src/AMM.sol` keeps the formatting issues it was submitted with (review finding F-09). On `main` the `src` format step only *warns* (`continue-on-error`). On every other branch, including `fixes`, it must pass. This is an explicit, documented exception, not a hidden one.

---

## 2. How testing is embedded in the pipeline (5.3)

| Level / technique | Where it runs | Depth in CI |
|---|---|---|
| Unit tests (examples, partitions, boundaries) | `test` | All, every push |
| Fuzz and differential tests | `test` | 10,000 runs each (`ci` profile) |
| Bounded exhaustive check | `test` | All 32,768 cases |
| Integration (weird tokens, reentrancy, wrapper) | `test` | All, every push |
| System scenarios (lifecycle, attacks) | `test` | All, every push |
| Stateful invariants | `test` | 512 campaigns × 100 calls = 51,200 calls |
| Coverage | `coverage` | Gate: lines/functions 100%, branches ≥ 95% |
| Gas measurement | `gas` | Snapshot ±5% + per-operation budget |
| Static analysis | `quality` (lint), `slither` | Lint high/med = error; Slither high = error |
| Symbolic execution | `symbolic` | 2 proofs |
| Mutation testing | `mutation` | Nightly / manual |

**Required level of testing for CI.** A change can only merge when every per-push job is green. This means: all tests pass at CI depth, coverage stays at target, gas stays in budget, there are no high-severity lint or Slither findings, and the proofs still hold. Mutation testing is *advisory* (nightly). A falling mutation score is a signal to strengthen the tests, but it does not block an urgent fix.

---

## 3. Showing the pipeline works (5.4)

A pipeline that is always green proves nothing, so it has to be shown to **fail when it should**. For each gate, a deliberate fault was injected on a throwaway `ci-demo/*` branch. The expected red run is recorded below, followed by the green run once the fault is reverted.

Each gate's command was first run **locally on its demo branch** (raw output: [evidence/ci-demo-local.txt](evidence/ci-demo-local.txt)). The GitHub Actions runs are linked once the repository is pushed.

| Demo branch | Injected fault | Gate expected to fail | Local result (same command as CI) | CI run |
|---|---|---|---|---|
| `main` (first push) | *(none: the real submitted code)* | `quality` → "Format check (src)" warns | `forge fmt --check src` exits 1. AMM.sol formatting (F-09) is a **genuine** issue | *link after push* |
| `ci-demo/fee-bug` | Fee constant `997 → 998` in `AMM.sol` | `test` | **5 tests fail**: the exact-value examples, the constant check, the overflow ceiling, and the **differential fuzz test, which found a counterexample on its first input** | *link after push* |
| `ci-demo/no-k-check` | Delete the k check in `swap()` | `test` (and the `coverage` branch count) | **1 test fails**: `test_FeeOnTop_KCheckBlocksSwapThatWouldLowerK`, the test added to close the coverage gap. Without it, this deletion would go unnoticed | *link after push* |
| `ci-demo/gas-regression` | An extra storage write (`swapCount++`) in `swap()` | `gas` | Gas probe: **swap 105,564 > budget 90,000**; `forge snapshot --check` exits 1 | *link after push* |
| `ci-demo/format` | Mis-formatted test file | `quality` | `forge fmt --check test script` exits 1 | *link after push* |

The `no-k-check` row ties the evidence together. That fault is caught **only** because coverage analysis prompted a test for a branch that had looked unreachable. With the original suite, CI would have stayed green.

**What kinds of issue the pipeline would catch, with examples:**
- **A logic change** (wrong operator, wrong constant, deleted check): `test`, and nightly `mutation`.
- **New code without tests:** `coverage`, through the function or branch gate.
- **A gas regression**, for example storing more state per swap: `gas`.
- **A contract outgrowing the deployment limit:** `quality` (`build --sizes`).
- **A known vulnerability pattern**, for example a new external call before a state update: `slither` / `lint`.
- **Weaker tests**, for example someone deleting an assertion: nightly `mutation` (more survivors).

**What it would NOT catch:**
- an economic design flaw no test or invariant describes
- a bug that only appears with a real mainnet token
- real MEV behaviour

These are covered by review ([review.md](review.md)) and listed as gaps in [results.md](results.md).
