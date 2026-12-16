// SPDX-License-Identifier: Apache-2.0
// Benchmark-only code (bench/mldsa65): pedantic doc and cast lints are relaxed here.
#![allow(
    clippy::doc_markdown,
    clippy::missing_panics_doc,
    clippy::cast_possible_truncation,
    clippy::cast_precision_loss,
    clippy::cast_sign_loss,
    clippy::significant_drop_tightening,
    clippy::too_many_lines
)]

//! `operator bench`: execute (and optionally prove) the update-client program on fixtures read
//! from files, and record cycles, prover gas and proving latency.

pub mod fixture;

use futures::stream::{FuturesUnordered, StreamExt};
use std::{
    collections::BTreeMap,
    fmt::Write as _,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicUsize, Ordering},
        Mutex,
    },
    time::{Duration, Instant, SystemTime},
};

use alloy::sol_types::SolValue;
use anyhow::{anyhow, ensure, Context, Result};
use ibc_eureka_solidity_types::msgs::{
    IICS07TendermintMsgs::{ClientState, ConsensusState as SolConsensusState, TrustThreshold},
    IUpdateClientMsgs::UpdateClientOutput,
};
use ibc_eureka_utils::light_block::LightBlockExt;
use serde::Serialize;
use sp1_ics07_tendermint_prover::{
    programs::UpdateClientProgram,
    prover::{update_client_stdin, SP1ICS07TendermintProver, Sp1Prover, SupportedZkAlgorithm},
};
use sp1_sdk::{
    network::{
        proto::types::{ExecutionStatus, FulfillmentStatus},
        FulfillmentStrategy, NetworkMode, B256,
    },
    Elf, NetworkProver, Prover, ProverClient, SP1Stdin,
};

use crate::cli::command::bench::{BenchArgs, FixturesCmd, LookupCmd};
use fixture::{BenchFixture, GenParams, Scheme};

/// `operator bench fixtures`
///
/// # Errors
/// If generation fails.
pub fn run_fixtures(args: &FixturesCmd) -> Result<()> {
    let fixtures = fixture::generate(&GenParams {
        snapshot: &args.snapshot,
        out_dir: &args.out_dir,
        top_absent: args.top_absent.clone(),
        name_prefix: args.name_prefix.clone(),
    })?;
    for f in &fixtures {
        println!(
            "{}: {} validators, top {} absent, verifier checks {} signatures",
            f.name, f.validators, f.absent, f.expected_signatures_verified
        );
    }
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
    elf: String,
    fixture: String,
    scheme: String,
    validators: usize,
    absent: usize,
    signatures_verified: usize,
    cycles: u64,
    prover_gas: u64,
    syscalls: BTreeMap<String, u64>,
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
    /// When we saw the proof (or the failure), client clock.
    completed_at: Option<String>,
    time_to_proof_seconds: Option<f64>,
    stdin_bytes: usize,
    status: String,
    /// --concurrency of the run.
    concurrency: usize,
    /// Our requests in flight right after this one was submitted (including itself).
    in_flight_at_submit: usize,
    #[serde(flatten)]
    network: NetworkStats,
}

/// What the prover network itself reports for a request (`get_proof_request`).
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

/// `operator bench lookup`: print what the network reports for one request (read-only).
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

fn build_stdin(f: &BenchFixture, zk: SupportedZkAlgorithm) -> Result<SP1Stdin> {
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
    Ok(update_client_stdin(
        &client_state,
        &consensus,
        &header,
        f.now_nanos,
    ))
}

fn stdin_size(stdin: &SP1Stdin) -> usize {
    stdin.buffer.iter().map(Vec::len).sum()
}

fn explorer_base() -> Option<&'static str> {
    let rpc = std::env::var("NETWORK_RPC_URL")
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "https://rpc.production.succinct.xyz".to_string());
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

/// Median, 95th percentile (linear interpolation), min and max.
fn stats(mut xs: Vec<f64>) -> Option<(f64, f64, f64, f64)> {
    if xs.is_empty() {
        return None;
    }
    xs.sort_by(f64::total_cmp);
    let q = |p: f64| {
        let k = (xs.len() - 1) as f64 * p;
        let (f, c) = (k.floor() as usize, k.ceil() as usize);
        (xs[c] - xs[f]).mul_add(k - f as f64, xs[f])
    };
    Some((q(0.5), q(0.95), xs[0], xs[xs.len() - 1]))
}

