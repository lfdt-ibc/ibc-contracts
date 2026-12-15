// SPDX-License-Identifier: Apache-2.0
// Benchmark-only code (bench/mldsa65): pedantic doc and cast lints are relaxed here.
#![allow(
    clippy::doc_markdown,
    clippy::missing_panics_doc,
    clippy::cast_possible_truncation,
    clippy::large_enum_variant
)]

//! Benchmark fixtures: synthetic Cosmos Hub light blocks (real voting-power distribution) signed
//! with Ed25519 or ML-DSA-65 keys, for skipping updates of the update-client program.

use std::{collections::BTreeMap, path::Path, str::FromStr};

use anyhow::{anyhow, ensure, Context, Result};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use tendermint::{
    account,
    block::{self, parts, signed_header::SignedHeader, Commit, CommitSig, Header, Height, Round},
    chain,
    crypto::default::signature::Verifier as DefaultVerifier,
    hash::{Algorithm, AppHash, Hash},
    validator::{Info, Set as ValidatorSet},
    vote::{self, Vote},
    PublicKey, Signature, Time,
};
use tendermint_light_client_verifier::{
    operations::{ProvidedVotingPowerCalculator, VotingPowerCalculator},
    types::{LightBlock, PeerId, TrustThreshold},
};

/// Signature scheme of every validator in a fixture (no mixed key sets).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Scheme {
    /// Ed25519 consensus keys.
    Ed25519,
    /// ML-DSA-65 consensus keys (CometBFT `ml_dsa_65`).
    MlDsa65,
}

impl Scheme {
    /// Short label.
    #[must_use]
    pub const fn label(self) -> &'static str {
        match self {
            Self::Ed25519 => "ed25519",
            Self::MlDsa65 => "mldsa65",
        }
    }
}

/// A benchmark fixture: a trusted and a target light block for one skipping update.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct BenchFixture {
    /// Fixture name, e.g. `mldsa65-63`.
    pub name: String,
    /// Key scheme.
    pub scheme: Scheme,
    /// Signatures the light-client verifier checks (replayed on the host).
    pub expected_signatures_verified: usize,
    /// Validators in the set (the same on both blocks).
    pub validators: usize,
    /// Validators whose commit signature is absent in the target block.
    pub absent: usize,
    /// Trusted light block.
    pub trusted_light_block: LightBlock,
    /// Target light block (target height > trusted height + 1: a skipping update).
    pub target_light_block: LightBlock,
    /// Trust level numerator / denominator of the client.
    pub trust_level: (u64, u64),
    /// Trusting period, seconds.
    pub trusting_period: u32,
    /// Unbonding period, seconds.
    pub unbonding_period: u32,
    /// "Now" passed to the programs, nanoseconds since the Unix epoch.
    pub now_nanos: u128,
    /// Where the validator snapshot came from.
    pub voting_power_source: String,
}

impl BenchFixture {
    /// Read a fixture file.
    ///
    /// # Errors
    /// If the file can't be read or parsed.
    pub fn read(path: &Path) -> Result<Self> {
        let bytes = std::fs::read(path).with_context(|| format!("read {}", path.display()))?;
        serde_json::from_slice(&bytes).with_context(|| format!("parse {}", path.display()))
    }

    /// Count the signatures the verifier checks for this update, by running tendermint-rs's own
    /// `check_enough_trust_and_signers` (the path a skipping update takes) with a signature
    /// verifier that counts its calls.
    ///
    /// # Errors
    /// If the commit does not pass the trust or the 2/3 check.
    pub fn replay_signatures_verified(&self) -> Result<usize> {
        COUNT.with(|c| c.set(0));
        let calc = ProvidedVotingPowerCalculator::new(CountingVerifier);
        calc.check_enough_trust_and_signers(
            &self.target_light_block.signed_header,
            &self.trusted_light_block.next_validators,
            TrustThreshold::new(self.trust_level.0, self.trust_level.1)?,
            &self.target_light_block.validators,
        )
        .map_err(|e| anyhow!("verifier rejects the commit: {e}"))?;
        Ok(COUNT.with(std::cell::Cell::get))
    }
}

