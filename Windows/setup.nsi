Unicode true
Name "Nook Beta 3"
OutFile "../build/windows/Nook-Setup-x64.exe"
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\Programs\Nook"
SetCompressor zlib
!include "x64.nsh"
!include "MUI2.nsh"
!define MUI_FINISHPAGE_RUN "$INSTDIR\Nook.exe"
!define MUI_FINISHPAGE_RUN_PARAMETERS "--open"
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
; The copy that is running, if any, and only that one: other Python apps are left alone.
!define STOP 'powershell -NoProfile -Command "Get-Process pythonw -ErrorAction SilentlyContinue | Where-Object { $$_.Path -like \"$INSTDIR\*\" } | Stop-Process -Force"'
Section
  nsExec::Exec '${STOP}'
  SetOutPath "$INSTDIR"
  File /r "../build/windows/Nook-Windows/*"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\Nook.lnk" "$INSTDIR\Nook.exe"
  WriteRegStr HKCU "${APPKEY}" "DisplayName" "Nook"
  WriteRegStr HKCU "${APPKEY}" "DisplayVersion" "Beta 3"
  WriteRegStr HKCU "${APPKEY}" "DisplayIcon" "$INSTDIR\Nook.exe"
  WriteRegStr HKCU "${APPKEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${APPKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${APPKEY}" "NoRepair" 1
SectionEnd
Section "Uninstall"
  nsExec::Exec '${STOP}'
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "Nook"
  Delete "$SMPROGRAMS\Nook.lnk"
  DeleteRegKey HKCU "${APPKEY}"
  Delete "$INSTDIR\Nook.exe"
  Delete "$INSTDIR\Start here.txt"
  RMDir /r "$INSTDIR\runtime"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
