// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {AMM} from "../../src/AMM.sol";
import {AMMTestBase} from "../utils/AMMTestBase.sol";

/// @title  System tests: economic attacks and "no free lunch" properties
/// @notice Requirements: SEC2 (inflation attack fails), SEC3 (slippage caps sandwich losses), SR2.
///         Level: SYSTEM (attacker, victim and pool together).
///         Techniques:
///           - attack-scenario testing: run the real exploit recipe and show it fails or is bounded
///           - property-based fuzzing of "no free lunch" properties
///         Why: these are the ways AMMs actually lose money. The strongest evidence that a defence works is to
///         run the attack against it and MEASURE the result, not just check that a `require` exists.
contract AttacksTest is AMMTestBase {
    uint256 internal constant VICTIM_IN = 10e18;

    /*//////////////////////////////////////////////////////////////
                         SANDWICH ATTACK (SEC3)
    //////////////////////////////////////////////////////////////*/

    /// @dev Simulates one sandwich in the order a malicious block builder would choose:
    ///      1. FRONT-RUN: the attacker sells `frontRun` token0, pushing up the price of token1
    ///      2. VICTIM: sells VICTIM_IN token0 at the now-worse price (reverts if below victimMinOut)
    ///      3. BACK-RUN: the attacker sells the token1 back, at the price the victim pushed up further
    ///      Returns whether the victim's trade went through, what they got, and the attacker's profit in token0.
    function _sandwich(uint256 frontRun, uint256 victimMinOut)
        internal
        returns (bool victimOk, uint256 victimOut, int256 attackerProfit)
    {
        uint256 start0 = token0.balanceOf(attacker);
        uint256 got1 = _swap(attacker, address(token0), frontRun);

        vm.prank(trader);
        try amm.swap(address(token0), VICTIM_IN, victimMinOut, block.timestamp) returns (uint256 out) {
            victimOk = true;
            victimOut = out;
        } catch {}

        _swap(attacker, address(token1), got1);
        attackerProfit = int256(token0.balanceOf(attacker)) - int256(start0);
    }

    /// @notice SEC3: a victim with NO slippage limit is exploited. A 100-token front-run takes about 1.7 tokens
    ///         from the victim (17% of their trade), and the attacker keeps about 1.19 after fees.
    ///         This shows the attack is real and profitable, which is why the slippage parameter exists.
    function test_Sandwich_UnprotectedVictimIsExploited() public {
        _seed();
        uint256 fairOut = amm.getAmountOut(VICTIM_IN, 1000e18, 1000e18);
        (bool ok, uint256 victimOut, int256 profit) = _sandwich(100e18, 0);

        emit log_named_decimal_uint("victim loss  ", fairOut - victimOut, 18);
        emit log_named_decimal_int("attacker gain", profit, 18);
        assertTrue(ok);
        assertGt(fairOut - victimOut, 1.7e18);
        assertGt(profit, 1.1e18);
    }

    /// @notice SEC3: the same front-run against a victim with a 1% slippage limit. The victim's trade REVERTS,
    ///         so they lose nothing (only gas), and the attacker is left with a losing round trip.
    function test_Sandwich_SlippageLimitMakesVictimTradeRevert() public {
        _seed();
        uint256 minOut = (amm.getAmountOut(VICTIM_IN, 1000e18, 1000e18) * 99) / 100;
        (bool ok,, int256 profit) = _sandwich(100e18, minOut);
        assertFalse(ok);
        assertLt(profit, 0); // the attacker paid two lots of fees for nothing
    }

    /// @notice SEC3, MEASURING the cap: a binary search finds the LARGEST front-run that still lets a victim
    ///         with a 1% limit trade, and the attacker's profit at that point. Result: the best possible sandwich
    ///         earns about 0.07 tokens, around 17× less than against an unprotected victim, and the victim loses
    ///         at most 1% by construction. This turns "slippage protection helps" into a measured bound.
    function test_Sandwich_ProfitIsCappedBySlippageTolerance() public {
        _seed();
        uint256 fairOut = amm.getAmountOut(VICTIM_IN, 1000e18, 1000e18);
        uint256 minOut = (fairOut * 99) / 100;

        // Binary search for the largest front-run size the victim's limit still allows.
        uint256 lo = 0;
        uint256 hi = 1000e18;
        while (lo < hi) {
            uint256 mid = (lo + hi + 1) / 2;
            uint256 snap = vm.snapshotState();
            (bool ok,,) = _sandwich(mid, minOut);
            vm.revertToState(snap);
            if (ok) lo = mid;
            else hi = mid - 1;
        }

        uint256 snap2 = vm.snapshotState();
        (, uint256 victimOut, int256 boundedProfit) = _sandwich(lo, minOut);
        vm.revertToState(snap2);
        (,, int256 unprotectedProfit) = _sandwich(100e18, 0);

        emit log_named_decimal_uint("largest allowed front-run", lo, 18);
        emit log_named_decimal_int("best profit with 1% limit", boundedProfit, 18);
        emit log_named_decimal_int("profit with no limit     ", unprotectedProfit, 18);
        assertGe(victimOut, minOut); // victim loss ≤ 1%
        assertLt(boundedProfit * 10, unprotectedProfit); // at least 10× smaller
    }

    /*//////////////////////////////////////////////////////////////
                 FIRST-DEPOSITOR INFLATION ATTACK (SEC2)
    //////////////////////////////////////////////////////////////*/

    /// @notice SEC2: the full attack recipe, plus the attacker's balance sheet. The attacker creates a tiny pool
    ///         (1 share), donates 1000 of each token to inflate the share price, and waits for a victim. Because
    ///         shares are priced on internal reserves (not balanceOf), the donation is credited to the VICTIM.
    ///         Result: the victim loses nothing, and the attacker loses almost the whole donation.
    function test_InflationAttack_AttackerLosesVictimKeepsFunds() public {
        uint256 attackerStart0 = token0.balanceOf(attacker);
        _add(attacker, 1001, 1001); // 1 share to the attacker, 1000 locked
        vm.startPrank(attacker);
        token0.transfer(address(amm), 1000e18);
        token1.transfer(address(amm), 1000e18);
        vm.stopPrank();

        uint256 victimStart0 = token0.balanceOf(alice);
        uint256 victimShares = _add(alice, 100e18, 100e18);
        assertGt(victimShares, 0, "victim must receive shares");
        _remove(alice, victimShares);
        assertGe(token0.balanceOf(alice), victimStart0, "victim must not lose");

        _remove(attacker, amm.balanceOf(attacker));
        assertLt(token0.balanceOf(attacker), attackerStart0 - 999e18, "attacker should lose the donation");
    }

    /*//////////////////////////////////////////////////////////////
                    NO-FREE-LUNCH PROPERTIES (fuzzed)
    //////////////////////////////////////////////////////////////*/

    /// @notice SR1/MQ3: a round trip token0 → token1 → token0 never returns more than it started with, for any
    ///         size. If it ever did, an attacker could loop it to drain the pool.
    function testFuzz_RoundTripSwapNeverProfits(uint256 amountIn) public {
        _seed();
        amountIn = bound(amountIn, 1e6, 1e24);
        uint256 got1 = _swap(trader, address(token0), amountIn);
        uint256 back0 = _swap(trader, address(token1), got1);
        assertLe(back0, amountIn);
    }

    /// @notice SR2/MQ3: depositing and immediately withdrawing never returns more than was deposited (rounding
    ///         always favours the pool), for any amounts, including lopsided ones that use the "excess" branches.
    function testFuzz_AddThenRemoveNeverProfits(uint256 a0, uint256 a1) public {
        _seed();
        a0 = bound(a0, 1e6, 1e24);
        a1 = bound(a1, 1e6, 1e24);
        uint256 shares = _add(bob, a0, a1);
        _remove(bob, shares);
        assertLe(token0.balanceOf(bob), START);
        assertLe(token1.balanceOf(bob), START);
    }

    /// @notice SR2: another user's deposit and withdrawal can never shrink an existing LP's claim on the reserves.
    function testFuzz_OthersCannotDiluteExistingLP(uint256 a0, uint256 a1) public {
        uint256 aliceShares = _seed();
        a0 = bound(a0, 1e6, 1e24);
        a1 = bound(a1, 1e6, 1e24);
        uint256 claim0Before = (aliceShares * amm.reserve0()) / amm.totalSupply();
        uint256 claim1Before = (aliceShares * amm.reserve1()) / amm.totalSupply();

        uint256 shares = _add(bob, a0, a1);
        _remove(bob, shares);

        assertGe((aliceShares * amm.reserve0()) / amm.totalSupply(), claim0Before);
        assertGe((aliceShares * amm.reserve1()) / amm.totalSupply(), claim1Before);
    }
}
