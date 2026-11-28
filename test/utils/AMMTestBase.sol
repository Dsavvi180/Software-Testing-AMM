// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {AMM} from "../../src/AMM.sol";
import {MockERC20} from "../AMM.t.sol";

/// @title  Shared scaffolding for the unit, system and gas tests
/// @notice Deploys a fresh pool of two well-behaved tokens and funds four actors with large balances and
///         unlimited approvals. Every test starts from this clean, known state, so it tests one behaviour and
///         nothing left over from another test (Foundry runs setUp() again before every test).
///         See docs/testing/test-plan.md §5 (scaffolding).
abstract contract AMMTestBase is Test {
    AMM internal amm;
    MockERC20 internal token0;
    MockERC20 internal token1;

    address internal alice = makeAddr("alice"); // first liquidity provider
    address internal bob = makeAddr("bob"); // second liquidity provider
    address internal trader = makeAddr("trader");
    address internal attacker = makeAddr("attacker");

    address internal constant DEAD = 0x000000000000000000000000000000000000dEaD;
    uint256 internal constant START = 1_000_000_000e18; // per actor, per token

    function setUp() public virtual {
        token0 = new MockERC20("Token 0", "TK0");
        token1 = new MockERC20("Token 1", "TK1");
        amm = new AMM(token0, token1);
        _fund(alice);
        _fund(bob);
        _fund(trader);
        _fund(attacker);
    }

    function _fund(address who) internal {
        token0.mint(who, START);
        token1.mint(who, START);
        vm.startPrank(who);
        token0.approve(address(amm), type(uint256).max);
        token1.approve(address(amm), type(uint256).max);
        vm.stopPrank();
    }

    /// @dev Add liquidity with no slippage limits and a deadline of "now".
    function _add(address who, uint256 amount0, uint256 amount1) internal returns (uint256) {
        vm.prank(who);
        return amm.addLiquidity(amount0, amount1, 0, 0, block.timestamp);
    }

    function _remove(address who, uint256 liquidity) internal returns (uint256, uint256) {
        vm.prank(who);
        return amm.removeLiquidity(liquidity, 0, 0, block.timestamp);
    }

    function _swap(address who, address tokenIn, uint256 amountIn) internal returns (uint256) {
        vm.prank(who);
        return amm.swap(tokenIn, amountIn, 0, block.timestamp);
    }

    /// @dev The standard starting pool used by most tests: alice deposits 1000 / 1000.
    function _seed() internal returns (uint256) {
        return _add(alice, 1000e18, 1000e18);
    }
}
