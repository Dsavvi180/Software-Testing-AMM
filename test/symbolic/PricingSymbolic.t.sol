// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {AMM} from "../../src/AMM.sol";
import {MockERC20} from "../AMM.t.sol";

/// @title  Symbolic execution: trying to PROVE pricing properties for ALL inputs
/// @notice Requirements: FR1, SR1, SR3, MQ3.
///         Level: UNIT. Technique: symbolic execution (docs/testing/test-approaches.md B7).
///         Run with:  forge test --symbolic --match-path "test/symbolic/*" --symbolic-solver bitwuzla
///         (needs an SMT solver installed). The `check_` functions are NOT run by a normal `forge test`.
///
///         Each parameter is a mathematical SYMBOL rather than a number. The tool explores every path through
///         getAmountOut/quote and asks an SMT solver: "is there ANY input for which this assert fails?" If the
///         solver answers "no", the property is PROVED for the whole domain. Fuzzing only samples it.
///         Inputs are uint112, the reserve width Uniswap V2 uses, which covers every realistic token amount.
///
///         RESULTS (recorded in docs/testing/results.md):
///           PROVED:  check_getAmountOut_NeverEmptiesReserve, check_quote_NeverRoundsUp   (under 1 s each)
///           UNKNOWN: check_getAmountOut_PreservesK, check_getAmountOut_FeeNeverFavoursTrader
///                    (z3 timed out at 120 s and bitwuzla at 300 s; marked "hard-arith")
///         These two need NON-LINEAR reasoning (a symbol times a symbol, then division), the hardest case for SMT
///         solvers. Restricting the inputs to 32, 16 or even 8 bits did NOT help: the EVM still computes on
///         256-bit words, so the solver always faces 256-bit multiplication and division. A timeout is "unknown",
///         not a pass. The two properties are instead covered by:
///           - bounded EXHAUSTIVE testing (test/unit/PricingExhaustive.t.sol, every input up to 32), and
///           - differential fuzzing up to 2^100 (test/unit/Pricing.t.sol).
contract PricingSymbolicTest is Test {
    AMM internal amm;

    function setUp() public {
        amm = new AMM(new MockERC20("A", "A"), new MockERC20("B", "B"));
    }

    /// @notice SR3: no input of any size can take the whole output reserve.  [PROVED]
    function check_getAmountOut_NeverEmptiesReserve(uint112 dx, uint112 x, uint112 y) public view {
        vm.assume(dx > 0 && x > 0 && y > 0);
        uint256 out = amm.getAmountOut(dx, x, y);
        assert(out < y);
    }

    /// @notice MQ3: quote never rounds up, so a depositor is never over-charged.  [PROVED]
    function check_quote_NeverRoundsUp(uint112 a, uint112 rA, uint112 rB) public view {
        vm.assume(a > 0 && rA > 0);
        uint256 q = amm.quote(a, rA, rB);
        assert(q * rA <= uint256(a) * rB);
    }

    /// @notice SR1: the constant-product rule (x + dx)(y − out) ≥ x·y.  [UNKNOWN: solver timeout]
    function check_getAmountOut_PreservesK(uint112 dx, uint112 x, uint112 y) public view {
        vm.assume(dx > 0 && x > 0 && y > 0);
        uint256 out = amm.getAmountOut(dx, x, y);
        assert((uint256(x) + dx) * (uint256(y) - out) >= uint256(x) * y);
    }

    /// @notice FR1: the fee never makes a trade better than the fee-free price.  [UNKNOWN: solver timeout]
    function check_getAmountOut_FeeNeverFavoursTrader(uint112 dx, uint112 x, uint112 y) public view {
        vm.assume(dx > 0 && x > 0 && y > 0);
        uint256 out = amm.getAmountOut(dx, x, y);
        assert(out <= (uint256(dx) * y) / (uint256(x) + dx));
    }
}
