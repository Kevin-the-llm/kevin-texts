//! Safety numbers: a way for two people to check, outside the app, that the
//! relay gave each phone the other's real key.
//!
//! Each person gets 30 digits from their account and signing key. A safety
//! number is both people's digits, lower half first, so both phones show the
//! same 60 digits. If the relay swapped a key, the numbers differ.

use openmls_traits::crypto::OpenMlsCrypto;
use openmls_traits::types::HashType;
use serde::{Deserialize, Serialize};

use crate::MlsProblem;

/// Mixed into every hash, so these digits can never match another use of the key.
const LABEL: &[u8] = b"kevin-texts safety number v1";
const DIGITS_PER_GROUP: usize = 5;
const GROUPS_PER_PERSON: usize = 6;
const BYTES_PER_GROUP: usize = 5;

/// A signing key this phone accepts for an account.
#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct TrustedKey {
    pub account: String,
    pub key: Vec<u8>,
}

/// The 30 digits of one person: their account and signing key, hashed.
pub fn person_digits(
    crypto: &impl OpenMlsCrypto,
    account: &str,
    signature_key: &[u8],
) -> Result<String, MlsProblem> {
    let mut hashed = Vec::new();
    hashed.extend_from_slice(LABEL);
    // The length keeps "ab" + "c..." apart from "a" + "bc...".
    hashed.extend_from_slice(&(account.len() as u64).to_be_bytes());
    hashed.extend_from_slice(account.as_bytes());
    hashed.extend_from_slice(signature_key);
    let hash = crypto
        .hash(HashType::Sha2_256, &hashed)
        .map_err(MlsProblem::from_debug)?;
    let mut digits = String::with_capacity(GROUPS_PER_PERSON * DIGITS_PER_GROUP);
    for group_bytes in hash.chunks(BYTES_PER_GROUP).take(GROUPS_PER_PERSON) {
        let mut number: u64 = 0;
        for byte in group_bytes {
            number = number * 256 + u64::from(*byte);
        }
        digits.push_str(&format!("{:05}", number % 100_000));
    }
    Ok(digits)
}

/// Both people's digits as one number that reads the same on both phones.
pub fn safety_number(my_digits: &str, their_digits: &str) -> String {
    if my_digits <= their_digits {
        return format!("{my_digits}{their_digits}");
    }
    format!("{their_digits}{my_digits}")
}
