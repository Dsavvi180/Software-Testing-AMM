# Requirements for the AMM (test basis)

This is the **test basis**, the list of requirements the testing must give evidence for (LO1). Requirements are grouped by type and labelled with the level they apply at. Each one says **why it matters**, **how it is tested**, and **why that approach fits or falls short**. The techniques themselves are explained in [test-approaches.md](test-approaches.md). The mapping from requirement to test is in the traceability matrix in [test-plan.md](test-plan.md).

**System under test:**
- [`src/AMM.sol`](../../src/AMM.sol): constant-product pool and LP token
- [`src/CommitRevealSwap.sol`](../../src/CommitRevealSwap.sol): optional commit-reveal swaps

---

## 1. Stakeholders and what they need

| Stakeholder | What they care about | Requirements |
|---|---|---|
| **Liquidity providers (LPs)** | Their deposit is never lost or diluted, they earn the fees, and they can always withdraw | FR2–FR4, SR1–SR3, LIV1, SEC2 |
| **Traders** | Correct prices, protection from bad execution and front-running, and low gas | FR1, FR5, SEC3, MQ1 |
| **The start-up (protocol operator)** | No exploit, which would be catastrophic and irreversible; the code deploys; it can be maintained | SEC1–SEC4, MQ2, QR1 |
| **Integrators** (wallets, routers, indexers) | Predictable errors, accurate events, and safe behaviour with any ERC-20 | ROB1, FR6, SEC4 |
| **Auditors and future developers** | Readable, documented code that passes linting | QR1 |

---

## 2. Summary

| ID | Type | Level | Requirement (short form) |
|---|---|---|---|
| FR1 | Functional: correctness | Unit | Swap output follows the constant-product formula with a 0.3% fee |
| FR2 | Functional: correctness | Unit / Integration | The first deposit mints `sqrt(a·b) − 1000` LP tokens and locks 1000 |
| FR3 | Functional: correctness | Integration | Later deposits take tokens only in the current ratio and mint proportional shares |
| FR4 | Functional: correctness | Integration | Withdrawal pays a pro-rata share of the reserves, including accrued fees |
| FR5 | Functional: correctness | Integration | Commit-reveal: a reveal succeeds only with matching details, from the committer, at least 1 block later, once |
| FR6 | Functional: observability | Unit | Every state change emits an event carrying the *actual* amounts |
| SR1 | Safety | System | k = reserve0·reserve1 never decreases on a swap; recorded reserves always equal real balances |
| SR2 | Safety: economic | System | The value of one LP share never decreases, whatever other users do |
| SR3 | Safety | System | After initialisation, LP supply ≥ 1000 and both reserves > 0 (the pool can never be emptied) |
| LIV1 | Liveness | System | An LP can always withdraw their share; funds can never be locked |
| SEC1 | Security | Integration | Reentrancy through token callbacks is impossible (AMM and wrapper) |
| SEC2 | Security | System | Donations and the first-depositor inflation attack cannot steal from a later depositor |
| SEC3 | Security | System | Slippage and deadline limits cap what a sandwich attacker can extract |
| SEC4 | Security / robustness | Integration | Non-standard ERC-20s are handled safely |
| SEC5 | Security: access | Integration | Nobody can use, overwrite or replay another trader's commitment |
| ROB1 | Robustness | Unit | Invalid, zero, tiny and huge inputs revert cleanly with the correct error; arithmetic never wraps |
| MQ1 | Measurable: gas | System | Gas per operation stays within budget (table below) |
| MQ2 | Measurable: size | System | Each contract's runtime bytecode is under the 24,576-byte EIP-170 limit |
| MQ3 | Measurable: precision | Unit | Pricing has zero rounding error against the exact result, and every rounding favours the pool |
| QR1 | Qualitative: maintainability | Code | Public functions have NatSpec, and the code passes `forge lint` and `forge fmt` |

**Levels:**
- **Unit:** one function on a fresh pool with well-behaved mock tokens.
- **Integration:** the AMM interacting with token contracts, OpenZeppelin libraries, or `CommitRevealSwap`.
- **System:** whole multi-user scenarios, or properties over *any* sequence of operations.

