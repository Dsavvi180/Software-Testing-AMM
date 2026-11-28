// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AMM} from "../../src/AMM.sol";
import {CommitRevealSwap} from "../../src/CommitRevealSwap.sol";
import {MockERC20} from "../AMM.t.sol";

/// @title  Scaffolding + instrumentation: the handler that drives the invariant campaign
/// @notice Why a handler: if the fuzzer called the AMM directly with random arguments, almost every call would
///         revert (random token addresses, amounts above the caller's balance, expired deadlines), and the
///         campaign would test nothing. The handler turns each random call into a MEANINGFUL action:
///         - a random actor (3 users) is chosen
///         - amounts are bounded to realistic ranges
///         - deadlines are always valid
///         Actions: add liquidity, remove liquidity, swap either way, donate tokens directly, commit-and-reveal,
///         and let time pass.
///
///         Instrumentation (ghost variables). The AMM keeps no history, but several invariants are about history
///         ("k never went DOWN", "share value never went DOWN"). So the handler measures the relevant quantity
///         before and after every successful action and records any decrease in a flag the invariant checks.
///         It also counts successful and skipped actions per type, so we can show the campaign did real work.
///         See docs/testing/test-plan.md §5–6.
contract AMMHandler is Test {
    AMM public immutable amm;
    CommitRevealSwap public immutable crs;
    MockERC20 public immutable token0;
    MockERC20 public immutable token1;

    address[] public actors;

    // ---------------- ghost variables (instrumentation) ----------------
    bool public ghost_kDecreasedOnSwap; // SR1: did any successful swap lower reserve0·reserve1?
    bool public ghost_valuePerShareDecreased; // SR2: did any successful action lower k/S²?
    uint256 public ghost_donated0;
    uint256 public ghost_donated1;
    mapping(string => uint256) public succeeded; // action name => successful calls
    mapping(string => uint256) public skipped; // action name => calls that reverted or were not possible

    constructor(AMM _amm, CommitRevealSwap _crs, MockERC20 _token0, MockERC20 _token1) {
        amm = _amm;
        crs = _crs;
        token0 = _token0;
        token1 = _token1;
        for (uint256 i = 0; i < 3; i++) {
            address actor = makeAddr(string.concat("actor", vm.toString(i)));
            actors.push(actor);
            token0.mint(actor, 1e30);
            token1.mint(actor, 1e30);
            vm.startPrank(actor);
            token0.approve(address(amm), type(uint256).max);
            token1.approve(address(amm), type(uint256).max);
            token0.approve(address(crs), type(uint256).max);
            token1.approve(address(crs), type(uint256).max);
            vm.stopPrank();
        }
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    /// @notice k / S² scaled by 1e18: proportional to the squared value of ONE LP share (SR2).
    ///         mulDiv keeps full precision; rounding down cannot create a false "decrease" when the true value
    ///         rises, because floor() is monotonic.
    function valuePerShare() public view returns (uint256) {
        uint256 s = amm.totalSupply();
        if (s == 0) return 0;
        return Math.mulDiv(amm.reserve0() * amm.reserve1(), 1e18, s * s);
    }

    function _actor(uint256 actorSeed) internal view returns (address) {
        return actors[bound(actorSeed, 0, actors.length - 1)];
    }

    function _checkValue(uint256 before) internal {
        if (valuePerShare() < before) ghost_valuePerShareDecreased = true;
    }

    // ---------------- actions the fuzzer can call ----------------

    /// @dev Used once by the test's setUp so the pool starts initialised.
    function seed(uint256 amount0, uint256 amount1) external {
        vm.prank(actors[0]);
        amm.addLiquidity(amount0, amount1, 0, 0, block.timestamp);
    }

    function addLiquidity(uint256 actorSeed, uint256 amount0, uint256 amount1) external {
        address actor = _actor(actorSeed);
        amount0 = bound(amount0, 1e6, 1e24);
        amount1 = bound(amount1, 1e6, 1e24);
        uint256 before = valuePerShare();
        vm.prank(actor);
        try amm.addLiquidity(amount0, amount1, 0, 0, block.timestamp) {
            succeeded["addLiquidity"]++;
            _checkValue(before);
        } catch {
            skipped["addLiquidity"]++; // e.g. a deposit too small to earn a share
        }
    }

    function removeLiquidity(uint256 actorSeed, uint256 liquidity) external {
        address actor = _actor(actorSeed);
        uint256 balance = amm.balanceOf(actor);
        if (balance == 0) {
            skipped["removeLiquidity"]++;
            return;
        }
        liquidity = bound(liquidity, 1, balance);
        uint256 before = valuePerShare();
        vm.prank(actor);
        try amm.removeLiquidity(liquidity, 0, 0, block.timestamp) {
            succeeded["removeLiquidity"]++;
            _checkValue(before);
        } catch {
            skipped["removeLiquidity"]++; // dust that rounds to 0
        }
    }

    function swap(uint256 actorSeed, bool zeroForOne, uint256 amountIn) external {
        address actor = _actor(actorSeed);
        amountIn = bound(amountIn, 1e3, 1e23);
        address tokenIn = zeroForOne ? address(token0) : address(token1);
        uint256 kBefore = amm.reserve0() * amm.reserve1();
        uint256 before = valuePerShare();
        vm.prank(actor);
        try amm.swap(tokenIn, amountIn, 0, block.timestamp) {
            succeeded["swap"]++;
            if (amm.reserve0() * amm.reserve1() < kBefore) ghost_kDecreasedOnSwap = true;
            _checkValue(before);
        } catch {
            skipped["swap"]++; // output rounds to 0
        }
    }

    /// @dev Tokens sent straight to the pool. They are not reflected in the reserves until the next action, so
    ///      this tests the internal-accounting defence (SEC2) under random interleavings.
    function donate(uint256 actorSeed, bool zero, uint256 amount) external {
        address actor = _actor(actorSeed);
        amount = bound(amount, 1, 1e22);
        vm.prank(actor);
        if (zero) {
            token0.transfer(address(amm), amount);
            ghost_donated0 += amount;
        } else {
            token1.transfer(address(amm), amount);
            ghost_donated1 += amount;
        }
        succeeded["donate"]++;
    }

    /// @dev The full commit → next block → reveal flow, through the wrapper.
    function commitAndReveal(uint256 actorSeed, bool zeroForOne, uint256 amountIn, bytes32 salt) external {
        address actor = _actor(actorSeed);
        amountIn = bound(amountIn, 1e15, 1e22);
        address tokenIn = zeroForOne ? address(token0) : address(token1);
        uint256 deadline = block.timestamp + 1 hours;
        bytes32 c = crs.getCommitment(tokenIn, amountIn, 0, deadline, salt);
        vm.prank(actor);
        crs.commit(c);
        vm.roll(block.number + 1);

        uint256 kBefore = amm.reserve0() * amm.reserve1();
        uint256 before = valuePerShare();
        vm.prank(actor);
        try crs.reveal(tokenIn, amountIn, 0, deadline, salt) {
            succeeded["commitAndReveal"]++;
            if (amm.reserve0() * amm.reserve1() < kBefore) ghost_kDecreasedOnSwap = true;
            _checkValue(before);
        } catch {
            skipped["commitAndReveal"]++;
        }
    }

    function passTime(uint256 secondsForward) external {
        secondsForward = bound(secondsForward, 1, 1 days);
        vm.warp(block.timestamp + secondsForward);
        vm.roll(block.number + 1);
        succeeded["passTime"]++;
    }
}
