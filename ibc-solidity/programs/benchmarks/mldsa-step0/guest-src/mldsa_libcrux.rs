// SPDX-License-Identifier: Apache-2.0

//! Verifies n ML-DSA-65 signatures (pure ML-DSA, empty context) with libcrux-ml-dsa (portable).
#![no_main]
sp1_zkvm::entrypoint!(main);

use libcrux_ml_dsa::ml_dsa_65::{portable, MLDSA65Signature, MLDSA65VerificationKey};

include!("sigs_input.rs");

pub fn main() {
    let inputs = read_sig_inputs();
    println!("cycle-tracker-report-start: verify_all");
    for i in &inputs {
        let vk = MLDSA65VerificationKey::new(i.pk.as_slice().try_into().expect("pk size"));
        let sig = MLDSA65Signature::new(i.sig.as_slice().try_into().expect("sig size"));
        portable::verify(&vk, &i.msg, b"", &sig).expect("ML-DSA-65 signature must verify");
    }
    println!("cycle-tracker-report-end: verify_all");
    sp1_zkvm::io::commit(&(inputs.len() as u32));
}
