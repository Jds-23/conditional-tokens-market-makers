// SPDX-License-Identifier: LGPL-3.0
pragma solidity ^0.8.0;

interface IWhitelist {
    function isWhitelisted(address) external view returns (bool);
    function addToWhitelist(address[] calldata users) external;
    function removeFromWhitelist(address[] calldata users) external;
}