---

## 3. Functional requirements

### FR1: Swap pricing follows the constant-product formula
- **Statement:** for input Δx, reserves (x, y) and fee factor γ = 997/1000, `getAmountOut` returns exactly `floor(y·γΔx / (x + γΔx))`. `swap` pays out that amount.
- **Why it matters:** this formula *is* the AMM. If it overpays by even 1 wei per trade, an attacker can repeat the trade to drain the pool. If it underpays, traders are cheated and the product is uncompetitive.
- **Level:** unit (pure function), plus integration (does `swap` actually *pay out* what the formula says?).
- **Approach:**
  - example-based tests with hand-computed values
  - boundary-value analysis on Δx (0, 1, normal, overflow)
  - a fuzz test checking the output is exactly the rounded-down value of the formula
  - a bounded exhaustive check of every input combination up to 32
- **Why this approach:** examples give readable evidence, the fuzz test checks the exact result on every sampled input, and the exhaustive check covers small inputs, where rounding matters most, completely.
- **Limits:** fuzzing samples the input space rather than covering it. The exhaustive check is complete only on small inputs, so large inputs are only sampled.

### FR2: First deposit
- **Statement:**
  - When LP supply is 0, `addLiquidity` takes the offered amounts (a, b), mints `sqrt(a·b) − 1000` LP tokens to the depositor, and mints 1000 to the dead address.
  - It reverts with `InsufficientLiquidity` if `sqrt(a·b) ≤ 1000`.
- **Why it matters:** the first deposit sets the starting price and share scale. The 1000 locked tokens are the defence against the inflation attack (SEC2). Getting the threshold wrong either blocks small pools or removes the defence.
- **Level:** unit / integration.
- **Approach:** boundary-value analysis on the threshold: √ = 1000 must revert, √ = 1001 must mint exactly 1 LP token. Plus a typical example.
- **Why:** the comparison `root <= MINIMUM_LIQUIDITY` is a classic place for an off-by-one error, and only exact boundary tests catch that.

### FR3: Later deposits are proportional
- **Statement:**
  - When supply > 0, the deposit is cut down to the current ratio. If `quote(amount0Desired)` ≤ `amount1Desired`, it takes (amount0Desired, quote); otherwise (quote(amount1Desired), amount1Desired).
  - Only the amounts actually used are pulled from the user.
  - It mints `min(a0·S/r0, a1·S/r1)`.
  - It reverts with `SlippageExceeded` if either used amount is below its minimum.
- **Why it matters:** a disproportionate deposit would move the price, letting someone shift value onto themselves, or would charge the LP more than their share is worth.
- **Level:** integration (needs real token transfers).
- **Approach:** category-partition over three cases (exact ratio, excess token0, excess token1), plus slippage boundaries (exactly the minimum, and the minimum + 1).
- **Why:** the two branches of the `if` are distinct behaviours, so both must be exercised.

### FR4: Withdrawal is pro-rata and includes fees
- **Statement:** `removeLiquidity(L)` burns L LP tokens and pays out `floor(L·r0/S)` and `floor(L·r1/S)`.
- **Why it matters:** this is how LPs get their money and their fee income back. Paying too much drains other LPs; paying too little loses LPs' funds.
- **Level:** integration + system (fees only exist after trading).
- **Approach:** an example test, plus a system scenario: LPs deposit, many swaps happen, LPs withdraw, and they must receive more value than they deposited.
- **Why:** fee accrual is an emergent effect of swaps plus withdrawal, so only a multi-step scenario shows it.

### FR5: Commit-reveal behaves as specified
- **Statement:** `reveal` succeeds only if all of these hold:
  1. the hash of the given details matches a commitment stored *for `msg.sender`*
  2. at least `MIN_DELAY` (1) block has passed
  3. that commitment has not been used before

  It then executes the swap with the committed parameters.
