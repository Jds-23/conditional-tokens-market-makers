// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

interface IFixedProductMarketMaker {
    function addFunding(uint256 addedFunds, uint256[] calldata distributionHint) external;
    function removeFunding(uint256 sharesToBurn) external;
    function buy(uint256 investmentAmount, uint256 outcomeIndex, uint256 minOutcomeTokensToBuy) external;
    function sell(uint256 returnAmount, uint256 outcomeIndex, uint256 maxOutcomeTokensToSell) external;
    function calcBuyAmount(uint256 investmentAmount, uint256 outcomeIndex) external view returns (uint256);
    function calcSellAmount(uint256 returnAmount, uint256 outcomeIndex) external view returns (uint256);
    function balanceOf(address owner) external view returns (uint256);
    function totalSupply() external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
    function collectedFees() external view returns (uint256);
    function feesWithdrawableBy(address account) external view returns (uint256);
    function withdrawFees(address account) external;
    function conditionalTokens() external view returns (address);
    function collateralToken() external view returns (address);
    function fee() external view returns (uint256);
}
