"""Finder layout consumed by dmgbuild. Coordinates are in logical points."""
import os

app = os.path.abspath(".build/Bloody DNS.app")
files = [app]
symlinks = {"Applications": "/Applications"}
background = os.path.abspath(".build/installer.png")
icon = os.path.join(app, "Contents/Resources/AppIcon.icns")
format = "ULFO"
window_rect = ((175, 140), (560, 242))
default_view = "icon-view"
show_icon_preview = False
icon_size = 104
text_size = 14
icon_locations = {
    "Bloody DNS.app": (129, 105),
    "Applications": (431, 105),
}
