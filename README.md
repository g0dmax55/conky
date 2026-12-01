# [conky]
Conky is a lightweight system monitor for X11 and Linux that displays information on your desktop, such as CPU and memory usage, network statistics, and other system data, with customizable visual themes and configurations.
# coded by <a href="https://www.instagram.com/g0dmax55">g0dmax55</a>

## Omarchy / Hyprland (Wayland-native)

On Omarchy the dashboard runs without conky: the Omarchy shell plugin in
`omarchy-plugin/g0dmax55.dashboard` reads the same `.g0dmax55-conky*rc` files
and draws them on the Wayland layer above the wallpaper and below windows —
same tree layout, colours, fonts and positions. It starts with the Omarchy
shell at login; no conky process or autostart entry is needed.

```bash
git clone git@github.com:g0dmax55/conky.git ~/conky
~/conky/omarchy-plugin/install.sh
```

- Edit any `g0dmax55-conky/.g0dmax55-conky*rc` file; the panel redraws on save.
- Position with `alignment`, `gap_x`, `gap_y` (screen pixels, as in conky).
- `fill_height = true` (dashboard extension) spreads a panel's lines from
  `gap_y` to the bottom of the screen without changing the font size.
- Remote SNMP: copy `g0dmax55-conky/scripts/.snmp_env.example` to `.snmp_env`
  (gitignored, `chmod 600`) and set `SSH_KEY` — the server accepts keys only.
- After editing the plugin's QML/JS itself, run `omarchy restart shell`.
