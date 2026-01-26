// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

import "forge-std/Script.sol";

/// @title Deploy all contracts for local testing
/// @notice Deploys ConditionalTokens, WETH9, and all factories
contract DeployLocal is Script {
    function run() external {
        vm.startBroadcast();

        // Deploy core contracts
        address conditionalTokens = deployCode("ConditionalTokens.sol:ConditionalTokens");
        console.log("ConditionalTokens deployed at:", conditionalTokens);

        address weth = deployCode("WETH9.sol:WETH9");
        console.log("WETH9 deployed at:", weth);

        // Deploy Whitelist
        address whitelist = deployCode("Whitelist.sol:Whitelist");
        console.log("Whitelist deployed at:", whitelist);

        // Deploy LMSRMarketMakerFactory
        address lmsrFactory = deployCode("LMSRMarketMakerFactory.sol:LMSRMarketMakerFactory");
        console.log("LMSRMarketMakerFactory deployed at:", lmsrFactory);

        // Deploy FixedProductMarketMakerFactory
        address fpmmFactory = deployCode("FixedProductMarketMakerFactory.sol:FixedProductMarketMakerFactory");
        console.log("FixedProductMarketMakerFactory deployed at:", fpmmFactory);

        // Deploy FPMMDeterministicFactory
        address fpmmDetFactory = deployCode("FPMMDeterministicFactory.sol:FPMMDeterministicFactory");
        console.log("FPMMDeterministicFactory deployed at:", fpmmDetFactory);

        vm.stopBroadcast();

        // Print summary
        console.log("\n=== Deployment Summary ===");
        console.log("ConditionalTokens:", conditionalTokens);
        console.log("WETH9:", weth);
        console.log("Whitelist:", whitelist);
        console.log("LMSRMarketMakerFactory:", lmsrFactory);
        console.log("FixedProductMarketMakerFactory:", fpmmFactory);
        console.log("FPMMDeterministicFactory:", fpmmDetFactory);
    }
}
