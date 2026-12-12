// SPDX-License-Identifier: Apache-2.0

//! Contains the command line interface for the application.

use clap::Parser;
use sp1_ics07_tendermint_prover::prover::SupportedZkAlgorithm;
use std::{convert::Infallible, str::FromStr};
use tendermint_light_client_verifier::types::TrustThreshold;

/// The command line interface for the operator.
#[derive(Clone, Parser)]
#[command(author, version, about, long_about = None)]
pub struct OperatorCli {
    /// The subcommand to run.
    #[command(subcommand)]
    pub command: Commands,
}

/// The subcommands for the operator.
#[derive(Clone, Parser)]
pub enum Commands {
    /// The subcommand to produce the fixtures for testing.
    Fixtures(fixtures::Cmd),
    /// Convert Solana misbehaviour from protobuf to Borsh format (stdin → stdout)
    SolanaMisbehaviourToBorsh,
    /// Benchmark the SP1 programs on fixtures read from files.
    Bench(bench::Cmd),
}

/// The trust options for client operations.
#[derive(Clone, Parser)]
pub struct TrustOptions {
    /// Trust level.
    #[clap(
        long,
        default_value = "1/3",
        value_parser = parse_trust_threshold,
        help = "Trust level as a fraction, e.g. '2/3'",
    )]
    pub trust_level: TrustThreshold,

    /// Trusting period. [default: 2/3 of unbonding period]
    #[clap(long)]
    pub trusting_period: Option<u32>,
}

/// The output path for files.
#[derive(Clone)]
pub enum OutputPath {
    /// Write the output to stdout.
    Stdout,
    /// Write the output to a file.
    File(String),
}

/// The cli interface for the fixtures.
pub mod fixtures {
    use super::Parser;

    /// The cli interface for the fixtures.
    #[derive(Clone, Parser)]
    #[command(about = "Generate fixtures for SP1ICS07Tendermint contract")]
    pub struct Cmd {
        /// The subcommand to run.
        #[command(subcommand)]
        pub command: Cmds,
    }

    /// The subcommands for the fixtures.
    #[derive(Clone, Parser)]
    pub enum Cmds {
        /// The subcommand to generate the update client fixtures.
        UpdateClient(UpdateClientCmd),
        /// The subcommand to generate the verify (non)membership fixtures.
        Membership(MembershipCmd),
        /// The subcommand to generate the update client and verify (non)membership fixtures.
        UpdateClientAndMembership(UpdateClientAndMembershipCmd),
        /// The subcommand to generate the misbehaviour fixtures.
        Misbehaviour(MisbehaviourCmd),
    }

    /// The arguments for the `UpdateClient` fixture executable.
    #[derive(Parser, Clone)]
    #[command(about = "Generate the update client fixture")]
    pub struct UpdateClientCmd {
        /// Trusted block.
        #[clap(long)]
        pub trusted_block: u64,

        /// Target block.
        #[clap(long, env)]
        pub target_block: u64,

        /// Fixture path. If not provided, the output will be written to stdout.
        #[clap(long, short = 'o', value_parser = super::parse_output_path, default_value = "-")]
        pub output_path: super::OutputPath,

        /// Trust options
        #[clap(flatten)]
        pub trust_options: super::TrustOptions,

        /// Sp1 configuration
        #[clap(flatten)]
        pub sp1: Sp1Args,

        /// The paths to the ELF files.
        #[clap(flatten)]
        pub elf_paths: super::SP1ELFPaths,
    }

    /// The arguments for the `Membership` fixture executable.
    #[derive(Parser, Clone)]
    #[command(about = "Generate the verify (non)membership fixture")]
    pub struct MembershipCmd {
        /// Generic membership arguments.
        #[clap(flatten)]
        pub membership: MembershipArgs,

        /// Sp1 configuration
        #[clap(flatten)]
        pub sp1: Sp1Args,

        /// The paths to the ELF files.
        #[clap(flatten)]
        pub elf_paths: super::SP1ELFPaths,
    }

    /// The arguments for generic membership proof generation.
    #[derive(Parser, Clone)]
    pub struct MembershipArgs {
        /// Trusted block.
        #[clap(long)]
        pub trusted_block: u64,

        /// Key paths to prove membership.
        #[clap(long, value_delimiter = ',')]
        pub key_paths: Vec<String>,

        /// Fixture path. If not provided, the output will be written to stdout.
        #[clap(long, short = 'o', value_parser = super::parse_output_path, default_value = "-")]
        pub output_path: super::OutputPath,

