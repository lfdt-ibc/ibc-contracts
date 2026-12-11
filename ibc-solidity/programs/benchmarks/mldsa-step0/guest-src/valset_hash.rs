// SPDX-License-Identifier: Apache-2.0

//! Hashes a validator set: the CometBFT validator-set hash is the RFC 6962-style simple Merkle
//! root (SHA-256) of proto-encoded SimpleValidator{pub_key, voting_power} leaves. The leaves are
//! encoded on the host by CometBFT itself (go-vectors); this guest measures only the hashing,
//! through tendermint-rs's merkle code and the SP1-patched sha2.
#![no_main]
sp1_zkvm::entrypoint!(main);

use tendermint::crypto::default::Sha256;
use tendermint::merkle::simple_hash_from_byte_vectors;

pub fn main() {
    let n: u32 = sp1_zkvm::io::read();
    let leaves: Vec<Vec<u8>> = (0..n).map(|_| sp1_zkvm::io::read_vec()).collect();
    let expected = sp1_zkvm::io::read_vec();
    println!("cycle-tracker-report-start: valset_hash");
    let root = simple_hash_from_byte_vectors::<Sha256>(&leaves);
    println!("cycle-tracker-report-end: valset_hash");
    assert_eq!(
        root.as_slice(),
        expected.as_slice(),
        "validator set hash mismatch"
    );
    sp1_zkvm::io::commit(&root);
}
