# Vendored tendermint-rs with ML-DSA-65 (bench only)

These crates are tendermint-rs at cometbft/tendermint-rs `a2aa5bff` (v0.40.4 plus the
"`&self` in `Verifier::verify`" change that ibc-contracts already used from git) plus one
commit, `32c89e7e feat(tendermint): ML-DSA-65 consensus keys (CometBFT ml_dsa_65)`.
The commit is also in `../tendermint-rs-mldsa65.patch`; apply it to tendermint-rs `a2aa5bff`
with `git am` to upstream or review it. Only the crates that ibc-contracts patches are copied.

Both ibc-contracts workspaces that build the SP1 programs and the operator point their
`[patch.crates-io]` here.
