#!/usr/bin/env python3
"""Test client for the UX rig: a GTK3 window that opens a transient (child) dialog.

usage: gtk-dialog.py [--app-id ID] [--title T] [--dialog-title D] [--modal] [--delay MS] [--seconds N]
Only started through rig.sh's gtk_app (nrun), i.e. inside the nested session.
"""
import argparse
import os
import sys

if not os.environ.get("RIG_ID"):
    sys.exit("gtk-dialog.py: refusing to run outside the rig (RIG_ID is not set)")

import gi

gi.require_version("Gtk", "3.0")
from gi.repository import GLib, Gtk  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("--app-id", default="test.parent")
ap.add_argument("--title", default="Parent")
ap.add_argument("--dialog-title", default="Save As")
ap.add_argument("--modal", action="store_true")
ap.add_argument("--delay", type=int, default=400, help="ms before the dialog opens")
ap.add_argument("--seconds", type=float, default=30, help="quit after this long")
a = ap.parse_args()

GLib.set_prgname(a.app_id)  # GTK3 on Wayland uses prgname as the xdg app_id (the window class)
win = Gtk.Window(title=a.title)
win.set_default_size(600, 400)
win.show_all()


def open_dialog():
    d = Gtk.Dialog(title=a.dialog_title, transient_for=win, modal=a.modal)
    d.add_button("OK", Gtk.ResponseType.OK)
    d.get_content_area().add(Gtk.Label(label="child dialog"))
    d.set_default_size(320, 160)
    d.show_all()
    return False


GLib.timeout_add(a.delay, open_dialog)
GLib.timeout_add(int(a.seconds * 1000), Gtk.main_quit)
Gtk.main()
