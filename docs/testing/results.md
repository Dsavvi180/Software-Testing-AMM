# Test results and evaluation (LO3.3–3.4, LO4)

This document reports **what the testing found**, **how good the testing itself is**, and **where it falls short**. Raw outputs are in [`evidence/`](evidence/). Every number can be reproduced with the commands in §7.

---

## Targets

Each target is set for what it measures and *why that level* is appropriate for code that holds other people's money. They are realistic for a small contract with good tooling. A production team would aim for the same levels, plus an external audit.

| # | Measure | Target | Why this level |
|---|---|---|---|
| T1 | Tests passing | 100% at CI depth | Any failing test is a known defect or a broken test. Neither may merge |
| T2 | Line and function coverage of `src/` | **100%** | The contracts are small (about 330 lines). Code that is never executed has *no* evidence behind it, and in a contract that can't be patched, there is no excuse for untested code |
| T3 | Branch coverage of `src/` | **≥ 95%** | 100% is the aim, but some branches may be defensive and unreachable with honest tokens (the k check was one). Requiring 100% would push towards contrived tests or deleting defensive code. 95% leaves room for documented, unreachable branches |
| T4 | Mutation score (killed ÷ non-equivalent mutants) | **≥ 90%** | Coverage shows code *ran*; mutation shows the tests would *notice a change*. Not 100%, because some surviving mutants are *equivalent* (they change nothing observable) or only change things the requirements don't constrain, such as event-argument order in a log. Each survivor must be explained |
| T5 | Invariant campaigns | 0 violations over ≥ 256 runs × 50 calls (local) and 512 × 100 (CI) | Depth 50–100 covers long multi-user histories. Hundreds of independent runs make an unseen violation unlikely (see the rule of three, §4.1) |
| T6 | Fuzz runs per property | ≥ 256 local, **10,000** in CI | At 10,000 runs with no failure, the rule of three bounds the per-input failure rate at about 0.03% for the sampled distribution |
| T7 | Symbolic proofs | Every pricing property either proved, or covered by an equivalent exhaustive or differential check | A proof is the strongest evidence. Where the solver cannot finish, the property needs another strong technique |
| T8 | Gas | Every operation's **worst case** ≤ its budget (requirements.md MQ1) | Users pay the worst case, not the average |
| T9 | Contract size | < 24,576 bytes | Above this the contract cannot be deployed |
| T10 | Static analysis | 0 unexplained high/medium findings | Every tool finding is either fixed or triaged with a reason |
| T11 | Traceability | Every requirement has at least one passing test or review item | A requirement nobody checks is only a wish |

---

## 1. Results at a glance

| # | Target | Achieved | Met? | Evidence |
|---|---|---|---|---|
| T1 | All tests pass at CI depth | **115 / 115 pass**, `ci` profile | ✅ | [evidence/test-run-ci-profile.txt](evidence/test-run-ci-profile.txt) |
| T2 | Line and function coverage 100% | **100% lines (93/93), 100% functions (12/12)**, 100% statements (136/136) | ✅ | [evidence/coverage-summary.txt](evidence/coverage-summary.txt), [HTML report](evidence/coverage-html/index.html) |
| T3 | Branch coverage ≥ 95% | **100% (31/31)**, up from 96.15% after closing a gap (§4.2) | ✅ | same |
| T4 | Mutation score ≥ 90% of non-equivalent | Run 1: 93.3% raw → **run 2: 96.0% raw; 389/389 = 100% of non-equivalent** | ✅ | [run 1](evidence/mutation-run1-summary.txt), [run 2](evidence/mutation-run2-summary.txt) |
| T5 | 0 invariant violations | **0 violations**: 7 invariants × 512 runs × 100 calls (51,200 calls) | ✅ | ci-profile run |
| T6 | 10,000 fuzz runs per property | **11 properties × 10,000 runs**, no failures | ✅ | ci-profile run |
| T7 | Each pricing property proved, or covered equivalently | **2 proved** for all uint112 inputs; **2 unknown** (solver timeout), covered by exhaustive (32,768 cases) and differential (up to 2¹⁰⁰) tests | ⚠️ partly: see §4.4 | [test/symbolic/](../../test/symbolic/PricingSymbolic.t.sol) |
| T8 | Worst-case gas ≤ budget | **All 7 operations within budget** (7.4–22.0% headroom) | ✅ | [evidence/gas-stats.md](evidence/gas-stats.md) |
| T9 | Size < 24,576 B | AMM **9,796 B**, CommitRevealSwap **3,782 B** | ✅ | `forge build --sizes` |
| T10 | 0 unexplained high/medium static findings | Slither: 6 medium, **all triaged as false positives**; lint `src/`: 0 unsuppressed | ✅ | [review.md §4](review.md) |
| T11 | Every requirement traced | **20 / 20** requirements have passing tests (QR1 also has review) | ✅ | [test-plan.md §7](test-plan.md) and §5 below |

