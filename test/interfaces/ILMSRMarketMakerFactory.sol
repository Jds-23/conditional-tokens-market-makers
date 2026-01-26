// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

interface ILMSRMarketMakerFactory {
    event LMSRMarketMakerCreation(
        address indexed creator,
        address lmsrMarketMaker,
        address indexed pmSystem,
        address indexed collateralToken,
        bytes32[] conditionIds,
        uint64 fee,
        uint256 funding
    );

    function createLMSRMarketMaker(
        address pmSystem,
        address collateralToken,
        bytes32[] calldata conditionIds,
        uint64 fee,
        address whitelist,
        uint256 funding
    ) external returns (address);
}
