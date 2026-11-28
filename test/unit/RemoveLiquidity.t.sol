// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {AMM} from "../../src/AMM.sol";
import {AMMTestBase} from "../utils/AMMTestBase.sol";

/// @title  Unit tests: removeLiquidity
/// @notice Requirements: FR4 (pro-rata withdrawal), MQ3 (rounds in the pool's favour), SR3 (the pool is never
///         emptied), SEC3 (slippage + deadline), FR6 (events), ROB1.
///         Level: UNIT. Techniques:
///           - category-partition over the amount withdrawn {0, dust, partial, all own shares, more than own}
///           - boundary value analysis on the slippage minimums and the dust threshold (1 wei → 0, 2 wei → 1)
///         Why: this is the only way LPs get their funds back. Paying too much drains the other LPs; paying too
///         little loses the leaver's funds.
contract RemoveLiquidityTest is AMMTestBase {
    /// @notice FR4, partition "partial": burning 25% of the supply returns exactly 25% of each reserve.
    function test_PartialRemoval_IsProRata() public {
        _seed(); // 1000/1000, supply 1000e18
        (uint256 out0, uint256 out1) = _remove(alice, 250e18);
        assertEq(out0, 250e18);
        assertEq(out1, 250e18);
    }

    /// @notice MQ3, rounding direction: 3 LP-wei of a 100/400 pool (supply 200) is worth 1.5 / 6 token-wei.
    ///         The 1.5 must round DOWN to 1. Rounding up, repeated over many withdrawals, would drain the pool.
    function test_Removal_RoundsDownInPoolsFavour() public {
        _add(alice, 100e18, 400e18);
        (uint256 out0, uint256 out1) = _remove(alice, 3);
        assertEq(out0, 1); // 1.5 → 1
        assertEq(out1, 6);
    }

    /// @notice ROB1, boundary on dust: 1 LP-wei is worth 0.5 token0-wei, which rounds to 0, so it reverts
    ///         rather than burning shares for nothing. 2 LP-wei is worth exactly 1, so it succeeds.
    function test_Removal_DustBoundary() public {
        _add(alice, 100e18, 400e18);
        vm.expectRevert(AMM.InsufficientLiquidity.selector);
        _remove(alice, 1);
        (uint256 out0,) = _remove(alice, 2);
        assertEq(out0, 1);
    }

    /// @notice ROB1, the same dust boundary on the TOKEN1 side: in a 400/100 pool, 1 LP-wei is worth 2 token0-wei
    ///         but 0.5 → 0 token1-wei, so it must revert.
    ///         Added after MUTATION TESTING: a mutant deleting the `amount1 == 0` check survived (survivor #10),
    ///         because the earlier dust test only ever made amount0 zero.
    function test_Removal_DustBoundary_Token1Side() public {
        _add(alice, 400e18, 100e18);
        vm.expectRevert(AMM.InsufficientLiquidity.selector);
        _remove(alice, 1);
    }

    /// @notice SEC3: both minimums missed at once must revert. Added after mutation testing (XOR mutant, survivor
    ///         #12): earlier tests only broke one minimum at a time.
    function test_RevertWhen_BothMinimumsMissed() public {
        _seed();
        vm.prank(alice);
        vm.expectRevert(AMM.SlippageExceeded.selector);
        amm.removeLiquidity(100e18, 100e18 + 1, 100e18 + 1, block.timestamp);
    }

    /// @notice ROB1, error partition "zero".
    function test_RevertWhen_RemoveZero() public {
        _seed();
        vm.expectRevert(AMM.InsufficientLiquidity.selector);
        _remove(alice, 0);
    }

    /// @notice ROB1, boundary: withdrawing your whole balance works; one wei more reverts in OpenZeppelin's _burn.
    ///         Why: nobody may burn shares they do not own.
    function test_RemoveBalanceBoundary() public {
        uint256 liquidity = _seed();
        uint256 snap = vm.snapshotState();
        _remove(alice, liquidity); // exactly the balance → ok
        vm.revertToState(snap);

        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, liquidity, liquidity + 1)
        );
        _remove(alice, liquidity + 1);
    }

    /// @notice SR3: the last real LP can leave, but the 1000 locked shares keep a small, non-zero reserve, so the
    ///         pool can never return to the "empty" state the inflation attack needs.
    function test_LastLPExits_PoolNeverEmpties() public {
        uint256 liquidity = _seed();
        _remove(alice, liquidity);
        assertEq(amm.totalSupply(), 1000);
        assertEq(amm.reserve0(), 1000); // 1000 · 1000e18 / 1000e18
        assertEq(amm.reserve1(), 1000);
    }

    /// @notice SEC3, boundary on the minimums: exactly the amount out passes, and +1 reverts (each side).
    function test_SlippageBoundary() public {
        _seed();
        vm.startPrank(alice);
        amm.removeLiquidity(100e18, 100e18, 100e18, block.timestamp); // exact → ok
        vm.expectRevert(AMM.SlippageExceeded.selector);
        amm.removeLiquidity(100e18, 100e18 + 1, 0, block.timestamp);
        vm.expectRevert(AMM.SlippageExceeded.selector);
        amm.removeLiquidity(100e18, 0, 100e18 + 1, block.timestamp);
        vm.stopPrank();
    }

    /// @notice SEC3: an expired deadline reverts.
    function test_RevertWhen_DeadlinePassed() public {
        _seed();
        vm.warp(1000);
        vm.prank(alice);
        vm.expectRevert(AMM.Expired.selector);
        amm.removeLiquidity(100e18, 0, 0, 999);
    }

    /// @notice FR6: the event reports the amounts actually sent.
    function test_EmitsLiquidityRemoved() public {
        _seed();
        vm.expectEmit(address(amm));
        emit AMM.LiquidityRemoved(alice, 250e18, 250e18, 250e18);
        _remove(alice, 250e18);
    }
}
