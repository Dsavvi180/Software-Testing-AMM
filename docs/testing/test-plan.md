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
| **P2: high** | FR1–FR5, SEC3, SEC5, MQ3 | Users get wrong prices or shares, or lose value to MEV | Medium | Core functionality; checked with examples + partitions + boundaries + fuzz/exhaustive |
| **P3: medium** | ROB1, FR6, MQ1, MQ2 | Bad UX, broken integrations, high cost, cannot deploy | Low–medium | Systematic but cheaper techniques: partitions, measurement, CI gates |
| **P4: low** | QR1 | Harder audits and maintenance | Low | Review + automated lint/format |

---

## 3. Where testing fits in the lifecycle

The project follows a **V-model**: each design level has a matching test level. On top of that, **TDD** is used for all new behaviour.

```
Requirements (requirements.md) ─────────────────── System tests + invariants   (test/system, test/invariant)
   Architecture (AMM ↔ tokens ↔ wrapper) ───── Integration tests            (test/integration)
      Detailed design (functions, formulas) ── Unit, fuzz, exhaustive tests (test/unit)
                         Code (src/)
```

| When | What runs | Why there |
|---|---|---|
| While writing code (locally) | `forge test` (unit, fuzz, invariants at the default profile) | Fast feedback, within seconds |
| Every push / pull request (CI) | fmt, build + size, lint, full tests at the `ci` profile, coverage gate, gas snapshot check, Slither | Nothing reaches `main` without passing every gate |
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
| `FeeOnTopToken` *(added in v2)* | `test/mocks/` | The sender pays an extra 1% on top of every transfer | Added after **coverage** showed the k-check branch never ran. It reaches that branch, and revealed F-07 |
| `RebasingToken` *(added in v2)* | `test/mocks/` | Balances can shrink with no transfer (negative rebase) | Added after **review** raised rebasing tokens. It revealed the real behaviour of F-08 |
| `ReserveSpy` *(added in v2)* | `test/integration/Reentrancy.t.sol` | An "integrator" that reads the pool's reserves mid-callback | Instrumentation for read-only reentrancy (F-03): makes stale reads *observable* |
| `AMMHandler` | `test/invariant/` | Gives the invariant fuzzer bounded, valid actions (add, remove, swap ×2, donate, warp) for several actors | SR1–SR3, LIV1: without it, most random calls would just revert and the campaign would test nothing |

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

---

## 7. Traceability matrix (v2: actual tests)

v1 of this section listed the *planned* tests. It is kept in git at commit `75c69c7`. v2 maps every requirement to the test functions that now exist. Files: `AMM.t` and `CRS.t` are the development-time suites; the rest are in `test/<level>/`. All 115 tests pass, and every requirement has at least one test.

