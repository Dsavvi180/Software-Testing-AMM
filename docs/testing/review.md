# Code review (LO5.1)

**Code reviewed:** [`src/AMM.sol`](../../src/AMM.sol) and [`src/CommitRevealSwap.sol`](../../src/CommitRevealSwap.sol), as submitted (first commit, [`097be47`](https://github.com/Dsavvi180/Software-Testing-AMM/commit/097be47)).

**Method:** a manual read-through of both contracts against well-recognised Solidity practices. Automated linting (`forge lint`) runs in CI; its results are in [ci.md](ci.md).

---

## 1. Review criteria and results

### Checks-effects-interactions (CEI)
The pattern says a function should do its **checks** first, then change its own **state (effects)**, and only then call **other contracts (interactions)**. That way, a malicious contract called at the end cannot act on half-updated state.

| Function | Result |
|---|---|
| `removeLiquidity` | ✅ Checks the amounts and slippage, **burns** the LP tokens, *then* transfers the tokens out |
| `CommitRevealSwap.reveal` | ✅ Checks the commitment, **deletes** it, *then* calls the tokens and the AMM, so it cannot be replayed |
| `addLiquidity`, `swap` | ⚠️ Pull the user's tokens in **before** updating state. This is deliberate: the pool must measure what actually arrived, to support tokens that take a fee on transfer. Instead, both are protected by OpenZeppelin's `nonReentrant` guard, which blocks any call back in during the function (tested in `test/integration/Reentrancy.t.sol`) |

### ERC-20 standard
| Check | Result |
|---|---|
| The LP token is a standard ERC-20 | ✅ `AMM` inherits OpenZeppelin's `ERC20`, so LP tokens can be transferred and used by other contracts |
| Calls to external tokens are safe | ✅ Every token call goes through OpenZeppelin's `SafeERC20`, which handles tokens that return no value and reverts on tokens that return `false` (tested in `test/integration/NonStandardTokens.t.sol`) |
| Compiler version is fixed | ✅ `pragma solidity 0.8.39`, with built-in overflow checks |

---

## 2. Issues identified

| Issue | Where | Description | How it was found |
|---|---|---|---|
| **Commit-reveal is optional** | `CommitRevealSwap.sol` | Commit-reveal protects a trade from front-running by hiding its details until it is locked in. Traders can still call `AMM.swap` directly, and those trades get no protection, so the scheme's overall effectiveness is greatly reduced | Review |
| **Fee-on-top tokens leak value** | `AMM.removeLiquidity` | With a token that charges the sender an extra fee, each withdrawal makes the *pool* pay that fee, so the remaining LPs lose value. Swaps are protected by the k check; withdrawals have no equivalent check | Testing: closing the last coverage gap (`test_FeeOnTop_WithdrawalLeaksValueFromRemainingLPs`) |
