// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {AMM} from "../../src/AMM.sol";
import {AMMTestBase} from "../utils/AMMTestBase.sol";

/// @title  Unit tests: swap
/// @notice Requirements: FR1 (pricing paid out correctly), SR1/SR3, SEC3 (slippage + deadline), FR6, ROB1.
///         Level: UNIT. Technique: category-partition over swap's four parameters:
///           tokenIn      ∈ {token0, token1, not in the pair}
///           amountIn     ∈ {0, output rounds to 0, normal, huge}
///           amountOutMin ∈ {0, exactly the output, output + 1}
///           deadline     ∈ {past, now, future}
///         plus "pool empty". Boundary value analysis is used where a comparison decides the outcome.
///         Why: swap is the function attackers call most. Each category of misuse must be rejected cleanly.
contract SwapTest is AMMTestBase {
    /// @notice FR1, partition tokenIn = token1 (the reverse direction). The development tests only checked
    ///         token0 → token1 by example. A bug that swaps the reserve order for one direction would be caught
    ///         here.
    function test_Swap_Token1ForToken0_MatchesFormula() public {
        _add(alice, 100e18, 400e18); // unequal reserves so a reserve mix-up shows
        uint256 expected = amm.getAmountOut(40e18, 400e18, 100e18); // selling token1: reserveIn = reserve1
        uint256 out = _swap(trader, address(token1), 40e18);
        assertEq(out, expected);
        assertEq(amm.reserve0(), 100e18 - expected);
        assertEq(amm.reserve1(), 440e18);
    }

    /// @notice SEC3, boundary: amountOutMin EXACTLY equal to the output passes (the +1 case is in
    ///         test/AMM.t.sol). Catches a slippage check written as `<=` instead of `<`.
    function test_Swap_SlippageBoundary_ExactMinimumPasses() public {
        _seed();
        uint256 expected = amm.getAmountOut(10e18, 1000e18, 1000e18);
        vm.prank(trader);
        assertEq(amm.swap(address(token0), 10e18, expected, block.timestamp), expected);
    }

    /// @notice SEC3, boundary: deadline == now is still valid (the past case is in test/AMM.t.sol).
    function test_Swap_DeadlineEqualToNowPasses() public {
        _seed();
        vm.warp(5000);
        vm.prank(trader);
        amm.swap(address(token0), 10e18, 0, 5000);
    }

    /// @notice ROB1, error partition amountIn = 0.
    function test_RevertWhen_SwapZeroAmount() public {
        _seed();
        vm.prank(trader);
        vm.expectRevert(AMM.InsufficientAmount.selector);
        amm.swap(address(token0), 0, 0, block.timestamp);
    }

    /// @notice ROB1, error partition "output rounds to 0": 1 wei in a 1000/1000 pool buys nothing. The swap must
    ///         revert, so the trader does not hand over tokens for 0 in return, even with amountOutMin = 0.
    function test_RevertWhen_SwapOutputRoundsToZero() public {
        _seed();
        uint256 before = token0.balanceOf(trader);
        vm.prank(trader);
        vm.expectRevert(AMM.InsufficientAmount.selector);
        amm.swap(address(token0), 1, 0, block.timestamp);
        assertEq(token0.balanceOf(trader), before); // reverted: nothing lost
    }

    /// @notice ROB1/SEC: a zero-amount swap must revert EVEN IF a donation is sitting in the pool.
    ///         Added after MUTATION TESTING: deleting the `amountIn == 0` check survived (survivor #13), because
    ///         with an empty "surplus" getAmountOut(0) reverts anyway. With a donation present, the mutant lets
    ///         anyone claim it for FREE with a 0-token swap. So the check is NOT redundant. (A 1-wei swap can still
    ///         claim it; that is finding F-02.)
    function test_RevertWhen_SwapZeroAmountEvenWithDonationPresent() public {
        _seed();
        vm.prank(attacker);
        token0.transfer(address(amm), 10e18);
        vm.prank(trader);
        vm.expectRevert(AMM.InsufficientAmount.selector);
        amm.swap(address(token0), 0, 0, block.timestamp);
    }

    /// @notice ROB1, foreign token with the HIGHEST possible address.
    ///         Added after MUTATION TESTING: mutants replacing `tokenIn == token0` with `>=`, and `tokenIn != token1`
    ///         with `<`, survived (survivors #15, #16), because the only foreign address tested (0xBEEF) is SMALLER
    ///         than both tokens. The tests had a hidden assumption about address ORDER. Against these mutants, a
    ///         high foreign address would be treated as token0 or token1 and the swap would go through.
    function test_RevertWhen_SwapTokenWithHighestAddress() public {
        _seed();
        vm.prank(trader);
        vm.expectRevert(AMM.InvalidToken.selector);
        amm.swap(address(type(uint160).max), 10e18, 0, block.timestamp);
    }

    /// @notice FR1: swapping works whichever token has the lower ADDRESS. The same pair is deployed in the opposite
    ///         order and both directions are checked. Removes the address-order assumption found by mutation testing.
    function test_Swap_IndependentOfTokenAddressOrder() public {
        AMM reversed = new AMM(token1, token0); // token0 of this pool is our token1
        vm.startPrank(trader);
        token0.approve(address(reversed), type(uint256).max);
        token1.approve(address(reversed), type(uint256).max);
        reversed.addLiquidity(100e18, 400e18, 0, 0, block.timestamp); // 100 token1 : 400 token0
        uint256 out0 = reversed.swap(address(token0), 40e18, 0, block.timestamp);
        assertEq(out0, reversed.getAmountOut(40e18, 400e18, 100e18));
        uint256 out1 = reversed.swap(address(token1), 10e18, 0, block.timestamp);
        assertEq(out1, reversed.getAmountOut(10e18, 100e18 - out0, 440e18));
        vm.stopPrank();
    }

    /// @notice ROB1, error partition tokenIn = address(0) (the foreign-token case is in test/AMM.t.sol).
    function test_RevertWhen_SwapZeroAddressToken() public {
        _seed();
        vm.prank(trader);
        vm.expectRevert(AMM.InvalidToken.selector);
        amm.swap(address(0), 10e18, 0, block.timestamp);
    }

    /// @notice ROB1, partition "pool empty": there is no price before the first deposit, so a swap must revert,
    ///         and the trader's tokens (pulled before pricing) come back because the whole transaction reverts.
    function test_RevertWhen_SwapBeforeAnyLiquidity() public {
        vm.prank(trader);
        vm.expectRevert(AMM.InsufficientLiquidity.selector);
        amm.swap(address(token0), 10e18, 0, block.timestamp);
        assertEq(token0.balanceOf(address(amm)), 0);
    }

    /// @notice SR3, partition "huge": selling a million times the pool's reserve still cannot empty the other
    ///         side. The price just gets extremely bad.
    function test_Swap_HugeTradeNeverEmptiesPool() public {
        _seed();
        uint256 out = _swap(trader, address(token0), 1_000_000_000e18);
        assertLt(out, 1000e18);
        assertGt(amm.reserve1(), 0);
    }

    /// @notice FR6: the Swap event reports the amount RECEIVED and the amount paid out.
    function test_Swap_EmitsSwapEvent() public {
        _seed();
        uint256 expected = amm.getAmountOut(10e18, 1000e18, 1000e18);
        vm.expectEmit(address(amm));
        emit AMM.Swap(trader, address(token0), 10e18, expected);
        _swap(trader, address(token0), 10e18);
    }

    /// @notice Records a design behaviour (review finding F-02): tokens sent directly to the pool are credited to
    ///         the NEXT swapper, because swap measures `balance − reserve`. Here a 1-wei swap gets the price of
    ///         1 wei + a 10-token donation. This harms only the donor (LPs still gain; SR2 holds). It is
    ///         documented so integrators never send tokens to the pool before calling swap in a separate
    ///         transaction.
    function test_Swap_DonationIsCreditedToNextSwapper() public {
        _seed();
        vm.prank(attacker);
        token0.transfer(address(amm), 10e18); // "donation", or a mistaken direct transfer
        uint256 out = _swap(trader, address(token0), 1);
        assertEq(out, amm.getAmountOut(10e18 + 1, 1000e18, 1000e18));
    }
}
