# Testing approaches (LO1, LO3)

Each testing level and technique used on the AMM: what it is, how it is done here with Foundry, and why it suits this software. Requirement IDs refer to [requirements.md](requirements.md).

---

## Part A: Levels

### A1. Unit testing
- **What:** one function tested on its own, with simple well-behaved mock tokens, so the only thing under test is the AMM's own logic.
- **Where:** [`test/unit/`](../../test/unit/), plus the original tests in `test/AMM.t.sol` and `test/CommitRevealSwap.t.sol`.
- **Why here:** the core functions (`swap`, `addLiquidity`, `removeLiquidity`) are exact calculations. Each can be checked against a hand-calculated value, and every other feature depends on them.

### A2. Integration testing
- **What:** checks that components work together correctly. Here that means:
  - the AMM with the `CommitRevealSwap` contract
  - the AMM with external token contracts, which it does not control
- **Where:** [`test/integration/`](../../test/integration/).
- **Why here:** every transfer hands control to token code the AMM did not write. Unit tests with well-behaved tokens cannot show what happens with unusual or malicious ones.

### A3. System testing
- **What:** whole workflows with several users, e.g. LPs deposit, traders swap, LPs withdraw with fees. It also covers attack scenarios and properties that must hold after any sequence of actions.
- **Where:** [`test/system/`](../../test/system/) and [`test/invariant/`](../../test/invariant/).
- **Why here:** users care about outcomes, such as "do I get my money back plus fees?" or "can an attacker take my funds?". These only appear when everything runs together.

---

## Part B: Techniques

### B1. Example-based testing
- **What:** call a function with chosen inputs and compare the result with a value calculated by hand.
- **Why:** it is the clearest evidence that the formulas match the specification.

### B2. Boundary value analysis and input partitioning
- **What:**
  - Split the inputs into classes (zero, tiny, normal, huge, invalid) and test each one.
  - Test exactly at the edges: one below a limit, at the limit, and one above. For example, the 1000 minimum-liquidity threshold, slippage minimums, deadlines, and the overflow limit.
- **Why:** off-by-one mistakes (`<` instead of `<=`) and missing input checks hide at the edges.

### B3. Property-based fuzz testing
- **What:** Foundry calls a test thousands of times with random inputs and checks a *property* that must always hold, e.g. "a swap never empties a reserve" or "a round-trip trade never makes a profit".
- **How:** `testFuzz_*` functions. Locally 256 runs each, in CI 10,000 runs each.
- **Why:** hand-picked examples only cover the points someone thought of.
- **Limit:** fuzzing samples the inputs. It does not prove the property for all of them.

### B4. Mock testing (scaffolding)
- **What:** small fake token contracts that behave in unusual or malicious ways, in [`test/mocks/`](../../test/mocks/):

  | Mock | Behaviour |
  |---|---|
  | `FeeOnTransferToken` | Takes a 1% fee out of every transfer |
  | `FeeOnTopToken` | Charges the sender an extra 1% |
  | `NoReturnToken` | Returns nothing from `transfer`, like USDT |
  | `ReturnsFalseToken` | Returns `false` instead of reverting |
  | `ReentrantToken` | Calls back into the AMM in the middle of a transfer (an attack) |
  | `RebasingToken` | Balances can shrink without any transfer |

- **Why:** a pool can be created with any token. Mocks reproduce each risky behaviour in a controlled and repeatable way.

### B5. Stateful invariant testing
- **What:** a *handler* contract performs random sequences of deposits, withdrawals, swaps, donations, commit-reveal trades and time jumps by three users. After **every** action, Foundry checks 7 properties (invariants), such as "the pool is never emptied" and "k never decreases on a swap".
- **How:** [`test/invariant/`](../../test/invariant/). Locally 256 runs × 50 actions; in CI 512 runs × 100 actions (51,200 actions).
- **Why:** most real exploits are *sequences* of actions by different accounts. Examples only check the sequences someone thought of.

### B6. Structural coverage
- **What:** `forge coverage` measures which lines, statements, branches and functions of `src/` the tests run.
- **Why:** code that never runs in a test has no evidence behind it.
- **Limit:** coverage shows code *ran*, not that its result was *checked*.

### B7. Manual code review
- **What:** reading the code against recognised Solidity practices: checks-effects-interactions and the ERC-20 standard. See [review.md](review.md).
- **Why:** some issues are design decisions that no test can "fail".

### B8. Continuous integration
- **What:** GitHub Actions runs formatting, build, lint, all tests, the coverage gate and Slither static analysis on every push. See [ci.md](ci.md).
- **Why:** every result above is re-checked automatically on every change.

---

## Part C: Why this combination is appropriate

| Weakness of one technique | Covered by |
|---|---|
| Examples only test chosen points | Boundary values choose the points systematically, and fuzzing samples thousands more |
| Fuzzing tests single calls | Invariant testing tests random *sequences* of calls by several users |
| Well-behaved mocks hide token risks | Unusual and malicious mock tokens |
| Tests only check what someone thought of | Manual review and static analysis |
| One-off results go out of date | CI re-runs everything on every change |

**Approaches not used, and why:**
- **Load or stress testing:** the EVM runs transactions one at a time and deterministically, so heavy load is not a meaningful property here.
- **User-interface testing:** there is no user interface.
- **Testnet or mainnet-fork testing:** this would test against a real network and real tokens. It is not done, and is listed as a gap in [results.md](results.md).
