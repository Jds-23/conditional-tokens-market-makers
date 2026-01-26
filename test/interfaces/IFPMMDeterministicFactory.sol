// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

interface IFPMMDeterministicFactory {
    event FixedProductMarketMakerCreation(
        address indexed creator,
        address fixedProductMarketMaker,
        address indexed conditionalTokens,
        address indexed collateralToken,
        bytes32[] conditionIds,
        uint256 fee
    );

    function create2FixedProductMarketMaker(
        uint256 saltNonce,
        address conditionalTokens,
        address collateralToken,
        bytes32[] calldata conditionIds,
        uint256 fee,
        uint256 initialFunds,
        uint256[] calldata distributionHint
    ) external returns (address);

    function implementationMaster() external view returns (address);
}
