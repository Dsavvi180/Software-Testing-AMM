// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {AMM} from "../../src/AMM.sol";
import {CommitRevealSwap} from "../../src/CommitRevealSwap.sol";
import {AMMTestBase} from "../utils/AMMTestBase.sol";

/// @title  Integration tests: CommitRevealSwap ↔ AMM
/// @notice Requirements: FR5 (commit-reveal rules), SEC5 (commitments are private and single-use), FR6, and the
///         wrapper's promise to leave nothing behind.
///         Level: INTEGRATION. The wrapper holds custody of the trader's tokens for one call, approves the AMM,
///         and relies on the AMM's own checks. These tests verify that hand-off.
///         Techniques: example-based, negative tests (one per rule), boundary value analysis on the delay, and
///         DIFFERENTIAL fuzzing (the wrapper must give exactly the same price as a direct swap).
///         The development-time file test/CommitRevealSwap.t.sol already covers: happy path, same block,
///         wrong details, other sender, replay, and committed slippage. This file adds the cases it did not.
contract CommitRevealIntegrationTest is AMMTestBase {
    CommitRevealSwap internal crs;
    uint256 internal deadline;

    function setUp() public override {
        super.setUp();
        _seed();
        crs = new CommitRevealSwap(amm);
        vm.startPrank(trader);
        token0.approve(address(crs), type(uint256).max);
        token1.approve(address(crs), type(uint256).max);
        vm.stopPrank();
        deadline = block.timestamp + 1 hours;
    }

    function _commitAs(address who, address tokenIn, uint256 amountIn, bytes32 salt) internal returns (bytes32 c) {
        c = crs.getCommitment(tokenIn, amountIn, 0, deadline, salt);
        vm.prank(who);
        crs.commit(c);
    }

    /// @notice FR5, partition "reverse direction": the wrapper's token-selection ternary must work both ways.
    function test_Reveal_Token1ForToken0() public {
        _commitAs(trader, address(token1), 10e18, "s");
        vm.roll(block.number + 1);
        uint256 expected = amm.getAmountOut(10e18, amm.reserve1(), amm.reserve0());
        uint256 before = token0.balanceOf(trader);
        vm.prank(trader);
        uint256 out = crs.reveal(address(token1), 10e18, 0, deadline, "s");
        assertEq(out, expected);
        assertEq(token0.balanceOf(trader) - before, expected);
    }

    /// @notice ROB1/FR5: a token outside the pair is rejected by the WRAPPER itself, before it touches any token.
    function test_RevertWhen_RevealTokenOutsidePair() public {
        _commitAs(trader, address(0xBEEF), 10e18, "s");
        vm.roll(block.number + 1);
        vm.prank(trader);
        vm.expectRevert(CommitRevealSwap.InvalidToken.selector);
        crs.reveal(address(0xBEEF), 10e18, 0, deadline, "s");
    }

    /// @notice FR5, the delay is a MINIMUM, not an exact value: revealing 5 blocks later still works.
    ///         Added after MUTATION TESTING: replacing `block.number < committedAt + MIN_DELAY` with `!=` survived
    ///         (survivor #24), because every test revealed exactly one block later. That mutant would make every
    ///         commitment unusable after its first eligible block.
    function test_Reveal_ManyBlocksLaterStillWorks() public {
        _commitAs(trader, address(token0), 10e18, "s");
        vm.roll(block.number + 5);
        vm.prank(trader);
        assertGt(crs.reveal(address(token0), 10e18, 0, deadline, "s"), 0);
    }

    /// @notice The wrapper rejects a foreign token BEFORE touching any token, for foreign addresses both BELOW and
    ///         ABOVE the pair's addresses.
    ///         Added after MUTATION TESTING: mutants turning `address(tIn) != tokenIn` into `<` or `>` survived
    ///         (survivors #26, #27). The AMM's own InvalidToken check (same error selector) still caught the bad
    ///         trade later, so the old test could not tell them apart. Using a trader who has approved NOTHING makes
    ///         the difference visible: a mutant that goes ahead tries to pull tokens and fails with an allowance
    ///         error instead of InvalidToken.
    function test_RevertWhen_RevealForeignToken_BeforeTouchingAnyToken() public {
        address stranger = makeAddr("stranger"); // no balances, no approvals
        address[2] memory foreign = [address(0xBEEF), address(type(uint160).max)];
        for (uint256 i = 0; i < 2; i++) {
            bytes32 c = crs.getCommitment(foreign[i], 10e18, 0, deadline, "s");
            vm.prank(stranger);
            crs.commit(c);
            vm.roll(block.number + 1);
            vm.prank(stranger);
            vm.expectRevert(CommitRevealSwap.InvalidToken.selector);
            crs.reveal(foreign[i], 10e18, 0, deadline, "s");
        }
    }

    /// @notice FR5: the wrapper's token selection works whichever token has the lower ADDRESS.
    ///         Added after MUTATION TESTING: `tokenIn == address(token0)` → `>=` survived (survivor #25), because in
    ///         this suite token1 happens to have the lower address. The pair is deployed in the opposite order here.
    function test_Reveal_IndependentOfTokenAddressOrder() public {
        AMM reversed = new AMM(token1, token0);
        CommitRevealSwap crs2 = new CommitRevealSwap(reversed);
        vm.startPrank(trader);
        token0.approve(address(reversed), type(uint256).max);
        token1.approve(address(reversed), type(uint256).max);
        token0.approve(address(crs2), type(uint256).max);
        token1.approve(address(crs2), type(uint256).max);
        reversed.addLiquidity(1000e18, 1000e18, 0, 0, block.timestamp);
        vm.stopPrank();

        address[2] memory ins = [address(token0), address(token1)];
        for (uint256 i = 0; i < 2; i++) {
            bytes32 c = crs2.getCommitment(ins[i], 10e18, 0, deadline, "s");
            vm.prank(trader);
            crs2.commit(c);
            vm.roll(block.number + 1);
            vm.prank(trader);
            assertGt(crs2.reveal(ins[i], 10e18, 0, deadline, "s"), 0);
        }
    }

    /// @notice SEC3 through the wrapper: the committed deadline is enforced by the AMM, and its error reaches
    ///         the trader unchanged. A commitment cannot be revealed late for a stale price.
    function test_RevertWhen_RevealAfterCommittedDeadline() public {
        _commitAs(trader, address(token0), 10e18, "s");
        vm.roll(block.number + 1);
        vm.warp(deadline + 1);
        vm.prank(trader);
        vm.expectRevert(AMM.Expired.selector);
        crs.reveal(address(token0), 10e18, 0, deadline, "s");
    }

    /// @notice FR6: commit emits Committed; reveal emits the AMM's Swap (trader = the WRAPPER, which is what the
    ///         AMM sees) and then the wrapper's Revealed (trader = the real user). Indexers need both.
    function test_CommitAndReveal_EmitEvents() public {
        bytes32 c = crs.getCommitment(address(token0), 10e18, 0, deadline, "s");
        vm.expectEmit(address(crs));
        emit CommitRevealSwap.Committed(trader, c);
        vm.prank(trader);
        crs.commit(c);
        vm.roll(block.number + 1);

        uint256 expected = amm.getAmountOut(10e18, 1000e18, 1000e18);
        vm.expectEmit(address(amm));
        emit AMM.Swap(address(crs), address(token0), 10e18, expected);
        vm.expectEmit(address(crs));
        emit CommitRevealSwap.Revealed(trader, c, expected);
        vm.prank(trader);
        crs.reveal(address(token0), 10e18, 0, deadline, "s");
    }

    /// @notice Wrapper safety: after a reveal the wrapper holds no tokens AND no leftover allowance to the AMM.
    ///         A leftover allowance could later be spent by the AMM on the wrapper's behalf.
    function test_Reveal_LeavesNoTokensOrAllowanceBehind() public {
        _commitAs(trader, address(token0), 10e18, "s");
        vm.roll(block.number + 1);
        vm.prank(trader);
        crs.reveal(address(token0), 10e18, 0, deadline, "s");
        assertEq(token0.balanceOf(address(crs)), 0);
        assertEq(token1.balanceOf(address(crs)), 0);
        assertEq(token0.allowance(address(crs), address(amm)), 0);
    }

    /// @notice Records a behaviour (review finding F-05): committing the SAME hash again overwrites its block
    ///         number, which restarts the delay. Only the trader can do this to themselves (commitments are stored
    ///         per sender), so it is harmless but worth knowing.
    function test_Recommit_RestartsTheDelay() public {
        bytes32 c = _commitAs(trader, address(token0), 10e18, "s");
        vm.roll(block.number + 1);
        vm.prank(trader);
        crs.commit(c); // same hash, new block
        vm.prank(trader);
        vm.expectRevert(CommitRevealSwap.RevealTooEarly.selector);
        crs.reveal(address(token0), 10e18, 0, deadline, "s");
    }

    /// @notice FR5, DIFFERENTIAL: for any trade size, commit-reveal gives EXACTLY the output a direct swap would
    ///         give in the same state. The wrapper adds protection and must add no cost or price difference.
    function testFuzz_Reveal_SameOutputAsDirectSwap(uint256 amountIn, bool zeroForOne) public {
        amountIn = bound(amountIn, 1e15, 100e18);
        address tokenIn = zeroForOne ? address(token0) : address(token1);
        _commitAs(trader, tokenIn, amountIn, "s");
        vm.roll(block.number + 1);

        uint256 snap = vm.snapshotState();
        uint256 direct = _swap(trader, tokenIn, amountIn);
        vm.revertToState(snap);

        vm.prank(trader);
        assertEq(crs.reveal(tokenIn, amountIn, 0, deadline, "s"), direct);
    }
}
