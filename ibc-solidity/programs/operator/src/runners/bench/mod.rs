// SPDX-License-Identifier: Apache-2.0
// Benchmark-only code (bench/mldsa-steps1-2): pedantic doc and cast lints are relaxed here.
#![allow(
    clippy::doc_markdown,
    clippy::missing_panics_doc,
    clippy::cast_possible_truncation,
    clippy::similar_names,
    clippy::large_enum_variant,
    clippy::too_many_lines,
    clippy::items_after_statements,
    clippy::significant_drop_tightening
)]

//! `operator bench`: execute (and optionally prove) the update-client and uc-and-membership
//! programs on fixtures read from files, and record cycles, prover gas and proving latency.

pub mod fixture;

use std::{
    path::{Path, PathBuf},
    time::{Duration, Instant, SystemTime},
};

use alloy::sol_types::SolValue;
use anyhow::{anyhow, ensure, Context, Result};
use futures::{stream::FuturesUnordered, StreamExt};
use ibc_eureka_solidity_types::msgs::{
    IICS07TendermintMsgs::{ClientState, ConsensusState as SolConsensusState, TrustThreshold},
    IUpdateClientAndMembershipMsgs::UcAndMembershipOutput,
    IUpdateClientMsgs::UpdateClientOutput,
};
use ibc_eureka_utils::light_block::LightBlockExt;
use serde::Serialize;
use sp1_ics07_tendermint_prover::{
    programs::{UpdateClientAndMembershipProgram, UpdateClientProgram},
    prover::{
        uc_and_membership_stdin, update_client_stdin, SP1ICS07TendermintProver, Sp1Prover,
        SupportedZkAlgorithm,
    },
};
use sp1_sdk::{
    network::{
        proto::types::{ExecutionStatus, FulfillmentStatus},
        FulfillmentStrategy, NetworkMode, B256,
    },
    Elf, NetworkProver, Prover, ProverClient, SP1Stdin,
};

use crate::cli::command::bench::{BenchArgs, FixturesCmd, LookupCmd, Program};
use fixture::{BenchFixture, GenParams};

/// `operator bench fixtures`
///
/// # Errors
/// If generation fails.
pub fn run_fixtures(args: &FixturesCmd) -> Result<()> {
    let pages: Vec<&Path> = args.snapshot.iter().map(PathBuf::as_path).collect();
    let fixtures = fixture::generate(&GenParams {
        snapshot_pages: pages,
        membership: &args.membership,
        out_dir: &args.out_dir,
        counts: args.counts.clone(),
        rotated: args.rotated,
    })?;
    println!(
        "generated {} fixtures in {}",
        fixtures.len(),
        args.out_dir.display()
    );
    Ok(())
}

/// One benchmark configuration: an ELF run on a fixture.
struct Config {
    label: String,
    elf_path: PathBuf,
    elf: Vec<u8>,
    fixture: BenchFixture,
    stdin: SP1Stdin,
    stdin_bytes: usize,
    signatures_verified: usize,
}

#[derive(Serialize)]
struct ExecuteRecord {
    config: String,
    program: String,
    elf: String,
    fixture: String,
    scheme: String,
    overlap: String,
    packets: usize,
    validators: usize,
    absent: usize,
    signatures_verified: usize,
    cycles: u64,
    prover_gas: u64,
    shards: Option<u64>,
    syscalls: std::collections::BTreeMap<String, u64>,
    stdin_bytes: usize,
    execute_seconds: f64,
}

#[derive(Serialize, Clone)]
struct ProveRecord {
    config: String,
    index: usize,
    proof_type: String,
    request_id: Option<String>,
    explorer_url: Option<String>,
    submitted_at: String,
    submit_seconds: f64,
    time_to_proof_seconds: Option<f64>,
    stdin_bytes: usize,
    status: String,
    #[serde(flatten)]
    network: NetworkStats,
}

/// What the prover network itself reports for a request (\`get_proof_request\`).
#[derive(Serialize, Clone, Default)]
pub struct NetworkStats {
    /// Prover gas used, as the network accounts it.
    pub network_gas_used: Option<u64>,
    /// Gas limit the request was submitted with.
    pub network_gas_limit: Option<u64>,
    /// Cycles of the network's execution.
    pub network_cycles: Option<u64>,
    /// When the network created the request (RFC 3339, second resolution).
    pub created_at: Option<String>,
    /// When the network marked it fulfilled (RFC 3339, second resolution).
    pub fulfilled_at: Option<String>,
    /// fulfilled_at - created_at, seconds.
    pub network_seconds: Option<u64>,
    /// Fulfillment status name.
    pub fulfillment_status: Option<String>,
    /// Execution status name.
    pub execution_status: Option<String>,
    /// Why the lookup failed, if it did.
    pub lookup_error: Option<String>,
}

