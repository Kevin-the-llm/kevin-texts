//! Whole chats between stand-in phones, with the relay played by hand.

use std::sync::Arc;

use openmls::prelude::tls_codec::Deserialize;
use openmls::prelude::{MlsMessageBodyIn, MlsMessageIn, ProtocolVersion};
use secure_mls::{CIPHERSUITE, ChatChange, ChatSettings, MlsProblem, Opened, SecureMls};

/// A phone for `account` with a few key packages ready.
fn phone(account: &str) -> (Arc<SecureMls>, Vec<Vec<u8>>) {
    let phone = SecureMls::open(account.to_owned(), None).expect("new phone");
    let key_packages = phone.new_key_packages(3).expect("key packages");
    (phone, key_packages)
}

/// Alex starts a chat with Sam; Sam joins from the welcome.
fn chat_of_alex_and_sam() -> (Arc<SecureMls>, Arc<SecureMls>, String) {
    let (alex, _) = phone("alex");
    let (sam, sam_packages) = phone("sam");
    let change = alex
        .start_chat(vec![sam_packages[0].clone()], ChatSettings::default())
        .expect("start chat");
    alex.change_accepted(change.chat_id.clone()).expect("merge");
    let joined = sam
        .open_message(change.welcome.clone().expect("welcome"))
        .expect("join");
    assert!(matches!(joined, Opened::Joined { ref chat_id } if *chat_id == change.chat_id));
    (alex, sam, change.chat_id)
}

/// The text of an opened message, or a panic naming what it was instead.
fn text_of(opened: Opened) -> (String, Vec<u8>) {
    match opened {
        Opened::Text { sender, body, .. } => (sender, body),
        _ => panic!("expected a text"),
    }
}

/// Apply a change on the sender's phone and on every other member's.
fn deliver_change(sender: &SecureMls, change: &ChatChange, others: &[&SecureMls]) {
    sender
        .change_accepted(change.chat_id.clone())
        .expect("merge own change");
    for other in others {
        other
            .open_message(change.commit.clone())
            .expect("open change");
    }
}

#[test]
fn both_phones_agree_on_the_epoch_and_the_people() {
    let (alex, sam, chat_id) = chat_of_alex_and_sam();
    let on_alex = alex.chat(chat_id.clone()).unwrap();
    let on_sam = sam.chat(chat_id).unwrap();
    assert_eq!(on_alex.epoch, 1);
    assert_eq!(on_sam.epoch, 1);
    assert_eq!(on_sam.members, vec!["alex".to_owned(), "sam".to_owned()]);
}

#[test]
fn a_sealed_message_opens_on_the_other_phone_with_its_sender() {
    let (alex, sam, chat_id) = chat_of_alex_and_sam();
    let sealed = alex.seal(chat_id, b"{\"text\":\"hi\"}".to_vec()).unwrap();
    let (sender, body) = text_of(sam.open_message(sealed).unwrap());
    assert_eq!(sender, "alex");
    assert_eq!(body, b"{\"text\":\"hi\"}");
}

#[test]
fn the_sealed_bytes_do_not_hold_the_text() {
    let (alex, _sam, chat_id) = chat_of_alex_and_sam();
    let sealed = alex.seal(chat_id, b"a secret plan".to_vec()).unwrap();
    let found = sealed.windows(6).any(|window| window == b"secret");
    assert!(!found);
}

#[test]
fn kevin_is_off_until_someone_turns_it_on() {
    let (alex, sam, chat_id) = chat_of_alex_and_sam();
    assert!(!sam.chat(chat_id.clone()).unwrap().settings.kevin_can_help);
    let settings = ChatSettings {
        name: Some("Trip".to_owned()),
        kevin_can_help: true,
        private: false,
    };
    let change = sam
        .change_settings(chat_id.clone(), settings.clone())
        .unwrap();
    deliver_change(&sam, &change, &[&alex]);
    assert_eq!(alex.chat(chat_id.clone()).unwrap().settings, settings);
    assert_eq!(sam.chat(chat_id).unwrap().settings, settings);
}

#[test]
fn an_added_person_gets_the_settings_and_can_read_new_messages() {
    let (alex, sam, chat_id) = chat_of_alex_and_sam();
    let settings = ChatSettings {
        name: None,
        kevin_can_help: true,
        private: false,
    };
    let change = alex
        .change_settings(chat_id.clone(), settings.clone())
        .unwrap();
    deliver_change(&alex, &change, &[&sam]);

    let (kid, kid_packages) = phone("kid");
    let change = alex
        .add_people(chat_id.clone(), vec![kid_packages[0].clone()])
        .unwrap();
    deliver_change(&alex, &change, &[&sam]);
    kid.open_message(change.welcome.unwrap()).unwrap();

    assert_eq!(kid.chat(chat_id.clone()).unwrap().settings, settings);
    let sealed = sam.seal(chat_id, b"welcome kid".to_vec()).unwrap();
    let (sender, body) = text_of(kid.open_message(sealed).unwrap());
    assert_eq!(sender, "sam");
    assert_eq!(body, b"welcome kid");
}

