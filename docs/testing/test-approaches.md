# Testing approaches used on the AMM, and why

This document explains every **testing level** and **testing technique** used on the AMM. For each one it says what the technique is, how it is done here with Foundry, what kind of bug it catches, where it falls short, and why it suits this software.

The system under test (SUT) is:
- [`src/AMM.sol`](../../src/AMM.sol): a constant-product (x·y = k) pool for one ERC-20 pair, which is also the ERC-20 LP token.
- [`src/CommitRevealSwap.sol`](../../src/CommitRevealSwap.sol): an optional two-step commit-reveal layer for swaps.

The other documents build on this one:
- [requirements.md](requirements.md) lists *what* we test (LO1).
- [test-plan.md](test-plan.md) says *when and with what* (LO2).
- [results.md](results.md) reports *how well* (LO3/LO4).
- [review.md](review.md) and [ci.md](ci.md) cover review and automation (LO5).

"Y&P" refers to the course text, Pezzè & Young, *Software Testing and Analysis*.

---

## Why smart contracts need unusually strong testing

A few properties of smart contracts drive every decision below:

1. **Deployed code is immutable.** A bug cannot be patched after deployment. It must be caught before.
2. **Bugs lose money directly.** An AMM holds other people's tokens. A rounding error or a missing check is an *exploit*, not an inconvenience, and anyone in the world can trigger it.
3. **The environment is adversarial.** Users are assumed to be malicious. They choose arbitrary inputs, call functions in arbitrary orders, deploy hostile token contracts, and reorder transactions (MEV). Tests therefore have to cover hostile behaviour, not just normal use.
4. **Execution is deterministic and cheap to simulate.** The EVM always gives the same result for the same inputs and state, and Foundry runs thousands of transactions per second locally. That makes heavy automated techniques practical: fuzzing, invariant campaigns, exhaustive checks and mutation testing.
5. **Behaviour is defined by maths.** The core logic is a small set of formulas: the constant product, fees, and share issuance. These lend themselves to **properties** ("k never decreases") rather than only examples ("10 in gives 9.87 out").

Points 2 and 3 are why security and safety requirements get top priority. Points 4 and 5 are why property-based techniques go so far beyond hand-written examples.

---

## Part A: Testing levels

The levels follow the V-model (Y&P ch. 4, 20–22). Each level checks a different layer of design against a different source of requirements.

### A1. Unit testing
- **What it is:** testing the smallest piece on its own, here a single function: `getAmountOut`, `quote`, the constructor checks, or a single call to `addLiquidity`/`swap` on a fresh pool.
- **How:** Foundry `test_*` functions in [`test/unit/`](../../test/unit/). Simple mock tokens stand in for real ERC-20s, so the only thing under test is the AMM's own logic.
- **What it catches:**
  - wrong formulas
  - wrong rounding
  - missing input checks
  - wrong error types
  - off-by-one boundaries, such as `>` vs `>=` on the deadline
- **Limits:** it cannot show the parts work *together*, or that a long sequence of operations stays safe.
- **Why here:** `getAmountOut` and `quote` are pure maths. Each can be checked exactly and in isolation, and every other feature depends on them, so an error there affects everything.

### A2. Integration testing
- **What it is:** testing that components work correctly *together* (Y&P ch. 21). This project has three integration boundaries:
  1. the AMM ↔ the ERC-20 token contracts it calls
  2. `CommitRevealSwap` ↔ the AMM
  3. the AMM ↔ OpenZeppelin's `ERC20`, `SafeERC20` and `ReentrancyGuard`
- **How:** [`test/integration/`](../../test/integration/) runs the AMM and the wrapper against **deliberately unusual token implementations**: fee-on-transfer, no return value, returns `false`, and reentrant. These are the token behaviours that have caused real AMM exploits.
- **What it catches:** wrong assumptions about the other side of an interface. Examples:
  - the AMM assuming it received exactly `amountIn` when a fee-on-transfer token delivered less
  - a malicious token re-entering the AMM in the middle of a function
- **Limits:** mocks only *model* real tokens. A real token could behave in a way no mock imitates (see [results.md](results.md), gaps).
- **Why here:** an AMM's main risk sits at its boundary with **untrusted external token contracts**. The pool hands control to code it did not write every time it calls `transfer`. Unit tests with well-behaved mocks can never expose those risks.

