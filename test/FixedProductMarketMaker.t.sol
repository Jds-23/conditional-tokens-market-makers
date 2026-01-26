// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

import "./Base.t.sol";

contract FixedProductMarketMakerTest is BaseTest {
    bytes32 public questionId;
    uint256 public numOutcomes = 10; // Reduced from 64 for faster tests
    bytes32 public conditionId;

    IFixedProductMarketMaker public fpmm;
    uint256 public feeFactor = 3e15; // 0.3%

    // Track state across test steps
    uint256 public addedFunds1 = 10e18;
    uint256 public addedFunds2 = 5e18;
    uint256 public burnedShares1 = 5e18;

    function setUp() public override {
        super.setUp();
        questionId = keccak256("test-question");
        conditionId = getConditionId(oracle, questionId, numOutcomes);
    }

    function test_fullWorkflow() public {
        // Step 1: Create FPMM
        _step_create();

        // Step 2: Fund
        _step_fund();

        // Step 3: Buy tokens
        _step_buy();

        // Step 4: Sell tokens
        _step_sell();

        // Step 5: Continue funding
        _step_continueFunding();

        // Step 6: Defund
        _step_defund();
    }

    function _step_create() internal {
        // Prepare condition
        conditionalTokens.prepareCondition(oracle, questionId, numOutcomes);

        // Create FPMM
        bytes32[] memory conditionIds = new bytes32[](1);
        conditionIds[0] = conditionId;

        vm.prank(creator);
        address fpmmAddr = fpmmFactory.createFixedProductMarketMaker(
            address(conditionalTokens),
            address(weth),
            conditionIds,
            feeFactor
        );

        fpmm = IFixedProductMarketMaker(fpmmAddr);

        assertEq(fpmm.conditionalTokens(), address(conditionalTokens));
        assertEq(fpmm.collateralToken(), address(weth));
        assertEq(fpmm.fee(), feeFactor);
    }

    function _step_fund() internal {
        uint256[] memory initialDistribution = new uint256[](0);

        // Deposit WETH and approve
        depositWeth(investor1, addedFunds1);
        approveWeth(investor1, address(fpmm), addedFunds1);

        uint256 investor1WethBefore = weth.balanceOf(investor1);
        uint256 investor1SharesBefore = fpmm.balanceOf(investor1);

        // Add funding
        vm.prank(investor1);
        fpmm.addFunding(addedFunds1, initialDistribution);

        // Verify balances changed correctly
        assertEq(weth.balanceOf(investor1), investor1WethBefore - addedFunds1);
        assertEq(fpmm.balanceOf(investor1), investor1SharesBefore + addedFunds1);
    }

    function _step_buy() internal {
        uint256 investmentAmount = 1e18;
        uint256 buyOutcomeIndex = 1;

        // Deposit WETH for trader
        depositWeth(trader, investmentAmount);
        approveWeth(trader, address(fpmm), investmentAmount);

        uint256 outcomeTokensToBuy = fpmm.calcBuyAmount(investmentAmount, buyOutcomeIndex);
        assertGt(outcomeTokensToBuy, 0, "Should receive outcome tokens");

        uint256 traderWethBefore = weth.balanceOf(trader);

        // Buy tokens
        vm.prank(trader);
        fpmm.buy(investmentAmount, buyOutcomeIndex, outcomeTokensToBuy);

        // Verify trader spent WETH
        assertEq(weth.balanceOf(trader), traderWethBefore - investmentAmount);
        // Trader should have no LP shares
        assertEq(fpmm.balanceOf(trader), 0);
    }

    function _step_sell() internal {
        uint256 returnAmount = 5e17;
        uint256 sellOutcomeIndex = 1;

        // Approve conditional tokens transfer
        vm.prank(trader);
        conditionalTokens.setApprovalForAll(address(fpmm), true);

        uint256 outcomeTokensToSell = fpmm.calcSellAmount(returnAmount, sellOutcomeIndex);
        assertGt(outcomeTokensToSell, 0, "Should sell outcome tokens");

        uint256 traderWethBefore = weth.balanceOf(trader);

        // Sell tokens
        vm.prank(trader);
        fpmm.sell(returnAmount, sellOutcomeIndex, outcomeTokensToSell);

        // Verify trader received WETH
        assertEq(weth.balanceOf(trader), traderWethBefore + returnAmount);
    }

    function _step_continueFunding() internal {
        // Deposit and approve for investor2
        depositWeth(investor2, addedFunds2);
        approveWeth(investor2, address(fpmm), addedFunds2);

        uint256[] memory emptyHint = new uint256[](0);

        uint256 investor2WethBefore = weth.balanceOf(investor2);

        // Add funding
        vm.prank(investor2);
        fpmm.addFunding(addedFunds2, emptyHint);

        // Verify investor2 balances
        assertEq(weth.balanceOf(investor2), investor2WethBefore - addedFunds2);
        assertGt(fpmm.balanceOf(investor2), 0);
    }

    function _step_defund() internal {
        uint256 investor1BalanceBefore = fpmm.balanceOf(investor1);
        uint256 investor1WethBefore = weth.balanceOf(investor1);

        // Remove funding
        vm.prank(investor1);
        fpmm.removeFunding(burnedShares1);

        // Verify investor1 received some collateral
        assertGt(weth.balanceOf(investor1), investor1WethBefore);
        assertEq(fpmm.balanceOf(investor1), investor1BalanceBefore - burnedShares1);
    }

    // ============ Additional Edge Case Tests ============

    function test_cannotAddZeroFunding() public {
        _step_create();

        uint256[] memory emptyHint = new uint256[](0);

        vm.prank(investor1);
        vm.expectRevert("funding must be non-zero");
        fpmm.addFunding(0, emptyHint);
    }

    function test_calcBuyAmountReturnsCorrectValue() public {
        _step_create();
        _step_fund();

        uint256 investmentAmount = 1e18;

        // Calculate for a few outcomes
        for (uint256 i = 0; i < 3; i++) {
            uint256 buyAmount = fpmm.calcBuyAmount(investmentAmount, i);
            assertGt(buyAmount, 0, "Buy amount should be positive");
        }
    }

    function test_calcSellAmountReturnsCorrectValue() public {
        _step_create();
        _step_fund();
        _step_buy();

        uint256 returnAmount = 1e17;

        // Can calculate sell amount for the outcome we bought
        uint256 sellAmount = fpmm.calcSellAmount(returnAmount, 1);
        assertGt(sellAmount, 0, "Sell amount should be positive");
    }

    function test_feesAreCollected() public {
        _step_create();
        _step_fund();

        // Check initial fees
        assertEq(fpmm.collectedFees(), 0);

        // Buy to generate fees
        _step_buy();

        // Fees should be collected
        assertGt(fpmm.collectedFees(), 0);
    }

    function test_canWithdrawFees() public {
        _step_create();
        _step_fund();
        _step_buy();

        uint256 fees = fpmm.feesWithdrawableBy(investor1);
        assertGt(fees, 0, "Should have withdrawable fees");

        uint256 investor1WethBefore = weth.balanceOf(investor1);

        vm.prank(investor1);
        fpmm.withdrawFees(investor1);

        assertGt(weth.balanceOf(investor1), investor1WethBefore);
    }
}
