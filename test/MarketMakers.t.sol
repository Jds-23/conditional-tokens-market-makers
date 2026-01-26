// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

import "./Base.t.sol";

contract MarketMakersTest is BaseTest {
    uint256 public numOutcomes = 2;

    function setUp() public override {
        super.setUp();
        // No whitelist for basic tests (use zero address)
    }

    function _createLMSR(
        address _investor,
        uint256 _funding,
        uint64 _feeFactor
    ) internal returns (ILMSRMarketMaker, bytes32) {
        bytes32 questionId = keccak256(abi.encodePacked("mm-test", _investor, _funding, block.timestamp));
        conditionalTokens.prepareCondition(oracle, questionId, numOutcomes);
        bytes32 conditionId = getConditionId(oracle, questionId, numOutcomes);

        depositWeth(_investor, _funding);
        approveWeth(_investor, address(lmsrFactory), _funding);

        bytes32[] memory conditionIds = new bytes32[](1);
        conditionIds[0] = conditionId;

        // Use zero address for whitelist (no whitelist restriction)
        vm.prank(_investor);
        address lmsrAddr = lmsrFactory.createLMSRMarketMaker(
            address(conditionalTokens),
            address(weth),
            conditionIds,
            _feeFactor,
            address(0), // no whitelist
            _funding
        );

        return (ILMSRMarketMaker(lmsrAddr), conditionId);
    }

    function test_priceMovesToZeroAfterSelling() public {
        uint256 funding = 1e17;
        (ILMSRMarketMaker lmsr, bytes32 conditionId) = _createLMSR(investor1, funding, 0);

        // Trader splits collateral to get outcome tokens
        uint256 tokenCount = 1e18;
        uint256 loopCount = 10;
        uint256 totalTokens = tokenCount * loopCount;

        depositWeth(trader, totalTokens);
        approveWeth(trader, address(conditionalTokens), totalTokens);

        // Create partition array
        uint256[] memory partition = new uint256[](numOutcomes);
        for (uint256 i = 0; i < numOutcomes; i++) {
            partition[i] = 1 << i;
        }

        vm.prank(trader);
        conditionalTokens.splitPosition(
            address(weth),
            bytes32(0),
            conditionId,
            partition,
            totalTokens
        );

        vm.prank(trader);
        conditionalTokens.setApprovalForAll(address(lmsr), true);

        uint256 traderWethBefore = weth.balanceOf(trader);
        uint256 outcome = 1;

        // Sell tokens repeatedly
        for (uint256 i = 0; i < loopCount; i++) {
            int256[] memory amounts = new int256[](numOutcomes);
            amounts[outcome] = -int256(tokenCount);

            int256 profit = -lmsr.calcNetCost(amounts);
            if (profit == 0) break;

            vm.prank(trader);
            lmsr.trade(amounts, -profit);
        }

        // Trader should have received ETH
        assertGt(weth.balanceOf(trader), traderWethBefore);

        // Price should approach 0
        uint256 price = lmsr.calcMarginalPrice(uint8(outcome));
        // In 64.64 fixed point, 0.1 = 0.1 * 2^64 ≈ 1.8e18
        assertLt(price, 2e18); // price < 0.1 approximately
    }

    function test_priceMovesToOneAfterBuying() public {
        uint256 funding = 1e17;
        (ILMSRMarketMaker lmsr,) = _createLMSR(investor1, funding, 0);

        uint256 tokenCount = 1e18;
        uint256 loopCount = 10;

        depositWeth(trader, tokenCount * loopCount);

        uint256 outcome = 1;
        int256 lastCost = 0;

        for (uint256 i = 0; i < loopCount; i++) {
            int256[] memory amounts = new int256[](numOutcomes);
            amounts[outcome] = int256(tokenCount);

            int256 cost = lmsr.calcNetCost(amounts);
            if (cost < 0) break; // Sanity check

            approveWeth(trader, address(lmsr), uint256(cost));

            vm.prank(trader);
            lmsr.trade(amounts, cost);

            lastCost = cost;
        }

        // Cost should approach tokenCount (price → 1)
        assertGe(lastCost, int256(tokenCount));

        // Price should approach 1
        uint256 price = lmsr.calcMarginalPrice(uint8(outcome));
        uint256 ONE_64x64 = 1 << 64;
        // Price should be > 0.9 in 64.64 format
        assertGt(price, (ONE_64x64 * 9) / 10);
    }

    function test_buyAndSellInSameTransaction() public {
        uint256 funding = 1e18;
        numOutcomes = 4;
        (ILMSRMarketMaker lmsr, bytes32 conditionId) = _createLMSR(investor1, funding, 0);

        // Split to get outcome tokens
        uint256 initialTokens = 1e18;
        uint256 initialWeth = 10e18;

        depositWeth(trader, initialTokens + initialWeth);
        approveWeth(trader, address(conditionalTokens), initialTokens);

        uint256[] memory partition = new uint256[](numOutcomes);
        for (uint256 i = 0; i < numOutcomes; i++) {
            partition[i] = 1 << i;
        }

        vm.prank(trader);
        conditionalTokens.splitPosition(address(weth), bytes32(0), conditionId, partition, initialTokens);

        // Mixed buy/sell trade
        int256[] memory amounts = new int256[](4);
        amounts[0] = 5e17;    // buy
        amounts[1] = -1e18;   // sell
        amounts[2] = -1e17;   // sell
        amounts[3] = 2e18;    // buy

        int256 cost = lmsr.calcNetCost(amounts);

        if (cost > 0) {
            approveWeth(trader, address(lmsr), uint256(cost));
        }

        vm.prank(trader);
        conditionalTokens.setApprovalForAll(address(lmsr), true);

        uint256 traderWethBefore = weth.balanceOf(trader);

        vm.prank(trader);
        lmsr.trade(amounts, cost);

        // Verify trade completed (WETH changed by cost)
        if (cost > 0) {
            assertEq(weth.balanceOf(trader), traderWethBefore - uint256(cost));
        } else {
            assertEq(weth.balanceOf(trader), traderWethBefore + uint256(-cost));
        }
    }
}

