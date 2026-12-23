local function start(command, rules)
    hl.exec_cmd(command, rules)
end

hl.on("hyprland.start", function()
    start("$HOME/.local/bin/hypr-wallpaper-picker restore")
    start("wl-paste --type text --watch $HOME/.config/hypr/scripts/clipboard-store.sh")
    start("wl-paste --type image --watch $HOME/.config/hypr/scripts/clipboard-store.sh")
    start("quickshell")
    start("$HOME/.config/hypr/scripts/hypridle-profile daemon")
    start("$HOME/.local/bin/desktop-mode daemon")
    start("~/.config/hypr/scripts/spotify-notify.sh")
    start("$HOME/.config/hypr/scripts/hypr-monitor-watch.py")
    -- Polkit needs an agent to ask for passwords, for example when fprintd
    -- enrolls a finger or NetworkManager saves a profile.
    -- hyprpolkitagent.service only starts with graphical-session.target, which
    -- a start-hyprland session never reaches, so without this those requests
    -- fail with "Not Authorized".
    start("systemctl --user start hyprpolkitagent.service")
    -- Night-light schedule (Super+Shift+N). Started, not enabled, for the same
    -- reason: it should only run inside a Hyprland session.
    start("systemctl --user start night-light-schedule.timer")
    -- Weather and sunset follow the IP address's location, looked up once
    -- per login.
    start("systemctl --user start --no-block location-detect.service")
    -- Wallpaper sync between machines through the dotfiles repository.
    start("systemctl --user start wallpaper-sync.timer wallpaper-sync.path")
    -- Live dictation captions, only when turned on in the menu (enabled).
    -- Enabling wants graphical-session.target, which this session never reaches.
    start("systemctl --user -q is-enabled voice-captions.service && systemctl --user start --no-block voice-captions.service")
    -- Voice dictation on Super+R, where it is installed and enabled.
    start("systemctl --user -q is-enabled voice-test.service && systemctl --user start --no-block voice-test.service")
    start("helium-browser", { workspace = "2 silent" })
    start("spotify", { workspace = "9 silent" })
    start("virt-manager", { workspace = "6 silent" })
    start("hermes", { workspace = "6 silent" })
    start("obsidian", { workspace = "3 silent" })
    start("t3code", { workspace = "4 silent" })
    start("kitty", { workspace = "1 silent" })
    start("udiskie --automount --notify --no-tray")
    -- Computer-use daemon. It must run inside the Hyprland session to see the
    -- display and the AT-SPI accessibility bus; SSH clients only proxy to its
    -- socket.
    start("cua-driver serve")
end)
