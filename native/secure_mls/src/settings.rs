//! A chat's name and Kevin switch, kept in the MLS group context.
//!
//! The group context is part of the encrypted, signed group state, so every
//! member sees the same settings, and a new member gets them in the welcome.

use openmls::prelude::*;
use serde::{Deserialize, Serialize};

use crate::{CIPHERSUITE, MlsProblem};

/// Our own group context extension, in the private-use range (0xF000 and up).
const SETTINGS_EXTENSION: u16 = 0xF0A1;

/// What the people in a chat chose for it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize, uniffi::Record)]
pub struct ChatSettings {
    /// The chat's own name, if someone gave it one.
    pub name: Option<String>,
    /// "Ask Kevin" works in this chat. Off unless someone turns it on.
    pub kevin_can_help: bool,
    /// A private chat: locked on the phone, and Kevin is off in it for good.
    #[serde(default)]
    pub private: bool,
}

/// What every phone's leaf says it supports: X-Wing and our settings extension.
pub fn capabilities() -> Capabilities {
    Capabilities::new(
        None,
        Some(&[CIPHERSUITE]),
        Some(&[ExtensionType::Unknown(SETTINGS_EXTENSION)]),
        None,
        None,
    )
}

/// The group context extensions that hold these settings. They also make
/// the settings extension required, so nobody can join who would drop them.
pub fn extensions(settings: &ChatSettings) -> Result<Extensions<GroupContext>, MlsProblem> {
    let encoded = serde_json::to_vec(settings).map_err(MlsProblem::from_debug)?;
    let settings_extension = Extension::Unknown(SETTINGS_EXTENSION, UnknownExtension(encoded));
    let required =
        RequiredCapabilitiesExtension::new(&[ExtensionType::Unknown(SETTINGS_EXTENSION)], &[], &[]);
    let required_extension = Extension::RequiredCapabilities(required);
    Extensions::from_vec(vec![required_extension, settings_extension])
        .map_err(MlsProblem::from_debug)
}

/// The settings in a chat's group context. Missing or unreadable means the
/// defaults, so Kevin stays off when in doubt.
pub fn read(extensions: &Extensions<GroupContext>) -> ChatSettings {
    let Some(extension) = extensions.unknown(SETTINGS_EXTENSION) else {
        return ChatSettings::default();
    };
    serde_json::from_slice(&extension.0).unwrap_or_default()
}
