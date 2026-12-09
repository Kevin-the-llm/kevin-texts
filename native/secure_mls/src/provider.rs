//! The crypto and storage OpenMLS runs on, and how that storage is saved.
//!
//! Storage is kept in memory and handed to Kotlin as one blob after each
//! change. Kotlin seals that blob with the phone's Keystore key before it
//! touches the disk, the same way SecureBox does.

use std::collections::HashMap;

use openmls_libcrux_crypto::CryptoProvider;
use openmls_memory_storage::MemoryStorage;
use openmls_traits::OpenMlsProvider;
use serde::{Deserialize, Serialize};

use crate::MlsProblem;
use crate::safety::TrustedKey;

/// libcrux crypto (it has X-Wing) with in-memory storage we can save.
pub struct PhoneProvider {
    crypto: CryptoProvider,
    storage: MemoryStorage,
}

impl PhoneProvider {
    /// A provider with empty storage.
    pub fn new() -> Result<Self, MlsProblem> {
        let crypto = CryptoProvider::new().map_err(MlsProblem::from_debug)?;
        let storage = MemoryStorage::default();
        Ok(Self { crypto, storage })
    }

    /// Every stored key and value, for saving.
    pub fn stored_values(&self) -> Vec<StoredValue> {
        let values = self.storage.values.read().expect("storage lock poisoned");
        let mut stored = Vec::with_capacity(values.len());
        for (key, value) in values.iter() {
            stored.push(StoredValue {
                key: key.clone(),
                value: value.clone(),
            });
        }
        stored
    }

    /// Put saved keys and values back.
    pub fn restore_values(&self, stored: Vec<StoredValue>) {
        let mut restored = HashMap::with_capacity(stored.len());
        for entry in stored {
            restored.insert(entry.key, entry.value);
        }
        let mut values = self.storage.values.write().expect("storage lock poisoned");
        *values = restored;
    }
}

impl OpenMlsProvider for PhoneProvider {
    type CryptoProvider = CryptoProvider;
    type RandProvider = CryptoProvider;
    type StorageProvider = MemoryStorage;

    fn storage(&self) -> &Self::StorageProvider {
        &self.storage
    }

    fn crypto(&self) -> &Self::CryptoProvider {
        &self.crypto
    }

    fn rand(&self) -> &Self::RandProvider {
        &self.crypto
    }
}

/// One storage entry, as saved.
#[derive(Serialize, Deserialize)]
pub struct StoredValue {
    pub key: Vec<u8>,
    pub value: Vec<u8>,
}

/// Everything this phone needs to pick up where it left off.
#[derive(Serialize, Deserialize)]
pub struct SavedState {
    /// Bumped if this layout ever changes, so an old blob is refused, not misread.
    pub version: u32,
    pub account: String,
    pub signature_public_key: Vec<u8>,
    pub chats: Vec<Vec<u8>>,
    pub storage: Vec<StoredValue>,
    /// Missing in blobs saved before safety numbers: read as none.
    #[serde(default)]
    pub trusted_keys: Vec<TrustedKey>,
}

pub const SAVED_STATE_VERSION: u32 = 1;