contract LMSRMarketMakerTest is BaseTest {
    uint256 public numOutcomes = 2;
    bytes32 public questionId;
    bytes32 public conditionId;

    function setUp() public override {
        super.setUp();
    }

    function _prepareCondition() internal {
        questionId = keccak256(abi.encodePacked("lmsr-test", block.timestamp));
        conditionalTokens.prepareCondition(oracle, questionId, numOutcomes);
        conditionId = getConditionId(oracle, questionId, numOutcomes);
    }

    function test_createAndClose() public {
        _prepareCondition();

        uint256 funding = 100;
        depositWeth(investor1, funding);
        approveWeth(investor1, address(lmsrFactory), funding);

        bytes32[] memory conditionIds = new bytes32[](1);
        conditionIds[0] = conditionId;

        vm.prank(investor1);
        address lmsrAddr = lmsrFactory.createLMSRMarketMaker(
            address(conditionalTokens),
            address(weth),
            conditionIds,
            0,
            address(whitelist),
            funding
        );

        ILMSRMarketMaker lmsr = ILMSRMarketMaker(lmsrAddr);

        // Close the market
        vm.prank(investor1);
        lmsr.close();

        // Stage should be closed (Running=0, Paused=1, Closed=2)
        assertEq(lmsr.stage(), 2);

        // Cannot close twice
        vm.prank(investor1);
        vm.expectRevert();
        lmsr.close();

        // Merge positions to get collateral back
        vm.prank(investor1);
        conditionalTokens.setApprovalForAll(lmsrAddr, true);

        uint256[] memory partition = new uint256[](numOutcomes);
        for (uint256 i = 0; i < numOutcomes; i++) {
            partition[i] = 1 << i;
        }

        vm.prank(investor1);
        conditionalTokens.mergePositions(address(weth), bytes32(0), conditionId, partition, funding);

        assertEq(weth.balanceOf(investor1), funding);
    }

    function test_buyingAndSellingWithFees() public {
        _prepareCondition();

        uint64 feeFactor = 5e16; // 5%
        uint256 funding = 1e18;

        depositWeth(investor1, funding);
        approveWeth(investor1, address(lmsrFactory), funding);

        // Whitelist the trader
        address[] memory toWhitelist = new address[](1);
        toWhitelist[0] = trader;
        whitelist.addToWhitelist(toWhitelist);

        bytes32[] memory conditionIds = new bytes32[](1);
        conditionIds[0] = conditionId;

        vm.prank(investor1);
        address lmsrAddr = lmsrFactory.createLMSRMarketMaker(
            address(conditionalTokens),
            address(weth),
            conditionIds,
            feeFactor,
            address(whitelist),
            funding
        );

        ILMSRMarketMaker lmsr = ILMSRMarketMaker(lmsrAddr);

        // Buy tokens
        uint256 tokenCount = 1e15;
        int256[] memory buyAmounts = new int256[](numOutcomes);
        buyAmounts[0] = int256(tokenCount);

        int256 outcomeTokenCost = lmsr.calcNetCost(buyAmounts);
        uint256 fee = lmsr.calcMarketFee(uint256(outcomeTokenCost));

        // Fee should be 5%
        assertEq(fee, uint256(outcomeTokenCost) * 5 / 100);

        uint256 totalCost = uint256(outcomeTokenCost) + fee;
        depositWeth(trader, totalCost);
        approveWeth(trader, lmsrAddr, totalCost);

        vm.prank(trader);
        lmsr.trade(buyAmounts, int256(totalCost));

        assertEq(weth.balanceOf(trader), 0);

        // Sell tokens
        int256[] memory sellAmounts = new int256[](numOutcomes);
        sellAmounts[0] = -int256(tokenCount);

        int256 outcomeTokenProfit = -lmsr.calcNetCost(sellAmounts);
        uint256 sellFee = lmsr.calcMarketFee(uint256(outcomeTokenProfit));
        int256 netProfit = outcomeTokenProfit - int256(sellFee);

        vm.prank(trader);
        conditionalTokens.setApprovalForAll(lmsrAddr, true);

        vm.prank(trader);
        lmsr.trade(sellAmounts, -netProfit);

        assertEq(weth.balanceOf(trader), uint256(netProfit));
    }

    function test_shortSelling() public {
        _prepareCondition();

        uint64 feeFactor = 50000; // 5% in different scale
        uint256 funding = 1e18;

        depositWeth(investor1, funding);
        approveWeth(investor1, address(lmsrFactory), funding);

        // Whitelist investor
        address[] memory toWhitelist = new address[](1);
        toWhitelist[0] = investor1;
        whitelist.addToWhitelist(toWhitelist);

        bytes32[] memory conditionIds = new bytes32[](1);
        conditionIds[0] = conditionId;

        vm.prank(investor1);
        address lmsrAddr = lmsrFactory.createLMSRMarketMaker(
            address(conditionalTokens),
            address(weth),
            conditionIds,
            feeFactor,
            address(whitelist),
            funding
        );

        ILMSRMarketMaker lmsr = ILMSRMarketMaker(lmsrAddr);

        // Short sell - buy all outcomes except one
        uint256 tokenCount = 1e15;
        int256[] memory amounts = new int256[](numOutcomes);
        // Buy outcome 1 (short outcome 0)
        amounts[1] = int256(tokenCount);

        int256 cost = lmsr.calcNetCost(amounts);
        uint256 fee = lmsr.calcMarketFee(uint256(cost));
        uint256 totalCost = uint256(cost) + fee;

        depositWeth(investor1, totalCost);
        approveWeth(investor1, lmsrAddr, totalCost);

        uint256 balBefore = weth.balanceOf(investor1);

        vm.prank(investor1);
        lmsr.trade(amounts, int256(totalCost));

        assertEq(weth.balanceOf(investor1), balBefore - totalCost);
    }

    function test_tradingStress() public {
        _prepareCondition();

        uint256 funding = 1e16;

        depositWeth(trader, funding);
        approveWeth(trader, address(lmsrFactory), funding);

        bytes32[] memory conditionIds = new bytes32[](1);
        conditionIds[0] = conditionId;

        vm.prank(trader);
        address lmsrAddr = lmsrFactory.createLMSRMarketMaker(
            address(conditionalTokens),
            address(weth),
            conditionIds,
            0, // no fees
            address(0), // no whitelist
            funding
        );

        ILMSRMarketMaker lmsr = ILMSRMarketMaker(lmsrAddr);

        // Get outcome tokens via split
        uint256 tradingStipend = 1e19;
        depositWeth(trader, tradingStipend * 2);
        approveWeth(trader, address(conditionalTokens), tradingStipend);

        uint256[] memory partition = new uint256[](numOutcomes);
        for (uint256 i = 0; i < numOutcomes; i++) {
            partition[i] = 1 << i;
        }

        vm.prank(trader);
        conditionalTokens.splitPosition(address(weth), bytes32(0), conditionId, partition, tradingStipend);

        // Approve max for trading
        approveWeth(trader, lmsrAddr, type(uint256).max);
        vm.prank(trader);
        conditionalTokens.setApprovalForAll(lmsrAddr, true);

        // Random trades
        for (uint256 i = 0; i < 10; i++) {
            int256[] memory amounts = new int256[](numOutcomes);
            // Pseudo-random trade amounts
            amounts[0] = int256(int256(uint256(keccak256(abi.encodePacked(i, "a")))) % 1e16);
            amounts[1] = int256(int256(uint256(keccak256(abi.encodePacked(i, "b")))) % 1e16);
            // Make some negative
            if (i % 3 == 0) amounts[0] = -amounts[0];
            if (i % 2 == 0) amounts[1] = -amounts[1];

            int256 netCost = lmsr.calcNetCost(amounts);

            vm.prank(trader);
            lmsr.trade(amounts, netCost);
        }
    }
}

