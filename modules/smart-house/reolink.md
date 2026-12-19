# Reolink

Reolink devices run fully offline. They never get a Reolink cloud account. Each one is cabled to homemac's USB Ethernet adapter (`enp0s20u1`), and battery cameras join the Home Hub's own Wi-Fi. See `configurations/homemac/configuration.nix` for the link:

- homemac serves DHCP on `10.25.0.0/24`, pins devices by MAC, offers itself (`10.25.0.1`) as router, and offers no DNS or NTP.
- homemac only forwards tailnet connections to the hub (`10.25.0.79`) and the hub's replies. The hub can't start connections to the tailnet, the LAN or the internet. A newly plugged-in wired device stays unreachable until it's added to the forwarding rules and route.
- Devices can't reach homemac itself beyond DHCP (UDP 67) and `reolink-cli discover` replies (UDP 3000). HA talks to them over connections it opens.
- Tailnet clients reach the hub through a `10.25.0.79/32` subnet route.

| Device | MAC | IP | Firmware | Notes |
| --- | --- | --- | --- | --- |
| Home Hub Pro | `ec:71:db:62:88:a7` | `10.25.0.79` | v3.3.0.466_26060315 | Registered 2026-12-19 (#64). Password in `/root/reolink-hub-password` on homemac. 1 TB HDD formatted |
| Argus MagiCam | | | | Not paired yet. Needs the QR scan in person |
| E1 Pro | `ec:71:db:47:a1:b8` | `172.16.25.207` (old subnet) | | Registered earlier (#33). Not on the link now, and its HA entry is disabled. Password only in HA's config entry |

## Never use 172.16.25.0/24 for the uplink

The Home Hub runs a private network for its cameras on 172.16.25.x. A Reolink moderator in the [Home Hub LAN breakdown thread](http://web.archive.org/web/20260214163006/https://community.reolink.com/topic/15623/the-local-lan-network-breakdown-of-home-hub) writes: "I have Wi-Fi cameras connected to the Reolink private Wi-Fi on 172.16.25.x… the HHP's NAT handles all the traffic routing". The same post says the hub's LAN port is the private camera side, and the WAN port is the uplink. Reolink's [Home Hub offline guide](https://support.reolink.com/hc/en-us/articles/26326599823513-Reolink-Home-Hub-Offline-Help) lists other devices on 172.16.25.x as a cause of the hub going offline.

Reolink devices also arrive asking for 172.16.25.x addresses in DHCP, probably remembered from factory testing on that range:

- The E1 Pro's first DHCP Discover (dnsmasq log) requested `172.16.25.37`. Later it requested `.207`.
- The Home Hub Pro requested `172.16.25.79`.

The first setup used 172.16.25.0/24 because the E1 Pro asked for it. It worked for the E1 Pro, which has no internal network. The hub broke on it (2026-12-19):

- **Symptom:** whenever the hub set up its uplink on 172.16.25.x while running, it went deaf to unicast IPv4. That happened on the lease that replaced its fallback IP, on both Ethernet replugs, and on a link drop at 12:46. ARP and its UDP 3000→2000 discovery broadcasts kept working, and it answered IPv6 link-local ping. There was no reply to IPv4 ping, TCP, or `reolink-cli discover`, from homemac or over Tailscale.
- **The boot exception:** after a power cycle it booted onto `172.16.25.79` and worked for 17 minutes, until the next link drop.
- **Likely mechanism:** two routes for 172.16.25.0/24, one out the WAN port and one into the camera network. Replies to the uplink went into the camera network whenever that route won. That covers ARP and broadcasts still working, since neither uses routes. Which route wins probably depends on setup order. That part is unconfirmed, since the hub's routing table isn't visible.
- **Things tried that didn't help:**
  - A different 172.16.25.x source address
  - A source outside the range (the hub had no default route)
  - Its old fallback `192.168.0.3`
  - Offering a DHCP router

The link moved to `10.25.0.0/24`, and the hub took `10.25.0.79` and answered right away. Whether it survives a link drop there hasn't been tested yet.

### A deaf hub recovers within an hour

The hub's DHCP client is BusyBox `udhcp 1.31.1`. In its source (`networking/udhcp/dhcpc.c`) it ignores link changes and only acts on timers:

- From half the lease, it unicasts renew requests to the server that gave the lease. A deaf hub routes these into its own network, so they never reach homemac.
- With under 60 seconds left, it broadcasts Requests out the Ethernet port.
- When the lease runs out, it drops the address and broadcasts a Discover, which homemac answers.

homemac's leases last 1 hour (the networkd default). So a deaf hub comes back on its own within an hour of its last lease. On 2026-12-19 the hub booted at 12:29, broadcast Requests from 13:28:12 to 13:29:02, then took `10.25.0.79` and answered at 13:29:07. A capture is in `/root/hub-link-20261219.pcap` on homemac. `button.reolink_home_hub_pro_restart` in HA reboots the hub while it's reachable. A smart plug would cover the case where it isn't.

### Link notes

- Before homemac served DHCP (11:59 to 12:19), the link dropped every 1 to 2 minutes. That was probably the hub resetting its uplink while it had no address.
- The link runs at 100 Mb/s full duplex. The hub doesn't offer Energy-Efficient Ethernet, and homemac's `r8152` adapter logged no errors.
- The hub's camera Wi-Fi broadcasts as `REOLINK-HP…-2.4G` and `-5G`. Its password isn't exposed. `GetWifi` returns an "ability" error, and reolink-cli's `network` config only covers ports.

## Finding a device

A factory-fresh device sends DHCP Discovers requesting a remembered 172.16.25.x address. Until it gets a lease it sits on a fallback static IP (`192.168.0.3` for the hub) and broadcasts discovery probes from UDP 3000 to 2000. Either of these finds it:

```bash
# Shows its MAC, the address it requests in DHCP (option 50), and its fallback IP
sudo nix shell nixpkgs#tcpdump -c tcpdump -ni enp0s20u1 -e -vv -c 25

# Needs UDP 3000 open on the interface and a routable (not link-local) address on it
reolink-cli discover | jq .
```

Discovery didn't work for the E1 Pro while homemac only had a link-local address (#33). The probe goes out to UDP 2000, and replies come back to UDP 3000 on homemac, which is the port that has to be open. Replies go back to the sender's address, and the device has no route to 169.254.x.x. With homemac serving DHCP, both ends share a subnet.

Pin each device with a `dhcpServerStaticLeases` entry. The address doesn't need to match the one it requests. Power-cycle a hub after its first lease if it doesn't answer.

## Registering

Factory state: admin password blank, every port disabled except Baichuan (9000). HTTP(S), RTSP, RTMP and ONVIF are off. P2P (the cloud relay) is on.

`reolink-register.py` (next to this file) bootstraps through Baichuan. It logs in on 9000 with the blank password and enables HTTPS, because reolink_aio has no Baichuan command for changing a password. Then it uses the HTTPS API on 443 to set the admin password with `ModifyUser`, enable RTSP and ONVIF, and disable P2P. The Home Hub Pro was registered this way:

```bash
sudo sh -c 'umask 077; tr -dc A-Za-z0-9 </dev/urandom | head -c 24 > /root/reolink-hub-password'
sudo nix shell --impure --expr \
  '(builtins.getFlake "nixpkgs").legacyPackages.x86_64-linux.python3.withPackages (p: [p.reolink-aio])' \
  -c python3 -I reolink-register.py 192.168.0.3 /root/reolink-hub-password
```

Results on the hub:

- `ModifyUser` returned `rspCode 200`. The blank password now fails with `invalidusernameorpassword`.
- P2P reads `enable: 0`. For the hub it was disabled with a separate `SetP2p` call, since folded into the script.
- NTP still points at `pool.ntp.org`, which the hub can't reach. Its clock was correct anyway.

The E1 Pro was registered with the `reolink` branch README's script. It sent `ModifyUser` and `set_net_port` through `Host(ip, "admin", "", port=9000)`, without enabling HTTPS first.

Untested alternative: `reolink-cli users passwd admin --password-stdin` and `reolink-cli config set network` speak Baichuan. They could register a device without ever enabling HTTPS. P2P may still need the HTTPS API.

Open TCP ports on the registered hub (nmap from homemac):

| Port | Service |
| --- | --- |
| 80 | nginx redirect to HTTPS. HTTP itself reports disabled |
| 443 | HTTPS web UI and API |
| 554 | RTSP |
| 8000 | ONVIF |
| 9000 | Baichuan |
| 6666 | Unknown. Accepts connections, sends nothing, not in the port settings |

## Pairing battery cameras to the hub

Battery cameras join the hub's own Wi-Fi, which Reolink supports for offline use. The [Home Hub FAQ](https://support.reolink.com/hc/en-us/articles/33952740443161-Reolink-Home-Hub-Series-FAQ/) says "Connect the camera directly to the Hub's AP". The Argus MagiCam is on the [compatibility list](https://support.reolink.com/hc/en-us/articles/32379509281561-Reolink-Home-Hub-Compatibility) as "Factory-supported, no firmware upgrade needed".

In the Reolink app:

1. Open the hub and tap "+".
2. Scan the UID sticker on the camera.
3. Choose "Not in the same LAN". The camera isn't on any network yet.
4. Check that the Wi-Fi it uses is the hub's `REOLINK-HP…`, not the house Wi-Fi.
5. Hold the phone's QR code about 20 cm in front of the camera lens.

The microSD prompt is optional, since the hub records to its disk. Don't add the camera to a Reolink cloud account. bairelay's docs say cloud-bound cameras stop accepting local password logins.

The QR step can't be skipped for the MagiCam:

- **The QR carries the Wi-Fi details.** Its payload is plain text, `<QR><S>ssid</S><P>password</P></QR>`, per a [Reolink community thread](http://web.archive.org/web/20250805105700/https://community.reolink.com/topic/14377/setup-reolink-camera-argus-3-pro-without-qr-code/2?post_id=34468) and [cmolson/reolink-provisioning](https://github.com/cmolson/reolink-provisioning).
- **The MagiCam has no Bluetooth setup.** Some models take Wi-Fi details over Bluetooth LE and advertise as `Reolink_…`. Reolink groups the MagiCam with the QR-only cameras, and a BLE scan from homemac found no Reolink advertiser.
- **The hub can't provision a new camera.** `reolink-cli hub add` binds a camera by UID, but the hub has to reach it already. It answered `Hub could not connect to the child (code=406)` on 2026-12-19, before the camera had Wi-Fi.
- **neolink, its forks and bairelay can't help either.** They all assume the camera is already on Wi-Fi.

## Battery cameras: hub vs direct

The hub handles battery cameras locally. It keeps their link over its Wi-Fi, wakes them, and relays their events to HA. A battery camera added straight to HA is weaker offline:

- HA's reolink_aio closes the connection after each request to save battery. It asks the camera to push events to an HTTP webhook on HA (Baichuan cmd 806/807). Firmware without that command gets no motion events.
- Battery cameras normally wake through Reolink's cloud (`p2p*.reolink.com`) and push events to `pushx.reolink.com`. Offline, that needs a local fake like [bairelay](https://github.com/mgc8/bairelay)'s DNS interception.

## Adding to Home Assistant

The `reolink` integration is in `extraComponents`. Add it under Settings → Devices & Services → Add Integration → Reolink, with the device's IP, user `admin` and its password. Read the hub's password on homemac with `sudo cat /root/reolink-hub-password`.

The hub was added on 2026-12-19 at `10.25.0.79:443` over HTTPS, with stream protocol RTSP. Its entities:

- `button.reolink_home_hub_pro_restart`
- `button.reolink_home_hub_pro_synchronize_time`
- `light.reolink_home_hub_pro_status_led`
- `select.reolink_home_hub_pro_scene_mode`
- `update.reolink_home_hub_pro_firmware`
- `sensor.reolink_home_hub_pro_hdd_0_storage`, disabled by default

Paired cameras appear as channels of the hub.

How HA talks to the hub (from HA 2026.10.4 `components/reolink/host.py` and reolink_aio 0.23.0):

- **HTTPS 443:** state polling and commands.
- **Baichuan 9000:** HA holds a connection open and subscribes to push events (cmd 31). The hub sends events down it, including those of paired cameras.
- **RTSP 554:** video streams.
- **ONVIF 8000:** only used if no Baichuan push arrives. ONVIF push goes through HA's webhook on 8123, which the camera link can't reach. The long-polling fallback is started by HA, so it still works.

**Time:** the hub's NTP points at `pool.ntp.org`, which it can't reach. `button.reolink_home_hub_pro_synchronize_time` sets the hub's clock to homemac's over Baichuan: it reads the time settings with cmd 104, then writes the time. The `reolink_hub_time_sync` automation presses it daily at 03:30. That was chosen over serving NTP from homemac, which would mean replacing `systemd-timesyncd` with a server and letting the hub reach UDP 123.

**Firmware:** HA reads the hub's version through its API and checks Reolink's download center (`reolink.com/wp-json/reo-v2/download/...`) from homemac. Installing first asks the hub to upgrade itself online (`UpgradeOnline`), which fails without internet. reolink_aio then downloads the firmware itself and uploads it to the hub over HTTPS.

The web UI's playback search returns `rcvfailed` (-17) until a camera is paired and has recordings.

The E1 Pro's password was never written down outside HA. Read it from the config entry:

```bash
sudo nix run nixpkgs#jq -- -r '.data.entries[] | select(.title=="E1 Pro") | .data.password' /var/lib/hass/.storage/core.config_entries
```

## Discovery in Home Assistant is off by design

HA's Reolink integration only discovers devices through HA's `dhcp` integration. Its `manifest.json` matches hostnames `reolink*`, the MAC prefix `EC71DB*`, and already registered devices. There's no ONVIF, SSDP or WS-Discovery. The `dhcp` integration finds devices by:

- sniffing DHCP requests (raw sockets, on HA's default interface only unless more are enabled)
- an hourly ARP-table scan
- device trackers

On a match, `async_step_dhcp` either offers a new device, or updates a known device's IP after confirming its MAC at the new address.

`dhcp` isn't loaded here, which is why the E1 Pro was never discovered (#33). Devices are added by IP and their addresses are pinned by MAC, so discovery would add nothing.

## Remote access over Tailscale

homemac advertises `10.25.0.79/32` (the hub only) as a Tailscale subnet route. Approve the route in the Tailscale admin console whenever it changes (Machines → homemac → Edit route settings). On macOS, "Use Tailscale subnets" must be on in the Tailscale menu.

`nixos-rebuild switch` didn't start or restart `tailscaled-set` when the route changed. Run `systemctl restart tailscaled-set` after changing `extraSetFlags`.

In the Reolink app or desktop client, add the device by IP (`10.25.0.79`, port 9000) with user `admin` and its password. Skip any Reolink account sign-in. P2P is off, so the app can only connect by IP. The app's Wi-Fi settings don't show the hub's Wi-Fi password.

## Open questions

- Does the hub stay reachable on `10.25.0.0/24` through a link drop? If not, something beyond the subnet clash is involved.
- What listens on the hub's TCP 6666?
- Confirm a Baichuan push event reaches HA once a camera is paired.
- Streaming latency. Compare RTSP, RTMP and FLV in the integration's options, or try go2rtc/WebRTC.
