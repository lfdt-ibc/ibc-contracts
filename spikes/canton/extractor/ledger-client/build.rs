//! Generates the Ledger API v2 client from the protos shipped in the Canton release tarball.
use std::{env, path::PathBuf};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let protobuf = PathBuf::from(env::var("CANTON_PROTOBUF").unwrap_or_else(|_| {
        "../canton-release/canton-open-source-3.8.1/protobuf".to_string()
    }));
    println!("cargo:rerun-if-env-changed=CANTON_PROTOBUF");
    let v2 = protobuf.join("ledger-api/com/daml/ledger/api/v2");
    tonic_build::configure().build_server(false).compile_protos(
        &[
            v2.join("state_service.proto"),
            v2.join("update_service.proto"),
            v2.join("command_service.proto"),
        ],
        &[
            protobuf.join("ledger-api"),
            protobuf.join("ledger-api-value"),
            protobuf.join("lib"),
        ],
    )?;
    Ok(())
}
