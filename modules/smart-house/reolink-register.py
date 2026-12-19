"""Register a factory-fresh Reolink device offline. See reolink.md.

Usage, as root on homemac:
  nix shell --impure --expr \
    '(builtins.getFlake "nixpkgs").legacyPackages.x86_64-linux.python3.withPackages (p: [p.reolink-aio])' \
    -c python3 -I reolink-register.py <ip> <password-file>

The password: letters and digits only, at most 31 characters.
"""

import asyncio
import sys

from reolink_aio.api import Host
from reolink_aio.baichuan.util import PortType


async def main(ip: str, password: str) -> None:
    # Baichuan is the only open port, so HTTPS has to be enabled through it.
    host = Host(ip, "admin", "", bc_only=True)
    await host.baichuan.login()
    print("device:", await host.baichuan.get_info())
    await host.baichuan.set_port_enabled(PortType.https, True)
    await host.baichuan.logout()
    await asyncio.sleep(3)

    # reolink_aio has no Baichuan command for changing a password, so this uses
    # the HTTP API.
    host = Host(ip, "admin", "", port=443, use_https=True)
    await host.login()
    print("ModifyUser:", await host.send([{
        "cmd": "ModifyUser",
        "action": 0,
        "param": {"User": {"userName": "admin", "oldPassword": "", "newPassword": password}},
    }]))
    await host.logout()

    host = Host(ip, "admin", password, port=443, use_https=True)
    await host.get_host_data()
    await host.set_net_port(enable_onvif=True, enable_rtsp=True)
    print("SetP2p:", await host.send([{"cmd": "SetP2p", "action": 0, "param": {"P2p": {"enable": 0}}}]))
    print("ports:", await host.baichuan.get_ports())
    await host.logout()


if __name__ == "__main__":
    with open(sys.argv[2]) as f:
        asyncio.run(main(sys.argv[1], f.read().strip()))
