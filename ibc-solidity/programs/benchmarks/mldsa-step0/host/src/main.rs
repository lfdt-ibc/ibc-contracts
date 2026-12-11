// SPDX-License-Identifier: Apache-2.0
//! Execute-only benchmark host for mldsa-step0 (sp1-sdk 6.9, no proving, no network).
//!
//! 1. Checks the CometBFT-generated vectors natively (interop + a negative test).
//! 2. Executes each guest ELF for several N with `calculate_gas(true)` and records the
//!    instruction count, prover gas (`ExecutionReport::gas()`), syscall counts and cycle
//!    trackers.
//! 3. Writes results/results.json and results/results.md.

use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
};

use anyhow::{anyhow, bail, ensure, Context, Result};
use clap::Parser;
use serde::{Deserialize, Serialize};
use sp1_sdk::blocking::{Elf, Prover, ProverClient, SP1Stdin};

#[derive(Parser)]
struct Args {
    /// Benchmark directory (contains vectors/, elfs/, results/).
    #[arg(long, default_value = "..")]
    dir: PathBuf,
    /// Signature counts to run.
    #[arg(long, value_delimiter = ',', default_value = "0,1,15,60,174")]
    ns: Vec<usize>,
    /// Signature count for the cycle-tracker breakdown run.
    #[arg(long, default_value_t = 15)]
    breakdown_n: usize,
}

#[derive(Deserialize)]
struct SigVector {
    pub_key: String,
    msg: String,
    signature: String,
}

#[derive(Deserialize)]
struct ValSet {
    leaves: Vec<String>,
    expected_hash: String,
}

#[derive(Deserialize)]
struct Vectors {
    ml_dsa_65: Vec<SigVector>,
    ed25519: Vec<SigVector>,
    valset_ml_dsa_65: ValSet,
    valset_ed25519: ValSet,
}

struct Sig {
    pk: Vec<u8>,
    msg: Vec<u8>,
    sig: Vec<u8>,
}

fn decode(v: &[SigVector]) -> Result<Vec<Sig>> {
    v.iter()
        .map(|s| {
            Ok(Sig {
                pk: hex::decode(&s.pub_key)?,
                msg: hex::decode(&s.msg)?,
                sig: hex::decode(&s.signature)?,
            })
        })
        .collect()
}

#[derive(Serialize, Clone)]
struct Run {
    elf: String,
    n: usize,
    instructions: u64,
    gas: u64,
    syscalls: BTreeMap<String, u64>,
    cycle_tracker: BTreeMap<String, u64>,
    invocations: BTreeMap<String, u64>,
}

fn execute(client: &impl Prover, dir: &Path, elf: &str, stdin: SP1Stdin, n: usize) -> Result<Run> {
    let bytes = fs::read(dir.join("elfs").join(elf)).with_context(|| format!("read elf {elf}"))?;
    let (_pv, report) = client
        .execute(Elf::from(bytes), stdin)
        .calculate_gas(true)
        .run()
        .map_err(|e| anyhow!("execute {elf} n={n}: {e:?}"))?;
    ensure!(
        report.exit_code == 0,
        "{elf} n={n} exit code {}",
        report.exit_code
    );
    let syscalls = report
        .syscall_counts
        .iter()
        .filter(|(_, c)| **c > 0)
        .map(|(k, c)| (format!("{k:?}"), *c))
        .collect();
    let run = Run {
        elf: elf.to_string(),
        n,
        instructions: report.total_instruction_count(),
        gas: report.gas().ok_or_else(|| anyhow!("no gas in report"))?,
        syscalls,
        cycle_tracker: report.cycle_tracker.clone().into_iter().collect(),
        invocations: report.invocation_tracker.clone().into_iter().collect(),
    };
    eprintln!(
        "{elf:32} n={n:3} instructions={:>12} gas={:>12} syscalls={:?}",
        run.instructions, run.gas, run.syscalls
    );
    Ok(run)
}

fn sig_stdin(sigs: &[Sig]) -> SP1Stdin {
    let mut stdin = SP1Stdin::new();
    stdin.write(&(sigs.len() as u32));
    for s in sigs {
        stdin.write_vec(s.pk.clone());
        stdin.write_vec(s.msg.clone());
        stdin.write_vec(s.sig.clone());
    }
    stdin
}