- **Why it matters:** if any condition fails to hold, the protection is fake. A same-block reveal hides nothing, a replay re-executes a trade, and a reveal by someone else spends another trader's intent.
- **Level:** integration (wrapper ↔ AMM).
- **Approach:** a positive end-to-end test, plus a negative test for each condition: wrong details, wrong sender, same block, second reveal. Plus boundary-value analysis on the delay (same block versus the next block).
- **Limits:** it cannot test the *real* MEV benefit, because there is no mempool locally. See [review.md](review.md).

### FR6: Events are accurate
- **Statement:**
  - `LiquidityAdded` and `Swap` report the amounts *actually received*. For fee-on-transfer tokens that is less than the amount requested.
  - `LiquidityRemoved` and `Revealed` report the amounts actually sent.
- **Why it matters:** indexers, block explorers and front-ends rely entirely on events. Wrong amounts mislead users and accounting systems.
- **Level:** unit / integration.
- **Approach:** `vm.expectEmit` checks of exact event arguments, including the fee-on-transfer case.

---

## 4. Safety and liveness requirements (things that must never or always happen)

### SR1: The product k never decreases, and reserves equal balances
- **Statement:**
  - After every successful swap, `reserve0·reserve1 ≥` its value before the swap.
  - After every successful state-changing call, `reserve0 == token0.balanceOf(pool)` and `reserve1 == token1.balanceOf(pool)`.
- **Why it matters:** a falling k means value has left the pool for free, which is the signature of most AMM exploits. Reserves drifting from balances would make prices and shares wrong.
- **Level:** system. It must hold after *any* sequence of calls.
- **Approach:** a fuzz test (single swap), plus a **stateful invariant** (random sequences of adds, removes, swaps and donations by several actors).
- **Why:** an example can only show k rising once. The invariant checks it across thousands of random histories.

### SR2: The value of an LP share never decreases
- **Statement:** the quantity `k / S²` (with k = r0·r1 and S = LP supply) never decreases across any operation by anyone. It is proportional to the squared value of one LP token.
- **Why it matters:** this is the strongest economic guarantee an LP can have. No other user's deposit, withdrawal, trade or donation can make their share worth less. If it failed, an attacker could slowly extract value from LPs, for example through rounding.
- **Why it should hold** (informal argument, checked by the invariant):
  - **Swaps** raise k and leave S unchanged.
  - **Deposits** mint `L ≤ a0·S/r0` and `L ≤ a1·S/r1`, so `(S+L)/S` is at most the growth factor of each reserve, and therefore `(S+L)² / S² ≤ k'/k`.
  - **Withdrawals** pay `floor(L·r/S) ≤ L·r/S`, so each reserve shrinks by *at most* the fraction of supply burned.
  - **Donations** raise the reserves (at the next sync) without changing S.
- **Level:** system.
- **Approach:** a stateful invariant using a ghost variable that records the last value of `mulDiv(r0·r1, 1e18, S²)`.
- **Limits:** the invariant tests sampled sequences and does not prove the property.

### SR3: The pool can never be emptied
- **Statement:** once initialised, `totalSupply ≥ 1000`, `balanceOf(DEAD) == 1000`, and both reserves are > 0.
- **Why it matters:** an empty pool resets the share price, and that is exactly the state the inflation attack needs. A zero reserve also makes `getAmountOut` revert permanently, so the pool would be dead.
- **Level:** system.
- **Approach:** a stateful invariant.

### LIV1: LPs can always withdraw (no lock-in)
- **Statement:** in every reachable state, an LP holding shares can call `removeLiquidity` on their whole balance and receive their pro-rata amounts. The only exception is a share so small it rounds to zero.
- **Why it matters:** this is a *liveness* property. A contract that keeps funds but can never release them is as bad as one that loses them.
- **Level:** system.
- **Approach:** a stateful invariant that *tries* a full withdrawal for every actor inside a state snapshot, then rolls back, so the campaign continues.
- **Why:** liveness can't be shown with one example; it must hold in every state the fuzzer reaches.

---

## 5. Security requirements