#[test]
fn a_removed_person_is_told_and_cannot_read_what_follows() {
    let (alex, sam, chat_id) = chat_of_alex_and_sam();
    let change = alex
        .remove_people(chat_id.clone(), vec!["sam".to_owned()])
        .unwrap();
    alex.change_accepted(chat_id.clone()).unwrap();
    let opened = sam.open_message(change.commit).unwrap();
    assert!(matches!(opened, Opened::Removed { .. }));
    assert!(sam.chat_ids().is_empty());

    let sealed = alex.seal(chat_id, b"after".to_vec()).unwrap();
    assert!(matches!(sam.open_message(sealed).unwrap(), Opened::Ignored));
}

#[test]
fn a_refused_change_is_forgotten_and_the_chat_goes_on() {
    let (alex, sam, chat_id) = chat_of_alex_and_sam();
    let settings = ChatSettings {
        name: Some("Alex's".to_owned()),
        kevin_can_help: false,
        private: false,
    };
    let refused = alex.change_settings(chat_id.clone(), settings).unwrap();
    alex.change_refused(chat_id.clone()).unwrap();
    assert_eq!(alex.chat(chat_id.clone()).unwrap().epoch, refused.epoch);

    let winning = sam
        .change_settings(
            chat_id.clone(),
            ChatSettings {
                name: Some("Sam's".to_owned()),
                kevin_can_help: false,
                private: false,
            },
        )
        .unwrap();
    deliver_change(&sam, &winning, &[&alex]);
    assert_eq!(
        alex.chat(chat_id).unwrap().settings.name.as_deref(),
        Some("Sam's")
    );
}

#[test]
fn a_saved_phone_picks_up_where_it_left_off() {
    let (alex, sam, chat_id) = chat_of_alex_and_sam();
    let saved = sam.save().unwrap();
    let sam_again = SecureMls::open("sam".to_owned(), Some(saved)).unwrap();
    assert_eq!(sam_again.chat_ids(), vec![chat_id.clone()]);
    let sealed = alex.seal(chat_id, b"still there?".to_vec()).unwrap();
    let (_, body) = text_of(sam_again.open_message(sealed).unwrap());
    assert_eq!(body, b"still there?");
}

#[test]
fn a_saved_state_does_not_open_for_another_account() {
    let (_alex, sam, _chat_id) = chat_of_alex_and_sam();
    let saved = sam.save().unwrap();
    let wrong = SecureMls::open("alex".to_owned(), Some(saved));
    assert!(matches!(wrong, Err(MlsProblem::WrongSavedState)));
}

#[test]
fn a_message_from_just_before_a_change_still_opens() {
    let (alex, sam, chat_id) = chat_of_alex_and_sam();
    let early = alex.seal(chat_id.clone(), b"sent before".to_vec()).unwrap();
    let change = sam
        .change_settings(
            chat_id,
            ChatSettings {
                name: None,
                kevin_can_help: true,
                private: false,
            },
        )
        .unwrap();
    deliver_change(&sam, &change, &[]);
    let (_, body) = text_of(sam.open_message(early).unwrap());
    assert_eq!(body, b"sent before");
}

#[test]
fn a_key_package_works_only_once() {
    let (alex, _) = phone("alex");
    let (sam, sam_packages) = phone("sam");
    let first = alex
        .start_chat(vec![sam_packages[0].clone()], ChatSettings::default())
        .unwrap();
    alex.change_accepted(first.chat_id.clone()).unwrap();
    let second = alex
        .start_chat(vec![sam_packages[0].clone()], ChatSettings::default())
        .unwrap();
    alex.change_accepted(second.chat_id.clone()).unwrap();
    sam.open_message(first.welcome.unwrap()).unwrap();
    assert!(sam.open_message(second.welcome.unwrap()).is_err());
}

#[test]
fn every_key_package_is_post_quantum() {
    let (_alex, packages) = phone("alex");
    for package_bytes in packages {
        let message = MlsMessageIn::tls_deserialize_exact(package_bytes.as_slice()).unwrap();
        let MlsMessageBodyIn::KeyPackage(package) = message.extract() else {
            panic!("expected a key package");
        };
        let crypto = openmls_libcrux_crypto::CryptoProvider::new().unwrap();
        let checked = package.validate(&crypto, ProtocolVersion::Mls10).unwrap();
        assert_eq!(checked.ciphersuite(), CIPHERSUITE);
    }
    assert_eq!(u16::from(CIPHERSUITE), 0x004D);
}

