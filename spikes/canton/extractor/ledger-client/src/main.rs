//! Minimal relayer-side use of a Canton participant, as the relayer party:
//!   1. list the party's updates over the Ledger API v2 (gRPC, tonic client generated in build.rs),
//!   2. fetch the proof for a created contract from the extractor sidecar,
//!   3. submit a Daml command and see it arrive on a live update subscription.
//!
//! Usage: u3-ledger-client <topology.json> [ledger-api-url] [extractor-url]

use std::{collections::HashMap, time::Duration};

use anyhow::{anyhow, Context, Result};

pub mod com {
    pub mod daml {
        pub mod ledger {
            pub mod api {
                pub mod v2 {
                    tonic::include_proto!("com.daml.ledger.api.v2");
                }
            }
        }
    }
}
pub mod google {
    pub mod rpc {
        tonic::include_proto!("google.rpc");
    }
}

use com::daml::ledger::api::v2::{
    command, command_service_client::CommandServiceClient, cumulative_filter::IdentifierFilter,
    event, get_updates_response::Update, state_service_client::StateServiceClient,
    update_service_client::UpdateServiceClient, value, Command, Commands, CreateCommand,
    CumulativeFilter, EventFormat, Filters, GetLedgerEndRequest, GetUpdatesRequest, Identifier,
    Record, RecordField, SubmitAndWaitRequest, Transaction, TransactionFormat, TransactionShape,
    UpdateFormat, Value, WildcardFilter,
};

/// Everything the party can see, as created/archived events.
fn updates_for(party: &str, begin_exclusive: i64, end_inclusive: Option<i64>) -> GetUpdatesRequest {
    let wildcard = Filters {
        cumulative: vec![CumulativeFilter {
            identifier_filter: Some(IdentifierFilter::WildcardFilter(WildcardFilter::default())),
        }],
    };
    GetUpdatesRequest {
        begin_exclusive,
        end_inclusive,
        update_format: Some(UpdateFormat {
            include_transactions: Some(TransactionFormat {
                event_format: Some(EventFormat {
                    filters_by_party: HashMap::from([(party.to_string(), wildcard)]),
                    verbose: true,
                    ..Default::default()
                }),
                transaction_shape: TransactionShape::AcsDelta as i32,
            }),
            ..Default::default()
        }),
        ..Default::default()
    }
}

fn describe(tx: &Transaction) -> String {
    let created: Vec<String> = tx
        .events
        .iter()
        .filter_map(|e| match &e.event {
            Some(event::Event::Created(c)) => {
                let t = c.template_id.as_ref()?;
                Some(format!("{}:{} {}", t.module_name, t.entity_name, c.contract_id))
            }
            _ => None,
        })
        .collect();
    format!("offset={} update_id={} created={created:?}", tx.offset, tx.update_id)
}

#[tokio::main]
async fn main() -> Result<()> {
    let mut args = std::env::args().skip(1);
    let topology_path = args.next().context("usage: u3-ledger-client <topology.json> [ledger] [extractor]")?;
    let ledger_url = args.next().unwrap_or_else(|| "http://127.0.0.1:15021".to_string());
    let extractor_url = args.next().unwrap_or_else(|| "http://127.0.0.1:15080".to_string());
    let topology: serde_json::Value = serde_json::from_slice(&std::fs::read(topology_path)?)?;
    let relayer = topology["relayer"].as_str().context("relayer party")?.to_string();

    // No token: the local participant has no auth-services configured. With auth enabled, wrap the
    // channel in an interceptor that sets `authorization: Bearer <jwt>`.
    let channel = tonic::transport::Channel::from_shared(ledger_url)?.connect().await?;

    // 1. List the relayer party's updates up to the current ledger end.
    let end = StateServiceClient::new(channel.clone())
        .get_ledger_end(GetLedgerEndRequest::default())
        .await?
        .into_inner()
        .offset;
    println!("ledger end: {end}");
    let mut updates = UpdateServiceClient::new(channel.clone());
    let mut stream = updates.get_updates(updates_for(&relayer, 0, Some(end))).await?.into_inner();
    let mut transactions = Vec::new();
    while let Some(response) = stream.message().await? {
        if let Some(Update::Transaction(tx)) = response.update {
            transactions.push(tx);
        }
    }
    println!("{} transactions visible to {relayer}", transactions.len());
    for tx in transactions.iter().rev().take(3).rev() {
        println!("  {}", describe(tx));
    }

    // 2. Fetch the proof for the newest contract created in those updates.
    let (tx, contract_id) = transactions
        .iter()
        .rev()
        .find_map(|tx| {
            tx.events.iter().find_map(|e| match &e.event {
                Some(event::Event::Created(c)) => Some((tx, c.contract_id.clone())),
                _ => None,
            })
        })
        .ok_or_else(|| anyhow!("no created event for the relayer yet; run local/create-iou.sh"))?;
    let record_time = tx.record_time.as_ref().context("record time")?.to_string();
    let started = std::time::Instant::now();
    let proof: serde_json::Value = reqwest::Client::new()
        .get(format!("{extractor_url}/proof"))
        .query(&[
            ("updateId", tx.update_id.as_str()),
            ("contractId", contract_id.as_str()),
            ("recordTime", record_time.as_str()),
        ])
        .send()
        .await?
        .error_for_status()?
        .json()
        .await?;
    println!(
        "proof for {} in {:?}: rootHash={} verdict={} signatures={} leafBytes={} pathSteps={}",
        tx.update_id,
        started.elapsed(),
        proof["rootHash"].as_str().unwrap_or("?"),
        proof["verdict"]["kind"].as_str().unwrap_or("?"),
        proof["verdict"]["signatures"].as_array().map_or(0, Vec::len),
        proof["leaf"]["bytes"].as_str().map_or(0, |s| s.len() / 2),
        proof["merklePath"].as_array().map_or(0, Vec::len),
    );

    // 3. Subscribe from the ledger end, then submit a command as the relayer party.
    let mut live = updates.get_updates(updates_for(&relayer, end, None)).await?.into_inner();
    let command_id = format!("u3-rust-{}", std::process::id());
    let create = CreateCommand {
        // "#<package-name>" lets the participant pick the vetted package version.
        template_id: Some(Identifier {
            package_id: "#CantonExamples".to_string(),
            module_name: "Iou".to_string(),
            entity_name: "Dummy".to_string(),
        }),
        create_arguments: Some(Record {
            record_id: None,
            fields: vec![RecordField {
                label: "party".to_string(),
                value: Some(Value { sum: Some(value::Sum::Party(relayer.clone())) }),
            }],
        }),
    };
    let submitted = CommandServiceClient::new(channel)
        .submit_and_wait(SubmitAndWaitRequest {
            commands: Some(Commands {
                user_id: "u3-relayer".to_string(),
                command_id: command_id.clone(),
                act_as: vec![relayer.clone()],
                commands: vec![Command { command: Some(command::Command::Create(create)) }],
                ..Default::default()
            }),
        })
        .await?
        .into_inner();
    println!("submitted {command_id}: update_id={} offset={}", submitted.update_id, submitted.completion_offset);

    let seen = tokio::time::timeout(Duration::from_secs(20), async {
        while let Some(response) = live.message().await? {
            if let Some(Update::Transaction(tx)) = response.update {
                if tx.update_id == submitted.update_id {
                    return Ok(tx);
                }
            }
        }
        Err(anyhow!("update stream ended"))
    })
    .await
    .context("timed out waiting for the submitted update on the live stream")??;
    println!("live stream delivered: {}", describe(&seen));
    Ok(())
}
