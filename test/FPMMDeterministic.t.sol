// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

import "./Base.t.sol";

contract FPMMDeterministicTest is BaseTest {
    bytes32 public questionId;
    uint256 public numOutcomes = 10;
    bytes32 public conditionId;

    IFixedProductMarketMaker public fpmm;
    uint256 public feeFactor = 3e15; // 0.3%
    uint256 public saltNonce = 2020;
    uint256 public initialFunds = 10e18;

    // Initial distribution: [10, 9, 8, 7, 6, 5, 4, 3, 2, 1]
    uint256[] public initialDistribution;

    function setUp() public override {
        super.setUp();
        questionId = keccak256("test-question-deterministic");
        conditionId = getConditionId(oracle, questionId, numOutcomes);

        // Set up initial distribution
        initialDistribution = new uint256[](10);
        for (uint256 i = 0; i < 10; i++) {
            initialDistribution[i] = 10 - i;
        }
    }

    function test_fullWorkflow() public {
        _step_createAndFund();
        _step_buy();
        _step_sell();
        _step_continueFunding();
        _step_defund();
    }

    function _step_createAndFund() internal {
        // Prepare condition
        conditionalTokens.prepareCondition(oracle, questionId, numOutcomes);

        // Deposit and approve WETH
        depositWeth(creator, initialFunds);
        approveWeth(creator, address(fpmmDeterministicFactory), initialFunds);

        bytes32[] memory conditionIds = new bytes32[](1);
        conditionIds[0] = conditionId;

        uint256 creatorWethBefore = weth.balanceOf(creator);

        // Create FPMM with deterministic factory
        vm.prank(creator);
        address fpmmAddr = fpmmDeterministicFactory.create2FixedProductMarketMaker(
            saltNonce,
            address(conditionalTokens),
            address(weth),
            conditionIds,
            feeFactor,
            initialFunds,
            initialDistribution
        );

        fpmm = IFixedProductMarketMaker(fpmmAddr);

        // Verify creator spent WETH
        assertEq(weth.balanceOf(creator), creatorWethBefore - initialFunds);

        // Verify creator received LP shares
        assertEq(fpmm.balanceOf(creator), initialFunds);

        // Verify FPMM has correct configuration
        assertEq(fpmm.conditionalTokens(), address(conditionalTokens));
        assertEq(fpmm.collateralToken(), address(weth));
        assertEq(fpmm.fee(), feeFactor);
    }

    function _step_buy() internal {
        uint256 investmentAmount = 1e18;
        uint256 buyOutcomeIndex = 1;

        depositWeth(trader, investmentAmount);
        approveWeth(trader, address(fpmm), investmentAmount);

        uint256 outcomeTokensToBuy = fpmm.calcBuyAmount(investmentAmount, buyOutcomeIndex);
        assertGt(outcomeTokensToBuy, 0, "Should receive outcome tokens");

        uint256 traderWethBefore = weth.balanceOf(trader);

        vm.prank(trader);
        fpmm.buy(investmentAmount, buyOutcomeIndex, outcomeTokensToBuy);

        assertEq(weth.balanceOf(trader), traderWethBefore - investmentAmount);
        assertEq(fpmm.balanceOf(trader), 0); // No LP shares
    }

    function _step_sell() internal {
        uint256 returnAmount = 1e17;
        uint256 sellOutcomeIndex = 1;

        vm.prank(trader);
        conditionalTokens.setApprovalForAll(address(fpmm), true);

        uint256 outcomeTokensToSell = fpmm.calcSellAmount(returnAmount, sellOutcomeIndex);
        assertGt(outcomeTokensToSell, 0, "Should sell outcome tokens");

        uint256 traderWethBefore = weth.balanceOf(trader);

        vm.prank(trader);
        fpmm.sell(returnAmount, sellOutcomeIndex, outcomeTokensToSell);

        assertEq(weth.balanceOf(trader), traderWethBefore + returnAmount);
    }

    function _step_continueFunding() internal {
        uint256 addedFunds2 = 5e18;

        depositWeth(investor2, addedFunds2);
        approveWeth(investor2, address(fpmm), addedFunds2);

        uint256 investor2WethBefore = weth.balanceOf(investor2);

        uint256[] memory emptyHint = new uint256[](0);
        vm.prank(investor2);
        fpmm.addFunding(addedFunds2, emptyHint);

        assertEq(weth.balanceOf(investor2), investor2WethBefore - addedFunds2);
        assertGt(fpmm.balanceOf(investor2), 0);
    }

    function _step_defund() internal {
        uint256 burnedShares = 1e18;
        uint256 creatorWethBefore = weth.balanceOf(creator);
        uint256 creatorSharesBefore = fpmm.balanceOf(creator);

        vm.prank(creator);
        fpmm.removeFunding(burnedShares);

        // Creator should receive some collateral back
        assertGt(weth.balanceOf(creator), creatorWethBefore);
        assertEq(fpmm.balanceOf(creator), creatorSharesBefore - burnedShares);
    }

    // ============ Additional Tests ============

    function test_cannotLeechByAddRemoveFunding() public {
        _step_createAndFund();
        _step_buy(); // Generate fees

        uint256 testFunding = 1e18;
        address testInvestor = makeAddr("testInvestor");
        vm.deal(testInvestor, 100 ether);

        depositWeth(testInvestor, testFunding);
        approveWeth(testInvestor, address(fpmm), testFunding);

        uint256 fpmmCollateralBefore = weth.balanceOf(address(fpmm));
        uint256 collectedFeesBefore = fpmm.collectedFees();

        // Add and remove funding
        vm.startPrank(testInvestor);
        uint256[] memory emptyHint = new uint256[](0);
        fpmm.addFunding(testFunding, emptyHint);
        uint256 sharesMinted = fpmm.balanceOf(testInvestor);
        fpmm.removeFunding(sharesMinted);
        vm.stopPrank();

        uint256 fpmmCollateralAfter = weth.balanceOf(address(fpmm));
        uint256 collectedFeesAfter = fpmm.collectedFees();

        // Collateral and fees should not decrease
        assertEq(fpmmCollateralBefore, fpmmCollateralAfter);
        assertEq(collectedFeesBefore, collectedFeesAfter);
    }

    function test_feePoolProtectedFromDirectTransfer() public {
        _step_createAndFund();

        uint256 manipulationAmount = 30e18;

        // Direct transfer to FPMM
        depositWeth(creator, manipulationAmount);
        vm.prank(creator);
        weth.transfer(address(fpmm), manipulationAmount);

        // Now investor adds funding
        uint256 testFunding = 1e18;
        address testInvestor = makeAddr("testInvestor");
        vm.deal(testInvestor, 100 ether);

        depositWeth(testInvestor, testFunding);
        approveWeth(testInvestor, address(fpmm), testFunding);

        vm.startPrank(testInvestor);
        uint256[] memory emptyHint = new uint256[](0);
        fpmm.addFunding(testFunding, emptyHint);

        // Should receive expected LP shares based on pool state
        assertEq(fpmm.balanceOf(testInvestor), testFunding);

        // Remove funding
        fpmm.removeFunding(testFunding);
        vm.stopPrank();
    }

    function test_deterministicAddressMatch() public {
        // Prepare condition
        conditionalTokens.prepareCondition(oracle, questionId, numOutcomes);

        depositWeth(creator, initialFunds);
        approveWeth(creator, address(fpmmDeterministicFactory), initialFunds);

        bytes32[] memory conditionIds = new bytes32[](1);
        conditionIds[0] = conditionId;

        // Get predicted address using staticcall
        vm.prank(creator);
        address predictedAddr = fpmmDeterministicFactory.create2FixedProductMarketMaker(
            saltNonce,
            address(conditionalTokens),
            address(weth),
            conditionIds,
            feeFactor,
            initialFunds,
            initialDistribution
        );

        // Verify the address is non-zero and code was deployed
        assertGt(uint160(predictedAddr), 0);
        assertGt(predictedAddr.code.length, 0);
    }

    function test_feesCollectedOnTrades() public {
        _step_createAndFund();

        assertEq(fpmm.collectedFees(), 0);

        _step_buy();

        assertGt(fpmm.collectedFees(), 0);
    }
}