        /// Trust options
        #[clap(flatten)]
        pub trust_options: super::TrustOptions,

        /// Indicates that the key paths are base64 encoded.
        /// Module store keys seperated by backslash, '\', eg. 'aWJj\a2V5' for 'ibc/key'.
        #[clap(long)]
        pub base64: bool,
    }

    /// The arguments for the `UpdateClientAndMembership` fixture executable.
    #[derive(Parser, Clone)]
    #[command(about = "Generate the update client and membership fixture")]
    pub struct UpdateClientAndMembershipCmd {
        /// Target block.
        #[clap(long, env)]
        pub target_block: u64,

        /// Membership arguments.
        #[clap(flatten)]
        pub membership: MembershipArgs,

        /// Sp1 configuration
        #[clap(flatten)]
        pub sp1: Sp1Args,

        /// The paths to the ELF files.
        #[clap(flatten)]
        pub elf_paths: super::SP1ELFPaths,
    }

    /// The arguments for the `Misbehaviour` fixture executable.
    #[derive(Parser, Clone)]
    #[command(about = "Generate the misbehaviour fixture")]
    pub struct MisbehaviourCmd {
        /// Path to the misbehaviour json file.
        #[clap(long)]
        pub misbehaviour_json_path: String,

        /// Fixture path. If not provided, the output will be written to stdout.
        #[clap(long, short = 'o', value_parser = super::parse_output_path, default_value = "-")]
        pub output_path: super::OutputPath,

        /// Trust options
        #[clap(flatten)]
        pub trust_options: super::TrustOptions,

        /// Sp1 configuration
        #[clap(flatten)]
        pub sp1: Sp1Args,

        /// The paths to the ELF files.
        #[clap(flatten)]
        pub elf_paths: super::SP1ELFPaths,
    }

    /// The arguments for sp1 configuration.
    #[derive(Parser, Clone)]
    pub struct Sp1Args {
        /// The proof type
        /// Supported proof types: groth16, plonk.
        #[clap(long, short = 'p', value_parser = super::parse_proof_type, default_value = "plonk")]
        pub proof_type: super::SupportedZkAlgorithm,

        /// Running with a private cluster or not
        /// If true, the operator will use the private cluster configuration.
        #[clap(long, default_value = "false")]
        pub private_cluster: bool,
    }
}

/// The paths to the ELF files.
#[derive(Parser, Clone)]
pub struct SP1ELFPaths {
    /// Path to the update client ELF file.
    #[clap(
        long,
        default_value = "ibc-solidity/programs/sp1-programs/target/elf-compilation/riscv64im-succinct-zkvm-elf/release/sp1-ics07-tendermint-update-client"
    )]
    pub update_client_path: String,
    /// Path to the membership ELF file.
    #[clap(
        long,
        default_value = "ibc-solidity/programs/sp1-programs/target/elf-compilation/riscv64im-succinct-zkvm-elf/release/sp1-ics07-tendermint-membership"
    )]
    pub membership_path: String,
    /// Path to the update client and membership ELF file.
    #[clap(
        long,
        default_value = "ibc-solidity/programs/sp1-programs/target/elf-compilation/riscv64im-succinct-zkvm-elf/release/sp1-ics07-tendermint-uc-and-membership"
    )]
    pub uc_and_membership_path: String,
    /// Path to the misbehaviour ELF file.
    #[clap(
        long,
        default_value = "ibc-solidity/programs/sp1-programs/target/elf-compilation/riscv64im-succinct-zkvm-elf/release/sp1-ics07-tendermint-misbehaviour"
    )]
    pub misbehaviour_path: String,
}

#[allow(clippy::unnecessary_wraps)]
fn parse_output_path(path: &str) -> Result<OutputPath, Infallible> {
    if path == "-" {
        Ok(OutputPath::Stdout)
    } else {
        Ok(OutputPath::File(path.to_string()))
    }
}

fn parse_trust_threshold(input: &str) -> anyhow::Result<TrustThreshold> {
    let (num_part, denom_part) = input.split_once('/').ok_or_else(|| {
        anyhow::anyhow!("invalid trust threshold fraction: expected format 'numerator/denominator'")
    })?;
    let numerator = num_part
        .trim()
        .parse()
        .map_err(|_| anyhow::anyhow!("invalid numerator for the fraction"))?;
    let denominator = denom_part
        .trim()
        .parse()
        .map_err(|_| anyhow::anyhow!("invalid denominator for the fraction"))?;
    TrustThreshold::new(numerator, denominator)
        .map_err(|e| anyhow::anyhow!("invalid trust threshold: {e}"))
}

