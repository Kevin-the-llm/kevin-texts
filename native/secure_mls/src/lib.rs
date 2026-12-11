//! Kevin Texts' secure chat engine.
//!
//! Every secure chat is an MLS group (RFC 9420) on the X-Wing ciphersuite:
//! ML-KEM-768 + X25519 for key exchange, ChaCha20-Poly1305 for messages,
//! Ed25519 for signatures. This crate only seals and opens; the Kotlin side
//! talks to the home relay and saves [`SecureMls::save`]'s blob, sealed with
//! the phone's Keystore key.
//!
//! Each person is identified by their account (the Kevin login's account key),
//! written into their MLS credential. One phone per person.

mod provider;
mod safety;
mod settings;

use std::collections::HashSet;
use std::sync::{Arc, Mutex};

use openmls::prelude::tls_codec::{Deserialize as TlsDeserialize, Serialize as TlsSerialize};
use openmls::prelude::*;
use openmls_basic_credential::SignatureKeyPair;

use crate::provider::{PhoneProvider, SAVED_STATE_VERSION, SavedState};
use crate::safety::TrustedKey;
pub use crate::settings::ChatSettings;

uniffi::setup_scaffolding!();

/// The post-quantum ciphersuite every chat uses. Its code point is still
/// provisional in draft-ietf-mls-pq-ciphersuites; a change means a chat reset.
pub const CIPHERSUITE: Ciphersuite = Ciphersuite::MLS_256_XWING_CHACHA20POLY1305_SHA256_Ed25519;

/// How many past epochs a phone keeps keys for, so a message sent just
/// before a chat change still opens after it.
const PAST_EPOCHS_KEPT: usize = 5;

/// Why something could not be done. The text is for logs, not for people.
#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum MlsProblem {
    #[error("no such chat on this phone")]
    UnknownChat,
    #[error("this phone is no longer in that chat")]
    NotInChat,
    #[error("the saved state does not fit this version of the app")]
    WrongSavedState,
    #[error("{detail}")]
    Failed { detail: String },
}

impl MlsProblem {
    /// Wrap any library error, keeping its debug text for the log.
    fn from_debug(error: impl std::fmt::Debug) -> Self {
        MlsProblem::Failed {
            detail: format!("{error:?}"),
        }
    }
}

/// A change to a chat, ready for the relay. Send it, then call
/// [`SecureMls::change_accepted`] or [`SecureMls::change_refused`].
#[derive(uniffi::Record)]
pub struct ChatChange {
    pub chat_id: String,
    /// The epoch the change was made at; the relay accepts one change per epoch.
    pub epoch: u64,
    /// For the people already in the chat.
    pub commit: Vec<u8>,
    /// For the people the change adds, if any.
    pub welcome: Option<Vec<u8>>,
}

/// What a message from the relay turned out to be.
#[derive(uniffi::Enum)]
pub enum Opened {
    /// Someone wrote in a chat. `body` is the app's own JSON.
    Text {
        chat_id: String,
        sender: String,
        body: Vec<u8>,
    },
    /// This phone was added to a chat.
    Joined { chat_id: String },
    /// People, the name or the Kevin switch changed.
    Changed { chat_id: String },
    /// This phone was taken out of a chat.
    Removed { chat_id: String },
    /// A message this phone cannot use (its own echo, or for a chat it left).
    Ignored,
}

/// A chat as the screens show it.
#[derive(uniffi::Record)]
pub struct ChatInfo {
    pub chat_id: String,
    pub epoch: u64,
    /// Everyone in the chat, this phone's account included.
    pub members: Vec<String>,
    /// Members whose key here is not one this phone trusts for them: a new
    /// phone, or a relay that swapped the key. The person should compare
    /// safety numbers before trusting it.
    pub changed_keys: Vec<String>,
    pub settings: ChatSettings,
}

/// The parts that change together, behind one lock.
struct Engine {
    account: String,
    provider: PhoneProvider,
    signer: SignatureKeyPair,
    credential: CredentialWithKey,
    chats: Vec<GroupId>,
    /// The keys this phone accepts for each account: the first one it saw,
    /// and any the person trusted after comparing safety numbers.
    trusted_keys: Vec<TrustedKey>,
}