### A3. System testing
- **What it is:** testing the complete system against its user-level requirements, in realistic end-to-end scenarios (Y&P ch. 22).
- **How:** [`test/system/`](../../test/system/) scripts whole stories with several actors. For example:
  - LPs deposit, traders trade, and the LPs withdraw *with fees earned*
  - an attacker sandwiches a victim's trade
  - a trader uses commit-reveal from start to finish
- **What it catches:** failures that only appear when everything runs together. Examples: fees not actually reaching LPs, or slippage protection not actually limiting an attacker's profit.
- **Limits:** each scenario is one hand-picked path, and there are infinitely many possible sequences. Invariant testing (B5) covers that gap.
- **Why here:** the stakeholders care about outcomes, not functions. "As an LP, do I end up with more than I put in?" and "As a trader, can a bot steal more than my slippage limit?" are system-level questions.

---

## Part B: Testing techniques

### B1. Example-based (specification-based) testing
- **What it is:** a hand-chosen input with a hand-computed expected output, for example "pool 1000/1000, sell 10 → receive exactly 9.871580343970612988 B".
- **Catches:** formula and logic errors on known cases. It is also the easiest kind of test to *explain*.
- **Limits:** it only checks the points someone thought of.
- **Why here:** it gives readable, auditable evidence that the core formulas match the specification, and it acts as the *oracle* that everything else is checked against.

### B2. Equivalence partitioning and category-partition (Y&P ch. 10–11)
- **What it is:** split each input into **classes the program should treat the same way**, then test at least one value from each class. Category-partition does this systematically: list the categories of each parameter, list choices for each category, then combine them.
- **How:** for `swap(tokenIn, amountIn, amountOutMin, deadline)` the categories are:

  | Parameter | Choices |
  |---|---|
  | `tokenIn` | token0, token1, a foreign token, `address(0)` |
  | `amountIn` | 0, tiny (output rounds to 0), normal, huge (causes overflow) |
  | `amountOutMin` | 0, equal to the output, output + 1 |
  | `deadline` | in the past, now, in the future |

  Each choice is either a *valid* class (the call succeeds) or an *error* class (the call reverts with one specific error). The unit tests cover every class.
- **Catches:** missing input validation, and wrong handling of a whole class, such as swaps in the token1 → token0 direction.
- **Limits:** it assumes the partition is correct. If the program unexpectedly treats two values in one class differently, the testing misses it. Fuzzing (B4) compensates.
- **Why here:** every external function takes user-controlled numbers and addresses. Category-partition makes sure *each category of misuse* is tried.

### B3. Boundary value analysis (Y&P ch. 10)
- **What it is:** bugs cluster at the edges of partitions (`<` vs `<=`, off-by-one), so test **at, just below and just above** every boundary.
- **Boundaries in this code:**

  | Boundary | Values tested |
  |---|---|
  | First deposit | `sqrt(a·b)` = 1000 (reverts), 1001 (mints 1 LP) |
  | Deadline | `deadline == block.timestamp` (allowed), `block.timestamp − 1` (expired) |
  | Slippage | `amountOutMin == amountOut` (allowed), `amountOut + 1` (reverts) |
  | `removeLiquidity` amount | whole balance (allowed), balance + 1 (reverts) |
  | Commit-reveal | same block (too early), next block (allowed) |
- **Catches:** exactly the comparison-operator mistakes that are easy to make and hard to see in review.
- **Why here:** every protective check in the AMM is a comparison. One wrong operator, for example `>=` instead of `>` on the deadline, either blocks honest users or lets attackers through.

### B4. Property-based fuzz testing
- **What it is:** instead of one example, state a **property that must hold for all inputs**. Foundry then generates hundreds or thousands of random inputs, biased towards edge values (0, 1, max, values seen in the code), and checks the property on each. Any failing input is shrunk to a minimal counterexample.
- **How:** `testFuzz_*` functions that take parameters. `bound()` keeps inputs in a meaningful range without discarding runs.
- **Example properties:**
  - for any trade, k does not decrease
  - output < reserve
  - output never decreases as input grows