fn interop_checks(ml: &[Sig], ed: &[Sig]) -> Result<Vec<String>> {
    use ml_dsa::{EncodedSignature, EncodedVerifyingKey, MlDsa65, Signature, VerifyingKey};
    let mut notes = vec![];
    for (i, s) in ml.iter().enumerate() {
        let vk = VerifyingKey::<MlDsa65>::decode(&EncodedVerifyingKey::<MlDsa65>::try_from(
            s.pk.as_slice(),
        )?);
        let sig =
            Signature::<MlDsa65>::decode(&EncodedSignature::<MlDsa65>::try_from(s.sig.as_slice())?)
                .ok_or_else(|| anyhow!("sig {i} decode"))?;
        ensure!(
            vk.verify_with_context(&s.msg, &[], &sig),
            "ml-dsa: CometBFT sig {i} does not verify"
        );
        // Negative: one flipped message bit must fail.
        let mut bad = s.msg.clone();
        let mid = bad.len() / 2;
        bad[mid] ^= 1;
        ensure!(
            !vk.verify_with_context(&bad, &[], &sig),
            "ml-dsa: tampered msg {i} verifies"
        );

        let lvk =
            libcrux_ml_dsa::ml_dsa_65::MLDSA65VerificationKey::new(s.pk.as_slice().try_into()?);
        let lsig = libcrux_ml_dsa::ml_dsa_65::MLDSA65Signature::new(s.sig.as_slice().try_into()?);
        libcrux_ml_dsa::ml_dsa_65::portable::verify(&lvk, &s.msg, b"", &lsig)
            .map_err(|e| anyhow!("libcrux: CometBFT sig {i} does not verify: {e:?}"))?;
        ensure!(
            libcrux_ml_dsa::ml_dsa_65::portable::verify(&lvk, &bad, b"", &lsig).is_err(),
            "libcrux: tampered msg {i} verifies"
        );
    }
    notes.push(format!(
        "{} CometBFT (circl) ML-DSA-65 signatures verify natively with ml-dsa 0.1.3 and libcrux-ml-dsa 0.0.13 (empty context); tampered messages are rejected by both",
        ml.len()
    ));
    for (i, s) in ed.iter().enumerate() {
        let vk = ed25519_consensus::VerificationKey::try_from(s.pk.as_slice())?;
        let sig = ed25519_consensus::Signature::try_from(s.sig.as_slice())?;
        vk.verify(&sig, &s.msg)
            .map_err(|e| anyhow!("ed25519 sig {i}: {e}"))?;
    }
    notes.push(format!(
        "{} CometBFT Ed25519 signatures verify natively with ed25519-consensus",
        ed.len()
    ));
    let lens: Vec<usize> = ml.iter().map(|s| s.msg.len()).collect();
    notes.push(format!(
        "vote sign-bytes length {}..{} bytes",
        lens.iter().min().unwrap(),
        lens.iter().max().unwrap()
    ));
    Ok(notes)
}

#[derive(Serialize)]
struct Output {
    notes: Vec<String>,
    runs: Vec<Run>,
}

fn main() -> Result<()> {
    let args = Args::parse();
    let dir = args.dir.clone();
    let vectors: Vectors = serde_json::from_slice(&fs::read(dir.join("vectors/vectors.json"))?)?;
    let ml = decode(&vectors.ml_dsa_65)?;
    let ed = decode(&vectors.ed25519)?;
    let mut notes = interop_checks(&ml, &ed)?;
    for n in &notes {
        eprintln!("interop: {n}");
    }

    let client = ProverClient::builder().light().build();
    let mut runs = vec![];

    let variants: [(&str, &[Sig], Option<bool>); 5] = [
        ("ed25519", &ed, None),
        ("mldsa-rustcrypto-precompile", &ml, Some(true)),
        ("mldsa-rustcrypto-raw", &ml, Some(false)),
        ("mldsa-libcrux-precompile", &ml, Some(true)),
        ("mldsa-libcrux-raw", &ml, Some(false)),
    ];
    for (elf, sigs, keccak) in variants {
        if !dir.join("elfs").join(elf).exists() {
            notes.push(format!("{elf}: ELF missing, skipped"));
            eprintln!("skip {elf}: no ELF");
            continue;
        }
        for &n in &args.ns {
            ensure!(n <= sigs.len(), "only {} vectors", sigs.len());
            let run = execute(&client, &dir, elf, sig_stdin(&sigs[..n]), n)?;
            let kp = run.syscalls.get("KECCAK_PERMUTE").copied().unwrap_or(0);
            match keccak {
                Some(false) if kp != 0 => bail!("{elf} must not use KECCAK_PERMUTE, got {kp}"),
                Some(true) if n > 0 && kp == 0 => bail!("{elf} should use KECCAK_PERMUTE, got 0"),
                _ => {}
            }
            runs.push(run);
        }
    }

    // Cycle-tracker breakdown runs (instrumented ml-dsa builds).
    for elf in [
        "mldsa-rustcrypto-precompile-ct",
        "mldsa-rustcrypto-raw-ct",
        "mldsa-libcrux-precompile-ct",
        "mldsa-libcrux-raw-ct",
    ] {
        if dir.join("elfs").join(elf).exists() {
            runs.push(execute(
                &client,
                &dir,
                elf,
                sig_stdin(&ml[..args.breakdown_n]),
                args.breakdown_n,
            )?);
        }
    }

    // Validator-set hashing.
    for (elf_label, vs) in [
        ("valset-ml_dsa_65", &vectors.valset_ml_dsa_65),
        ("valset-ed25519", &vectors.valset_ed25519),
    ] {
        let mut stdin = SP1Stdin::new();
        stdin.write(&(vs.leaves.len() as u32));
        let mut leaf_bytes = 0;
        for l in &vs.leaves {
            let b = hex::decode(l)?;
            leaf_bytes += b.len();
            stdin.write_vec(b);
        }
        stdin.write_vec(hex::decode(&vs.expected_hash)?);
        let mut run = execute(&client, &dir, "valset-hash", stdin, vs.leaves.len())?;
        run.elf = elf_label.to_string();
        notes.push(format!(
            "{elf_label}: {} leaves, {leaf_bytes} leaf bytes, root matches CometBFT",
            vs.leaves.len()
        ));
        runs.push(run);
    }

    fs::create_dir_all(dir.join("results"))?;
    let out = Output { notes, runs };
    fs::write(
        dir.join("results/results.json"),
        serde_json::to_string_pretty(&out)?,
    )?;
    eprintln!("wrote results/results.json");
    Ok(())
}