/// @title Tests for exact-in/out trading
contract LMSRExactInOutTest is BaseTest {
    uint256 public numOutcomes = 2;
    bytes32 public questionId;
    bytes32 public conditionId;
    uint256 private nonce;

    function setUp() public override {
        super.setUp();
    }

    function _prepareCondition() internal {
        nonce++;
        questionId = keccak256(abi.encodePacked("exact-inout-test", block.timestamp, nonce));
        conditionalTokens.prepareCondition(oracle, questionId, numOutcomes);
        conditionId = getConditionId(oracle, questionId, numOutcomes);
    }

    function _createLMSR(uint256 funding, uint64 feeFactor) internal returns (ILMSRMarketMaker, bytes32) {
        _prepareCondition();
        depositWeth(investor1, funding);
        approveWeth(investor1, address(lmsrFactory), funding);

        bytes32[] memory conditionIds = new bytes32[](1);
        conditionIds[0] = conditionId;

        vm.prank(investor1);
        address lmsrAddr = lmsrFactory.createLMSRMarketMaker(
            address(conditionalTokens),
            address(weth),
            conditionIds,
            feeFactor,
            address(0),
            funding
        );

        return (ILMSRMarketMaker(lmsrAddr), conditionId);
    }

    // ============ Buy Exact-In Tests ============

    function test_buyExactIn_basic() public {
        uint256 funding = 1e18;
        (ILMSRMarketMaker lmsr,) = _createLMSR(funding, 0);

        uint256 collateralToSpend = 1e17;
        uint8 outcomeIndex = 0;

        // Calculate expected tokens
        uint256 expectedTokens = lmsr.calcBuyAmountExactIn(collateralToSpend, outcomeIndex);
        assertGt(expectedTokens, 0, "should receive tokens");

        // Deposit and approve
        depositWeth(trader, collateralToSpend);
        approveWeth(trader, address(lmsr), collateralToSpend);

        uint256 wethBefore = weth.balanceOf(trader);

        // Execute buy
        vm.prank(trader);
        uint256 tokensReceived = lmsr.buyExactIn(collateralToSpend, outcomeIndex, expectedTokens);

        assertEq(tokensReceived, expectedTokens, "tokens mismatch");
        assertLe(weth.balanceOf(trader), wethBefore, "spent weth");
    }

    function test_buyExactIn_equivalence() public {
        uint256 funding = 1e18;
        (ILMSRMarketMaker lmsr,) = _createLMSR(funding, 0);

        uint256 collateralToSpend = 5e16;
        uint8 outcomeIndex = 1;

        // Calculate tokens via exactIn
        uint256 tokensExactIn = lmsr.calcBuyAmountExactIn(collateralToSpend, outcomeIndex);

        // Calculate cost via trade for same tokens
        int256[] memory amounts = new int256[](numOutcomes);
        amounts[outcomeIndex] = int256(tokensExactIn);
        int256 tradeCost = lmsr.calcNetCost(amounts);

        // Costs should be close (within fee tolerance)
        assertLe(uint256(tradeCost), collateralToSpend, "trade cost <= input");
        // Allow some rounding tolerance
        assertGe(uint256(tradeCost), collateralToSpend * 95 / 100, "costs reasonably close");
    }

    function test_buyExactIn_slippageProtection() public {
        uint256 funding = 1e18;
        (ILMSRMarketMaker lmsr,) = _createLMSR(funding, 0);

        uint256 collateralToSpend = 1e17;
        uint8 outcomeIndex = 0;

        uint256 expectedTokens = lmsr.calcBuyAmountExactIn(collateralToSpend, outcomeIndex);

        depositWeth(trader, collateralToSpend);
        approveWeth(trader, address(lmsr), collateralToSpend);

        // Request more tokens than possible - should revert
        vm.prank(trader);
        vm.expectRevert();
        lmsr.buyExactIn(collateralToSpend, outcomeIndex, expectedTokens + 1e18);
    }

    function test_buyExactIn_withFees() public {
        uint256 funding = 1e18;
        uint64 feeFactor = 5e16; // 5%
        (ILMSRMarketMaker lmsr,) = _createLMSR(funding, feeFactor);

        uint256 collateralToSpend = 1e17;
        uint8 outcomeIndex = 0;

        // With fees, should get fewer tokens
        uint256 tokensWithFee = lmsr.calcBuyAmountExactIn(collateralToSpend, outcomeIndex);

        // Create another LMSR without fees for comparison
        (ILMSRMarketMaker lmsrNoFee,) = _createLMSR(funding, 0);
        uint256 tokensNoFee = lmsrNoFee.calcBuyAmountExactIn(collateralToSpend, outcomeIndex);

        assertLt(tokensWithFee, tokensNoFee, "fee reduces tokens received");

        // Execute trade with fee
        depositWeth(trader, collateralToSpend);
        approveWeth(trader, address(lmsr), collateralToSpend);

        vm.prank(trader);
        uint256 received = lmsr.buyExactIn(collateralToSpend, outcomeIndex, 0);
        assertEq(received, tokensWithFee, "received matches calc");
    }

    // ============ Sell Exact-Out Tests ============

    function test_sellExactOut_basic() public {
        uint256 funding = 1e18;
        (ILMSRMarketMaker lmsr,) = _createLMSR(funding, 0);

        // First buy some tokens
        uint256 tokensToBuy = 1e17;
        uint8 outcomeIndex = 0;

        int256[] memory buyAmounts = new int256[](numOutcomes);
        buyAmounts[outcomeIndex] = int256(tokensToBuy);
        int256 buyCost = lmsr.calcNetCost(buyAmounts);

        depositWeth(trader, uint256(buyCost));
        approveWeth(trader, address(lmsr), uint256(buyCost));

        vm.prank(trader);
        lmsr.trade(buyAmounts, buyCost);

        // Now test sellExactOut
        uint256 desiredCollateral = 1e16;
        uint256 tokensToSell = lmsr.calcSellAmountExactOut(desiredCollateral, outcomeIndex);
        assertGt(tokensToSell, 0, "should need tokens to sell");

        // Approve tokens
        vm.prank(trader);
        conditionalTokens.setApprovalForAll(address(lmsr), true);

        uint256 wethBefore = weth.balanceOf(trader);

        // Execute sell
        vm.prank(trader);
        uint256 tokensSold = lmsr.sellExactOut(desiredCollateral, outcomeIndex, tokensToSell);

        assertEq(tokensSold, tokensToSell, "tokens sold mismatch");
        assertGe(weth.balanceOf(trader), wethBefore + desiredCollateral, "received collateral");
    }

    function test_sellExactOut_equivalence() public {
        uint256 funding = 1e18;
        (ILMSRMarketMaker lmsr, bytes32 cid) = _createLMSR(funding, 0);

        // First get some tokens via split
        uint256 splitAmount = 1e18;
        depositWeth(trader, splitAmount);
        approveWeth(trader, address(conditionalTokens), splitAmount);

        uint256[] memory partition = new uint256[](numOutcomes);
        for (uint256 i = 0; i < numOutcomes; i++) {
            partition[i] = 1 << i;
        }

        vm.prank(trader);
        conditionalTokens.splitPosition(address(weth), bytes32(0), cid, partition, splitAmount);

        uint8 outcomeIndex = 0;
        uint256 desiredCollateral = 5e16;

        // Calculate tokens via exactOut
        uint256 tokensExactOut = lmsr.calcSellAmountExactOut(desiredCollateral, outcomeIndex);

        // Calculate profit via trade for same tokens
        int256[] memory amounts = new int256[](numOutcomes);
        amounts[outcomeIndex] = -int256(tokensExactOut);
        int256 tradeProfit = -lmsr.calcNetCost(amounts); // negative cost = profit

        // Profit should be close to desired collateral
        assertGe(uint256(tradeProfit), desiredCollateral * 95 / 100, "profit >= 95% desired");
        assertLe(uint256(tradeProfit), desiredCollateral * 105 / 100, "profit <= 105% desired");
    }

    function test_sellExactOut_slippageProtection() public {
        uint256 funding = 1e18;
        (ILMSRMarketMaker lmsr, bytes32 cid) = _createLMSR(funding, 0);

        // Get tokens
        uint256 splitAmount = 1e18;
        depositWeth(trader, splitAmount);
        approveWeth(trader, address(conditionalTokens), splitAmount);

        uint256[] memory partition = new uint256[](numOutcomes);
        for (uint256 i = 0; i < numOutcomes; i++) {
            partition[i] = 1 << i;
        }

        vm.prank(trader);
        conditionalTokens.splitPosition(address(weth), bytes32(0), cid, partition, splitAmount);

        vm.prank(trader);
        conditionalTokens.setApprovalForAll(address(lmsr), true);

        uint8 outcomeIndex = 0;
        uint256 desiredCollateral = 5e16;
        uint256 tokensNeeded = lmsr.calcSellAmountExactOut(desiredCollateral, outcomeIndex);

        // Set max too low - should revert
        vm.prank(trader);
        vm.expectRevert();
        lmsr.sellExactOut(desiredCollateral, outcomeIndex, tokensNeeded - 1);
    }

    function test_sellExactOut_withFees() public {
        uint256 funding = 1e18;
        uint64 feeFactor = 5e16; // 5%
        (ILMSRMarketMaker lmsr, bytes32 cid) = _createLMSR(funding, feeFactor);

        // Get tokens
        uint256 splitAmount = 1e18;
        depositWeth(trader, splitAmount);
        approveWeth(trader, address(conditionalTokens), splitAmount);

        uint256[] memory partition = new uint256[](numOutcomes);
        for (uint256 i = 0; i < numOutcomes; i++) {
            partition[i] = 1 << i;
        }

        vm.prank(trader);
        conditionalTokens.splitPosition(address(weth), bytes32(0), cid, partition, splitAmount);

        uint8 outcomeIndex = 0;
        uint256 desiredCollateral = 5e16;

        // With fees, need more tokens to get same output
        uint256 tokensWithFee = lmsr.calcSellAmountExactOut(desiredCollateral, outcomeIndex);

        // Create another without fees
        (ILMSRMarketMaker lmsrNoFee,) = _createLMSR(funding, 0);
        uint256 tokensNoFee = lmsrNoFee.calcSellAmountExactOut(desiredCollateral, outcomeIndex);

        assertGt(tokensWithFee, tokensNoFee, "fee increases tokens needed");
    }

    // ============ Edge Cases ============

    function test_exactIn_smallAmount() public {
        uint256 funding = 1e18;
        (ILMSRMarketMaker lmsr,) = _createLMSR(funding, 0);

        // Very small trade
        uint256 collateral = 1; // 1 wei
        uint8 outcomeIndex = 0;

        uint256 tokens = lmsr.calcBuyAmountExactIn(collateral, outcomeIndex);
        // Should be 0 or small, not revert
        assertGe(tokens, 0, "no underflow");
    }

    function test_exactIn_largeAmount() public {
        uint256 funding = 1e18;
        (ILMSRMarketMaker lmsr,) = _createLMSR(funding, 0);

        // Large trade relative to funding
        uint256 collateral = funding * 10;
        uint8 outcomeIndex = 0;

        uint256 tokens = lmsr.calcBuyAmountExactIn(collateral, outcomeIndex);
        assertGt(tokens, 0, "should get tokens");

        // Tokens should be reasonable (less than collateral in most cases at 50% price)
        assertLt(tokens, collateral * 100, "bounded output");
    }

    function test_exactIn_zeroReverts() public {
        uint256 funding = 1e18;
        (ILMSRMarketMaker lmsr,) = _createLMSR(funding, 0);

        vm.expectRevert();
        lmsr.calcBuyAmountExactIn(0, 0);
    }

    function test_exactOut_zeroReverts() public {
        uint256 funding = 1e18;
        (ILMSRMarketMaker lmsr,) = _createLMSR(funding, 0);

        vm.expectRevert();
        lmsr.calcSellAmountExactOut(0, 0);
    }
}