#[test]
fn a_private_chat_says_so_on_every_phone() {
    let (alex, _) = phone("alex");
    let (sam, sam_packages) = phone("sam");
    let settings = ChatSettings {
        name: None,
        kevin_can_help: false,
        private: true,
    };
    let change = alex
        .start_chat(vec![sam_packages[0].clone()], settings)
        .unwrap();
    alex.change_accepted(change.chat_id.clone()).unwrap();
    sam.open_message(change.welcome.unwrap()).unwrap();
    assert!(sam.chat(change.chat_id).unwrap().settings.private);
}

#[test]
fn a_bad_key_package_leaves_no_empty_chat() {
    let (alex, _) = phone("alex");
    let started = alex.start_chat(vec![b"not a key package".to_vec()], ChatSettings::default());
    assert!(started.is_err());
    assert!(alex.chat_ids().is_empty());
}

#[test]
fn a_new_chat_whose_send_failed_is_forgotten() {
    let (alex, _) = phone("alex");
    let (_sam, sam_packages) = phone("sam");
    let change = alex
        .start_chat(vec![sam_packages[0].clone()], ChatSettings::default())
        .expect("start chat");
    alex.change_refused(change.chat_id.clone()).expect("drop");
    assert!(alex.chat_ids().is_empty());
}

#[test]
fn a_private_chat_cannot_be_made_open_by_another_phone() {
    let (alex, _) = phone("alex");
    let (sam, sam_packages) = phone("sam");
    let private_settings = ChatSettings {
        name: None,
        kevin_can_help: false,
        private: true,
    };
    let change = alex
        .start_chat(vec![sam_packages[0].clone()], private_settings)
        .unwrap();
    alex.change_accepted(change.chat_id.clone()).unwrap();
    sam.open_message(change.welcome.unwrap()).unwrap();

    // A changed app on Alex's phone tries to open the chat up.
    let open_settings = ChatSettings {
        name: None,
        kevin_can_help: true,
        private: false,
    };
    let opened_up = alex
        .change_settings(change.chat_id.clone(), open_settings)
        .unwrap();
    assert!(sam.open_message(opened_up.commit).is_err());
    let still = sam.chat(change.chat_id).unwrap().settings;
    assert!(still.private);
    assert!(!still.kevin_can_help);
}

#[test]
fn a_key_package_names_its_account() {
    let (alex, _) = phone("alex");
    let (_sam, sam_packages) = phone("sam");
    let account = alex.key_package_account(sam_packages[0].clone()).unwrap();
    assert_eq!(account, "sam");
    assert!(
        alex.key_package_account(b"not a key package".to_vec())
            .is_err()
    );
}

#[test]
fn a_forgotten_chat_is_gone() {
    let (_alex, sam, chat_id) = chat_of_alex_and_sam();
    sam.forget_chat(chat_id.clone()).unwrap();
    assert!(sam.chat_ids().is_empty());
    assert!(sam.chat(chat_id).is_err());
}

/// Alex starts one more chat, with a phone that says it is Sam.
fn new_chat_with(alex: &SecureMls, sam_packages: &[Vec<u8>]) -> String {
    let change = alex
        .start_chat(vec![sam_packages[0].clone()], ChatSettings::default())
        .expect("start chat");
    alex.change_accepted(change.chat_id.clone()).expect("merge");
    change.chat_id
}

#[test]
fn both_phones_show_the_same_safety_number() {
    let (alex, sam, chat_id) = chat_of_alex_and_sam();
    let alex_sees = alex
        .safety_number(chat_id.clone(), "sam".to_owned())
        .unwrap();
    let sam_sees = sam.safety_number(chat_id, "alex".to_owned()).unwrap();
    assert_eq!(alex_sees, sam_sees);
    assert_eq!(alex_sees.len(), 60);
    assert!(alex_sees.chars().all(|digit| digit.is_ascii_digit()));
}

#[test]
fn a_first_key_is_trusted_without_a_warning() {
    let (alex, sam, chat_id) = chat_of_alex_and_sam();
    assert!(alex.chat(chat_id.clone()).unwrap().changed_keys.is_empty());
    assert!(sam.chat(chat_id).unwrap().changed_keys.is_empty());
}

