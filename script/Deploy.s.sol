// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

import "forge-std/Script.sol";

/// @title Deploy market maker factories
/// @notice Assumes ConditionalTokens and WETH are already deployed
contract Deploy is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");

        vm.startBroadcast(deployerPrivateKey);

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
    }
}
