# Requirements (LO1)

**System under test:**
- [`src/AMM.sol`](../../src/AMM.sol): the constant-product pool. It is also the ERC-20 LP token.
- [`src/CommitRevealSwap.sol`](../../src/CommitRevealSwap.sol): an optional contract for two-step (commit, then reveal) swaps.

The IDs (FR1, SEC1, …) are used in the header comment of every test file, so you can see which requirement each test covers. How each technique works is explained in [test-approaches.md](test-approaches.md).

---

## 1. Requirements by type

### Functional: the three transactions, plus the commit-reveal contract

| ID | Requirement | Level | How it is tested |
|---|---|---|---|
| FR1 | **Swap:** the output follows the constant-product formula with a 0.3% fee | Unit | Hand-calculated examples, boundary values, fuzzing |
| FR2 | **First deposit:** mints `sqrt(a·b) − 1000` LP tokens and permanently locks 1000 | Unit | Boundary values around the 1000 threshold |
| FR3 | **Later deposits:** take tokens only in the pool's current ratio, and mint a proportional share | Unit | Examples for each branch, plus slippage boundaries |
| FR4 | **Withdrawal:** pays a pro-rata share of both reserves, including the fees earned | Unit, system | Examples, plus a full multi-user scenario |
| FR5 | **Commit-reveal:** a reveal works only with matching details, from the committer, at least one block later, once | Integration | One test that succeeds and one test that fails for each rule |
| FR6 | Every transaction emits an event reporting the amounts actually moved | Unit, integration | Event checks (`vm.expectEmit`) |

### Safety: properties that must always hold

| ID | Requirement | Level | How it is tested |
|---|---|---|---|
| SR1 | The constant product `k = x·y` never decreases on a swap, and the recorded reserves always equal the tokens held | System | Fuzzing and invariant testing |
| SR2 | The value of one LP share never decreases, whatever other users do | System | Invariant testing |
| SR3 | The pool can never be emptied: the 1000 locked LP tokens stay locked and both reserves stay above zero | System | Invariant testing |
| LIV1 | Every liquidity provider can always withdraw their funds | System | Invariant testing |

### Security and robustness: the contract is public, so anyone, including attackers, can call it

| ID | Requirement | Level | How it is tested |
|---|---|---|---|
| SEC1 | Reentrancy attacks are blocked, in both contracts | Integration | A malicious mock token that calls back in mid-transfer |
| SEC2 | The first-depositor (inflation) attack cannot steal a later depositor's funds | System | The attack is scripted and must fail |
| SEC3 | Slippage limits and deadlines protect traders from bad prices and front-running (sandwich attacks) | Unit, system | Boundary tests, plus a scripted sandwich attack |
| SEC4 | Non-standard tokens are handled safely: fee-on-transfer, no return value, returns `false` | Integration | A mock token for each behaviour |
| SEC5 | Only the trader who made a commitment can reveal it, and only once | Integration | Tests with a second user, and a replay attempt |
| ROB1 | Bad inputs (zero amounts, wrong tokens, numbers too large) are rejected with the correct error and never produce a wrong result | Unit | Boundary values and invalid inputs for every function |

### Measurable quality attributes

| ID | Requirement | How it is checked |
|---|---|---|
| MQ1 | **Gas cost:** each transaction uses as little computation (gas) as possible | Foundry reports the gas of every test. No budget is enforced; see the gaps in [results.md](results.md) |
| MQ2 | **Contract size:** each contract is under the 24,576-byte deployment limit (EIP-170) | `forge build --sizes`, run in CI |
| MQ3 | **Precision:** prices have no rounding error, and every rounding favours the pool | Unit fuzz tests that check the exact rounded-down value |

### Qualitative requirement

| ID | Requirement | How it is checked |
|---|---|---|
| QR1 | The code follows secure, maintainable and extensible design patterns: checks-effects-interactions, the ERC-20 standard, OpenZeppelin libraries, documented functions | Manual review ([review.md](review.md)), plus lint and format checks in CI |

---

## 2. Levels

| Level | What is tested | Examples |
|---|---|---|
| **Unit** | Single functions (`swap`, `addLiquidity`, `removeLiquidity`, the pricing functions) on a fresh pool with well-behaved tokens | FR1–FR3, ROB1, MQ3 |
| **Integration** | The AMM working with the `CommitRevealSwap` contract and with external tokens it does not control (simulated with mock tokens) | FR5, SEC1, SEC4, SEC5 |
| **System** | Complete workflows with several users, and properties that must hold after any sequence of actions | SR1–SR3, LIV1, SEC2, SEC3 |

---

## 3. What is not tested

| Not tested | Why |
|---|---|
| Deployment to a live Ethereum testnet | All testing runs on Foundry's local EVM |
| Real deployed tokens | Mock tokens imitate known behaviours only |
| Real transaction ordering by block builders | A local EVM has no public mempool, so the sandwich attack is ordered by hand |
| Gas budgets | Gas is reported by Foundry but not checked against a limit |