- **Catches:** edge cases no one thought of: overflow points, rounding to zero, unusual ratios.
- **Limits:** random sampling gives **statistical**, not absolute, confidence. N runs without failure bound the failure rate only for the input distribution actually sampled; see the "rule of three" in [results.md](results.md).
- **Why here:** AMM maths is defined over a huge input space (up to 2²⁵⁶). Examples alone cannot reach rounding and overflow edges, and fuzzing finds them cheaply.

### B5. Stateful invariant testing
*Likely beyond the taught material.*
- **What it is:** fuzzing over **sequences of calls**. Foundry calls random functions on a *handler* contract, with random arguments and several actors, many times in a row. After every call it checks **invariants**: statements that must stay true in *every reachable state*.
- **How:** [`test/invariant/`](../../test/invariant/) contains:
  - a **handler** that wraps `addLiquidity`, `removeLiquidity`, `swap` (both directions), direct token donations and time jumps, all with bounded, valid inputs, so most calls do real work instead of reverting
  - **ghost variables**: test-side records of history, such as the previous k, the previous value per LP share, and call counts
  - invariants that use those ghost variables
- **Example invariants:**
  - recorded reserves always equal real balances
  - value per LP share never decreases
  - LP supply never drops below the locked minimum
- **Catches:** bugs that only appear after a *particular sequence* of operations by *different users*. This is how most real DeFi exploits work: deposit, manipulate, withdraw.
- **Limits:**
  - the handler limits which sequences are explored
  - depth and run counts are finite
  - ghost variables can themselves be wrong
- **Why here:** an AMM is a *state machine* shared by many mutually distrustful users. Its most important guarantees are about every possible history, for example "LPs can never lose value through other users' actions". Only stateful testing checks that directly.

### B6. Differential testing
*Likely beyond the taught material.*
- **What it is:** run the same input through **two independent implementations** and check they agree.
- **How:** `getAmountOut` uses ordinary 256-bit arithmetic. The reference uses OpenZeppelin `Math.mulDiv`, which computes the exact `floor(a·b/c)` with 512-bit intermediate results and so cannot overflow early.
  - Where both produce a result, they must agree exactly.
  - Where only the reference succeeds, the AMM has hit its overflow ceiling. That is acceptable, because it reverts safely and never returns a wrong value, and it measures the *largest trade the pool can price*.
- **Catches:** precision loss, wrong operation order, and premature overflow.
- **Why here:** precision is a measurable requirement (MQ3). Real AMMs have lost funds to rounding and precision errors, and an independent exact oracle is the strongest practical check without formal proof.

### B7. Bounded exhaustive testing
*Likely beyond the taught material.*
- **What it is:** run the code on **every** input combination in a small domain, instead of a sample. On that domain the check is complete: if it passes, no counterexample exists there.
- **How:** [`test/unit/PricingExhaustive.t.sol`](../../test/unit/PricingExhaustive.t.sol) loops over every `dx`, `x` and `y` in 1..32 (32,768 cases) and checks three pricing properties on each.
- **Catches:** off-by-one and wrong-direction rounding errors. These have their biggest relative effect on small values (1 wei is about 3% of 32), and a random fuzzer may never hit the exact combination that exposes them.
- **Limits:** it says nothing about values outside the domain, and the domain size is limited by the per-test gas limit. Large values are left to differential fuzzing (B6).
- **Why here:** the AMM's riskiest arithmetic is rounding, and rounding bugs concentrate at small values. This follows the *small-scope hypothesis* (Jackson, *Software Abstractions*): most bugs can be shown with small inputs, so checking all small inputs is strong evidence.

### B8. Structural coverage (Y&P ch. 12)
- **What it is:** measures which **lines, statements, branches and functions** the test suite executes. This is an *adequacy criterion*: it judges the test suite, not the code.
- **How:** `forge coverage`. It instruments the compiled bytecode, which is why coverage needs no changes to `src/`. Results are in [`evidence/`](evidence/).
- **Catches:** untested code. Any branch never executed (for example an error path) has no evidence at all behind it.
- **Limits:** 100% coverage only shows that code *ran*, not that its result was *checked*. A test can execute a line and assert nothing. That weakness is the reason for mutation testing (B9).
- **Why here:** the contracts are small enough that full line and function coverage is a realistic target. Each uncovered branch should be explained as either unreachable or a gap.