/// This phone's secure chat: its identity and every chat it is in.
#[derive(uniffi::Object)]
pub struct SecureMls {
    engine: Mutex<Engine>,
}

#[uniffi::export]
impl SecureMls {
    /// Start fresh for `account`, or pick up `saved` from [`SecureMls::save`].
    #[uniffi::constructor]
    pub fn open(account: String, saved: Option<Vec<u8>>) -> Result<Arc<Self>, MlsProblem> {
        let engine = match saved {
            Some(saved_bytes) => Engine::restore(&account, &saved_bytes)?,
            None => Engine::fresh(account)?,
        };
        Ok(Arc::new(Self {
            engine: Mutex::new(engine),
        }))
    }

    /// Everything needed to open this engine again. Seal it before writing it anywhere.
    pub fn save(&self) -> Result<Vec<u8>, MlsProblem> {
        self.engine().save()
    }

    /// The account this phone is.
    pub fn account(&self) -> String {
        self.engine().account.clone()
    }

    /// Fresh one-time key packages to upload, so others can add this phone to chats.
    pub fn new_key_packages(&self, count: u32) -> Result<Vec<Vec<u8>>, MlsProblem> {
        self.engine().new_key_packages(count)
    }

    /// Start a chat with the people whose key packages these are.
    pub fn start_chat(
        &self,
        key_packages: Vec<Vec<u8>>,
        settings: ChatSettings,
    ) -> Result<ChatChange, MlsProblem> {
        self.engine().start_chat(key_packages, settings)
    }

    /// Add people to a chat.
    pub fn add_people(
        &self,
        chat_id: String,
        key_packages: Vec<Vec<u8>>,
    ) -> Result<ChatChange, MlsProblem> {
        self.engine().add_people(&chat_id, key_packages)
    }

    /// Take people out of a chat.
    pub fn remove_people(
        &self,
        chat_id: String,
        accounts: Vec<String>,
    ) -> Result<ChatChange, MlsProblem> {
        self.engine().remove_people(&chat_id, accounts)
    }

    /// Rename a chat or flip its Kevin switch, for everyone in it.
    pub fn change_settings(
        &self,
        chat_id: String,
        settings: ChatSettings,
    ) -> Result<ChatChange, MlsProblem> {
        self.engine().change_settings(&chat_id, settings)
    }

    /// The relay took the change: apply it here too.
    pub fn change_accepted(&self, chat_id: String) -> Result<(), MlsProblem> {
        self.engine().change_accepted(&chat_id)
    }

    /// The relay refused the change (someone else changed the chat first): forget it.
    pub fn change_refused(&self, chat_id: String) -> Result<(), MlsProblem> {
        self.engine().change_refused(&chat_id)
    }

    /// Seal the app's JSON for a chat.
    pub fn seal(&self, chat_id: String, body: Vec<u8>) -> Result<Vec<u8>, MlsProblem> {
        self.engine().seal(&chat_id, &body)
    }

    /// Open one message from the relay.
    pub fn open_message(&self, message: Vec<u8>) -> Result<Opened, MlsProblem> {
        self.engine().open_message(&message)
    }

    /// The chats this phone is in.
    pub fn chat_ids(&self) -> Vec<String> {
        let engine = self.engine();
        let mut chat_ids = Vec::with_capacity(engine.chats.len());
        for group_id in &engine.chats {
            chat_ids.push(chat_id_text(group_id));
        }
        chat_ids
    }

    /// Who is in a chat, and its settings.
    pub fn chat(&self, chat_id: String) -> Result<ChatInfo, MlsProblem> {
        self.engine().chat(&chat_id)
    }

    /// The account a key package from the relay is for. The caller compares
    /// it with the person it asked for, so the relay cannot hand over
    /// someone else's key package.
    pub fn key_package_account(&self, key_package: Vec<u8>) -> Result<String, MlsProblem> {
        let engine = self.engine();
        let mut packages = read_key_packages(&engine.provider, vec![key_package])?;
        let Some(package) = packages.pop() else {
            return Err(MlsProblem::Failed {
                detail: "no key package".to_owned(),
            });
        };
        Ok(account_of(package.leaf_node().credential()))
    }

