// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

import "forge-std/Test.sol";
import "./interfaces/IConditionalTokens.sol";
import "./interfaces/IWETH9.sol";
import "./interfaces/IFixedProductMarketMaker.sol";
import "./interfaces/IFixedProductMarketMakerFactory.sol";
import "./interfaces/IFPMMDeterministicFactory.sol";
import "./interfaces/ILMSRMarketMaker.sol";
import "./interfaces/ILMSRMarketMakerFactory.sol";
import "./interfaces/IWhitelist.sol";

/// @title Base test contract with shared helpers
contract BaseTest is Test {
    IConditionalTokens public conditionalTokens;
    IWETH9 public weth;
    IFixedProductMarketMakerFactory public fpmmFactory;
    IFPMMDeterministicFactory public fpmmDeterministicFactory;
    ILMSRMarketMakerFactory public lmsrFactory;
    IWhitelist public whitelist;

    address public creator;
    address public oracle;
    address public investor1;
    address public investor2;
    address public trader;

    uint256 constant ONE = 1e18;
    uint256 constant ONE_64x64 = 0x10000000000000000; // 2^64

    function setUp() public virtual {
        // Deploy core contracts using deployCode for 0.5.10 contracts
        conditionalTokens = IConditionalTokens(
            deployCode("ConditionalTokens.sol:ConditionalTokens")
        );
        weth = IWETH9(deployCode("WETH9.sol:WETH9"));

        // Deploy factories
        fpmmFactory = IFixedProductMarketMakerFactory(
            deployCode("FixedProductMarketMakerFactory.sol:FixedProductMarketMakerFactory")
        );
        fpmmDeterministicFactory = IFPMMDeterministicFactory(
            deployCode("FPMMDeterministicFactory.sol:FPMMDeterministicFactory")
        );

        // Deploy whitelist and LMSR factory
        whitelist = IWhitelist(deployCode("Whitelist.sol:Whitelist"));
        lmsrFactory = ILMSRMarketMakerFactory(
            deployCode("LMSRMarketMakerFactory.sol:LMSRMarketMakerFactory")
        );

        // Set up test accounts
        creator = makeAddr("creator");
        oracle = makeAddr("oracle");
        investor1 = makeAddr("investor1");
        investor2 = makeAddr("investor2");
        trader = makeAddr("trader");

        // Fund test accounts
        vm.deal(creator, 100 ether);
        vm.deal(oracle, 100 ether);
        vm.deal(investor1, 100 ether);
        vm.deal(investor2, 100 ether);
        vm.deal(trader, 100 ether);
    }

    // ============ ID Helper Functions ============

    /// @dev Get condition ID from oracle, questionId, and outcome count
    function getConditionId(address _oracle, bytes32 questionId, uint256 outcomeSlotCount)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encodePacked(_oracle, questionId, outcomeSlotCount));
    }

    /// @dev Get collection ID using the same algorithm as CTHelpers
    /// Note: This is a simplified version that only works for single conditions
    function getCollectionId(bytes32 conditionId, uint256 indexSet)
        internal
        pure
        returns (bytes32)
    {
        // For single condition, we can compute directly
        // The actual CTHelpers uses elliptic curve operations
        // This simplified version uses keccak for testing purposes
        return _computeCollectionId(bytes32(0), conditionId, indexSet);
    }

    function _computeCollectionId(bytes32 parentCollectionId, bytes32 conditionId, uint256 indexSet)
        internal
        pure
        returns (bytes32)
    {
        // Simplified: uses the initial hash before EC operations
        // For accurate multi-condition support, we'd need to replicate the EC math
        if (parentCollectionId == bytes32(0)) {
            return bytes32(uint256(keccak256(abi.encodePacked(conditionId, indexSet))) %
                21888242871839275222246405745257275088696311157297823662689037894645226208583);
        }
        // For parent collection, we'd need EC addition
        return keccak256(abi.encodePacked(parentCollectionId, conditionId, indexSet));
    }

    /// @dev Get position ID from collateral and collection
    function getPositionId(address collateral, bytes32 collectionId)
        internal
        pure
        returns (uint256)
    {
        return uint256(keccak256(abi.encodePacked(collateral, collectionId)));
    }

    // ============ Assertion Helpers ============

    /// @dev Check if two values are close within relative and absolute tolerance
    function isClose(uint256 a, uint256 b, uint256 relTol, uint256 absTol)
        internal
        pure
        returns (bool)
    {
        uint256 diff = a > b ? a - b : b - a;
        uint256 maxVal = a > b ? a : b;

        // Check absolute tolerance first
        if (diff <= absTol) return true;

        // Check relative tolerance
        if (maxVal == 0) return diff == 0;
        return diff * relTol <= maxVal;
    }

    /// @dev Assert values are close with default tolerances
    function assertClose(uint256 a, uint256 b) internal pure {
        assertClose(a, b, 1e9, 1e9);
    }

    /// @dev Assert values are close with custom tolerances
    function assertClose(uint256 a, uint256 b, uint256 relTol, uint256 absTol) internal pure {
        require(isClose(a, b, relTol, absTol), "Values not close enough");
    }

    // ============ WETH Helpers ============

    /// @dev Deposit ETH to WETH for an account
    function depositWeth(address account, uint256 amount) internal {
        vm.prank(account);
        weth.deposit{value: amount}();
    }

    /// @dev Approve WETH spending
    function approveWeth(address owner, address spender, uint256 amount) internal {
        vm.prank(owner);
        weth.approve(spender, amount);
    }

    // ============ Event Helpers ============

    // Define common events for expectEmit
    event FixedProductMarketMakerCreation(
        address indexed creator,
        address fixedProductMarketMaker,
        address indexed conditionalTokens,
        address indexed collateralToken,
        bytes32[] conditionIds,
        uint256 fee
    );

    event FPMMFundingAdded(
        address indexed funder,
        uint256[] amountsAdded,
        uint256 sharesMinted
    );

    event FPMMFundingRemoved(
        address indexed funder,
        uint256[] amountsRemoved,
        uint256 collateralRemovedFromFeePool,
        uint256 sharesBurnt
    );

    event FPMMBuy(
        address indexed buyer,
        uint256 investmentAmount,
        uint256 feeAmount,
        uint256 indexed outcomeIndex,
        uint256 outcomeTokensBought
    );

    event FPMMSell(
        address indexed seller,
        uint256 returnAmount,
        uint256 feeAmount,
        uint256 indexed outcomeIndex,
        uint256 outcomeTokensSold
    );

    event LMSRMarketMakerCreation(
        address indexed creator,
        address lmsrMarketMaker,
        address indexed pmSystem,
        address indexed collateralToken,
        bytes32[] conditionIds,
        uint64 fee,
        uint256 funding
    );

    // ============ ERC1155 Receiver Callbacks ============

    function onERC1155Received(
        address,
        address,
        uint256,
        uint256,
        bytes calldata
    ) external pure returns (bytes4) {
        return this.onERC1155Received.selector;
    }

    function onERC1155BatchReceived(
        address,
        address,
        uint256[] calldata,
        uint256[] calldata,
        bytes calldata
    ) external pure returns (bytes4) {
        return this.onERC1155BatchReceived.selector;
    }
}

/// @title Test helper contract that can receive ERC1155 tokens
contract TokenReceiver {
    function onERC1155Received(
        address,
        address,
        uint256,
        uint256,
        bytes calldata
    ) external pure returns (bytes4) {
        return this.onERC1155Received.selector;
    }

    function onERC1155BatchReceived(
        address,
        address,
        uint256[] calldata,
        uint256[] calldata,
        bytes calldata
    ) external pure returns (bytes4) {
        return this.onERC1155BatchReceived.selector;
    }
}
