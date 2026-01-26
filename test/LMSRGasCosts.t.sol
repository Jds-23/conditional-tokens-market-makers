// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

import "./Base.t.sol";

contract LMSRGasCostsTest is BaseTest {
    address public lmsrOwner;
    uint256 public totalCollateral = 10e18;
    uint256 public funding = 1e17;
    uint64 public feeFactor = 0;

    function setUp() public override {
        super.setUp();
        lmsrOwner = makeAddr("lmsrOwner");
        vm.deal(lmsrOwner, 100 ether);

        // Deposit and approve for factory
        depositWeth(lmsrOwner, totalCollateral);
        approveWeth(lmsrOwner, address(lmsrFactory), type(uint256).max);

        // Deposit for trader
        depositWeth(trader, totalCollateral);

        // Whitelist the trader (BaseTest deployed whitelist, so it's the owner)
        address[] memory toWhitelist = new address[](1);
        toWhitelist[0] = trader;
        whitelist.addToWhitelist(toWhitelist);
    }

    function _createLMSR(uint256 numConditions, uint256 outcomesPerCondition)
        internal
        returns (ILMSRMarketMaker)
    {
        bytes32[] memory conditionIds = new bytes32[](numConditions);

        for (uint256 i = 0; i < numConditions; i++) {
            bytes32 questionId = keccak256(abi.encodePacked("lmsr-question", i, numConditions, outcomesPerCondition));
            conditionalTokens.prepareCondition(oracle, questionId, outcomesPerCondition);
            conditionIds[i] = getConditionId(oracle, questionId, outcomesPerCondition);
        }

        vm.prank(lmsrOwner);
        address lmsrAddr = lmsrFactory.createLMSRMarketMaker(
            address(conditionalTokens),
            address(weth),
            conditionIds,
            feeFactor,
            address(whitelist),
            funding
        );

        return ILMSRMarketMaker(lmsrAddr);
    }

    function _testConfiguration(uint256 numConditions, uint256 outcomesPerCondition) internal {
        ILMSRMarketMaker lmsr = _createLMSR(numConditions, outcomesPerCondition);

        // Approve LMSR for trading
        approveWeth(trader, address(lmsr), type(uint256).max);
        vm.prank(trader);
        conditionalTokens.setApprovalForAll(address(lmsr), true);

        // Calculate total outcome slots
        uint256 numSlots = outcomesPerCondition ** numConditions;

        // Create buy amounts array (alternate between 1e16 and 0)
        int256[] memory buyAmounts = new int256[](numSlots);
        for (uint256 i = 0; i < numSlots; i++) {
            buyAmounts[i] = (i % 2 == 0) ? int256(1e16) : int256(0);
        }

        // Buy tokens
        vm.prank(trader);
        lmsr.trade(buyAmounts, 0);

        // Create sell amounts array (alternate between -5e15 and 0)
        int256[] memory sellAmounts = new int256[](numSlots);
        for (uint256 i = 0; i < numSlots; i++) {
            sellAmounts[i] = (i % 2 == 0) ? int256(-5e15) : int256(0);
        }

        // Sell tokens
        vm.prank(trader);
        lmsr.trade(sellAmounts, 0);
    }

    // ============ Test Configurations ============

    function test_1condition_2outcomes() public {
        _testConfiguration(1, 2);
    }

    function test_1condition_3outcomes() public {
        _testConfiguration(1, 3);
    }

    function test_1condition_4outcomes() public {
        _testConfiguration(1, 4);
    }

    function test_1condition_10outcomes() public {
        _testConfiguration(1, 10);
    }

    function test_2conditions_2outcomes() public {
        _testConfiguration(2, 2);
    }

    function test_2conditions_3outcomes() public {
        _testConfiguration(2, 3);
    }

    function test_2conditions_4outcomes() public {
        _testConfiguration(2, 4);
    }

    function test_3conditions_2outcomes() public {
        _testConfiguration(3, 2);
    }

    function test_3conditions_3outcomes() public {
        _testConfiguration(3, 3);
    }

    function test_4conditions_2outcomes() public {
        _testConfiguration(4, 2);
    }

    // ============ Additional LMSR Tests ============

    function test_lmsrCreation() public {
        ILMSRMarketMaker lmsr = _createLMSR(1, 2);

        assertEq(lmsr.funding(), funding);
        assertEq(lmsr.atomicOutcomeSlotCount(), 2);
    }

    function test_calcNetCost() public {
        ILMSRMarketMaker lmsr = _createLMSR(1, 3);

        int256[] memory amounts = new int256[](3);
        amounts[0] = 1e16;
        amounts[1] = 0;
        amounts[2] = 0;

        int256 cost = lmsr.calcNetCost(amounts);
        assertGt(cost, 0, "Net cost should be positive for buying");
    }

    function test_calcMarginalPrice() public {
        ILMSRMarketMaker lmsr = _createLMSR(1, 2);

        uint256 price0 = lmsr.calcMarginalPrice(0);
        uint256 price1 = lmsr.calcMarginalPrice(1);

        // Prices are in 64.64 fixed point format: 1.0 = 2^64
        uint256 ONE_64x64 = 1 << 64;

        // Initially, prices should be equal (~0.5 each for 2 outcomes)
        assertGt(price0, 0);
        assertGt(price1, 0);
        // Sum of marginal prices should be approximately 2^64 (1.0 in 64.64 format)
        assertLt(price0 + price1, (ONE_64x64 * 11) / 10); // < 1.1
        assertGt(price0 + price1, (ONE_64x64 * 9) / 10);  // > 0.9
    }
}
