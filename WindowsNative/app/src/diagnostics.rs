//! In smoke runs only, record module names on STATUS_INVALID_PARAMETER during exit.
//! No paths, memory contents, or user data. Always continue normal exception handling.
use windows::{core::PCWSTR,Win32::{System::{Diagnostics::Debug::*,LibraryLoader::*},Foundation::*}};
pub unsafe fn install(){
    if std::env::var_os("NOOK_SMOKE_DIR").is_some(){
        AddVectoredExceptionHandler(1,Some(report));
    }
}
unsafe extern "system" fn report(p:*mut EXCEPTION_POINTERS)->i32{
    if (*(*p).ExceptionRecord).ExceptionCode!=STATUS_INVALID_PARAMETER{return 0;}
    let mut frames=[std::ptr::null_mut();48];
    let n=RtlCaptureStackBackTrace(0,&mut frames,None);
    for address in frames.iter().take(n as usize){
        let mut module=HMODULE::default();
        if GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS|GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,PCWSTR((*address).cast()),&mut module).is_ok(){
            let mut name=[0;512];
            let count=GetModuleFileNameW(Some(module),&mut name) as usize;
            let path=String::from_utf16_lossy(&name[..count]);
            if let Some(file)=std::path::Path::new(&path).file_name(){
                crate::trace(&format!("Exit frame {} + {:x}",file.to_string_lossy(),(*address as usize).wrapping_sub(module.0 as usize)));
            }
        }
    }
    0
}
