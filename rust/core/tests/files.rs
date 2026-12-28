//! State files written by the Swift app's own code (rust/scripts/compare/main.swift). Each has to be read and written
//! back as the very same bytes, or moving between the two apps would lose something.
use nook_core::json;
use serde::{Serialize, de::DeserializeOwned};

fn same<T: Serialize + DeserializeOwned>(name: &str) {
    let path = format!("{}/tests/fixtures/{name}.json", env!("CARGO_MANIFEST_DIR"));
    let had = std::fs::read_to_string(&path).unwrap();
    let value: T = serde_json::from_str(&had).unwrap_or_else(|e| panic!("{name}: {e}"));
    assert_eq!(json::text(&value), had, "{name}");
}

#[test]
fn swift_files_come_back_byte_for_byte() {
    for n in ["timer", "timer-empty"] {
        same::<Vec<nook_core::timer::NookTimer>>(n);
    }
    for n in ["plan", "plan-empty"] {
        same::<nook_core::plan::PlanState>(n);
    }
    for n in ["book", "book-empty"] {
        same::<nook_core::book::BookState>(n);
    }
    same::<nook_core::timer::StudyLog>("study");
    same::<nook_core::clip::ClipHistory>("clipboard");
    same::<nook_core::awake::AwakeState>("awake");
    same::<nook_core::speak::SpeakState>("speak");
    same::<nook_core::wisdom::WisdomState>("wisdom");
    same::<nook_core::float::FloatState>("float");
    same::<nook_core::search::Habits>("typed");
    same::<nook_core::people::PeopleState>("people");
    same::<nook_core::tray::FileTray>("tray");
    same::<nook_core::share::TrayShare>("share");
    same::<nook_core::sky::Saved>("weather");
}

#[test]
fn a_folder_keeps_its_saved_address_after_it_has_gone() {
    let saved =
        r#"{"files":["file:///nowhere/at/all/","file:///nowhere/a%20file"],"selected":"file:///nowhere/at/all/"}"#;
    let mut tray: nook_core::tray::FileTray = serde_json::from_str(saved).unwrap();
    assert_eq!(serde_json::to_string(&tray).unwrap(), saved);

    // Taken out and put back it is still a folder, and so is one that goes while Nook is running.
    tray.remove("/nowhere/at/all");
    tray.undo();
    let gone = std::env::temp_dir().join(format!("nook-{}", nook_core::Uuid::new()));
    std::fs::create_dir(&gone).unwrap();
    tray.add([gone.to_string_lossy().into_owned()]);
    std::fs::remove_dir(&gone).unwrap();
    let after = serde_json::to_string(&tray).unwrap();
    assert!(
        after.contains("file:///nowhere/at/all/\"") && after.contains(&format!("{}/\"", gone.display())),
        "{after}"
    );
}