fn unix_rfc3339(secs: u64) -> Option<String> {
    tendermint::Time::from_unix_timestamp(i64::try_from(secs).ok()?, 0)
        .ok()
        .map(|t| t.to_rfc3339())
}

/// Ask the network for a request's details. Never fails: errors and missing fields are left empty.
pub async fn network_stats(prover: &NetworkProver, request_id: B256) -> NetworkStats {
    match prover.get_proof_request(request_id).await {
        Err(e) => NetworkStats {
            lookup_error: Some(format!("{e}")),
            ..NetworkStats::default()
        },
        Ok(None) => NetworkStats {
            lookup_error: Some("request not found".into()),
            ..NetworkStats::default()
        },
        Ok(Some(r)) => NetworkStats {
            network_gas_used: r.gas_used,
            network_gas_limit: Some(r.gas_limit).filter(|g| *g > 0),
            network_cycles: r.cycles,
            created_at: Some(r.created_at).filter(|t| *t > 0).and_then(unix_rfc3339),
            fulfilled_at: r.fulfilled_at.and_then(unix_rfc3339),
            network_seconds: r
                .fulfilled_at
                .and_then(|f| f.checked_sub(r.created_at))
                .filter(|_| r.created_at > 0),
            fulfillment_status: FulfillmentStatus::try_from(r.fulfillment_status)
                .ok()
                .map(|s| s.as_str_name().to_string()),
            execution_status: ExecutionStatus::try_from(r.execution_status)
                .ok()
                .map(|s| s.as_str_name().to_string()),
            lookup_error: None,
        },
    }
}

/// \`operator bench lookup\`: print what the network reports for one request (read-only).
///
/// # Errors
/// If the request ID does not parse or no requester key is configured.
pub async fn run_lookup(args: &LookupCmd) -> Result<()> {
    let id: B256 = args
        .request_id
        .parse()
        .map_err(|e| anyhow!("request id: {e}"))?;
    // The SDK's network client is built around a requester signer even for reads.
    ensure!(
        std::env::var("NETWORK_PRIVATE_KEY").is_ok_and(|k| !k.is_empty()),
        "NETWORK_PRIVATE_KEY is not set: sp1-sdk's NetworkProver needs a requester key to be built, even for read-only lookups"
    );
    let prover = if args.private_cluster {
        ProverClient::builder()
            .network_for(NetworkMode::Reserved)
            .build()
            .await
    } else {
        ProverClient::builder().network().build().await
    };
    let stats = network_stats(&prover, id).await;
    let mut out = serde_json::to_value(&stats)?;
    out["request_id"] = serde_json::Value::String(id.to_string());
    println!("{}", serde_json::to_string_pretty(&out)?);
    Ok(())
}

fn rfc3339(t: SystemTime) -> String {
    let d = t.duration_since(SystemTime::UNIX_EPOCH).unwrap_or_default();
    tendermint::Time::from_unix_timestamp(i64::try_from(d.as_secs()).unwrap_or(0), d.subsec_nanos())
        .map_or_else(|_| format!("{}", d.as_secs_f64()), |t| t.to_rfc3339())
}

fn build_stdin(
    program: Program,
    f: &BenchFixture,
    packets: usize,
    zk: SupportedZkAlgorithm,
) -> Result<SP1Stdin> {
    let trusted = &f.trusted_light_block;
    let client_state: ClientState = trusted.to_sol_client_state(
        TrustThreshold {
            numerator: u8::try_from(f.trust_level.0)?,
            denominator: u8::try_from(f.trust_level.1)?,
        },
        f.unbonding_period,
        f.trusting_period,
        zk,
    )?;
    let consensus: SolConsensusState = trusted.to_consensus_state().into();
    let header = f.target_light_block.clone().into_header(trusted);
    Ok(match program {
        Program::UpdateClient => {
            update_client_stdin(&client_state, &consensus, &header, f.now_nanos)
        }
        Program::UcAndMembership => {
            ensure!(
                packets >= 1 && packets <= f.kv_proofs.len(),
                "fixture has {} membership proofs",
                f.kv_proofs.len()
            );
            let kvs = f.kv_proofs[..packets]
                .iter()
                .map(fixture::KvProof::decode)
                .collect::<Result<Vec<_>>>()?;
            uc_and_membership_stdin(&client_state, &consensus, &header, f.now_nanos, kvs)
        }
    })
}