---

## 2. Planned versus implemented techniques (LO3.1)

| Technique (test-approaches.md) | Planned | Implemented | Differences from the plan, and why |
|---|---|---|---|
| Example-based | ✅ | ✅ | — |
| Category-partition / boundary values | ✅ | ✅ 59 unit tests | **Added:** 6 tests found necessary by mutation testing (address order, double minimum, token1 dust, …) |
| Property-based fuzzing | ✅ | ✅ 11 properties | — |
| Differential | ✅ | ✅ 2 kinds: pricing vs an invariant-derived `mulDiv` reference; commit-reveal vs a direct swap | **Extra:** the sandwich test's numbers were also checked against an **independent Python model**, and matched to every digit |
| Stateful invariants | ✅ | ✅ 7 invariants | — |
| Symbolic execution | ✅ | ⚠️ 2 of 4 proved | The solver could not handle the non-linear properties (§4.4) → **added bounded exhaustive testing** (not in the plan) |
| Integration with weird tokens | ✅ 4 mocks | ✅ **6 mocks** | **Added `FeeOnTopToken`** (prompted by coverage) and **`RebasingToken`** (prompted by review), each producing a new finding |
| Coverage | ✅ | ✅ | — |
| Mutation testing | ✅ | ✅ 2 runs | Survivors triaged one by one, and tests added |
| Gas measurement + statistics | ✅ | ✅ | **Changed:** cold-storage measurement (`vm.cool`) so that later calls in a test are not falsely cheap |
| Static analysis + review | ✅ | ✅ | — |
| CI | ✅ | ✅ 7 jobs | — |

**Totals by level:**

| Level | Tests |
|---|---|
| Unit | 59 |
| Integration | 27 |
| System | 9, plus 1 invariant suite with 7 invariants |
| Development-time (original) | 19 |
| **Total** | **115** |

---

## 3. Evaluation criteria per technique (LO3.2)

Each technique gets the adequacy criterion that matches *what it is supposed to show*:

| Technique | Criterion | Why this criterion |
|---|---|---|
| Unit / partition / boundary tests | Every partition and boundary in the requirement has a test (**requirement coverage**), plus **branch coverage** | Partitioning is about *classes of input*, so adequacy means every class was tried, and every branch the classes lead to ran |
| Fuzz tests | **Number of runs** (10,000) and the **rule-of-three bound** on the failure rate | A random sample's strength is its size. The bound turns "no failures" into a number |
| Invariant tests | **Runs × depth**, and **handler success rate** (from the call counters) | A campaign where every call reverts tests nothing. The counters show the actions were real |
| Differential tests | **Zero disagreements** across all runs | Two independent implementations either agree or one is wrong |
| Symbolic execution | Proved / unknown / counterexample per property | A proof is all-or-nothing, so an "unknown" must be reported as such |
| The whole suite | **Coverage** (did the tests reach the code?) and **mutation score** (would they notice if it were wrong?) | Coverage alone overstates quality, because code can run without being checked. Mutation measures the checking |
| Gas | **Worst case** (max) against budget; mean/sd/p95 to describe the spread | Users pay the worst case, and the distribution shows whether the worst case is typical |
| Review | Every checklist item has a verdict, and every tool finding has a triage | Review is judged by completeness and justification, not by a number |

