#!/usr/bin/env python3
"""Isolated GTK3 experiment; not a production package or a change to stock GTK."""
from pathlib import Path
import sys
def patch(src):
    anchor = 'static gint _key_snooper_cb(GtkWidget *widget, GdkEventKey *event,'
    helper = '''// Diagnose whether dispatching reset-capable controls before queued text
// is sufficient without moving ordinary letters to synchronous D-Bus.
static bool xhup_reset_barrier(const GdkEventKey *event) {
    if (event->state & GDK_CONTROL_MASK) {
        return true;
    }
    switch (event->keyval) {
    case GDK_KEY_Escape:
    case GDK_KEY_BackSpace:
    case GDK_KEY_Control_L:
    case GDK_KEY_Control_R:
        return true;
    default:
        return false;
    }
}

'''
    assert src.count(anchor)==1
    src = src.replace(anchor, helper + anchor)
    assert src.count('if (_use_sync_mode) {') == 2
    return src.replace('if (_use_sync_mode) {', 'if (_use_sync_mode || xhup_reset_barrier(event)) {')

if __name__ == '__main__':
    file = Path(sys.argv[1])
    code = file.read_text()
    file.write_text(patch(code))
