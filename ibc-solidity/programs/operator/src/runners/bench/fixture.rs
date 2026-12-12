// SPDX-License-Identifier: Apache-2.0
// Benchmark-only code (bench/mldsa-steps1-2): pedantic doc and cast lints are relaxed here.
#![allow(
    clippy::doc_markdown,
    clippy::missing_panics_doc,
    clippy::cast_possible_truncation,
    clippy::similar_names,
    clippy::large_enum_variant,
    clippy::too_many_lines
)]

//! Benchmark fixtures: synthetic Cosmos Hub light blocks (real voting-power distribution) signed
//! with Ed25519 or ML-DSA-65 keys, plus real ICS23 membership proofs.

use std::{collections::BTreeMap, path::Path, str::FromStr};

use anyhow::{anyhow, bail, ensure, Context, Result};
use ibc_core_commitment_types::merkle::MerkleProof;
use ibc_eureka_solidity_types::msgs::IMembershipMsgs::KVPair;
use ibc_proto::Protobuf;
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

/// How the trusted and target validator sets relate.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Overlap {
    /// Same validator set on the trusted and the target block.
    Same,
    /// Some validators of the trusted set left and others joined by the target block.
    Partial,
}

/// One real ICS23 membership proof (from `go-membership`).
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct KvProof {
    /// Path segments, hex (`["ibc", key]`).
    pub path: Vec<String>,
    /// Value, hex.
    pub value: String,
    /// `ibc.core.commitment.v1.MerkleProof`, hex.
    pub merkle_proof: String,
}

impl KvProof {
    /// Decode into the program input types.
    ///
    /// # Errors
    /// If the hex or the proof does not decode.
    pub fn decode(&self) -> Result<(KVPair, MerkleProof)> {
        let path = self
            .path
            .iter()
            .map(|p| Ok(hex::decode(p)?.into()))
            .collect::<Result<Vec<_>>>()?;
        let kv = KVPair {
            path,
            value: hex::decode(&self.value)?.into(),
        };
        let proof = MerkleProof::decode_vec(&hex::decode(&self.merkle_proof)?)
            .map_err(|e| anyhow!("merkle proof: {e}"))?;
        Ok((kv, proof))
    }
}

/// A benchmark fixture: everything the update-client and uc-and-membership programs need.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct BenchFixture {
    /// Fixture name, e.g. `mldsa65-174-partial`.
    pub name: String,
    /// Key scheme.
    pub scheme: Scheme,
    /// Validator-set relation.
    pub overlap: Overlap,
    /// Signatures the light-client verifier is expected to verify (replayed on the host).
    pub expected_signatures_verified: usize,
    /// Validators in the target set.
    pub validators: usize,
    /// Target-set validators whose commit signature is absent.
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
    /// Membership proofs against the target block's app hash.
    pub kv_proofs: Vec<KvProof>,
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
    /// `ProdVotingPowerCalculator` logic (`check_enough_trust_and_signers`, the path a skipping
    /// update takes) with a signature verifier that counts its calls.
    ///
    /// # Errors
    /// If the commit does not pass the trust or the 2/3 check.
    pub fn replay_signatures_verified(&self) -> Result<usize> {
        replay_count(self)
    }
}