| Req | Pri. | Tests (file: function) | Technique |
|---|---|---|---|
| FR1 | P2 | `unit/Pricing`: `test_getAmountOut_KnownValue`, `test_getAmountOut_BoundaryOfZeroOutput`, `testFuzz_getAmountOut_IsExactFloor`, `_MonotonicInInput`, `_FeeNeverFavoursTrader`; `unit/PricingExhaustive`: `test_Exhaustive_PricingPropertiesHoldForAllSmallInputs`; `unit/Swap`: `test_Swap_Token1ForToken0_MatchesFormula`, `test_Swap_IndependentOfTokenAddressOrder`; `AMM.t`: `test_Swap_MatchesFormulaAndIncreasesK` | Example, BVA, fuzz, exhaustive |
| FR2 | P2 | `unit/AddLiquidity`: `test_FirstDeposit_RevertWhen_RootEqualsMinimum`, `_RootJustAboveMinimum_MintsOneShare`, `_RevertWhen_OneSideIsZero`, `_ExtremeRatioIsAllowed`; `AMM.t`: `test_FirstDeposit_MintsSqrtMinusMinimumLiquidity` | BVA, partition |
| FR3 | P2 | `unit/AddLiquidity`: `test_LaterDeposit_ExactRatio_UsesBothAmounts`, `_ExcessToken0_TakesOnlyRatioAmount`, `_RoundingTieUsesFirstBranch`, `_SlippageBoundary_Token0/1`, `_RevertWhen_BothMinimumsMissed`; `unit/Pricing`: `test_quote_*`, `testFuzz_quote_IsExactFloor`; `AMM.t`: `test_SecondDeposit_IsProportionalAndTakesNoExcess` | Partition, BVA, fuzz |
| FR4 | P2 | `unit/RemoveLiquidity`: `test_PartialRemoval_IsProRata`, `test_RemoveBalanceBoundary`; `system/Lifecycle`: `test_Lifecycle_LPsEarnFees_EarlierLPEarnsMore`; `AMM.t`: `test_RemoveLiquidity_ReturnsProRataShare`, `test_FeesAccrueToLiquidityProviders` | Example, scenario |
| FR5 | P2 | `CRS.t` (6 tests); `integration/CommitRevealIntegration`: `test_Reveal_Token1ForToken0`, `_ManyBlocksLaterStillWorks`, `_IndependentOfTokenAddressOrder`, `test_RevertWhen_RevealTokenOutsidePair`, `_RevealForeignToken_BeforeTouchingAnyToken`, `_RevealAfterCommittedDeadline`, `test_Recommit_RestartsTheDelay`, `testFuzz_Reveal_PaysQuotedPrice` | Negative tests, BVA, differential |
| FR6 | P3 | `unit/AddLiquidity`: `test_FirstDeposit_EmitsLiquidityAdded`, `test_LaterDeposit_EmitsLiquidityAdded`; `unit/RemoveLiquidity`: `test_EmitsLiquidityRemoved`; `unit/Swap`: `test_Swap_EmitsSwapEvent`; `integration/CommitRevealIntegration`: `test_CommitAndReveal_EmitEvents`; `integration/NonStandardTokens`: `test_FeeOnTransfer_DepositCreditsOnlyWhatArrived` | Instrumentation (`expectEmit`) |
| SR1 | P1 | `invariant`: `invariant_ReservesMatchBalances`, `invariant_KNeverDecreasesOnSwap`; `unit/Pricing`: `testFuzz_getAmountOut_PreservesK`; `AMM.t`: `testFuzz_SwapNeverDecreasesK`; `integration/NonStandardTokens`: `test_FeeOnTop_KCheckBlocksSwapThatWouldLowerK`; `system/Attacks`: `testFuzz_RoundTripSwapNeverProfits` | Invariant, fuzz, exhaustive |
| SR2 | P1 | `invariant`: `invariant_ValuePerShareNeverDecreases`; `system/Attacks`: `testFuzz_OthersCannotDiluteExistingLP`, `testFuzz_AddThenRemoveNeverProfits`; `integration/NonStandardTokens`: `test_FeeOnTop_WithdrawalLeaksValueFromRemainingLPs` (shows the exception) | Invariant, fuzz |
| SR3 | P1 | `invariant`: `invariant_PoolNeverEmpties`; `unit/RemoveLiquidity`: `test_LastLPExits_PoolNeverEmpties`; `unit/Swap`: `test_Swap_HugeTradeNeverEmptiesPool`; `unit/Pricing`: `testFuzz_getAmountOut_NeverEmptiesReserve`; `unit/PricingExhaustive`: `test_Exhaustive_PricingPropertiesHoldForAllSmallInputs` | Invariant, fuzz, exhaustive |
| LIV1 | P1 | `invariant`: `invariant_EveryLPCanAlwaysWithdraw`, `invariant_SupplyEqualsSumOfHolders` | Invariant + snapshot |
| SEC1 | P1 | `integration/Reentrancy`: 4 × `test_RevertWhen_Reentering*`, `test_ReadOnlyReentrancy_ReservesAreStaleDuringCallback` | Attack scaffolding |
| SEC2 | P1 | `system/Attacks`: `test_InflationAttack_AttackerLosesVictimKeepsFunds`; `AMM.t`: `test_DonationAttackDoesNotStealFromDepositor`; `unit/Swap`: `test_Swap_DonationIsCreditedToNextSwapper` | Attack scenario |
| SEC3 | P2 | `system/Attacks`: 3 × `test_Sandwich_*`; deadline and slippage boundary tests in `unit/*`; `AMM.t`: `test_RevertWhen_DeadlinePassed`, `test_RevertWhen_SwapSlippageExceeded` | Simulation + measurement, BVA |
| SEC4 | P1 | `integration/NonStandardTokens`: all 12 (fee-on-transfer ×5, fee-on-top ×2, rebasing, no-return ×2, returns-false ×2) | Weird-token scaffolding |
| SEC5 | P2 | `CRS.t`: `test_RevertWhen_SomeoneElseReveals`, `test_RevertWhen_RevealedTwice`; `integration/CommitRevealIntegration`: `test_Recommit_RestartsTheDelay` | Negative tests |
| ROB1 | P3 | `unit/Deployment` (4), every `test_RevertWhen_*` in `unit/*`, `test_getAmountOut_OverflowCeiling`, `test_RevertWhen_SwapZeroAmountEvenWithDonationPresent`, `test_RevertWhen_SwapTokenWithHighestAddress`, `test_quote_ZeroReserveA_PanicsWithDivisionByZero` (F-01) | Partition, BVA |
| MQ1 | P3 | `system/GasProbe`: `test_GasProbe_AllOperationsWithinBudget` + `scripts/gas_stats.py`; `.gas-snapshot` (CI) | Measurement + statistics |
| MQ2 | P3 | CI `forge build --sizes` | Measurement |
| MQ3 | P2 | `unit/Pricing`: `testFuzz_getAmountOut_IsExactFloor`, `test_quote_RoundsDown`, `testFuzz_quote_IsExactFloor`; `unit/RemoveLiquidity`: `test_Removal_RoundsDownInPoolsFavour` | Fuzz, example |
| QR1 | P4 | [review.md](review.md) checklist and findings F-09/F-10; CI `fmt` and `lint` | Review + static analysis |