    /// The 60 digits this phone and `account`'s phone both show for this
    /// chat when each has the other's real key.
    pub fn safety_number(&self, chat_id: String, account: String) -> Result<String, MlsProblem> {
        self.engine().safety_number(&chat_id, &account)
    }

    /// Accept the key `account` has in this chat, after the person compared
    /// `compared_number` with the other phone. Refused when the key in the
    /// chat no longer gives that number. Save afterwards.
    pub fn trust_key(
        &self,
        chat_id: String,
        account: String,
        compared_number: String,
    ) -> Result<(), MlsProblem> {
        self.engine()
            .trust_key(&chat_id, &account, &compared_number)
    }

    /// Drop a chat this phone joined, such as one whose welcome did not
    /// come from one of its members.
    pub fn forget_chat(&self, chat_id: String) -> Result<(), MlsProblem> {
        let mut engine = self.engine();
        let group = engine.load_chat(&chat_id)?;
        let group_id = group.group_id().clone();
        engine.forget_chat(&group_id);
        Ok(())
    }
}

impl SecureMls {
    /// The engine, locked. A panic elsewhere must not leave chats unusable, so poisoning is ignored.
    fn engine(&self) -> std::sync::MutexGuard<'_, Engine> {
        match self.engine.lock() {
            Ok(guard) => guard,
            Err(poisoned) => poisoned.into_inner(),
        }
    }
}

impl Engine {
    /// A new identity for `account`.
    fn fresh(account: String) -> Result<Self, MlsProblem> {
        let provider = PhoneProvider::new()?;
        let signer = SignatureKeyPair::new(CIPHERSUITE.signature_algorithm())
            .map_err(MlsProblem::from_debug)?;
        signer
            .store(provider.storage())
            .map_err(MlsProblem::from_debug)?;
        let credential = credential_for(&account, &signer);
        Ok(Self {
            account,
            provider,
            signer,
            credential,
            chats: Vec::new(),
            trusted_keys: Vec::new(),
        })
    }

    /// The identity and chats from a saved blob. Refuses a blob of another account.
    fn restore(account: &str, saved_bytes: &[u8]) -> Result<Self, MlsProblem> {
        let saved: SavedState =
            serde_json::from_slice(saved_bytes).map_err(|_| MlsProblem::WrongSavedState)?;
        if saved.version != SAVED_STATE_VERSION || saved.account != account {
            return Err(MlsProblem::WrongSavedState);
        }
        let provider = PhoneProvider::new()?;
        provider.restore_values(saved.storage);
        let signer = SignatureKeyPair::read(
            provider.storage(),
            &saved.signature_public_key,
            CIPHERSUITE.signature_algorithm(),
        )
        .ok_or(MlsProblem::WrongSavedState)?;
        let credential = credential_for(account, &signer);
        let mut chats = Vec::with_capacity(saved.chats.len());
        for group_id_bytes in saved.chats {
            chats.push(GroupId::from_slice(&group_id_bytes));
        }
        let mut engine = Self {
            account: account.to_owned(),
            provider,
            signer,
            credential,
            chats,
            trusted_keys: saved.trusted_keys,
        };
        engine.learn_keys_of_every_chat();
        Ok(engine)
    }

    /// The blob [`Engine::restore`] reads.
    fn save(&self) -> Result<Vec<u8>, MlsProblem> {
        let mut chats = Vec::with_capacity(self.chats.len());
        for group_id in &self.chats {
            chats.push(group_id.as_slice().to_vec());
        }
        let saved = SavedState {
            version: SAVED_STATE_VERSION,
            account: self.account.clone(),
            signature_public_key: self.signer.to_public_vec(),
            chats,
            storage: self.provider.stored_values(),
            trusted_keys: self.trusted_keys.clone(),
        };
        serde_json::to_vec(&saved).map_err(MlsProblem::from_debug)
    }

