// SPDX-License-Identifier: Apache-2.0

// Shared input reading for the signature-verification guests (included with `include!`).
// Input: n: u32, then n x (pub_key, msg, signature) as byte vectors.

/// One (public key, message, signature) triple.
struct SigInput {
    pk: Vec<u8>,
    msg: Vec<u8>,
    sig: Vec<u8>,
}

fn read_sig_inputs() -> Vec<SigInput> {
    let n: u32 = sp1_zkvm::io::read();
    (0..n)
        .map(|_| SigInput {
            pk: sp1_zkvm::io::read_vec(),
            msg: sp1_zkvm::io::read_vec(),
            sig: sp1_zkvm::io::read_vec(),
        })
        .collect()
}
