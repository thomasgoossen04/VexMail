; Per-user VexMail installer (no administrator rights). Built by scripts/package_windows.sh, which
; passes VERSION and OUTFILE and runs a copy of this script next to the files to install.
Unicode true
!include "MUI2.nsh"

!define APP "VexMail"
!define UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APP}"

Name "${APP}"
OutFile "${OUTFILE}"
InstallDir "$LOCALAPPDATA\Programs\${APP}"
InstallDirRegKey HKCU "Software\${APP}" "InstallDir"
RequestExecutionLevel user
SetCompressor /SOLID lzma

!define MUI_ICON "vexmail.ico"
!define MUI_UNICON "vexmail.ico"
!define MUI_FINISHPAGE_RUN "$INSTDIR\VexMail.exe"
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Section "Install"
    SetOutPath "$INSTDIR"
    File "VexMail.exe"
    File "VexMail-cli.exe"
    File "ai_bridge.dll"
    File "vexmail.ico"
    WriteUninstaller "$INSTDIR\uninstall.exe"

    CreateShortcut "$SMPROGRAMS\${APP}.lnk" "$INSTDIR\VexMail.exe" "" "$INSTDIR\vexmail.ico"
    CreateShortcut "$DESKTOP\${APP}.lnk" "$INSTDIR\VexMail.exe" "" "$INSTDIR\vexmail.ico"

    WriteRegStr HKCU "Software\${APP}" "InstallDir" "$INSTDIR"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayName" "${APP}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayVersion" "${VERSION}"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\vexmail.ico"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "Publisher" "Thomas Goossen"
    WriteRegStr HKCU "${UNINSTALL_KEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoModify" 1
    WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoRepair" 1
SectionEnd

; Removes the program only; mail and settings under %APPDATA% are kept.
Section "Uninstall"
    Delete "$INSTDIR\VexMail.exe"
    Delete "$INSTDIR\VexMail-cli.exe"
    Delete "$INSTDIR\ai_bridge.dll"
    Delete "$INSTDIR\vexmail.ico"
    Delete "$INSTDIR\uninstall.exe"
    RMDir "$INSTDIR"
    Delete "$SMPROGRAMS\${APP}.lnk"
    Delete "$DESKTOP\${APP}.lnk"
    DeleteRegKey HKCU "${UNINSTALL_KEY}"
    DeleteRegKey HKCU "Software\${APP}"
SectionEnd
