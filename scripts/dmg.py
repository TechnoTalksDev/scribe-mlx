# dmgbuild layout for Scribe.dmg. release.sh passes app, background and icon with -D.
# Icon positions must match scripts/dmg-background.swift.
import os.path

app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
icon = defines["icon"]
background = defines["background"]

window_rect = ((200, 160), (640, 412))  # 380 of content under the title bar
default_view = "icon-view"
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
icon_size = 128
text_size = 13
icon_locations = {
    os.path.basename(app): (180, 170),
    "Applications": (460, 170),
}
