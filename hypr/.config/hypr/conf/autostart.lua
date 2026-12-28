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
    -- One non-blocking systemctl call starts the unconditional units that
    -- need no ordering against each other, instead of three client starts:
    -- the night-light schedule (Super+Shift+N), the IP-based location lookup
    -- that weather and sunset follow (once per login), and wallpaper sync
    -- between machines through the dotfiles repository. They are started, not
    -- enabled, because they should only run inside a Hyprland session.
    start("systemctl --user start --no-block night-light-schedule.timer location-detect.service wallpaper-sync.timer wallpaper-sync.path")
    -- Live dictation captions, only when turned on in the menu (enabled).
    -- Enabling wants graphical-session.target, which this session never reaches.
    start("systemctl --user -q is-enabled voice-captions.service && systemctl --user start --no-block voice-captions.service")
    -- Kitty is first so the terminal appears earliest.
    start("kitty", { workspace = "1 silent" })
    start("helium-browser", { workspace = "2 silent" })
    start("spotify", { workspace = "9 silent" })
    start("virt-manager", { workspace = "6 silent" })
    start("hermes", { workspace = "6 silent" })
    start("obsidian", { workspace = "3 silent" })
    start("t3code", { workspace = "4 silent" })
    start("udiskie --automount --notify --no-tray")
    -- Computer-use daemon. It must run inside the Hyprland session to see the
    -- display and the AT-SPI accessibility bus; SSH clients only proxy to its
    -- socket.
    start("cua-driver serve")
end)