#[test]
fn another_key_for_a_known_person_is_flagged_until_trusted() {
    let (alex, _sam, first_chat) = chat_of_alex_and_sam();
    let (_other_sam, other_packages) = phone("sam");
    let second_chat = new_chat_with(&alex, &other_packages);

    let info = alex.chat(second_chat.clone()).unwrap();
    assert_eq!(info.changed_keys, vec!["sam".to_owned()]);
    assert!(
        alex.chat(first_chat.clone())
            .unwrap()
            .changed_keys
            .is_empty()
    );
    let first_number = alex.safety_number(first_chat, "sam".to_owned()).unwrap();
    let second_number = alex
        .safety_number(second_chat.clone(), "sam".to_owned())
        .unwrap();
    assert_ne!(first_number, second_number);

    alex.trust_key(second_chat.clone(), "sam".to_owned(), second_number)
        .unwrap();
    assert!(
        alex.chat(second_chat.clone())
            .unwrap()
            .changed_keys
            .is_empty()
    );
    let alex_again = SecureMls::open("alex".to_owned(), Some(alex.save().unwrap())).unwrap();
    assert!(
        alex_again
            .chat(second_chat)
            .unwrap()
            .changed_keys
            .is_empty()
    );
}

#[test]
fn trusting_a_new_key_drops_the_old_one() {
    let (alex, _sam, first_chat) = chat_of_alex_and_sam();
    let (_other_sam, other_packages) = phone("sam");
    let second_chat = new_chat_with(&alex, &other_packages);
    let compared_number = alex
        .safety_number(second_chat.clone(), "sam".to_owned())
        .unwrap();

    alex.trust_key(second_chat, "sam".to_owned(), compared_number)
        .unwrap();

    let old_chat = alex.chat(first_chat).unwrap();
    assert_eq!(old_chat.changed_keys, vec!["sam".to_owned()]);
}

#[test]
fn a_key_is_not_trusted_on_a_number_it_does_not_give() {
    let (alex, _sam, first_chat) = chat_of_alex_and_sam();
    let (_other_sam, other_packages) = phone("sam");
    let second_chat = new_chat_with(&alex, &other_packages);
    let number_of_the_old_key = alex.safety_number(first_chat, "sam".to_owned()).unwrap();

    let answer = alex.trust_key(second_chat.clone(), "sam".to_owned(), number_of_the_old_key);

    assert!(answer.is_err());
    let info = alex.chat(second_chat).unwrap();
    assert_eq!(info.changed_keys, vec!["sam".to_owned()]);
}

#[test]
fn a_new_person_with_two_keys_in_one_chat_is_flagged_not_trusted() {
    let (alex, _) = phone("alex");
    let (_sam, sam_packages) = phone("sam");
    let (_other_sam, other_packages) = phone("sam");
    let both_packages = vec![sam_packages[0].clone(), other_packages[0].clone()];
    let change = alex
        .start_chat(both_packages, ChatSettings::default())
        .expect("start chat");
    alex.change_accepted(change.chat_id.clone()).expect("merge");

    let info = alex.chat(change.chat_id.clone()).unwrap();
    assert_eq!(info.changed_keys, vec!["sam".to_owned()]);
    assert!(
        alex.safety_number(change.chat_id, "sam".to_owned())
            .is_err()
    );
}

#[test]
fn a_flag_survives_a_restart() {
    let (alex, _sam, _first_chat) = chat_of_alex_and_sam();
    let (_other_sam, other_packages) = phone("sam");
    let second_chat = new_chat_with(&alex, &other_packages);
    let alex_again = SecureMls::open("alex".to_owned(), Some(alex.save().unwrap())).unwrap();
    let info = alex_again.chat(second_chat).unwrap();
    assert_eq!(info.changed_keys, vec!["sam".to_owned()]);
}

#[test]
fn a_phone_saved_before_safety_numbers_trusts_who_it_already_had() {
    let (alex, _sam, chat_id) = chat_of_alex_and_sam();
    let mut saved: serde_json::Value = serde_json::from_slice(&alex.save().unwrap()).unwrap();
    saved
        .as_object_mut()
        .unwrap()
        .remove("trusted_keys")
        .expect("the field is saved");
    let old_blob = serde_json::to_vec(&saved).unwrap();
    let alex_again = SecureMls::open("alex".to_owned(), Some(old_blob)).unwrap();
    assert!(alex_again.chat(chat_id).unwrap().changed_keys.is_empty());
}

#[test]
fn there_is_no_safety_number_with_someone_outside_the_chat() {
    let (alex, _sam, chat_id) = chat_of_alex_and_sam();
    assert!(alex.safety_number(chat_id, "robin".to_owned()).is_err());
}
