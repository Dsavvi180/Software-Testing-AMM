# Code review and inspection (LO5.1)

**Code reviewed:** [`src/AMM.sol`](../../src/AMM.sol) and [`src/CommitRevealSwap.sol`](../../src/CommitRevealSwap.sol), at tag `amm-submission`.

**Why review as well as testing:** testing can only check behaviours someone thought to test, in an environment that can be simulated. Some important AMM risks can't be reproduced in a local test at all:
- real MEV ordering
- an *external* protocol reading our reserves mid-call
- misleading documentation

Inspection is the only evidence for those. It also gives a second, independent view of everything testing already covers.

---

## 1. Review techniques used, and why

| Technique | What it is | Why it fits here | Y&P |
|---|---|---|---|
| **Checklist-based inspection** | A line-by-line read of both contracts against a fixed checklist (§2): the **SWC registry** of known smart-contract weaknesses, plus an **AMM-specific** list built from known exploit classes | A checklist turns an expert's knowledge of past exploits into a repeatable procedure, so nothing obvious is skipped | ch. 18 |
| **Automated static analysis** | `forge lint` (Foundry's built-in linter) and **Slither** (the industry Solidity analyser, about 90 detectors) | Tools apply hundreds of patterns consistently and quickly. Their false positives are triaged by hand (§4) | ch. 19 |
| **Executable confirmation** | Where possible, each finding is backed by a **test that demonstrates it** (column "Evidence") | Turns opinion ("this might be a problem") into a reproducible fact, and stops the finding from silently changing later | ch. 17 |
| **Documentation review** | Reading every comment against what the code does | Wrong comments mislead auditors, and auditors are the main defence before deployment | ch. 18 |

**How adequate is this review?** Its main weakness is that the reviewer is also the author, so the same blind spots that produced a bug may hide it. This is partly offset by:
1. a checklist drawn from *other people's* exploits
2. two independent tools
3. demonstrating findings with tests

Best practice before deploying real funds would be an **independent external audit**. That is listed as a gap in [results.md](results.md).

---

## 2. Checklist applied

✅ = no issue found · ⚠️ = finding (see §3) · n/a = does not apply

### 2a. General smart-contract weaknesses (SWC registry)
| SWC | Check | Result | Where / why |
|---|---|---|---|
| 107 | Reentrancy | ✅ / ⚠️ F-03 | Every state-changing function is `nonReentrant`; checks-effects-interactions (`_burn` before transfers, commitment deleted before calls). *Read-only* reentrancy is F-03 |
| 101 | Integer overflow/underflow | ✅ | Solidity 0.8 checked arithmetic; overflow reverts (tested: `test_getAmountOut_OverflowCeiling`) |
| 104 | Unchecked call return value | ✅ | Every token call goes through `SafeERC20` (tested with no-return and returns-false tokens) |
| 103 | Floating pragma | ✅ | `pragma solidity 0.8.39` pinned in both files |
| 116 | Block values as a proxy for time | ✅ | `block.timestamp` is only used for user deadlines. Validator drift of a few seconds is harmless (lint suppressed with a justification) |
| 114 | Transaction-order dependence (front-running) | ⚠️ F-12 | Mitigated by slippage limits, deadlines and the commit-reveal option; quantified in `test_Sandwich_*` |
| 100/108 | Default visibility | ✅ | All functions and state variables have explicit visibility |
| 113 | DoS with a failed call | ✅ | Payouts go only to the caller, in the caller's transaction. A failing token reverts only that user's call |
| 128 | DoS by block gas limit | ✅ | No unbounded loops |
| 115 | Authorisation through `tx.origin` | ✅ | Not used |
| 105/106 | Unprotected Ether withdrawal / `selfdestruct` | n/a | No Ether handling, no `selfdestruct` |
| — | Access control / privileged roles | ✅ | **None exist**: no owner or admin, nothing can be paused or upgraded. Trustless by design |
| 120 | Weak randomness | n/a | None used. The commit salt is chosen by the user off-chain |

### 2b. AMM-specific risks
| Check | Result | Where / why |
|---|---|---|
| Rounding always favours the pool | ✅ | All divisions round down on payouts and share minting (tested: `test_Removal_RoundsDownInPoolsFavour`, `testFuzz_quote_IsExactFloor`, the invariant on value per share) |
| First-depositor share-inflation attack | ✅ | `MINIMUM_LIQUIDITY` locked plus internal reserves (tested: `test_InflationAttack_AttackerLosesVictimKeepsFunds`) |
| Donation / balance manipulation | ✅ / ⚠️ F-02 | Prices and shares use stored reserves, not `balanceOf`. A donation is credited to the *next* caller (F-02, harmless to LPs) |
| Reserve/balance desync | ✅ | `_sync()` after every state change (invariant `invariant_ReservesMatchBalances`) |
| Constant-product invariant | ✅ | Formula plus an explicit k check (exhaustive / fuzzed / invariant; branch covered by `test_FeeOnTop_KCheckBlocksSwapThatWouldLowerK`) |
| Price-oracle manipulation | ⚠️ F-04 | No time-weighted average price (TWAP). Spot reserves can be moved within one transaction |
| Weird ERC-20 behaviour | ⚠️ F-07, F-08 | Fee-on-transfer handled; fee-on-top and rebasing tokens are not |
| Slippage and deadline on every user action | ✅ | `addLiquidity`, `removeLiquidity` and `swap` all take minimums and a deadline |
| Division by zero | ⚠️ F-01 | `quote()` with `reserveA == 0` |
| LP token correctness | ✅ | Standard OpenZeppelin ERC-20, so it is transferable and composable |
| Commit-reveal soundness | ✅ / ⚠️ F-05, F-06 | Per-sender storage, delete-before-call, salted hash (tested); minor items F-05, F-06 |

---

## 3. Findings log

**Severity:**
- **High:** funds at risk under normal use.
- **Medium:** funds at risk for integrators, or under realistic conditions.
- **Low:** an edge case or an unsupported configuration.
- **Info:** design notes, documentation, gas.

**Status:**
- *Open (documented)*: accepted and explained, not fixed.
- *Fixed on `fixes`*: corrected test-first on the `fixes` branch. `main` keeps the submitted code.

| ID | Sev. | Location | Finding | Evidence (test) | Recommendation | Status |
|---|---|---|---|---|---|---|
| F-01 | Low | `AMM.quote` [L229–232](../../src/AMM.sol#L229-L232) | `quote(a, 0, b)` fails with a raw **division-by-zero panic (0x12)** instead of a descriptive error. It is unreachable through `addLiquidity` (reserves are non-zero once supply > 0), but `quote` is `public`, so integrators get an unhelpful error | `test_quote_ZeroReserveA_PanicsWithDivisionByZero` | Add `if (reserveA == 0) revert InsufficientLiquidity();`, consistent with `getAmountOut` | **Fixed on `fixes`, test-first**: red `457c7cf` (failing test, output in `evidence/tdd-F01-red.txt`) → green `963bb38` (`evidence/tdd-F01-green.txt`) |
| F-02 | Info | `swap` [L196](../../src/AMM.sol#L196), `addLiquidity` [L123–124](../../src/AMM.sol#L123-L124) | Because the pool credits `balance − reserve`, tokens sent directly to the pool are **credited to the next caller**. It harms only the sender (LPs still gain; SR2 holds), but a user who transfers first and calls `swap` in a separate transaction can be front-run for those tokens | `test_Swap_DonationIsCreditedToNextSwapper` | Document it: never send tokens to the pool directly | Open (documented) |
| F-03 | Medium (integrators) | `reserve0`/`reserve1` getters | **Read-only reentrancy:** during a token callback, an external contract reading `reserve0` sees the **old** value (1000) while the real balance is already 1010. The AMM itself is safe (its functions are guarded), but a protocol using these reserves as a price at that moment would be fooled. This is the class behind the 2022–23 Curve read-only-reentrancy exploits | `test_ReadOnlyReentrancy_ReservesAreStaleDuringCallback` | Add a `getReserves()` view protected by OpenZeppelin's `nonReentrantView` and make the raw variables internal (an interface change, so it is not applied to the frozen code). Integrators must not read reserves mid-callback | Open (documented) |
| F-04 | Medium (integrators) | Design | **No price oracle.** The spot price `reserve1/reserve0` can be moved by one large (or flash-loaned) swap and moved back in the same transaction. Any protocol using it as a price feed can be manipulated | `test_Sandwich_UnprotectedVictimIsExploited` (price moved by one trade) | Add a TWAP oracle (cumulative prices, as in Uniswap V2), already planned as an extension | Open (documented) |
| F-05 | Info | `CommitRevealSwap.commit` [L65–68](../../src/CommitRevealSwap.sol#L65-L68) | Re-committing the same hash **overwrites the block number** and restarts the delay. Only the sender can do this to themselves (storage is per sender), so it is harmless | `test_Recommit_RestartsTheDelay` | Optionally revert if the commitment already exists | Open (documented) |
| F-06 | Info | `CommitRevealSwap` | Commitments **never expire and cannot be cancelled**. An unrevealed commitment stays in storage forever (the committed deadline still stops a late execution) | — (by inspection) | Optional `cancel(bytes32)`, which also refunds some storage gas | Open (documented) |
| F-07 | Low | `removeLiquidity` [L148–168](../../src/AMM.sol#L148-L168) | With a **fee-on-top token** (the sender pays an extra fee), each withdrawal makes the *pool* pay the extra fee, so the **remaining LPs lose value** (SR2 broken for this token type). Swaps that output this token are blocked by the k check, so that direction is unusable. Found by chasing the last **coverage** gap | `test_FeeOnTop_WithdrawalLeaksValueFromRemainingLPs`, `test_FeeOnTop_KCheckBlocksSwapThatWouldLowerK` | Document as unsupported, or add a post-withdrawal check that the remaining value per share did not fall | Open (documented) |
| F-08 | Low | `addLiquidity`/`swap` `balance − reserve` | After a **negative rebase** the pool holds less than its recorded reserve, so the **next user to send that token silently pays the deficit**: they are credited `input − deficit`. If their input is smaller than the deficit, `balance − reserve` underflows and the call reverts. Positive rebases are credited to the next caller (as F-02). *The first test written for this expected every swap to revert. It failed and revealed this subtler behaviour* | `test_NegativeRebase_NextTraderPaysTheDeficit` | Document as unsupported (Uniswap V2 adds `sync()`/`skim()` for this) | Open (documented) |
| F-09 | Info | `AMM.sol` formatting | The submitted `AMM.sol` fails `forge fmt --check` (comment edits after formatting). Found by the CI quality gate | CI `quality` job | Run `forge fmt` | **Fixed on `fixes`** (`696de7c`) |
| F-10 | Info | `AMM.sol` comments | Documentation errors: (a) L50 says events **and errors** are logs "written on-chain". Errors are revert data, not logs, and are not stored. (b) L13 grammar ("this contract is itself provides"). (c) L50 typo "wrriten". (d) L177 leftover placeholder "[Report §4]". (e) `CommitRevealSwap` L31 "deployed a passed" | — (by inspection) | Correct the comments; (a) is the important one because it is technically wrong | **Fixed on `fixes`** (`62c82c3`) |
| F-11 | Info | `CommitRevealSwap.reveal` | The AMM's `Swap` event names the **wrapper** as trader for commit-reveal trades. Indexers must join it with the wrapper's `Revealed` event to find the real user | `test_CommitAndReveal_EmitEvents` | Document for indexers | Open (documented) |
| F-12 | Medium (design) | Commit-reveal MEV limitation | The reveal transaction is public, so it can still be sandwiched. The loss is capped by the committed `amountOutMin`. Measured: with a 1% limit, the best sandwich earns about 0.07 tokens versus 1.19 unprotected | `test_Sandwich_ProfitIsCappedBySlippageTolerance` | Private submission or batch auctions (documented in the contract) | Open (documented) |
| F-13 | Info (gas) | `reserve0`, `reserve1` | The reserves use **two storage slots**. Packing them as two `uint112` in one slot (as Uniswap V2 does) would save a cold `SLOAD` (2,100 gas) and part of an `SSTORE` on every operation | Gas probe baseline ([evidence/gas-stats.md](evidence/gas-stats.md)) | A planned gas optimisation | Open (documented) |

---

## 4. Automated static analysis: triage of every tool finding

Raw outputs: [`evidence/slither.txt`](evidence/slither.txt), [`evidence/forge-lint-src.txt`](evidence/forge-lint-src.txt), [`evidence/forge-lint-test.txt`](evidence/forge-lint-test.txt).

Tool findings are **not** treated as bugs automatically. Each one is checked by hand and classified as a true positive (it goes into §3) or a false positive (with the reason). A tool's value lies in pointing the reviewer at code worth a second look.

### Slither 0.11.6 (102 detectors): 6 results, all `incorrect-equality` (medium impact), all false positives

| # | Location | Flagged | Triage |
|---|---|---|---|
| S1, S2 | [AMM.sol:106](../../src/AMM.sol#L106), [:127](../../src/AMM.sol#L127) | `supply == 0` | **False positive.** The detector warns that strict equality on a value an attacker can push away from the expected number (usually an Ether or token *balance*) can be bypassed or turned into a denial of service. `totalSupply()` cannot be changed from outside: it only moves through `_mint`/`_burn` in this contract. After the first deposit it can never return to 0, because 1000 shares are locked at `DEAD` (tested: `invariant_PoolNeverEmpties`) |
| S3 | [AMM.sol:138](../../src/AMM.sol#L138) | `liquidity == 0` | **False positive.** A computed share amount. Checking "would mint nothing" is exactly the intent. A donation can only *increase* `liquidity` |
| S4 | [AMM.sol:221](../../src/AMM.sol#L221) | `amountIn == 0` | **False positive.** A pure function's input validation |
| S5 | [AMM.sol:158](../../src/AMM.sol#L158) | `amount0 == 0 \|\| amount1 == 0` | **False positive.** Computed from *stored reserves*, not balances, so a donation cannot affect it until the next sync, and then it can only increase it |
| S6 | [AMM.sol:200](../../src/AMM.sol#L200) | `amountOut == 0` | **False positive.** Guards "trader would receive nothing". Donations only increase `received`, and therefore `amountOut` |

The `--fail-high` CI gate passes (no high-impact results). Slither raised **no** reentrancy, unchecked-transfer, arbitrary-send or timestamp findings, which independently agrees with the manual checklist (§2a).

### `forge lint` on `src/`: 0 unsuppressed findings
Two warnings are suppressed **inline, each with a written justification** next to the suppression:

| Lint | Location | Why it is acceptable |
|---|---|---|
| `block-timestamp` | [AMM.sol:69–70](../../src/AMM.sol#L69-L70) | Only used for user-chosen deadlines. Validators can shift the timestamp by seconds, which is harmless for a deadline (SWC-116) |
| `reentrancy-events` | [CommitRevealSwap.sol:103–104](../../src/CommitRevealSwap.sol#L103-L104) | The event must come after the swap because it reports `amountOut`. `nonReentrant` prevents any reordering |

### `forge lint` on `test/`: 11 × `environment-read-across-mutation`, not applicable
They warn that `block.number`/`block.timestamp`, read after `vm.roll`/`vm.revertToState`, *may* be cached by the compiler and so be stale. That caching only happens with the `via-ir` pipeline, which this project does not use, and the tests that depend on rolling blocks pass (e.g. `test_Reveal_ManyBlocksLaterStillWorks`). **If `via_ir` were ever enabled, these tests would need to read the values through `vm.getBlockNumber()`/`vm.getBlockTimestamp()` instead.** This is recorded so the assumption isn't lost.

---

## 5. What the review found that testing did not, and the reverse

| Found by review only | Found by testing only |
|---|---|
| F-04 (no price oracle: a design issue, nothing to "fail") | F-07 (fee-on-top leak, from chasing the last coverage gap) |
| F-06 (commitments never expire) | F-08 (who pays a rebase deficit: the first test's expectation was wrong) |
| F-10 (an incorrect comment about errors being logs) | Bugs in the test scaffolding itself (the 7 failures of the first integration run) |
| F-12's *real-world* MEV argument | F-03 confirmed in practice: the spy contract *observed* stale reserves |

This is the main argument for using both: neither method alone would have found every item.
