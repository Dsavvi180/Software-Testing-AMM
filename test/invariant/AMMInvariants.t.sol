// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {Test, console} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {AMM} from "../../src/AMM.sol";
import {CommitRevealSwap} from "../../src/CommitRevealSwap.sol";
import {MockERC20} from "../AMM.t.sol";
import {AMMHandler} from "./AMMHandler.sol";

/// @title  Stateful invariant tests: properties that must hold after ANY sequence of actions by ANY users
/// @notice Requirements: SR1, SR2, SR3, LIV1, plus accounting consistency.
///         Level: SYSTEM. Technique: stateful invariant fuzzing (docs/testing/test-approaches.md B5).
///         Foundry runs `runs` independent campaigns. Each starts from setUp() and makes `depth` random handler
///         calls (add / remove / swap / donate / commit-reveal / time). After EVERY call, every `invariant_*`
///         function below must hold. A failure is shrunk to the shortest call sequence that breaks it.
///         Why: most real DeFi exploits are SEQUENCES (deposit, manipulate, withdraw) by DIFFERENT accounts.
///         Example tests check the sequences we thought of; this checks thousands we did not.
///         Settings: default profile 256 runs × 50 calls; ci profile 512 runs × 100 calls (foundry.toml).
contract AMMInvariantsTest is StdInvariant, Test {
    AMM internal amm;
    CommitRevealSwap internal crs;
    MockERC20 internal token0;
    MockERC20 internal token1;
    AMMHandler internal handler;
    address internal constant DEAD = 0x000000000000000000000000000000000000dEaD;

    function setUp() public {
        token0 = new MockERC20("Token 0", "TK0");
        token1 = new MockERC20("Token 1", "TK1");
        amm = new AMM(token0, token1);
        crs = new CommitRevealSwap(amm);
        handler = new AMMHandler(amm, crs, token0, token1);
        handler.seed(1000e18, 1000e18);

        // Only the handler's actions are fuzzed, never its helper or seed functions.
        bytes4[] memory selectors = new bytes4[](6);
        selectors[0] = AMMHandler.addLiquidity.selector;
        selectors[1] = AMMHandler.removeLiquidity.selector;
        selectors[2] = AMMHandler.swap.selector;
        selectors[3] = AMMHandler.donate.selector;
        selectors[4] = AMMHandler.commitAndReveal.selector;
        selectors[5] = AMMHandler.passTime.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetContract(address(handler));
    }

    /// @notice SR1: the recorded reserves always equal the tokens the pool really holds, once any action has
    ///         synced. Donations are the one allowed gap (they show up at the next action), so they are allowed
    ///         for here: reserves ≤ balance, and the difference never exceeds what was donated.
    function invariant_ReservesMatchBalances() public view {
        uint256 bal0 = token0.balanceOf(address(amm));
        uint256 bal1 = token1.balanceOf(address(amm));
        assertLe(amm.reserve0(), bal0, "reserve0 > balance: pool thinks it has tokens it does not");
        assertLe(amm.reserve1(), bal1, "reserve1 > balance");
        assertLe(bal0 - amm.reserve0(), handler.ghost_donated0(), "unexplained token0 surplus");
        assertLe(bal1 - amm.reserve1(), handler.ghost_donated1(), "unexplained token1 surplus");
    }

    /// @notice SR1: no successful swap, direct or through commit-reveal, ever lowered k = reserve0 · reserve1.
    function invariant_KNeverDecreasesOnSwap() public view {
        assertFalse(handler.ghost_kDecreasedOnSwap(), "a swap lowered k");
    }

    /// @notice SR2: the value of one LP share (k / S²) never fell, whatever anyone did. Informal argument for why
    ///         it should hold: swaps raise k with S fixed; deposits mint L ≤ (fraction of each reserve added)·S;
    ///         withdrawals pay floor(L·r/S) ≤ the exact share; donations raise reserves with S fixed. See
    ///         docs/testing/requirements.md SR2.
    function invariant_ValuePerShareNeverDecreases() public view {
        assertFalse(handler.ghost_valuePerShareDecreased(), "an action diluted LPs");
    }

    /// @notice SR3: the pool can never be emptied or reset. The 1000 locked shares stay locked, supply never
    ///         drops below them, and both reserves stay positive.
    function invariant_PoolNeverEmpties() public view {
        assertEq(amm.balanceOf(DEAD), 1000, "locked liquidity moved");
        assertGe(amm.totalSupply(), 1000, "supply below minimum");
        assertGt(amm.reserve0(), 0, "reserve0 emptied");
        assertGt(amm.reserve1(), 0, "reserve1 emptied");
    }

    /// @notice Accounting: every LP token in existence belongs to a known holder (the actors or DEAD). A mismatch
    ///         would mean shares were created or destroyed outside add/removeLiquidity.
    function invariant_SupplyEqualsSumOfHolders() public view {
        uint256 sum = amm.balanceOf(DEAD);
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            sum += amm.balanceOf(handler.actors(i));
        }
        assertEq(amm.totalSupply(), sum);
    }

    /// @notice LIV1 (liveness): in EVERY reachable state, every LP can withdraw their whole position. Each exit is
    ///         tried inside a state snapshot and rolled back, so the campaign continues unchanged. The only
    ///         allowed failure is a position so small its payout rounds to 0.
    function invariant_EveryLPCanAlwaysWithdraw() public {
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            address lp = handler.actors(i);
            uint256 shares = amm.balanceOf(lp);
            if (shares == 0) continue;
            bool dust = (shares * amm.reserve0()) / amm.totalSupply() == 0
                || (shares * amm.reserve1()) / amm.totalSupply() == 0;

            uint256 snap = vm.snapshotState();
            vm.prank(lp);
            try amm.removeLiquidity(shares, 0, 0, block.timestamp) {}
            catch {
                assertTrue(dust, "an LP could not withdraw: funds locked");
            }
            vm.revertToState(snap);
        }
    }

    /// @notice The wrapper is pass-through only: it never keeps anyone's tokens between calls.
    function invariant_WrapperHoldsNoTokens() public view {
        assertEq(token0.balanceOf(address(crs)), 0);
        assertEq(token1.balanceOf(address(crs)), 0);
    }

    /// @notice Instrumentation output: after each campaign, prints what the handler actually did (run with -vv).
    ///         Evidence that the invariants were checked against real activity, not reverted no-ops.
    function afterInvariant() external view {
        console.log("succeeded: add %s | remove %s | swap %s", _s("addLiquidity"), _s("removeLiquidity"), _s("swap"));
        console.log(
            "succeeded: donate %s | commitReveal %s | time %s", _s("donate"), _s("commitAndReveal"), _s("passTime")
        );
        console.log("skipped:   add %s | remove %s | swap %s", _k("addLiquidity"), _k("removeLiquidity"), _k("swap"));
    }

    function _s(string memory action) internal view returns (uint256) {
        return handler.succeeded(action);
    }

    function _k(string memory action) internal view returns (uint256) {
        return handler.skipped(action);
    }
}
