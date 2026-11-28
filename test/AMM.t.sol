// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AMM} from "../src/AMM.sol";

/// @dev Minimal ERC-20 with a public mint, used only for testing.
contract MockERC20 is ERC20 {
    constructor(string memory name_, string memory symbol_) ERC20(name_, symbol_) {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @notice Unit and fuzz tests for the AMM. [Report §5]
contract AMMTest is Test {
    AMM internal amm;
    MockERC20 internal tokenA;
    MockERC20 internal tokenB;

    address internal alice = makeAddr("alice"); // liquidity provider
    address internal bob = makeAddr("bob"); // second LP / attacker
    address internal trader = makeAddr("trader");
    address internal constant DEAD = 0x000000000000000000000000000000000000dEaD;

    uint256 internal constant STARTING_BALANCE = 1_000_000e18;

    function setUp() public {
        tokenA = new MockERC20("Token A", "TKA");
        tokenB = new MockERC20("Token B", "TKB");
        amm = new AMM(tokenA, tokenB);

        address[3] memory users = [alice, bob, trader];
        for (uint256 i = 0; i < users.length; i++) {
            tokenA.mint(users[i], STARTING_BALANCE);
            tokenB.mint(users[i], STARTING_BALANCE);
            vm.startPrank(users[i]);
            tokenA.approve(address(amm), type(uint256).max);
            tokenB.approve(address(amm), type(uint256).max);
            vm.stopPrank();
        }
    }

    /*//////////////////////////////////////////////////////////////
                                 HELPERS
    //////////////////////////////////////////////////////////////*/

    function _addLiquidity(address user, uint256 amount0, uint256 amount1) internal returns (uint256) {
        vm.prank(user);
        return amm.addLiquidity(amount0, amount1, 0, 0, block.timestamp);
    }

    function _swap(address user, address tokenIn, uint256 amountIn) internal returns (uint256) {
        vm.prank(user);
        return amm.swap(tokenIn, amountIn, 0, block.timestamp);
    }

    /*//////////////////////////////////////////////////////////////
                               CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    function test_RevertWhen_TokensIdentical() public {
        vm.expectRevert(AMM.IdenticalTokens.selector);
        new AMM(tokenA, tokenA);
    }

    function test_RevertWhen_TokenIsZeroAddress() public {
        vm.expectRevert(AMM.ZeroAddress.selector);
        new AMM(tokenA, ERC20(address(0)));
    }

    /*//////////////////////////////////////////////////////////////
                                LIQUIDITY
    //////////////////////////////////////////////////////////////*/

    function test_FirstDeposit_MintsSqrtMinusMinimumLiquidity() public {
        uint256 liquidity = _addLiquidity(alice, 100e18, 400e18);

        assertEq(liquidity, Math.sqrt(100e18 * 400e18) - amm.MINIMUM_LIQUIDITY()); // 200e18 - 1000
        assertEq(amm.balanceOf(DEAD), amm.MINIMUM_LIQUIDITY());
        assertEq(amm.reserve0(), 100e18);
        assertEq(amm.reserve1(), 400e18);
    }

    function test_SecondDeposit_IsProportionalAndTakesNoExcess() public {
        _addLiquidity(alice, 100e18, 400e18); // price: 1 A = 4 B

        uint256 bobBBefore = tokenB.balanceOf(bob);
        // Bob offers far too much B; only the amount matching the 1:4 ratio should be taken.
        uint256 liquidity = _addLiquidity(bob, 50e18, 1000e18);

        assertEq(bobBBefore - tokenB.balanceOf(bob), 200e18);
        assertEq(liquidity, 100e18); // added 50% of the reserves -> 50% of the 200e18 supply
    }

    function test_RevertWhen_AddLiquiditySlippageExceeded() public {
        _addLiquidity(alice, 100e18, 400e18);

        // Only 200e18 B would be used, but Bob insists on at least 300e18.
        vm.prank(bob);
        vm.expectRevert(AMM.SlippageExceeded.selector);
        amm.addLiquidity(50e18, 1000e18, 0, 300e18, block.timestamp);
    }

    function test_RemoveLiquidity_ReturnsProRataShare() public {
        _addLiquidity(alice, 100e18, 400e18);
        uint256 liquidity = _addLiquidity(bob, 50e18, 200e18);

        vm.prank(bob);
        (uint256 out0, uint256 out1) = amm.removeLiquidity(liquidity, 0, 0, block.timestamp);

        assertEq(out0, 50e18);
        assertEq(out1, 200e18);
        assertEq(amm.balanceOf(bob), 0);
        assertEq(amm.reserve0(), 100e18);
        assertEq(amm.reserve1(), 400e18);
    }

    /*//////////////////////////////////////////////////////////////
                                  SWAPS
    //////////////////////////////////////////////////////////////*/

    function test_Swap_MatchesFormulaAndIncreasesK() public {
        _addLiquidity(alice, 1000e18, 1000e18);
        uint256 kBefore = amm.reserve0() * amm.reserve1();

        uint256 amountOut = _swap(trader, address(tokenA), 10e18);

        // dy = y * 0.997dx / (x + 0.997dx), computed by hand.
        uint256 dx = 10e18;
        uint256 x = 1000e18;
        uint256 y = 1000e18;
        uint256 expected = (dx * 997 * y) / (x * 1000 + dx * 997);
        assertEq(amountOut, expected);
        assertEq(amm.reserve0(), 1010e18);
        assertEq(amm.reserve1(), 1000e18 - expected);
        assertGt(amm.reserve0() * amm.reserve1(), kBefore); // the fee makes k grow
    }

    function test_RevertWhen_SwapSlippageExceeded() public {
        _addLiquidity(alice, 1000e18, 1000e18);
        uint256 expected = amm.getAmountOut(10e18, 1000e18, 1000e18);

        vm.prank(trader);
        vm.expectRevert(AMM.SlippageExceeded.selector);
        amm.swap(address(tokenA), 10e18, expected + 1, block.timestamp);
    }

    function test_RevertWhen_DeadlinePassed() public {
        _addLiquidity(alice, 1000e18, 1000e18);
        vm.warp(1000);

        vm.prank(trader);
        vm.expectRevert(AMM.Expired.selector);
        amm.swap(address(tokenA), 10e18, 0, 999);
    }

    function test_RevertWhen_SwapInvalidToken() public {
        _addLiquidity(alice, 1000e18, 1000e18);

        vm.prank(trader);
        vm.expectRevert(AMM.InvalidToken.selector);
        amm.swap(address(0xBEEF), 10e18, 0, block.timestamp);
    }

    /*//////////////////////////////////////////////////////////////
                         ECONOMICS & SECURITY
    //////////////////////////////////////////////////////////////*/

    /// @dev Swap fees stay in the pool, so each LP token is worth more after trading.
    function test_FeesAccrueToLiquidityProviders() public {
        uint256 liquidity = _addLiquidity(alice, 1000e18, 1000e18);

        for (uint256 i = 0; i < 5; i++) {
            uint256 outB = _swap(trader, address(tokenA), 100e18);
            _swap(trader, address(tokenB), outB);
        }

        vm.prank(alice);
        (uint256 out0, uint256 out1) = amm.removeLiquidity(liquidity, 0, 0, block.timestamp);
        // Without fees, sqrt(out0 * out1) would equal `liquidity`; fees push it higher.
        assertGt(Math.sqrt(out0 * out1), liquidity);
    }

    /// @dev Classic first-depositor inflation attack: the attacker creates a tiny pool, then
    ///      donates tokens directly to the contract hoping the victim's shares round to zero.
    ///      Because shares use internal reserves, the donation is credited to the victim instead.
    function test_DonationAttackDoesNotStealFromDepositor() public {
        _addLiquidity(bob, 1001, 1001); // attacker gets 1 LP token
        vm.startPrank(bob);
        tokenA.transfer(address(amm), 1000e18); // donation
        tokenB.transfer(address(amm), 1000e18);
        vm.stopPrank();

        uint256 aliceABefore = tokenA.balanceOf(alice);
        uint256 aliceBBefore = tokenB.balanceOf(alice);
        uint256 liquidity = _addLiquidity(alice, 100e18, 100e18);
        assertGt(liquidity, 0);

        vm.prank(alice);
        amm.removeLiquidity(liquidity, 0, 0, block.timestamp);
        assertGe(tokenA.balanceOf(alice), aliceABefore); // victim loses nothing
        assertGe(tokenB.balanceOf(alice), aliceBBefore);
    }

    /// @dev Fuzz: for any trade size and direction, the product of reserves never decreases
    ///      and the reserves always equal the contract's real balances.
    function testFuzz_SwapNeverDecreasesK(uint256 amountIn, bool zeroForOne) public {
        _addLiquidity(alice, 1000e18, 1000e18);
        amountIn = bound(amountIn, 1e3, 100_000e18);
        uint256 kBefore = amm.reserve0() * amm.reserve1();

        _swap(trader, zeroForOne ? address(tokenA) : address(tokenB), amountIn);

        assertGe(amm.reserve0() * amm.reserve1(), kBefore);
        assertEq(amm.reserve0(), tokenA.balanceOf(address(amm)));
        assertEq(amm.reserve1(), tokenB.balanceOf(address(amm)));
    }
}
