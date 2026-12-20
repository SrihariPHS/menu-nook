Unicode true
Name "Nook Beta 2"
OutFile "../build/windows/Nook-Setup-x64.exe"
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\Programs\Nook"
SetCompressor zlib
!include "x64.nsh"
!include "MUI2.nsh"
!define MUI_FINISHPAGE_RUN "$INSTDIR\Nook.exe"
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"
Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_OK "Nook needs 64-bit Windows."
    Abort
  ${EndIf}
FunctionEnd
!define APPKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\NookDesktop"
Section
  SetOutPath "$INSTDIR"
  File /r "../build/windows/Nook-Windows/*"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\Nook.lnk" "$INSTDIR\Nook.exe"
  WriteRegStr HKCU "${APPKEY}" "DisplayName" "Nook"
  WriteRegStr HKCU "${APPKEY}" "DisplayVersion" "Beta 2"
  WriteRegStr HKCU "${APPKEY}" "DisplayIcon" "$INSTDIR\Nook.exe"
  WriteRegStr HKCU "${APPKEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${APPKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${APPKEY}" "NoRepair" 1
SectionEnd
Section "Uninstall"
  Delete "$SMPROGRAMS\Nook.lnk"
  DeleteRegKey HKCU "${APPKEY}"
  Delete "$INSTDIR\Nook.exe"
  Delete "$INSTDIR\Start here.txt"
  RMDir /r "$INSTDIR\runtime"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