thread_local! {
    static COUNT: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

// ---------------------------------------------------------------------------------------------
// Generation
// ---------------------------------------------------------------------------------------------

/// The validator snapshot as fetched from a CometBFT RPC `/validators` endpoint.
#[derive(Deserialize)]
struct RpcValidators {
    result: RpcValidatorsResult,
}

#[derive(Deserialize)]
struct RpcValidatorsResult {
    block_height: String,
    validators: Vec<RpcValidator>,
}

#[derive(Deserialize)]
struct RpcValidator {
    voting_power: String,
}

/// `go-membership` output.
#[derive(Deserialize)]
pub struct MembershipFile {
    app_hash: String,
    commitments: Vec<KvProof>,
}

/// Fixture-generation parameters.
pub struct GenParams<'a> {
    /// The `/validators` pages of the snapshot.
    pub snapshot_pages: Vec<&'a Path>,
    /// `go-membership` output.
    pub membership: &'a Path,
    /// Output directory.
    pub out_dir: &'a Path,
    /// Signature counts to generate (e.g. 15, 60, 174).
    pub counts: Vec<usize>,
    /// Validators rotated between the trusted and target set in the partial-overlap fixtures.
    pub rotated: usize,
    /// If set, generate only same-set fixtures in which exactly the `k` largest validators of
    /// the target set are absent; the fixture is named after the replayed signature count.
    pub top_absent: Option<usize>,
}

const CHAIN_ID: &str = "cosmoshub-4";
const TRUST_LEVEL: (u64, u64) = (1, 3);
const UNBONDING: u32 = 21 * 24 * 3600;
const TRUSTING: u32 = 14 * 24 * 3600;
/// Blocks between the trusted and the target header (skipping update).
const SKIP: u64 = 100;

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
    ///
    /// # Panics
    /// If signing fails.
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

/// ML-DSA-65 key from a 32-byte seed (FIPS 204 \`ML-DSA.KeyGen_internal\`).
fn mldsa65_key(xi: [u8; 32]) -> ml_dsa::ExpandedSigningKey<ml_dsa::MlDsa65> {
    ml_dsa::ExpandedSigningKey::<ml_dsa::MlDsa65>::from_seed(&xi.into())
}

/// Deterministic pure ML-DSA-65 signature with an empty context (CometBFT's \`PrivKey.Sign\`).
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

fn make_set(validators: &[&Validator]) -> Result<ValidatorSet> {
    let infos: Vec<Info> = validators.iter().map(|v| v.info.clone()).collect();
    // Proposer: the largest validator (IBC wants a proposer on validator sets).
    let mut sorted = infos.clone();
    sorted.sort_by(|a, b| b.power.cmp(&a.power).then(a.address.cmp(&b.address)));
    ValidatorSet::with_proposer(infos, sorted[0].address).map_err(|e| anyhow!("{e}"))
}

#[allow(clippy::too_many_arguments)]
fn make_block(
    height: u64,
    time: Time,
    set: &ValidatorSet,
    next_set: &ValidatorSet,
    signers: &BTreeMap<account::Id, &Signer>,
    absent: &[account::Id],
    app_hash: &[u8],
) -> Result<LightBlock> {
    let header = Header {
        version: block::header::Version { block: 11, app: 0 },
        chain_id: chain::Id::from_str(CHAIN_ID)?,
        height: Height::try_from(height)?,
        time,
        last_block_id: Some(block::Id {
            hash: h32(&format!("last-block-{height}")),
            part_set_header: parts::Header::new(1, h32(&format!("last-parts-{height}")))?,
        }),
        last_commit_hash: Some(h32(&format!("last-commit-{height}"))),
        data_hash: Some(h32(&format!("data-{height}"))),
        validators_hash: set.hash(),
        next_validators_hash: next_set.hash(),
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
    let chain_id = header.chain_id.clone();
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
        next_set.clone(),
        PeerId::new([0x42; 20]),
    ))
}

/// Count verified signatures with voting powers only (same loop as tendermint-rs's
/// `voting_power_in_impl`: walk a set in order, tally signers, stop once the threshold is met;
/// signatures are verified once and cached across both passes).
fn simulate(
    trusted: &[(account::Id, u64)],
    target: &[(account::Id, u64)],
    absent: &[account::Id],
) -> Option<usize> {
    let mut verified: Vec<account::Id> = vec![];
    let signer = |a: &account::Id| target.iter().any(|(t, _)| t == a) && !absent.contains(a);
    for (set, (num, den)) in [(trusted, TRUST_LEVEL), (target, (2, 3))] {
        let total: u64 = set.iter().map(|v| v.1).sum();
        let mut tally = 0u64;
        let mut ok = false;
        for (addr, power) in set {
            if !signer(addr) {
                continue;
            }
            if !verified.contains(addr) {
                verified.push(*addr);
            }
            tally += power;
            if u128::from(tally) * u128::from(den) > u128::from(total) * u128::from(num) {
                ok = true;
                break;
            }
        }
        if !ok {
            return None;
        }
    }
    Some(verified.len())
}