## 8. Completion criteria

Testing is complete for this phase when every target in [results.md §Targets](results.md) is either met, or missed with a documented reason. The headline targets, justified in results.md, are:
- 100% line and function coverage of `src/`, and ≥ 95% branch coverage
- 0 invariant violations over the `ci` campaign
- every requirement traced to at least one passing test or review item

---

## 9. Evaluation of this plan (LO 2.2) and of the instrumentation (LO 2.4)

### Strengths of the plan
- **Risk-driven:** the strongest techniques go to the requirements whose failure would be catastrophic.
- **Every requirement traces to a test** (§7), and every test traces back to a requirement. Nothing is tested "just because".
- **Techniques complement each other:** each one covers another's blind spot (see [test-approaches.md §C](test-approaches.md#part-c-how-the-techniques-fit-together)).
- **Test quality is measured, not just test passing:** coverage of the code, and of every requirement.

### Omissions and weaknesses of the plan
1. **Mocks are models, not real tokens.** A real token with behaviour we didn't think of (rebasing, pausable, blocklists, a different `decimals`) is untested. *Fix:* mainnet-fork tests against USDT, USDC and a rebasing token.
2. **No real MEV environment.** The sandwich test places the attacker's transactions by hand. It cannot show what a real builder would do.
3. **Invariant testing is only as good as the handler.** If the handler never produces some sequence (for example a swap in the same block as a large donation), the invariants are never checked there.
4. **No formal proof.** Fuzzing and invariants give statistical confidence, and the exhaustive check is complete only on small inputs.
5. **TDD is only partial**, because the original code was written with its tests rather than after them.
6. **The `src/` freeze** means bugs found cannot be fixed on `main`, only on `fixes`.
7. **Coverage is the only measure of test strength.** It shows code ran, not that its result was checked (gap G9 in results.md).