fn stdin_size(stdin: &SP1Stdin) -> usize {
    stdin.buffer.iter().map(Vec::len).sum()
}

fn check_output(
    program: Program,
    f: &BenchFixture,
    packets: usize,
    public_values: &[u8],
) -> Result<()> {
    let target = f.target_light_block.height().value();
    match program {
        Program::UpdateClient => {
            let out = UpdateClientOutput::abi_decode(public_values)?;
            ensure!(
                out.newHeight.revisionHeight == target,
                "unexpected new height"
            );
        }
        Program::UcAndMembership => {
            let out = UcAndMembershipOutput::abi_decode(public_values)?;
            ensure!(
                out.updateClientOutput.newHeight.revisionHeight == target,
                "unexpected new height"
            );
            ensure!(out.kvPairs.len() == packets, "unexpected kv pair count");
        }
    }
    Ok(())
}

fn explorer_base(private_cluster: bool) -> Option<&'static str> {
    let rpc = std::env::var("NETWORK_RPC_URL")
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| {
            if private_cluster {
                "https://rpc.production.succinct.xyz"
            } else {
                "https://rpc.mainnet.succinct.xyz"
            }
            .to_string()
        });
    match rpc.trim_end_matches('/') {
        "https://rpc.mainnet.succinct.xyz" => Some("https://explorer.succinct.xyz"),
        "https://rpc.production.succinct.xyz" => Some("https://explorer.reserved.succinct.xyz"),
        "https://rpc.private.succinct.xyz" => Some("https://explorer-private.succinct.xyz"),
        _ => None,
    }
}

fn write_csv<T: Serialize>(path: &Path, rows: &[T]) -> Result<()> {
    let values: Vec<serde_json::Value> = rows
        .iter()
        .map(serde_json::to_value)
        .collect::<Result<_, _>>()?;
    let Some(first) = values.first().and_then(|v| v.as_object()) else {
        return Ok(std::fs::write(path, "")?);
    };
    let cols: Vec<String> = first.keys().cloned().collect();
    let mut out = cols.join(",") + "\n";
    for v in &values {
        let row: Vec<String> = cols
            .iter()
            .map(|c| match &v[c] {
                serde_json::Value::Null => String::new(),
                serde_json::Value::String(s) => s.clone(),
                other => other.to_string(),
            })
            .map(|cell| {
                if cell.contains([',', '"', '\n']) {
                    format!("\"{}\"", cell.replace('"', "\"\""))
                } else {
                    cell
                }
            })
            .collect();
        out += &(row.join(",") + "\n");
    }
    Ok(std::fs::write(path, out)?)
}

