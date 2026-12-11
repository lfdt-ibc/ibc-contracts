// SPDX-License-Identifier: Apache-2.0

//! Verifies n ML-DSA-65 signatures (pure ML-DSA, empty context) with RustCrypto ml-dsa.
#![no_main]
sp1_zkvm::entrypoint!(main);

use ml_dsa::{EncodedSignature, EncodedVerifyingKey, MlDsa65, Signature, VerifyingKey};

include!("sigs_input.rs");

pub fn main() {
    let inputs = read_sig_inputs();
    println!("cycle-tracker-report-start: verify_all");
    for i in &inputs {
        // decode() includes ExpandA, NTT(t1 * 2^d) and tr = H(pk): all per-key work.
        let enc_vk = EncodedVerifyingKey::<MlDsa65>::try_from(i.pk.as_slice()).expect("pk size");
        let vk = VerifyingKey::<MlDsa65>::decode(&enc_vk);
        let enc_sig = EncodedSignature::<MlDsa65>::try_from(i.sig.as_slice()).expect("sig size");
        let sig = Signature::<MlDsa65>::decode(&enc_sig).expect("sig decode");
        assert!(
            vk.verify_with_context(&i.msg, &[], &sig),
            "ML-DSA-65 signature must verify"
        );
    }
    println!("cycle-tracker-report-end: verify_all");
    sp1_zkvm::io::commit(&(inputs.len() as u32));
}
