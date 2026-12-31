!macro NSIS_HOOK_POSTUNINSTALL
  MessageBox MB_YESNO|MB_ICONQUESTION "Удалить все локальные данные SmoothSay (модели Whisper/TinyASR, локальный ИИ Qwen, сервер llama.cpp, словарь и историю)?$\r$\n$\r$\nRemove all local SmoothSay data (STT/AI models, runtimes, dictionary & history)?" IDNO skip_smoothsay_cleanup
    RMDir /r "$INSTDIR\Models"
    RMDir /r "$INSTDIR\Runtime"
    RMDir /r "$INSTDIR\Logs"
    Delete "$INSTDIR\smoothsay.log"
    Delete "$INSTDIR\settings.json"
    Delete "$INSTDIR\smoothsay.sqlite3"
    RMDir /r "$LOCALAPPDATA\com.smoothsay.app"
    RMDir /r "$LOCALAPPDATA\SmoothSay"
  skip_smoothsay_cleanup:
!macroend
