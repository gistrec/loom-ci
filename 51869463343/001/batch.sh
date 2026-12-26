fixtures; ls -la /tmp/fix /tmp/send; display 1280x800; TG_OFFLINE_SEED_TABS=1 TG_OFFLINE_SEED_UNREAD=3; export TG_OFFLINE_SEED_TABS TG_OFFLINE_SEED_UNREAD
start a; shot 01; win; click 200 300; sleep 2; shot 02; ls /app/Telegram | head -80 | tr '\n' ' '
