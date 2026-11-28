# Test results and evaluation (LO3.3–3.4, LO4)

This document reports **what the testing found**, **how good the testing itself is**, and **where it falls short**. Raw outputs are in [`evidence/`](evidence/). Every number can be reproduced with the commands in §7.

---

## Targets

Each target is set for what it measures and *why that level* is appropriate for code that holds other people's money. They are realistic for a small contract with good tooling. A production team would aim for the same levels, plus an external audit.

| # | Measure | Target | Why this level |
|---|---|---|---|
| T1 | Tests passing | 100% at CI depth | Any failing test is a known defect or a broken test. Neither may merge |
| T2 | Line and function coverage of `src/` | **100%** | The contracts are small (about 330 lines). Code that is never executed has *no* evidence behind it, and in a contract that can't be patched, there is no excuse for untested code |
| T3 | Branch coverage of `src/` | **≥ 95%** | 100% is the aim, but some branches may be defensive and unreachable with honest tokens (the k check was one). Requiring 100% would push towards contrived tests or deleting defensive code. 95% leaves room for documented, unreachable branches |
| T4 | Mutation score (killed ÷ non-equivalent mutants) | **≥ 90%** | Coverage shows code *ran*; mutation shows the tests would *notice a change*. Not 100%, because some surviving mutants are *equivalent* (they change nothing observable) or only change things the requirements don't constrain, such as event-argument order in a log. Each survivor must be explained |
| T5 | Invariant campaigns | 0 violations over ≥ 256 runs × 50 calls (local) and 512 × 100 (CI) | Depth 50–100 covers long multi-user histories. Hundreds of independent runs make an unseen violation unlikely (see the rule of three, §4.1) |
| T6 | Fuzz runs per property | ≥ 256 local, **10,000** in CI | At 10,000 runs with no failure, the rule of three bounds the per-input failure rate at about 0.03% for the sampled distribution |
| T7 | Symbolic proofs | Every pricing property either proved, or covered by an equivalent exhaustive or differential check | A proof is the strongest evidence. Where the solver cannot finish, the property needs another strong technique |
| T8 | Gas | Every operation's **worst case** ≤ its budget (requirements.md MQ1) | Users pay the worst case, not the average |
| T9 | Contract size | < 24,576 bytes | Above this the contract cannot be deployed |
| T10 | Static analysis | 0 unexplained high/medium findings | Every tool finding is either fixed or triaged with a reason |
| T11 | Traceability | Every requirement has at least one passing test or review item | A requirement nobody checks is only a wish |