/// Choose absent validators (by rank in the target set) so that the verifier checks exactly
/// `count` signatures, keeping more than 2/3 of the power signed.
fn choose_absent(
    trusted: &[(account::Id, u64)],
    target: &[(account::Id, u64)],
    count: usize,
) -> Result<Vec<account::Id>> {
    let natural = simulate(trusted, target, &[]).ok_or_else(|| anyhow!("no quorum"))?;
    if count == natural {
        return Ok(vec![]);
    }
    ensure!(
        count > natural,
        "count {count} is below the natural count {natural}"
    );
    let n = target.len();
    // Walk-everything case: top 2 absent plus 4 others chosen so the tally passes 2/3 only at
    // the last present validator.
    if count == n - 6 {
        // Present power must pass 2/3 only with the smallest present validator, so the four
        // extra absences must sum to a narrow window: meet in the middle over pairs, then
        // confirm each candidate with the loop simulation. The smallest validator stays present.
        let top: Vec<account::Id> = target[..2].iter().map(|v| v.0).collect();
        let total: u128 = target.iter().map(|v| u128::from(v.1)).sum();
        let top_power: u128 = target[..2].iter().map(|v| u128::from(v.1)).sum();
        let p_min = u128::from(target[n - 1].1);
        let two_thirds = total * 2 / 3;
        // present = total - top_power - sum4 must lie in (2/3 total, 2/3 total + p_min].
        let hi = total.saturating_sub(top_power).saturating_sub(two_thirds);
        let lo = hi.saturating_sub(p_min + 1);
        let mut pairs: Vec<(u128, usize, usize)> = vec![];
        for i in 2..n - 1 {
            for j in i + 1..n - 1 {
                pairs.push((u128::from(target[i].1) + u128::from(target[j].1), i, j));
            }
        }
        let mut by_sum = pairs.clone();
        by_sum.sort_unstable();
        for &(s1, a, b) in &pairs {
            let (want_lo, want_hi) = (lo.saturating_sub(s1), hi.saturating_sub(s1));
            let start = by_sum.partition_point(|x| x.0 < want_lo);
            for &(_, c, d) in by_sum[start..].iter().take_while(|x| x.0 <= want_hi) {
                if c <= b {
                    continue;
                }
                let mut absent = top.clone();
                absent.extend([target[a].0, target[b].0, target[c].0, target[d].0]);
                if simulate(trusted, target, &absent) == Some(count) {
                    return Ok(absent);
                }
            }
        }
        bail!("no absent set of 6 gives {count}");
    }
    // Otherwise: the top m absent, then one or two extra absences inside the walked prefix.
    for m in 0..n {
        let absent: Vec<account::Id> = target[..m].iter().map(|v| v.0).collect();
        match simulate(trusted, target, &absent) {
            Some(c) if c == count => return Ok(absent),
            Some(c) if c < count => {
                let next: Vec<account::Id> = target[..=m].iter().map(|v| v.0).collect();
                if simulate(trusted, target, &next).is_some_and(|c2| c2 > count) {
                    for j in m + 1..n {
                        let mut a = absent.clone();
                        a.push(target[j].0);
                        if simulate(trusted, target, &a) == Some(count) {
                            return Ok(a);
                        }
                    }
                    for j in m + 1..n {
                        for k in j + 1..n {
                            let mut a = absent.clone();
                            a.extend([target[j].0, target[k].0]);
                            if simulate(trusted, target, &a) == Some(count) {
                                return Ok(a);
                            }
                        }
                    }
                }
            }
            _ => {}
        }
    }
    bail!("could not find an absent set for {count}")
}

