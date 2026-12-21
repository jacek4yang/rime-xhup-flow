"""Isolated D-Bus for the two frontend tests. No desktop service activation."""

import tempfile
from contextlib import contextmanager


@contextmanager
def private_bus(output):
    # Short, private socket path; no host service directories or secret agents.
    with tempfile.TemporaryDirectory(prefix="xhgui-", dir="/tmp") as bus_dir:
        bus_config = output / "session-bus.conf"
        bus_config.write_text(f"""<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:tmpdir={bus_dir}</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow own="*"/>
    <allow send_destination="*"/>
    <allow receive_sender="*"/>
  </policy>
</busconfig>
""")
        yield bus_config