---

## 4. Results (LO3.3)

### 4.1 Functional and safety testing
- **115 tests pass** at CI depth.
- **11 fuzz properties × 10,000 runs**, and **7 invariants over 51,200 random calls** (512 campaigns × 100), with no failure.
- In the sampled final campaign, **65 of 66** handler actions did real work (deposits, withdrawals, swaps both ways, donations, commit-reveals, time jumps). The one skipped action was a dust withdrawal. So the invariants were checked against genuine activity.

### 4.2 Coverage
- Final: **100% lines, statements, branches and functions** on both contracts.
- The first measurement had **96.15% branches on AMM.sol**. The never-executed branch was the defence-in-depth `KInvariantViolated` revert. Rather than calling it "unreachable" and stopping, we asked **what input would reach it**. The answer was a token that charges its fee *on top*. The new test shows the k check does protect LPs. The same token then revealed that `removeLiquidity` has no equivalent protection (**finding F-07**).
- **Coverage analysis therefore directly produced a new defect finding.**

### 4.3 Mutation testing
| | Run 1 | Run 2 |
|---|---|---|
| Mutants generated | 413 (8 did not compile) | 413 (8 did not compile) |
| Killed | 378 | **389** |
| Survived | 27 | 16 |
| Score (raw) | 93.3% (Wilson 95% CI 90.5–95.4%) | **96.0%** (93.7–97.6%) |
| Score excluding equivalent mutants | 97.2% (378/389) | **100% (389/389)** (Wilson 95% lower bound 99.0%) |

**What the 11 non-equivalent survivors of run 1 showed:** each one is a real weakness *in the tests*.

| Survivor(s) | Mutation | What the tests were missing | Killed by |
|---|---|---|---|
| #15, #16, #25 | `==`→`>=`, `!=`→`<` on token addresses | **Hidden address-order assumption:** the only foreign address tested (0xBEEF) is smaller than both tokens | `test_RevertWhen_SwapTokenWithHighestAddress`, `test_Swap_IndependentOfTokenAddressOrder`, `test_Reveal_IndependentOfTokenAddressOrder` |
| #26, #27 | `!=`→`<`/`>` in the wrapper's token check | The AMM's identical `InvalidToken()` error masked the wrapper's own check | `test_RevertWhen_RevealForeignToken_BeforeTouchingAnyToken` |
| #5, #12 | `a<min ∥ b<min` → XOR | No test broke **both** minimums at once | `test_LaterDeposit_RevertWhen_BothMinimumsMissed`, `test_RevertWhen_BothMinimumsMissed` |
| #10 | delete `amount1 == 0` | Dust was only tested on the token0 side | `test_Removal_DustBoundary_Token1Side` |
| #13 | delete `amountIn == 0` | Shows the check is **not redundant**: with a donation present, a 0-token swap could claim it | `test_RevertWhen_SwapZeroAmountEvenWithDonationPresent` |
| #24 | `<` → `!=` on the reveal delay | Every reveal was exactly one block later | `test_Reveal_ManyBlocksLaterStillWorks` |
| #4 | `<=` → `<` in the deposit ratio | No rounding **tie** was tested | `test_LaterDeposit_RoundingTieUsesFirstBranch` |

**The 16 equivalent survivors**, each argued individually:

| Survivors | Mutation | Why it is equivalent |
|---|---|---|
| 13 | `x == 0` → `x <= 0` on a `uint` | Identical, because an unsigned value cannot be below 0 |
| `AMM.sol:130` | `root <= MIN` → `root < MIN` | Equivalent because the later `liquidity == 0` check rejects the same case with the same error |
| `AMM.sol:207` | `k < kBefore` → `k <= kBefore` | Equivalent because the 0.3% fee makes k rise **strictly** on every successful swap, so `k == kBefore` never happens |
| `CommitRevealSwap.sol:81` | `committedAt == 0` → `<= 0` | Identical, for the same unsigned reason |

