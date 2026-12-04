# Test results and evaluation (LO3, LO4)

Raw outputs are in [`evidence/`](evidence/). Every number can be reproduced with the commands in §7.

---

## 1. Targets (LO4.2)

| Target | Level | Why |
|---|---|---|
| Line and function coverage of `src/` | **100%** | The contracts are small, so every line can and should have a test behind it |
| Branch coverage of `src/` | **≥ 95%** | Allows for defensive branches that should be impossible to reach if the code is correct |
| Fuzz tests | **0 failures**, 10,000 runs per property in CI | A large random sample makes an unseen failure unlikely |
| Invariant tests | **0 violations** over 512 runs × 100 actions in CI | Covers long histories with several users |
| Unit, integration, system and security tests | **All pass** | A failing test is either a defect or a broken test |

---

## 2. Results (LO3.3)

| Measure | Result | Target met? | Evidence |
|---|---|---|---|
| Tests | **112 / 112 pass** with the CI settings | ✅ | [evidence/test-run-ci-profile.txt](evidence/test-run-ci-profile.txt) |
| Fuzz tests | **11 properties × 10,000 runs**, no failures | ✅ | same |
| Invariant tests | **7 invariants, 0 violations** over 51,200 random actions | ✅ | same |
| Coverage | **100%** lines (93/93), statements (136/136), branches (31/31) and functions (12/12) | ✅ (branches exceed 95%) | [evidence/coverage-summary.txt](evidence/coverage-summary.txt), [HTML report](evidence/coverage-html/index.html) |

**Tests by level:**

| Level | Folder | Tests |
|---|---|---|
| Unit | `test/unit/` | 58 |
| Integration | `test/integration/` | 26 |
| System | `test/system/` | 8 |
| Invariant | `test/invariant/` | 7 invariants (Foundry counts them as 1 suite) |
| Original tests, written with the contracts | `test/AMM.t.sol`, `test/CommitRevealSwap.t.sol` | 19 |

**Coverage found a defect.** The first coverage run reported **96% branch coverage**. The one branch never executed was the safety check in `swap` that reverts if k would fall. With normal tokens it cannot be reached. A new mock token that charges its fee *on top* (`FeeOnTopToken`) reaches it, and the test shows the check protects LPs. The same token then revealed that `removeLiquidity` has no equivalent check, so withdrawing this token makes the remaining LPs lose value (see [review.md](review.md)). Branch coverage is now 100%.

---

## 3. Evaluation of the results (LO3.4)

- **Strong confidence** in the swap, deposit and withdrawal functions and in the safety properties that protect funds, because each was checked by several techniques: examples, boundary values, fuzzing and invariants.
- **Coverage limit:** 100% coverage shows every line ran, not that every result was checked. It also cannot show behaviour with real tokens or real transaction ordering.
- **Fuzzing limit:** fuzzing samples random inputs. It does not prove correctness for every input.

---

## 4. Gaps and omissions (LO4.1)

| Gap | Impact | What would close it |
|---|---|---|
| Never deployed to an Ethereum **testnet** | Behaviour on a real network is untested | Deploy to a testnet such as Sepolia and repeat the system tests there |
| **Mock tokens**, not real ones | A real token's unusual behaviour may be missed | Mainnet-fork tests (a local copy of the blockchain) against real tokens |
| No real **transaction ordering** | The sandwich attack is ordered by hand | Simulate on a forked chain |
| **Unknown vulnerabilities** | Only known attack types were tested | An independent security audit |
| **Coverage** shows code ran, not that its result was checked | Weak assertions would go unnoticed | Measure test strength directly, e.g. with mutation testing |
| **Gas** is reported, not checked against a budget | A gas increase would go unnoticed | Add per-operation gas budgets |
| The **invariant handler** has a fixed set of actions | Some sequences are never explored | Add actions, e.g. LP token transfers |

---

## 5. Comparison with the targets (LO4.3)

Every target in §1 was met. Branch coverage reached 100%, above the 95% target, after the one missed branch was closed.

## 6. What would be needed to go further (LO4.4)

The targets were met, so the next steps go beyond them:
1. Deploy to a testnet.
2. Test against real tokens on a mainnet fork.
3. Add more actions to the invariant handler.
4. Formally verify the core properties, e.g. that k never decreases.

---

## 7. Reproducing every number

```shell
FOUNDRY_PROFILE=ci forge test                                            # tests, fuzz and invariant results
forge coverage --no-match-coverage "(test|script|lib)" --report summary  # coverage
```