/// Generate every fixture.
///
/// # Errors
/// On I/O errors or if a fixture fails its own checks.
#[allow(clippy::too_many_lines)]
pub fn generate(p: &GenParams<'_>) -> Result<Vec<BenchFixture>> {
    let mut powers = vec![];
    let mut snap_height = String::new();
    for page in &p.snapshot_pages {
        let r: RpcValidators = serde_json::from_slice(&std::fs::read(page)?)?;
        snap_height = r.result.block_height;
        powers.extend(
            r.result
                .validators
                .iter()
                .map(|v| v.voting_power.parse::<u64>())
                .collect::<Result<Vec<_>, _>>()?,
        );
    }
    powers.sort_unstable_by(|a, b| b.cmp(a));
    let membership: MembershipFile = serde_json::from_slice(&std::fs::read(p.membership)?)?;
    let app_hash = hex::decode(&membership.app_hash)?;
    let n = powers.len();
    let source = format!("cosmoshub-4 validators at height {snap_height} (cosmos-rpc.publicnode.com /validators, {n} validators)");
    // Ranks whose validator is replaced between the trusted and the target set (partial overlap):
    // spread over the whole set; the replacement has the same power.
    let rotated: Vec<usize> = (0..p.rotated)
        .map(|i| 5 + i * ((n - 6) / p.rotated.max(1)))
        .filter(|r| *r < n)
        .collect();

    let trusted_height = snap_height.parse::<u64>()?;
    let target_height = trusted_height + SKIP;
    let t0 = Time::from_unix_timestamp(1_765_486_800, 0)?; // 2025-12-11T21:00:00Z
    let t1 = (t0 + std::time::Duration::from_secs(SKIP * 6))?;
    let now = (t1 + std::time::Duration::from_secs(30))?;
    let now_nanos = u128::try_from(now.unix_timestamp_nanos())?;

    std::fs::create_dir_all(p.out_dir)?;
    let mut out = vec![];
    for scheme in [Scheme::Ed25519, Scheme::MlDsa65] {
        let base: Vec<Validator> = (0..n)
            .map(|i| {
                let signer = Signer::new(scheme, "bench-validator", i);
                let info = Info::new(
                    signer.public_key(),
                    vote::Power::try_from(powers[i]).unwrap(),
                );
                Validator { signer, info }
            })
            .collect();
        let joined: Vec<Validator> = rotated
            .iter()
            .map(|&r| {
                let signer = Signer::new(scheme, "bench-joined-validator", r);
                let info = Info::new(
                    signer.public_key(),
                    vote::Power::try_from(powers[r]).unwrap(),
                );
                Validator { signer, info }
            })
            .collect();
        let mut signers: BTreeMap<account::Id, &Signer> = BTreeMap::new();
        for v in base.iter().chain(joined.iter()) {
            signers.insert(v.info.address, &v.signer);
        }
        for overlap in [Overlap::Same, Overlap::Partial] {
            if p.top_absent.is_some() && overlap == Overlap::Partial {
                continue;
            }
            let trusted_vals: Vec<&Validator> = base.iter().collect();
            let target_vals: Vec<&Validator> = match overlap {
                Overlap::Same => base.iter().collect(),
                Overlap::Partial => (0..n)
                    .map(|i| {
                        rotated
                            .iter()
                            .position(|r| *r == i)
                            .map_or(&base[i], |j| &joined[j])
                    })
                    .collect(),
            };
            let trusted_set = make_set(&trusted_vals)?;
            let target_set = make_set(&target_vals)?;
            let order = |s: &ValidatorSet| {
                s.validators()
                    .iter()
                    .map(|v| (v.address, v.power.value()))
                    .collect::<Vec<_>>()
            };
            let (tr, tg) = (order(&trusted_set), order(&target_set));
            let trusted_lb = make_block(
                trusted_height,
                t0,
                &trusted_set,
                &trusted_set,
                &signers,
                &[],
                &seed("trusted-app-hash", 0),
            )?;
            let cases: Vec<(usize, Vec<account::Id>)> = if let Some(k) = p.top_absent {
                ensure!(k < tg.len(), "--top-absent {k} is not below the set size");
                let absent: Vec<account::Id> = tg[..k].iter().map(|v| v.0).collect();
                let count = simulate(&tr, &tg, &absent)
                    .ok_or_else(|| anyhow!("with the top {k} absent there is no quorum"))?;
                vec![(count, absent)]
            } else {
                p.counts
                    .iter()
                    .map(|&c| Ok((c, choose_absent(&tr, &tg, c)?)))
                    .collect::<Result<_>>()?
            };
            for (count, absent) in cases {
                let target_lb = make_block(
                    target_height,
                    t1,
                    &target_set,
                    &target_set,
                    &signers,
                    &absent,
                    &app_hash,
                )?;
                let name = format!(
                    "{}-{}-{}",
                    scheme.label(),
                    count,
                    match overlap {
                        Overlap::Same => "same",
                        Overlap::Partial => "partial",
                    }
                );
                let fixture = BenchFixture {
                    name: name.clone(),
                    scheme,
                    overlap,
                    expected_signatures_verified: count,
                    validators: n,
                    absent: absent.len(),
                    trusted_light_block: trusted_lb.clone(),
                    target_light_block: target_lb,
                    trust_level: TRUST_LEVEL,
                    trusting_period: TRUSTING,
                    unbonding_period: UNBONDING,
                    now_nanos,
                    kv_proofs: membership.commitments.clone(),
                    voting_power_source: source.clone(),
                };
                let replayed = replay_count(&fixture)?;
                ensure!(
                    replayed == count,
                    "{name}: verifier replay checks {replayed} signatures, wanted {count}"
                );
                let path = p.out_dir.join(format!("{name}.json"));
                std::fs::write(&path, serde_json::to_vec(&fixture)?)?;
                tracing::info!(
                    "{name}: {} absent, verifier checks {replayed} signatures -> {}",
                    absent.len(),
                    path.display()
                );
                out.push(fixture);
            }
        }
    }
    Ok(out)
}