thread_local! {
    static COUNT: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

/// The default verifier, counting its calls in a thread-local counter.
#[derive(Default, Clone, Copy)]
struct CountingVerifier;

impl tendermint::crypto::signature::Verifier for CountingVerifier {
    fn verify(
        &self,
        pubkey: PublicKey,
        msg: &[u8],
        signature: &Signature,
    ) -> Result<(), tendermint::crypto::signature::Error> {
        COUNT.with(|c| c.set(c.get() + 1));
        DefaultVerifier.verify(pubkey, msg, signature)
    }
}

// ---------------------------------------------------------------------------------------------
// Generation
// ---------------------------------------------------------------------------------------------

/// The validator snapshot (`benchmarks/mldsa65/snapshot/cosmoshub-validators.json`).
#[derive(Deserialize)]
struct Snapshot {
    chain_id: String,
    height: u64,
    source: String,
    validators: Vec<SnapshotValidator>,
}

#[derive(Deserialize)]
struct SnapshotValidator {
    voting_power: String,
}

const TRUST_LEVEL: (u64, u64) = (1, 3);
const UNBONDING: u32 = 21 * 24 * 3600;
const TRUSTING: u32 = 14 * 24 * 3600;
/// Blocks between the trusted and the target header (skipping update).
const SKIP: u64 = 100;
/// App hash of the target block. Any 32 bytes would do; this value (the root of the ICS23 store
/// the earlier uc-and-membership fixtures proved against) keeps the light blocks, and so the
/// measured cycles and gas, identical to the fixtures the cluster runs used.
const TARGET_APP_HASH: &str = "fc39de98375cd3d607e1f806ed05cd6a4ddc49f3dbb371463a7f7c688a344375";

fn seed(tag: &str, i: usize) -> [u8; 32] {
    let mut h = Sha256::new();
    h.update(tag.as_bytes());
    h.update((i as u64).to_be_bytes());
    h.finalize().into()
}

fn h32(tag: &str) -> Hash {
    Hash::from_bytes(Algorithm::Sha256, &seed(tag, 0)).expect("32 bytes")
}

/// A validator key that can sign.
pub enum Signer {
    /// Ed25519 signing key.
    Ed25519(ed25519_consensus::SigningKey),
    /// ML-DSA-65 key pair (RustCrypto ml-dsa, the library tendermint-rs PR #1533 verifies with).
    MlDsa65(Box<ml_dsa::ExpandedSigningKey<ml_dsa::MlDsa65>>),
}

impl Signer {
    /// Deterministic key `i` of the scheme (`tag` separates key families).
    #[must_use]
    pub fn new(scheme: Scheme, tag: &str, i: usize) -> Self {
        match scheme {
            Scheme::Ed25519 => Self::Ed25519(ed25519_consensus::SigningKey::from(seed(
                &format!("{tag}-ed25519"),
                i,
            ))),
            // FIPS 204 ML-DSA.KeyGen_internal(xi), the same as CometBFT's GenPrivKeyFromSeed.
            Scheme::MlDsa65 => {
                Self::MlDsa65(Box::new(mldsa65_key(seed(&format!("{tag}-mldsa65"), i))))
            }
        }
    }

    /// The consensus public key.
    #[must_use]
    pub fn public_key(&self) -> PublicKey {
        match self {
            Self::Ed25519(k) => PublicKey::from(k.verification_key()),
            Self::MlDsa65(k) => PublicKey::from_raw_mldsa65(k.verifying_key().encode().as_slice())
                .expect("1952 bytes"),
        }
    }

    /// Sign as CometBFT does: Ed25519, or deterministic pure ML-DSA-65 with an empty context.
    #[must_use]
    pub fn sign(&self, msg: &[u8]) -> Signature {
        match self {
            Self::Ed25519(k) => k.sign(msg).into(),
            Self::MlDsa65(k) => {
                let sig = mldsa65_sign(k, msg);
                Signature::try_from(sig.as_slice()).expect("3309 bytes")
            }
        }
    }
}

/// ML-DSA-65 key from a 32-byte seed (FIPS 204 `ML-DSA.KeyGen_internal`).
fn mldsa65_key(xi: [u8; 32]) -> ml_dsa::ExpandedSigningKey<ml_dsa::MlDsa65> {
    ml_dsa::ExpandedSigningKey::<ml_dsa::MlDsa65>::from_seed(&xi.into())
}

/// Deterministic pure ML-DSA-65 signature with an empty context (CometBFT's `PrivKey.Sign`).
fn mldsa65_sign(k: &ml_dsa::ExpandedSigningKey<ml_dsa::MlDsa65>, msg: &[u8]) -> Vec<u8> {
    k.sign_deterministic(msg, b"")
        .expect("ML-DSA-65 signing")
        .encode()
        .to_vec()
}

struct Validator {
    signer: Signer,
    info: Info,
}

fn make_set(validators: &[Validator]) -> Result<ValidatorSet> {
    let infos: Vec<Info> = validators.iter().map(|v| v.info.clone()).collect();
    // Proposer: the largest validator (IBC wants a proposer on validator sets).
    let mut sorted = infos.clone();
    sorted.sort_by(|a, b| b.power.cmp(&a.power).then(a.address.cmp(&b.address)));
    ValidatorSet::with_proposer(infos, sorted[0].address).map_err(|e| anyhow!("{e}"))
}

#[allow(clippy::too_many_arguments)]
fn make_block(
    chain_id: &chain::Id,
    height: u64,
    time: Time,
    set: &ValidatorSet,
    signers: &BTreeMap<account::Id, &Signer>,
    absent: &[account::Id],
    app_hash: &[u8],
) -> Result<LightBlock> {
    let header = Header {
        version: block::header::Version { block: 11, app: 0 },
        chain_id: chain_id.clone(),
        height: Height::try_from(height)?,
        time,
        last_block_id: Some(block::Id {
            hash: h32(&format!("last-block-{height}")),
            part_set_header: parts::Header::new(1, h32(&format!("last-parts-{height}")))?,
        }),
        last_commit_hash: Some(h32(&format!("last-commit-{height}"))),
        data_hash: Some(h32(&format!("data-{height}"))),
        validators_hash: set.hash(),
        next_validators_hash: set.hash(),
        consensus_hash: h32("consensus-params"),
        app_hash: AppHash::try_from(app_hash.to_vec())?,
        last_results_hash: Some(h32(&format!("results-{height}"))),
        evidence_hash: Some(h32("evidence-empty")),
        proposer_address: set.proposer().as_ref().expect("proposer").address,
    };
    let block_id = block::Id {
        hash: header.hash(),
        part_set_header: parts::Header::new(1, h32(&format!("parts-{height}")))?,
    };
    let mut sigs = Vec::with_capacity(set.validators().len());
    for (idx, v) in set.validators().iter().enumerate() {
        if absent.contains(&v.address) {
            sigs.push(CommitSig::BlockIdFlagAbsent);
            continue;
        }
        // Every validator's vote has its own timestamp, as on a real chain.
        let ts = (time + std::time::Duration::from_millis(1500 + 7 * idx as u64))?;
        let vote = Vote {
            vote_type: vote::Type::Precommit,
            height: header.height,
            round: Round::default(),
            block_id: Some(block_id),
            timestamp: Some(ts),
            validator_address: v.address,
            validator_index: vote::ValidatorIndex::try_from(idx as u32)?,
            signature: None,
            extension: vec![],
            extension_signature: None,
        };
        let msg = vote.into_signable_vec(chain_id.clone());
        let sig = signers[&v.address].sign(&msg);
        sigs.push(CommitSig::BlockIdFlagCommit {
            validator_address: v.address,
            timestamp: ts,
            signature: Some(sig),
        });
    }
    let commit = Commit {
        height: header.height,
        round: Round::default(),
        block_id,
        signatures: sigs,
    };
    Ok(LightBlock::new(
        SignedHeader::new(header, commit)?,
        set.clone(),
        set.clone(),
        PeerId::new([0x42; 20]),
    ))
}

/// Fixture-generation parameters.
pub struct GenParams<'a> {
    /// The validator snapshot (`cosmoshub-validators.json`).
    pub snapshot: &'a Path,
    /// Output directory.
    pub out_dir: &'a Path,
    /// For each value k, one fixture per scheme in which exactly the k largest validators are
    /// absent from the target commit; files are named after the replayed signature count.
    pub top_absent: Vec<usize>,
    /// Inserted between the scheme and the signature count in fixture names, e.g. `n100-`.
    pub name_prefix: String,
}

