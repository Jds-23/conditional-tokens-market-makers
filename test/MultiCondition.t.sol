// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

import "./Base.t.sol";

contract MultiConditionTest is BaseTest {
    address public conditionOneOracle;
    address public conditionTwoOracle;

    bytes32 public questionOneId = bytes32(uint256(1) << 248); // 0x01...
    bytes32 public questionTwoId = bytes32(uint256(2) << 248); // 0x02...

    bytes32 public conditionOneId;
    bytes32 public conditionTwoId;

    ILMSRMarketMaker public lmsr;
    uint256 public funding = 1e17;
    uint64 public feeFactor = 0;

    function setUp() public override {
        super.setUp();

        conditionOneOracle = makeAddr("oracle1");
        conditionTwoOracle = makeAddr("oracle2");

        // Whitelist traders
        address[] memory toWhitelist = new address[](2);
        toWhitelist[0] = trader;
        toWhitelist[1] = investor1;
        whitelist.addToWhitelist(toWhitelist);
    }

    function _createMultiConditionMarket() internal {
        // Prepare conditions
        conditionalTokens.prepareCondition(conditionOneOracle, questionOneId, 2);
        conditionalTokens.prepareCondition(conditionTwoOracle, questionTwoId, 2);

        conditionOneId = getConditionId(conditionOneOracle, questionOneId, 2);
        conditionTwoId = getConditionId(conditionTwoOracle, questionTwoId, 2);

        // Deposit and approve
        depositWeth(investor1, funding);
        approveWeth(investor1, address(lmsrFactory), funding);

        // Create LMSR with two conditions
        bytes32[] memory conditionIds = new bytes32[](2);
        conditionIds[0] = conditionOneId;
        conditionIds[1] = conditionTwoId;

        vm.prank(investor1);
        address lmsrAddr = lmsrFactory.createLMSRMarketMaker(
            address(conditionalTokens),
            address(weth),
            conditionIds,
            feeFactor,
            address(whitelist),
            funding
        );

        lmsr = ILMSRMarketMaker(lmsrAddr);
    }

    function test_conditionsCreated() public {
        _createMultiConditionMarket();

        // Verify conditions exist (payoutNumerators returns 0 for valid condition, reverts for invalid)
        // We check that getOutcomeSlotCount returns expected value
        uint256 outcomeCount1 = conditionalTokens.getOutcomeSlotCount(conditionOneId);
        uint256 outcomeCount2 = conditionalTokens.getOutcomeSlotCount(conditionTwoId);

        assertEq(outcomeCount1, 2);
        assertEq(outcomeCount2, 2);
    }

    function test_lmsrCorrectFunding() public {
        _createMultiConditionMarket();

        assertEq(lmsr.funding(), funding);
        // 2 conditions x 2 outcomes = 4 atomic outcome slots
        assertEq(lmsr.atomicOutcomeSlotCount(), 4);
    }

    function test_userCanBuyPositions() public {
        _createMultiConditionMarket();

        // Deposit and approve for trader
        uint256 tradeAmount = 1e18;
        depositWeth(trader, tradeAmount);
        approveWeth(trader, address(lmsr), tradeAmount);

        uint256 traderWethBefore = weth.balanceOf(trader);

        // Buy some positions: [1e9, 0, 1e9, 0]
        int256[] memory buyAmounts = new int256[](4);
        buyAmounts[0] = int256(1e9);
        buyAmounts[1] = 0;
        buyAmounts[2] = int256(1e9);
        buyAmounts[3] = 0;

        vm.prank(trader);
        lmsr.trade(buyAmounts, 0);

        // Trader should have spent some WETH
        assertLt(weth.balanceOf(trader), traderWethBefore);
    }

    function test_complexBuySellOrders() public {
        _createMultiConditionMarket();

        // Deposit and approve for trader
        uint256 tradeAmount = 1e18;
        depositWeth(trader, tradeAmount);
        approveWeth(trader, address(lmsr), tradeAmount);

        // First buy
        int256[] memory buyAmounts = new int256[](4);
        buyAmounts[0] = int256(1e9);
        buyAmounts[1] = 0;
        buyAmounts[2] = int256(1e9);
        buyAmounts[3] = 0;

        vm.prank(trader);
        lmsr.trade(buyAmounts, 0);

        // Approve conditional tokens for selling
        vm.prank(trader);
        conditionalTokens.setApprovalForAll(address(lmsr), true);

        uint256 traderWethBefore = weth.balanceOf(trader);

        // Sell what we bought: [-1e9, 0, -1e9, 0]
        int256[] memory sellAmounts = new int256[](4);
        sellAmounts[0] = -int256(1e9);
        sellAmounts[1] = 0;
        sellAmounts[2] = -int256(1e9);
        sellAmounts[3] = 0;

        vm.prank(trader);
        lmsr.trade(sellAmounts, int256(tradeAmount)); // collateral limit

        // Trader should have received some WETH back
        assertGt(weth.balanceOf(trader), traderWethBefore);
    }

    function test_threeConditionsMarket() public {
        // Test with 3 conditions (8 outcome slots)
        address oracle3 = makeAddr("oracle3");
        bytes32 questionThreeId = bytes32(uint256(3) << 248);

        conditionalTokens.prepareCondition(conditionOneOracle, questionOneId, 2);
        conditionalTokens.prepareCondition(conditionTwoOracle, questionTwoId, 2);
        conditionalTokens.prepareCondition(oracle3, questionThreeId, 2);

        bytes32 cId1 = getConditionId(conditionOneOracle, questionOneId, 2);
        bytes32 cId2 = getConditionId(conditionTwoOracle, questionTwoId, 2);
        bytes32 cId3 = getConditionId(oracle3, questionThreeId, 2);

        depositWeth(investor1, funding);
        approveWeth(investor1, address(lmsrFactory), funding);

        bytes32[] memory conditionIds = new bytes32[](3);
        conditionIds[0] = cId1;
        conditionIds[1] = cId2;
        conditionIds[2] = cId3;

        vm.prank(investor1);
        address lmsrAddr = lmsrFactory.createLMSRMarketMaker(
            address(conditionalTokens),
            address(weth),
            conditionIds,
            feeFactor,
            address(whitelist),
            funding
        );

        ILMSRMarketMaker lmsr3 = ILMSRMarketMaker(lmsrAddr);

        // 2^3 = 8 atomic outcome slots
        assertEq(lmsr3.atomicOutcomeSlotCount(), 8);
        assertEq(lmsr3.funding(), funding);
    }
}
