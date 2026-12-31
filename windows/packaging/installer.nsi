!include "MUI2.nsh"

!ifndef APP_VERSION
  !define APP_VERSION "0.0.0"
!endif
!ifndef OUT_FILE
  !define OUT_FILE "SmoothSay-Setup-${APP_VERSION}-x64.exe"
!endif
!ifndef BIN_PATH
  !define BIN_PATH "..\target\release\SmoothSay.exe"
!endif
!ifndef ICON_PATH
  !define ICON_PATH "..\app\assets\icon.ico"
!endif

Name "SmoothSay ${APP_VERSION}"
OutFile "${OUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\SmoothSay"
InstallDirRegKey HKCU "Software\SmoothSay" "InstallDir"
RequestExecutionLevel user
Unicode True
SetCompressor /SOLID lzma

!define MUI_ICON "${ICON_PATH}"
!define MUI_UNICON "${ICON_PATH}"
!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_RUN "$INSTDIR\SmoothSay.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Launch SmoothSay"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "Russian"
!insertmacro MUI_LANGUAGE "English"

Section "SmoothSay" SecMain
  SectionIn RO

  ; Gracefully close any running instances before upgrading files
  nsExec::ExecToLog 'taskkill /F /IM SmoothSay.exe'
  nsExec::ExecToLog 'taskkill /F /IM llama-server.exe'

  SetOutPath "$INSTDIR"
  File "${BIN_PATH}"

  WriteRegStr HKCU "Software\SmoothSay" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SmoothSay" "DisplayName" "SmoothSay"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SmoothSay" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SmoothSay" "Publisher" "SmoothSay"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SmoothSay" "DisplayIcon" "$INSTDIR\SmoothSay.exe"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SmoothSay" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SmoothSay" "NoModify" 1
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SmoothSay" "NoRepair" 1

  CreateDirectory "$SMPROGRAMS\SmoothSay"
  CreateShortcut "$SMPROGRAMS\SmoothSay\SmoothSay.lnk" "$INSTDIR\SmoothSay.exe"
  CreateShortcut "$DESKTOP\SmoothSay.lnk" "$INSTDIR\SmoothSay.exe"

  WriteUninstaller "$INSTDIR\Uninstall.exe"
SectionEnd

Section "Uninstall"
  nsExec::ExecToLog 'taskkill /F /IM SmoothSay.exe'
  nsExec::ExecToLog 'taskkill /F /IM llama-server.exe'

  Delete "$INSTDIR\SmoothSay.exe"
  Delete "$INSTDIR\Uninstall.exe"
  Delete "$DESKTOP\SmoothSay.lnk"
  RMDir /r "$SMPROGRAMS\SmoothSay"

  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SmoothSay"
  DeleteRegKey HKCU "Software\SmoothSay"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "SmoothSay"

  MessageBox MB_YESNO|MB_ICONQUESTION \
    "Удалить все локальные данные SmoothSay (модели речи, ИИ-сервер, настройки, историю и логи)?$\r$\n$\r$\nRemove all SmoothSay local data (speech models, local AI server, settings, history, and logs)?" \
    IDNO skip_data_cleanup

  RMDir /r "$INSTDIR\Models"
  RMDir /r "$INSTDIR\Runtime"
  RMDir /r "$INSTDIR\Logs"
  Delete "$INSTDIR\settings.json"
  Delete "$INSTDIR\smoothsay.sqlite3"
  Delete "$INSTDIR\smoothsay.log"
  Delete "$INSTDIR\smoothsay.log.old"
  RMDir /r "$LOCALAPPDATA\SmoothSay"

  skip_data_cleanup:
  RMDir "$INSTDIR"
SectionEnd
