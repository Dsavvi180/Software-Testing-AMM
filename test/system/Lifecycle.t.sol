// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AMMTestBase} from "../utils/AMMTestBase.sol";

/// @title  System test: the full life of a pool, with several LPs and a trader
/// @notice Requirements: FR4 (withdrawals include fees), SR2 (LP value grows), SR3 (the pool never empties),
///         LIV1 (every LP can exit).
///         Level: SYSTEM. This is the story a stakeholder cares about: "if I provide liquidity, do I get my money
///         back plus the trading fees, and does joining earlier earn more?"
///         Technique: end-to-end scenario testing. Fee accrual only exists as the RESULT of many swaps followed by
///         a withdrawal, so no unit test can show it.
contract LifecycleTest is AMMTestBase {
    /// @dev Trader does `rounds` round trips (token0 → token1 → token0) of 100 tokens, generating fees.
    function _churn(uint256 rounds) internal {
        for (uint256 i = 0; i < rounds; i++) {
            uint256 got = _swap(trader, address(token0), 100e18);
            _swap(trader, address(token1), got);
        }
    }

    /// @notice LP value is measured as the geometric mean sqrt(amount0 · amount1). This is the standard
    ///         price-neutral measure of a constant-product position, so it does not depend on the final price.
    ///         Growth = value out ÷ value in (scaled by 1e18, so 1e18 means "broke even").
    function _growth(uint256 in0, uint256 in1, uint256 out0, uint256 out1) internal pure returns (uint256) {
        return (Math.sqrt(out0 * out1) * 1e18) / Math.sqrt(in0 * in1);
    }

    /// @notice Two LPs, two trading phases. Alice is present for both phases, Bob only for the second. Expected:
    ///         - both end with MORE value than they put in (they earned fees)
    ///         - Alice's growth exceeds Bob's (she earned fees for longer)
    ///         - after both exit, only the 1000 locked shares remain and the reserves are non-zero
    function test_Lifecycle_LPsEarnFees_EarlierLPEarnsMore() public {
        uint256 aliceLiquidity = _add(alice, 1000e18, 1000e18);
        _churn(20);

        // Bob joins at the CURRENT ratio (which has drifted slightly because of fees).
        uint256 bob1 = amm.quote(1000e18, amm.reserve0(), amm.reserve1());
        uint256 bobLiquidity = _add(bob, 1000e18, bob1);
        _churn(20);

        (uint256 a0, uint256 a1) = _remove(alice, aliceLiquidity);
        (uint256 b0, uint256 b1) = _remove(bob, bobLiquidity);

        uint256 aliceGrowth = _growth(1000e18, 1000e18, a0, a1);
        uint256 bobGrowth = _growth(1000e18, bob1, b0, b1);
        emit log_named_decimal_uint("Alice growth (x)", aliceGrowth, 18);
        emit log_named_decimal_uint("Bob growth   (x)", bobGrowth, 18);

        assertGt(aliceGrowth, 1e18, "Alice did not earn fees");
        assertGt(bobGrowth, 1e18, "Bob did not earn fees");
        assertGt(aliceGrowth, bobGrowth, "earlier LP should earn more");

        assertEq(amm.totalSupply(), 1000, "only the locked shares remain");
        assertGt(amm.reserve0(), 0);
        assertGt(amm.reserve1(), 0);
    }
}