    fn new_key_packages(&self, count: u32) -> Result<Vec<Vec<u8>>, MlsProblem> {
        let mut packages = Vec::with_capacity(count as usize);
        for _ in 0..count {
            let bundle = KeyPackage::builder()
                .leaf_node_capabilities(settings::capabilities())
                .build(
                    CIPHERSUITE,
                    &self.provider,
                    &self.signer,
                    self.credential.clone(),
                )
                .map_err(MlsProblem::from_debug)?;
            let message = MlsMessageOut::from(bundle.key_package().clone());
            packages.push(
                message
                    .tls_serialize_detached()
                    .map_err(MlsProblem::from_debug)?,
            );
        }
        Ok(packages)
    }

    fn start_chat(
        &mut self,
        key_packages: Vec<Vec<u8>>,
        chat_settings: ChatSettings,
    ) -> Result<ChatChange, MlsProblem> {
        // Read the key packages first: a bad one must not leave an empty chat behind.
        let packages = read_key_packages(&self.provider, key_packages)?;
        let config = MlsGroupCreateConfig::builder()
            .ciphersuite(CIPHERSUITE)
            .capabilities(settings::capabilities())
            .with_group_context_extensions(settings::extensions(&chat_settings)?)
            .use_ratchet_tree_extension(true)
            .max_past_epochs(PAST_EPOCHS_KEPT)
            .build();
        let mut group = MlsGroup::new(
            &self.provider,
            &self.signer,
            &config,
            self.credential.clone(),
        )
        .map_err(MlsProblem::from_debug)?;
        let added = group.add_members(&self.provider, &self.signer, &packages);
        let (commit, welcome, _group_info) = match added {
            Ok(result) => result,
            Err(problem) => {
                let _ = group.delete(self.provider.storage());
                return Err(MlsProblem::from_debug(problem));
            }
        };
        self.chats.push(group.group_id().clone());
        chat_change(&group, &commit, Some(&welcome))
    }

    fn add_people(
        &mut self,
        chat_id: &str,
        key_packages: Vec<Vec<u8>>,
    ) -> Result<ChatChange, MlsProblem> {
        let mut group = self.load_chat(chat_id)?;
        let packages = read_key_packages(&self.provider, key_packages)?;
        let (commit, welcome, _group_info) = group
            .add_members(&self.provider, &self.signer, &packages)
            .map_err(MlsProblem::from_debug)?;
        chat_change(&group, &commit, Some(&welcome))
    }

    fn remove_people(
        &mut self,
        chat_id: &str,
        accounts: Vec<String>,
    ) -> Result<ChatChange, MlsProblem> {
        let mut group = self.load_chat(chat_id)?;
        let leaving: HashSet<String> = accounts.into_iter().collect();
        let mut leaf_indexes = Vec::new();
        for member in group.members() {
            if leaving.contains(&account_of(&member.credential)) {
                leaf_indexes.push(member.index);
            }
        }
        let (commit, _welcome, _group_info) = group
            .remove_members(&self.provider, &self.signer, &leaf_indexes)
            .map_err(MlsProblem::from_debug)?;
        chat_change(&group, &commit, None)
    }

    fn change_settings(
        &mut self,
        chat_id: &str,
        chat_settings: ChatSettings,
    ) -> Result<ChatChange, MlsProblem> {
        let mut group = self.load_chat(chat_id)?;
        let extensions = settings::extensions(&chat_settings)?;
        let (commit, _welcome, _group_info) = group
            .update_group_context_extensions(&self.provider, extensions, &self.signer)
            .map_err(MlsProblem::from_debug)?;
        chat_change(&group, &commit, None)
    }

    fn change_accepted(&mut self, chat_id: &str) -> Result<(), MlsProblem> {
        let mut group = self.load_chat(chat_id)?;
        group
            .merge_pending_commit(&self.provider)
            .map_err(MlsProblem::from_debug)?;
        if !group.is_active() {
            self.forget_chat(group.group_id());
            return Ok(());
        }
        self.learn_keys(&group);
        Ok(())
    }

    fn change_refused(&mut self, chat_id: &str) -> Result<(), MlsProblem> {
        let mut group = self.load_chat(chat_id)?;
        group
            .clear_pending_commit(self.provider.storage())
            .map_err(MlsProblem::from_debug)?;
        let never_started = group.epoch().as_u64() == 0;
        if never_started {
            // A brand-new chat the relay refused was never seen by anyone.
            self.forget_chat(group.group_id());
        }
        Ok(())
    }

