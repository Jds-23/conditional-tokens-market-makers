pragma solidity ^0.5.1;
import { SafeMath } from "openzeppelin-solidity/contracts/math/SafeMath.sol";
import { Fixed192x64Math } from "@gnosis.pm/util-contracts/contracts/Fixed192x64Math.sol";
import { MarketMaker } from "./MarketMaker.sol";

/// @title LMSR market maker contract - Calculates share prices based on share distribution and initial funding
/// @author Alan Lu - <alan.lu@gnosis.pm>
contract LMSRMarketMaker is MarketMaker {
    using SafeMath for uint;

    /*
     *  Constants
     */
    uint constant ONE = 0x10000000000000000;
    int constant EXP_LIMIT = 3394200909562557497344;


    /// @dev Calculates the net cost for executing a given trade.
    /// @param outcomeTokenAmounts Amounts of outcome tokens to buy from the market. If an amount is negative, represents an amount to sell to the market.
    /// @return Net cost of trade. If positive, represents amount of collateral which would be paid to the market for the trade. If negative, represents amount of collateral which would be received from the market for the trade.
    function calcNetCost(int[] memory outcomeTokenAmounts)
        public
        view
        returns (int netCost)
    {
        require(outcomeTokenAmounts.length == atomicOutcomeSlotCount);

        int[] memory otExpNums = new int[](atomicOutcomeSlotCount);
        for (uint i = 0; i < atomicOutcomeSlotCount; i++) {
            int balance = int(pmSystem.balanceOf(address(this), generateAtomicPositionId(i)));
            require(balance >= 0);
            otExpNums[i] = outcomeTokenAmounts[i].sub(balance);
        }

        int log2N = Fixed192x64Math.binaryLog(atomicOutcomeSlotCount * ONE, Fixed192x64Math.EstimationMode.UpperBound);

        (uint sum, int offset, ) = sumExpOffset(log2N, otExpNums, 0, Fixed192x64Math.EstimationMode.UpperBound);
        netCost = Fixed192x64Math.binaryLog(sum, Fixed192x64Math.EstimationMode.UpperBound);
        netCost = netCost.add(offset);
        netCost = (netCost.mul(int(ONE)) / log2N).mul(int(funding));

        // Integer division for negative numbers already uses ceiling,
        // so only check boundary condition for positive numbers
        if(netCost <= 0 || netCost / int(ONE) * int(ONE) == netCost) {
            netCost /= int(ONE);
        } else {
            netCost = netCost / int(ONE) + 1;
        }
    }

    /// @dev Returns marginal price of an outcome
    /// @param outcomeTokenIndex Index of outcome to determine marginal price of
    /// @return Marginal price of an outcome as a fixed point number
    function calcMarginalPrice(uint8 outcomeTokenIndex)
        public
        view
        returns (uint price)
    {
        int[] memory negOutcomeTokenBalances = new int[](atomicOutcomeSlotCount);
        for (uint i = 0; i < atomicOutcomeSlotCount; i++) {
            int negBalance = -int(pmSystem.balanceOf(address(this), generateAtomicPositionId(i)));
            require(negBalance <= 0);
            negOutcomeTokenBalances[i] = negBalance;
        }

        int log2N = Fixed192x64Math.binaryLog(negOutcomeTokenBalances.length * ONE, Fixed192x64Math.EstimationMode.Midpoint);
        // The price function is exp(quantities[i]/b) / sum(exp(q/b) for q in quantities)
        // To avoid overflow, calculate with
        // exp(quantities[i]/b - offset) / sum(exp(q/b - offset) for q in quantities)
        (uint sum, , uint outcomeExpTerm) = sumExpOffset(log2N, negOutcomeTokenBalances, outcomeTokenIndex, Fixed192x64Math.EstimationMode.Midpoint);
        return outcomeExpTerm / (sum / ONE);
    }

    // =========================================================================
    //                         EXACT-IN/OUT TRADING
    // =========================================================================

    /// @dev Calculate tokens received for exact collateral input (buy)
    /// @param collateralAmount Amount of collateral to spend
    /// @param outcomeIndex Index of outcome token to buy
    /// @return outcomeTokens Amount of outcome tokens received
    function calcBuyAmountExactIn(uint collateralAmount, uint8 outcomeIndex)
        public
        view
        returns (uint outcomeTokens)
    {
        require(collateralAmount > 0, "zero collateral");

        // Deduct fee from input
        uint feeAmount = calcMarketFee(collateralAmount);
        uint netCollateral = collateralAmount.sub(feeAmount);

        // Get current price
        uint p = calcMarginalPrice(outcomeIndex);

        // b = funding * ONE / log2(n)
        int log2N = Fixed192x64Math.binaryLog(atomicOutcomeSlotCount * ONE, Fixed192x64Math.EstimationMode.Midpoint);
        uint b = (funding * ONE) / uint(log2N);

        // tokensOut = b * ln((exp(C/b) - 1 + p) / p)
        // = b * ln((exp(C/b) + p - ONE) / p)

        // exp(C/b) where C is scaled by ONE
        uint expTerm = Fixed192x64Math.exp(int(netCollateral * ONE / b));

        // numerator = exp(C/b) + p - ONE (all in ONE scale)
        uint numerator = expTerm.add(p).sub(ONE);

        // ratio = numerator / p
        uint ratio = numerator * ONE / p;

        // tokensOut = b * ln(ratio) / ONE
        int lnRatio = Fixed192x64Math.ln(ratio);
        if (lnRatio <= 0) return 0;

        outcomeTokens = b * uint(lnRatio) / ONE;
    }

    /// @dev Buy outcome tokens with exact collateral input
    /// @param collateralAmount Amount of collateral to spend
    /// @param outcomeIndex Index of outcome token to buy
    /// @param minOutcomeTokens Minimum tokens to receive (slippage protection)
    /// @return outcomeTokens Amount of outcome tokens received
    function buyExactIn(uint collateralAmount, uint8 outcomeIndex, uint minOutcomeTokens)
        public
        atStage(Stage.Running)
        onlyWhitelisted
        returns (uint outcomeTokens)
    {
        outcomeTokens = calcBuyAmountExactIn(collateralAmount, outcomeIndex);
        require(outcomeTokens >= minOutcomeTokens, "slippage exceeded");

        // Build outcomeTokenAmounts array
        int[] memory outcomeTokenAmounts = new int[](atomicOutcomeSlotCount);
        outcomeTokenAmounts[outcomeIndex] = int(outcomeTokens);

        // Execute trade
        int netCost = trade(outcomeTokenAmounts, int(collateralAmount));
        require(netCost > 0 && uint(netCost) <= collateralAmount, "unexpected cost");
    }

    /// @dev Calculate tokens to sell for exact collateral output
    /// @param collateralAmount Amount of collateral to receive
    /// @param outcomeIndex Index of outcome token to sell
    /// @return outcomeTokens Amount of outcome tokens to sell
    function calcSellAmountExactOut(uint collateralAmount, uint8 outcomeIndex)
        public
        view
        returns (uint outcomeTokens)
    {
        require(collateralAmount > 0, "zero collateral");

        // Calculate gross collateral needed before fee deduction
        // grossCollateral * (FEE_RANGE - fee) / FEE_RANGE = collateralAmount
        // grossCollateral = collateralAmount * FEE_RANGE / (FEE_RANGE - fee)
        uint grossCollateral = collateralAmount * FEE_RANGE / (FEE_RANGE - fee);

        // Get current price
        uint p = calcMarginalPrice(outcomeIndex);

        // b = funding * ONE / log2(n)
        int log2N = Fixed192x64Math.binaryLog(atomicOutcomeSlotCount * ONE, Fixed192x64Math.EstimationMode.Midpoint);
        uint b = (funding * ONE) / uint(log2N);

        // tokensToSell = b * ln(p / (p - ONE + exp(-grossCollateral/b)))
        // Note: selling tokens gives negative cost, so we use the inverse formula

        // exp(-C/b) for sell direction
        // Since exp() takes int, we compute: exp(-int(C) * ONE / b)
        int negExponent = -int(grossCollateral * ONE / b);
        uint expTerm = Fixed192x64Math.exp(negExponent);

        // denominator = p - ONE + exp(-C/b)
        // Handle potential underflow when p < ONE
        uint denominator;
        if (p >= ONE) {
            denominator = p.sub(ONE).add(expTerm);
        } else {
            // p < ONE: need expTerm - (ONE - p)
            uint deficit = ONE - p;
            require(expTerm >= deficit, "insufficient liquidity");
            denominator = expTerm - deficit;
        }

        require(denominator > 0, "insufficient liquidity");

        // ratio = p / denominator
        uint ratio = p * ONE / denominator;

        // tokensToSell = b * ln(ratio) / ONE
        int lnRatio = Fixed192x64Math.ln(ratio);
        if (lnRatio <= 0) return 0;

        outcomeTokens = b * uint(lnRatio) / ONE;
    }

    /// @dev Sell outcome tokens for exact collateral output
    /// @param collateralAmount Amount of collateral to receive
    /// @param outcomeIndex Index of outcome token to sell
    /// @param maxOutcomeTokens Maximum tokens to sell (slippage protection)
    /// @return outcomeTokens Amount of outcome tokens sold
    function sellExactOut(uint collateralAmount, uint8 outcomeIndex, uint maxOutcomeTokens)
        public
        atStage(Stage.Running)
        onlyWhitelisted
        returns (uint outcomeTokens)
    {
        outcomeTokens = calcSellAmountExactOut(collateralAmount, outcomeIndex);
        require(outcomeTokens <= maxOutcomeTokens, "slippage exceeded");

        // Build outcomeTokenAmounts array (negative for selling)
        int[] memory outcomeTokenAmounts = new int[](atomicOutcomeSlotCount);
        outcomeTokenAmounts[outcomeIndex] = -int(outcomeTokens);

        // Execute trade
        int netCost = trade(outcomeTokenAmounts, -int(collateralAmount));
        require(netCost < 0 && uint(-netCost) >= collateralAmount, "unexpected cost");
    }

    /*
     *  Private functions
     */
    /// @dev Calculates sum(exp(q/b - offset) for q in quantities), where offset is set
    ///      so that the sum fits in 248-256 bits
    /// @param log2N Binary logarithm of the number of outcomes
    /// @param otExpNums Numerators of the exponents, denoted as q in the aforementioned formula
    /// @param outcomeIndex Index of exponential term to extract (for use by marginal price function)
    /// @return A result structure composed of the sum, the offset used, and the summand associated with the supplied index
    function sumExpOffset(int log2N, int[] memory otExpNums, uint8 outcomeIndex, Fixed192x64Math.EstimationMode estimationMode)
        private
        view
        returns (uint sum, int offset, uint outcomeExpTerm)
    {
        // Naive calculation of this causes an overflow
        // since anything above a bit over 133*ONE supplied to exp will explode
        // as exp(133) just about fits into 192 bits of whole number data.

        // The choice of this offset is subject to another limit:
        // computing the inner sum successfully.
        // Since the index is 8 bits, there has to be 8 bits of headroom for
        // each summand, meaning q/b - offset <= exponential_limit,
        // where that limit can be found with `mp.floor(mp.log((2**248 - 1) / ONE) * ONE)`
        // That is what EXP_LIMIT is set to: it is about 127.5

        // finally, if the distribution looks like [BIG, tiny, tiny...], using a
        // BIG offset will cause the tiny quantities to go really negative
        // causing the associated exponentials to vanish.

        require(log2N >= 0 && int(funding) >= 0);
        offset = Fixed192x64Math.max(otExpNums);
        offset = offset.mul(log2N) / int(funding);
        offset = offset.sub(EXP_LIMIT);
        uint term;
        for (uint8 i = 0; i < otExpNums.length; i++) {
            term = Fixed192x64Math.pow2((otExpNums[i].mul(log2N) / int(funding)).sub(offset), estimationMode);
            if (i == outcomeIndex)
                outcomeExpTerm = term;
            sum = sum.add(term);
        }
    }
}