### 4.4 Symbolic execution
| Property | z3 (120 s) | bitwuzla (300 s) | Status |
|---|---|---|---|
| Output never empties the reserve | proved (27 ms) | proved (16 ms) | ✅ **proved for all uint112 inputs** |
| `quote` never rounds up | proved (0 ms) | proved | ✅ **proved** |
| k never decreases | timeout | timeout | ❓ unknown |
| Fee never favours the trader | timeout | timeout | ❓ unknown |

- Narrowing the inputs to **32, 16 and even 8 bits did not help**, because the EVM computes on 256-bit words regardless. This is an honest limit of current SMT solvers on non-linear 256-bit arithmetic, not of the property.
- Both unknown properties are instead covered by:
  1. **bounded exhaustive testing** of all 32,768 inputs in 1..32, where rounding matters most
  2. **differential fuzzing** up to 2¹⁰⁰
  3. the `swap` k check plus the k invariant at system level

### 4.5 Gas (MQ1) and size (MQ2)

Measured with cold storage per call, 100 samples per operation (20 for the first deposit). Raw data: [evidence/gas-samples.csv](evidence/gas-samples.csv).

| Operation | n | mean | sd | median | p95 | max | budget | headroom | corr(size, gas) |
|---|---|---|---|---|---|---|---|---|---|
| `swap` 0→1 | 100 | 83,305 | 6.7 | 83,310 | 83,310 | 83,310 | 90,000 | 7.4% | +0.74 |
| `swap` 1→0 | 100 | 83,351 | 6.7 | 83,356 | 83,356 | 83,356 | 90,000 | 7.4% | +0.74 |
| `addLiquidity` (first) | 20 | 226,980 | 12.5 | 226,990 | 226,990 | 226,990 | 250,000 | 9.2% | +0.81 |
| `addLiquidity` (later) | 100 | 117,060 | 10.9 | 117,061 | 117,073 | 117,073 | 150,000 | 22.0% | +0.86 |
| `removeLiquidity` | 100 | 90,092 | 6.0 | 90,098 | 90,098 | 90,098 | 100,000 | 9.9% | +0.87 |
| `commit` | 100 | 45,877 | 4.0 | 45,878 | 45,878 | 45,878 | 50,000 | 8.2% | +0.12 |
| `reveal` | 100 | 183,632 | 6.7 | 183,637 | 183,637 | 183,637 | 220,000 | 16.5% | +0.74 |

**How to read the statistics:**
- The **spread is tiny**: sd ≤ 13 gas, about 0.01% of the cost.
- The size–gas correlation is **statistically strong** (≈ +0.8) but **practically negligible**: a few dozen gas across trade sizes varying by a factor of 50,000. It most likely comes from small per-byte costs of handling larger values (the exact source was not isolated), not from the AMM logic.
- So a single measurement *would* have been representative here. Without measuring the distribution, we could not have known that.
- The cold-storage measurement (83,310) agrees to within 12 gas with the baseline from Foundry's gas report (83,322), an independent cross-check of the instrumentation.

### 4.6 Static analysis
- Slither ran 102 detectors and produced 6 results, all `incorrect-equality`, all false positives (each triaged in [review.md §4](review.md)). There were **no** reentrancy, unchecked-transfer or arbitrary-send results.
- `forge lint`: `src/` clean (2 justified inline suppressions); `test/` has 11 environment-read warnings, not applicable without `via-ir`.

### 4.7 Measured security and economic results
| Scenario | Result |
|---|---|
| Sandwich, victim with **no** slippage limit | victim loses **1.70** tokens (17% of a 10-token trade); attacker gains **1.19** |
| Sandwich, victim with a **1%** limit | best possible front-run is 5.07 tokens; attacker gains at most **0.07** (**17× less**) |
| Inflation attack | victim loses nothing; attacker loses about 999 of the 1000-token donation |
| LP fee income (20 + 20 round trips) | early LP **+0.83%**, later LP **+0.28%** (earlier LPs earn more, as expected) |

### 4.8 Defects found
**In the system under test** (13 findings, [review.md §3](review.md)):
- 3 of them, F-01, F-09 and F-10, are fixed on `fixes`, with F-01 fixed test-first.
- New findings that came *from testing*: **F-07** (coverage), **F-08** (a failed expectation), and **F-03** observed in practice by the spy contract.

