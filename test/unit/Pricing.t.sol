// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {stdError} from "forge-std/StdError.sol";
import {AMM} from "../../src/AMM.sol";
import {AMMTestBase} from "../utils/AMMTestBase.sol";

/// @title  Unit tests: the pricing functions getAmountOut and quote
/// @notice Requirements: FR1 (swap pricing), MQ3 (precision and rounding direction), ROB1 (bad inputs).
///         Level: UNIT. Both functions are `pure`, so they can be checked exactly and in isolation.
///         Every other feature depends on them, so a bug here would spread everywhere.
///         Techniques:
///           - example-based (hand-computed values)
///           - boundary value analysis (smallest input that pays out; overflow ceiling)
///           - category-partition (zero / tiny / normal / huge inputs)
///           - property-based fuzzing
///         See docs/testing/test-approaches.md B1–B4.
contract PricingTest is AMMTestBase {
    /*//////////////////////////////////////////////////////////////
                         getAmountOut: EXAMPLES
    //////////////////////////////////////////////////////////////*/

    /// @notice FR1, example: pool 1000/1000, sell 10 → 9.871580343970612988.
    ///         Why: a hand-computed value is the clearest evidence the formula matches the specification.
    ///         It is lower than 10 because of the 0.3% fee AND price impact.
    function test_getAmountOut_KnownValue() public view {
        assertEq(amm.getAmountOut(10e18, 1000e18, 1000e18), 9_871_580_343_970_612_988);
    }

    /// @notice FR1/MQ3, boundary: the smallest input that pays out anything.
    ///         In a 1000/1000 pool, 1 wei in rounds DOWN to 0 out, while 2 wei in gives 1 wei out.
    ///         Why: tests the exact rounding edge. Rounding up here would hand out free tokens.
    function test_getAmountOut_BoundaryOfZeroOutput() public view {
        assertEq(amm.getAmountOut(1, 1000e18, 1000e18), 0);
        assertEq(amm.getAmountOut(2, 1000e18, 1000e18), 1);
    }

    /*//////////////////////////////////////////////////////////////
                       getAmountOut: ERROR CLASSES
    //////////////////////////////////////////////////////////////*/

    /// @notice ROB1, error partition "zero input": must revert, not return 0.
    function test_RevertWhen_getAmountOut_ZeroInput() public {
        vm.expectRevert(AMM.InsufficientAmount.selector);
        amm.getAmountOut(0, 1000e18, 1000e18);
    }

    /// @notice ROB1, error partition "empty pool": no price exists, so it must revert rather than divide by
    ///         zero or return a meaningless value. Both sides are checked separately (two partitions).
    function test_RevertWhen_getAmountOut_EmptyReserve() public {
        vm.expectRevert(AMM.InsufficientLiquidity.selector);
        amm.getAmountOut(1e18, 0, 1000e18);
        vm.expectRevert(AMM.InsufficientLiquidity.selector);
        amm.getAmountOut(1e18, 1000e18, 0);
    }

    /// @notice ROB1/MQ3, boundary: the OVERFLOW CEILING, the largest input the formula can price.
    ///         The numerator amountIn·997·reserveOut must fit in 256 bits. At the ceiling it works; one wei
    ///         above, Solidity's checked arithmetic reverts (panic 0x11). It never wraps round to a wrong price.
    ///         Why it matters: proves overflow fails SAFELY. For a 1000-token pool the ceiling is about 1.2e32
    ///         tokens, far beyond any real supply, so the limit has no practical effect (recorded in results.md).
    function test_getAmountOut_OverflowCeiling() public {
        uint256 reserve = 1000e18;
        uint256 ceiling = (type(uint256).max / reserve) / 997;

        uint256 out = amm.getAmountOut(ceiling, reserve, reserve);
        assertLt(out, reserve); // even an absurd trade cannot empty the pool

        vm.expectRevert(stdError.arithmeticError);
        amm.getAmountOut(ceiling + 1, reserve, reserve);
    }

    /*//////////////////////////////////////////////////////////////
                    getAmountOut: PROPERTIES (FUZZED)
    //////////////////////////////////////////////////////////////*/

    /// @notice MQ3, property: the output is EXACTLY the rounded-down value of the formula, never above it and
    ///         less than 1 wei below it. With d = 1000·x + 997·dx:   out·d ≤ 997·dx·y < (out + 1)·d.
    ///         Inputs go up to 2^100 (about 1.3e30), above any realistic reserve and below the overflow ceiling.
    ///         Why: shows ZERO rounding error across the input space, and that rounding always favours the pool.
    function testFuzz_getAmountOut_IsExactFloor(uint256 dx, uint256 x, uint256 y) public view {
        dx = bound(dx, 1, 2 ** 100);
        x = bound(x, 1, 2 ** 100);
        y = bound(y, 1, 2 ** 100);
        uint256 out = amm.getAmountOut(dx, x, y);
        uint256 d = 1000 * x + 997 * dx;
        assertLe(out * d, 997 * dx * y); // not rounded up
        assertGt((out + 1) * d, 997 * dx * y); // not rounded down by more than 1
    }

    /// @notice FR1/SR3, property: no trade, however large, can take the whole output reserve.
    ///         Why: if output could equal the reserve, one trade could empty the pool and break it forever.
    function testFuzz_getAmountOut_NeverEmptiesReserve(uint256 dx, uint256 x, uint256 y) public view {
        dx = bound(dx, 1, 2 ** 100);
        x = bound(x, 1, 2 ** 100);
        y = bound(y, 1, 2 ** 100);
        assertLt(amm.getAmountOut(dx, x, y), y);
    }

    /// @notice FR1, property: paying more never gets you less (output never decreases as input grows).
    ///         Why: a non-monotonic price would let traders get more by splitting or merging trades.
    function testFuzz_getAmountOut_MonotonicInInput(uint256 dx1, uint256 dx2, uint256 x, uint256 y) public view {
        x = bound(x, 1, 2 ** 100);
        y = bound(y, 1, 2 ** 100);
        dx1 = bound(dx1, 1, 2 ** 100);
        dx2 = bound(dx2, dx1, 2 ** 100); // dx2 >= dx1
        assertLe(amm.getAmountOut(dx1, x, y), amm.getAmountOut(dx2, x, y));
    }

    /// @notice FR1, property: the fee never works in the trader's favour. Output with the fee ≤ output without.
    ///         Why: catches a fee constant applied the wrong way round (e.g. 1003/1000).
    function testFuzz_getAmountOut_FeeNeverFavoursTrader(uint256 dx, uint256 x, uint256 y) public view {
        dx = bound(dx, 1, 2 ** 100);
        x = bound(x, 1, 2 ** 100);
        y = bound(y, 1, 2 ** 100);
        uint256 noFeeOut = (dx * y) / (x + dx);
        assertLe(amm.getAmountOut(dx, x, y), noFeeOut);
    }

    /// @notice SR1, property: pricing alone already guarantees k does not decrease, (x + dx)(y − out) ≥ x·y.
    ///         Why: this is the constant-product rule itself. The k check inside swap() is then a second line of
    ///         defence, not the only one.
    function testFuzz_getAmountOut_PreservesK(uint256 dx, uint256 x, uint256 y) public view {
        dx = bound(dx, 1, 2 ** 100);
        x = bound(x, 1, 2 ** 100);
        y = bound(y, 1, 2 ** 100);
        uint256 out = amm.getAmountOut(dx, x, y);
        assertGe((x + dx) * (y - out), x * y);
    }

    /*//////////////////////////////////////////////////////////////
                                  quote
    //////////////////////////////////////////////////////////////*/

    /// @notice FR3, example: in a 1 : 4 pool, 50 of token A is worth 200 of token B.
    function test_quote_KnownValue() public view {
        assertEq(amm.quote(50e18, 100e18, 400e18), 200e18);
    }

    /// @notice MQ3, rounding direction: 1.5 → 1 and 0.67 → 0 (always DOWN).
    ///         Why: quote decides how much a depositor must supply. Rounding up would over-charge them.
    function test_quote_RoundsDown() public view {
        assertEq(amm.quote(3, 2, 1), 1); // 1.5 → 1
        assertEq(amm.quote(1, 3, 2), 0); // 0.67 → 0
    }

    /// @notice ROB1, error partition "zero amount".
    function test_RevertWhen_quote_ZeroAmount() public {
        vm.expectRevert(AMM.InsufficientAmount.selector);
        amm.quote(0, 100e18, 400e18);
    }

    /// @notice ROB1, error partition "zero reserveA". Records CURRENT behaviour: a raw division-by-zero panic
    ///         (0x12) instead of a descriptive custom error.
    ///         This is review finding F-01 (docs/testing/review.md). It is unreachable through addLiquidity
    ///         (reserves are never 0 once supply > 0), but quote() is public, so integrators can hit it.
    ///         The `fixes` branch changes this test-first (TDD): this test is replaced by one expecting
    ///         InsufficientLiquidity, it fails (red), and the fix makes it pass (green).
    function test_quote_ZeroReserveA_PanicsWithDivisionByZero() public {
        vm.expectRevert(stdError.divisionError);
        amm.quote(1e18, 0, 400e18);
    }

    /// @notice MQ3, property: quote is EXACTLY the floor, never above the true value and less than 1 wei below.
    function testFuzz_quote_IsExactFloor(uint256 amountA, uint256 reserveA, uint256 reserveB) public view {
        amountA = bound(amountA, 1, 2 ** 100);
        reserveA = bound(reserveA, 1, 2 ** 100);
        reserveB = bound(reserveB, 0, 2 ** 100);
        uint256 q = amm.quote(amountA, reserveA, reserveB);
        assertLe(q * reserveA, amountA * reserveB); // not rounded up
        assertGt((q + 1) * reserveA, amountA * reserveB); // not rounded down by more than 1
    }
}