/// Markdown table of the local executions, with prover-gas ratios to the Ed25519 configuration.
fn execute_summary(records: &[ExecuteRecord]) -> String {
    let base = records
        .iter()
        .find(|r| r.scheme == Scheme::Ed25519.label())
        .map(|r| r.prover_gas);
    let mut s = String::from(
        "| config | signatures | cycles | prover gas | x Ed25519 | KECCAK_PERMUTE | stdin |\n\
         |---|---:|---:|---:|---:|---:|---:|\n",
    );
    for r in records {
        let ratio = base.map_or_else(
            || "-".into(),
            |b| format!("{:.2}", r.prover_gas as f64 / b as f64),
        );
        let _ = writeln!(
            s,
            "| {} | {} | {} | {} | {ratio} | {} | {} kB |",
            r.config,
            r.signatures_verified,
            r.cycles,
            r.prover_gas,
            r.syscalls.get("KECCAK_PERMUTE").copied().unwrap_or(0),
            r.stdin_bytes / 1000
        );
    }
    s
}

/// Markdown table of the prove requests per configuration (seconds).
fn prove_summary(configs: &[Config], exec: &[ExecuteRecord], records: &[ProveRecord]) -> String {
    let mut s = String::from(
        "| config | fulfilled | ours: median | p95 | min | max | network: median | p95 | min | max | network gas = local |\n\
         |---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|\n",
    );
    let fmt = |x: Option<(f64, f64, f64, f64)>| {
        x.map_or_else(
            || "- | - | - | -".into(),
            |(a, b, c, d)| format!("{a:.1} | {b:.1} | {c:.1} | {d:.1}"),
        )
    };
    for (c, e) in configs.iter().zip(exec) {
        let rs: Vec<&ProveRecord> = records.iter().filter(|r| r.config == c.label).collect();
        let ok = rs.iter().filter(|r| r.status == "fulfilled").count();
        let ours = stats(rs.iter().filter_map(|r| r.time_to_proof_seconds).collect());
        let net = stats(
            rs.iter()
                .filter_map(|r| r.network.network_seconds.map(|x| x as f64))
                .collect(),
        );
        let gas: Vec<u64> = rs
            .iter()
            .filter_map(|r| r.network.network_gas_used)
            .collect();
        let gas_ok = if gas.is_empty() {
            "-".to_string()
        } else if gas.iter().all(|g| *g == e.prover_gas) {
            format!("yes ({})", e.prover_gas)
        } else {
            format!("NO (local {}, network {gas:?})", e.prover_gas)
        };
        let _ = writeln!(
            s,
            "| {} | {ok}/{} | {} | {} | {gas_ok} |",
            c.label,
            rs.len(),
            fmt(ours),
            fmt(net)
        );
    }
    s
}

/// Runs `job(slot)` for slots `0..n` in order, keeping at most `concurrency` (at least 1)
/// running at once and starting the next as soon as one finishes. Stops at the first error.
async fn run_bounded<F, Fut>(n: usize, concurrency: usize, mut job: F) -> Result<()>
where
    F: FnMut(usize) -> Fut,
    Fut: std::future::Future<Output = Result<()>>,
{
    let limit = concurrency.max(1);
    let mut next = 0;
    let mut pending = FuturesUnordered::new();
    loop {
        while pending.len() < limit && next < n {
            pending.push(job(next));
            next += 1;
        }
        match pending.next().await {
            Some(res) => res?,
            None => return Ok(()),
        }
    }
}