    fn seal(&mut self, chat_id: &str, body: &[u8]) -> Result<Vec<u8>, MlsProblem> {
        let mut group = self.load_chat(chat_id)?;
        let message = group
            .create_message(&self.provider, &self.signer, body)
            .map_err(MlsProblem::from_debug)?;
        message
            .tls_serialize_detached()
            .map_err(MlsProblem::from_debug)
    }

    fn open_message(&mut self, message_bytes: &[u8]) -> Result<Opened, MlsProblem> {
        let message =
            MlsMessageIn::tls_deserialize_exact(message_bytes).map_err(MlsProblem::from_debug)?;
        match message.extract() {
            MlsMessageBodyIn::Welcome(welcome) => self.join(welcome),
            MlsMessageBodyIn::PrivateMessage(private_message) => {
                self.open_in_chat(private_message.into())
            }
            MlsMessageBodyIn::PublicMessage(public_message) => {
                self.open_in_chat(public_message.into())
            }
            _ => Ok(Opened::Ignored),
        }
    }

    /// Join the chat a welcome is for.
    fn join(&mut self, welcome: Welcome) -> Result<Opened, MlsProblem> {
        let config = MlsGroupJoinConfig::builder()
            .max_past_epochs(PAST_EPOCHS_KEPT)
            .build();
        let staged = StagedWelcome::new_from_welcome(&self.provider, &config, welcome, None)
            .map_err(MlsProblem::from_debug)?;
        let group = staged
            .into_group(&self.provider)
            .map_err(MlsProblem::from_debug)?;
        let group_id = group.group_id().clone();
        if !self.chats.contains(&group_id) {
            self.chats.push(group_id.clone());
        }
        self.learn_keys(&group);
        Ok(Opened::Joined {
            chat_id: chat_id_text(&group_id),
        })
    }

    /// Open a message in a chat this phone is in.
    fn open_in_chat(&mut self, protocol_message: ProtocolMessage) -> Result<Opened, MlsProblem> {
        let group_id = protocol_message.group_id().clone();
        if !self.chats.contains(&group_id) {
            return Ok(Opened::Ignored);
        }
        let chat_id = chat_id_text(&group_id);
        let mut group = self.load_chat(&chat_id)?;
        let processed = group
            .process_message(&self.provider, protocol_message)
            .map_err(MlsProblem::from_debug)?;
        let sender = account_of(processed.credential());
        match processed.into_content() {
            ProcessedMessageContent::ApplicationMessage(application_message) => {
                let body = application_message.into_bytes();
                Ok(Opened::Text {
                    chat_id,
                    sender,
                    body,
                })
            }
            ProcessedMessageContent::StagedCommitMessage(staged_commit) => {
                // "Private" is for good. The app never turns it off, so a
                // change that does comes from a changed app: not applied.
                let was_private = settings::read(group.extensions()).private;
                let stays_private =
                    settings::read(staged_commit.group_context().extensions()).private;
                if was_private && !stays_private {
                    return Err(MlsProblem::Failed {
                        detail: "a private chat cannot be made open".to_owned(),
                    });
                }
                group
                    .merge_staged_commit(&self.provider, *staged_commit)
                    .map_err(MlsProblem::from_debug)?;
                if group.is_active() {
                    self.learn_keys(&group);
                    return Ok(Opened::Changed { chat_id });
                }
                self.forget_chat(&group_id);
                Ok(Opened::Removed { chat_id })
            }
            _ => Ok(Opened::Ignored),
        }
    }

    fn chat(&self, chat_id: &str) -> Result<ChatInfo, MlsProblem> {
        let group = self.load_chat(chat_id)?;
        let mut members = Vec::new();
        let mut changed_keys = Vec::new();
        for member in group.members() {
            let account = account_of(&member.credential);
            let is_me = member.signature_key == self.signer.public();
            let is_trusted = self.trusts(&account, &member.signature_key);
            if !is_me && !is_trusted && !changed_keys.contains(&account) {
                changed_keys.push(account.clone());
            }
            members.push(account);
        }
        Ok(ChatInfo {
            chat_id: chat_id.to_owned(),
            epoch: group.epoch().as_u64(),
            members,
            changed_keys,
            settings: settings::read(group.extensions()),
        })
    }

