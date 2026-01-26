// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

interface IFixedProductMarketMakerFactory {
    event FixedProductMarketMakerCreation(
        address indexed creator,
        address fixedProductMarketMaker,
        address indexed conditionalTokens,
        address indexed collateralToken,
        bytes32[] conditionIds,
        uint256 fee
    );

    function createFixedProductMarketMaker(
        address conditionalTokens,
        address collateralToken,
        bytes32[] calldata conditionIds,
        uint256 fee
    ) external returns (address);
}