### SEC1: Reentrancy is impossible
- **Statement:** if a token calls back into `AMM` or `CommitRevealSwap` during a transfer, the nested call reverts (`ReentrancyGuardReentrantCall`), so no state can be changed in the middle of an operation.
- **Why it matters:** reentrancy is the most famous smart-contract exploit, The DAO (2016). Uniswap V1's imBTC pool was drained in 2020 through an ERC-777 token's transfer callback. An AMM *must* call untrusted token code, so it must assume that code will try to re-enter.
- **Level:** integration (AMM ↔ hostile token).
- **Approach:** scaffolding: a `ReentrantToken` whose `transferFrom` calls back into the pool (`swap`, `addLiquidity`, `removeLiquidity`) or the wrapper (`reveal`). The test asserts the outer call reverts.
- **Limits:** *read-only* reentrancy (an external contract reading stale `reserve0` during the callback) cannot cause a revert inside the AMM, so it is covered by review instead. See [review.md](review.md).

### SEC2: Donation and inflation attacks fail
- **Statement:** an attacker who creates a tiny pool and then sends tokens directly to the contract cannot make a later depositor's shares round to zero or otherwise take their funds. The depositor can withdraw at least what they deposited.
- **Why it matters:** the first-depositor (share-inflation) attack has been used against real vaults and lending markets. The victim deposits and receives 0 shares, and the attacker takes everything.
- **Level:** system (an attack scenario with two actors).
- **Approach:** a scripted attack: tiny deposit, large donation, victim deposit, victim withdrawal. Assert the victim loses nothing.
- **Why:** this is a concrete exploit recipe, so the strongest evidence is to *run the exploit* and show it fails.

### SEC3: Slippage and deadline protection
- **Statement:**
  - Any call where `block.timestamp > deadline` reverts with `Expired`.
  - Any swap or liquidity call whose result is worse than the caller's minimum reverts with `SlippageExceeded`.
- **Why it matters:** sandwich attacks are the most common form of MEV on AMMs. A bot moves the price just before a victim's trade and reverses it just after. The victim's minimum output is the only on-chain cap on that loss.
- **Level:** system (attacker, victim and pool).
- **Approach:**
  - **Simulation:** an attacker front-runs the victim, and the victim's `amountOutMin` makes their trade revert.
  - **Measurement:** the attacker's maximum profit when the victim sets no minimum versus a 1% minimum.
  - **Boundary-value analysis:** `deadline == now` (allowed) versus `now − 1` (expired).
- **Limits:** local tests can't reproduce real block-builder ordering. Instead, the sandwich is reproduced by placing the attacker's transactions around the victim's by hand.

### SEC4: Non-standard ERC-20 tokens are handled safely
- **Statement:**
  - Tokens that return no value from `transfer` (like USDT) work normally.
  - Tokens that return `false` cause a revert, never a silent "success".
  - Fee-on-transfer tokens are credited only for the amount *received*, so reserves still equal balances.
  - In `CommitRevealSwap`, fee-on-transfer tokens revert safely, a documented limitation.
- **Why it matters:** the ERC-20 standard is loosely followed in practice. Balancer pools were drained in 2020 through a deflationary (fee-on-transfer) token, and USDT's missing return value breaks naive callers.
- **Level:** integration.
- **Approach:** scaffolding: `NoReturnToken`, `ReturnsFalseToken` and `FeeOnTransferToken` mocks.

### SEC5: Commitments are private to their owner
- **Statement:** a commitment can only be revealed by the address that made it, and only once. Another address submitting the same details (copied from the mempool) reverts with `UnknownCommitment`.
- **Why it matters:** otherwise an attacker could front-run a reveal and execute the victim's trade on the attacker's own terms, or replay it.
- **Level:** integration.
- **Approach:** negative tests with a second actor, plus a replay test.

---

## 6. Robustness requirement

### ROB1: Bad inputs fail cleanly
- **Statement:** each of these reverts with the stated error. None may wrap around or succeed silently.

  | Input | Expected result |
  |---|---|
  | Zero amounts | `InsufficientAmount` |
  | A token not in the pair | `InvalidToken` |
  | Zero or identical tokens in the constructor | `ZeroAddress` / `IdenticalTokens` |
  | A trade so small the output rounds to 0 | `InsufficientAmount` |
  | Removing more LP tokens than you hold | OpenZeppelin `ERC20InsufficientBalance` |
  | Inputs whose arithmetic would exceed 2²⁵⁶ | Panic 0x11 (checked arithmetic), never a wrong result |