/// Generate the fixtures: for each scheme and each k in `top_absent`, a skipping update
/// (H -> H + 100) on the snapshot's validator set, the same set on both blocks.
///
/// # Errors
/// On I/O errors or if a fixture fails its own checks.
pub fn generate(p: &GenParams<'_>) -> Result<Vec<BenchFixture>> {
    let snap: Snapshot = serde_json::from_slice(&std::fs::read(p.snapshot)?)
        .with_context(|| format!("parse {}", p.snapshot.display()))?;
    let mut powers = snap
        .validators
        .iter()
        .map(|v| v.voting_power.parse::<u64>())
        .collect::<Result<Vec<_>, _>>()?;
    powers.sort_unstable_by(|a, b| b.cmp(a));
    let n = powers.len();
    let source = format!(
        "{} validators at height {} ({}, {n} validators)",
        snap.chain_id, snap.height, snap.source
    );
    let chain_id = chain::Id::from_str(&snap.chain_id)?;
    let app_hash = hex::decode(TARGET_APP_HASH)?;

    let trusted_height = snap.height;
    let target_height = trusted_height + SKIP;
    let t0 = Time::from_unix_timestamp(1_765_486_800, 0)?;
    let t1 = (t0 + std::time::Duration::from_secs(SKIP * 6))?;
    let now = (t1 + std::time::Duration::from_secs(30))?;
    let now_nanos = u128::try_from(now.unix_timestamp_nanos())?;

    std::fs::create_dir_all(p.out_dir)?;
    let mut out = vec![];
    for scheme in [Scheme::Ed25519, Scheme::MlDsa65] {
        let validators: Vec<Validator> = (0..n)
            .map(|i| {
                let signer = Signer::new(scheme, "bench-validator", i);
                let info = Info::new(
                    signer.public_key(),
                    vote::Power::try_from(powers[i]).expect("voting power"),
                );
                Validator { signer, info }
            })
            .collect();
        let signers: BTreeMap<account::Id, &Signer> = validators
            .iter()
            .map(|v| (v.info.address, &v.signer))
            .collect();
        let set = make_set(&validators)?;
        let trusted_lb = make_block(
            &chain_id,
            trusted_height,
            t0,
            &set,
            &signers,
            &[],
            &seed("trusted-app-hash", 0),
        )?;
        for &k in &p.top_absent {
            ensure!(k < n, "--top-absent {k} is not below the set size");
            // validator::Set orders by voting power, largest first.
            let absent: Vec<account::Id> =
                set.validators()[..k].iter().map(|v| v.address).collect();
            let target_lb = make_block(
                &chain_id,
                target_height,
                t1,
                &set,
                &signers,
                &absent,
                &app_hash,
            )?;
            let mut fixture = BenchFixture {
                name: String::new(),
                scheme,
                expected_signatures_verified: 0,
                validators: n,
                absent: k,
                trusted_light_block: trusted_lb.clone(),
                target_light_block: target_lb,
                trust_level: TRUST_LEVEL,
                trusting_period: TRUSTING,
                unbonding_period: UNBONDING,
                now_nanos,
                voting_power_source: source.clone(),
            };
            let count = fixture.replay_signatures_verified()?;
            fixture.name = format!("{}-{}{count}", scheme.label(), p.name_prefix);
            fixture.expected_signatures_verified = count;
            let path = p.out_dir.join(format!("{}.json", fixture.name));
            std::fs::write(&path, serde_json::to_vec(&fixture)?)?;
            tracing::info!(
                "{}: top {k} absent, verifier checks {count} signatures -> {}",
                fixture.name,
                path.display()
            );
            out.push(fixture);
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::{mldsa65_key, mldsa65_sign, seed};

    /// RustCrypto ml-dsa key generation and deterministic signing give byte-identical keys and
    /// signatures to CometBFT's crypto/mldsa65 (circl), for vectors that CometBFT produced
    /// (seed i = SHA256("mldsa65" || be64(i)), messages are vote sign-bytes).
    #[test]
    fn mldsa65_keys_and_signatures_match_cometbft() {
        #[derive(serde::Deserialize)]
        struct V {
            pub_key: String,
            msg: String,
            signature: String,
        }
        #[derive(serde::Deserialize)]
        struct F {
            ml_dsa_65: Vec<V>,
        }
        let path = concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../benchmarks/mldsa65/vectors/vectors.json"
        );
        let f: F = serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap();
        assert_eq!(f.ml_dsa_65.len(), 174);
        for (i, v) in f.ml_dsa_65.iter().enumerate() {
            let k = mldsa65_key(seed("mldsa65", i));
            assert_eq!(
                hex::encode(k.verifying_key().encode().as_slice()),
                v.pub_key,
                "key {i}"
            );
            let sig = mldsa65_sign(&k, &hex::decode(&v.msg).unwrap());
            assert_eq!(hex::encode(sig), v.signature, "signature {i}");
        }
    }
}
