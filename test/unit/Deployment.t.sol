// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AMM} from "../../src/AMM.sol";
import {AMMTestBase} from "../utils/AMMTestBase.sol";

/// @title  Unit tests: deployment (constructor) and initial state
/// @notice Requirements: ROB1 (bad inputs rejected), QR1 (the LP token is a well-formed ERC-20).
///         Level: UNIT. Technique: category-partition over the constructor's two address inputs:
///         {valid, zero} × {valid, zero}, plus "identical".
///         Why: the token addresses are immutable. A pool deployed with a zero or duplicated token is broken
///         forever and can never be fixed, so the constructor is the only chance to catch it.
contract DeploymentTest is AMMTestBase {
    /// @notice Valid partition: tokens are stored, the LP-token metadata is correct, and the pool starts empty.
    function test_Constructor_SetsTokensMetadataAndEmptyState() public view {
        assertEq(address(amm.token0()), address(token0));
        assertEq(address(amm.token1()), address(token1));
        assertEq(amm.name(), "AMM Liquidity Token");
        assertEq(amm.symbol(), "AMM-LP");
        assertEq(amm.decimals(), 18);
        assertEq(amm.totalSupply(), 0);
        assertEq(amm.reserve0(), 0);
        assertEq(amm.reserve1(), 0);
        assertEq(amm.MINIMUM_LIQUIDITY(), 1000);
        assertEq(amm.FEE_NUMERATOR(), 997);
        assertEq(amm.FEE_DENOMINATOR(), 1000);
    }

    /// @notice Valid partition: token order is the deployer's choice. No sorting is required.
    function test_Constructor_AcceptsEitherTokenOrder() public {
        AMM reversed = new AMM(token1, token0);
        assertEq(address(reversed.token0()), address(token1));
    }

    /// @notice Error partitions: zero token0, zero token1, both zero. Each must revert with ZeroAddress.
    function test_RevertWhen_AnyTokenIsZeroAddress() public {
        vm.expectRevert(AMM.ZeroAddress.selector);
        new AMM(IERC20(address(0)), token1);
        vm.expectRevert(AMM.ZeroAddress.selector);
        new AMM(token0, IERC20(address(0)));
        vm.expectRevert(AMM.ZeroAddress.selector);
        new AMM(IERC20(address(0)), IERC20(address(0)));
    }

    /// @notice Error partition: identical tokens. A token0/token0 "pair" makes no sense, because every swap
    ///         would be token-for-itself. It must revert with IdenticalTokens.
    function test_RevertWhen_TokensIdentical() public {
        vm.expectRevert(AMM.IdenticalTokens.selector);
        new AMM(token0, token0);
    }
}