**In the tests themselves.** Testing the tests matters as much as testing the code:
1. The first integration run had **7 failures** caused by a helper that never seeded the pool, plus one wrong expected error. Both were fixed in the tests, with no `src/` change.
2. The first rebasing test **expected the wrong behaviour**. It failed and showed that the *next trader pays the deficit* (F-08).
3. The exhaustive test used **95% of the per-test gas limit**, so its domain was reduced for safety under coverage builds.
4. **11 weaknesses** in the tests were found by mutation testing (§4.3).

---

## 5. Evaluation: what the results tell us (LO3.4)

| Req. | Strongest evidence | Verdict |
|---|---|---|
| FR1 pricing | Exact examples; differential (0 disagreements / 10,000); exhaustive (32,768) | **Met** |
| FR2 first deposit | Boundary √ = 1000 / 1001; mutation-checked | **Met** |
| FR3 proportional deposit | Both branches + the tie case; slippage boundaries | **Met** |
| FR4 withdrawal + fees | Exact pro-rata; lifecycle shows fee income | **Met** |
| FR5 commit-reveal | Every rule has a negative test; differential vs a direct swap | **Met** |
| FR6 events | `expectEmit` on every event, including fee-on-transfer amounts | **Met** |
| SR1 k / reserves | Fuzz, exhaustive, invariant (51,200 calls), defence branch tested | **Met** |
| SR2 value per share | Invariant + fuzz | **Met for standard and fee-on-transfer tokens; NOT for fee-on-top tokens (F-07)** |
| SR3 never empties | **Proved** symbolically + invariant | **Met** |
| LIV1 can always withdraw | Invariant with snapshot and rollback | **Met** |
| SEC1 reentrancy | 4 attack paths blocked | **Met**; read-only reentrancy for integrators open (F-03) |
| SEC2 inflation | Attack executed; attacker loses | **Met** |
| SEC3 sandwich | Loss quantified and capped by the limit | **Met** (bounded, not eliminated: F-12) |
| SEC4 weird tokens | 6 mocks | **Partly met**: no-return, returns-false and fee-on-transfer are handled; fee-on-top and rebasing are unsupported (F-07, F-08) |
| SEC5 commitments private | Other sender, replay, re-commit | **Met** |
| ROB1 bad inputs | Every error class tested | **Met**, except the F-01 panic (fixed on `fixes`) |
| MQ1 gas | Worst case within budget | **Met** |
| MQ2 size | 9.8 KB / 3.8 KB | **Met** |
| MQ3 precision | Zero rounding error (differential); every rounding favours the pool | **Met** |
| QR1 maintainability | Review + lint | **Met on `fixes`**; on `main`, formatting and comment issues remain (F-09, F-10) |

**Overall confidence.** The core financial guarantees are supported by several *independent* techniques that agree: example, partition, fuzz, differential, exhaustive, invariant, partly symbolic, mutation-checked and reviewed. Confidence in them is high. The guarantees are: correct pricing, no free value extraction, LPs never diluted by honest tokens, the pool never emptied, and funds never locked. Confidence is lower for behaviour with **unusual real-world tokens** and for **real MEV conditions**, both of which can only be modelled here.

---

## 6. Gaps and omissions in the testing (LO4.1)

