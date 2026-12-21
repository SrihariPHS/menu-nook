//! A user-chosen shared directory. No service, implicit upload or mirroring of deletes.
use std::{os::windows::ffi::OsStringExt, path::Path};
use windows::{
    core::{w, PCWSTR},
    Win32::{
        Foundation::HWND,
        Storage::FileSystem::{CopyFileW, MoveFileW},
        System::Com::*,
        UI::Shell::*,
    },
};
pub const COPIED: u32 = crate::win::WM_APP_EVENT + 9;
pub fn choose(h: HWND) -> windows::core::Result<String> {
    pick(h, true)
}
pub fn pick(h: HWND, folder: bool) -> windows::core::Result<String> {
    unsafe {
        let dialog: IFileOpenDialog =
            CoCreateInstance(&FileOpenDialog, None, CLSCTX_INPROC_SERVER)?;
        dialog.SetOptions(
            dialog.GetOptions()?
                | (if folder {
                    FOS_PICKFOLDERS
                } else {
                    FOS_FILEMUSTEXIST
                })
                | FOS_FORCEFILESYSTEM
                | FOS_PATHMUSTEXIST,
        )?;
        dialog.SetTitle(if folder {
            w!("Choose a network or synced folder")
        } else {
            w!("Add a file to Nook")
        })?;
        dialog.Show(Some(h))?;
        let path = dialog.GetResult()?.GetDisplayName(SIGDN_FILESYSPATH)?;
        let os = std::ffi::OsString::from_wide(path.as_wide());
        CoTaskMemFree(Some(path.0.cast()));
        os.into_string()
            .map_err(|_| windows::core::Error::from(windows::Win32::Foundation::E_INVALIDARG))
    }
}
fn copy(file: &Path, folder: &Path) -> bool {
    use std::os::windows::fs::MetadataExt;
    use windows::Win32::Storage::FileSystem::FILE_ATTRIBUTE_REPARSE_POINT;
    if !file
        .symlink_metadata()
        .is_ok_and(|m| m.is_file() && m.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT.0 == 0)
        || !folder
            .symlink_metadata()
            .is_ok_and(|m| m.is_dir() && m.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT.0 == 0)
    {
        return false;
    }
    let Some(name) = file.file_name() else {
        return false;
    };
    let stage = folder.join(format!(".nook-{}.partial", uuid::Uuid::new_v4()));
    let src = crate::win::wide(&file.to_string_lossy());
    let tmp = crate::win::wide(&stage.to_string_lossy());
    let dst = crate::win::wide(&folder.join(name).to_string_lossy());
    unsafe {
        if CopyFileW(PCWSTR(src.as_ptr()), PCWSTR(tmp.as_ptr()), true).is_err() {
            return false;
        }
        // MoveFileW fails if another device claimed this name first.
        if MoveFileW(PCWSTR(tmp.as_ptr()), PCWSTR(dst.as_ptr())).is_err() {
            let _ = std::fs::remove_file(stage);
            return false;
        }
    }
    true
}
pub fn send(h: HWND, source: String, folder: String) {
    let handle = h.0 as usize;
    std::thread::spawn(move || {
        let ok = copy(Path::new(&source), Path::new(&folder));
        crate::win::post(HWND(handle as _), COPIED, ok as usize, 0);
    });
}
#[test]
fn copies_without_replacing() {
    let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
    let folder = dir.join("shared");
    std::fs::create_dir_all(&folder).unwrap();
    let source = dir.join("example.txt");
    std::fs::write(&source, "first").unwrap();
    assert!(copy(&source, &folder));
    std::fs::write(&source, "second").unwrap();
    assert!(!copy(&source, &folder));
    assert_eq!(
        std::fs::read_to_string(folder.join("example.txt")).unwrap(),
        "first"
    );
    assert_eq!(std::fs::read_to_string(source).unwrap(), "second");
    std::fs::remove_dir_all(dir).unwrap();
}
