#!/usr/bin/env python3
"""Adapt only the diagnostic probe's GTK registry to a file supplied by the caller."""
from pathlib import Path
import sys

file = Path(sys.argv[1])
text = file.read_text()
def replace_once(old, new):
    global text
    if text.count(old) != 1:
        raise ValueError(f'probe source anchor drift: {old}')
    text = text.replace(old, new)
replace_once('    with (output / "gtk-immodules.cache").open("w") as cache:',
    '''    stock = libraries / "gtk-3.0/3.0.0/immodules/im-fcitx5.so"
    module = args.test_gtk3_module or stock
    if not module.is_file() or module.is_symlink():
        raise ValueError("expected a regular, explicitly selected GTK3 module")
    with (output / "gtk-immodules.cache").open("w") as cache:''')
replace_once('run([queries.pop(), libraries / "gtk-3.0/3.0.0/immodules/im-fcitx5.so"], env=environment, stdout=cache)',
    'run([queries.pop(), module], env=environment, stdout=cache)')
replace_once('        compile_command=compile_command, probe_sha256=digest(probe), driver_sha256=digest(Path(__file__)),',
    '''        compile_command=compile_command, probe_sha256=digest(probe), driver_sha256=digest(Path(__file__)),
        private_gtk_registry=bool(args.test_gtk3_module), gtk_module=str(module), gtk_module_sha256=digest(module),
        stock_gtk_module_sha256=digest(stock),''')
replace_once('    parser.add_argument("--inside", action="store_true", help=argparse.SUPPRESS)',
    '''    parser.add_argument("--test-gtk3-module", type=Path)
    parser.add_argument("--inside", action="store_true", help=argparse.SUPPRESS)''')
file.write_text(text)