| # | Gap | Why it exists | Impact | Remedy |
|---|---|---|---|---|
| G1 | **No real tokens**: every token is a mock | No mainnet-fork setup (needs an RPC provider and API key) | A real token's quirk that no mock imitates is untested (F-07 and F-08 were only found because someone *thought* to model them) | Fork tests against USDT, USDC, stETH and a fee-on-transfer token (`vm.createSelectFork`) |
| G2 | **No real MEV environment** | There is no mempool or block builder locally | The sandwich test places transactions by hand; it cannot show what a builder *would* do | Simulate on a forked chain with a bundle simulator, or measure on a testnet |
| G3 | **Two pricing properties not proved** | SMT solvers time out on 256-bit non-linear arithmetic | Confidence rests on sampled and bounded checks, not proof | A theorem prover (e.g. Certora or Isabelle), or a proof on paper in the report |
| G4 | **The invariant handler shapes the search** | Bounded inputs and a fixed set of actions | Sequences the handler cannot produce (e.g. exotic-token pools, LP-token transfers between users) are never explored | Add more handler actions (LP transfers, a fee-on-top pool) and a run with unbounded inputs |
| G5 | **Fuzz confidence is distribution-dependent** | `bound()` and Foundry's edge-biased generator decide what is sampled | The rule-of-three bound only holds for the *sampled* distribution | Longer nightly campaigns; corpus-guided fuzzing |
| G6 | **Self-review** | Single author | Shared blind spots between the code and the review | An independent audit or peer review |
| G7 | **Gas excludes the base transaction and calldata cost** | Frame-level measurement | Numbers are about 21,000+ gas below what a user actually pays | Measure full transactions on a local node (`anvil`) with `cast` receipts |
| G8 | **Read-only reentrancy is only observed, not prevented** | `src/` is frozen | Integrators could be harmed | Guarded getter (F-03 recommendation) |

## 7. How the testing compares with the targets (LO4.3)

Every numerical target T1–T6 and T8–T11 was **met or exceeded**. The one partial is **T7 (symbolic)**: 2 of 4 properties proved.
- This is a gap in the *tool's* capability rather than the test effort, and the plan's fallback (another equally strong technique) was applied.
- Exhaustive testing over a small domain is a complete check there, but it is **not** a proof for large values. That is why it is paired with differential fuzzing up to 2¹⁰⁰ and an overflow-ceiling test.

**Interpreting "100% of non-equivalent mutants".** This is the highest possible mutation result, and it should be read carefully:
- **It depends on the equivalence judgements**, which are made by hand. They are argued individually in §4.3 so that others can check them.
- **The mutation operators are simple** (single-operator changes). Real bugs can be more complex, such as wrong formulas or missing whole features. A 100% score says the tests catch *every small slip*, not every possible bug.

**Interpreting "0 failures" statistically (rule of three).** If N independent random trials find no failure, the 95% upper confidence bound on the per-trial failure probability is about 3/N:
- 10,000 fuzz runs → ≤ **0.03%** per input
- 51,200 invariant calls → ≤ **0.006%** per call, for the distribution sampled

Invariant calls within one campaign are **not independent** (each depends on the state before it), so the per-campaign figure (512 campaigns → ≤ 0.59%) is the more conservative reading.

## 8. What would be needed to reach or exceed the targets (LO4.4)

1. **Close T7:** prove `PreservesK` and `FeeNeverFavoursTrader` by hand in the report (the algebra is short; see requirements.md SR2), or in a prover that supports non-linear integer arithmetic. Re-try newer SMT solvers in the nightly job.
2. **Go beyond the mocks (G1):** add a `test/fork/` suite run nightly against real token contracts.
3. **Strengthen invariants (G4):** add actions for LP-token transfers and a second pool with a fee-on-top token. The SR2 invariant would then *find* F-07 automatically instead of relying on a hand-written test.
4. **Stronger mutation operators:** add Slither's `slither-mutate` (a different mutation tool) to cross-check the score.
5. **Independent review (G6):** a peer audit using the same checklist, comparing findings.
6. **Production gate:** an external audit before any deployment holding real funds. No amount of self-testing replaces it.

---

## 9. Reproducing every number

```shell
FOUNDRY_PROFILE=ci forge test                                   # T1, T5, T6
forge coverage --no-match-coverage "(test|script|lib)" --report summary   # T2, T3
forge test --mutate src/AMM.sol src/CommitRevealSwap.sol         # T4 (about 6 minutes)
forge test --symbolic --match-path "test/symbolic/*" --symbolic-solver bitwuzla --symbolic-timeout 300   # T7
GAS_PROBE=true forge test --match-test GasProbe && python3 scripts/gas_stats.py   # T8
forge build --sizes                                             # T9
slither . --filter-paths "lib/|test/"; forge lint src           # T10
```
