# Reolink

Reolink devices run fully offline. They never get a Reolink app or cloud account. Each one is cabled to homemac's USB Ethernet adapter (`enp0s20u1`), where homemac runs a DHCP server with no router, DNS or NTP (`configurations/homemac/configuration.nix`). homemac only forwards between this link and Tailscale, so the devices can reach homemac and tailnet clients but not the LAN or the internet.

| Device | MAC | IP | Firmware | Notes |
| --- | --- | --- | --- | --- |
| Home Hub Pro | `ec:71:db:62:88:a7` | `10.25.0.79` | v3.3.0.466_26060315 | Registered 2026-12-19. Password in `/root/reolink-hub-password` on homemac |
| E1 Pro | `ec:71:db:47:a1:b8` | `172.16.25.207` (old subnet) | | Registered earlier (issue #33, `reolink` branch). Not on the link now. Password only in HA's config entry |

## Finding a device

A factory-fresh device sends DHCP Discovers for its saved default address. It also sets a fallback static IP and broadcasts discovery probes from UDP 3000 to 2000. Either of these finds it:

```bash
# Shows its MAC, the address it requests in DHCP (option 50), and its fallback IP
sudo nix shell nixpkgs#tcpdump -c tcpdump -ni enp0s20u1 -e -vv -c 25

# Needs UDP 3000 open on the interface and a routable (not link-local) address on it
reolink-cli discover | jq .
```

What the Home Hub Pro sent before homemac had a DHCP server on the link:

- DHCP Discover from `ec:71:db:62:88:a7`, hostname `Reolink`, requesting `172.16.25.79`
- Probes from fallback IP `192.168.0.3:3000` to `255.255.255.255:2000`

On a link without the DHCP server you can reach the fallback IP by adding a temporary address. Remove it afterwards:

```bash
sudo ip addr add 192.168.0.1/24 dev enp0s20u1
# …
sudo ip addr del 192.168.0.1/24 dev enp0s20u1
```

Pin the requested address with a `dhcpServerStaticLeases` entry so the device keeps it, even after a reset.

When the Home Hub Pro moved from its fallback IP to the DHCP lease while running, it kept answering ARP and broadcasting discovery from the new address but ignored every TCP connection, on both addresses. Replugging Ethernet didn't help. A power cycle did: about 35 seconds after boot, ports 9000, 443, 554 and 8000 were open on `172.16.25.79`, and the registered password and P2P off had persisted. Power-cycle a device after its first DHCP lease.

It happened again after a 2-second link drop at 12:46 that nobody triggered on purpose. Every link bounce without a hub reboot (12:13 deploy, 12:24 and 12:25 replugs, 12:46) left it in the same state:

- ARP for `172.16.25.79` answered, and its UDP 3000→2000 discovery broadcasts kept coming from `.79`
- No reply to IPv4 ping, TCP (9000, 443, 554, 8000, 80) or `reolink-cli discover`, from homemac or over Tailscale
- No longer on `192.168.0.3`
- IPv6 link-local `fe80::ee71:dbff:fe62:88a7` answered ping, so the hub itself was up. Its services don't listen on IPv6.

First theory: DHCP offered no router, so the hub had no route back. The DHCP server now offers homemac as the router, but the hub never renewed its lease after a link bounce, so this couldn't be tested.

Likely cause: the link itself was on `172.16.25.0/24`. Reolink's [Home Hub offline guide](https://support.reolink.com/hc/en-us/articles/26326599823513-Reolink-Home-Hub-Offline-Help) says the hub has trouble when the network it's plugged into uses 172.16.25.x. It probably uses that range internally for its cameras, so replies to `172.16.25.1` go into its own camera network instead of out the Ethernet port. ARP still works because it's link-local. That range came from the E1 Pro on the `reolink` branch, which also asked for a 172.16.25.x address in DHCP, probably a Reolink factory default.

The link moved to `10.25.0.0/24` with the hub pinned at `10.25.0.79`. Don't put Reolink hubs or NVRs on 172.16.25.x.

### Recovering a deaf hub without a power cycle

The hub's DHCP client is BusyBox `udhcp 1.31.1`. In its source (`networking/udhcp/dhcpc.c`) it ignores link changes and only acts on timers:

- From half the lease, it unicasts renew requests to the server that gave the lease. A deaf hub routes these into its own network, so they never reach homemac.
- With under 60 seconds left, it broadcasts Requests out the Ethernet port.
- When the lease runs out, it drops the address and broadcasts a Discover, which homemac answers.

homemac's leases last 1 hour (the networkd default). So a deaf hub comes back on its own within an hour of its last lease. On 2026-12-19 the hub booted at 12:29, broadcast Requests from 13:28:12 to 13:29:02, then took `10.25.0.79` and answered at 13:29:07. A full capture of that is in `/root/hub-link-20261219.pcap` on homemac.

Before homemac served DHCP, the link dropped every 1 to 2 minutes (11:59 to 12:19). That was probably the hub resetting its uplink while it had no address. It's 100 Mb/s full duplex, and the hub doesn't offer Energy-Efficient Ethernet.

The hub's camera Wi-Fi broadcasts as `REOLINK-HP…-2.4G` and `-5G`. `GetWifi` returns an "ability" error over the HTTP API, and the other Wi-Fi commands tried aren't supported, so its camera subnet couldn't be confirmed.

## Registering

Factory state: admin password blank, every port disabled except Baichuan (9000). HTTP(S), RTSP, RTMP and ONVIF are off. P2P (the cloud relay) is on.

`reolink-register.py` (next to this file) logs in over Baichuan with the blank password and enables HTTPS. Then it sets the admin password with `ModifyUser` over the HTTP API, enables RTSP and ONVIF, and disables P2P. The Home Hub Pro was registered this way:

```bash
sudo sh -c 'umask 077; tr -dc A-Za-z0-9 </dev/urandom | head -c 24 > /root/reolink-hub-password'
sudo nix shell --impure --expr \
  '(builtins.getFlake "nixpkgs").legacyPackages.x86_64-linux.python3.withPackages (p: [p.reolink-aio])' \
  -c python3 -I reolink-register.py 192.168.0.3 /root/reolink-hub-password
```

For the hub, P2P was disabled afterwards with a direct `SetP2p` HTTP call, which has since been folded into the script. Result on the hub: `ModifyUser` returned `rspCode 200`. Logging in with the blank password now fails with `invalidusernameorpassword`, and the new password works. Ports are now HTTPS 443, RTSP 554 and ONVIF 8000, with HTTP and RTMP still off. P2P reads `enable: 0`. NTP is left pointing at `pool.ntp.org`, which the hub can't reach.

The `reolink` branch README has the script used for the E1 Pro. It sent the same `ModifyUser` and `set_net_port` calls through `Host(ip, "admin", "", port=9000)`, without enabling HTTPS first.

## Pairing battery cameras to the hub

Battery cameras (like the Argus Magi) join the hub's own Wi-Fi, not the house Wi-Fi.

`reolink-cli hub add` can bind a camera to a hub channel by UID, but it needs a running gateway, and the hub has to be able to reach the camera already. Tried on 2026-12-19 with a factory-fresh Magi, while the hub was still at `172.16.25.79`:

```bash
systemd-run --unit=reolink-gateway-tmp --collect reolink-cli gateway start --addr 127.0.0.1:19000
REOLINK_GATEWAY_ADDR=127.0.0.1:19000 reolink-cli hub add --host 172.16.25.79 --user admin --password-stdin \
  --channel 0 --device-uid <camera UID from its sticker> --device-empty-password < /root/reolink-hub-password
systemctl stop reolink-gateway-tmp
```

The hub answered `Hub could not connect to the child (code=406)` and channel 0 stayed empty. A new camera has no Wi-Fi credentials yet, so the Reolink app has to provision it first. Add the hub in the app over Tailscale, then use "+" on the hub to add the camera.

## Adding to Home Assistant

The `reolink` integration is in `extraComponents`. Add it in the UI under Settings → Devices & Services → Add Integration → Reolink, with the device's IP, user `admin` and its password. Read the hub's password on homemac with `sudo cat /root/reolink-hub-password`.

The E1 Pro's password was never written down outside HA. Read it from the config entry:

```bash
sudo nix run nixpkgs#jq -- -r '.data.entries[] | select(.domain=="reolink") | .data.password' /var/lib/hass/.storage/core.config_entries
```

## Remote access over Tailscale

homemac advertises `10.25.0.0/24` as a Tailscale subnet route. After the first deploy, approve the route in the Tailscale admin console (Machines → homemac → Edit route settings). Tailnet clients then reach devices by their `10.25.0.x` address. On macOS, "Use Tailscale subnets" must be on in the Tailscale menu.

In the Reolink app or desktop client, add the device by IP (`10.25.0.79`, port 9000) with user `admin` and its password. Skip any Reolink account sign-in. P2P is off, so the app can only connect by IP.

## Open questions

- HA's UI discovery never found the E1 Pro (issue #33). The `dhcp` component and ONVIF were suspects. Adding the device by IP works.
- Streaming latency. Compare RTSP, RTMP and FLV in the integration's options, or try go2rtc/WebRTC.
