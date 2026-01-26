// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

interface ILMSRMarketMaker {
    function trade(int256[] calldata outcomeTokenAmounts, int256 collateralLimit) external returns (int256);
    function calcNetCost(int256[] calldata outcomeTokenAmounts) external view returns (int256);
    function calcMarginalPrice(uint8 outcomeTokenIndex) external view returns (uint256);
    function calcMarketFee(uint256 outcomeTokenCost) external view returns (uint256);
    function funding() external view returns (uint256);
    function atomicOutcomeSlotCount() external view returns (uint256);
    function close() external;
    function stage() external view returns (uint8);

    // Exact-in/out trading
    function calcBuyAmountExactIn(uint256 collateralAmount, uint8 outcomeIndex) external view returns (uint256);
    function buyExactIn(uint256 collateralAmount, uint8 outcomeIndex, uint256 minOutcomeTokens) external returns (uint256);
    function calcSellAmountExactOut(uint256 collateralAmount, uint8 outcomeIndex) external view returns (uint256);
    function sellExactOut(uint256 collateralAmount, uint8 outcomeIndex, uint256 maxOutcomeTokens) external returns (uint256);
}
