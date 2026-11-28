// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {AMMTestBase} from "../utils/AMMTestBase.sol";

/// @title  Bounded EXHAUSTIVE testing of the pricing properties the SMT solver could not prove
/// @notice Requirements: SR1, FR1, MQ3.
///         Level: UNIT. Technique: exhaustive testing over a small domain.
///         Symbolic execution timed out on these two non-linear properties (see test/symbolic/PricingSymbolic.t.sol).
///         So we run the REAL contract on EVERY combination of dx, x, y in 1..32 (32,768 cases) and check each one.
///         On that domain this is a complete check, not a sample.
///         Why small numbers: rounding has its biggest relative effect when values are small (1 wei is about 3% of
///         32), so off-by-one and wrong-rounding-direction bugs are most likely to show up here. Large values are
///         covered by the differential fuzz test up to 2^100 (test/unit/Pricing.t.sol).
///         Limitation: it says nothing about overflow-sized inputs (see the overflow-ceiling unit test).
contract PricingExhaustiveTest is AMMTestBase {
    uint256 internal constant N = 32;

    /// @notice SR1 + FR1 for all 32,768 inputs: k never decreases, the fee never favours the trader, and the
    ///         output never empties the reserve.
    function test_Exhaustive_PricingPropertiesHoldForAllSmallInputs() public view {
        uint256 cases;
        for (uint256 dx = 1; dx <= N; dx++) {
            for (uint256 x = 1; x <= N; x++) {
                for (uint256 y = 1; y <= N; y++) {
                    uint256 out = amm.getAmountOut(dx, x, y);
                    assertGe((x + dx) * (y - out), x * y, "k decreased");
                    assertLe(out, (dx * y) / (x + dx), "fee favoured trader");
                    assertLt(out, y, "reserve emptied");
                    cases++;
                }
            }
        }
        assertEq(cases, N * N * N);
    }
}
