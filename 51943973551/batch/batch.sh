fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; key ctrl+k; sleep 1; shot a-ctrlk; text ali; sleep 1; shot b-typed; key Down; key Return; sleep 1; shot c-chosen
key ctrl+shift+f; sleep 1; text lab; sleep 1; shot d-global; click 280 200; sleep 1; shot e-result; key Escape; key Escape
key ctrl+shift+m; sleep 1; shot f-accounts; key Escape; key ctrl+comma; sleep 1; shot g-settings
alice; key ctrl+f; sleep 1; text all; sleep 1; shot h-find; key Return; shot i-find-next; key Escape; key ctrl+slash; sleep 1; shot j-shortcuts
alice; key Tab; key Tab; key Tab; shot k-tab

auto
