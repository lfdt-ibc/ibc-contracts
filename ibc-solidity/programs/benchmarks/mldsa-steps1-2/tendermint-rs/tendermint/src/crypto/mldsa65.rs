//! ML-DSA-65 (FIPS 204) consensus keys, matching CometBFT's `ml_dsa_65` key type
//! (`crypto/mldsa65`: pure ML-DSA-65, deterministic signing, empty context string).
//!
//! Only verification keys are modelled here. Signature verification lives in
//! [`crate::crypto::default::signature::Verifier`] (with the `rust-crypto` feature).

use core::fmt;

use crate::{error::Error, prelude::*};

/// Size of an encoded ML-DSA-65 public key (FIPS 204 `pkEncode`), in bytes.
pub const PUBLIC_KEY_SIZE: usize = 1952;

/// Size of an encoded ML-DSA-65 signature (FIPS 204 `sigEncode`), in bytes.
pub const SIGNATURE_SIZE: usize = 3309;

/// The CometBFT key type string (`mldsa65.KeyType`).
pub const KEY_TYPE: &str = "ml_dsa_65";

/// The CometBFT amino / JSON name of the public key (`mldsa65.PubKeyName`).
pub const PUB_KEY_NAME: &str = "cometbft/PubKeyMlDsa65";

/// An encoded ML-DSA-65 verification (public) key.
///
/// CometBFT accepts any byte string of the right length (circl's `UnmarshalBinary`
/// only unpacks it), so this type checks the length only.
#[derive(Copy, Clone, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct VerificationKey([u8; PUBLIC_KEY_SIZE]);

impl VerificationKey {
    /// Wrap an encoded public key.
    pub const fn new(bytes: [u8; PUBLIC_KEY_SIZE]) -> Self {
        Self(bytes)
    }

    /// The encoded public key.
    pub fn as_bytes(&self) -> &[u8] {
        &self.0
    }

    /// The encoded public key as a fixed-size array.
    pub fn as_array(&self) -> &[u8; PUBLIC_KEY_SIZE] {
        &self.0
    }
}

impl TryFrom<&[u8]> for VerificationKey {
    type Error = Error;

    fn try_from(bytes: &[u8]) -> Result<Self, Self::Error> {
        let array: [u8; PUBLIC_KEY_SIZE] = bytes.try_into().map_err(|_| {
            Error::invalid_key(format!(
                "ML-DSA-65 public key must be {} bytes, got {}",
                PUBLIC_KEY_SIZE,
                bytes.len()
            ))
        })?;
        Ok(Self(array))
    }
}

impl AsRef<[u8]> for VerificationKey {
    fn as_ref(&self) -> &[u8] {
        &self.0
    }
}

impl fmt::Debug for VerificationKey {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "mldsa65::VerificationKey(")?;
        for b in &self.0[..8] {
            write!(f, "{b:02X}")?;
        }
        write!(f, "...)")
    }
}