/// `operator bench update-client`
///
/// # Errors
/// If a fixture or ELF can't be read, the program rejects a fixture, or proving fails to start.
pub async fn run(args: BenchArgs) -> Result<()> {
    let mut configs = vec![];
    for run in &args.run {
        let (elf_path, fixture_path) = run
            .split_once('=')
            .ok_or_else(|| anyhow!("--run expects <ELF>=<FIXTURE>, got {run}"))?;
        let elf_path = PathBuf::from(elf_path);
        let fixture = BenchFixture::read(Path::new(fixture_path))?;
        let elf =
            std::fs::read(&elf_path).with_context(|| format!("read {}", elf_path.display()))?;
        let stdin = build_stdin(&fixture, args.proof_type)?;
        let signatures_verified = fixture.replay_signatures_verified()?;
        let elf_name = elf_path
            .file_name()
            .map_or_else(String::new, |n| n.to_string_lossy().into_owned());
        configs.push(Config {
            label: format!("{elf_name}@{}", fixture.name),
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
        let out = UpdateClientOutput::abi_decode(pv.as_slice()).with_context(|| c.label.clone())?;
        ensure!(
            out.newHeight.revisionHeight == c.fixture.target_light_block.height().value(),
            "{}: unexpected new height",
            c.label
        );
        let rec = ExecuteRecord {
            config: c.label.clone(),
            elf: c.elf_path.display().to_string(),
            fixture: c.fixture.name.clone(),
            scheme: c.fixture.scheme.label().to_string(),
            validators: c.fixture.validators,
            absent: c.fixture.absent,
            signatures_verified: c.signatures_verified,
            cycles: report.total_instruction_count(),
            prover_gas: report
                .gas()
                .ok_or_else(|| anyhow!("no gas in the execution report"))?,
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
            "{}: cycles {} gas {} signatures {}",
            rec.config,
            rec.cycles,
            rec.prover_gas,
            rec.signatures_verified
        );
        exec_records.push(rec);
    }
    std::fs::write(
        prefix.with_extension("execute.json"),
        serde_json::to_string_pretty(&exec_records)?,
    )?;
    write_csv(&prefix.with_extension("execute.csv"), &exec_records)?;
    let mut summary = format!(
        "### {}: local execute\n\n{}",
        args.name,
        execute_summary(&exec_records)
    );
    if args.execute_only {
        std::fs::write(prefix.with_extension("summary.md"), &summary)?;
        println!("{summary}");
        return Ok(());
    }

    // 2. Prove: strictly one request at a time, round-robin over configs (in --run order).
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
        explorer_base()
    } else {
        None
    };
    let programs: Vec<UpdateClientProgram> = configs
        .iter()
        .map(|c| UpdateClientProgram::new(c.elf.clone()))
        .collect();
    let mut provers = vec![];
    for program in &programs {
        provers.push(SP1ICS07TendermintProver::new(args.proof_type, &sp1_prover, program).await);
    }
    let proof_type = match args.proof_type {
        SupportedZkAlgorithm::Groth16 => "groth16",
        SupportedZkAlgorithm::Plonk => "plonk",
        SupportedZkAlgorithm::__Invalid => "invalid",
    }
    .to_string();
    let timeout = Some(Duration::from_secs(args.proof_timeout));
    let network = match &sp1_prover {
        Sp1Prover::Network(np, _) => Some(np),
        _ => None,
    };
    // Records by schedule slot; filled in as requests are submitted and completed.
    let records: Mutex<Vec<Option<ProveRecord>>> = Mutex::new(vec![]);
    let flush = || -> Result<()> {
        let rows: Vec<ProveRecord> = records
            .lock()
            .expect("records lock")
            .iter()
            .flatten()
            .cloned()
            .collect();
        std::fs::write(
            prefix.with_extension("prove.json"),
            serde_json::to_string_pretty(&rows)?,
        )?;
        write_csv(&prefix.with_extension("prove.csv"), &rows)
    };
    let in_flight = AtomicUsize::new(0);
    let concurrency = args.concurrency.max(1);

    // One request: (after --gap, except the first) submit, wait until it is fulfilled, fails or
    // times out, record it and look it up on the network. run_bounded keeps at most
    // --concurrency of these running (default 1: strictly one at a time) and starts the next as
    // soon as one has finished, lookup included.
    let (cfgs, provs, slots, inf, fl, pt) = (
        &configs,
        &provers,
        &records,
        &in_flight,
        &flush,
        &proof_type,
    );
    let n_configs = configs.len();
    let gap = args.gap;
    let run_one = move |slot: usize| async move {
        let (ci, k) = (slot % n_configs, slot / n_configs);
        if slot > 0 && gap > 0 {
            tokio::time::sleep(Duration::from_secs(gap)).await;
        }
        let (c, prover) = (&cfgs[ci], &provs[ci]);
        let submitted = SystemTime::now();
        let t0 = Instant::now();
        let request = prover.request(c.stdin.clone()).await;
        let mut rec = ProveRecord {
            config: c.label.clone(),
            index: k,
            proof_type: pt.clone(),
            request_id: None,
            explorer_url: None,
            submitted_at: rfc3339(submitted),
            submit_seconds: t0.elapsed().as_secs_f64(),
            completed_at: None,
            time_to_proof_seconds: None,
            stdin_bytes: c.stdin_bytes,
            status: "submitted".into(),
            concurrency,
            in_flight_at_submit: 0,
            network: NetworkStats::default(),
        };
        let store = |r: &ProveRecord| -> Result<()> {
            {
                let mut v = slots.lock().expect("records lock");
                if v.len() <= slot {
                    v.resize(slot + 1, None);
                }
                v[slot] = Some(r.clone());
            }
            fl()
        };
        match request {
            Err(e) => rec.status = format!("submit failed: {e}"),
            Ok(id) => {
                // Counted once our submit has returned: this request plus our others that are
                // submitted and not yet proved.
                rec.in_flight_at_submit = inf.fetch_add(1, Ordering::SeqCst) + 1;
                rec.request_id = id.map(|id| id.to_string());
                rec.explorer_url =
                    id.and_then(|id| explorer.map(|base| format!("{base}/request/{id}")));
                tracing::info!(
                    "{} #{k}: submitted {:?} {:?} ({} in flight)",
                    c.label,
                    rec.request_id,
                    rec.explorer_url,
                    rec.in_flight_at_submit
                );
                store(&rec)?;
                // Without a network prover (e.g. SP1_PROVER=mock) there is no request ID:
                // prove in-process instead.
                let outcome = if let Some(id) = id {
                    prover.wait(id, timeout).await.map(|_| ())
                } else {
                    prover.prove(c.stdin.clone()).await;
                    Ok(())
                };
                rec.time_to_proof_seconds = Some(t0.elapsed().as_secs_f64());
                rec.completed_at = Some(rfc3339(SystemTime::now()));
                rec.status = match outcome {
                    Ok(()) => "fulfilled".into(),
                    Err(e) => format!("failed: {e}"),
                };
                inf.fetch_sub(1, Ordering::SeqCst);
            }
        }
        if let (Some(np), Some(id)) = (network, rec.request_id.as_ref()) {
            if let Ok(id) = id.parse::<B256>() {
                rec.network = network_stats(np, id).await;
            }
        }
        tracing::info!("{} #{k}: {}", rec.config, rec.status);
        store(&rec)
    };

    run_bounded(args.requests * configs.len(), concurrency, run_one).await?;
    let records: Vec<ProveRecord> = records
        .into_inner()
        .expect("records lock")
        .into_iter()
        .flatten()
        .collect();
    let _ = write!(
        summary,
        "\n### {}: prove requests ({proof_type}, seconds)\n\n{}",
        args.name,
        prove_summary(&configs, &exec_records, &records)
    );
    std::fs::write(prefix.with_extension("summary.md"), &summary)?;
    println!("{summary}");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::{Cell, RefCell};

    /// run_bounded starts slots in order, never runs more than k at once, and keeps exactly k
    /// running while slots remain.
    #[tokio::test]
    async fn run_bounded_keeps_k_in_flight() {
        for k in [1usize, 2, 4] {
            let (now, at_start, order) = (
                Cell::new(0usize),
                RefCell::new(vec![]),
                RefCell::new(vec![]),
            );
            run_bounded(12, k, |slot| {
                let (now, at_start, order) = (&now, &at_start, &order);
                async move {
                    now.set(now.get() + 1);
                    at_start.borrow_mut().push(now.get());
                    order.borrow_mut().push(slot);
                    // Distinct durations: no two jobs finish in the same tick.
                    tokio::time::sleep(Duration::from_millis(40 + 9 * slot as u64)).await;
                    now.set(now.get() - 1);
                    Ok(())
                }
            })
            .await
            .unwrap();
            let want: Vec<usize> = (1..=12).map(|i| i.min(k)).collect();
            assert_eq!(*at_start.borrow(), want, "k = {k}");
            assert_eq!(*order.borrow(), (0..12).collect::<Vec<_>>(), "k = {k}");
        }
    }
}