    /// True when this phone accepts `signature_key` for `account`.
    fn trusts(&self, account: &str, signature_key: &[u8]) -> bool {
        for trusted in &self.trusted_keys {
            if trusted.account == account && trusted.key == signature_key {
                return true;
            }
        }
        false
    }

    /// True when this phone has seen any key for `account`.
    fn knows(&self, account: &str) -> bool {
        for trusted in &self.trusted_keys {
            if trusted.account == account {
                return true;
            }
        }
        false
    }

    /// Trust the key of each member this phone meets for the first time.
    /// A different key for someone it already knows is left for the person,
    /// and so is a new account that is in the chat with two different keys.
    fn learn_keys(&mut self, group: &MlsGroup) {
        for member in group.members() {
            let account = account_of(&member.credential);
            if account.is_empty() || self.knows(&account) {
                continue;
            }
            if keys_of_account(group, &account).len() > 1 {
                continue;
            }
            self.trusted_keys.push(TrustedKey {
                account,
                key: member.signature_key,
            });
        }
    }

    /// For a phone saved before safety numbers: the people already in its
    /// chats are the ones it has trusted so far.
    fn learn_keys_of_every_chat(&mut self) {
        for group_id in self.chats.clone() {
            if let Ok(group) = self.load_chat(&chat_id_text(&group_id)) {
                self.learn_keys(&group);
            }
        }
    }

    /// The signing key `account` has in this chat. Refused when the account
    /// is there with two different keys: one number cannot vouch for both.
    fn key_in_chat(&self, chat_id: &str, account: &str) -> Result<Vec<u8>, MlsProblem> {
        let group = self.load_chat(chat_id)?;
        let mut keys = keys_of_account(&group, account);
        if keys.len() > 1 {
            return Err(MlsProblem::Failed {
                detail: "that person is in this chat with two different keys".to_owned(),
            });
        }
        let Some(key) = keys.pop() else {
            return Err(MlsProblem::Failed {
                detail: "that person is not in this chat".to_owned(),
            });
        };
        Ok(key)
    }

    fn safety_number(&self, chat_id: &str, account: &str) -> Result<String, MlsProblem> {
        let their_key = self.key_in_chat(chat_id, account)?;
        let crypto = self.provider.crypto();
        let my_digits = safety::person_digits(crypto, &self.account, self.signer.public())?;
        let their_digits = safety::person_digits(crypto, account, &their_key)?;
        Ok(safety::safety_number(&my_digits, &their_digits))
    }

    /// Trust only the key the person compared: the key now in the chat must
    /// still give `compared_number`, and it replaces the account's older keys.
    fn trust_key(
        &mut self,
        chat_id: &str,
        account: &str,
        compared_number: &str,
    ) -> Result<(), MlsProblem> {
        let key = self.key_in_chat(chat_id, account)?;
        if self.safety_number(chat_id, account)? != compared_number {
            return Err(MlsProblem::Failed {
                detail: "the key changed after the numbers were compared".to_owned(),
            });
        }
        self.trusted_keys
            .retain(|trusted| trusted.account != account);
        self.trusted_keys.push(TrustedKey {
            account: account.to_owned(),
            key,
        });
        Ok(())
    }

    /// A chat this phone is in, from storage.
    fn load_chat(&self, chat_id: &str) -> Result<MlsGroup, MlsProblem> {
        let group_id = group_id_from_text(chat_id)?;
        if !self.chats.contains(&group_id) {
            return Err(MlsProblem::UnknownChat);
        }
        let group = MlsGroup::load(self.provider.storage(), &group_id)
            .map_err(MlsProblem::from_debug)?
            .ok_or(MlsProblem::UnknownChat)?;
        Ok(group)
    }

