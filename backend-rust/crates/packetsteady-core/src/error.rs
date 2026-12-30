use thiserror::Error;

/// Domain-level errors returned by `packetsteady-core`.
#[derive(Debug, Error)]
pub enum CoreError {
    #[error("Invalid test configuration: {0}")]
    InvalidConfig(String),

    #[error("Could not resolve host '{host}': {reason}")]
    DnsResolution { host: String, reason: String },

    #[error("Test run '{0}' not found")]
    NotFound(String),

    #[error("Test run '{0}' is not currently running")]
    NotRunning(String),

    #[error("Storage error: {0}")]
    Storage(String),

    #[error("Probe error: {0}")]
    Probe(String),
}