- **Why it matters:**
  - Integrators rely on specific errors to explain failures to users.
  - A swap that "succeeds" with 0 output takes the user's tokens for nothing.
  - Arithmetic that wraps around would be catastrophic.
- **Level:** unit.
- **Approach:** category-partition and boundary-value analysis over every input of every public function.

---

## 7. Measurable quality attributes

### MQ1: Gas budgets
Budgets are the measured baseline (at commit `amm-submission`) plus regression headroom. Gas is a direct cost to every user, so an unnoticed rise is a real regression.

| Operation | Baseline (median) | Budget |
|---|---|---|
| `swap` | 83,322 | ≤ 90,000 |
| `removeLiquidity` | 90,074 | ≤ 100,000 |
| `addLiquidity` (first deposit) | 226,942 | ≤ 250,000 |
| `addLiquidity` (later deposit) | measured by the gas probe | ≤ 150,000 |
| `commit` | 45,878 | ≤ 50,000 |
| `reveal` (successful) | 201,061 | ≤ 220,000 |

- **Approach:**
  - `forge snapshot` with `--check --tolerance` in CI (regression gate)
  - a fuzzed **gas probe** that measures each operation across random input sizes
  - statistics in [`scripts/gas_stats.py`](../../scripts/gas_stats.py): mean, standard deviation, median, p95, max
- **Why statistics:** gas depends on the input and on storage state (cold versus warm, first deposit versus later), so a single number could hide an expensive worst case.

### MQ2: Contract size
- **Statement:** runtime bytecode is under 24,576 bytes (EIP-170). Baseline: AMM 9,796 bytes, CommitRevealSwap 3,782 bytes.
- **Why it matters:** above the limit, the contract **cannot be deployed at all**.
- **Approach:** `forge build --sizes`, gated in CI.

### MQ3: Precision and rounding direction
- **Statement:**
  - `getAmountOut` has *zero* rounding error compared with the exact `floor` of the rational formula.
  - Where the exact result needs more than 256-bit intermediates, it reverts rather than returning a wrong value.
  - Every rounding (outputs, minted shares, withdrawn amounts) rounds **down**, in the pool's favour.
- **Why it matters:** rounding errors that favour the user can be repeated thousands of times to drain a pool. Precision bugs have caused real AMM losses.
- **Approach:**
  - a fuzz test checking every output is exactly the rounded-down value (zero rounding error)
  - measuring the overflow ceiling, meaning the largest trade the pool can price for given reserves
  - a bounded exhaustive check of every input combination up to 32

---

## 8. Qualitative requirement

### QR1: Maintainability and documentation
- **Statement:**
  - Every public or external function has NatSpec.
  - The code passes `forge lint` with no unexplained warnings, and `forge fmt --check`.
  - Design decisions are explained in comments that point to the report.
- **Why it matters:** smart contracts are audited before deployment and cannot be patched afterwards. Readability directly affects how likely an auditor is to spot a bug.
- **Approach:** manual inspection against a checklist ([review.md](review.md)), plus `forge lint` and `forge fmt` in CI.
- **Limits:** "readable" is partly subjective, so this rests on review rather than a pass/fail test.

---

## 9. What cannot be fully tested, and why

| Gap | Reason | Mitigation |
|---|---|---|
| Real MEV and transaction ordering | There is no public mempool or block builder in a local EVM | Sandwich simulation (SEC3); argued in review |
| Behaviour with every real-world token | The mocks only model known weird behaviours | Mainnet-fork tests (future work) |
| "Correct for all inputs" | Fuzzing samples; the exhaustive check is complete only on small inputs; no formal proof | Large fuzz campaigns plus the rule-of-three bound; bounded exhaustive check of small inputs |
| Read-only reentrancy by integrators | It harms *other* contracts, not the AMM | Manual review finding |