    /// Drop a chat this phone is no longer in.
    fn forget_chat(&mut self, group_id: &GroupId) {
        self.chats.retain(|known| known != group_id);
        if let Ok(Some(mut group)) = MlsGroup::load(self.provider.storage(), group_id) {
            let _ = group.delete(self.provider.storage());
        }
    }
}

/// The credential that says "this is `account`", tied to the signing key.
fn credential_for(account: &str, signer: &SignatureKeyPair) -> CredentialWithKey {
    let credential = BasicCredential::new(account.as_bytes().to_vec());
    CredentialWithKey {
        credential: credential.into(),
        signature_key: signer.public().into(),
    }
}

/// Each different signing key `account` has among a chat's members.
fn keys_of_account(group: &MlsGroup, account: &str) -> Vec<Vec<u8>> {
    let mut keys: Vec<Vec<u8>> = Vec::new();
    for member in group.members() {
        if account_of(&member.credential) != account {
            continue;
        }
        if !keys.contains(&member.signature_key) {
            keys.push(member.signature_key);
        }
    }
    keys
}

/// The account a credential names. Not UTF-8 gives an empty name, never a guess.
fn account_of(credential: &Credential) -> String {
    match BasicCredential::try_from(credential.clone()) {
        Ok(basic) => String::from_utf8(basic.identity().to_vec()).unwrap_or_default(),
        Err(_) => String::new(),
    }
}

/// Key packages from the relay, checked (signature, ciphersuite, lifetime).
fn read_key_packages(
    provider: &PhoneProvider,
    key_packages: Vec<Vec<u8>>,
) -> Result<Vec<KeyPackage>, MlsProblem> {
    let mut checked = Vec::with_capacity(key_packages.len());
    for package_bytes in key_packages {
        let message = MlsMessageIn::tls_deserialize_exact(package_bytes.as_slice())
            .map_err(MlsProblem::from_debug)?;
        let MlsMessageBodyIn::KeyPackage(package_in) = message.extract() else {
            return Err(MlsProblem::Failed {
                detail: "not a key package".to_owned(),
            });
        };
        let package = package_in
            .validate(provider.crypto(), ProtocolVersion::Mls10)
            .map_err(MlsProblem::from_debug)?;
        if package.ciphersuite() != CIPHERSUITE {
            return Err(MlsProblem::Failed {
                detail: "key package is not X-Wing".to_owned(),
            });
        }
        checked.push(package);
    }
    Ok(checked)
}

/// A staged change as the relay wants it. The epoch is the one before the change.
fn chat_change(
    group: &MlsGroup,
    commit: &MlsMessageOut,
    welcome: Option<&MlsMessageOut>,
) -> Result<ChatChange, MlsProblem> {
    let mut welcome_bytes = None;
    if let Some(welcome_message) = welcome {
        welcome_bytes = Some(
            welcome_message
                .tls_serialize_detached()
                .map_err(MlsProblem::from_debug)?,
        );
    }
    Ok(ChatChange {
        chat_id: chat_id_text(group.group_id()),
        epoch: group.epoch().as_u64(),
        commit: commit
            .tls_serialize_detached()
            .map_err(MlsProblem::from_debug)?,
        welcome: welcome_bytes,
    })
}

/// A group id as text for Kotlin and the relay: lowercase hex.
fn chat_id_text(group_id: &GroupId) -> String {
    let mut text = String::with_capacity(group_id.as_slice().len() * 2);
    for byte in group_id.as_slice() {
        text.push_str(&format!("{byte:02x}"));
    }
    text
}

/// The group id a chat id names.
fn group_id_from_text(chat_id: &str) -> Result<GroupId, MlsProblem> {
    if chat_id.is_empty() || !chat_id.len().is_multiple_of(2) {
        return Err(MlsProblem::UnknownChat);
    }
    let mut bytes = Vec::with_capacity(chat_id.len() / 2);
    for start in (0..chat_id.len()).step_by(2) {
        let pair = chat_id
            .get(start..start + 2)
            .ok_or(MlsProblem::UnknownChat)?;
        let byte = u8::from_str_radix(pair, 16).map_err(|_| MlsProblem::UnknownChat)?;
        bytes.push(byte);
    }
    Ok(GroupId::from_slice(&bytes))
}
