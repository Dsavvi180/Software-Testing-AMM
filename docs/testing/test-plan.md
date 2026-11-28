# Test plan for the AMM

**Version history:** see the [evolution log](#10-evolution-log). The plan was written *before* the new tests and is updated as testing proceeds, in a test-driven style. Each change is recorded with its reason, and the git history backs this up.

The plan covers the requirements in [requirements.md](requirements.md), using the techniques explained in [test-approaches.md](test-approaches.md).

---

## 1. Scope

| In scope | Out of scope (and why) |
|---|---|
| `src/AMM.sol`, `src/CommitRevealSwap.sol` | OpenZeppelin libraries: they are externally audited and used unmodified. We test our *use* of them, not their internals |
| Interaction with standard and non-standard ERC-20 tokens | Real mainnet tokens: needs fork infrastructure (listed as a gap) |
| Gas cost and bytecode size | A front-end or off-chain tooling: none exists |

**Constraint:** `src/` stays **frozen** on `main`, exactly as submitted for the AMM coursework (tag `amm-submission`). So:
- all scaffolding and instrumentation lives in `test/`
- bugs found are logged in [review.md](review.md), and fixed test-first on a separate `fixes` branch

---

## 2. Risk-based prioritisation

Testing effort follows risk, where risk is the **impact** of a failure times its **likelihood**. In an AMM the impact of a fund-loss bug is total and irreversible, so anything that touches funds comes first.

| Priority | Requirements | Impact if broken | Likelihood | Reasoning |
|---|---|---|---|---|
| **P1: critical** | SR1, SR2, SR3, LIV1, SEC1, SEC2, SEC4 | Funds stolen or locked forever | Medium: these are the classic AMM exploit classes | Any one failure ends the protocol, so they get the strongest techniques: invariants, attack scenarios, hostile scaffolding |
| **P2: high** | FR1–FR5, SEC3, SEC5, MQ3 | Users get wrong prices or shares, or lose value to MEV | Medium | Core functionality; checked with examples + partitions + boundaries + fuzz/differential |
| **P3: medium** | ROB1, FR6, MQ1, MQ2 | Bad UX, broken integrations, high cost, cannot deploy | Low–medium | Systematic but cheaper techniques: partitions, measurement, CI gates |
| **P4: low** | QR1 | Harder audits and maintenance | Low | Review + automated lint/format |

---

## 3. Where testing fits in the lifecycle

The project follows a **V-model**: each design level has a matching test level. On top of that, **TDD** is used for all new behaviour.

```
Requirements (requirements.md) ─────────────────── System tests + invariants   (test/system, test/invariant)
   Architecture (AMM ↔ tokens ↔ wrapper) ───── Integration tests            (test/integration)
      Detailed design (functions, formulas) ── Unit, fuzz, differential, symbolic tests (test/unit, test/symbolic)
                         Code (src/)
```

| When | What runs | Why there |
|---|---|---|
| While writing code (locally) | `forge test` (unit, fuzz, invariants at the default profile) | Fast feedback, within seconds |
| Every push / pull request (CI) | fmt, build + size, lint, full tests at the `ci` profile, coverage gate, gas snapshot check, Slither | Nothing reaches `main` without passing every gate |
| Nightly or manual (CI) | Mutation testing, long invariant campaigns | Too slow (minutes to hours) for every push, but needed to judge test *quality* |
| Before release (process, not run here) | External audit, mainnet-fork tests | Listed as gaps |

**About TDD.** The original 19 tests (`test/AMM.t.sol`, `test/CommitRevealSwap.t.sol`) were written *alongside* the contracts during the AMM coursework, not strictly before them, and the portfolio says so honestly. From this plan onwards, new behaviour follows red → green → refactor:
- a failing test is committed first
- then the minimal fix
- this is demonstrated on the `fixes` branch, with separate commits visible in git

---

## 4. Test environment

| Item | Value |
|---|---|
| Framework | Foundry `forge` 1.10.0 |
| Compiler | solc 0.8.39 (pinned) |
| Libraries | OpenZeppelin Contracts v5.7.0, forge-std v1.17.0 (pinned in `foundry.lock`) |
| `default` profile | 256 fuzz runs; invariant 256 runs × depth 50 (fast, for local work) |
| `ci` profile | 10,000 fuzz runs; invariant 512 runs × depth 100 (thorough, for CI) |

Pinning every version means a result can be reproduced exactly by anyone, including the auditors.

---

## 5. Scaffolding (what we build so the code can be tested)

Scaffolding is test-only code that stands in for the parts of the environment the SUT talks to (Y&P ch. 17). Each item exists because a requirement cannot be tested without it.

| Scaffold | Location | What it does | Why it is needed |
|---|---|---|---|
| `MockERC20` | `test/AMM.t.sol` (existing) | Standard ERC-20 with a public `mint` | Gives every test controllable, well-behaved tokens |
| `FeeOnTransferToken` | `test/mocks/` | Takes a 1% fee on every transfer | SEC4/FR6: checks the AMM credits what *arrived*, not what was asked for |
| `NoReturnToken` | `test/mocks/` | `transfer`/`transferFrom` return nothing, like USDT | SEC4: checks `SafeERC20` handles it |
| `ReturnsFalseToken` | `test/mocks/` | Returns `false` instead of reverting | SEC4: checks a failed transfer can't be mistaken for success |
| `ReentrantToken` | `test/mocks/` | Calls back into a chosen target during `transferFrom` | SEC1: reproduces the ERC-777-style reentrancy attack |
| `AMMHandler` | `test/invariant/` | Gives the invariant fuzzer bounded, valid actions (add, remove, swap ×2, donate, warp) for several actors | SR1–SR3, LIV1: without it, most random calls would just revert and the campaign would test nothing |
| Reference pricing function | `test/unit/` | Exact `Math.mulDiv` version of the formula | MQ3/FR1: an independent oracle for differential testing |

---

## 6. Instrumentation (what we observe, and how)

`src/` is frozen, so all instrumentation is **non-invasive**. It observes the contracts from outside rather than editing them.

| Instrumentation | What it records | Why |
|---|---|---|
| **Ghost variables** in `AMMHandler` | Last k, last value per LP share (`k/S²`), total deposited and withdrawn per token, LP actors, total donations | The invariants for SR1/SR2 compare *now* with *before*. The contract stores no history, so the test must |
| **Call counters** per handler action, plus counts of skipped or reverted calls | How many of each action the fuzzer actually did | Shows the campaign did real work. An invariant that "passes" because every call reverted is worthless |
| **`invariant_callSummary`** | Prints the counters at the end of a campaign | Evidence for the results (saved to `evidence/`) |
| **`vm.expectEmit`** | Exact event arguments | FR6: events are the contract's own built-in instrumentation for off-chain systems |
| **`vm.snapshotState` / `revertToState`** | Lets an invariant *try* a withdrawal and roll it back | LIV1: checks every LP *could* exit without changing the campaign's state |
| **`gasleft()` probe** writing CSV via `vm.writeLine` | Gas of each operation for each random input | MQ1: raw data for statistics (needs `fs_permissions` in `foundry.toml`) |
| **`forge coverage`** | Line, statement, branch and function hits | Instruments the bytecode automatically; the adequacy criterion for LO3 |
| **`forge test --mutate`** | Killed and surviving mutants | Measures test strength; the adequacy criterion for LO3/LO4 |

---

## 7. Planned tests, by requirement (traceability matrix, v1)

v1 lists the **planned** tests. v2, after implementation, replaces this with the actual test function names.

| Req | Priority | Planned tests | File(s) |
|---|---|---|---|
| FR1 | P2 | Exact example; partitions/boundaries of Δx; differential vs `mulDiv`; output < reserve; monotone in Δx; fee ≤ no fee | `test/unit/Pricing.t.sol` *(existing: `test_Swap_MatchesFormulaAndIncreasesK`)* |
| FR2 | P2 | √ = 1000 reverts; √ = 1001 mints 1; typical | `test/unit/AddLiquidity.t.sol` *(existing: `test_FirstDeposit_MintsSqrtMinusMinimumLiquidity`)* |
| FR3 | P2 | Exact ratio / excess token0 / excess token1; slippage exactly at min / min + 1 | `test/unit/AddLiquidity.t.sol` *(existing: `test_SecondDeposit_…`, `test_RevertWhen_AddLiquiditySlippageExceeded`)* |
| FR4 | P2 | Partial / full / more than balance / zero; fees included | `test/unit/RemoveLiquidity.t.sol`, `test/system/Lifecycle.t.sol` *(existing: `test_RemoveLiquidity_…`, `test_FeesAccrue…`)* |
| FR5 | P2 | Same block vs next block; wrong details; wrong sender; replay; committed min-out enforced | *(existing: `test/CommitRevealSwap.t.sol`)* + `test/integration/CommitRevealIntegration.t.sol` |
| FR6 | P3 | `expectEmit` for each event, including fee-on-transfer amounts | `test/unit/*`, `test/integration/NonStandardTokens.t.sol` |
| SR1 | P1 | Fuzz single swap (existing); invariants for k and reserves == balances | `test/invariant/AMMInvariants.t.sol` |
| SR2 | P1 | Invariant: `k/S²` never decreases | `test/invariant/AMMInvariants.t.sol` |
| SR3 | P1 | Invariants: supply ≥ 1000, DEAD holds 1000, reserves > 0 | `test/invariant/AMMInvariants.t.sol` |
| LIV1 | P1 | Invariant: every LP can withdraw (snapshot + rollback) | `test/invariant/AMMInvariants.t.sol` |
| SEC1 | P1 | Reentrant token re-entering swap / add / remove / reveal → reverts | `test/integration/Reentrancy.t.sol` |
| SEC2 | P1 | Inflation attack scenario (existing) + attacker-loses check | `test/system/Attacks.t.sol` |
| SEC3 | P2 | Sandwich simulation with and without `amountOutMin`; deadline boundary | `test/system/Attacks.t.sol`, `test/unit/*` |
| SEC4 | P1 | No-return works; returns-false reverts; fee-on-transfer credited correctly; wrapper + fee-on-transfer reverts | `test/integration/NonStandardTokens.t.sol` |
| SEC5 | P2 | Other sender; replay | *(existing)* + `test/integration/CommitRevealIntegration.t.sol` |
| ROB1 | P3 | Every error class of every public function | `test/unit/*` |
| MQ1 | P3 | Gas snapshot + gas probe + statistics | `test/system/GasProbe.t.sol`, `scripts/gas_stats.py` |
| MQ2 | P3 | `forge build --sizes` gate | CI |
| MQ3 | P2 | Differential + overflow ceiling + rounding direction | `test/unit/Pricing.t.sol`, `test/symbolic/Pricing.symbolic.t.sol` |
| QR1 | P4 | Checklist review; lint; fmt | [review.md](review.md), CI |

---

## 8. Completion criteria

Testing is complete for this phase when every target in [results.md §Targets](results.md) is either met, or missed with a documented reason. The headline targets, justified in results.md, are:
- 100% line and function coverage of `src/`, and ≥ 95% branch coverage
- mutation score ≥ 90% of non-equivalent mutants
- 0 invariant violations over the `ci` campaign
- every requirement traced to at least one passing test or review item

---

## 9. Evaluation of this plan (LO 2.2) and of the instrumentation (LO 2.4)

### Strengths of the plan
- **Risk-driven:** the strongest techniques go to the requirements whose failure would be catastrophic.
- **Every requirement traces to a test** (§7), and every test traces back to a requirement. Nothing is tested "just because".
- **Techniques complement each other:** each one covers another's blind spot (see [test-approaches.md §C](test-approaches.md#part-c-how-the-techniques-fit-together)).
- **Test quality is measured, not just test passing:** coverage *and* mutation score.

### Omissions and weaknesses of the plan
1. **Mocks are models, not real tokens.** A real token with behaviour we didn't think of (rebasing, pausable, blocklists, a different `decimals`) is untested. *Fix:* mainnet-fork tests against USDT, USDC and a rebasing token.
2. **No real MEV environment.** The sandwich test places the attacker's transactions by hand. It cannot show what a real builder would do.
3. **Invariant testing is only as good as the handler.** If the handler never produces some sequence (for example a swap in the same block as a large donation), the invariants are never checked there.
4. **No formal proof.** Fuzzing and invariants give statistical confidence. Symbolic execution may not finish on the non-linear maths.
5. **TDD is only partial**, because the original code was written with its tests rather than after them.
6. **The `src/` freeze** means bugs found cannot be fixed on `main`, only on `fixes`.

### Evaluation of the instrumentation
- **Good:** it is entirely non-invasive (the SUT is exactly the submitted code). Ghost variables let us check *history-based* properties the contract cannot express itself. Call counters prove the campaigns did real work.
- **Weak:**
  - **Ghost variables could themselves be wrong.** A bug in the handler could hide a bug in the AMM. *Mitigation:* the handler is kept simple and its ghost logic is reviewed.
  - **No visibility inside a call.** Without editing `src/` we cannot log intermediate values, for example `received` inside `swap`. *Improvement, if `src/` were not frozen:* emit a `Sync(reserve0, reserve1)` event in `_sync`, which would also help indexers.
  - **The gas probe measures only the outermost call**, including the test's own call overhead. Numbers are comparable with each other, not an exact on-chain cost.

---

## 10. Evolution log

| Date | Version | Change | Reason |
|---|---|---|---|
| 2026-11-28 | v1 | First plan written before the new tests: requirements, priorities, scaffolding, instrumentation, planned traceability | Plan first, then tests (TDD-style) |
