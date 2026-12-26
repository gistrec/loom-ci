fixtures; pgrep Xvfb >/dev/null || display 1280x800
export TG_RTL_INTERFACE=1; for p in settings.general settings.notifications settings.privacy settings.appearance ; do WARM=28 start r; WARM=9; start r --open $p; shot $p; done; start r --open chat.screen --peer 1; shot z-chat; text "שלום hello"; shot z-typed; key Return; sleep 1; shot z-zsent

auto