/// `operator bench update-client` and `operator bench uc-and-membership`
///
/// # Errors
/// If a fixture or ELF can't be read, a program rejects a fixture, or proving fails to start.
#[allow(clippy::too_many_lines)]
pub async fn run(program: Program, args: BenchArgs) -> Result<()> {
    let packets = match program {
        Program::UpdateClient => 0,
        Program::UcAndMembership => args.packets,
    };
    let mut configs = vec![];
    for run in &args.run {
        let (elf_path, fixture_path) = run
            .split_once('=')
            .ok_or_else(|| anyhow!("--run expects <ELF>=<FIXTURE>, got {run}"))?;
        let elf_path = PathBuf::from(elf_path);
        let fixture = BenchFixture::read(Path::new(fixture_path))?;
        let elf =
            std::fs::read(&elf_path).with_context(|| format!("read {}", elf_path.display()))?;
        let stdin = build_stdin(program, &fixture, packets, args.proof_type)?;
        let signatures_verified = fixture.replay_signatures_verified()?;
        let elf_name = elf_path
            .file_name()
            .map_or_else(String::new, |n| n.to_string_lossy().into_owned());
        let label = match program {
            Program::UpdateClient => format!("{elf_name}@{}", fixture.name),
            Program::UcAndMembership => format!("{elf_name}@{}+{packets}pkt", fixture.name),
        };
        configs.push(Config {
            label,
            elf_path,
            elf,
            stdin_bytes: stdin_size(&stdin),
            stdin,
            fixture,
            signatures_verified,
        });
    }
    ensure!(
        !configs.is_empty(),
        "give at least one --run <ELF>=<FIXTURE>"
    );
    std::fs::create_dir_all(&args.out_dir)?;
    let prefix = args.out_dir.join(&args.name);

    // 1. Execute locally with gas calculation.
    let light = ProverClient::builder().light().build().await;
    let mut exec_records = vec![];
    for c in &configs {
        let started = Instant::now();
        let (pv, report) = light
            .execute(Elf::from(c.elf.clone()), c.stdin.clone())
            .calculate_gas(true)
            .await
            .map_err(|e| anyhow!("{}: execution failed: {e:?}", c.label))?;
        ensure!(
            report.exit_code == 0,
            "{}: exit code {}",
            c.label,
            report.exit_code
        );
        check_output(program, &c.fixture, packets, pv.as_slice())
            .with_context(|| c.label.clone())?;
        let rec = ExecuteRecord {
            config: c.label.clone(),
            program: format!("{program:?}"),
            elf: c.elf_path.display().to_string(),
            fixture: c.fixture.name.clone(),
            scheme: c.fixture.scheme.label().to_string(),
            overlap: format!("{:?}", c.fixture.overlap).to_lowercase(),
            packets,
            validators: c.fixture.validators,
            absent: c.fixture.absent,
            signatures_verified: c.signatures_verified,
            cycles: report.total_instruction_count(),
            prover_gas: report
                .gas()
                .ok_or_else(|| anyhow!("no gas in the execution report"))?,
            // sp1-sdk 6.9's ExecutionReport has no shard count; the network reports it per request.
            shards: None,
            syscalls: report
                .syscall_counts
                .iter()
                .filter(|(_, n)| **n > 0)
                .map(|(k, n)| (format!("{k:?}"), *n))
                .collect(),
            stdin_bytes: c.stdin_bytes,
            execute_seconds: started.elapsed().as_secs_f64(),
        };
        tracing::info!(
            "{}: cycles {} gas {} signatures {} stdin {} B",
            rec.config,
            rec.cycles,
            rec.prover_gas,
            rec.signatures_verified,
            rec.stdin_bytes
        );
        exec_records.push(rec);
    }
    std::fs::write(
        prefix.with_extension("execute.json"),
        serde_json::to_string_pretty(&exec_records)?,
    )?;
    write_csv(&prefix.with_extension("execute.csv"), &exec_records)?;
    println!(
        "execute results: {}",
        prefix.with_extension("execute.csv").display()
    );
    if args.execute_only {
        return Ok(());
    }

    // 2. Prove: N requests per configuration, one every interval, round-robin over configs.
    let sp1_prover = if args.private_cluster {
        Sp1Prover::Network(
            ProverClient::builder()
                .network_for(NetworkMode::Reserved)
                .build()
                .await,
            FulfillmentStrategy::Reserved,
        )
    } else {
        Sp1Prover::Env(ProverClient::from_env().await)
    };
    let explorer = if args.private_cluster {
        explorer_base(true)
    } else {
        None
    };
    let uc_programs: Vec<UpdateClientProgram> = configs
        .iter()
        .map(|c| UpdateClientProgram::new(c.elf.clone()))
        .collect();
    let ucm_programs: Vec<UpdateClientAndMembershipProgram> = configs
        .iter()
        .map(|c| UpdateClientAndMembershipProgram::new(c.elf.clone()))
        .collect();
    enum AnyProver<'a> {
        Uc(SP1ICS07TendermintProver<'a, UpdateClientProgram>),
        Ucm(SP1ICS07TendermintProver<'a, UpdateClientAndMembershipProgram>),
    }
    let mut provers = vec![];
    for i in 0..configs.len() {
        provers.push(match program {
            Program::UpdateClient => AnyProver::Uc(
                SP1ICS07TendermintProver::new(args.proof_type, &sp1_prover, &uc_programs[i]).await,
            ),
            Program::UcAndMembership => AnyProver::Ucm(
                SP1ICS07TendermintProver::new(args.proof_type, &sp1_prover, &ucm_programs[i]).await,
            ),
        });
    }
    let proof_type = match args.proof_type {
        SupportedZkAlgorithm::Groth16 => "groth16",
        SupportedZkAlgorithm::Plonk => "plonk",
        SupportedZkAlgorithm::__Invalid => "invalid",
    }
    .to_string();
    let timeout = Some(Duration::from_secs(args.proof_timeout));
    let schedule: Vec<(usize, usize)> = (0..args.requests)
        .flat_map(|k| (0..configs.len()).map(move |c| (c, k)))
        .collect();
    let start = tokio::time::Instant::now();
    let mut records: Vec<ProveRecord> = vec![];
    let mut pending = FuturesUnordered::new();
    let flush = |records: &Vec<ProveRecord>| -> Result<()> {
        std::fs::write(
            prefix.with_extension("prove.json"),
            serde_json::to_string_pretty(records)?,
        )?;
        write_csv(&prefix.with_extension("prove.csv"), records)
    };

    for (slot, (ci, k)) in schedule.iter().copied().enumerate() {
        let deadline = start + Duration::from_secs(args.interval) * u32::try_from(slot)?;
        loop {
            tokio::select! {
                Some(done) = pending.next(), if !pending.is_empty() => {
                    let done: ProveRecord = done;
                    tracing::info!("{} #{}: {}", done.config, done.index, done.status);
                    if let Some(r) = records.iter_mut().find(|r| r.config == done.config && r.index == done.index) { *r = done; }
                    flush(&records)?;
                }
                () = tokio::time::sleep_until(deadline) => break,
            }
        }
        let c = &configs[ci];
        let submitted = SystemTime::now();
        let t0 = Instant::now();
        let request = match &provers[ci] {
            AnyProver::Uc(p) => p.request(c.stdin.clone()).await,
            AnyProver::Ucm(p) => p.request(c.stdin.clone()).await,
        };
        let mut rec = ProveRecord {
            config: c.label.clone(),
            index: k,
            proof_type: proof_type.clone(),
            request_id: None,
            explorer_url: None,
            submitted_at: rfc3339(submitted),
            submit_seconds: t0.elapsed().as_secs_f64(),
            time_to_proof_seconds: None,
            stdin_bytes: c.stdin_bytes,
            status: "submitted".into(),
            network: NetworkStats::default(),
        };
        match request {
            Err(e) => rec.status = format!("submit failed: {e}"),
            Ok(id) => {
                rec.request_id = id.map(|id| id.to_string());
                rec.explorer_url =
                    id.and_then(|id| explorer.map(|base| format!("{base}/request/{id}")));
                tracing::info!(
                    "{} #{k}: submitted {:?} {:?}",
                    c.label,
                    rec.request_id,
                    rec.explorer_url
                );
                let base = rec.clone();
                let prover = &provers[ci];
                let stdin = c.stdin.clone();
                let network = match &sp1_prover {
                    Sp1Prover::Network(np, _) => Some(np),
                    _ => None,
                };
                pending.push(async move {
                    let mut r = base;
                    let res = match (prover, id) {
                        (AnyProver::Uc(p), Some(id)) => p.wait(id, timeout).await.map(|_| ()),
                        (AnyProver::Ucm(p), Some(id)) => p.wait(id, timeout).await.map(|_| ()),
                        (AnyProver::Uc(p), None) => {
                            p.prove(stdin).await;
                            Ok(())
                        }
                        (AnyProver::Ucm(p), None) => {
                            p.prove(stdin).await;
                            Ok(())
                        }
                    };
                    r.time_to_proof_seconds = Some(t0.elapsed().as_secs_f64());
                    if let (Some(np), Some(id)) = (network, id) {
                        r.network = network_stats(np, id).await;
                    }
                    r.status = match res {
                        Ok(()) => "fulfilled".into(),
                        Err(e) => format!("failed: {e}"),
                    };
                    r
                });
            }
        }
        records.push(rec);
        flush(&records)?;
    }
    while let Some(done) = pending.next().await {
        tracing::info!("{} #{}: {}", done.config, done.index, done.status);
        if let Some(r) = records
            .iter_mut()
            .find(|r| r.config == done.config && r.index == done.index)
        {
            *r = done;
        }
        flush(&records)?;
    }
    println!(
        "prove results: {}",
        prefix.with_extension("prove.csv").display()
    );
    Ok(())
}
