# Testing an Automated Market Maker (AMM)

[![CI](https://github.com/Dsavvi180/Software-Testing-AMM/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/Dsavvi180/Software-Testing-AMM/actions/workflows/test.yml)

This repository holds the evidence for my **Software Testing portfolio**. The software under test is the AMM I built for the Blockchain coursework: two Solidity smart contracts, tested with [Foundry](https://getfoundry.sh) and its forge-std testing library.

> The contracts in `src/` are **exactly as submitted** for the Blockchain coursework (the first commit, [`097be47`](https://github.com/Dsavvi180/Software-Testing-AMM/commit/097be47)). Only tests, test helpers, documentation and CI were added.

---

## 1. The software

| Contract | What it does |
|---|---|
| [`src/AMM.sol`](src/AMM.sol) | A pool holding two tokens. **Traders** swap one token for the other at a price set by the constant-product rule `x · y = k`, paying a 0.3% fee. **Liquidity providers (LPs)** deposit both tokens and receive LP tokens, which they later return to withdraw their share plus the fees earned. |
| [`src/CommitRevealSwap.sol`](src/CommitRevealSwap.sol) | An optional way to swap in two steps: first *commit* to a hidden (hashed) trade, then *reveal* it at least one block later. This hides the trade's details until it is locked in, which protects against front-running. |

A *contract* can be thought of as a class whose methods anyone on the blockchain can call. That is why security is tested so heavily.

---

## 2. What is tested

| Level | Folder | Tests | What they check |
|---|---|---|---|
| **Unit** | [`test/unit/`](test/unit/) | 58 | Each function on its own (`swap`, `addLiquidity`, `removeLiquidity`, the pricing functions): hand-calculated results, edge cases (zero, minimum, overflow), invalid inputs, and fuzzing with random inputs |
| **Integration** | [`test/integration/`](test/integration/) | 26 | The AMM working with the commit-reveal contract, and with **mock tokens** that behave unusually or maliciously (fee-taking, non-standard, reentrancy attacks) |
| **System** | [`test/system/`](test/system/) | 8 | Complete multi-user workflows (deposit → trading → withdraw with fees) and scripted attacks (sandwich attack, first-depositor inflation attack) |
| **Invariant** | [`test/invariant/`](test/invariant/) | 7 invariants | Thousands of random actions by several users. After every action, core properties must still hold, e.g. *the pool is never emptied* and *k never decreases on a swap* |
| **Original** | [`test/AMM.t.sol`](test/AMM.t.sol), [`test/CommitRevealSwap.t.sol`](test/CommitRevealSwap.t.sol) | 19 | The first tests, written alongside the contracts |

Every test file starts with a comment saying which requirement it covers (IDs such as `FR1` or `SEC1`, listed in [requirements.md](docs/testing/requirements.md)), which technique it uses, and why.

### Results at a glance

| Measure | Result |
|---|---|
| Tests passing | **112 / 112**, with the thorough CI settings |
| Fuzz tests | 11 properties × 10,000 random inputs each, **0 failures** |
| Invariant tests | 7 invariants over 51,200 random actions, **0 violations** |
| Code coverage of `src/` | **100%** of lines, statements, branches and functions |

Details: [docs/testing/results.md](docs/testing/results.md).

---

## 3. Where to find the evidence for each learning outcome

| Learning outcome | Document |
|---|---|
| LO1: requirements and testing approaches | [requirements.md](docs/testing/requirements.md), [test-approaches.md](docs/testing/test-approaches.md) |
| LO2: test plan, scaffolding and instrumentation | [test-plan.md](docs/testing/test-plan.md) |
| LO3 and LO4: results, targets and limitations | [results.md](docs/testing/results.md) |
| LO5.1: code review | [review.md](docs/testing/review.md) |
| LO5.2–5.4: CI pipeline | [ci.md](docs/testing/ci.md), [`.github/workflows/test.yml`](.github/workflows/test.yml) |
| Raw outputs (test run, coverage report, lint) | [docs/testing/evidence/](docs/testing/evidence/) |

---

## 4. Folder layout

```
src/                  the two contracts under test (unchanged)
test/unit/            unit tests
test/integration/     integration tests (commit-reveal, unusual tokens, reentrancy)
test/system/          multi-user workflows and attack scenarios
test/invariant/       invariant tests and the handler that drives them
test/mocks/           mock tokens: fee-on-transfer, fee-on-top, no-return-value, returns-false, reentrant, rebasing
test/utils/           shared setup used by most tests
docs/testing/         the documents listed in section 3, plus raw evidence
scripts/              the coverage gate used by CI
.github/workflows/    the CI pipeline
```

---

## 5. Running the tests

Requires [Foundry](https://getfoundry.sh) v1.10.0. Clone with submodules: `git clone --recursive https://github.com/Dsavvi180/Software-Testing-AMM.git`.

```shell
forge test                                              # all tests (fast local settings)
FOUNDRY_PROFILE=ci forge test                           # thorough settings: 10,000 fuzz runs, 512 × 100 invariant actions
forge coverage --no-match-coverage "(test|script|lib)"  # coverage of src/
```

---

## 6. Continuous integration

GitHub Actions runs on every push and pull request ([details](docs/testing/ci.md)):

| Job | Checks | Fails if |
|---|---|---|
| **Quality** (runs first) | Formatting, compilation, contract size, lint | A test file is badly formatted, the code doesn't build, a contract is over the size limit, or lint reports a high or medium issue |
| **Tests** | All 112 tests with the thorough settings | Any test fails |
| **Coverage** | Coverage of `src/` | Lines or functions below 100%, or branches below 95% |

---

## 7. Branches and tags

| Name | What it is |
|---|---|
| `main` | The contracts as submitted, plus all tests, documentation and CI |
| commit [`097be47`](https://github.com/Dsavvi180/Software-Testing-AMM/commit/097be47) | The first commit: the exact code submitted for the Blockchain coursework |
| `ci-demo/fee-bug`, `ci-demo/no-k-check`, `ci-demo/format` | Each adds **one deliberate bug** to show that CI catches it. See [ci.md](docs/testing/ci.md) |