### Evaluation of the instrumentation
- **Good:** it is entirely non-invasive (the SUT is exactly the submitted code). Ghost variables let us check *history-based* properties the contract cannot express itself. Call counters prove the campaigns did real work.
- **Weak:**
  - **Ghost variables could themselves be wrong.** A bug in the handler could hide a bug in the AMM. *Mitigation:* the handler is kept simple and its ghost logic is reviewed.
  - **No visibility inside a call.** Without editing `src/` we cannot log intermediate values, for example `received` inside `swap`. *Improvement, if `src/` were not frozen:* emit a `Sync(reserve0, reserve1)` event in `_sync`, which would also help indexers.
  - **The gas probe measures only the outermost call**, including the test's own call overhead. Numbers are comparable with each other, not an exact on-chain cost.

---

## 10. Evolution log

Each entry records what changed in the plan or the test set, and **why**. The commit hashes are the evidence.

| Date | Version | Change | Reason | Commit |
|---|---|---|---|---|
| 2026-11-28 | v1 | Plan written before any new tests: requirements, priorities, scaffolding, instrumentation, planned traceability | Plan first, then tests | `75c69c7` |
| 2026-11-28 | — | Unit suite (51 tests) + 4 token mocks + shared base | Implements the P2/P3 unit rows of §7 | `ee58541` |
| 2026-11-28 | — | Integration suite (21 tests). **The first run had 7 failures, all caused by test bugs:** the pool helper never seeded liquidity, and the fee-token mock's expected error was wrong | Testing the tests: the failures were in the scaffolding, not the SUT. Fixed in the tests only | `6118496` |
| 2026-11-28 | — | System suite + gas probe. **Changed:** gas measured with cold storage (`vm.cool`) | Without it, later calls in a test look cheaper than real transactions (warm-access discount) | `71379fd` |
| 2026-11-28 | — | Invariant + symbolic suites. **Added bounded exhaustive testing**, not in v1 | Two symbolic properties timed out (non-linear 256-bit arithmetic). The plan needed a fallback with comparable strength. The domain was also cut from 40 to 32 because the test reached 95% of the gas limit | `029f289` |
| 2026-11-28 | — | **Added `FeeOnTopToken` + 2 tests** | **Coverage** showed the `KInvariantViolated` branch never ran. The new token reaches it and also revealed finding F-07 | `de3bca7` |
| 2026-11-28 | — | **Added 9 tests** to kill 11 surviving mutants; **added `RebasingToken`** | **Mutation testing** exposed 11 test-suite weaknesses (address-order assumption, both-minimum case, token1 dust, …). The first rebasing test expected the wrong behaviour and was corrected (F-08) | `4cedace` |
| 2026-11-28 | — | CI pipeline extended to 7 jobs; Slither and lint triage; gas snapshot | LO5: make every result an enforced, repeatable gate | `0e3870f` |
| 2026-11-28 | — | `fixes` branch: formatting (F-09); **TDD red → green for F-01**; comment fixes (F-10) | Fix findings test-first without touching the submitted code on `main` | `696de7c`, `457c7cf` (red), `963bb38` (green), `62c82c3` |
| 2026-11-28 | v2 | §7 rewritten with the actual test names; results and targets recorded in results.md | Close the loop: plan → tests → measured adequacy | `194c022` |
| 2026-11-28 | — | **Symbolic suite removed** (test file, CI job, docs); the bounded exhaustive check takes its place as target T6 | Only 2 of 4 properties could be proved, and both are also checked by fuzz tests. The suite added a solver dependency and a CI job for little extra evidence, so it was dropped to keep the suite focused | `cb2b7c8` |
| 2026-11-29 | — | **Differential and mutation testing removed** (CI job, evidence, docs). The differential pricing test became an exact-floor property test, and the wrapper's test now checks against the quoted price. The tests added during mutation testing stay | Scope reduced to keep the portfolio focused. Test adequacy now rests on coverage and requirement coverage, a weakness recorded as gap G9 | this commit |
