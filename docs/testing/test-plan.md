# Test plan (LO2)

## 1. Scope

- **In scope:** [`src/AMM.sol`](../../src/AMM.sol) and [`src/CommitRevealSwap.sol`](../../src/CommitRevealSwap.sol), against the requirements in [requirements.md](requirements.md).
- **Out of scope:** the OpenZeppelin and forge-std libraries, which are trusted and widely audited, and deployment to a live network (see §7).
- **Rule:** the contracts are tested exactly as submitted for the AMM coursework (first commit, [`097be47`](https://github.com/Dsavvi180/Software-Testing-AMM/commit/097be47)). Tests and test helpers were added, but `src/` was not changed.

## 2. Priorities (risk-based)

Testing starts where an error would cost the most, because a deployed contract holds real funds and cannot be patched.

| Priority | What | Requirements | Why this order |
|---|---|---|---|
| **P1** | The core financial functions: `swap`, `addLiquidity`, `removeLiquidity` | FR1–FR4, FR6, SR1–SR3, LIV1, ROB1, MQ3 | Every user's funds pass through them. A pricing or accounting error loses money on every transaction |
| **P2** | The defences against common attacks | SEC1–SEC4 | An exploit is the most damaging failure, and anyone can call a public contract |
| **P3** | The peripheral `CommitRevealSwap` contract | FR5, SEC5 | It is optional and builds on the core functions, so it depends on P1 being correct first |

## 3. Lifecycle: the V-model

Each design level has a matching test level:

```
Requirements (requirements.md) ───────────────── System tests + invariant tests   (test/system, test/invariant)
   Architecture (AMM ↔ tokens ↔ CommitRevealSwap) ── Integration tests          (test/integration)
      Detailed design (each function) ─────────── Unit tests + fuzz tests      (test/unit)
                         Code (src/)
```

| When | What runs |
|---|---|
| While writing tests (locally) | `forge test`: every test, with fast settings |
| On every push (CI, see [ci.md](ci.md)) | Format, build, lint, every test with thorough settings, and the coverage gate |

Generative AI was used alongside manually written tests to generate a wider range of test cases.

## 4. Environment

| Item | Version or setting |
|---|---|
| Framework | Foundry (forge 1.10.0) with the forge-std library. Tests run on Foundry's local Ethereum Virtual Machine, so results are deterministic and repeatable |
| Compiler | solc 0.8.39 (pinned) |
| Libraries | OpenZeppelin Contracts v5.7.0 |
| Local settings (`default` profile) | 256 fuzz runs per property; invariant tests 256 runs × 50 actions |
| CI settings (`ci` profile) | 10,000 fuzz runs per property; invariant tests 512 runs × 100 actions |

## 5. Scaffolding: code built so the contracts can be tested

| Scaffolding | Where | Purpose |
|---|---|---|
| Shared setup (`AMMTestBase`) | `test/utils/` | Every test starts from the same clean pool, with funded users and approvals already in place |
| `MockERC20` | `test/AMM.t.sol` | A normal, well-behaved token for unit tests |
| Unusual and malicious mock tokens (6) | `test/mocks/` | Imitate fee-on-transfer, fee-on-top, no-return-value, returns-false, reentrant (attacking) and rebasing tokens. See [test-approaches.md](test-approaches.md) B4 |
| Invariant handler (`AMMHandler`) | `test/invariant/` | Performs random but valid deposits, withdrawals, swaps, donations, commit-reveal trades and time jumps for three users. Without it, most random calls would simply revert and test nothing |

## 6. Instrumentation: what is recorded during the tests

The contracts only expose their final results, so everything below is added in the **test code**. Nothing was added to `src/`.

| Instrumentation | What it records | Why |
|---|---|---|
| **Ghost variables** in the handler | Values from before each action, e.g. the last value of an LP share, whether k ever fell on a swap, and total donations | The contracts keep no history, so the test must remember the "before" value to detect a decrease |
| **Call counters** | How many times each handler action succeeded or was skipped, printed after each campaign | Shows the invariant tests performed real actions rather than calls that just reverted |
| **Event checks** (`vm.expectEmit`) | The exact values in each emitted event | FR6: other programs rely on events to track transactions |
| **State snapshots** (`vm.snapshotState`) | Lets an invariant *try* a full withdrawal for every LP, then roll back | LIV1: checks every LP *could* withdraw without changing the test run |
| **Coverage** (`forge coverage`) | Which lines, branches and functions of `src/` were run | Shows which code has no test behind it |

## 7. Evaluation of the plan

**Strengths:**
- Effort follows risk: the core financial functions and attack defences get the most tests and the strongest techniques.
- Every requirement in [requirements.md](requirements.md) has at least one test.
- Tests run on a local EVM, so results are deterministic and closely match how the contracts execute on Ethereum.

**Omissions and weaknesses:**
1. **No testnet deployment.** The contracts were never deployed to an Ethereum testnet, so behaviour on a real network is untested.
2. **Mocks are not real tokens.** A real token with behaviour nobody thought to imitate would be untested.
3. **No real transaction ordering.** A local EVM has no public mempool, so the sandwich attack is set up by placing transactions in order by hand.
4. **The invariant handler limits the search.** Sequences the handler cannot produce, e.g. users transferring LP tokens to each other, are never checked.
5. **Fuzzing samples inputs.** It gives confidence, not proof.
6. **Unknown vulnerabilities.** Only known attack types were tested.

## 8. Evaluation of the instrumentation

- **Effective:**
  - Coverage reached 100% and directly pointed to one untested branch. Testing that branch revealed a defect (see [results.md](results.md)).
  - The call counters confirmed the invariant tests performed real actions.
- **Could be improved:**
  - A wider range of mock token types, e.g. pausable or blocklisting tokens, would test more real-world behaviour.
  - More handler actions, e.g. LP token transfers between users, would widen the invariant search.
  - Because `src/` was kept unchanged, nothing records values *inside* a function call. Only results before and after a call are visible.
