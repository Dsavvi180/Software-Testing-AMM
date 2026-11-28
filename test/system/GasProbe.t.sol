// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {AMM} from "../../src/AMM.sol";
import {CommitRevealSwap} from "../../src/CommitRevealSwap.sol";
import {AMMTestBase} from "../utils/AMMTestBase.sol";

/// @title  Measurement: gas cost of every user operation across many input sizes
/// @notice Requirement: MQ1 (gas budgets), a MEASURABLE quality attribute.
///         Level: SYSTEM (what a user actually pays per call).
///         Technique: instrumented measurement plus statistics.
///         - Each operation runs SAMPLES times with pseudo-random sizes. Before each call, vm.cool() marks the
///           contracts' storage as "cold", as it would be at the start of a real transaction. Without this, later
///           calls in the same test would look cheaper than they really are (EIP-2929 warm-access discount).
///         - vm.lastFrameGas() reads the gas used by exactly that call.
///         - Every run asserts the WORST case (max) against the budget, so this is also a regression gate.
///         - With GAS_PROBE=true it also writes every sample to docs/testing/evidence/gas-samples.csv, and
///           scripts/gas_stats.py turns that into mean / sd / median / p95 / max.
///         Why statistics: gas depends on the input and on storage state (e.g. writing a slot from zero costs
///         more), so a single example could hide an expensive case. See docs/testing/test-approaches.md B10.
///         Limitation: the 21,000 base transaction cost and the calldata cost are not included, so the numbers are
///         the cost of executing the function itself.
contract GasProbeTest is AMMTestBase {
    uint256 internal constant SAMPLES = 100;
    uint256 internal constant FIRST_DEPOSIT_SAMPLES = 20;
    string internal constant CSV = "docs/testing/evidence/gas-samples.csv";

    // Budgets from docs/testing/requirements.md MQ1.
    uint256 internal constant SWAP_BUDGET = 90_000;
    uint256 internal constant REMOVE_BUDGET = 100_000;
    uint256 internal constant FIRST_DEPOSIT_BUDGET = 250_000;
    uint256 internal constant LATER_DEPOSIT_BUDGET = 150_000;
    uint256 internal constant COMMIT_BUDGET = 50_000;
    uint256 internal constant REVEAL_BUDGET = 220_000;

    bool internal writeCsv;
    CommitRevealSwap internal crs;
    mapping(string => uint256) internal maxGas;

    function _coolAll() internal {
        vm.cool(address(amm));
        vm.cool(address(token0));
        vm.cool(address(token1));
        if (address(crs) != address(0)) vm.cool(address(crs));
    }

    function _record(string memory op, uint256 size) internal {
        uint256 used = vm.lastFrameGas().gasTotalUsed;
        if (used > maxGas[op]) maxGas[op] = used;
        if (writeCsv) vm.writeLine(CSV, string.concat(op, ",", vm.toString(size), ",", vm.toString(used)));
    }

    function test_GasProbe_AllOperationsWithinBudget() public {
        writeCsv = vm.envOr("GAS_PROBE", false);
        if (writeCsv) vm.writeFile(CSV, "operation,size_wei,gas\n");

        // First deposits: each needs a fresh, empty pool.
        for (uint256 i = 0; i < FIRST_DEPOSIT_SAMPLES; i++) {
            uint256 size = bound(uint256(keccak256(abi.encode("first", i))), 1e15, 1000e18);
            AMM fresh = new AMM(token0, token1);
            vm.startPrank(alice);
            token0.approve(address(fresh), type(uint256).max);
            token1.approve(address(fresh), type(uint256).max);
            vm.cool(address(fresh));
            vm.cool(address(token0));
            vm.cool(address(token1));
            fresh.addLiquidity(size, size, 0, 0, block.timestamp);
            vm.stopPrank();
            _record("addLiquidity_first", size);
        }

        _seed();
        crs = new CommitRevealSwap(amm);
        vm.startPrank(trader);
        token0.approve(address(crs), type(uint256).max);
        token1.approve(address(crs), type(uint256).max);
        vm.stopPrank();

        for (uint256 i = 0; i < SAMPLES; i++) {
            uint256 size = bound(uint256(keccak256(abi.encode(i))), 1e15, 50e18);

            _coolAll();
            vm.prank(trader);
            amm.swap(address(token0), size, 0, block.timestamp);
            _record("swap_0for1", size);

            _coolAll();
            vm.prank(trader);
            amm.swap(address(token1), size, 0, block.timestamp);
            _record("swap_1for0", size);

            uint256 size1 = amm.quote(size, amm.reserve0(), amm.reserve1());
            _coolAll();
            vm.prank(bob);
            uint256 shares = amm.addLiquidity(size, size1, 0, 0, block.timestamp);
            _record("addLiquidity_later", size);

            _coolAll();
            vm.prank(bob);
            amm.removeLiquidity(shares, 0, 0, block.timestamp);
            _record("removeLiquidity", size);

            uint256 deadline = block.timestamp + 1 hours;
            bytes32 c = crs.getCommitment(address(token0), size, 0, deadline, bytes32(i));
            _coolAll();
            vm.prank(trader);
            crs.commit(c);
            _record("commit", size);

            vm.roll(block.number + 1);
            _coolAll();
            vm.prank(trader);
            crs.reveal(address(token0), size, 0, deadline, bytes32(i));
            _record("reveal", size);
        }

        emit log_named_uint("max swap_0for1         ", maxGas["swap_0for1"]);
        emit log_named_uint("max swap_1for0         ", maxGas["swap_1for0"]);
        emit log_named_uint("max addLiquidity_first ", maxGas["addLiquidity_first"]);
        emit log_named_uint("max addLiquidity_later ", maxGas["addLiquidity_later"]);
        emit log_named_uint("max removeLiquidity    ", maxGas["removeLiquidity"]);
        emit log_named_uint("max commit             ", maxGas["commit"]);
        emit log_named_uint("max reveal             ", maxGas["reveal"]);

        assertLe(maxGas["swap_0for1"], SWAP_BUDGET, "swap 0->1 over budget");
        assertLe(maxGas["swap_1for0"], SWAP_BUDGET, "swap 1->0 over budget");
        assertLe(maxGas["addLiquidity_first"], FIRST_DEPOSIT_BUDGET, "first deposit over budget");
        assertLe(maxGas["addLiquidity_later"], LATER_DEPOSIT_BUDGET, "later deposit over budget");
        assertLe(maxGas["removeLiquidity"], REMOVE_BUDGET, "removeLiquidity over budget");
        assertLe(maxGas["commit"], COMMIT_BUDGET, "commit over budget");
        assertLe(maxGas["reveal"], REVEAL_BUDGET, "reveal over budget");
    }
}
