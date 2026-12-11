// SPDX-License-Identifier: Apache-2.0

//! Verifies n Ed25519 signatures the way the SP1 update-client program does: through
//! tendermint-rs's default (rust-crypto) verifier, which is ed25519-consensus over the
//! SP1-patched curve25519-dalek-ng and sha2.
#![no_main]
sp1_zkvm::entrypoint!(main);

use tendermint::crypto::default::signature::Verifier;
use tendermint::crypto::signature::Verifier as _;
use tendermint::{PublicKey, Signature};

include!("sigs_input.rs");

pub fn main() {
    let inputs = read_sig_inputs();
    println!("cycle-tracker-report-start: verify_all");
    for i in &inputs {
        // Key decoding is part of the measured work, as it is for a light client.
        let pk = PublicKey::from_raw_ed25519(&i.pk).expect("ed25519 public key");
        let sig = Signature::try_from(i.sig.as_slice()).expect("ed25519 signature");
        Verifier::verify(pk, &i.msg, &sig).expect("ed25519 signature must verify");
    }
    println!("cycle-tracker-report-end: verify_all");
    sp1_zkvm::io::commit(&(inputs.len() as u32));
}
