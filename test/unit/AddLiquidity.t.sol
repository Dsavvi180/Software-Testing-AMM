// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AMM} from "../../src/AMM.sol";
import {AMMTestBase} from "../utils/AMMTestBase.sol";

/// @title  Unit tests: addLiquidity
/// @notice Requirements: FR2 (first deposit), FR3 (later deposits are proportional), FR6 (events),
///         SEC3 (slippage + deadline), ROB1 (bad inputs).
///         Level: UNIT (one call on a fresh pool with well-behaved tokens).
///         Techniques:
///           - category-partition over the pool state {empty, initialised} and, for later deposits, the
///             branch taken {token1 is the excess, token0 is the excess}
///           - boundary value analysis on the MINIMUM_LIQUIDITY threshold, the slippage minimums and the
///             deadline
///         Why: the first deposit sets the price and the share scale for the life of the pool, and later
///         deposits must not shift value between LPs. Both are P2 requirements (test-plan.md §2).
contract AddLiquidityTest is AMMTestBase {
    /*//////////////////////////////////////////////////////////////
                         FIRST DEPOSIT (supply == 0)
    //////////////////////////////////////////////////////////////*/

    /// @notice FR2, boundary (on the threshold): sqrt(1000·1000) = 1000 = MINIMUM_LIQUIDITY → revert.
    ///         The code checks `root <= MINIMUM_LIQUIDITY`. This test would catch `<` written instead of `<=`.
    function test_FirstDeposit_RevertWhen_RootEqualsMinimum() public {
        vm.expectRevert(AMM.InsufficientLiquidity.selector);
        _add(alice, 1000, 1000);
    }

    /// @notice FR2, boundary (just above): sqrt(1001·1001) = 1001 → exactly 1 LP token to alice, 1000 locked.
    function test_FirstDeposit_RootJustAboveMinimum_MintsOneShare() public {
        uint256 liquidity = _add(alice, 1001, 1001);
        assertEq(liquidity, 1);
        assertEq(amm.balanceOf(DEAD), 1000);
        assertEq(amm.totalSupply(), 1001);
    }

    /// @notice FR2, error partition "one side empty": sqrt(0·x) = 0, so it must revert.
    ///         A pool with one empty side has no price.
    function test_FirstDeposit_RevertWhen_OneSideIsZero() public {
        vm.expectRevert(AMM.InsufficientLiquidity.selector);
        _add(alice, 0, 1000e18);
    }

    /// @notice FR2, valid partition "extreme ratio": the first depositor may choose ANY price
    ///         (here 1 wei of token0 = 1e18 wei of token1). sqrt keeps the share count independent of that.
    function test_FirstDeposit_ExtremeRatioIsAllowed() public {
        uint256 liquidity = _add(alice, 1, 1e18);
        assertEq(liquidity, Math.sqrt(1e18) - 1000);
        assertEq(amm.reserve0(), 1);
        assertEq(amm.reserve1(), 1e18);
    }

    /// @notice FR6: the event reports the real amounts and shares (indexers rely on this).
    function test_FirstDeposit_EmitsLiquidityAdded() public {
        uint256 expectedLiquidity = Math.sqrt(100e18 * 400e18) - 1000;
        vm.expectEmit(address(amm));
        emit AMM.LiquidityAdded(alice, 100e18, 400e18, expectedLiquidity);
        _add(alice, 100e18, 400e18);
    }

    /*//////////////////////////////////////////////////////////////
                         LATER DEPOSITS (supply > 0)
    //////////////////////////////////////////////////////////////*/

    /// @notice FR3, partition "exact ratio": both amounts are used and shares are exactly proportional.
    function test_LaterDeposit_ExactRatio_UsesBothAmounts() public {
        _add(alice, 100e18, 400e18); // supply = 200e18
        uint256 liquidity = _add(bob, 10e18, 40e18); // +10% of reserves → +10% of supply
        assertEq(liquidity, 20e18);
        assertEq(amm.reserve0(), 110e18);
        assertEq(amm.reserve1(), 440e18);
    }

    /// @notice FR3, partition "token0 is the excess" (the `else` branch). Bob offers far too much token0,
    ///         and only the amount matching his token1 is pulled.
    ///         Why: the existing development tests only covered the `if` branch (token1 in excess).
    function test_LaterDeposit_ExcessToken0_TakesOnlyRatioAmount() public {
        _add(alice, 100e18, 400e18); // price 1 : 4
        uint256 bob0Before = token0.balanceOf(bob);
        _add(bob, 1000e18, 200e18); // 200 B is worth only 50 A
        assertEq(bob0Before - token0.balanceOf(bob), 50e18);
    }

    /// @notice SEC3/FR3, boundary on amount1Min: a minimum EXACTLY equal to the amount used passes;
    ///         one wei more reverts. Catches `<=` vs `<` in the slippage check.
    function test_LaterDeposit_SlippageBoundary_Token1() public {
        _add(alice, 100e18, 400e18);
        vm.prank(bob);
        amm.addLiquidity(50e18, 1000e18, 0, 200e18, block.timestamp); // uses exactly 200e18 B → ok

        vm.prank(bob);
        vm.expectRevert(AMM.SlippageExceeded.selector);
        amm.addLiquidity(50e18, 1000e18, 0, 200e18 + 1, block.timestamp);
    }

    /// @notice SEC3/FR3, the same boundary for amount0Min, in the `else` branch.
    function test_LaterDeposit_SlippageBoundary_Token0() public {
        _add(alice, 100e18, 400e18);
        vm.prank(bob);
        amm.addLiquidity(1000e18, 200e18, 50e18, 0, block.timestamp); // uses exactly 50e18 A → ok

        vm.prank(bob);
        vm.expectRevert(AMM.SlippageExceeded.selector);
        amm.addLiquidity(1000e18, 200e18, 50e18 + 1, 0, block.timestamp);
    }

    /// @notice SEC3: BOTH minimums missed at once must revert.
    ///         Added after MUTATION TESTING: a mutant replacing `a < aMin || b < bMin` with `(a < aMin) != (b < bMin)`
    ///         (XOR) survived, because every earlier test broke only ONE minimum. XOR is false when both are broken,
    ///         so that mutant would let the deposit through. (Mutation run 1, survivor #5.)
    function test_LaterDeposit_RevertWhen_BothMinimumsMissed() public {
        _add(alice, 100e18, 400e18);
        vm.prank(bob);
        vm.expectRevert(AMM.SlippageExceeded.selector);
        amm.addLiquidity(50e18, 1000e18, 50e18 + 1, 200e18 + 1, block.timestamp);
    }

    /// @notice FR3, the TIE case: when rounding makes quote(amount0Desired) EXACTLY equal amount1Desired, the
    ///         specification takes the first branch (use all of amount0Desired).
    ///         Pool 3000 : 2000. Offering 5 token0 needs floor(5·2000/3000) = 3 token1, and 3 is offered.
    ///         First branch: (5, 3). The `else` branch would instead give (floor(3·3000/2000), 3) = (4, 3).
    ///         Added after MUTATION TESTING: changing `<=` to `<` survived (survivor #4), because no test had a
    ///         rounding tie. Observation: in a tie the depositor pays up to 1 token0-wei more for the same shares.
    ///         That wei goes to the pool (the LPs), consistent with "rounding favours the pool".
    function test_LaterDeposit_RoundingTieUsesFirstBranch() public {
        _add(alice, 3000, 2000); // sqrt(6e6) = 2449 > 1000
        uint256 bob0 = token0.balanceOf(bob);
        uint256 bob1 = token1.balanceOf(bob);
        _add(bob, 5, 3);
        assertEq(bob0 - token0.balanceOf(bob), 5);
        assertEq(bob1 - token1.balanceOf(bob), 3);
    }

    /// @notice SEC3, boundary on the deadline: `deadline == block.timestamp` is still valid, and one second
    ///         earlier has expired. Catches `>=` written instead of `>` in the `ensure` modifier.
    function test_DeadlineBoundary() public {
        vm.warp(1000);
        vm.prank(alice);
        amm.addLiquidity(100e18, 100e18, 0, 0, 1000); // deadline == now → ok

        vm.prank(bob);
        vm.expectRevert(AMM.Expired.selector);
        amm.addLiquidity(100e18, 100e18, 0, 0, 999);
    }

    /// @notice ROB1, error partition "deposit too small to earn a share". In a pool where one LP share is
    ///         worth a lot of token0, a tiny deposit would mint 0 shares, so it must revert rather than take
    ///         the tokens for nothing.
    function test_LaterDeposit_RevertWhen_SharesWouldRoundToZero() public {
        _add(alice, 1e27, 1e9); // supply = sqrt(1e36) = 1e18; 1 share = 1e9 wei of token0
        vm.expectRevert(AMM.InsufficientLiquidity.selector);
        _add(bob, 1e8, 1e9); // worth only 0.1 share → 0
    }

    /// @notice ROB1, error partition "zero amount on an initialised pool": quote() rejects it.
    function test_LaterDeposit_RevertWhen_Amount0Zero() public {
        _seed();
        vm.expectRevert(AMM.InsufficientAmount.selector);
        _add(bob, 0, 10e18);
    }

    /// @notice FR6: later-deposit event, with the trimmed amounts actually used.
    function test_LaterDeposit_EmitsLiquidityAdded() public {
        _add(alice, 100e18, 400e18);
        vm.expectEmit(address(amm));
        emit AMM.LiquidityAdded(bob, 50e18, 200e18, 100e18);
        _add(bob, 50e18, 1000e18);
    }
}
