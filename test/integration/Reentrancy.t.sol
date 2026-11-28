// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AMM} from "../../src/AMM.sol";
import {CommitRevealSwap} from "../../src/CommitRevealSwap.sol";
import {MockERC20} from "../AMM.t.sol";
import {ReentrantToken} from "../mocks/ReentrantToken.sol";

/// @dev Instrumentation for the read-only-reentrancy test: an "integrator" contract that reads the pool in the
///      middle of a swap, the way a lending protocol reading the AMM's price would.
contract ReserveSpy {
    AMM public immutable amm;
    uint256 public reserveSeen;
    uint256 public balanceSeen;

    constructor(AMM _amm) {
        amm = _amm;
    }

    function record() external {
        reserveSeen = amm.reserve0();
        balanceSeen = amm.token0().balanceOf(address(amm));
    }
}

/// @title  Integration tests: reentrancy through a hostile token
/// @notice Requirement: SEC1 (reentrancy is impossible). Also gives evidence for review finding F-03
///         (read-only reentrancy).
///         Level: INTEGRATION (AMM ↔ hostile token, wrapper ↔ AMM ↔ hostile token).
///         Technique: attack scaffolding. ReentrantToken calls back into the target in the MIDDLE of a transfer,
///         after the balances have moved but before the AMM has synced its reserves. That is the most dangerous
///         moment, and the one the 2020 imBTC/Uniswap V1 exploit used.
///         Why: an AMM must call token code it did not write, so it must assume that code will try to re-enter.
///         Each test re-enters a DIFFERENT function from a different outer function, showing the guard covers
///         every pair, not just the one obvious case.
contract ReentrancyTest is Test {
    AMM internal amm;
    CommitRevealSwap internal crs;
    ReentrantToken internal ren; // token0, hostile
    MockERC20 internal normal; // token1
    address internal alice = makeAddr("alice");
    address internal trader = makeAddr("trader");

    function setUp() public {
        ren = new ReentrantToken();
        normal = new MockERC20("Normal", "NRM");
        amm = new AMM(ren, normal);
        crs = new CommitRevealSwap(amm);
        address[2] memory users = [alice, trader];
        for (uint256 i = 0; i < 2; i++) {
            ren.mint(users[i], 1_000_000e18);
            normal.mint(users[i], 1_000_000e18);
            vm.startPrank(users[i]);
            ren.approve(address(amm), type(uint256).max);
            normal.approve(address(amm), type(uint256).max);
            ren.approve(address(crs), type(uint256).max);
            vm.stopPrank();
        }
        vm.prank(alice);
        amm.addLiquidity(1000e18, 1000e18, 0, 0, block.timestamp); // hook not armed yet
    }

    /// @notice SEC1: swap → (token hook) → swap. Re-entering swap would let an attacker trade against reserves
    ///         that do not yet include their own payment.
    function test_RevertWhen_ReenteringSwapDuringSwap() public {
        ren.arm(address(amm), abi.encodeCall(AMM.swap, (address(normal), 1e18, 0, type(uint256).max)));
        vm.prank(trader);
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        amm.swap(address(ren), 10e18, 0, block.timestamp);
    }

    /// @notice SEC1: removeLiquidity → (hook on the payout) → addLiquidity. Depositing while a withdrawal is
    ///         half-done would mint shares against out-of-date reserves.
    function test_RevertWhen_ReenteringAddDuringRemove() public {
        ren.arm(address(amm), abi.encodeCall(AMM.addLiquidity, (1e18, 1e18, 0, 0, type(uint256).max)));
        uint256 liquidity = amm.balanceOf(alice);
        vm.prank(alice);
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        amm.removeLiquidity(liquidity / 2, 0, 0, block.timestamp);
    }

    /// @notice SEC1: addLiquidity → (hook on the deposit) → removeLiquidity.
    function test_RevertWhen_ReenteringRemoveDuringAdd() public {
        ren.arm(address(amm), abi.encodeCall(AMM.removeLiquidity, (1, 0, 0, type(uint256).max)));
        vm.prank(trader);
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        amm.addLiquidity(10e18, 10e18, 0, 0, block.timestamp);
    }

    /// @notice SEC1: CommitRevealSwap.reveal → (hook) → reveal. The wrapper has its own guard, and the commitment
    ///         is also deleted before the first external call, so a replay could not work anyway (two defences).
    function test_RevertWhen_ReenteringRevealDuringReveal() public {
        uint256 deadline = block.timestamp + 1 hours;
        bytes32 c = crs.getCommitment(address(ren), 10e18, 0, deadline, "s");
        vm.prank(trader);
        crs.commit(c);
        vm.roll(block.number + 1);

        ren.arm(address(crs), abi.encodeCall(CommitRevealSwap.reveal, (address(ren), 10e18, 0, deadline, "s")));
        vm.prank(trader);
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        crs.reveal(address(ren), 10e18, 0, deadline, "s");
    }

    /// @notice Evidence for review finding F-03 (READ-ONLY reentrancy). During the callback, an outside contract
    ///         reading `reserve0` sees the OLD value (1000) while the real balance is already 1010. The AMM itself
    ///         is unharmed (it is in a guarded call, and the reserves are correct once the call ends), but an
    ///         integrator using reserves as a price at that moment would be fooled. This is the pattern behind
    ///         the 2022–23 Curve read-only-reentrancy exploits of protocols built on top of Curve.
    ///         The test documents the behaviour; the mitigation is discussed in review.md.
    function test_ReadOnlyReentrancy_ReservesAreStaleDuringCallback() public {
        ReserveSpy spy = new ReserveSpy(amm);
        ren.arm(address(spy), abi.encodeCall(ReserveSpy.record, ()));

        vm.prank(trader);
        amm.swap(address(ren), 10e18, 0, block.timestamp);

        assertEq(spy.reserveSeen(), 1000e18); // stale
        assertEq(spy.balanceSeen(), 1010e18); // real
        assertEq(amm.reserve0(), IERC20(address(ren)).balanceOf(address(amm))); // consistent after the call
    }
}
