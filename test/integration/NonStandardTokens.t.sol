// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {AMM} from "../../src/AMM.sol";
import {CommitRevealSwap} from "../../src/CommitRevealSwap.sol";
import {MockERC20} from "../AMM.t.sol";
import {FeeOnTransferToken} from "../mocks/FeeOnTransferToken.sol";
import {FeeOnTopToken} from "../mocks/FeeOnTopToken.sol";
import {RebasingToken} from "../mocks/RebasingToken.sol";
import {stdError} from "forge-std/StdError.sol";
import {NoReturnToken} from "../mocks/NoReturnToken.sol";
import {ReturnsFalseToken} from "../mocks/ReturnsFalseToken.sol";

/// @title  Integration tests: the AMM and CommitRevealSwap with NON-STANDARD ERC-20 tokens
/// @notice Requirements: SEC4 (non-standard tokens handled safely), FR6 (events report the real amounts),
///         SR1 (reserves == balances).
///         Level: INTEGRATION. This tests the boundary between our contracts and token contracts we do not
///         control. Technique: scaffolding with deliberately "weird" token mocks (test/mocks/), one per
///         real-world behaviour that has broken AMMs before.
///         Why: ERC-20 is loosely followed in practice. A pool can be listed with ANY token, so it must stay
///         correct (or fail safely) whatever the token does. Unit tests with well-behaved mocks cannot show this.
contract NonStandardTokensTest is Test {
    address internal alice = makeAddr("alice");
    address internal trader = makeAddr("trader");

    /// @dev Deploys a pool of `weird` (token0) and a standard MockERC20 (token1), funds alice and the trader,
    ///      and has alice seed 1000 / 1000. Returns the pool and token1.
    function _poolWith(address weird) internal returns (AMM pool, MockERC20 normal) {
        normal = new MockERC20("Normal", "NRM");
        pool = new AMM(IERC20(weird), normal);
        address[2] memory users = [alice, trader];
        for (uint256 i = 0; i < 2; i++) {
            (bool ok,) = weird.call(abi.encodeWithSignature("mint(address,uint256)", users[i], 1_000_000e18));
            require(ok);
            normal.mint(users[i], 1_000_000e18);
            vm.startPrank(users[i]);
            (ok,) = weird.call(abi.encodeWithSignature("approve(address,uint256)", address(pool), type(uint256).max));
            require(ok);
            normal.approve(address(pool), type(uint256).max);
            vm.stopPrank();
        }
        vm.prank(alice);
        pool.addLiquidity(1000e18, 1000e18, 0, 0, block.timestamp);
    }

    function _assertReservesMatchBalances(AMM pool) internal view {
        assertEq(pool.reserve0(), pool.token0().balanceOf(address(pool)), "reserve0 != balance");
        assertEq(pool.reserve1(), pool.token1().balanceOf(address(pool)), "reserve1 != balance");
    }

    /*//////////////////////////////////////////////////////////////
                FEE-ON-TRANSFER (deflationary) TOKEN
    //////////////////////////////////////////////////////////////*/

    /// @notice SEC4/FR6: a 1000-token deposit of a 1%-fee token delivers only 990. The pool must credit 990
    ///         (shares, reserves AND the event), not the 1000 requested. Crediting 1000 would mint shares
    ///         backed by tokens the pool does not hold, and the last LP to leave would be unable to withdraw.
    function test_FeeOnTransfer_DepositCreditsOnlyWhatArrived() public {
        FeeOnTransferToken fee = new FeeOnTransferToken();
        MockERC20 normal = new MockERC20("Normal", "NRM");
        AMM pool = new AMM(fee, normal);
        fee.mint(alice, 1000e18);
        normal.mint(alice, 1000e18);
        vm.startPrank(alice);
        fee.approve(address(pool), type(uint256).max);
        normal.approve(address(pool), type(uint256).max);

        uint256 expectedLiquidity = Math.sqrt(990e18 * 1000e18) - 1000;
        vm.expectEmit(address(pool));
        emit AMM.LiquidityAdded(alice, 990e18, 1000e18, expectedLiquidity);
        uint256 liquidity = pool.addLiquidity(1000e18, 1000e18, 0, 0, block.timestamp);
        vm.stopPrank();

        assertEq(liquidity, expectedLiquidity);
        assertEq(pool.reserve0(), 990e18);
        _assertReservesMatchBalances(pool);
    }

    /// @notice SEC4: selling a fee-on-transfer token is priced on the 99% that ARRIVED. Pricing on the full
    ///         amount would pay out for tokens never received, so k would fall and LPs would lose.
    function test_FeeOnTransfer_SwapInIsPricedOnReceivedAmount() public {
        FeeOnTransferToken fee = new FeeOnTransferToken();
        (AMM pool,) = _poolWith(address(fee));
        uint256 r0 = pool.reserve0();
        uint256 r1 = pool.reserve1();

        vm.prank(trader);
        uint256 out = pool.swap(address(fee), 10e18, 0, block.timestamp);

        assertEq(out, pool.getAmountOut(9.9e18, r0, r1)); // 10 − 1% fee
        _assertReservesMatchBalances(pool);
        assertGe(pool.reserve0() * pool.reserve1(), r0 * r1); // k did not fall
    }

    /// @notice SEC4: buying a fee-on-transfer token. The trader receives 1% less than amountOut (the token's
    ///         fee, not the pool's fault), but the pool's own books stay exact.
    function test_FeeOnTransfer_SwapOutKeepsPoolConsistent() public {
        FeeOnTransferToken fee = new FeeOnTransferToken();
        (AMM pool, MockERC20 normal) = _poolWith(address(fee));
        uint256 before = fee.balanceOf(trader);

        vm.prank(trader);
        uint256 out = pool.swap(address(normal), 10e18, 0, block.timestamp);

        assertEq(fee.balanceOf(trader) - before, out - out / 100); // trader receives 99%
        _assertReservesMatchBalances(pool);
    }

    /// @notice SEC4: withdrawing from a fee-on-transfer pool keeps reserves == balances.
    function test_FeeOnTransfer_WithdrawalKeepsPoolConsistent() public {
        FeeOnTransferToken fee = new FeeOnTransferToken();
        (AMM pool,) = _poolWith(address(fee));
        uint256 liquidity = pool.balanceOf(alice);
        vm.prank(alice);
        pool.removeLiquidity(liquidity / 2, 0, 0, block.timestamp);
        _assertReservesMatchBalances(pool);
    }

    /// @notice SEC4, documented limitation of CommitRevealSwap: with a fee-on-transfer input token, the wrapper
    ///         receives only 99% but asks the AMM to pull 100%, so the reveal REVERTS. It is safe (nothing is lost
    ///         and the trader keeps their tokens) but unsupported. This test pins down that it fails SAFELY.
    function test_FeeOnTransfer_CommitRevealRevertsSafely() public {
        FeeOnTransferToken fee = new FeeOnTransferToken();
        (AMM pool,) = _poolWith(address(fee));
        CommitRevealSwap crs = new CommitRevealSwap(pool);
        vm.prank(trader);
        fee.approve(address(crs), type(uint256).max);

        uint256 deadline = block.timestamp + 1 hours;
        bytes32 c = crs.getCommitment(address(fee), 10e18, 0, deadline, "salt");
        vm.prank(trader);
        crs.commit(c);
        vm.roll(block.number + 1);

        uint256 before = fee.balanceOf(trader);
        vm.prank(trader);
        // The wrapper holds 9.9 but the AMM pulls 10. The mock first burns the 0.1 fee from the wrapper
        // (9.9 → 9.8), then fails to move the remaining 9.9, so OpenZeppelin reports (9.8 held, 9.9 needed).
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(crs), 9.8e18, 9.9e18)
        );
        crs.reveal(address(fee), 10e18, 0, deadline, "salt");
        assertEq(fee.balanceOf(trader), before); // fully reverted
    }

    /*//////////////////////////////////////////////////////////////
       FEE-ON-TOP TOKEN (the sender pays extra; added after coverage)
    //////////////////////////////////////////////////////////////*/

    /// @notice Defence in depth, the KInvariantViolated branch. Coverage showed it never ran. With this token as
    ///         the OUTPUT, the pool pays `out` and also loses an extra 1% burn, so k would fall. The final k check
    ///         in swap() must catch this and revert the whole trade, protecting LPs.
    ///         This is the only test that reaches that branch (docs/testing/results.md, coverage).
    function test_FeeOnTop_KCheckBlocksSwapThatWouldLowerK() public {
        FeeOnTopToken fot = new FeeOnTopToken();
        (AMM pool, MockERC20 normal) = _poolWith(address(fot));

        vm.prank(trader);
        vm.expectRevert(AMM.KInvariantViolated.selector);
        pool.swap(address(normal), 10e18, 0, block.timestamp);
    }

    /// @notice The defect found by closing the coverage gap (docs/testing/review.md). removeLiquidity has NO k check, so with this token every
    ///         withdrawal also burns 1% of the payout from the POOL, and the remaining LPs lose value. Requirement
    ///         SR2 is violated, but ONLY for this exotic token type. The invariant suite cannot find this, because
    ///         its handler uses well-behaved MockERC20s (a limitation of mocks, recorded in results.md).
    function test_FeeOnTop_WithdrawalLeaksValueFromRemainingLPs() public {
        FeeOnTopToken fot = new FeeOnTopToken();
        (AMM pool,) = _poolWith(address(fot));
        vm.prank(trader);
        pool.addLiquidity(1000e18, 1000e18, 0, 0, block.timestamp);

        uint256 aliceShares = pool.balanceOf(alice);
        uint256 aliceClaim0Before = (aliceShares * pool.reserve0()) / pool.totalSupply();

        uint256 traderShares = pool.balanceOf(trader);
        vm.prank(trader);
        pool.removeLiquidity(traderShares, 0, 0, block.timestamp);

        uint256 aliceClaim0After = (aliceShares * pool.reserve0()) / pool.totalSupply();
        assertLt(aliceClaim0After, aliceClaim0Before, "expected leak: remaining LP lost token0");
    }

    /*//////////////////////////////////////////////////////////////
          REBASING TOKEN (balances shrink without a transfer)
    //////////////////////////////////////////////////////////////*/

    /// @notice Records the behaviour with a rebasing token. After a negative rebase the pool holds 999 but still records 1000.
    ///         The AMM credits `balance − reserve`, so the NEXT user to send this token silently PAYS THE DEFICIT:
    ///         - an input SMALLER than the deficit makes the subtraction underflow, so the call reverts (panic 0x11)
    ///         - a larger input succeeds, but is credited only (input − deficit): 10 in is priced as 9
    ///         The pool and its LPs are made whole at that user's expense, so rebasing tokens are documented as
    ///         unsupported.
    ///         (First version of this test expected EVERY swap to revert; it failed and revealed this more subtle
    ///         behaviour.)
    function test_NegativeRebase_NextTraderPaysTheDeficit() public {
        RebasingToken reb = new RebasingToken();
        (AMM pool,) = _poolWith(address(reb));
        reb.rebaseDown(address(pool), 1e18); // holds 999, records 1000

        vm.prank(trader);
        vm.expectRevert(stdError.arithmeticError);
        pool.swap(address(reb), 0.5e18, 0, block.timestamp); // smaller than the deficit → underflow

        vm.prank(trader);
        uint256 out = pool.swap(address(reb), 10e18, 0, block.timestamp);
        assertEq(out, pool.getAmountOut(9e18, 1000e18, 1000e18)); // priced as 9, not 10
    }

    /*//////////////////////////////////////////////////////////////
                USDT-STYLE TOKEN (no return values)
    //////////////////////////////////////////////////////////////*/

    /// @notice SEC4: a full lifecycle (deposit, swap both ways, withdraw) with a token whose transfer functions
    ///         return nothing. SafeERC20 must accept the empty return. A naive `require(token.transfer(...))`
    ///         would revert on every call, making USDT pools impossible.
    function test_NoReturnToken_FullLifecycleWorks() public {
        NoReturnToken nrt = new NoReturnToken();
        (AMM pool, MockERC20 normal) = _poolWith(address(nrt));

        vm.startPrank(trader);
        pool.swap(address(nrt), 10e18, 0, block.timestamp);
        pool.swap(address(normal), 10e18, 0, block.timestamp);
        vm.stopPrank();

        uint256 liquidity = pool.balanceOf(alice);
        vm.prank(alice);
        pool.removeLiquidity(liquidity, 0, 0, block.timestamp);
        _assertReservesMatchBalances(pool);
    }

    /// @notice SEC4: CommitRevealSwap's forceApprove works with USDT's approve rules, across repeated reveals.
    function test_NoReturnToken_CommitRevealWorks() public {
        NoReturnToken nrt = new NoReturnToken();
        (AMM pool,) = _poolWith(address(nrt));
        CommitRevealSwap crs = new CommitRevealSwap(pool);
        vm.prank(trader);
        nrt.approve(address(crs), type(uint256).max);

        for (uint256 i = 0; i < 2; i++) {
            uint256 deadline = block.timestamp + 1 hours;
            bytes32 salt = bytes32(i);
            bytes32 c = crs.getCommitment(address(nrt), 10e18, 0, deadline, salt);
            vm.prank(trader);
            crs.commit(c);
            vm.roll(block.number + 1);
            vm.prank(trader);
            assertGt(crs.reveal(address(nrt), 10e18, 0, deadline, salt), 0);
        }
        assertEq(nrt.allowance(address(crs), address(pool)), 0); // no allowance left behind
    }

    /*//////////////////////////////////////////////////////////////
                TOKEN THAT RETURNS FALSE ON FAILURE
    //////////////////////////////////////////////////////////////*/

    /// @notice SEC4: if the token "fails" by returning false, the deposit must REVERT. Treating `false` as
    ///         success would mint LP shares for tokens never paid.
    function test_RevertWhen_TokenReturnsFalseOnDeposit() public {
        ReturnsFalseToken rft = new ReturnsFalseToken();
        (AMM pool,) = _poolWith(address(rft));
        rft.setFailTransfers(true);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(SafeERC20.SafeERC20FailedOperation.selector, address(rft)));
        pool.addLiquidity(10e18, 10e18, 0, 0, block.timestamp);
    }

    /// @notice SEC4: if the pool's PAYOUT returns false, the swap must revert as a whole, so the trader is not
    ///         left having paid the input without receiving the output.
    function test_RevertWhen_TokenReturnsFalseOnPayout() public {
        ReturnsFalseToken rft = new ReturnsFalseToken();
        (AMM pool, MockERC20 normal) = _poolWith(address(rft));
        rft.setFailTransfers(true);
        uint256 before = normal.balanceOf(trader);

        vm.prank(trader);
        vm.expectRevert(abi.encodeWithSelector(SafeERC20.SafeERC20FailedOperation.selector, address(rft)));
        pool.swap(address(normal), 10e18, 0, block.timestamp);
        assertEq(normal.balanceOf(trader), before);
    }
}
