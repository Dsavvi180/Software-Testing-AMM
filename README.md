# Constant-product AMM: system under test

A prototype **automated market maker** (AMM) for one ERC-20 token pair, written in Solidity and tested with Foundry.

## The software

| Contract | What it does |
|---|---|
| [`src/AMM.sol`](src/AMM.sol) | A liquidity pool priced by **x · y = k** (Uniswap V2 style), with a 0.3% fee. **Liquidity providers** deposit both tokens and receive LP tokens (the contract is itself an ERC-20 LP token); they withdraw their share plus earned fees. **Traders** swap one token for the other. Defences: reentrancy guard, SafeERC20, slippage limits and deadlines, a locked minimum liquidity against the inflation attack, internal reserve accounting, and an explicit k check. |
| [`src/CommitRevealSwap.sol`](src/CommitRevealSwap.sol) | An optional two-step **commit-reveal** front-end for swaps. The trade details stay hidden behind a salted hash until at least one block later, which reduces front-running (MEV). |

There are no admin roles, no upgradeability and no pausing: the contracts are trustless and immutable once deployed.

## Requirements (summary)

The full list, with types, levels and rationale, is in [docs/testing/requirements.md](docs/testing/requirements.md).

| Type | Examples |
|---|---|
| **Functional** | Swap output follows the constant-product formula with a 0.3% fee; deposits are proportional; withdrawals are pro-rata including fees; commit-reveal rules |
| **Safety / liveness** | k never decreases; the value of an LP share never decreases; the pool can never be emptied; every LP can always withdraw |
| **Security** | No reentrancy; inflation attack fails; slippage caps sandwich losses; non-standard tokens handled safely |
| **Robustness** | Every bad input reverts cleanly with the right error |
| **Measurable** | Gas budgets per operation; bytecode under 24 KB; zero rounding error against an exact reference |
| **Qualitative** | Documented (NatSpec), lint-clean, formatted |

## Testing

| Document | Learning outcome |
|---|---|
| [Testing approaches: what each technique is and why it is used](docs/testing/test-approaches.md) | Background for all LOs |
| [Requirements](docs/testing/requirements.md) | LO1 |
| [Test plan, scaffolding, instrumentation, traceability](docs/testing/test-plan.md) | LO2 |
| [Results, targets, statistics and limitations](docs/testing/results.md) | LO3, LO4 |
| [Code review and findings](docs/testing/review.md) | LO5.1 |
| [CI pipeline](docs/testing/ci.md) | LO5.2–5.4 |
| [Raw evidence](docs/testing/evidence/) | All |

### Test layout
```
test/AMM.t.sol, test/CommitRevealSwap.t.sol   development-time tests (written with the contracts)
test/unit/          unit tests: examples, partitions, boundaries, differential + exhaustive pricing
test/integration/   non-standard tokens, reentrancy attacks, commit-reveal ↔ AMM
test/system/        multi-user lifecycle, attack scenarios, gas probe
test/invariant/     stateful invariant campaign (handler + ghost variables)
test/symbolic/      symbolic proofs (forge --symbolic)
test/mocks/         scaffolding tokens (fee-on-transfer, fee-on-top, USDT-style, returns-false, reentrant, rebasing)
```

## Running

Requires [Foundry](https://getfoundry.sh) (v1.10.0). Clone with submodules (`git clone --recursive`).

```shell
forge build --sizes                                   # compile + contract sizes
forge test                                            # all tests (fast local profile)
FOUNDRY_PROFILE=ci forge test                         # thorough: 10k fuzz runs, 512×100 invariants
forge coverage --no-match-coverage "(test|script|lib)" # coverage of src/
forge test --mutate src/AMM.sol src/CommitRevealSwap.sol   # mutation testing (several minutes)
forge test --symbolic --match-path "test/symbolic/*" --symbolic-solver z3   # needs z3 or bitwuzla
GAS_PROBE=true forge test --match-test GasProbe && python3 scripts/gas_stats.py   # gas statistics
slither . --filter-paths "lib/|test/"                 # static analysis (pip install slither-analyzer)
```

## Branches and tags

- `main`: `src/` exactly as submitted for the AMM coursework (tag `amm-submission`), plus all tests and documentation.
- `fixes`: the review findings fixed test-first (TDD: failing test commit, then fix commit).
