"""Writes the look of the .dmg window (icon places, background) as a Finder .DS_Store.

Run by make-template.sh.
Usage: layout.py /Volumes/GameBridge OUT
(with a writable image mounted there that has .background/background.tiff)
"""
import os
import sys

from ds_store import DSStore
from mac_alias import Alias, Bookmark

volume, out = sys.argv[1:]
picture = os.path.join(volume, ".background", "background.tiff")
if os.path.exists(out):
    os.remove(out)
with DSStore.open(out, "w+") as d:
    d["."]["vSrn"] = ("long", 1)
    d["."]["bwsp"] = {
        "ShowStatusBar": False, "ShowToolbar": False, "ShowTabView": False, "ShowPathbar": False,
        "ShowSidebar": False, "ContainerShowSidebar": False, "SidebarWidth": 0,
        "WindowBounds": "{{360, 300}, {640, 428}}",
    }
    d["."]["icvp"] = {
        "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": 112.0, "textSize": 13.0,
        "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0, "labelOnBottom": True,
        "showIconPreview": True, "showItemInfo": False, "backgroundType": 2,
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "backgroundImageAlias": Alias.for_file(picture).to_bytes(),
    }
    d["."]["pBBk"] = Bookmark.for_file(picture)
    d["."]["icvl"] = ("type", b"icnv")
    d["GameBridge.app"]["Iloc"] = (170, 190)
    d["Applications"]["Iloc"] = (470, 190)