/// Replay with a fresh counter.
///
/// # Errors
/// If the verifier rejects the commit.
pub fn replay_count(f: &BenchFixture) -> Result<usize> {
    COUNT.with(|c| c.set(0));
    let calc = ProvidedVotingPowerCalculator::new(ThreadCountingVerifier);
    calc.check_enough_trust_and_signers(
        &f.target_light_block.signed_header,
        &f.trusted_light_block.next_validators,
        TrustThreshold::new(f.trust_level.0, f.trust_level.1)?,
        &f.target_light_block.validators,
    )
    .map_err(|e| anyhow!("verifier rejects the commit: {e}"))?;
    Ok(COUNT.with(std::cell::Cell::get))
}

/// Default verifier that counts calls in a thread-local counter.
#[derive(Default, Clone, Copy)]
struct ThreadCountingVerifier;

impl tendermint::crypto::signature::Verifier for ThreadCountingVerifier {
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

#[cfg(test)]
mod tests {
    use super::{mldsa65_key, mldsa65_sign, seed};

    /// RustCrypto ml-dsa key generation and deterministic signing give byte-identical keys and
    /// signatures to CometBFT's crypto/mldsa65 (circl), for the step-0 vectors that CometBFT
    /// produced (seed i = SHA256("mldsa65" || be64(i)), messages are vote sign-bytes).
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
            "/../benchmarks/mldsa-steps1-2/vectors/vectors.json"
        );
        let f: F = serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap();
        for (i, v) in f.ml_dsa_65.iter().enumerate().take(174) {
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
