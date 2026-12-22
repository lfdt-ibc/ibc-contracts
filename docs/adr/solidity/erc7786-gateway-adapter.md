# ADR: ERC-7786 Gateway Adapter in Solidity

**Status**: Proposed
**Date**: 2026-12-22

## Context

[ERC-7786](https://eips.ethereum.org/EIPS/eip-7786) is a standard interface for crosschain messaging. A source gateway exposes `sendMessage(recipient, payload, attributes)`, and on the destination chain the gateway calls `receiveMessage(receiveId, sender, payload)` on the recipient. Senders and recipients are [ERC-7930](https://eips.ethereum.org/EIPS/eip-7930) interoperable addresses, which name both the chain and the account. Attributes are optional, gateway-specific parameters, and a gateway must reject the ones it does not support.

OpenZeppelin Contracts builds on ERC-7786: `ERC7786Recipient`, `CrosschainLinked`, the crosschain tokens (`ERC20Crosschain`, `ERC721Crosschain`, `ERC1155Crosschain`), the bridges (`BridgeERC20`, `BridgeERC721`, `BridgeERC1155`) and `CrosschainRemoteExecutor`. OpenZeppelin Community Contracts provides gateway adapters for Axelar and Wormhole. An application written against ERC-7786 changes its transport by linking to a different gateway, without changing its code.

This ADR proposes an ERC-7786 gateway adapter for IBC-Solidity, so that these applications can send messages over IBC v2, and reference implementations of tokens and bridges on top of it, with pausing and rate limits. It tracks [lfdt-ibc/ibc#1715](https://github.com/lfdt-ibc/ibc/issues/1715).

Both ends of a route run IBC-Solidity on an EVM chain. Cosmos SDK chains without an EVM and Solana are out of scope: ERC-7930 has no chain type for Cosmos chains yet, and their ICS27-GMP implementations do not execute EVM calls. Cosmos EVM chains are out of scope as well: they have eip155 chain IDs, but run IBC with ibc-go rather than IBC-Solidity.

Three terms are used throughout:

- **Adapter**: the ERC-7786 gateway on each chain. It is a regular contract that sends and receives through ICS27-GMP.
- **Route**: what the adapter trusts for a remote chain: the remote adapter's address and the local client ID that tracks the remote chain.
- **Message**: what an adapter sends to its remote adapter in a GMP call: a nonce, the sender and the recipient as ERC-7930 addresses, and the payload.

## Summary

|  **Category**   |          **Option**           |                                                      **Meaning**                                                      | **Decision** |                                                            **Reason**                                                            |
|:---------------:|:-----------------------------:|:---------------------------------------------------------------------------------------------------------------------:|:------------:|:--------------------------------------------------------------------------------------------------------------------------------:|
|  **Transport**  |          ICS27-GMP            |                       The adapter calls the remote adapter through ICS27-GMP, like IFT does.                         |      ✅       |                    No new IBC application, no router or relayer change. Costs about 100k to 140k more gas per message.                    |
|  **Transport**  |      Dedicated IBC App        |                         The adapter is registered on the router as an application of its own.                         |      ❌       |      Cheaper, but adds a port to register, relay and audit. It can be adopted later without changing the ERC-7786 interface.      |
|    **Trust**    |     One Route per Chain       |                  The adapter's admin registers one remote adapter and one local client per remote chain.                  |      ✅       |                                  A single place to register clients. Applications trust the adapter.                                   |
|    **Trust**    |   Trust Set per Deployment    |       Each deployment has its own admin, routes and light clients. Applications choose one by linking to it.       |      ✅       |   Adopters choose the light clients they trust. Deployments share the router and ICS27-GMP, and cannot impersonate each other.   |
|    **Trust**    |    Client Chosen by Sender    |                                 Senders pick the client of each message with an attribute.                                 |      ❌       |                 Recipients would have to check which client delivered each message. Easy to get wrong.                  |
|    **Trust**    |  Client Registered by Apps   |                                Applications register a client next to their gateway link.                                |      ❌       |      Several registrations that must agree. To trust another client, an application links to another deployment instead.       |
| **Addressing**  |        ERC-7930 eip155        |                                     Chains are named by their ERC-7930 eip155 chain ID.                                     |      ✅       |                               What OpenZeppelin's crosschain contracts parse and compare.                                |
| **Addressing**  |         Chain Checks          |     A message carries its source and destination chains, and the receiving adapter checks both.     |      ✅       |                             Catches a route that points to the wrong client, on either side.                              |
|  **Delivery**   |            Retries            |                    A message whose recipient fails is stored, and anyone can execute it again.                     |      ✅       |                 Eventual delivery, as ERC-7786 requires. `ERC7786Recipient` treats a revert as retryable.                  |
|  **Delivery**   |      Discard by Admin         |          The admin can discard stored messages, one at a time or every message a client delivered.          |      ✅       |       Removes forged messages after a client compromise. Retries otherwise survive client switches and migrations.       |
|  **Delivery**   |     Error Ack on Failure      |       A recipient failure is acknowledged as an error, and the source adapter resends the message.       |      ❌       |      Each retry would be an IBC round trip, relayed and paid on both chains. A retry on the destination is a local call.      |
|  **Delivery**   |            Resend             |           A message that timed out or got an error acknowledgement is stored, and anyone can send it again.           |      ✅       |                         IBC proves the first packet did not execute, so the message is not lost.                         |
|  **Delivery**   |            Refunds            |                       Undelivered messages are given back to the sender's application.                        |      ❌       |                  Needs application support and is not part of ERC-7786. Deferred to a separate ADR.                   |
|  **Delivery**   |      Delivery Callbacks       |                  The adapter calls the sender back on acknowledgement and timeout.                  |      ❌       |                     Not part of ERC-7786, and the reference implementations do not need it. Events only.                     |
|   **Replay**    |      Message Replay Check     |          The adapter records the hash of every message it accepts, and does not execute the same message twice.          |      ✅       |   Resending creates a new packet for the same message. Packet receipts alone do not stop it from being delivered twice.   |
| **Attributes**  |        IBC Timeout            |                     `ibcTimeout(uint64)` sets the packet timeout. Defaults to 1 hour.                     |      ✅       |                                The only parameter of an IBC packet that a sender may want to set.                                 |
| **Attributes**  |   `minGasLimit` (ERC-7985)    |                        The recipient is called with at least this much gas.                        |      ❌       |   ICS27-GMP and IFT have no gas field: relayers supply gas. A failed recipient is stored and retried with more gas. Can be added later without changing the interface.   |
| **Attributes**  |  `deliverBefore` (ERC-7985)   |                             A deadline after which the message must never be delivered.                             |      ❌       |                     A missed deadline leaves the message undeliverable, which needs refunds. To be revisited with them.                     |
|    **Value**    |         Native Value          |                                        `sendMessage` accepts native value.                                        |      ❌       |                     ICS27-GMP cannot carry value. Relaying fees are left to integrators.                      |
| **Governance**  |         Upgradeable           |                                       The adapter is a UUPS proxy with ERC-7201 storage.                                       |      ✅       |   Its address is its identity for remote adapters and applications. Recipients also trust the remote adapter's admin.    |
| **Governance**  |        Access Managed         |                                  Admin functions are `restricted` by an AccessManager.                                  |      ✅       |                  Repository convention. Other admin models can build on the abstract adapter.                   |
|    **Pause**    |        Adapter Pause          |                              The adapter can be paused, as in the pausability ADR.                              |      ✅       |       Halts ERC-7786 over IBC without halting every IFT, which a GMP pause would do.        |
|   **Tokens**    |   Reference Implementations   |       Reference implementations of ERC-20, ERC-721 and ERC-1155 tokens and bridges, pausable and rate limited.       |      ✅       |   Adopters do not combine access control, pausing and rate limits themselves. They work with any ERC-7786 gateway.   |
| **Rate Limits** |         IFT Policy            |      Refilling bucket, static capacity, inbound and outbound, no rewinding, mandatory, as in the IFT rate limit ADR.      |      ✅       |                             Same policy for both kinds of IBC token.                              |
| **Rate Limits** |      Per Token and Chain      |                   Each token has a limit, and each chain it is linked to has another. A transfer must fit both.                   |      ✅       |   Bounds the total like IFT, and lets operators give less trusted chains a lower limit.   |
| **Rate Limits** |   Inbound Over the Limit      |                   An inbound transfer over the limit is stored in the adapter until it is retried.                   |      ✅       |                     Follows from retries. Nothing is refunded, so refunds need no rate limit rule.                      |

## Decisions

### Transport

**Decision: send through ICS27-GMP.** The adapter calls `ICS27GMP.sendCall` with the route's client, the remote adapter as the receiver, an empty salt, and a call to the remote adapter's `deliverMessage` as the payload. On the destination chain, ICS27-GMP executes that call from the GMP account of the source adapter. The receiving adapter authenticates the caller with `ICS27GMP.getAccountIdentifier`, which returns the client, sender and salt the account was derived from. IFT works the same way.

The alternative is to register the adapter on the router as an IBC application. It avoids the GMP encoding and the account call, but needs a port of its own, relayer support for it, and more IBC code to audit. ICS27-GMP is already relayed and audited.

The cost was measured on a prototype, between two chains of the test harness. Sending costs about 38k more gas (+23%). A whole message, from send to acknowledgement, costs about 100k to 140k more gas (+12% to +23%), depending on whether packets are relayed one by one or in batches. The first message from each remote adapter also deploys its GMP account, about 294k gas, paid by the relayer, and so does the first message after a client switch, since the account is derived from the client. The prototype had no replay record, chain checks or pause, so the final cost is higher: the replay record alone writes a new storage slot per message, about 22k gas. If the overhead turns out to matter, only the transport changes: the ERC-7786 interface, the attributes and the token contracts stay the same.

**Decision: version the message format by the function it calls.** The remote adapter is called through `deliverMessage`. A new message format gets a new function, such as `deliverMessageV2`, and an upgraded adapter keeps accepting the old one while packets in flight or stored messages still use it. Receiving adapters are upgraded before sending adapters.

### Routes and Trust

**Decision: one route per remote chain, registered in the adapter.** The admin sets and removes routes. A route holds the remote adapter's address and the local client ID that tracks the remote chain. The adapter accepts a message only when it is called by the GMP account derived from the route's client, the remote adapter's address and an empty salt.

Setting a route checks that the client exists, as IFT does when a bridge is registered, so that a client ID cannot be claimed later by another light client. A client is bound to the first chain it is routed to, and never serves another chain, because the adapter takes the source chain of its packets and acknowledgements from it.

The route decides which chain a message comes from. The route's client proved the packet and tracks a single chain, so the receiving adapter takes the source chain from the route, and never trusts a chain written in the message. Otherwise, anyone who can forge packets through one chain's client could impersonate senders on every chain, and the per-chain rate limits would not contain it. The message names its source chain only so that a mismatch can be rejected.

Applications trust the adapter, and through it the route's client. They do not register clients themselves. An application that wants to trust another client for the same chain links to another deployment of the adapter. We considered letting senders choose the client of each message with an attribute, and letting applications register a client next to their gateway link. Both add registrations that must agree with each other, and a mistake in any of them would let a message through a client the recipient did not mean to trust.

**Decision: each deployment of the adapter sets its own trust assumptions.** A deployment has its own admin and routes, and the client of each route sets the light client it trusts for that chain. Anyone can deploy the adapter, on the same router and ICS27-GMP as other deployments. It needs no registration on the router, and by default the router lets anyone add a client, so a deployment can use a light client of its own. Deployments cannot impersonate each other: the messages of each deployment come from its own GMP accounts, and `CrosschainLinked` recipients, the reference implementations included, check which gateway delivered a message. Applications choose the trust assumptions they accept by linking to a deployment. An application that wants several light clients, or several bridges, to agree on each message can combine gateways under an N of M gateway, such as `ERC7786OpenBridge` from OpenZeppelin Community Contracts.

The route admin is fully trusted. By pointing a route to a contract it controls on the remote chain, it can deliver any message from any sender of that chain. This is the same trust as the IFT bridge registration.

Every deployment on a chain also trusts that chain's IBC contracts. The router admin can upgrade the router, and replace the light client behind any client ID with `migrateClient`, including clients that anyone registered. The ICS27-GMP admin can upgrade ICS27-GMP. Only the router admin can migrate a client, so a deployment that uses a light client of its own relies on the router admin to recover it. The router's pauser can pause any light client, and every route that uses it. Where the router restricts relaying to `RELAYER_ROLE`, a deployment that uses a light client of its own also needs a relayer the router allows. A deployment that does not accept these assumptions can run on its own router, ICS27-GMP and clients, since the adapter takes the ICS27-GMP address when it is deployed.

`migrateClient` keeps the client ID, so replacing a light client's implementation does not affect routes. Changing the client of a route means switching to another client of the remote chain, and the remote adapter's route must switch to the counterparty of that client. Until both routes have switched, the side that has not rejects the new packets with an error acknowledgement, and they can be resent afterwards.

### Chain Names

**Decision: name chains with ERC-7930 eip155 addresses.** ERC-7786 senders and recipients are ERC-7930 addresses, and OpenZeppelin's crosschain contracts compare them byte for byte. Only eip155 chains are supported. Cosmos SDK chains can be added once ERC-7930 has a chain type for them, together with a way to execute their messages.

**Decision: messages carry their source and destination chains.** The receiving adapter rejects a message whose source chain is not its route's chain, or whose destination is another chain. These checks catch a route that points to the wrong client, on either side. A route of the receiving adapter that points to a client of another chain would otherwise attribute that chain's messages to the route's chain, and a route of the sending adapter that points to the wrong client would deliver messages to the wrong chain. `sendMessage` also rejects a recipient that is not a 20-byte address on a chain with a route.

### Delivery and Failures

**Decision: retry failed messages.** When a message arrives, the adapter calls the recipient's `receiveMessage`. If the call fails, or does not return the `receiveMessage` selector as ERC-7786 requires, the adapter stores a hash of the message and emits an event with everything needed to execute it again. The acknowledgement tells the source adapter whether the message was executed, stored for retry, or already accepted. `ERC7786Recipient` relies on this behaviour: it treats a revert as a message that can be delivered again later.

Anyone can retry a stored message. A retry deletes the message before it calls the recipient, and reverts entirely if the recipient fails, so that the message stays stored. Deliveries and retries share a reentrancy guard, so a recipient cannot retry its own message during the call, for example from an ERC-1155 receive hook. Sending is not guarded, so a retried recipient can send messages.

Stored messages do not depend on the client that delivered them. A message was proven when it arrived, and a retry is a local call, so it still works after the route switches to another client, after the client is migrated or removed from the route, and while the client is frozen or expired. A client switch never strands a stored message.

**Decision: the admin can discard stored messages.** The admin can discard a single stored message, or every message stored from a given client. This is the tool for a compromised client. Forged messages that failed, for example because they exceeded a rate limit or their token was paused, would otherwise stay retryable after the client is recovered with `migrateClient`, which keeps the client ID. The operator pauses the adapter or the affected tokens, discards the messages stored from the client, recovers the client, and unpauses. Discarding also drops the legitimate messages stored from that client, whose tokens were burned or locked on the source chain, so it is a power of the adapter admin, listed in the trust assumptions.

We considered acknowledging a recipient failure with an error instead, so that the source adapter stores the message and resends it, as IFT does when a mint fails. Undelivered messages would then wait in a single place, the destination would keep no backlog, and forged messages could never be retried, because the source never sent them. But every retry would be a full IBC round trip, relayed and paid on both chains, and it would need the clients of both directions to be live. A transfer waiting for its rate limit could take several round trips. A retry on the destination is a local call that anyone can make, and discards cover forged messages.

If the recipient call fails without revert data and with less than 1/8 of its gas left, the adapter reverts without data, like ICS27-GMP. The router then reverts the relay instead of writing an acknowledgement, and the relayer can try again with more gas.

A failure before the recipient is called reverts with an error, and the router writes an error acknowledgement. This covers an unknown client, an unexpected sender, a message from or for another chain, and a paused adapter. A message that was already accepted is not executed again, and its acknowledgement says it is a duplicate instead of carrying an error, so that the source adapter does not resend it.

A recipient cannot send a message while it receives one, because the router guards `sendPacket` and `recvPacket` with the same reentrancy lock. Such a message fails and is stored, and it can be retried outside of the receive.

**Decision: resend messages that were not delivered.** When a packet times out, or is acknowledged with an error, the source adapter stores a hash of the message. Anyone can resend it, with the same nonce and the default timeout, through the route's current client. IBC proves that the first packet did not execute. A timeout proves that it was never received, and an error acknowledgement proves that its execution was reverted.

The source adapter handles the acknowledgements and timeouts of packets sent through any client its route has used, so that switching clients does not strand messages in flight. A packet sent through a client that is frozen or expired is acknowledged or timed out once that client is recovered. Handling an acknowledgement never reverts on its content: an acknowledgement that cannot be decoded, for example from a route that points to a contract other than an adapter, is treated as an error, and the message can be resent once the route is fixed. A revert would leave the packet pending for good.

Refunds are out of scope. IBC can prove that a message will never execute, which makes refunds possible. But only the sending application can give tokens back, and ERC-7786 has no interface for it. A separate ADR will propose refunds as an option the sender chooses per message. Until then, a message that can never execute, for example a transfer to a receiver that rejects it, stays stored, and the tokens burned or locked for it on the source chain cannot be recovered.

The source adapter emits events for acknowledgements and timeouts, and does not call the sender back. Delivery callbacks are not part of ERC-7786, and none of the reference implementations need them.

### Identifiers and Replay Protection

**Decision: the adapter records every message it accepts.** A message is identified by the hash of its source chain, the remote adapter, and the whole message: nonce, sender, recipient and payload. The receiving adapter records the hash when it accepts a message, whether the recipient call succeeds or the message is stored for retry, and does not execute a message it has already accepted. The hash is also the `receiveId` that the recipient receives.

The router already rejects a second receive of the same packet. But resending creates a new packet for the same message, so packet receipts do not prevent a message from being delivered twice. For example, a forged timeout proof on the source chain would let anyone resend a message that was already executed. The record makes delivery at most once at the message level, at the cost of one storage write per message. It covers the whole message rather than its nonce, so that a forged message cannot take the nonce of a legitimate one and block it.

**Decision: the `sendId` stays the same across resends.** `sendMessage` returns a `sendId` derived from the nonce, not from the packet. The events of the sending application, such as `CrosschainFungibleTransferSent` of OpenZeppelin's bridges, keep matching the message after it is resent.

### Attributes and Value

**Decision: support a single attribute, the packet timeout.** `ibcTimeout(uint64 duration)` sets the timeout in seconds from now. The default is 1 hour, and the router accepts at most 1 day. Any other attribute reverts with `UnsupportedAttribute`, as ERC-7786 requires.

A timed-out IFT transfer is refunded as soon as a relayer relays the timeout, so IFT can use a 15 minute default. A timed-out message waits until someone resends it, so a timeout that is too short turns slow relaying into manual work. The longer default leaves room for clients that can only be updated after the counterparty's finality.

[ERC-7985](https://eips.ethereum.org/EIPS/eip-7985) proposes `deliverBefore(uint256)`, which looks similar to the timeout. It forbids delivery after the deadline, so a message that misses it can never execute, and without refunds its tokens cannot be recovered. It will be reconsidered together with refunds.

ERC-7985 also proposes `minGasLimit(uint256)`, the minimum gas for the recipient call. It is not supported. ICS27-GMP and IFT have no gas field: relayers supply the gas, and simulate before they relay. A recipient that fails for lack of gas is stored, and can be retried with more gas, so a low estimate costs a retry, not the message. A gas limit would fit better in ICS27-GMP, which the adapter could then pass through. The attribute can be added later without changing the ERC-7786 interface.

**Decision: messages carry no native value.** `sendMessage` reverts if value is attached. ICS27-GMP cannot carry value, and the adapter charges no fee. Relaying fees are left to integrators, for example through a future attribute.

### Upgradeability and Access Control

**Decision: the adapter is upgradeable and access managed.** Remote adapters and applications identify an adapter by its address. Remote routes store it, and the GMP account that delivers its messages is derived from it. Fixing a non-upgradeable adapter means deploying a new one, registering it in every remote adapter and relinking every application, while the messages stored for retry stay on the old one.

Upgradeability adds one trust assumption. The route admin can already deliver any message to its own chain, so upgrades add nothing there. But an upgrade can also make an adapter send messages as any sender of its chain, and every remote adapter accepts them. Recipients therefore trust the admins of both adapters of a route. This only adds trust when the two ends have different admins.

The adapter follows the repository's conventions: UUPS, ERC-7201 storage, and `AccessManagedUpgradeable` with the roles of `IBCRolesLib`. The abstract adapter keeps route management internal and leaves access control to the concrete contract, so a deployment can use another admin model, such as Ownable or a governor, without changing the adapter. Only the access managed contract is provided, to keep the audit small. Other variants, like the Ownable variants of IFT, can follow if adopters ask for them.

Route changes, discards and upgrades stay with the admin. Operators should put them behind an execution delay of the AccessManager, so that users can react before a change takes effect. In an incident, the pause acts first, and the delayed actions follow. A deployment can use the router's AccessManager or one of its own. With the router's, the adapter's admin and pauser are the admin and pauser of IBC on that chain.

### Pausing

**Decision: the adapter can be paused, following the [pausability ADR](./pausability.md).** While paused:

- `sendMessage` reverts.
- Received messages revert, and the router writes an error acknowledgement. The source adapter stores them, and they can be resent after unpausing.
- Acknowledgements and timeouts revert and stay pending, and can be relayed again after unpausing.
- Retries and resends revert.
- Route configuration and discards stay available.

Pausing ICS27-GMP also halts the adapter, but it halts every IFT too. Pausing a token only halts that token.

### Tokens

**Decision: provide reference implementations of tokens and bridges for ERC-20, ERC-721 and ERC-1155.** They build on the upgradeable variants of OpenZeppelin's crosschain tokens and bridges, so they work with any ERC-7786 gateway, the IBC adapter included. Like IFT, they are upgradeable, access managed, pausable and rate limited. The admin sets the gateway and counterpart linked for each chain. OpenZeppelin's crosschain contracts import `draft-IERC7786` and `draft-InteroperableAddress`, which OpenZeppelin still marks as drafts, so a later release may change them.

While a token is paused, outbound transfers revert, and inbound transfers fail in the token and are stored in the adapter. They can be retried after unpausing. IFT behaves differently: a paused IFT rejects inbound transfers with an error acknowledgement, and the source chain refunds them.

### Rate Limits

**Decision: rate limit the reference implementations with the policy of the [IFT rate limit ADR](./ift-ratelimit.md).** The algorithm is a refilling bucket, from OpenZeppelin's `RateLimiter`. The capacity is a static amount, set with its refill window. Inbound and outbound transfers are limited with common settings, and each direction tracks its own usage. Transfers in one direction never restore allowance in the other. Limits are mandatory: until they are set, every transfer is rejected.

**Decision: limit each token, and each chain it is linked to.** A transfer must fit both the token's limit and the limit of its chain. The chain limits let operators give a less trusted chain a lower limit, so that a compromised client only uses that chain's allowance. The token limit bounds the total that can cross in a window, as in IFT, when the chain limits add up to more than it. If they add up to no more, with the same window, the token limit never binds, and one chain never blocks transfers to or from another.

Each chain has a bucket of its own, since a `RefillingBucket` shares one capacity and window across all its keys. OpenZeppelin's `_onSend` and `_onReceive` hooks do not receive the chain, so the reference implementations apply the chain limit where the chain is known: when a transfer is sent, and when a received message is processed.

A chain's limit is set in the same call as its link. The IFT ADR noted that a mandatory per client limit would make a new client unusable until its limit is configured. Setting both together avoids that state.

**Decision: an inbound transfer over the limit waits in the adapter.** The token reverts, the adapter stores the message, and anyone can retry it once the bucket has refilled. There is no error acknowledgement and no refund. An outbound transfer over the limit reverts, so no message is sent.

A transfer larger than the capacity never fits, since a bucket never holds more than its capacity. It waits until the admin raises the limit, or discards it. The source chain cannot see the limits of the destination, so the operators of linked tokens should keep their limits consistent. Stored transfers also compete with new ones for the refilled allowance, so a large transfer can keep waiting while smaller ones arrive.

Since nothing is refunded, the refund rule of the IFT ADR does not apply. If refunds are added later, they consume inbound allowance like any other mint. The griefing cycle described in the IFT ADR is limited too. It cycles a float through refunds, which return tokens without delivering them. Here a transfer that times out, or that the counterparty rejects, is resent or retried rather than refunded, so each cycle takes a delivered round trip.

The quantity of a transfer is its amount for ERC-20 and the number of tokens for ERC-721. For ERC-1155, it is the sum of the values of all IDs in the transfer. Counting tokens and summing values only make sense if the tokens have comparable values, so collections whose tokens differ widely in value should not rely on them.

## Consequences

### Trust Assumptions

|        **Actor**         |                                     **Can**                                      |                                **Cannot**                                 |
|:------------------------:|:--------------------------------------------------------------------------------:|:-------------------------------------------------------------------------:|
|      Adapter admin       |   Upgrade the adapter: send as any sender of its chain. Set routes: deliver any message from any remote sender. Discard stored messages   |              Bypass the pause or the rate limits of a token               |
|      Adapter pauser      |                        Halt the messages of its deployment                        |                          Move funds, or unpause                           |
|    Remote chain admins   |   The admins of the remote adapter, router and ICS27-GMP: send forged messages from their chain, which the local client proves   |                   Deliver messages from another chain                   |
|       Token admin        |                          Upgrade the token, and set its links                          |                                     -                                     |
|    Token rate limiter    |                      Set the token's rate limits, including to zero                      |                                Move funds                                 |
|       Token pauser       |                        Halt that token's crosschain transfers                        |                          Move funds, or unpause                           |
|      Token unpauser      |              Resume that token's transfers, and with them its stored messages              |                                Move funds                                 |
|       Router admin       |   Upgrade the router, and replace the light client behind any client ID: deliver any message to every deployment on the chain   |                                     -                                     |
|   Light client pauser    |                  Halt a light client, and every route that uses it                  |                          Move funds, or unpause                           |
|     ICS27-GMP admin      |               Upgrade ICS27-GMP: deliver any message to every deployment on the chain               |                                     -                                     |
|        GMP pauser        |                   Halt every deployment, together with every IFT                   |                          Move funds, or unpause                           |
|     A route's client     |   Deliver forged messages from its chain: any call to a recipient without rate limits, such as `CrosschainRemoteExecutor`, and transfers up to the rate limits of each token. Forge acknowledgements, so that undelivered messages are not resent   |   Deliver a message twice, block a legitimate message, or deliver messages from another chain   |
|         Relayers         |   Delay messages, deliver them in any order, let them time out, and make some recipients fail with too little gas, so that their messages are stored for retry   |                       Forge or change a message                        |
|          Anyone          |      Retry stored messages at any time, and resend undelivered messages      |                        Change a stored message                         |

### Operational Notes

- Delivery is unordered, as in IBC v2 and ERC-7786. Applications must not rely on the order of messages.
- Stored messages do not expire, and anyone can retry them at any time. Recipients whose actions depend on timing, such as governance executors, should check that an action is still valid when it runs.
- Nothing retries or resends messages automatically. Operators of applications should watch for failed and undelivered messages and act on them.
- A message that can never execute stays stored, and its tokens cannot be recovered until refunds exist. An inbound transfer larger than the destination's capacity waits until the limit is raised.
- Relayers must supply enough gas for the recipient. A relay that runs out of gas in the recipient reverts instead of storing the message, so the relayer has to try again with more gas.
- A gas estimate found by simulation can be an amount at which the recipient fails with an error, for example when an ERC-1155 receive hook runs out of gas and the token reverts with `ERC1155InvalidReceiver`. The message is then stored and needs a retry. Relayers should leave a margin above their estimates.
- The first message from a remote adapter deploys its GMP account. The relayer pays for it.
- A recipient cannot send a message while receiving one. Such a message is stored, and it can be retried right after.
- Stored messages stay retryable after a client switch or migration, until the admin discards them. Discarding the messages of a compromised client also drops its legitimate ones.

## Implementation Notes

This ADR does not change any code. The contracts go in `ibc-solidity/contracts/erc7786/`, with their own `errors/`, `interfaces/`, `msgs/` and `utils/` folders, like each light client in `light-clients/`. Implementation follows in separate pull requests:

- **Adapter**: the abstract `IBCERC7786AdapterUpgradeable` and the concrete `IBCERC7786AdapterAccessManaged`, the attributes library, and their interfaces, errors and messages. The abstract contract keeps route management internal (`_setRoute`, `_removeRoute`), and the concrete contract exposes it as `restricted` functions. Discarding every message of a client can use a counter per client, which stored messages record and a discard increments. Tests run on the two-chain harness of the existing integration tests. This may be split into sending, receiving with retries, and acknowledgements with resends.
- **Token rate limits and pause**: the shared rate limit and pause logic, and the ERC-20 token and bridge.
- **ERC-721 and ERC-1155**: the remaining tokens and bridges.
- **Deployment and docs**: map `pause` and `unpause` to `PAUSER_ROLE` and `UNPAUSER_ROLE`, and the rate limit setters to `RATE_LIMITER_ROLE`, with `IBCRolesLib`. Its `rateLimiterSelectors` only covers `IRateLimit.setRateLimit`, so the new setters need selector helpers of their own. Document the adapter in [`ibc-solidity/contracts/README.md`](../../../ibc-solidity/contracts/README.md) and link this ADR from it. Run `just solidity::generate-abi` if the end-to-end tests need the new contracts.
- **Refunds**: a separate ADR.
