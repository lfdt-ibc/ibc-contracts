<!-- SPDX-License-Identifier: Apache-2.0 -->

# Known Issues

Known limitations of the Solana IBC programs. Each entry describes the behaviour, its impact and how to deploy safely with it.

## IFT

### A counterparty cannot tell which mint was burned

One IFT program hosts any number of mints under a single admin. Every mint call that the program sends goes through ICS27-GMP with the IFT program ID as the sender and an empty salt, whichever mint was burned. The call does not name the burned mint: the destination token is taken from the bridge that the admin registered for that mint.

A counterparty IFT authenticates an incoming mint by the client ID and the ICS27 sender of its registered bridge. It therefore sees the same sender for every mint of the program. For example, the EVM `iftMint(address receiver, uint256 amount)` call carries only the receiver and the amount.

**Impact.** A counterparty IFT that registers this program as its bridge trusts the program's admin for every mint that the program hosts, not only for its own. If the admin registers a bridge for another mint that points at the same counterparty token, holders of that other mint can burn it on Solana and mint the counterparty token. Only the counterparty's inbound rate limit, where one is set, bounds the amount.

**Mitigation.** Use each IFT program deployment with one mint only. This limitation will be addressed in a future version. A token that needs its own bridge gets its own IFT program.

Keeping to one mint is up to the admin. Adding an existing mint to the program (`initialize_existing_token`) needs only the mint's current authority, but a mint cannot send until the admin registers a bridge for it (`register_ift_bridge`). The admin should therefore register bridges for a single mint.
