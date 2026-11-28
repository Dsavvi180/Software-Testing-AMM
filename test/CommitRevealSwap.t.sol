// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {AMM} from "../src/AMM.sol";
import {CommitRevealSwap} from "../src/CommitRevealSwap.sol";
import {MockERC20} from "./AMM.t.sol";

/// @notice Tests for the commit-reveal swap layer. Report Section: 'MEV Protection: Commit-Reveal'
contract CommitRevealSwapTest is Test {
    AMM internal amm;
    CommitRevealSwap internal crs;
    MockERC20 internal tokenA;
    MockERC20 internal tokenB;

    address internal alice = makeAddr("alice"); // liquidity provider
    address internal trader = makeAddr("trader");
    address internal attacker = makeAddr("attacker");

    uint256 internal constant AMOUNT_IN = 10e18;
    bytes32 internal constant SALT = keccak256("trader's secret");

    function setUp() public {
        tokenA = new MockERC20("Token A", "TKA");
        tokenB = new MockERC20("Token B", "TKB");
        amm = new AMM(tokenA, tokenB);
        crs = new CommitRevealSwap(amm);

        // Alice seeds the pool with 1000 A / 1000 B.
        tokenA.mint(alice, 1000e18);
        tokenB.mint(alice, 1000e18);
        vm.startPrank(alice);
        tokenA.approve(address(amm), type(uint256).max);
        tokenB.approve(address(amm), type(uint256).max);
        amm.addLiquidity(1000e18, 1000e18, 0, 0, block.timestamp);
        vm.stopPrank();

        // The trader and attacker approve the commit-reveal contract (not the AMM).
        address[2] memory users = [trader, attacker];
        for (uint256 i = 0; i < users.length; i++) {
            tokenA.mint(users[i], 100e18);
            vm.prank(users[i]);
            tokenA.approve(address(crs), type(uint256).max);
        }
    }

    /// @dev Trader commits to selling AMOUNT_IN of token A with no slippage limit.
    function _commit() internal returns (bytes32 commitment) {
        commitment = crs.getCommitment(address(tokenA), AMOUNT_IN, 0, block.timestamp + 1 hours, SALT);
        vm.prank(trader);
        crs.commit(commitment);
    }

    function _reveal(address who) internal returns (uint256) {
        vm.prank(who);
        return crs.reveal(address(tokenA), AMOUNT_IN, 0, block.timestamp + 1 hours, SALT);
    }

    function test_CommitThenReveal_ExecutesSwap() public {
        bytes32 commitment = _commit();
        vm.roll(block.number + 1); // next block

        uint256 expected = amm.getAmountOut(AMOUNT_IN, amm.reserve0(), amm.reserve1());
        uint256 amountOut = _reveal(trader);

        assertEq(amountOut, expected);
        assertEq(tokenB.balanceOf(trader), expected);
        assertEq(crs.commitments(trader, commitment), 0); // used up
        assertEq(tokenA.balanceOf(address(crs)), 0); // nothing left behind
        assertEq(tokenB.balanceOf(address(crs)), 0);
    }

    function test_RevertWhen_RevealInSameBlock() public {
        _commit();
        vm.prank(trader);
        vm.expectRevert(CommitRevealSwap.RevealTooEarly.selector);
        crs.reveal(address(tokenA), AMOUNT_IN, 0, block.timestamp + 1 hours, SALT);
    }

    function test_RevertWhen_DetailsDoNotMatch() public {
        _commit();
        vm.roll(block.number + 1);

        // Same trade but a bigger amount: the hash no longer matches.
        vm.prank(trader);
        vm.expectRevert(CommitRevealSwap.UnknownCommitment.selector);
        crs.reveal(address(tokenA), AMOUNT_IN + 1, 0, block.timestamp + 1 hours, SALT);
    }

    function test_RevertWhen_SomeoneElseReveals() public {
        _commit();
        vm.roll(block.number + 1);

        // The attacker copies the trader's details from the mempool but has no commitment of their own.
        vm.prank(attacker);
        vm.expectRevert(CommitRevealSwap.UnknownCommitment.selector);
        crs.reveal(address(tokenA), AMOUNT_IN, 0, block.timestamp + 1 hours, SALT);
    }

    function test_RevertWhen_RevealedTwice() public {
        _commit();
        vm.roll(block.number + 1);
        _reveal(trader);

        vm.prank(trader);
        vm.expectRevert(CommitRevealSwap.UnknownCommitment.selector);
        crs.reveal(address(tokenA), AMOUNT_IN, 0, block.timestamp + 1 hours, SALT);
    }

    function test_RevertWhen_CommittedSlippageLimitNotMet() public {
        // The trader commits to a minimum output the pool cannot give; the AMM rejects it at reveal.
        uint256 tooHigh = amm.getAmountOut(AMOUNT_IN, amm.reserve0(), amm.reserve1()) + 1;
        uint256 deadline = block.timestamp + 1 hours;
        bytes32 commitment = crs.getCommitment(address(tokenA), AMOUNT_IN, tooHigh, deadline, SALT);
        vm.prank(trader);
        crs.commit(commitment);
        vm.roll(block.number + 1);

        vm.prank(trader);
        vm.expectRevert(AMM.SlippageExceeded.selector);
        crs.reveal(address(tokenA), AMOUNT_IN, tooHigh, deadline, SALT);
    }
}