### B9. Mutation testing (Y&P ch. 16, fault-based testing)
- **What it is:** a tool makes many small deliberate bugs ("mutants") in the code: it changes `+` to `-`, `>` to `>=`, deletes a line, swaps a constant. It then runs the whole test suite against each mutant.
  - If some test fails, the mutant is **killed**, which is good.
  - If every test still passes, the mutant **survived**, which means the tests could not tell a buggy contract from a correct one.
- **How:** `forge test --mutate src/AMM.sol src/CommitRevealSwap.sol`. Survivors are analysed one by one. Each is either killed by adding a test, or classified as an **equivalent mutant** (a change that does not alter behaviour, which no test *can* kill).
- **Mutation score:** killed ÷ (total − equivalent).
- **Catches:** **weak oracles**: tests that execute code without really checking its result. It is the most direct measure of whether the tests would catch a real bug.
- **Limits:**
  - it is slow, because the whole suite runs once per mutant
  - equivalent mutants must be identified by hand
  - simple one-line mutants may not resemble real complex bugs
- **Why here:** for financial code, "would my tests notice if this `>=` became `>`?" is exactly the right question. Mutation testing answers it with a number.

### B10. Measurement and statistical analysis: gas and size
- **What it is:** measuring **quantitative quality attributes**, and using statistics where a single number would mislead.
- **How:**
  - `forge snapshot` records the gas of each test, and CI fails if gas rises beyond a tolerance (regression testing).
  - A gas probe test measures each operation with `gasleft()` across many random inputs and writes the readings to CSV. [`scripts/gas_stats.py`](../../scripts/gas_stats.py) then computes the mean, standard deviation, median, 95th percentile and maximum.
  - `forge build --sizes` checks the EIP-170 contract-size limit.
- **Why statistics:** gas varies with input, for example a first deposit versus later ones, or the cost of cold versus warm storage. A single example could understate the worst case. Reporting the distribution and the p95/max gives an honest picture of what users pay.
- **Why here:** every user pays gas on every call, and a contract over 24,576 bytes **cannot be deployed at all**.

### B11. Static analysis and review
*Y&P ch. 18–19.*
- **What it is:** examining code *without running it*.
  - **Automated:** `forge lint` (built-in) and Slither (an industry Solidity analyser). These detect known bug patterns such as reentrancy, unchecked calls and dangerous `block.timestamp` use.
  - **Manual inspection:** a structured read-through with a checklist built from the SWC registry and AMM-specific risks.
- **Catches:** bugs that testing struggles with, such as read-only reentrancy, design flaws, documentation gaps, and properties that only appear when you read the code.
- **Limits:**
  - tools give false positives, so every finding must be triaged
  - manual review depends on the reviewer's expertise
- **Why here:** some AMM risks, such as MEV ordering or reads by external protocols, cannot be reproduced in a local test at all. Review is the only evidence for them. See [review.md](review.md).

### B12. Continuous integration
*Y&P ch. 23.*
- **What it is:** every push runs the whole quality pipeline automatically: format, build, size, lint, tests, coverage, gas and static analysis.
- **Why here:** it makes every result above **repeatable and enforced**. A future change that breaks k, raises gas or lowers coverage is caught before merging. See [ci.md](ci.md).

---

## Part C: How the techniques fit together

No single technique is enough. Each covers a weakness of another:

| Weakness | Covered by |
|---|---|
| Examples only test chosen points | Partitioning and boundaries choose points systematically; fuzzing samples the rest |
| Fuzzing samples single calls | Invariant testing samples *sequences* |
| Sampling is never exhaustive | Bounded exhaustive testing checks *every* small input, where rounding errors concentrate |
| Coverage shows code ran, not that it was checked | Mutation testing checks that tests detect changes |
| Tests cannot model MEV or external readers | Manual review and static analysis |
| One-off results go stale | CI re-runs everything on every change |

**Approaches deliberately not used:**
- **Load, stress and performance testing in the usual sense:** the EVM processes one transaction at a time and deterministically, so "the pool under heavy load" is not a meaningful property. Gas cost is the relevant performance measure.
- **GUI and usability testing:** there is no user interface.
- **Mainnet-fork testing against real tokens:** this would strengthen integration evidence, but it needs an RPC provider and is listed as a gap in [results.md](results.md).