fn parse_proof_type(input: &str) -> anyhow::Result<SupportedZkAlgorithm> {
    Ok(SupportedZkAlgorithm::from_str(input)?)
}

/// The cli interface for `operator bench`.
pub mod bench {
    use super::Parser;
    use std::path::PathBuf;

    /// Benchmark the SP1 programs on fixture files: execute locally (cycles, prover gas,
    /// syscalls, signatures verified), then optionally send timed prove requests.
    #[derive(Clone, Parser)]
    #[command(about = "Benchmark the SP1 programs on fixtures read from files")]
    pub struct Cmd {
        /// The subcommand to run.
        #[command(subcommand)]
        pub command: Cmds,
    }

    /// The bench subcommands.
    #[derive(Clone, Parser)]
    pub enum Cmds {
        /// Generate benchmark fixtures (Ed25519 and ML-DSA-65 light blocks for a validator snapshot).
        Fixtures(FixturesCmd),
        /// Benchmark the update-client program.
        UpdateClient(BenchArgs),
        /// Benchmark the update-client-and-membership program.
        UcAndMembership(BenchArgs),
        /// Print what the prover network reports for a request (read-only).
        Lookup(LookupCmd),
    }

    /// Arguments of \`operator bench lookup\`.
    #[derive(Clone, Parser)]
    pub struct LookupCmd {
        /// The request ID (0x-prefixed hex).
        pub request_id: String,
        /// Look the request up on the private (reserved) cluster.
        #[clap(long, default_value = "false")]
        pub private_cluster: bool,
    }

    /// Which program a bench run uses.
    #[derive(Clone, Copy, Debug)]
    pub enum Program {
        /// update-client
        UpdateClient,
        /// uc-and-membership
        UcAndMembership,
    }

    /// Arguments of `operator bench fixtures`.
    #[derive(Clone, Parser)]
    pub struct FixturesCmd {
        /// `CometBFT` RPC `/validators` responses (all pages) of the voting-power snapshot.
        #[clap(long, required = true)]
        pub snapshot: Vec<PathBuf>,
        /// Membership proofs from `go-membership`.
        #[clap(long)]
        pub membership: PathBuf,
        /// Output directory.
        #[clap(long)]
        pub out_dir: PathBuf,
        /// Signature counts to generate fixtures for.
        #[clap(long, value_delimiter = ',', default_value = "15,60,174")]
        pub counts: Vec<usize>,
        /// Validators replaced between the trusted and target sets in partial-overlap fixtures.
        #[clap(long, default_value_t = 30)]
        pub rotated: usize,
        /// Instead of --counts: only same-set fixtures with exactly the k largest validators
        /// absent, named after the signature count the verifier replay gives.
        #[clap(long)]
        pub top_absent: Option<usize>,
    }

    /// Arguments of `operator bench update-client` / `uc-and-membership`.
    #[derive(Clone, Parser)]
    pub struct BenchArgs {
        /// A configuration to benchmark, `<ELF>=<FIXTURE>`; repeat to interleave several.
        #[clap(long, required = true)]
        pub run: Vec<String>,
        /// Membership proofs per request (uc-and-membership only).
        #[clap(long, default_value_t = 1)]
        pub packets: usize,
        /// Only execute locally; send no prove requests.
        #[clap(long)]
        pub execute_only: bool,
        /// Prove requests per configuration (sent round-robin over the --run configurations).
        #[clap(long, default_value_t = 10)]
        pub requests: usize,
        /// Seconds to pause after one request's proof (or failure) before sending the next.
        /// Requests are strictly sequential: never two on the cluster at once.
        #[clap(long, default_value_t = 10)]
        pub gap: u64,
        /// Seconds to wait for one proof before recording it as failed.
        #[clap(long, default_value_t = 3600)]
        pub proof_timeout: u64,
        /// Output directory.
        #[clap(long, default_value = "bench-results")]
        pub out_dir: PathBuf,
        /// Base name of the output files (`<name>.execute.csv`, `<name>.prove.csv`, ...).
        #[clap(long, default_value = "bench")]
        pub name: String,
        /// The proof type (groth16 or plonk).
        #[clap(long, short = 'p', value_parser = super::parse_proof_type, default_value = "groth16")]
        pub proof_type: super::SupportedZkAlgorithm,
        /// Prove on the private (reserved) cluster, as the fixtures commands do.
        #[clap(long, default_value = "false")]
        pub private_cluster: bool,
    }
}
